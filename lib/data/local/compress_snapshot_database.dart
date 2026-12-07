import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import '../../core/app_paths.dart';

/// 压缩任务快照的专用库（`config/db/compress.sqlite`）。
///
/// 为什么不跟主库/配置文件放一起：快照是**高频、大量**数据——一个任务可能有
/// 11 万个文件条目，每压完一行就要落盘。整份 JSON 每次重写会让一次执行产生
/// 几百 MB 写入（还可能在写到一半时损坏，导致下次全量重压），所以这里走
/// SQLite：按行 upsert、事务提交，一次只写变化的那个一级文件夹。
///
/// 用原生 `sqlite3` 而不是 drift：表结构极简（三列主键 + 几个数值），
/// 手写 SQL 比引入代码生成更直接，也不需要 gen 产物。
class CompressSnapshotDatabase {
  CompressSnapshotDatabase._(this._db);

  /// 打开（不存在则创建）快照库。`path` 省略时落在 `AppData/config/db`。
  static Future<CompressSnapshotDatabase> open([String? path]) async {
    final target =
        path ??
        p.join((await AppPaths.database()).path, AppPaths.snapshotFileName);
    // 老 Android 上系统自带的 libsqlite3 太旧，需要换成打包进来的那份。
    if (Platform.isAndroid) applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
    // sqlite3 只建库文件、不建目录：首次运行或测试临时目录都得先铺好。
    await Directory(p.dirname(target)).create(recursive: true);
    final db = sqlite3.open(target);
    final instance = CompressSnapshotDatabase._(db);
    instance._prepare();
    return instance;
  }

  /// 内存库：widget/单元测试用，不碰磁盘。
  static CompressSnapshotDatabase inMemory() {
    final instance = CompressSnapshotDatabase._(sqlite3.openInMemory());
    instance._prepare();
    return instance;
  }

  final Database _db;

  void close() => _db.close();

  void _prepare() {
    // WAL：写入不打断读，崩溃后也能自恢复；NORMAL 在 WAL 下是安全的。
    _db.execute('PRAGMA journal_mode = WAL');
    _db.execute('PRAGMA synchronous = NORMAL');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS snap_meta (
        task_id TEXT PRIMARY KEY,
        checksum_policy TEXT NOT NULL DEFAULT 'size'
      )
    ''');
    // 一张条目表容纳三类记录：file / copy / archive。
    // root 是一级文件夹名（散文件用自身文件名），按它整块替换。
    _db.execute('''
      CREATE TABLE IF NOT EXISTS snap_entry (
        task_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        root TEXT NOT NULL,
        name TEXT NOT NULL,
        size INTEGER NOT NULL DEFAULT 0,
        mtime INTEGER,
        checksum TEXT NOT NULL DEFAULT '',
        hot INTEGER NOT NULL DEFAULT 0,
        encrypted INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (task_id, kind, name)
      )
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_snap_entry_root
        ON snap_entry (task_id, root)
    ''');
  }

  /// 一个任务的全部条目（一次查询，按 kind 分组由调用方处理）。
  ResultSet entriesOf(String taskId) => _db.select(
    'SELECT kind, root, name, size, mtime, checksum, hot, encrypted '
    'FROM snap_entry WHERE task_id = ?',
    [taskId],
  );

  /// 有快照记录的任务 id（导出备份包时按任务读取）。
  List<String> taskIds() => [
    for (final row in _db.select(
      'SELECT task_id FROM snap_meta ORDER BY task_id',
    ))
      row['task_id'] as String,
  ];

  String? policyOf(String taskId) {
    final rows = _db.select(
      'SELECT checksum_policy FROM snap_meta WHERE task_id = ?',
      [taskId],
    );
    return rows.isEmpty ? null : rows.first['checksum_policy'] as String;
  }

  /// 该任务有记录的一级文件夹（含已被删掉的源文件夹）。
  List<String> rootsOf(String taskId) {
    final rows = _db.select(
      'SELECT DISTINCT root FROM snap_entry WHERE task_id = ? ORDER BY root',
      [taskId],
    );
    return [for (final row in rows) row['root'] as String];
  }

  /// 替换一个一级文件夹的全部记录（该 root 的旧行先删后插）。
  ///
  /// 在事务里做：中途崩溃不会留下「删了一半」的快照——那会让下次比对
  /// 把整片文件当成新增而复压。
  void replaceRoot(
    String taskId,
    String root, {
    required String checksumPolicy,
    required List<SnapshotRow> rows,
  }) {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM snap_entry WHERE task_id = ? AND root = ?', [
        taskId,
        root,
      ]);
      final insert = _db.prepare(
        'INSERT OR REPLACE INTO snap_entry '
        '(task_id, kind, root, name, size, mtime, checksum, hot, encrypted) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      );
      try {
        for (final row in rows) {
          insert.execute([
            taskId,
            row.kind,
            root,
            row.name,
            row.size,
            row.mtime,
            row.checksum,
            row.hot ? 1 : 0,
            row.encrypted ? 1 : 0,
          ]);
        }
      } finally {
        insert.close();
      }
      _db.execute(
        'INSERT INTO snap_meta (task_id, checksum_policy) VALUES (?, ?) '
        'ON CONFLICT(task_id) DO UPDATE SET checksum_policy = excluded.checksum_policy',
        [taskId, checksumPolicy],
      );
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// 整体替换全库（一个事务）：还原备份包时用。
  ///
  /// [tasks] 是 taskId → (校验策略, 一级文件夹 → 行)。先清空，避免包里没有的
  /// 任务在本地留下旧记录。
  void replaceAll(
    Map<String, ({String policy, Map<String, List<SnapshotRow>> roots})> tasks,
  ) {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM snap_entry');
      _db.execute('DELETE FROM snap_meta');
      final insert = _db.prepare(
        'INSERT OR REPLACE INTO snap_entry '
        '(task_id, kind, root, name, size, mtime, checksum, hot, encrypted) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      );
      final meta = _db.prepare(
        'INSERT INTO snap_meta (task_id, checksum_policy) VALUES (?, ?)',
      );
      try {
        for (final task in tasks.entries) {
          meta.execute([task.key, task.value.policy]);
          for (final root in task.value.roots.entries) {
            for (final row in root.value) {
              insert.execute([
                task.key,
                row.kind,
                root.key,
                row.name,
                row.size,
                row.mtime,
                row.checksum,
                row.hot ? 1 : 0,
                row.encrypted ? 1 : 0,
              ]);
            }
          }
        }
      } finally {
        insert.close();
        meta.close();
      }
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void deleteTask(String taskId) {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM snap_entry WHERE task_id = ?', [taskId]);
      _db.execute('DELETE FROM snap_meta WHERE task_id = ?', [taskId]);
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }
}

/// 写库用的扁平行，避免 store 层直接依赖 sqlite 的 Row 类型。
class SnapshotRow {
  const SnapshotRow({
    required this.kind,
    required this.name,
    required this.size,
    this.mtime,
    this.checksum = '',
    this.hot = false,
    this.encrypted = false,
  });

  /// `file` / `copy` / `archive`。
  final String kind;
  final String name;
  final int size;
  final int? mtime;
  final String checksum;
  final bool hot;
  final bool encrypted;
}
