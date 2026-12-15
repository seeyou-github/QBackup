import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/data/backup/backup_service.dart';
import 'package:qbackup/data/local/compress_snapshot_database.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/repos/exclude_repository.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/data/repos/window_size_repository.dart';
import 'package:qbackup/domain/backup/bundle.dart';
import 'package:qbackup/domain/backup/snapshot_backup.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/models/window_size.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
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
  WindowSize? window,
  List<SnapshotBackup> snapshots = const [],
  Map<String, List<int>> syncSnapshots = const {},
}) => BackupBundle(
  manifest: BackupManifest(
    schemaVersion: BackupBundle.currentSchemaVersion,
    appVersion: '0.1.0',
    platform: 'windows',
    exportedAt: DateTime.utc(2026, 12, 2),
    scope: scope,
  ),
  settings: settings,
  window: window,
  remotes: remotes,
  tasks: tasks,
  excludes: excludes,
  snapshots: snapshots,
  syncSnapshots: syncSnapshots,
);

/// 写设置时失败一次的设置仓储：还原的最后一个域，用来验证整体回滚。
class _FailingSettings extends SettingsRepository {
  _FailingSettings(super.file);

  bool fail = true;

  @override
  Future<void> setString(String key, String value) {
    if (fail) {
      fail = false;
      throw StateError('injected settings failure');
    }
    return super.setString(key, value);
  }
}

void main() {
  late TaskRepository tasks;
  late RemoteRepository remotes;
  late ExcludeRepository excludes;
  late SettingsRepository settings;
  late WindowSizeRepository windowSize;
  late CompressSnapshotDatabase snapshotDb;
  late CompressTaskSnapshotStore snapshotStore;
  late BackupService service;

  setUp(() async {
    await resetTmpConfig();
    tasks = TaskRepository(tmpTasks());
    remotes = RemoteRepository(tmpRemotes());
    excludes = ExcludeRepository(tmpExcludes());
    settings = SettingsRepository(tmpSettings());
    windowSize = WindowSizeRepository(tmpConfigStore());
    snapshotDb = CompressSnapshotDatabase.inMemory();
    snapshotStore = CompressTaskSnapshotStore(snapshotDb);
    service = BackupService(
      tasks: tasks,
      remotes: remotes,
      excludes: excludes,
      settings: settings,
      windowSize: windowSize,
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

  test('collect 把顶层 window 段带进设置域，导出包里有 window.json', () async {
    await seed();
    await windowSize.save(const WindowSize(width: 1600, height: 900));

    final bundle = await service.collect();

    expect(bundle.window, const WindowSize(width: 1600, height: 900));
    expect(bundle.encodeFiles(), contains(BackupBundle.windowFile));
  });

  test('只取非设置域时，窗口尺寸不进包', () async {
    await seed();
    await windowSize.save(const WindowSize(width: 1600, height: 900));

    final bundle = await service.collect(scope: {BackupScope.tasks});

    expect(bundle.window, isNull);
    expect(bundle.encodeFiles(), isNot(contains(BackupBundle.windowFile)));
  });

  test('restore 把包里的窗口尺寸写回 settings.json 顶层', () async {
    await seed();
    await windowSize.save(const WindowSize(width: 1024, height: 768));

    await service.restore(
      _bundle(window: const WindowSize(width: 1920, height: 1080)),
    );

    expect(
      await windowSize.load(),
      const WindowSize(width: 1920, height: 1080),
    );
  });

  test('旧包没有窗口尺寸时保留本机值', () async {
    await seed();
    await windowSize.save(const WindowSize(width: 1280, height: 720));

    await service.restore(_bundle());

    expect(await windowSize.load(), const WindowSize(width: 1280, height: 720));
  });

  test('collect 按 scope 只取需要的域', () async {
    await seed();

    final bundle = await service.collect(scope: {BackupScope.tasks});

    expect(bundle.tasks, hasLength(1));
    expect(bundle.remotes, isEmpty);
    expect(bundle.settings, isEmpty);
    expect(bundle.excludes.isEmpty, isTrue);
  });

  test('备份包带上压缩任务快照，并绑定任务名与快照时间', () async {
    await seed();
    final at = DateTime.utc(2026, 12, 2, 8, 30);
    await snapshotStore.save('t1', _snapshot(), updatedAt: at);

    final bundle = await service.collect();

    expect(bundle.manifest.covers(BackupScope.compressSnapshot), isTrue);
    final item = bundle.snapshots.single;
    expect(item.taskId, 't1');
    expect(item.taskName, '照片备份');
    expect(item.updatedAt, at);
    expect(item.snapshot.files.keys, ['photos/a.jpg']);
    // 快照是包里的一个独立文件，不只是内存字段。
    expect(bundle.encodeFiles(), contains(BackupBundle.snapshotFile));
  });

  test('只剩快照、任务已不存在时，这份快照不进包', () async {
    await snapshotStore.save('t-ghost', _snapshot());

    final bundle = await service.collect();

    expect(bundle.snapshots, isEmpty);
  });

  test('包里更新的快照覆盖本地较旧的快照', () async {
    await seed();
    await snapshotStore.save(
      't1',
      _snapshot(name: 'photos/old.jpg'),
      updatedAt: DateTime.utc(2026, 12, 2),
    );
    final bundle = await service.collect();

    // 本地这份更旧（11 月），应被包里的盖掉
    await snapshotStore.save(
      't1',
      _snapshot(name: 'photos/local.jpg'),
      updatedAt: DateTime.utc(2026, 11, 1),
    );

    final result = await service.restore(bundle);

    expect(result.snapshots, 1);
    expect((await snapshotStore.load('t1'))!.files.keys, ['photos/old.jpg']);
  });

  test('本地快照比包里的新时，不覆盖', () async {
    await seed();
    await snapshotStore.save(
      't1',
      _snapshot(name: 'photos/backup.jpg'),
      updatedAt: DateTime.utc(2026, 12, 1),
    );
    final bundle = await service.collect();

    await snapshotStore.save(
      't1',
      _snapshot(name: 'photos/local.jpg'),
      updatedAt: DateTime.utc(2026, 12, 3),
    );
    // 另一个任务的快照：合并语义下必须保留
    await snapshotStore.save(
      't9',
      _snapshot(name: 'other/b.jpg'),
      updatedAt: DateTime.utc(2026, 12, 3),
    );

    final result = await service.restore(bundle);

    expect(result.snapshots, 0);
    expect((await snapshotStore.load('t1'))!.files.keys, ['photos/local.jpg']);
    expect(await snapshotStore.load('t9'), isNotNull);
  });

  test('包里快照对应不到任务时丢弃，不留孤儿记录', () async {
    await seed();

    final orphan = _bundle(
      tasks: const [],
      snapshots: [
        SnapshotBackup(
          taskId: 'ghost',
          taskName: '幽灵任务',
          updatedAt: DateTime.utc(2026, 12, 2),
          snapshot: _snapshot(),
        ),
      ],
    );

    final result = await service.restore(orphan);

    expect(result.snapshots, 0);
    expect(await snapshotStore.load('ghost'), isNull);
  });

  test('包里没有快照域时不动本地快照', () async {
    await seed();
    await snapshotStore.save('t1', _snapshot());

    await service.restore(
      _bundle(scope: {BackupScope.tasks}, tasks: [_task()]),
    );

    expect((await snapshotStore.load('t1'))!.files, isNotEmpty);
  });

  test('restore 合并：本地多余数据保留，包内数据写入或覆盖', () async {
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

    // 任务、远端、排除规则都是合并：本地那份留着，包里的并进来。
    expect((await tasks.list()).map((task) => task.id).toSet(), {'t1', 't9'});
    expect((await remotes.list()).map((item) => item.id).toSet(), {'r1', 'r9'});
    expect((await excludes.load()).dirs.toSet(), {'cache', 'node_modules'});
    expect((await excludes.load()).files, ['*.tmp']);
    // 设置仍是覆盖：包里没有的键被清掉。
    expect((await settings.readAll())['obsolete.key'], isNull);
    expect((await settings.readAll())['verify.mode'], 'fast');
  });

  test('restore 只处理包里声明过的域', () async {
    await seed();

    await service.restore(
      _bundle(
        scope: {BackupScope.excludes},
        excludes: const ExcludeRuleSet(dirs: ['node_modules']),
      ),
    );

    // excludes 合并：本地的 cache/*.tmp 留着，包里的并进来；其它域不动
    expect((await excludes.load()).dirs.toSet(), {'cache', 'node_modules'});
    expect((await tasks.list()).single.id, 't1');
    expect((await remotes.list()).single.id, 'r1');
    expect((await settings.readAll())['verify.mode'], 'strict');
  });

  test('restore 同步快照：版本/时间新的覆盖旧的，旧的保留本地', () async {
    const target = SyncSnapshotTarget(
      kind: 'webdav',
      name: 'NAS',
      path: 'backup',
    );
    SyncSnapshot snapshot(DateTime at, String md5) => SyncSnapshot(
      generatedAt: at,
      target: target,
      files: {'a.txt': SyncEntry(size: 3, md5: md5)},
    );

    final dir = await AppPaths.syncSnapshots();
    await dir.create(recursive: true);
    final local = File('${dir.path}/远程_NAS_backup.json');
    await local.writeAsString(
      snapshot(DateTime.utc(2026, 12, 1), 'local').encodeJson(),
    );

    final newer = await service.restore(
      _bundle(
        scope: {BackupScope.syncSnapshot},
        syncSnapshots: {
          '远程_NAS_backup.json': utf8.encode(
            snapshot(DateTime.utc(2026, 12, 3), 'newer').encodeJson(),
          ),
        },
      ),
    );
    expect(newer.syncSnapshots, 1);
    expect(
      SyncSnapshot.decodeJson(await local.readAsBytes()).files['a.txt']!.md5,
      'newer',
    );

    // 包里更旧的同名快照不能把刚还原的新账本盖回去。
    final older = await service.restore(
      _bundle(
        scope: {BackupScope.syncSnapshot},
        syncSnapshots: {
          '远程_NAS_backup.json': utf8.encode(
            snapshot(DateTime.utc(2026, 11, 1), 'older').encodeJson(),
          ),
        },
      ),
    );
    expect(older.syncSnapshots, 0);
    expect(
      SyncSnapshot.decodeJson(await local.readAsBytes()).files['a.txt']!.md5,
      'newer',
    );

    // 还原替换快照时会把旁边的旧 journal 一起清掉，避免下次加载回放到新账本上。
    final journal = File('${local.path}.journal');
    await journal.writeAsString('{"t":"del","path":"a.txt"}\n');
    final again = await service.restore(
      _bundle(
        scope: {BackupScope.syncSnapshot},
        syncSnapshots: {
          '远程_NAS_backup.json': utf8.encode(
            snapshot(DateTime.utc(2026, 12, 4), 'latest').encodeJson(),
          ),
        },
      ),
    );
    expect(again.syncSnapshots, 1);
    expect(await journal.exists(), isFalse);
    expect(
      SyncSnapshot.decodeJson(await local.readAsBytes()).files['a.txt']!.md5,
      'latest',
    );
  });

  test('restore 失败时整体回滚，现有数据不变', () async {
    await seed();

    // 设置是还原的**最后一个**域：让它在这里炸掉，前面已经写进去的任务/远端
    // 必须被撤回到还原前的样子（以前靠 tasks.name 的 UNIQUE 约束制造异常，
    // 存储改成 JSON 文件后没有约束可撞了，改成显式注入失败）。
    final failing = BackupService(
      tasks: tasks,
      remotes: remotes,
      excludes: excludes,
      settings: _FailingSettings(tmpSettings()),
      windowSize: windowSize,
      snapshotStore: () async => snapshotStore,
      platform: 'windows',
      clock: () => DateTime.utc(2026, 12, 2, 9),
    );

    await expectLater(
      failing.restore(
        _bundle(
          tasks: [_task(id: 't9', name: '新任务')],
          settings: const {'verify.mode': 'fast'},
        ),
      ),
      throwsA(isA<Object>()),
    );

    expect((await tasks.list()).single.id, 't1');
    expect((await remotes.list()).single.id, 'r1');
    expect((await settings.readAll())['verify.mode'], 'strict');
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
