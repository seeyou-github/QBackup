import '../../domain/models/compress_task_snapshot.dart';
import 'compress_snapshot_database.dart';

/// 一个任务的快照 + 最后一次写入时间。
///
/// 备份包里这两样必须一起走：还原时要判断「包里的快照是不是比本地的旧」。
class StoredSnapshot {
  const StoredSnapshot({required this.snapshot, required this.updatedAt});

  final CompressTaskSnapshot snapshot;
  final DateTime updatedAt;
}

/// 压缩任务快照的读写（SQLite，一个任务一批行）。
///
/// **为什么不再是一个任务一份 JSON**：11 万个文件条目的快照约 14MB，
/// 执行时每完成一行就要落盘一次，整份重写会产生几百 MB 写入，中途崩溃还会
/// 把文件写坏、导致下次全量重压。现在按「一级文件夹」为单位整块替换——
/// 压完一个文件夹只写它那两千多行，事务提交，崩溃最多丢当前这一行。
class CompressTaskSnapshotStore {
  CompressTaskSnapshotStore(this._db);

  final CompressSnapshotDatabase _db;

  /// 打开库并返回 store；`path` 省略时落在 `AppData/config/db`。
  static Future<CompressTaskSnapshotStore> open([String? path]) async =>
      CompressTaskSnapshotStore(await CompressSnapshotDatabase.open(path));

  Future<void> close() => _db.close();

  /// 该任务有记录的一级文件夹（含源文件夹已被删除、只剩旧包的）。
  Future<List<String>> roots(String taskId) => _db.rootsOf(taskId);

  /// 全部任务的快照与各自的写入时间（备份包导出用）。
  Future<Map<String, StoredSnapshot>> loadAll() async {
    final result = <String, StoredSnapshot>{};
    for (final stamp in await _db.taskStamps()) {
      final snapshot = await load(stamp.taskId);
      if (snapshot == null) continue;
      result[stamp.taskId] = StoredSnapshot(
        snapshot: snapshot,
        updatedAt: stamp.updatedAt,
      );
    }
    return result;
  }

  /// 用备份包里的数据整体替换**一个任务**的快照（还原用）。
  ///
  /// [updatedAt] 保留包里记录的时间：还原后再导出，时间不会因为「刚刚写过」
  /// 而变新，跨设备合并时才能正确判断谁更新。
  Future<void> restore(
    String taskId,
    CompressTaskSnapshot snapshot, {
    required DateTime updatedAt,
  }) => _db.replaceTask(
    taskId,
    checksumPolicy: snapshot.checksumPolicy,
    updatedAt: updatedAt,
    roots: _groupByRoot(snapshot),
  );

  Future<CompressTaskSnapshot?> load(String taskId) async {
    final policy = await _db.policyOf(taskId);
    final rows = await _db.entriesOf(taskId);
    if (policy == null && rows.isEmpty) return null;

    final files = <String, SnapshotFile>{};
    final copies = <String, SnapshotFile>{};
    final archives = <String, SnapshotArchive>{};
    for (final row in rows) {
      final kind = row['kind'] as String;
      final name = row['name'] as String;
      final mtime = row['mtime'] as int?;
      final modified = mtime == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(mtime, isUtc: true);
      switch (kind) {
        case 'file':
          files[name] = SnapshotFile(
            size: row['size'] as int,
            modified: modified,
            checksum: row['checksum'] as String,
          );
        case 'copy':
          copies[name] = SnapshotFile(
            size: row['size'] as int,
            modified: modified,
            checksum: row['checksum'] as String,
          );
        case 'archive':
          archives[name] = SnapshotArchive(
            name: name,
            rootRelPath: row['root'] as String,
            size: row['size'] as int,
            checksum: row['checksum'] as String,
            modified: modified,
            hot: (row['hot'] as int) != 0,
            encrypted: (row['encrypted'] as int) != 0,
          );
      }
    }
    return CompressTaskSnapshot(
      files: files,
      archives: archives,
      copies: copies,
      checksumPolicy: policy ?? 'size',
    );
  }

  /// 落盘。
  ///
  /// 传 [root] 时只替换这一个一级文件夹的行——执行器每压完一行就调一次，
  /// 这是常规路径。不传则整份重写，给「一次性写入」的调用方（CLI、测试）用。
  Future<void> save(
    String taskId,
    CompressTaskSnapshot snapshot, {
    String? root,
    DateTime? updatedAt,
  }) async {
    final at = updatedAt ?? DateTime.now().toUtc();
    if (root != null) {
      await _db.replaceRoot(
        taskId,
        root,
        checksumPolicy: snapshot.checksumPolicy,
        rows: _rowsOf(snapshot, root),
        updatedAt: at,
      );
      return;
    }
    await _db.replaceTask(
      taskId,
      checksumPolicy: snapshot.checksumPolicy,
      updatedAt: at,
      roots: _groupByRoot(snapshot),
    );
  }

  Future<void> delete(String taskId) => _db.deleteTask(taskId);

  /// 按一级文件夹分组：整份写入与备份导出都走这里（一次遍历，不按 root 反复扫）。
  Map<String, List<SnapshotRow>> _groupByRoot(CompressTaskSnapshot snapshot) {
    final byRoot = <String, List<SnapshotRow>>{};
    void add(String root, SnapshotRow row) =>
        (byRoot[root] ??= <SnapshotRow>[]).add(row);

    for (final entry in snapshot.files.entries) {
      add(
        _rootOf(entry.key),
        SnapshotRow(
          kind: 'file',
          name: entry.key,
          size: entry.value.size,
          mtime: entry.value.modified?.millisecondsSinceEpoch,
          checksum: entry.value.checksum,
        ),
      );
    }
    for (final entry in snapshot.copies.entries) {
      add(
        _rootOf(entry.key),
        SnapshotRow(
          kind: 'copy',
          name: entry.key,
          size: entry.value.size,
          mtime: entry.value.modified?.millisecondsSinceEpoch,
          checksum: entry.value.checksum,
        ),
      );
    }
    for (final archive in snapshot.archives.values) {
      add(
        archive.rootRelPath,
        SnapshotRow(
          kind: 'archive',
          name: archive.name,
          size: archive.size,
          mtime: archive.modified?.millisecondsSinceEpoch,
          checksum: archive.checksum,
          hot: archive.hot,
          encrypted: archive.encrypted,
        ),
      );
    }
    return byRoot;
  }

  /// 一级文件夹名：带 `/` 的取第一段，散文件取自身。
  static String _rootOf(String relPath) {
    final index = relPath.indexOf('/');
    return index < 0 ? relPath : relPath.substring(0, index);
  }

  List<SnapshotRow> _rowsOf(CompressTaskSnapshot snapshot, String root) {
    return [
      for (final entry in snapshot.files.entries)
        if (_rootOf(entry.key) == root)
          SnapshotRow(
            kind: 'file',
            name: entry.key,
            size: entry.value.size,
            mtime: entry.value.modified?.millisecondsSinceEpoch,
            checksum: entry.value.checksum,
          ),
      for (final entry in snapshot.copies.entries)
        if (_rootOf(entry.key) == root)
          SnapshotRow(
            kind: 'copy',
            name: entry.key,
            size: entry.value.size,
            mtime: entry.value.modified?.millisecondsSinceEpoch,
            checksum: entry.value.checksum,
          ),
      for (final archive in snapshot.archives.values)
        if (archive.rootRelPath == root)
          SnapshotRow(
            kind: 'archive',
            name: archive.name,
            size: archive.size,
            mtime: archive.modified?.millisecondsSinceEpoch,
            checksum: archive.checksum,
            hot: archive.hot,
            encrypted: archive.encrypted,
          ),
    ];
  }
}
