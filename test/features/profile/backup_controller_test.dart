import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/backup/local_bundle_store.dart';
import 'package:qbackup/data/repos/exclude_repository.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/backup/auto_backup_config.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/profile/backup_restore/application/backup_controller.dart';

import '../../support/fake_remote_service.dart';
import '../../support/tmp_config.dart';

class _FakeStore extends FakeRemoteService implements RemoteFileRemover {
  final Map<String, List<int>> files = {};
  final List<String> deletes = [];

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    deletes.add(path);
    files.remove(path);
  }

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    files[remotePath] = await File(localPath).readAsBytes();
    return super.upload(cfg, localPath, remotePath);
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final bytes = files[remotePath];
    if (bytes == null) {
      throw StateError('missing $remotePath');
    }
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
    return super.download(cfg, remotePath, localPath);
  }

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    final prefix = path.isEmpty ? '' : '$path/';
    return [
      for (final entry in files.entries)
        if (entry.key.startsWith(prefix) &&
            !entry.key.substring(prefix.length).contains('/'))
          RemoteEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
          ),
    ];
  }
}

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

Task _task({String id = 't1', String name = '照片备份'}) => Task(
  id: id,
  name: name,
  direction: SyncDirection.localToRemoteSync,
  checksum: ChecksumPolicy.size,
  local: const LocalRoot.path('D:/Photos'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  late _FakeStore remote;
  late Directory localDir;
  late ProviderContainer container;

  setUp(() async {
    await resetTmpConfig();
    remote = _FakeStore();
    localDir = await Directory.systemTemp.createTemp('backup_ctrl');
    await RemoteRepository(tmpJsonFile('remotes')).save(_remote);
    container = ProviderContainer(
      overrides: [
        remoteServiceProvider.overrideWithValue(remote),
        localBundleStoreProvider.overrideWith(
          (ref) async => LocalBundleStore(directory: localDir),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => localDir.delete(recursive: true));
  });

  Future<void> configureTarget() async {
    await container
        .read(autoBackupConfigProvider.notifier)
        .save(const AutoBackupConfig(remoteId: 'r1', path: 'config/backups'));
    container.invalidate(backupControllerProvider);
  }

  test('没有目标设备时提示 backup.target.missing', () async {
    await container.read(backupControllerProvider.future);

    await container.read(backupControllerProvider.notifier).backupNow();

    expect(
      container.read(backupControllerProvider).value?.errorCode,
      'backup.target.missing',
    );
  });

  test('备份到 WebDAV 后出现在历史里', () async {
    await TaskRepository(tmpJsonFile('tasks')).insert(_task());
    await configureTarget();
    await container.read(backupControllerProvider.future);

    await container.read(backupControllerProvider.notifier).backupNow();

    final state = container.read(backupControllerProvider).value!;
    expect(state.errorCode, isNull);
    expect(state.notice, 'backup.done');
    expect(state.remoteEntries, hasLength(1));
    expect(state.remoteEntries.single.path, contains('config/backups/'));
  });

  test('从远端备份还原会写回任务配置', () async {
    final tasks = TaskRepository(tmpJsonFile('tasks'));
    await tasks.insert(_task());
    await configureTarget();
    await container.read(backupControllerProvider.future);
    await container.read(backupControllerProvider.notifier).backupNow();
    final entry = container
        .read(backupControllerProvider)
        .value!
        .remoteEntries
        .single;

    // 清空后还原
    for (final task in await tasks.list()) {
      await tasks.delete(task.id);
    }
    await container.read(backupControllerProvider.notifier).restore(entry);

    final state = container.read(backupControllerProvider).value!;
    expect(state.errorCode, isNull);
    expect(state.notice, 'restore.done');
    expect(state.lastRestore!.tasks, 1);
    expect((await tasks.list()).single.name, '照片备份');
    expect(
      (await ExcludeRepository(tmpJsonFile('excludes')).load()).isEmpty,
      isTrue,
    );
  });

  test('导出到本地后可再从本地导入', () async {
    await TaskRepository(tmpJsonFile('tasks')).insert(_task());
    await configureTarget();
    await container.read(backupControllerProvider.future);

    await container.read(backupControllerProvider.notifier).exportLocal();

    var state = container.read(backupControllerProvider).value!;
    expect(state.notice, 'export.done');
    expect(state.localEntries, hasLength(1));

    for (final task in await TaskRepository(tmpJsonFile('tasks')).list()) {
      await TaskRepository(tmpJsonFile('tasks')).delete(task.id);
    }

    await container
        .read(backupControllerProvider.notifier)
        .importLocal(state.localEntries.single);

    state = container.read(backupControllerProvider).value!;
    expect(state.lastRestore!.tasks, 1);
    expect((await TaskRepository(tmpJsonFile('tasks')).list()).single.id, 't1');
  });

  test('删除远端历史后列表清空', () async {
    await configureTarget();
    await container.read(backupControllerProvider.future);
    await container.read(backupControllerProvider.notifier).backupNow();
    final entry = container
        .read(backupControllerProvider)
        .value!
        .remoteEntries
        .single;

    await container.read(backupControllerProvider.notifier).deleteRemote(entry);

    expect(
      container.read(backupControllerProvider).value!.remoteEntries,
      isEmpty,
    );
  });

  test('配置持久化到 Settings', () async {
    await container
        .read(autoBackupConfigProvider.notifier)
        .save(
          const AutoBackupConfig(
            enabled: true,
            remoteId: 'r1',
            path: 'cfg',
            keep: 3,
          ),
        );

    final all = await SettingsRepository(tmpJsonFile('settings')).readAll();
    expect(all['backup.auto.enabled'], 'true');
    expect(all['backup.auto.remoteId'], 'r1');
    expect(all['backup.auto.path'], 'cfg');
    expect(all['backup.auto.keep'], '3');
  });
}
