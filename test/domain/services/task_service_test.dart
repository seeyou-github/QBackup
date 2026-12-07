import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/task_service.dart';

import '../../support/tmp_config.dart';

Task buildTask({
  String id = '',
  String name = '照片备份',
  TransferMode mode = TransferMode.direct,
  SyncDirection direction = SyncDirection.localToRemoteSync,
}) => Task(
  id: id,
  name: name,
  direction: direction,
  mode: mode,
  local: const LocalRoot.path('D:/Data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2000),
  updatedAt: DateTime.utc(2000),
);

Future<AppError> captureError(Future<Object?> Function() action) async {
  try {
    await action();
  } on AppError catch (error) {
    return error;
  }
  fail('expected AppError');
}

void main() {
  late TaskRepository repo;
  late TaskServiceImpl service;
  late DateTime current;
  var sequence = 0;

  setUp(() async {
    await resetTmpConfig();
    repo = TaskRepository(tmpTasks());
    current = DateTime.utc(2026, 3, 1, 12);
    sequence = 0;
    service = TaskServiceImpl(
      repo,
      clock: () => current,
      idGenerator: () => 'gen-${++sequence}',
    );
  });

  test('创建时补 id 并写入时间戳', () async {
    final created = await service.create(buildTask());

    expect(created.id, 'gen-1');
    expect(created.createdAt, current);
    expect(created.updatedAt, current);
    final stored = await repo.findById('gen-1');
    expect(stored!.toJson(), created.toJson());
  });

  test('创建保留显式 id', () async {
    final created = await service.create(buildTask(id: 'custom'));
    expect(created.id, 'custom');
  });

  test('创建校验失败抛出首个错误码', () async {
    final error = await captureError(
      () => service.create(buildTask(name: ' ')),
    );
    expect(error.code, 'task.name.empty');
    expect(error.category, AppErrorCategory.config);
    expect(await repo.list(), isEmpty);
  });

  test('名称重复时拒绝创建', () async {
    await service.create(buildTask(name: '日记'));

    final error = await captureError(
      () => service.create(buildTask(name: '日记')),
    );
    expect(error.code, 'task.name.duplicate');
    expect(await repo.list(), hasLength(1));
  });

  test('更新不存在的任务抛出 notFound', () async {
    final error = await captureError(
      () => service.update(buildTask(id: 'missing')),
    );
    expect(error.code, 'task.notFound');
  });

  test('更新保留创建时间并刷新更新时间', () async {
    final created = await service.create(buildTask());
    current = current.add(const Duration(minutes: 5));

    final updated = await service.update(created.copyWith(name: '新名字'));

    expect(updated.createdAt, created.createdAt);
    expect(updated.updatedAt, current);
    expect((await repo.findById(updated.id))!.name, '新名字');
  });

  test('更新时名称唯一（排除自身）', () async {
    await service.create(buildTask(name: 'A'));
    final second = await service.create(buildTask(name: 'B'));

    final error = await captureError(
      () => service.update(second.copyWith(name: 'A')),
    );
    expect(error.code, 'task.name.duplicate');

    final renamed = await service.update(second.copyWith(name: 'B'));
    expect(renamed.name, 'B');
  });

  test('更新同样执行字段校验', () async {
    final created = await service.create(buildTask());
    final error = await captureError(
      () => service.update(created.copyWith(name: 'a' * 41)),
    );
    expect(error.code, 'task.name.tooLong');
  });

  test('压缩模式校验错误透传', () async {
    final error = await captureError(
      () => service.create(
        buildTask(
          mode: TransferMode.compress,
          direction: SyncDirection.remoteToLocalSync,
        ),
      ),
    );
    expect(error.code, 'task.compress.remoteToLocal');
  });

  test('删除不存在报错，存在则移除', () async {
    final created = await service.create(buildTask());

    await service.delete(created.id);
    expect(await repo.list(), isEmpty);

    final error = await captureError(() => service.delete(created.id));
    expect(error.code, 'task.notFound');
  });

  test('删除任务时回调清理快照', () async {
    final cleaned = <String>[];
    final withCleanup = TaskServiceImpl(
      repo,
      clock: () => current,
      idGenerator: () => 'gen-${++sequence}',
      onDeleted: (id) async => cleaned.add(id),
    );
    final created = await withCleanup.create(buildTask());

    await withCleanup.delete(created.id);

    expect(cleaned, [created.id]);
    expect(await repo.list(), isEmpty);
  });

  test('快照清理失败不影响删除结果', () async {
    final withCleanup = TaskServiceImpl(
      repo,
      onDeleted: (id) async => throw StateError('快照库打不开'),
    );
    final created = await withCleanup.create(buildTask());

    await withCleanup.delete(created.id);

    expect(await repo.list(), isEmpty);
  });

  test('重排按传入顺序生效', () async {
    final a = await service.create(buildTask(name: 'A'));
    final b = await service.create(buildTask(name: 'B'));
    final c = await service.create(buildTask(name: 'C'));

    await service.reorder([c.id, a.id, b.id]);

    final ids = [for (final task in await service.list()) task.id];
    expect(ids, [c.id, a.id, b.id]);
  });
}
