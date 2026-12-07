import '../models/archive.dart';
import '../models/compress_config.dart';
import '../models/compress_task_snapshot.dart';
import '../models/fs_entry.dart';
import '../models/task.dart';
import '../rules/exclude_rule_engine.dart';
import '../rules/path_utils.dart';
import '../rules/rule_codec.dart';
import 'compress_planner.dart';
import 'mtime.dart';

/// 压缩任务里一个一级子文件夹的比对结果。
///
/// 值越大越「需要处理」，界面据此决定状态标签的优先级：
/// 整个文件夹被删 > 首次压缩 > 压缩包缺失/被改 > 文件有增删改 > 无变化。
enum CompressRowStatus {
  unchanged,
  modified,
  archiveMissing,
  added,
  folderDeleted,
}

/// 点「执行」时这一行要做什么。
enum CompressRowAction { none, compress, recompress, deleteArchive }

/// 行内一条文件变动。
enum CompressFileChangeStatus { added, modified, deleted }

class CompressFileChange {
  const CompressFileChange({required this.path, required this.status});

  final String path;
  final CompressFileChangeStatus status;

  String get name {
    final index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }
}

/// 一个待产出的压缩包（普通包 / 高频包）。
///
/// 计划器与执行器共用同一份定义，界面看到的包名、包内文件、加密与否，
/// 与实际压缩出来的必须完全一致。
///
/// [rebuild] 是**按包**判定的结果：同一个一级子文件夹里只有高频文件变了时，
/// 只有高频包需要重建，普通包原样保留。执行器只处理 rebuild 为 true 的包。
class CompressArtifactInfo {
  const CompressArtifactInfo({
    required this.name,
    required this.rootRelPath,
    required this.files,
    required this.hot,
    required this.encrypted,
    this.directStore = true,
    this.rebuild = true,
  });

  final String name;
  final String rootRelPath;
  final List<FsEntry> files;
  final bool hot;
  final bool encrypted;
  final bool directStore;

  /// 这一组这次要不要重新打 zip；false 表示文件与包都没变，直接沿用旧包。
  final bool rebuild;

  CompressArtifactInfo copyWith({bool? rebuild}) => CompressArtifactInfo(
    name: name,
    rootRelPath: rootRelPath,
    files: files,
    hot: hot,
    encrypted: encrypted,
    directStore: directStore,
    rebuild: rebuild ?? this.rebuild,
  );

  int get totalBytes => files.fold(0, (sum, file) => sum + file.size);

  /// zip 条目：保留一级目录前缀，解压后能还原目录结构。
  List<ZipEntryPlan> entries(String localRootPath) {
    final root = localRootPath.replaceAll(RegExp(r'[\\/]+$'), '');
    return [
      for (final file in files)
        ZipEntryPlan(
          srcPath: '$root/${file.path}',
          entryName: file.path,
          size: file.size,
          modifiedAt: file.modified,
          store: directStore && _isDirectStore(file.path),
        ),
    ];
  }

  bool _isDirectStore(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return false;
    return defaultDirectStoreSuffixes.contains(
      name.substring(dot + 1).toLowerCase(),
    );
  }
}

/// 压缩包在磁盘上的实际状态（大小、修改时间与校验值由调用方读取后传入）。
class ArchiveStat {
  const ArchiveStat({required this.size, this.modified, this.checksum = ''});

  final int size;

  /// 「大小与修改时间」这一档靠它判断包有没有被覆盖。
  final DateTime? modified;

  /// 仅摘要档、且大小与快照一致时才读取。
  final String checksum;
}

/// 行内一个压缩包的展示状态。
class CompressRowArchive {
  const CompressRowArchive({
    required this.name,
    required this.size,
    required this.exists,
    required this.changed,
    required this.hot,
    required this.encrypted,
  });

  final String name;

  /// 实际大小；不存在时取快照里记录的大小。
  final int size;
  final bool exists;

  /// 压缩包被改动过（大小或校验值不一致）。
  final bool changed;
  final bool hot;
  final bool encrypted;
}

/// 详情页的一行：一个一级子文件夹 + 它的压缩包 + 变动文件。
class CompressRow {
  const CompressRow({
    required this.rootRelPath,
    required this.status,
    required this.action,
    required this.artifacts,
    required this.archives,
    required this.changes,
    this.staleArchives = const [],
  });

  final String rootRelPath;
  final CompressRowStatus status;
  final CompressRowAction action;

  /// 执行时要产出的包（含文件清单）。文件夹被删时为空。
  /// 这一根应有的全部包（高频 + 非高频）。
  final List<CompressArtifactInfo> artifacts;

  /// 本次真正要重新打 zip 的包：高频 / 非高频各自按变动判定。
  List<CompressArtifactInfo> get rebuildArtifacts =>
      artifacts.where((artifact) => artifact.rebuild).toList();

  /// 这一行本次要不要口令：只有要重建的产物里有加密包才需要。
  bool get needsZipPassword =>
      rebuildArtifacts.any((artifact) => artifact.encrypted);

  /// 展示用：当前应有的压缩包 + 快照里记录的压缩包。
  final List<CompressRowArchive> archives;

  /// 仅变动的文件（新增 / 修改 / 删除）。
  final List<CompressFileChange> changes;

  /// 命名规则变化（后缀、加密范围改了）后遗留的旧包，压缩时要一并删掉。
  final List<String> staleArchives;

  bool get needsWork => action != CompressRowAction.none;

  int get addedCount =>
      changes.where((c) => c.status == CompressFileChangeStatus.added).length;

  int get modifiedCount => changes
      .where((c) => c.status == CompressFileChangeStatus.modified)
      .length;

  int get deletedCount =>
      changes.where((c) => c.status == CompressFileChangeStatus.deleted).length;

  int get archiveBytes => archives.fold(0, (sum, a) => sum + a.size);
}

/// 一次「重新检测」的完整结果。
class CompressTaskPlan {
  const CompressTaskPlan({
    required this.rows,
    this.excludedFiles = 0,
    this.scannedFiles = 0,
  });

  final List<CompressRow> rows;
  final int excludedFiles;
  final int scannedFiles;

  List<CompressRow> get workRows => rows.where((row) => row.needsWork).toList();

  int get compressCount => rows
      .where(
        (row) =>
            row.action == CompressRowAction.compress ||
            row.action == CompressRowAction.recompress,
      )
      .length;

  int get deleteCount =>
      rows.where((row) => row.action == CompressRowAction.deleteArchive).length;

  int get changedFileCount =>
      rows.fold(0, (sum, row) => sum + row.changes.length);

  bool get hasWork => workRows.isNotEmpty;

  /// 整条任务本次要不要口令：任何一行有要重建的加密包都算。
  ///
  /// 任务「配置了加密」不等于这次要口令——没变的加密文件不重压，就不必弹框。
  bool get needsZipPassword => rows.any((row) => row.needsZipPassword);

  int get totalArchiveBytes =>
      rows.fold(0, (sum, row) => sum + row.archiveBytes);
}

/// 压缩任务的计划器：把「磁盘扫描结果 + 上次快照 + 压缩包实际状态」
/// 折算成详情页那张表，并决定每一行该压缩、重新压缩还是删包。
///
/// 不碰文件系统：所有需要 IO 的东西（扫描、压缩包大小、校验值）都由调用方
/// 先取好再传进来，这样规则本身可以被单测完整覆盖。
class CompressTaskPlanner {
  const CompressTaskPlanner();

  /// 旧快照里的摘要能不能拿来和当前策略比。
  ///
  /// 两种情况下不能比：
  /// - 当前是「大小与修改时间」档：根本不看摘要；
  /// - 快照是用别的算法写的（md5 与 sha256 必然不等），硬比会把整盘
  ///   误判成「全改了」，还白读一遍文件。
  bool _digestUsable(ChecksumPolicy checksum, CompressTaskSnapshot? previous) {
    if (!policyUsesDigest(checksum)) return false;
    if (previous == null) return false;
    return previous.checksumPolicy == checksum.name;
  }

  /// 需要读取校验值的源文件：摘要档下，大小没变但时间变了。
  ///
  /// 大小不同已经能判定「改过」，不必再读一遍文件；时间和大小都没变则
  /// 视为没动——否则每次打开详情页都要把整个文件夹重新哈希一遍。
  Set<String> hashCandidates({
    required CompressConfig config,
    required ChecksumPolicy checksum,
    required CompressTaskSnapshot? previous,
    required Map<String, FsEntry> entries,
    ExcludeRuleSet? globalExcludes,
  }) {
    if (!_digestUsable(checksum, previous)) return const {};
    if (previous == null || previous.files.isEmpty) return const {};
    final result = <String>{};
    for (final file in _filesByRoot(
      config,
      entries,
      globalExcludes,
    ).values.expand((files) => files)) {
      final old = previous.files[file.path];
      if (old == null) continue;
      if (old.size != file.size) continue;
      if (old.checksum.isEmpty) continue;
      // 时间未知时没法用时间筛，直接算一次摘要来判。
      if (sameModifiedAtSecond(old.modified, file.modified)) continue;
      result.add(file.path);
    }
    return result;
  }

  /// 需要读取校验值的压缩包：大小与快照一致（大小不同已经能判定被改）。
  Set<String> archiveHashCandidates({
    required CompressConfig config,
    required ChecksumPolicy checksum,
    required CompressTaskSnapshot? previous,
    required Map<String, ArchiveStat> archives,
  }) {
    if (!_digestUsable(checksum, previous)) return const {};
    if (previous == null || previous.archives.isEmpty) return const {};
    final result = <String>{};
    for (final entry in archives.entries) {
      final old = previous.archives[entry.key];
      if (old == null || old.checksum.isEmpty) continue;
      if (old.size != entry.value.size) continue;
      result.add(entry.key);
    }
    return result;
  }

  CompressTaskPlan plan({
    required CompressConfig config,
    required ChecksumPolicy checksum,
    required Map<String, FsEntry> entries,
    CompressTaskSnapshot? previous,
    Map<String, String> fileChecksums = const {},
    Map<String, ArchiveStat> archives = const {},
    int excludedFiles = 0,
    ExcludeRuleSet? globalExcludes,
  }) {
    final session = CompressTaskSession(
      planner: this,
      config: config,
      checksum: checksum,
      entries: entries,
      previous: previous,
      archives: archives,
      globalExcludes: globalExcludes,
    );
    return CompressTaskPlan(
      rows: [
        for (final root in session.roots) ?session.rowFor(root, fileChecksums),
      ],
      excludedFiles: excludedFiles,
      scannedFiles: session.scannedFiles,
    );
  }

  CompressRowStatus _statusOf({
    required bool inScope,
    required Map<String, SnapshotFile> previousFiles,
    required List<SnapshotArchive> previousArchives,
    required List<CompressFileChange> changes,
    required bool missing,
    required bool changed,
    required List<String> stale,
  }) {
    if (!inScope) return CompressRowStatus.folderDeleted;
    final firstRun = previousFiles.isEmpty && previousArchives.isEmpty;
    if (firstRun) return CompressRowStatus.added;
    if (changes.isNotEmpty || stale.isNotEmpty) {
      return CompressRowStatus.modified;
    }
    if (missing) return CompressRowStatus.archiveMissing;
    if (changed) return CompressRowStatus.modified;
    return CompressRowStatus.unchanged;
  }

  CompressRowAction _actionOf(CompressRowStatus status) => switch (status) {
    CompressRowStatus.unchanged => CompressRowAction.none,
    CompressRowStatus.added ||
    CompressRowStatus.modified => CompressRowAction.compress,
    CompressRowStatus.archiveMissing => CompressRowAction.recompress,
    CompressRowStatus.folderDeleted => CompressRowAction.deleteArchive,
  };

  /// 压缩包有没有被改过。
  ///
  /// 摘要档：只比大小 + 摘要（重新压缩必然改 mtime，拿时间比会一直误报）。
  /// 大小与时间档：比大小 + mtime——压缩包被外部覆盖/重新生成时时间会变。
  bool _archiveChanged(
    SnapshotArchive old,
    ArchiveStat stat, {
    required bool compareDigest,
  }) {
    if (old.size != stat.size) return true;
    if (compareDigest) {
      if (old.checksum.isEmpty || stat.checksum.isEmpty) return false;
      return old.checksum.toLowerCase() != stat.checksum.toLowerCase();
    }
    return modifiedAtSecond(old.modified, stat.modified);
  }

  List<CompressFileChange> _diffFiles({
    required String root,
    required List<FsEntry> current,
    required Map<String, SnapshotFile> previous,
    required Map<String, String> checksums,
    required bool compareDigest,
    required bool rebuildBaseline,
  }) {
    final changes = <CompressFileChange>[];
    final currentPaths = <String>{};
    for (final file in current) {
      currentPaths.add(file.path);
      final old = previous[file.path];
      if (old == null) {
        changes.add(
          CompressFileChange(
            path: file.path,
            status: CompressFileChangeStatus.added,
          ),
        );
        continue;
      }
      if (rebuildBaseline) {
        changes.add(
          CompressFileChange(
            path: file.path,
            status: CompressFileChangeStatus.modified,
          ),
        );
        continue;
      }
      if (old.size != file.size) {
        changes.add(
          CompressFileChange(
            path: file.path,
            status: CompressFileChangeStatus.modified,
          ),
        );
        continue;
      }
      // 大小一致，接下来就看选的是哪一档。
      final knownTime = old.modified != null && file.modified != null;
      final timeChanged = modifiedAtSecond(old.modified, file.modified);
      if (!compareDigest) {
        // 大小与修改时间档：时间变了就是改过，不读文件内容。
        // 两边时间缺失时无从判断，按未变处理（否则会每次打开都重压）。
        if (timeChanged) {
          changes.add(
            CompressFileChange(
              path: file.path,
              status: CompressFileChangeStatus.modified,
            ),
          );
        }
        continue;
      }
      if (knownTime && !timeChanged) continue;
      final checksum = checksums[file.path];
      if (checksum != null && old.checksum.isNotEmpty) {
        if (checksum.toLowerCase() != old.checksum.toLowerCase()) {
          changes.add(
            CompressFileChange(
              path: file.path,
              status: CompressFileChangeStatus.modified,
            ),
          );
        }
        continue;
      }
      if (timeChanged) {
        // 拿不到校验值（读失败）时只能按时间算改过，宁可多压一次。
        changes.add(
          CompressFileChange(
            path: file.path,
            status: CompressFileChangeStatus.modified,
          ),
        );
      }
    }
    for (final path in previous.keys) {
      if (currentPaths.contains(path)) continue;
      changes.add(
        CompressFileChange(
          path: path,
          status: CompressFileChangeStatus.deleted,
        ),
      );
    }
    changes.sort((a, b) => a.path.compareTo(b.path));
    return changes;
  }

  /// 按一级子文件夹归类参与压缩的文件（排除规则在此生效）。
  Map<String, List<FsEntry>> _filesByRoot(
    CompressConfig config,
    Map<String, FsEntry> entries,
    ExcludeRuleSet? globalExcludes,
  ) {
    final engine = ExcludeRuleEngine(
      global: globalExcludes,
      task: config.exclude,
    );
    final whitelists = <String, Set<String>>{
      for (final root in config.roots)
        PathUtils.normalize(root.relPath): root.includedChildren,
    };
    final result = <String, List<FsEntry>>{};
    final files = entries.values.where((entry) => !entry.isDirectory).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final segments = PathUtils.segments(file.path);
      if (segments.isEmpty) continue;
      if (engine.evaluate(file.path, isDir: false).excluded) continue;
      final root = segments.first;
      final whitelist = whitelists[root];
      if (whitelist != null && whitelist.isNotEmpty) {
        final relative = file.path.substring(root.length + 1);
        final matched = whitelist.any((child) {
          final normalized = PathUtils.normalize(child);
          return relative == normalized ||
              PathUtils.isWithin(relative, normalized);
        });
        if (!matched) continue;
      }
      result.putIfAbsent(root, () => <FsEntry>[]).add(file);
    }
    return result;
  }

  /// 一个根要产出哪些包：普通集合 + 高频集合，各自按加密范围决定是否加密。
  List<CompressArtifactInfo> _artifactsForRoot({
    required CompressConfig config,
    required String root,
    required List<FsEntry> files,
  }) {
    final prefixes = [
      for (final path in config.highFreq.paths)
        if (PathUtils.normalize(path).isNotEmpty) PathUtils.normalize(path),
    ];
    final hot = <FsEntry>[];
    final normal = <FsEntry>[];
    for (final file in files) {
      if (_isHighFrequency(file.path, prefixes, root)) {
        hot.add(file);
      } else {
        normal.add(file);
      }
    }
    final scope = _scopeOf(config, root);
    final result = <CompressArtifactInfo>[];
    for (final kind in CompressArtifactKind.values) {
      final kindFiles = kind == CompressArtifactKind.hot ? hot : normal;
      if (kindFiles.isEmpty) continue;
      final encrypted = _encryptedFor(scope, kind);
      result.add(
        CompressArtifactInfo(
          name: config.artifactName(
            rootName: root,
            highFrequency: kind == CompressArtifactKind.hot,
            encrypted: encrypted,
          ),
          rootRelPath: root,
          files: kindFiles,
          hot: kind == CompressArtifactKind.hot,
          encrypted: encrypted,
          directStore: config.directStore,
        ),
      );
    }
    return result;
  }

  bool _isHighFrequency(String path, List<String> prefixes, String root) {
    if (prefixes.isEmpty) return false;
    // 高频标记可以写成完整相对路径，也可以只写一级目录内的子路径。
    for (final prefix in prefixes) {
      if (path == prefix || PathUtils.isWithin(path, prefix)) return true;
      final scoped = '$root/$prefix';
      if (path == scoped || PathUtils.isWithin(path, scoped)) return true;
    }
    return false;
  }

  ZipEncryptScope _scopeOf(CompressConfig config, String root) {
    for (final selection in config.roots) {
      if (PathUtils.normalize(selection.relPath) == root) {
        return selection.encrypt;
      }
    }
    return ZipEncryptScope.none;
  }

  bool _encryptedFor(ZipEncryptScope scope, CompressArtifactKind kind) =>
      switch (scope) {
        ZipEncryptScope.none => false,
        ZipEncryptScope.all => true,
        ZipEncryptScope.normal => kind == CompressArtifactKind.normal,
        ZipEncryptScope.highFreq => kind == CompressArtifactKind.hot,
      };
}

/// 一次比对的上下文：扫描结果已按一级子文件夹分好组，可逐根产出结果。
///
/// 详情页要「比对完一个文件夹就先显示一行」，所以把 [CompressTaskPlanner.plan]
/// 的循环拆到这里；`plan()` 仍然一次拿全部行，两者共用同一套规则，
/// 避免界面与 CLI 的判断出现分歧。
class CompressTaskSession {
  CompressTaskSession({
    required CompressTaskPlanner planner,
    required this.config,
    required this.checksum,
    required Map<String, FsEntry> entries,
    required this.previous,
    this.archives = const {},
    ExcludeRuleSet? globalExcludes,
  }) : _planner = planner,
       _entries = entries,
       _byRoot = planner._filesByRoot(config, entries, globalExcludes),
       _digestUsable = planner._digestUsable(checksum, previous) {
    _rebuildBaseline =
        policyUsesDigest(checksum) &&
        previous != null &&
        !previous!.isEmpty &&
        previous!.checksumPolicy != checksum.name;
    final all = <String>{..._byRoot.keys};
    for (final archive
        in previous?.archives.values ?? const <SnapshotArchive>[]) {
      if (archive.rootRelPath.isNotEmpty) all.add(archive.rootRelPath);
    }
    roots = all.toList()..sort();
    _selected = {
      for (final root in config.roots)
        if (root.selected) PathUtils.normalize(root.relPath),
    };
    // 老配置里可能有被取消勾选的根：只有存在这种根时才按勾选过滤，
    // 否则磁盘上新出现的一级目录会被误判成「已移出范围」。
    _respectsSelection = config.roots.any((root) => !root.selected);
  }

  final CompressTaskPlanner _planner;
  final CompressConfig config;
  final ChecksumPolicy checksum;
  final CompressTaskSnapshot? previous;
  final Map<String, FsEntry> _entries;
  final Map<String, ArchiveStat> archives;
  final Map<String, List<FsEntry>> _byRoot;
  final bool _digestUsable;

  late final bool _rebuildBaseline;
  late final Set<String> _selected;
  late final bool _respectsSelection;

  /// 表格要显示的根（含「目录已删、但快照里还有包」的根），按名称排序。
  late final List<String> roots;

  int get scannedFiles =>
      _entries.values.where((entry) => !entry.isDirectory).length;

  /// 这个根下需要读摘要的文件（摘要档才可能非空）。
  Set<String> hashTargetsFor(String root) {
    if (!_digestUsable) return const {};
    final result = <String>{};
    for (final file in _byRoot[root] ?? const <FsEntry>[]) {
      final old = previous?.files[file.path];
      if (old == null) continue;
      if (old.size != file.size) continue;
      if (old.checksum.isEmpty) continue;
      // 时间未知时没法用时间筛，直接算一次摘要来判。
      if (sameModifiedAtSecond(old.modified, file.modified)) continue;
      result.add(file.path);
    }
    return result;
  }

  /// 算出某个根这一行；目录与快照都不存在时返回 null（不进表格）。
  CompressRow? rowFor(String root, Map<String, String> fileChecksums) {
    final rootFiles = _byRoot[root] ?? const <FsEntry>[];
    final previousFiles =
        previous?.filesOf(root) ?? const <String, SnapshotFile>{};
    final previousArchives = previous?.archivesOf(root).toList() ?? const [];

    // 磁盘上没有这个目录：只处理「上次还产出过包」的清理。
    if (rootFiles.isEmpty) {
      if (previousArchives.isEmpty && previousFiles.isEmpty) return null;
      return CompressRow(
        rootRelPath: root,
        status: CompressRowStatus.folderDeleted,
        action: CompressRowAction.deleteArchive,
        artifacts: const [],
        archives: [
          for (final archive in previousArchives)
            CompressRowArchive(
              name: archive.name,
              size: archive.size,
              exists: archives.containsKey(archive.name),
              changed: false,
              hot: archive.hot,
              encrypted: archive.encrypted,
            ),
        ],
        changes: const [],
      );
    }

    // 编辑时取消勾选的根（老配置才有）：不再压缩，顺手清掉旧包。
    final inScope = !_respectsSelection || _selected.contains(root);
    final baseArtifacts = inScope
        ? _planner._artifactsForRoot(
            config: config,
            root: root,
            files: rootFiles,
          )
        : const <CompressArtifactInfo>[];
    final expectedNames = {for (final artifact in baseArtifacts) artifact.name};

    final stale = [
      for (final archive in previousArchives)
        if (!expectedNames.contains(archive.name)) archive.name,
    ];

    // 高频 / 非高频是同一根下的两个独立部分：各自的变动只决定各自的包要不要
    // 重建。只有高频文件变了时，普通包原样留着，不跟着重写一遍。
    final prefixes = [
      for (final path in config.highFreq.paths)
        if (PathUtils.normalize(path).isNotEmpty) PathUtils.normalize(path),
    ];
    bool isHot(String path) => _planner._isHighFrequency(path, prefixes, root);

    final changes = <CompressFileChange>[];
    final artifacts = <CompressArtifactInfo>[];

    // 压缩包状态：应有的包 + 快照里已经不该存在的包（保留展示，标为待删）。
    final rowArchives = <CompressRowArchive>[];
    var missing = false;
    var changed = false;
    for (final artifact in baseArtifacts) {
      // 快照里属于这一组的文件（含已被删掉的）才参与这一组的 diff。
      final previousForArtifact = {
        for (final entry in previousFiles.entries)
          if (isHot(entry.key) == artifact.hot) entry.key: entry.value,
      };
      final artifactChanges = _planner._diffFiles(
        root: root,
        current: artifact.files,
        previous: previousForArtifact,
        checksums: fileChecksums,
        compareDigest: _digestUsable,
        rebuildBaseline: _rebuildBaseline,
      );
      changes.addAll(artifactChanges);

      final stat = archives[artifact.name];
      final old = previous?.archives[artifact.name];
      final exists = stat != null;
      final archiveChanged =
          exists &&
          old != null &&
          _planner._archiveChanged(old, stat, compareDigest: _digestUsable);
      final archiveMissing = !exists && old != null;
      if (archiveMissing) missing = true;
      if (archiveChanged) changed = true;

      // 快照里还没有这个包：首次运行、或新配置拆出来的组要产出。
      // 兼容「只记了文件、没记包」的老快照：那种情况仍只按文件差异判定，
      // 不能凭空把没变的行标成待压缩。
      final needsBaseline =
          old == null && (previousFiles.isEmpty || previousArchives.isNotEmpty);
      // 文件变了 / 包丢了或被人改了 / 这一组还没有基准包，任一命中就重建；
      // 否则沿用磁盘上的旧包。
      final needsRebuild =
          artifactChanges.isNotEmpty ||
          archiveMissing ||
          archiveChanged ||
          needsBaseline;
      artifacts.add(artifact.copyWith(rebuild: needsRebuild));
      rowArchives.add(
        CompressRowArchive(
          name: artifact.name,
          size: stat?.size ?? old?.size ?? 0,
          exists: exists,
          changed: archiveChanged,
          hot: artifact.hot,
          encrypted: artifact.encrypted,
        ),
      );
    }
    changes.sort((a, b) => a.path.compareTo(b.path));

    final status = _planner._statusOf(
      inScope: inScope,
      previousFiles: previousFiles,
      previousArchives: previousArchives,
      changes: changes,
      missing: missing,
      changed: changed,
      stale: stale,
    );
    // 正常口径下「无变化」不会落到重建上；保险起见别让这种行漏掉该做的包。
    final action =
        status == CompressRowStatus.unchanged &&
            artifacts.any((artifact) => artifact.rebuild)
        ? CompressRowAction.compress
        : _planner._actionOf(status);
    return CompressRow(
      rootRelPath: root,
      status: status,
      action: action,
      artifacts: artifacts,
      archives: rowArchives,
      changes: changes,
      staleArchives: stale,
    );
  }
}
