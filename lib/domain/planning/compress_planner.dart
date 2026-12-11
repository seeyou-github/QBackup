import '../models/archive.dart';
import '../models/compress_config.dart';
import '../models/fs_entry.dart';
import '../rules/exclude_rule_engine.dart';
import '../rules/path_utils.dart';

/// 已压缩类型直存清单（设计文档 §6.7）。这些后缀再 deflate 基本不缩小，
/// 直存可以省掉 CPU 与等待。
const Set<String> defaultDirectStoreSuffixes = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'mp4',
  'mov',
  'mkv',
  'mp3',
  'flac',
  'zip',
  '7z',
  'rar',
  'gz',
  'apk',
  'docx',
  'xlsx',
  'pptx',
};

/// 产物类型：普通包 / 高频包。
enum CompressArtifactKind { normal, hot }

/// 重建原因（§6.3「增量重建判定」）。
enum RebuildReason {
  /// 首次运行：全部选中根重建。
  firstRun,

  /// 普通集合有新增/修改/删除。
  filesChanged,

  /// 仅高频集合有变化。
  hotChanged,

  /// 上次产物缺失。
  artifactMissing,

  /// 产物哈希与清单不一致。
  hashMismatch,

  /// 上次运行该产物失败。
  previousFailure,
}

/// 压缩模式下单个文件相对上次成功运行的变化。
enum CompressFileStatus { added, modified, deleted }

/// 上次运行留下的产物状态（来自清单）。
class ArtifactState {
  const ArtifactState({
    required this.name,
    this.sha256,
    this.size = 0,
    this.files = const {},
  });

  final String name;
  final String? sha256;
  final int size;

  /// 上次打进该 zip 的文件快照（相对 local.path）。
  final Map<String, FsEntry> files;
}

/// 产物在磁盘上的实际状态，由调用方检查后传入，计划器本身不碰文件系统。
class ArtifactPresence {
  const ArtifactPresence({required this.exists, this.sha256});

  final bool exists;
  final String? sha256;
}

/// 上次成功运行的快照。
class CompressSnapshot {
  const CompressSnapshot({
    this.artifacts = const {},
    this.failed = const {},
    this.copies = const {},
  });

  final Map<String, ArtifactState> artifacts;

  /// 上次失败的产物名；这些一律重建。
  final Set<String> failed;

  /// 上次同步到保存目录的根目录散文件（文件相对路径 → 当时的大小与时间）。
  ///
  /// 散文件不压缩、只复制，判定「要不要再复制一遍」靠这份记录；源文件删掉后
  /// 也要靠它知道该去清哪一份副本。
  final Map<String, FsEntry> copies;
}

/// 一个待产出的 zip。
class CompressArtifactPlan {
  const CompressArtifactPlan({
    required this.rootRelPath,
    required this.kind,
    required this.artifactName,
    required this.outputPath,
    required this.encrypted,
    required this.entries,
    required this.rebuild,
    this.reason,
  });

  final String rootRelPath;
  final CompressArtifactKind kind;

  /// 产物文件名（`<root><suffix><encSuffix>.zip`）。
  final String artifactName;

  /// 产物绝对路径（`compress.outputPath` + 文件名）。
  final String outputPath;

  final bool encrypted;

  /// 写入该 zip 的条目，按路径排序保证产物稳定。
  final List<ZipEntryPlan> entries;

  final bool rebuild;

  /// 需要重建时的原因；跳过时为 null。
  final RebuildReason? reason;

  int get totalBytes => entries.fold(0, (sum, e) => sum + e.size);

  int get storedEntries => entries.where((e) => e.store).length;

  bool get isHighFrequency => kind == CompressArtifactKind.hot;
}

/// 每个根的汇总（含未选中根）。
class CompressRootPlan {
  const CompressRootPlan({
    required this.relPath,
    required this.selected,
    this.fileCount = 0,
    this.skippedFiles = 0,
    this.artifactNames = const [],
    this.upToDateNames = const [],
  });

  final String relPath;
  final bool selected;

  /// 参与压缩的文件数（未选中根为 0）。
  final int fileCount;

  /// 因未选中而跳过的文件数。
  final int skippedFiles;

  final List<String> artifactNames;
  final List<String> upToDateNames;
}

/// 差异视图用的一条文件变化（M4-T7 直接消费）。
class CompressFileChange {
  const CompressFileChange({
    required this.path,
    required this.status,
    required this.artifactName,
  });

  final String path;
  final CompressFileStatus status;

  /// 该文件将进入（或曾属于）的产物名。
  final String artifactName;
}

/// 一个待复制到保存目录的根目录散文件。
///
/// 散文件不参与压缩：源里是什么就复制过去什么（覆盖同名文件），源删了就把
/// 副本删掉。语义与详情页那套执行器完全一致。
class CompressCopyPlan {
  const CompressCopyPlan({
    required this.name,
    required this.srcPath,
    required this.targetPath,
    required this.size,
    this.modified,
  });

  /// 相对本地根的路径（一级，不含 `/`）。
  final String name;

  final String srcPath;

  /// 保存目录里的目标路径（`compress.outputPath` + 文件名）。
  final String targetPath;

  final int size;
  final DateTime? modified;
}

/// 压缩计划的完整结果。
class CompressPlan {
  const CompressPlan({
    required this.artifacts,
    required this.upToDate,
    required this.roots,
    required this.changes,
    required this.fileTargets,
    required this.staleArtifacts,
    this.copies = const [],
    this.staleCopies = const [],
    this.excludedFiles = 0,
  });

  /// 需要重建并上传的产物。
  final List<CompressArtifactPlan> artifacts;

  /// 内容未变、可直接跳过的产物。
  final List<CompressArtifactPlan> upToDate;

  final List<CompressRootPlan> roots;

  final List<CompressFileChange> changes;

  /// 文件 → 产物名，用于差异页标注「→ Camera.zip」。
  final Map<String, String> fileTargets;

  /// 上次产出、本次不再产出的产物名（同步模式按清单清理，复制模式保留）。
  final List<String> staleArtifacts;

  /// 要复制到保存目录的根目录散文件（不压缩）。
  final List<CompressCopyPlan> copies;

  /// 源文件已经删掉、副本还留着的散文件名（要清掉）。
  final List<String> staleCopies;

  final int excludedFiles;

  int get totalInputBytes => artifacts.fold(0, (sum, a) => sum + a.totalBytes);

  int get totalFiles => artifacts.fold(0, (sum, a) => sum + a.entries.length);

  int get copyBytes => copies.fold(0, (sum, copy) => sum + copy.size);

  bool get hasWork => artifacts.isNotEmpty || copies.isNotEmpty;

  int get addedCount =>
      changes.where((c) => c.status == CompressFileStatus.added).length;

  int get modifiedCount =>
      changes.where((c) => c.status == CompressFileStatus.modified).length;

  int get deletedCount =>
      changes.where((c) => c.status == CompressFileStatus.deleted).length;
}

/// 压缩计划器（§6.3 阶段 1 的前半段）。
///
/// 职责：把扫描结果按「一级子文件夹」归并成产物，套用选择树/排除规则，
/// 拆分高频集合，决定产物命名与加密，并判定每个产物是否需要重建。
/// 不读写文件系统、不压缩、不传输。
class CompressPlanner {
  const CompressPlanner({
    this.storeSuffixes = defaultDirectStoreSuffixes,
    this.modifyWindow = const Duration(seconds: 1),
  });

  final Set<String> storeSuffixes;

  /// mtime 比较容差，与直连模式保持一致。
  final Duration modifyWindow;

  CompressPlan plan({
    required CompressConfig config,
    required Map<String, FsEntry> local,
    required String localRootPath,
    CompressSnapshot? previous,
    Map<String, ArtifactPresence> presence = const {},
  }) {
    final excludeEngine = ExcludeRuleEngine(task: config.exclude);
    final hotPrefixes = [
      for (final path in config.highFreq.paths)
        if (PathUtils.normalize(path).isNotEmpty) PathUtils.normalize(path),
    ];

    // 1) 按一级子文件夹归类；排除规则在归类时生效。
    final byRoot = <String, List<FsEntry>>{};
    // 磁盘上确实存在的一级子文件夹。扫描结果里目录本身也是条目，空文件夹靠它
    // 才能和「已经删掉的目录」区分开——两者在文件集合里都看不见。
    final existingRoots = <String>{
      for (final entry in local.values)
        if (entry.isDirectory && PathUtils.segments(entry.path).length == 1)
          PathUtils.segments(entry.path).first,
    };
    var excludedFiles = 0;
    final files = local.values.where((entry) => !entry.isDirectory).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in files) {
      final segments = PathUtils.segments(entry.path);
      if (segments.isEmpty) continue;
      // 排除计数要在分流之前：散文件虽然不压，但它被排除时同样要计入，
      // 否则界面上的「已排除」会少算。
      if (excludeEngine.evaluate(entry.path, isDir: false).excluded) {
        excludedFiles++;
        continue;
      }
      // 根目录下的散文件不参与压缩：它们由下面的复制逻辑单独处理。
      if (segments.length < 2) continue;
      // 勾选模式下白名单只认一级：没勾的一级子文件夹整块跳过，里面的文件既
      // 不进包，也不会被当成「本次要处理的内容」。口径与详情页一致。
      if (config.onlySelected &&
          !config.selectedItems.contains(segments.first)) {
        continue;
      }
      byRoot.putIfAbsent(segments.first, () => <FsEntry>[]).add(entry);
    }

    final artifacts = <CompressArtifactPlan>[];
    final upToDate = <CompressArtifactPlan>[];
    final roots = <CompressRootPlan>[];
    final changes = <CompressFileChange>[];
    final fileTargets = <String, String>{};
    final produced = <String>{};
    final stale = <String>{};

    for (final root in config.roots) {
      final rootPath = PathUtils.normalize(root.relPath);
      final rootFiles = byRoot[rootPath] ?? const <FsEntry>[];

      if (!root.selected) {
        roots.add(
          CompressRootPlan(
            relPath: rootPath,
            selected: false,
            skippedFiles: rootFiles.length,
          ),
        );
        // 未选中：不压缩不传输；其历史产物由末尾的统一判定进入待清理清单。
        continue;
      }

      // 空文件夹：目录确实在磁盘上，但一个文件都扫不出来。
      final emptyRoot = rootFiles.isEmpty && existingRoots.contains(rootPath);

      final included = _applyWhitelist(
        rootFiles,
        rootPath,
        root.includedChildren,
      );
      final normalFiles = <FsEntry>[];
      final hotFiles = <FsEntry>[];
      for (final file in included) {
        if (_isHighFrequency(file.path, hotPrefixes)) {
          hotFiles.add(file);
        } else {
          normalFiles.add(file);
        }
      }

      final rootArtifactNames = <String>[];
      final rootUpToDateNames = <String>[];

      for (final kind in CompressArtifactKind.values) {
        final kindFiles = kind == CompressArtifactKind.hot
            ? hotFiles
            : normalFiles;
        // 空文件夹只产普通包（没有文件可分高频）；有文件的根照旧跳过空集合。
        final onlyDirectoryEntry =
            emptyRoot && kind == CompressArtifactKind.normal;
        if (kindFiles.isEmpty && !onlyDirectoryEntry) continue;

        final encrypted = _encryptedFor(root.encrypt, kind);
        final name = config.artifactName(
          rootName: rootPath,
          highFrequency: kind == CompressArtifactKind.hot,
          encrypted: encrypted,
        );
        produced.add(name);
        rootArtifactNames.add(name);

        // 空文件夹压出来的包里只有一个目录条目：解压时据此还原空目录，
        // 否则产物就是一个什么都没有的 zip，用户看不出区别。
        final entries = onlyDirectoryEntry
            ? [ZipEntryPlan.directory(entryName: '$rootPath/')]
            : [
                for (final file in kindFiles)
                  ZipEntryPlan(
                    srcPath: _sourcePath(localRootPath, file.path),
                    entryName: file.path,
                    size: file.size,
                    modifiedAt: file.modified,
                    store: config.directStore && _isDirectStore(file.path),
                  ),
              ];

        final state = previous?.artifacts[name];
        final reason = _rebuildReason(
          name: name,
          previous: previous,
          state: state,
          presence: presence[name],
          current: kindFiles,
          kind: kind,
        );

        final artifact = CompressArtifactPlan(
          rootRelPath: rootPath,
          kind: kind,
          artifactName: name,
          outputPath: _joinOutput(config.outputPath, name),
          encrypted: encrypted,
          entries: entries,
          rebuild: reason != null,
          reason: reason,
        );
        if (reason != null) {
          artifacts.add(artifact);
        } else {
          upToDate.add(artifact);
          rootUpToDateNames.add(name);
        }

        for (final file in kindFiles) {
          fileTargets[file.path] = name;
        }
      }

      _collectChanges(
        rootPath: rootPath,
        config: config,
        previous: previous,
        currentFiles: included,
        currentTargets: fileTargets,
        changes: changes,
      );

      roots.add(
        CompressRootPlan(
          relPath: rootPath,
          selected: true,
          fileCount: included.length,
          artifactNames: rootArtifactNames,
          upToDateNames: rootUpToDateNames,
        ),
      );
    }

    // 根目录散文件：不压缩，原样复制到保存目录（覆盖同名文件）。
    //
    // 判定只看「上次复制过去的记录」：没有记录、或大小/时间变了就再复制一遍。
    // 不去读目标文件本身——那也是唯一能说明「用户手动删了副本」的来源，但那
    // 属于极端情况，为它多一次 IO 不划算。
    final copies = <CompressCopyPlan>[];
    final staleCopies = <String>[];
    for (final file in files) {
      if (PathUtils.segments(file.path).length != 1) continue;
      if (excludeEngine.evaluate(file.path, isDir: false).excluded) continue;
      if (config.onlySelected && !config.selectedItems.contains(file.path)) {
        continue;
      }
      final old = previous?.copies[file.path];
      final changed =
          old == null ||
          old.size != file.size ||
          (old.modified != null &&
              file.modified != null &&
              old.modified!.difference(file.modified!).abs() > modifyWindow);
      if (!changed) continue;
      copies.add(
        CompressCopyPlan(
          name: file.path,
          srcPath: _sourcePath(localRootPath, file.path),
          targetPath: _joinOutput(config.outputPath, file.path),
          size: file.size,
          modified: file.modified,
        ),
      );
    }
    // 源文件已经没了、但上次复制过：副本也不能留着。
    for (final name in previous?.copies.keys ?? const <String>[]) {
      if (local.containsKey(name)) continue;
      if (config.onlySelected && !config.selectedItems.contains(name)) continue;
      if (excludeEngine.evaluate(name, isDir: false).excluded) continue;
      staleCopies.add(name);
    }
    staleCopies.sort();

    // 统一判定旧产物：清单由本任务独占，凡上次产出而本次未产出的都是旧产物
    // （未选中根、被删掉的根、后缀/加密改名、根内容清空都走这条路径）。
    //
    // 例外是「被移出范围的根」：勾选模式下用户取消勾选某个一级文件夹，只是
    // 让它不再参与压缩，并不等于要删掉远端已有的包。详情页同样不为它出行，
    // 两边口径必须一致，否则会出现「预览 0 个待删、执行后包没了」。
    final outOfScope = <String>{
      for (final root in config.roots)
        if (!root.selected)
          ..._expectedArtifactNames(config, PathUtils.normalize(root.relPath)),
    };
    if (previous != null) {
      final seen = <String>{
        for (final change in changes)
          if (change.status == CompressFileStatus.deleted)
            '${change.artifactName}\u0000${change.path}',
      };
      for (final entry in previous.artifacts.entries) {
        if (produced.contains(entry.key)) continue;
        if (outOfScope.contains(entry.key)) continue;
        stale.add(entry.key);
        // 旧产物整体不再产出时，其下的文件对差异视图而言就是删除；
        // 这些文件不会出现在任何当前根的比对里（根被删/被取消选中）。
        for (final file in entry.value.files.values) {
          if (!seen.add('${entry.key}\u0000${file.path}')) continue;
          changes.add(
            CompressFileChange(
              path: file.path,
              status: CompressFileStatus.deleted,
              artifactName: entry.key,
            ),
          );
        }
      }
    }

    changes.sort((a, b) => a.path.compareTo(b.path));
    final staleList = stale.toList()..sort();

    return CompressPlan(
      artifacts: artifacts,
      upToDate: upToDate,
      roots: roots,
      changes: changes,
      fileTargets: fileTargets,
      staleArtifacts: staleList,
      copies: copies,
      staleCopies: staleCopies,
      excludedFiles: excludedFiles,
    );
  }

  /// 重建判定：命中任一条即重建（§6.3 表格顺序即优先级）。
  RebuildReason? _rebuildReason({
    required String name,
    required CompressSnapshot? previous,
    required ArtifactState? state,
    required ArtifactPresence? presence,
    required List<FsEntry> current,
    required CompressArtifactKind kind,
  }) {
    if (previous == null) return RebuildReason.firstRun;
    if (previous.failed.contains(name)) {
      return RebuildReason.previousFailure;
    }
    if (state == null) return RebuildReason.artifactMissing;
    if (presence == null || !presence.exists) {
      return RebuildReason.artifactMissing;
    }
    if (state.sha256 != null &&
        presence.sha256 != null &&
        state.sha256 != presence.sha256) {
      return RebuildReason.hashMismatch;
    }
    if (_filesChanged(state.files, current)) {
      return kind == CompressArtifactKind.hot
          ? RebuildReason.hotChanged
          : RebuildReason.filesChanged;
    }
    return null;
  }

  bool _filesChanged(Map<String, FsEntry> before, List<FsEntry> after) {
    if (before.length != after.length) return true;
    for (final entry in after) {
      final old = before[entry.path];
      if (old == null) return true;
      if (old.size != entry.size) return true;
      final oldTime = old.modified;
      final newTime = entry.modified;
      if (oldTime != null &&
          newTime != null &&
          oldTime.difference(newTime).abs() > modifyWindow) {
        return true;
      }
    }
    return false;
  }

  void _collectChanges({
    required String rootPath,
    required CompressConfig config,
    required CompressSnapshot? previous,
    required List<FsEntry> currentFiles,
    required Map<String, String> currentTargets,
    required List<CompressFileChange> changes,
  }) {
    final previousFiles = <String, FsEntry>{};
    final previousTargets = <String, String>{};
    if (previous != null) {
      for (final state in previous.artifacts.values) {
        if (!_belongsToRoot(state.name, rootPath, config)) continue;
        for (final entry in state.files.values) {
          previousFiles[entry.path] = entry;
          previousTargets[entry.path] = state.name;
        }
      }
    }

    for (final entry in currentFiles) {
      final old = previousFiles[entry.path];
      final target = currentTargets[entry.path] ?? '';
      if (old == null) {
        changes.add(
          CompressFileChange(
            path: entry.path,
            status: CompressFileStatus.added,
            artifactName: target,
          ),
        );
        continue;
      }
      final changed =
          old.size != entry.size ||
          (old.modified != null &&
              entry.modified != null &&
              old.modified!.difference(entry.modified!).abs() > modifyWindow);
      if (changed) {
        changes.add(
          CompressFileChange(
            path: entry.path,
            status: CompressFileStatus.modified,
            artifactName: target,
          ),
        );
      }
    }

    for (final path in previousFiles.keys) {
      if (currentTargets.containsKey(path)) continue;
      changes.add(
        CompressFileChange(
          path: path,
          status: CompressFileStatus.deleted,
          artifactName: previousTargets[path] ?? '',
        ),
      );
    }
  }

  /// 该产物名是否属于某个根（用于把上次清单按根归类）。
  bool _belongsToRoot(String name, String rootPath, CompressConfig config) =>
      _expectedArtifactNames(config, rootPath).contains(name);

  Set<String> _expectedArtifactNames(CompressConfig config, String rootPath) =>
      {
        for (final hot in [false, true])
          for (final enc in [false, true])
            config.artifactName(
              rootName: rootPath,
              highFrequency: hot,
              encrypted: enc,
            ),
      };

  bool _encryptedFor(ZipEncryptScope scope, CompressArtifactKind kind) =>
      switch (scope) {
        ZipEncryptScope.none => false,
        ZipEncryptScope.all => true,
        ZipEncryptScope.normal => kind == CompressArtifactKind.normal,
        ZipEncryptScope.highFreq => kind == CompressArtifactKind.hot,
      };

  List<FsEntry> _applyWhitelist(
    List<FsEntry> files,
    String rootPath,
    Set<String> includedChildren,
  ) {
    if (includedChildren.isEmpty) return files;
    final whitelist = [
      for (final child in includedChildren) PathUtils.normalize(child),
    ]..removeWhere((child) => child.isEmpty);
    if (whitelist.isEmpty) return files;

    return files.where((file) {
      final relative = file.path.substring(
        rootPath.isEmpty ? 0 : rootPath.length + 1,
      );
      for (final child in whitelist) {
        if (relative == child || PathUtils.isWithin(relative, child)) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  bool _isHighFrequency(String path, List<String> prefixes) {
    for (final prefix in prefixes) {
      if (path == prefix || PathUtils.isWithin(path, prefix)) return true;
    }
    return false;
  }

  bool _isDirectStore(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return false;
    return storeSuffixes.contains(name.substring(dot + 1).toLowerCase());
  }

  String _sourcePath(String localRootPath, String relPath) {
    final root = localRootPath.replaceAll(RegExp(r'[\\/]+$'), '');
    return '$root/${relPath.replaceAll('\\', '/')}';
  }

  String _joinOutput(String outputPath, String name) {
    final base = outputPath.replaceAll(RegExp(r'[\\/]+$'), '');
    return '$base/$name';
  }
}
