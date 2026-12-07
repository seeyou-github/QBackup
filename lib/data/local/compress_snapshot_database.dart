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
///
/// 代价是这些语句都在 UI isolate 上同步执行，所以对外一律是 `Future`：写事务
/// 按行分批让出事件循环，读写全部排在一条队列里（见 [_serial]）。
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

  /// 所有读写排队。
  ///
  /// 原生 sqlite3 是**同步** API，而这些语句跑在 UI isolate 上：11 万行的快照
  /// 一口气写下来，中间一帧都画不出来。所以写事务按 [_chunk] 行让出一次事件
  /// 循环，让界面能喘气——一旦让出，就必须保证没有别的语句插进这个事务里，
  /// 否则会读到半截数据、或者撞上「事务已打开」。读写都走这条队列即为此。
  Future<void> _queue = Future<void>.value();

  /// 一个事务里每写这么多行让出一次事件循环。
  static const _chunk = 400;

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    // 队列只负责排序：一次失败不该把后续操作一起带停。
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// 关闭。排在所有读写之后，不会关掉还有事务的连接。
  Future<void> close() => _serial(() async => _db.close());

  void _prepare() {
    // WAL：写入不打断读，崩溃后也能自恢复；NORMAL 在 WAL 下是安全的。
    _db.execute('PRAGMA journal_mode = WAL');
    _db.execute('PRAGMA synchronous = NORMAL');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS snap_meta (
        task_id TEXT PRIMARY KEY,
        checksum_policy TEXT NOT NULL DEFAULT 'size',
        updated_at INTEGER NOT NULL DEFAULT 0
      )
    ''');
    // 早期版本没有 updated_at：补一列而不是重建表，免得几十万条快照白丢。
    final columns = {
      for (final row in _db.select('PRAGMA table_info(snap_meta)'))
        row['name'] as String,
    };
    if (!columns.contains('updated_at')) {
      _db.execute(
        'ALTER TABLE snap_meta ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0',
      );
    }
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
  Future<ResultSet> entriesOf(String taskId) => _serial(
    () async => _db.select(
      'SELECT kind, root, name, size, mtime, checksum, hot, encrypted '
      'FROM snap_entry WHERE task_id = ?',
      [taskId],
    ),
  );

  /// 有快照记录的任务与「快照写入时间」（导出备份包时按任务读取）。
  ///
  /// 时间取最后一次写入的墙钟时间：还原时用它判断「包里的快照是不是更旧」。
  Future<List<({String taskId, DateTime updatedAt})>> taskStamps() => _serial(
    () async => [
      for (final row in _db.select(
        'SELECT task_id, updated_at FROM snap_meta ORDER BY task_id',
      ))
        (
          taskId: row['task_id'] as String,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            (row['updated_at'] as int?) ?? 0,
            isUtc: true,
          ),
        ),
    ],
  );

  /// 快照写入时间；没有该任务时返回 null。
  Future<DateTime?> stampOf(String taskId) => _serial(() async {
    final rows = _db.select(
      'SELECT updated_at FROM snap_meta WHERE task_id = ?',
      [taskId],
    );
    if (rows.isEmpty) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      (rows.first['updated_at'] as int?) ?? 0,
      isUtc: true,
    );
  });

  Future<String?> policyOf(String taskId) => _serial(() async {
    final rows = _db.select(
      'SELECT checksum_policy FROM snap_meta WHERE task_id = ?',
      [taskId],
    );
    return rows.isEmpty ? null : rows.first['checksum_policy'] as String;
  });

  /// 该任务有记录的一级文件夹（含已被删掉的源文件夹）。
  Future<List<String>> rootsOf(String taskId) => _serial(() async {
    final rows = _db.select(
      'SELECT DISTINCT root FROM snap_entry WHERE task_id = ? ORDER BY root',
      [taskId],
    );
    return [for (final row in rows) row['root'] as String];
  });

  /// 替换一个一级文件夹的全部记录（该 root 的旧行先删后插）。
  ///
  /// 在事务里做：中途崩溃不会留下「删了一半」的快照——那会让下次比对
  /// 把整片文件当成新增而复压。事务内每 [_chunk] 行让出一次事件循环，
  /// 让这 2000 多行的写入不至于把界面顶住。
  Future<void> replaceRoot(
    String taskId,
    String root, {
    required String checksumPolicy,
    required List<SnapshotRow> rows,
    DateTime? updatedAt,
  }) => _serial(() async {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM snap_entry WHERE task_id = ? AND root = ?', [
        taskId,
        root,
      ]);
      final insert = _db.prepare(_insertSql);
      try {
        var written = 0;
        for (final row in rows) {
          _bind(insert, taskId, root, row);
          if (++written % _chunk == 0) {
            await Future<void>.delayed(Duration.zero);
          }
        }
      } finally {
        insert.close();
      }
      _writeMeta(taskId, checksumPolicy, _millisOf(updatedAt));
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  });

  /// 整体替换一个任务的全部记录（一个事务）：还原备份包时用。
  ///
  /// 与逐 root 调 [replaceRoot] 的区别：只开一次事务，写入时间由调用方给定
  /// （还原要保留包里的快照时间，不能写成「现在」）。
  Future<void> replaceTask(
    String taskId, {
    required String checksumPolicy,
    required DateTime updatedAt,
    required Map<String, List<SnapshotRow>> roots,
  }) => _serial(() async {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM snap_entry WHERE task_id = ?', [taskId]);
      final insert = _db.prepare(_insertSql);
      try {
        var written = 0;
        for (final root in roots.entries) {
          for (final row in root.value) {
            _bind(insert, taskId, root.key, row);
            if (++written % _chunk == 0) {
              await Future<void>.delayed(Duration.zero);
            }
          }
        }
      } finally {
        insert.close();
      }
      _writeMeta(taskId, checksumPolicy, updatedAt.millisecondsSinceEpoch);
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  });

  static int _millisOf(DateTime? value) =>
      (value ?? DateTime.now().toUtc()).millisecondsSinceEpoch;

  Future<void> deleteTask(String taskId) => _serial(() async {
    _db.execute('BEGIN');
    try {
      _db.execute('DELETE FROM snap_entry WHERE task_id = ?', [taskId]);
      _db.execute('DELETE FROM snap_meta WHERE task_id = ?', [taskId]);
      _db.execute('COMMIT');
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  });

  static const _insertSql =
      'INSERT OR REPLACE INTO snap_entry '
      '(task_id, kind, root, name, size, mtime, checksum, hot, encrypted) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)';

  static void _bind(
    PreparedStatement insert,
    String taskId,
    String root,
    SnapshotRow row,
  ) => insert.execute([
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

  void _writeMeta(String taskId, String checksumPolicy, int millis) {
    _db.execute(
      'INSERT INTO snap_meta (task_id, checksum_policy, updated_at) '
      'VALUES (?, ?, ?) '
      'ON CONFLICT(task_id) DO UPDATE SET '
      'checksum_policy = excluded.checksum_policy, '
      'updated_at = excluded.updated_at',
      [taskId, checksumPolicy, millis],
    );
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
