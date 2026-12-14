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

/// 压缩任务里一行（一级子文件夹或根目录散文件）的比对结果。
///
/// 值越大越「需要处理」，界面据此决定状态标签的优先级：
/// 整个文件夹被删 > 首次压缩 > 压缩包缺失/被改 > 文件有增删改 > 无变化。
///
/// 散文件行复用同一套状态：[archiveMissing] 表示保存文件夹里的副本没了，
/// [folderDeleted] 表示源文件已经被删（要把副本一起删掉）。
enum CompressRowStatus {
  unchanged,
  modified,
  archiveMissing,
  added,
  folderDeleted,
}

/// 点「执行」时这一行要做什么。
enum CompressRowAction {
  none,
  compress,
  recompress,
  deleteArchive,

  /// 根目录下的散文件：不压缩，直接复制（覆盖）到压缩包保存文件夹。
  copyFile,
}

/// 这一行是什么：一级子文件夹（压成 zip）还是根目录下的散文件（原样复制）。
enum CompressRowKind { folder, file }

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
  ///
  /// 空文件夹（[files] 为空）也要压出个包：只写一个目录条目 `<root>/`，
  /// 解压后能还原这个空目录；否则产物就是一个空 zip。
  List<ZipEntryPlan> entries(String localRootPath) {
    final root = localRootPath.replaceAll(RegExp(r'[\\/]+$'), '');
    if (files.isEmpty) {
      return [ZipEntryPlan.directory(entryName: '$rootRelPath/')];
    }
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
///
/// 也用来表示根目录下的一个散文件（[kind] 为 [CompressRowKind.file]）：
/// 那种行没有压缩包，[archives] 里放的是「保存文件夹里的同名副本」，
/// 执行动作是 [CompressRowAction.copyFile]（复制）或
/// [CompressRowAction.deleteArchive]（源文件没了，删掉副本）。
class CompressRow {
  const CompressRow({
    required this.rootRelPath,
    required this.status,
    required this.action,
    required this.artifacts,
    required this.archives,
    required this.changes,
    this.staleArchives = const [],
    this.kind = CompressRowKind.folder,
  });

  final String rootRelPath;
  final CompressRowStatus status;
  final CompressRowAction action;

  /// [CompressRowKind.file] 的行：散文件的相对路径（如 `a.txt`）。
  final CompressRowKind kind;

  bool get isFile => kind == CompressRowKind.file;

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

  /// 本次要同步（不压缩直接复制）的散文件数。
  int get copyCount =>
      rows.where((row) => row.action == CompressRowAction.copyFile).length;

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

  /// 快照里的摘要还能不能当基准用。
  ///
  /// 摘要档换过算法（md5 → sha256）后旧摘要与新摘要必然不等，直接比会把
  /// 「全都没变」判成「全都改了」，所以这种情况要整体重建一次基准。
  bool _needsBaseline(
    ChecksumPolicy checksum,
    CompressTaskSnapshot? previous,
  ) =>
      policyUsesDigest(checksum) &&
      previous != null &&
      !previous.isEmpty &&
      previous.checksumPolicy != checksum.name;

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
    // 根目录下的散文件同理：它们不压缩，但也要按同一套口径判有没有变。
    for (final entry in entries.values) {
      if (entry.isDirectory) continue;
      if (PathUtils.segments(entry.path).length != 1) continue;
      if (!needsFileHash(checksum: checksum, previous: previous, file: entry)) {
        continue;
      }
      result.add(entry.path);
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

  /// 需要读取校验值的散文件副本：大小与快照一致（大小不同已经能判定被改）。
  Set<String> copyHashCandidates({
    required ChecksumPolicy checksum,
    required CompressTaskSnapshot? previous,
    required Map<String, ArchiveStat> copies,
  }) {
    if (!_digestUsable(checksum, previous)) return const {};
    if (previous == null || previous.copies.isEmpty) return const {};
    final result = <String>{};
    for (final entry in copies.entries) {
      final old = previous.copies[entry.key];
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
    // 空文件夹在扫描结果里只剩一个目录条目：由它推出「磁盘上确实存在的一级
    // 文件夹」，空目录才不会被当成「目录已删除」。CLI 的 inspect 走这条路，
    // 缺了它就会和详情页得出相反结论（详情页是逐根扫描，自己会传）。
    final existingRoots = <String>{
      for (final entry in entries.values)
        if (entry.isDirectory && PathUtils.segments(entry.path).length == 1)
          PathUtils.segments(entry.path).first,
    };
    final session = CompressTaskSession(
      planner: this,
      config: config,
      checksum: checksum,
      entries: entries,
      previous: previous,
      archives: archives,
      existingRoots: existingRoots,
      globalExcludes: globalExcludes,
    );
    return CompressTaskPlan(
      rows: [
        for (final root in session.roots) ?session.rowFor(root, fileChecksums),
        ...fileRows(
          config: config,
          checksum: checksum,
          entries: entries,
          previous: previous,
          archives: archives,
          fileChecksums: fileChecksums,
          globalExcludes: globalExcludes,
        ),
      ]..sort((a, b) => a.rootRelPath.compareTo(b.rootRelPath)),
      excludedFiles: excludedFiles,
      scannedFiles: session.scannedFiles,
    );
  }

  /// 根目录下散文件的行：磁盘上现有的 + 快照里记着、但源文件已经被删的。
  ///
  /// 这些行不产出压缩包，执行时把文件原样复制（覆盖）到保存文件夹；
  /// 源文件没了则删掉副本。详情页逐项比对时也走 [planTopLevelFile]，
  /// 两边口径完全一致。
  List<CompressRow> fileRows({
    required CompressConfig config,
    required ChecksumPolicy checksum,
    required Map<String, FsEntry> entries,
    required CompressTaskSnapshot? previous,
    required Map<String, ArchiveStat> archives,
    Map<String, String> fileChecksums = const {},
    ExcludeRuleSet? globalExcludes,
  }) {
    final engine = ExcludeRuleEngine(
      global: globalExcludes,
      task: config.exclude,
    );
    // 只认一级相对路径：带 `/` 的是压缩文件夹内部的文件，归 zip 管。
    // 勾选模式下还要过一遍白名单：没勾的散文件不复制、也不清理旧副本。
    bool keep(String name) =>
        !name.contains('/') &&
        (!config.onlySelected || config.selectedItems.contains(name)) &&
        !engine.evaluate(name, isDir: false).excluded;
    final rows = <CompressRow>[];
    for (final entry in entries.values) {
      if (entry.isDirectory) continue;
      if (!keep(entry.path)) continue;
      final row = planTopLevelFile(
        name: entry.path,
        current: entry,
        previous: previous,
        copy: archives[entry.path],
        checksum: checksum,
        fileChecksum: fileChecksums[entry.path],
      );
      if (row != null) rows.add(row);
    }
    // 源文件已经被删、但保存文件夹里还留着副本：也要出一行去清掉。
    final names = <String>{
      for (final name in previous?.copies.keys ?? const <String>[])
        if (keep(name)) name,
      for (final path in previous?.files.keys ?? const <String>[])
        if (keep(path)) path,
    };
    for (final name in names) {
      if (entries.containsKey(name)) continue;
      final row = planTopLevelFile(
        name: name,
        current: null,
        previous: previous,
        copy: archives[name],
        checksum: checksum,
      );
      if (row != null) rows.add(row);
    }
    return rows;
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

  /// 单个散文件要不要读摘要：口径与文件夹里的文件完全一致。
  ///
  /// 大小已经不同、或时间（秒级）没变，都不必再读一遍内容。
  bool needsFileHash({
    required ChecksumPolicy checksum,
    required CompressTaskSnapshot? previous,
    required FsEntry file,
  }) {
    if (!_digestUsable(checksum, previous)) return false;
    final old = previous?.files[file.path];
    if (old == null || old.checksum.isEmpty) return false;
    if (old.size != file.size) return false;
    return !sameModifiedAtSecond(old.modified, file.modified);
  }

  /// 根目录下的散文件这一行：**不压缩**，直接复制（覆盖）到压缩包保存文件夹。
  ///
  /// [current] 为空表示源文件已经被删，这时给出的是一行「删副本」：同步语义
  /// 要求源里没有了，保存文件夹里的副本也不能留着。
  /// [copy] 是保存文件夹里同名文件的实际状态；[previous] 里同时记着源文件
  /// （[CompressTaskSnapshot.files]）与上次同步过去的副本
  /// （[CompressTaskSnapshot.copies]）。
  ///
  /// 返回 null 表示这一行既没有可展示的、也没有可做的（源和副本都没了）。
  CompressRow? planTopLevelFile({
    required String name,
    required FsEntry? current,
    required CompressTaskSnapshot? previous,
    required ArchiveStat? copy,
    required ChecksumPolicy checksum,
    String? fileChecksum,
  }) {
    final previousFile = previous?.files[name];
    final previousCopy = previous?.copies[name];
    final compareDigest = _digestUsable(checksum, previous);
    final copyExists = copy != null;

    CompressRow rowOf(
      CompressRowStatus status,
      CompressRowAction action, {
      bool copyChanged = false,
    }) => CompressRow(
      rootRelPath: name,
      kind: CompressRowKind.file,
      status: status,
      action: action,
      artifacts: const [],
      archives: [
        // 这一行的「输出」不是压缩包，而是保存文件夹里的同名副本。
        CompressRowArchive(
          name: name,
          // 副本不在时仍显示快照里记的旧大小：用户能看出它本来有多大。
          size: copy?.size ?? previousCopy?.size ?? 0,
          exists: copyExists,
          changed: copyChanged,
          hot: false,
          encrypted: false,
        ),
      ],
      changes: const [],
    );

    // 源文件被删了：把上次同步过去的副本一起清掉。
    if (current == null) {
      // 快照里没有副本、磁盘上也没有：没有可删的东西。
      if (previousCopy == null && !copyExists) return null;
      return rowOf(
        CompressRowStatus.folderDeleted,
        CompressRowAction.deleteArchive,
      );
    }

    final copyChanged =
        copyExists &&
        previousCopy != null &&
        _outputChanged(
          oldSize: previousCopy.size,
          oldChecksum: previousCopy.checksum,
          oldModified: previousCopy.modified,
          size: copy.size,
          checksum: copy.checksum,
          modified: copy.modified,
          compareDigest: compareDigest,
        );

    final CompressRowStatus status;
    if (previousFile == null) {
      status = CompressRowStatus.added;
    } else if (_needsBaseline(checksum, previous) ||
        _sourceFileChanged(
          previousFile,
          current,
          fileChecksum,
          compareDigest: compareDigest,
        )) {
      status = CompressRowStatus.modified;
    } else if (!copyExists) {
      // 源文件没动，但上次同步过去的副本被人删了。
      status = CompressRowStatus.archiveMissing;
    } else if (previousCopy == null) {
      // 老快照里没记过副本（这个功能上线前就在的文件）：复制一次把基准补齐。
      // 状态沿用「已变更」而不是「新增」——文件本来就一直在。
      status = CompressRowStatus.modified;
    } else if (copyChanged) {
      status = CompressRowStatus.modified;
    } else {
      status = CompressRowStatus.unchanged;
    }

    final action = switch (status) {
      CompressRowStatus.unchanged => CompressRowAction.none,
      CompressRowStatus.added ||
      CompressRowStatus.modified ||
      CompressRowStatus.archiveMissing => CompressRowAction.copyFile,
      CompressRowStatus.folderDeleted => CompressRowAction.deleteArchive,
    };
    return rowOf(status, action, copyChanged: copyChanged);
  }

  /// 源文件有没有被改过（口径同 [_diffFiles]）。
  bool _sourceFileChanged(
    SnapshotFile old,
    FsEntry file,
    String? checksum, {
    required bool compareDigest,
  }) {
    if (old.size != file.size) return true;
    final knownTime = old.modified != null && file.modified != null;
    final timeChanged = modifiedAtSecond(old.modified, file.modified);
    // 大小与修改时间档：时间变了就是改过，不读文件内容。
    if (!compareDigest) return timeChanged;
    // 两边时间一致：不必再读内容。
    if (knownTime && !timeChanged) return false;
    if (checksum != null && old.checksum.isNotEmpty) {
      return checksum.toLowerCase() != old.checksum.toLowerCase();
    }
    // 拿不到校验值（读失败）时只能按时间算改过，宁可多复制一次。
    return timeChanged;
  }

  /// 压缩包有没有被改过。
  ///
  /// 摘要档：只比大小 + 摘要（重新压缩必然改 mtime，拿时间比会一直误报）。
  /// 大小与时间档：比大小 + mtime——压缩包被外部覆盖/重新生成时时间会变。
  bool _archiveChanged(
    SnapshotArchive old,
    ArchiveStat stat, {
    required bool compareDigest,
  }) => _outputChanged(
    oldSize: old.size,
    oldChecksum: old.checksum,
    oldModified: old.modified,
    size: stat.size,
    checksum: stat.checksum,
    modified: stat.modified,
    compareDigest: compareDigest,
  );

  /// 输出文件（压缩包或散文件副本）与快照记录比，是不是被外部改过。
  bool _outputChanged({
    required int oldSize,
    required String oldChecksum,
    required DateTime? oldModified,
    required int size,
    required String checksum,
    required DateTime? modified,
    required bool compareDigest,
  }) {
    if (oldSize != size) return true;
    if (compareDigest) {
      if (oldChecksum.isEmpty || checksum.isEmpty) return false;
      return oldChecksum.toLowerCase() != checksum.toLowerCase();
    }
    return modifiedAtSecond(oldModified, modified);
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
  ///
  /// 根目录下的散文件（路径只有一段，如 `a.txt`）**不参与压缩**：它们由
  /// [planTopLevelFile] 单独出一行，执行时直接复制到保存文件夹。
  ///
  /// 「仅压缩选中的文件夹」开着时，没被勾上的一级子文件夹整块跳过：那些
  /// 目录里的文件既不进包，也不会因为「磁盘上有」而被当成待处理内容。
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
      if (segments.length < 2) continue;
      if (config.onlySelected &&
          !config.selectedItems.contains(segments.first)) {
        continue;
      }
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
  ///
  /// 空文件夹（[files] 为空）同样产出一个普通包：包内只有一个目录条目，
  /// 用户勾上的空文件夹也能同步到保存文件夹，而不是永远停在「待扫描」。
  List<CompressArtifactInfo> _artifactsForRoot({
    required CompressConfig config,
    required String root,
    required List<FsEntry> files,
  }) {
    final scope = _scopeOf(config, root);
    if (files.isEmpty) {
      final encrypted = _encryptedFor(scope, CompressArtifactKind.normal);
      return [
        CompressArtifactInfo(
          name: config.artifactName(rootName: root, encrypted: encrypted),
          rootRelPath: root,
          files: const [],
          hot: false,
          encrypted: encrypted,
          directStore: config.directStore,
        ),
      ];
    }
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
    this.existingRoots = const {},
    this.unreadableRoots = const {},
    ExcludeRuleSet? globalExcludes,
  }) : _planner = planner,
       _entries = entries,
       _byRoot = planner._filesByRoot(config, entries, globalExcludes),
       _digestUsable = planner._digestUsable(checksum, previous) {
    _rebuildBaseline = planner._needsBaseline(checksum, previous);
    final all = <String>{..._byRoot.keys};
    for (final archive
        in previous?.archives.values ?? const <SnapshotArchive>[]) {
      if (archive.rootRelPath.isEmpty) continue;
      // 没勾上的一级文件夹照样出行：它的旧包要显示成「待删除」，否则用户
      // 会看到「没有待清理」却在点执行后包没了。取消勾选与文件夹被删了
      // 按同一口径处理。
      all.add(archive.rootRelPath);
    }
    roots = all.toList()..sort();
    final selected = <String>{};
    if (config.onlySelected) {
      selected.addAll(config.selectedItems.map(PathUtils.normalize));
    } else {
      for (final root in config.roots) {
        if (root.selected) selected.add(PathUtils.normalize(root.relPath));
      }
    }
    _selected = selected;
    // 勾选模式一律按白名单过滤；老配置里被取消勾选的根同样算「范围外」。
    // 两者都不存在时不过滤，免得磁盘上新出现的一级目录被误判成已移出范围。
    _respectsSelection =
        config.onlySelected || config.roots.any((root) => !root.selected);
  }

  final CompressTaskPlanner _planner;
  final CompressConfig config;
  final ChecksumPolicy checksum;
  final CompressTaskSnapshot? previous;
  final Map<String, FsEntry> _entries;
  final Map<String, ArchiveStat> archives;
  final Map<String, List<FsEntry>> _byRoot;
  final bool _digestUsable;

  /// 磁盘上确实存在、但扫描不出任何文件的一级文件夹（空文件夹）。
  ///
  /// 扫描结果里空目录与「已经删掉的目录」长一个样（都没有文件条目），
  /// 光看 entries 分不清；详情页扫完一个根没报错就把它记进来。
  final Set<String> existingRoots;

  /// 这一次没读成功的一级文件夹（权限不足、文件被占用等）。
  ///
  /// 既不能按「文件夹已删除」处理（会引导用户删掉远端的包），也不能按
  /// 「空文件夹」处理（会拿一个空包顶掉正常产物）。这一行干脆不出结果，
  /// 等下一次扫描再说。
  final Set<String> unreadableRoots;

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
    // 这一次没读成功：不动这一行，让它从表里消失比给出一个错误的动作安全。
    if (unreadableRoots.contains(root)) return null;
    final rootFiles = _byRoot[root] ?? const <FsEntry>[];
    final previousFiles =
        previous?.filesOf(root) ?? const <String, SnapshotFile>{};
    final previousArchives = previous?.archivesOf(root).toList() ?? const [];

    // 空文件夹一个文件都扫不出来，但它确实还在磁盘上（[existingRoots]）：
    // 不能按「文件夹已删除」处理，否则用户勾上的空目录永远压不出包。
    final rootExists = rootFiles.isNotEmpty || existingRoots.contains(root);

    // 磁盘上没有这个目录：只处理「上次还产出过包」的清理。
    if (!rootExists) {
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
        // 摘要要说清「哪个包会被删」，别让这一行的待删除只体现在状态上。
        staleArchives: [for (final archive in previousArchives) archive.name],
      );
    }

    // 范围外 = 用户取消勾选的根：不再压缩，旧包列为待删除。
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
