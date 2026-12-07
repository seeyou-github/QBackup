import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/backup/backup_service.dart';
import 'package:qbackup/data/local/compress_snapshot_database.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/repos/exclude_repository.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/backup/bundle.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

import '../../support/tmp_config.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
  ),
);

Task _task({String id = 't1', String name = '照片备份'}) => Task(
  id: id,
  name: name,
  direction: SyncDirection.localToRemoteSync,
  checksum: ChecksumPolicy.sha256,
  local: const LocalRoot.path('D:/Photos'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

CompressTaskSnapshot _snapshot({String name = 'photos/a.jpg'}) =>
    CompressTaskSnapshot(
      files: {
        name: SnapshotFile(
          size: 12,
          modified: DateTime.utc(2026, 12, 1),
          checksum: 'abc',
        ),
      },
      archives: const {
        'photos.zip': SnapshotArchive(
          name: 'photos.zip',
          rootRelPath: 'photos',
          size: 99,
          checksum: 'def',
        ),
      },
      checksumPolicy: 'size',
    );

BackupBundle _bundle({
  Set<BackupScope> scope = BackupService.allScopes,
  List<Task> tasks = const [],
  List<RemoteConfig> remotes = const [],
  ExcludeRuleSet excludes = const ExcludeRuleSet(),
  Map<String, String> settings = const {},
}) => BackupBundle(
  manifest: BackupManifest(
    schemaVersion: BackupBundle.currentSchemaVersion,
    appVersion: '0.1.0',
    platform: 'windows',
    exportedAt: DateTime.utc(2026, 12, 2),
    scope: scope,
  ),
  settings: settings,
  remotes: remotes,
  tasks: tasks,
  excludes: excludes,
);

void main() {
  late TaskRepository tasks;
  late RemoteRepository remotes;
  late ExcludeRepository excludes;
  late SettingsRepository settings;
  late CompressSnapshotDatabase snapshotDb;
  late CompressTaskSnapshotStore snapshotStore;
  late BackupService service;

  setUp(() async {
    await resetTmpConfig();
    tasks = TaskRepository(tmpTasks());
    remotes = RemoteRepository(tmpRemotes());
    excludes = ExcludeRepository(tmpExcludes());
    settings = SettingsRepository(tmpSettings());
    snapshotDb = CompressSnapshotDatabase.inMemory();
    snapshotStore = CompressTaskSnapshotStore(snapshotDb);
    service = BackupService(
      tasks: tasks,
      remotes: remotes,
      excludes: excludes,
      settings: settings,
      snapshotStore: () async => snapshotStore,
      platform: 'windows',
      clock: () => DateTime.utc(2026, 12, 2, 9),
    );
  });

  tearDown(() => snapshotDb.close());

  Future<void> seed() async {
    await remotes.save(_remote);
    await tasks.insert(_task());
    await excludes.replaceAll(
      const ExcludeRuleSet(dirs: ['cache'], files: ['*.tmp']),
    );
    await settings.setString('verify.mode', 'strict');
  }

  test('collect 汇总全部数据域', () async {
    await seed();

    final bundle = await service.collect();

    expect(bundle.manifest.platform, 'windows');
    expect(bundle.manifest.exportedAt, DateTime.utc(2026, 12, 2, 9));
    expect(bundle.tasks.single.id, 't1');
    expect(bundle.remotes.single.id, 'r1');
    expect(bundle.excludes.dirs, ['cache']);
    expect(bundle.settings['verify.mode'], 'strict');
  });

  test('collect 按 scope 只取需要的域', () async {
    await seed();

    final bundle = await service.collect(scope: {BackupScope.tasks});

    expect(bundle.tasks, hasLength(1));
    expect(bundle.remotes, isEmpty);
    expect(bundle.settings, isEmpty);
    expect(bundle.excludes.isEmpty, isTrue);
  });

  test('备份包带上压缩任务快照', () async {
    await seed();
    await snapshotStore.save('t1', _snapshot());

    final bundle = await service.collect();

    expect(bundle.manifest.covers(BackupScope.compressSnapshot), isTrue);
    expect(bundle.snapshots.keys, ['t1']);
    expect(bundle.snapshots['t1']!.files.keys, ['photos/a.jpg']);
    // 快照是包里的一个独立文件，不只是内存字段。
    expect(bundle.encodeFiles(), contains(BackupBundle.snapshotFile));
  });

  test('还原用包里的快照整体覆盖本地快照', () async {
    await seed();
    await snapshotStore.save('t1', _snapshot());
    final bundle = await service.collect();

    // 本地改成另一个任务：还原后它必须消失。
    await snapshotStore.delete('t1');
    await snapshotStore.save('t9', _snapshot(name: 'other/b.jpg'));

    final result = await service.restore(bundle);

    expect(result.snapshots, 1);
    final all = await snapshotStore.loadAll();
    expect(all.keys, ['t1']);
    expect(all['t1']!.files.keys, ['photos/a.jpg']);
    expect(await snapshotStore.load('t9'), isNull);
  });

  test('包里没有快照域时不动本地快照', () async {
    await seed();
    await snapshotStore.save('t1', _snapshot());

    await service.restore(
      _bundle(scope: {BackupScope.tasks}, tasks: [_task()]),
    );

    expect((await snapshotStore.load('t1'))!.files, isNotEmpty);
  });

  test('restore 全量替换：多余数据被清掉，包内数据写入', () async {
    await seed();
    await settings.setString('obsolete.key', 'x');

    final result = await service.restore(
      _bundle(
        tasks: [_task(id: 't9', name: '新任务')],
        remotes: const [
          RemoteConfig(
            id: 'r9',
            name: '新设备',
            kind: RemoteKind.webdav,
            webdav: WebDavRemoteConfig(url: 'https://new.example.com/dav/'),
          ),
        ],
        excludes: const ExcludeRuleSet(dirs: ['node_modules']),
        settings: const {'verify.mode': 'fast'},
      ),
    );

    expect(result.tasks, 1);
    expect(result.remotes, 1);
    expect(result.excludeRules, 1);
    expect(result.settings, 1);

    expect((await tasks.list()).single.id, 't9');
    expect((await remotes.list()).single.id, 'r9');
    expect((await excludes.load()).dirs, ['node_modules']);
    expect((await settings.readAll())['obsolete.key'], isNull);
    expect((await settings.readAll())['verify.mode'], 'fast');
  });

  test('restore 只处理包里声明过的域', () async {
    await seed();

    await service.restore(_bundle(scope: {BackupScope.excludes}));

    // excludes 被清空，任务/远端/设置保持不变
    expect((await excludes.load()).isEmpty, isTrue);
    expect((await tasks.list()).single.id, 't1');
    expect((await remotes.list()).single.id, 'r1');
    expect((await settings.readAll())['verify.mode'], 'strict');
  });

  test('restore 失败时整体回滚，现有数据不变', () async {
    await seed();

    // 两个同名任务会撞 tasks.name 的 UNIQUE 约束，触发事务内异常
    final broken = _bundle(
      tasks: [
        _task(id: 't8', name: '重复名'),
        _task(id: 't9', name: '重复名'),
      ],
    );

    await expectLater(service.restore(broken), throwsA(isA<Object>()));

    expect((await tasks.list()).single.id, 't1');
    expect((await remotes.list()).single.id, 'r1');
  });

  test('缺口令的远端被列出来', () async {
    await seed();

    final result = await service.restore(
      _bundle(
        remotes: const [
          RemoteConfig(
            id: 'r9',
            name: '新设备',
            kind: RemoteKind.webdav,
            webdav: WebDavRemoteConfig(url: 'https://new.example.com/dav/'),
          ),
        ],
      ),
    );

    expect(result.remotesMissingCredentials, ['r9']);

    // 包里带上密文，就不算缺口令了。
    final again = await service.restore(
      _bundle(
        remotes: [
          RemoteConfig(
            id: 'r9',
            name: '新设备',
            kind: RemoteKind.webdav,
            webdav: WebDavRemoteConfig(
              url: 'https://new.example.com/dav/',
              passwordSealed: sealField('secret'),
            ),
          ),
        ],
      ),
    );
    expect(again.remotesMissingCredentials, isEmpty);
  });

  test('collect → restore 往返保持一致', () async {
    await seed();
    final snapshot = await service.collect();

    // 清空
    for (final task in await tasks.list()) {
      await tasks.delete(task.id);
    }
    for (final remote in await remotes.list()) {
      await remotes.delete(remote.id);
    }
    await excludes.replaceAll(const ExcludeRuleSet());
    for (final key in (await settings.readAll()).keys) {
      await settings.remove(key);
    }

    await service.restore(snapshot);

    expect((await tasks.list()).single.id, 't1');
    expect((await remotes.list()).single.id, 'r1');
    expect((await excludes.load()).dirs, ['cache']);
    expect((await settings.readAll())['verify.mode'], 'strict');
  });

  group('内部簿记键', () {
    test('collect 不把自动备份状态与远端健康写进包', () async {
      await seed();
      await settings.setString('backup.state.lastAt', '2026-12-02T09:00:00Z');
      await settings.setString('backup.state.digest', 'abc');
      await settings.setString('remote.lastSeen.r1', '2026-12-02T09:00:00Z');

      final bundle = await service.collect();

      expect(bundle.settings.containsKey('backup.state.lastAt'), isFalse);
      expect(bundle.settings.containsKey('backup.state.digest'), isFalse);
      expect(bundle.settings.containsKey('remote.lastSeen.r1'), isFalse);
      expect(bundle.settings['verify.mode'], 'strict');
    });

    test('摘要不含内部簿记，写入它们不会改变摘要', () async {
      await seed();
      final before = (await service.collect()).digest;

      await settings.setString('backup.state.lastAt', '2026-12-02T09:00:00Z');
      await settings.setString('backup.state.digest', 'abc');

      expect((await service.collect()).digest, before);
    });

    test('restore 不删除内部簿记键', () async {
      await seed();
      await settings.setString('backup.state.digest', 'keep-me');

      await service.restore(_bundle(settings: const {'verify.mode': 'fast'}));

      final all = await settings.readAll();
      expect(all['backup.state.digest'], 'keep-me');
      expect(all['verify.mode'], 'fast');
    });
  });
}
