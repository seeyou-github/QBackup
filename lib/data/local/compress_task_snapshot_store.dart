import '../../domain/models/compress_task_snapshot.dart';
import 'compress_snapshot_database.dart';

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

  void close() => _db.close();

  /// 该任务有记录的一级文件夹（含源文件夹已被删除、只剩旧包的）。
  List<String> roots(String taskId) => _db.rootsOf(taskId);

  Future<CompressTaskSnapshot?> load(String taskId) async {
    final policy = _db.policyOf(taskId);
    final rows = _db.entriesOf(taskId);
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
  }) async {
    if (root != null) {
      _db.replaceRoot(
        taskId,
        root,
        checksumPolicy: snapshot.checksumPolicy,
        rows: _rowsOf(snapshot, root),
      );
      return;
    }
    _db.deleteTask(taskId);
    for (final name in _allRoots(snapshot)) {
      _db.replaceRoot(
        taskId,
        name,
        checksumPolicy: snapshot.checksumPolicy,
        rows: _rowsOf(snapshot, name),
      );
    }
  }

  Future<void> delete(String taskId) async => _db.deleteTask(taskId);

  /// 快照里出现过的全部一级文件夹。
  Set<String> _allRoots(CompressTaskSnapshot snapshot) => {
    for (final key in snapshot.files.keys) _rootOf(key),
    for (final key in snapshot.copies.keys) _rootOf(key),
    for (final archive in snapshot.archives.values) archive.rootRelPath,
  };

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
