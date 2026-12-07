import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm, Value;

import '../../domain/models/run_item.dart';
import '../../domain/models/run_record.dart';
import '../../domain/run/run_store.dart';
import '../db/app_database.dart';

/// Runs / run_items 表仓储；checkpoint 以 JSON 存于 checkpoint_json。
class RunRepository implements RunHistoryWriter {
  RunRepository(this._db);

  final AppDatabase _db;

  @override
  Future<void> save(RunRecord record) =>
      _db.into(_db.runRows).insertOnConflictUpdate(_toCompanion(record));

  @override
  Future<void> update(RunRecord record) => (_db.update(
    _db.runRows,
  )..where((row) => row.id.equals(record.id))).write(_toCompanion(record));

  Future<RunRecord?> find(String id) async {
    final row = await (_db.select(
      _db.runRows,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toRecord(row);
  }

  Future<RunRecord?> latestForTask(String taskId) async {
    final records = await listForTask(taskId, limit: 1);
    return records.isEmpty ? null : records.first;
  }

  Future<List<RunRecord>> listForTask(String taskId, {int limit = 20}) async {
    final query = _db.select(_db.runRows)
      ..where((row) => row.taskId.equals(taskId))
      ..orderBy([(row) => OrderingTerm.desc(row.startedAt)])
      ..limit(limit);
    final rows = await query.get();
    return [for (final row in rows) _toRecord(row)];
  }

  /// 跨任务最近运行，供进度页历史列表使用。
  Future<List<RunRecord>> listRecent({int limit = 30}) async {
    final query = _db.select(_db.runRows)
      ..orderBy([(row) => OrderingTerm.desc(row.startedAt)])
      ..limit(limit);
    final rows = await query.get();
    return [for (final row in rows) _toRecord(row)];
  }

  /// 应用启动时把上次遗留的 running 记录标记为 interrupted。
  Future<int> interruptRunning() =>
      (_db.update(
        _db.runRows,
      )..where((row) => row.status.equals(RunStatus.running.name))).write(
        RunRowsCompanion(
          status: Value(RunStatus.interrupted.name),
          finishedAt: Value(DateTime.now().toUtc().millisecondsSinceEpoch),
        ),
      );

  /// 清空全部运行记录（明细跟着一起删）。进度页右上角「清空」用。
  Future<void> clearAll() async {
    await _db.delete(_db.runItemRows).go();
    await _db.delete(_db.runRows).go();
  }

  /// 放弃中断的运行：标记为 cancelled 并补 finishedAt。
  Future<int> abandon(String runId) =>
      (_db.update(_db.runRows)
            ..where((row) => row.id.equals(runId))
            ..where((row) => row.status.equals(RunStatus.interrupted.name)))
          .write(
            RunRowsCompanion(
              status: Value(RunStatus.cancelled.name),
              finishedAt: Value(DateTime.now().toUtc().millisecondsSinceEpoch),
            ),
          );

  /// 底层写入：同一 (runId, relPath, action) 覆盖，先记 pending 再记 ok 不会重复。
  Future<void> upsertItem({
    required String runId,
    required String relPath,
    required String action,
    required String status,
    int bytes = 0,
    int? mtime,
    int durationMs = 0,
    String? errorCode,
  }) => _db
      .into(_db.runItemRows)
      .insertOnConflictUpdate(
        RunItemRowsCompanion(
          runId: Value(runId),
          relPath: Value(relPath),
          action: Value(action),
          status: Value(status),
          bytes: Value(bytes),
          mtime: Value(mtime),
          durationMs: Value(durationMs),
          errorCode: Value(errorCode),
        ),
      );

  /// 写入一条运行明细（任务详情用）。
  @override
  Future<void> recordItem(String runId, RunItem item) => upsertItem(
    runId: runId,
    relPath: item.relPath,
    action: item.action.name,
    status: item.status.name,
    bytes: item.size,
    mtime: item.modified?.toUtc().millisecondsSinceEpoch,
    durationMs: item.durationMs,
    errorCode: item.errorCode,
  );

  /// 某次运行的文件明细，按路径排序（列表要稳定，不能随插入顺序抖动）。
  Future<List<RunItem>> listItems(String runId) async {
    final rows =
        await (_db.select(_db.runItemRows)
              ..where((row) => row.runId.equals(runId))
              ..orderBy([(row) => OrderingTerm.asc(row.relPath)]))
            .get();
    return [
      for (final row in rows)
        RunItem(
          relPath: row.relPath,
          action: _actionOf(row.action),
          status: _statusOf(row.status),
          size: row.bytes,
          modified: row.mtime == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(row.mtime!, isUtc: true),
          errorCode: row.errorCode,
          durationMs: row.durationMs,
        ),
    ];
  }

  static RunItemAction _actionOf(String value) => switch (value) {
    'delete' => RunItemAction.delete,
    'modify' => RunItemAction.modify,
    _ => RunItemAction.add,
  };

  static RunItemStatus _statusOf(String value) => switch (value) {
    'ok' => RunItemStatus.ok,
    'failed' => RunItemStatus.failed,
    'skipped' => RunItemStatus.skipped,
    _ => RunItemStatus.pending,
  };

  RunRowsCompanion _toCompanion(RunRecord record) => RunRowsCompanion(
    id: Value(record.id),
    taskId: Value(record.taskId),
    status: Value(record.status.name),
    phase: Value(record.phase.name),
    startedAt: Value(record.startedAt.toUtc().millisecondsSinceEpoch),
    finishedAt: Value(record.finishedAt?.toUtc().millisecondsSinceEpoch),
    plannedFiles: Value(record.plannedFiles),
    plannedBytes: Value(record.plannedBytes),
    doneFiles: Value(record.doneFiles),
    doneBytes: Value(record.doneBytes),
    deletedFiles: Value(record.deletedFiles),
    skippedFiles: Value(record.skippedFiles),
    errorCode: Value(record.error?.code),
    errorMessage: Value(record.error?.message),
    checkpointJson: Value(jsonEncode(record.checkpoint)),
  );

  RunRecord _toRecord(RunRow row) {
    final checkpointJson = row.checkpointJson;
    return RunRecord(
      id: row.id,
      taskId: row.taskId,
      status: RunStatus.values.byName(row.status),
      phase: RunPhase.values.byName(row.phase),
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        row.startedAt,
        isUtc: true,
      ),
      finishedAt: row.finishedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row.finishedAt!, isUtc: true),
      plannedFiles: row.plannedFiles,
      plannedBytes: row.plannedBytes,
      doneFiles: row.doneFiles,
      doneBytes: row.doneBytes,
      deletedFiles: row.deletedFiles,
      skippedFiles: row.skippedFiles,
      error: row.errorCode == null
          ? null
          : AppErrorSummary(code: row.errorCode!, message: row.errorMessage),
      checkpoint: checkpointJson == null
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(
              jsonDecode(checkpointJson) as Map<String, dynamic>,
            ),
    );
  }
}
