import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm, Value;

import '../../domain/models/compress_config.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/models/sync_direction.dart';
import '../../domain/models/task.dart';
import '../db/app_database.dart';
import '../services/target_resolver.dart';

/// Tasks 表仓储：行 ↔ 领域模型映射，JSON 列只承载任务级配置。
class TaskRepository {
  TaskRepository(this._db);

  final AppDatabase _db;

  Future<List<Task>> list() async {
    final query = _db.select(_db.taskRows)
      ..orderBy([
        (row) => OrderingTerm.asc(row.sortOrder),
        (row) => OrderingTerm.asc(row.createdAt),
      ]);
    final rows = await query.get();
    return [for (final row in rows) _toTask(row)];
  }

  Future<Task?> findById(String id) async {
    final row = await (_db.select(
      _db.taskRows,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toTask(row);
  }

  Future<bool> nameExists(String name, {String? exceptId}) async {
    final query = _db.selectOnly(_db.taskRows)
      ..addColumns([_db.taskRows.id])
      ..where(_db.taskRows.name.equals(name));
    final rows = await query.get();
    if (rows.isEmpty) return false;
    if (exceptId == null) return true;
    return rows.any((row) => row.read(_db.taskRows.id) != exceptId);
  }

  Future<void> insert(Task task) =>
      _db.into(_db.taskRows).insert(_toCompanion(task));

  Future<void> update(Task task) => (_db.update(
    _db.taskRows,
  )..where((row) => row.id.equals(task.id))).write(_toCompanion(task));

  Future<int> delete(String id) =>
      (_db.delete(_db.taskRows)..where((row) => row.id.equals(id))).go();

  /// 按传入顺序写回 [Task.sortOrder]（0 为列表顶部）。
  Future<void> reorder(List<String> idsInOrder) async {
    await _db.transaction(() async {
      for (var index = 0; index < idsInOrder.length; index++) {
        await (_db.update(_db.taskRows)
              ..where((row) => row.id.equals(idsInOrder[index])))
            .write(TaskRowsCompanion(sortOrder: Value(index.toDouble())));
      }
    });
  }

  Task _toTask(TaskRow row) {
    final compressJson = row.compressJson;
    // 三种目标都要原样还原：早先这里把 local 也折叠成 webdav，
    // 导致本地设备任务读回来变成 WebDavTarget，绝对目标路径被当成
    // 相对路径校验失败（task.invalid / task.remote.invalid）。
    final remoteKind = RemoteKind.values.firstWhere(
      (kind) => kind.name == row.remoteKind,
      orElse: () => RemoteKind.webdav,
    );
    return Task(
      id: row.id,
      name: row.name,
      description: row.description,
      direction: SyncDirection.values.byName(row.direction),
      mode: TransferMode.values.byName(row.mode),
      checksum: ChecksumPolicy.values.byName(row.checksum),
      local: row.localKind == LocalRootKind.saf.name
          ? LocalRoot.saf(row.localUri ?? row.localPath)
          : LocalRoot.path(row.localPath),
      compress: compressJson == null
          ? null
          : CompressConfig.fromJson(
              Map<String, dynamic>.from(jsonDecode(compressJson) as Map),
            ),
      remote: switch (remoteKind) {
        RemoteKind.webdav => WebDavTarget(
          remoteId: row.remoteId,
          path: row.remotePath,
        ),
        RemoteKind.lan => LanTarget(
          deviceId: row.remoteId,
          path: row.remotePath,
        ),
        RemoteKind.local => LocalTarget(path: row.remotePath),
      },
      concurrency: Concurrency(
        upload: row.uploadConcurrency,
        download: row.downloadConcurrency,
      ),
      deleteGuardEnabled: row.deleteGuard,
      maxDelete: row.maxDelete,
      modifyWindow: Duration(milliseconds: row.modifyWindowMs),
      sortOrder: row.sortOrder,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row.createdAt,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row.updatedAt,
        isUtc: true,
      ),
    );
  }

  TaskRowsCompanion _toCompanion(Task task) {
    final remote = task.remote;
    final remoteId = switch (remote) {
      WebDavTarget(:final remoteId) => remoteId,
      LanTarget(:final deviceId) => deviceId,
      LocalTarget() => localRemoteId,
    };
    return TaskRowsCompanion(
      id: Value(task.id),
      name: Value(task.name),
      description: Value(task.description),
      direction: Value(task.direction.name),
      mode: Value(task.mode.name),
      checksum: Value(task.checksum.name),
      localKind: Value(task.local.kind.name),
      localPath: Value(
        task.local.kind == LocalRootKind.saf ? '' : task.local.path,
      ),
      localUri: Value(
        task.local.kind == LocalRootKind.saf ? task.local.path : null,
      ),
      compressJson: Value(
        task.compress == null ? null : jsonEncode(task.compress!.toJson()),
      ),
      remoteKind: Value(remote.kind.name),
      remoteId: Value(remoteId),
      remotePath: Value(remote.path),
      uploadConcurrency: Value(task.concurrency.upload),
      downloadConcurrency: Value(task.concurrency.download),
      deleteGuard: Value(task.deleteGuardEnabled),
      maxDelete: Value(task.maxDelete),
      modifyWindowMs: Value(task.modifyWindow.inMilliseconds),
      sortOrder: Value(task.sortOrder),
      createdAt: Value(task.createdAt.toUtc().millisecondsSinceEpoch),
      updatedAt: Value(task.updatedAt.toUtc().millisecondsSinceEpoch),
    );
  }
}
