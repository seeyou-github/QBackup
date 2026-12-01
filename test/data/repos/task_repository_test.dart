import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

Task buildTask({
  String id = 't1',
  String name = '照片备份',
  LocalRoot local = const LocalRoot.path('D:/Data'),
  CompressConfig? compress,
  RemoteTarget remote = const WebDavTarget(remoteId: 'r1', path: 'backup'),
  int maxDelete = 500,
  double sortOrder = 0,
  DateTime? createdAt,
}) => Task(
  id: id,
  name: name,
  description: '任务描述',
  direction: SyncDirection.localToRemoteSync,
  mode: compress == null ? TransferMode.direct : TransferMode.compress,
  checksum: ChecksumPolicy.sha256,
  local: local,
  compress: compress,
  remote: remote,
  concurrency: const Concurrency(upload: 5, download: 2),
  deleteGuardEnabled: false,
  maxDelete: maxDelete,
  modifyWindow: const Duration(milliseconds: 2000),
  sortOrder: sortOrder,
  createdAt: createdAt ?? DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 2),
);

void main() {
  late AppDatabase db;
  late TaskRepository repo;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    repo = TaskRepository(db);
  });
  tearDown(() => db.close());

  test('插入后可读回完整任务（直连）', () async {
    final task = buildTask();
    await repo.insert(task);

    final loaded = await repo.findById('t1');
    expect(loaded, isNotNull);
    expect(loaded!.toJson(), task.toJson());
  });

  test('SAF 本地根与压缩配置往返', () async {
    final task = buildTask(
      local: const LocalRoot.saf('content://tree/primary%3ADCIM'),
      compress: const CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'photos')],
        password: PasswordSpec(salt: 's', hash: 'h'),
        exclude: ExcludeRuleSet(dirs: ['cache'], files: ['*.log']),
      ),
      remote: const LanTarget(deviceId: 'd1', path: 'share'),
    );
    await repo.insert(task);

    final loaded = (await repo.list()).single;
    expect(loaded.local.kind, LocalRootKind.saf);
    expect(loaded.local.path, 'content://tree/primary%3ADCIM');
    expect(loaded.remote, isA<LanTarget>());
    expect((loaded.remote as LanTarget).deviceId, 'd1');
    expect(loaded.toJson(), task.toJson());
  });

  test('本地设备目标往返仍是 LocalTarget', () async {
    // 曾经把 local 折叠成 webdav，读回来绝对路径被当成相对路径校验失败。
    final task = buildTask(remote: const LocalTarget(path: 'D:/Download/Test'));
    await repo.insert(task);

    final loaded = await repo.findById('t1');
    expect(loaded!.remote, isA<LocalTarget>());
    expect(loaded.remote.path, 'D:/Download/Test');
    expect(loaded.validate(), isEmpty);
  });

  test('局域网设备目标往返仍是 LanTarget', () async {
    final task = buildTask(
      remote: const LanTarget(deviceId: 'd1', path: 'photos'),
    );
    await repo.insert(task);

    final loaded = await repo.findById('t1');
    expect(loaded!.remote, isA<LanTarget>());
    expect((loaded.remote as LanTarget).deviceId, 'd1');
  });

  test('列表按 sortOrder 升序、创建时间兜底', () async {
    await repo.insert(
      buildTask(
        id: 'late',
        name: '置底',
        sortOrder: 2,
        createdAt: DateTime.utc(2026, 1, 1),
      ),
    );
    await repo.insert(
      buildTask(
        id: 'second',
        name: '第二',
        sortOrder: 0,
        createdAt: DateTime.utc(2026, 1, 3),
      ),
    );
    await repo.insert(
      buildTask(
        id: 'first',
        name: '第一',
        sortOrder: 0,
        createdAt: DateTime.utc(2026, 1, 2),
      ),
    );

    final ids = [for (final task in await repo.list()) task.id];
    expect(ids, ['first', 'second', 'late']);
  });

  test('nameExists 忽略自身', () async {
    await repo.insert(buildTask(id: 'a', name: '同名'));
    await repo.insert(buildTask(id: 'b', name: '另一任务'));

    expect(await repo.nameExists('同名'), isTrue);
    expect(await repo.nameExists('同名', exceptId: 'a'), isFalse);
    expect(await repo.nameExists('不存在'), isFalse);
  });

  test('更新与删除', () async {
    await repo.insert(buildTask());
    final updated = buildTask(name: '改名', maxDelete: 50);
    await repo.update(updated);

    final loaded = (await repo.list()).single;
    expect(loaded.name, '改名');
    expect(loaded.maxDelete, 50);

    await repo.delete('t1');
    expect(await repo.list(), isEmpty);
    expect(await repo.findById('t1'), isNull);
  });

  test('reorder 按列表顺序写 sortOrder', () async {
    await repo.insert(buildTask(id: 'a', name: 'A'));
    await repo.insert(buildTask(id: 'b', name: 'B', sortOrder: 1));
    await repo.insert(buildTask(id: 'c', name: 'C', sortOrder: 2));

    await repo.reorder(['c', 'a', 'b']);
    final ids = [for (final task in await repo.list()) task.id];
    expect(ids, ['c', 'a', 'b']);
  });
}
