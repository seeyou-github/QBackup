import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/backup/webdav_backup.dart';
import 'package:qbackup/domain/backup/bundle.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

class _FakeStore extends FakeRemoteService {
  final Map<String, List<int>> files = {};
  final Map<String, DateTime> modified = {};
  final List<String> uploads = [];
  final List<String> deletes = [];

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    uploads.add(remotePath);
    files[remotePath] = await File(localPath).readAsBytes();
    modified[remotePath] = DateTime.utc(2026, 12, 2);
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
      throw const AppError(AppErrorCategory.config, code: 'webdav.notFound');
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
            modified: modified[entry.key],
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

BackupBundle _bundle({DateTime? at, String platform = 'windows'}) =>
    BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: platform,
        // 用本地时间：文件名按 toLocal() 写，传 UTC 会让断言依赖跑测机器时区
        // （本地 UTC+8 得 17:30，CI 的 UTC runner 得 09:30）。
        exportedAt: at ?? DateTime(2026, 12, 2, 9, 30, 15),
        scope: {BackupScope.settings},
      ),
      settings: const {'verify.mode': 'fast'},
    );

void main() {
  late _FakeStore service;
  late WebDavBackupStore store;

  setUp(() {
    service = _FakeStore();
    store = WebDavBackupStore(
      service: service,
      remote: _remote,
      rootPath: 'config/backups',
      removeFile: (cfg, path) async {
        service.deletes.add(path);
        service.files.remove(path);
      },
      clock: () => DateTime.utc(2026, 12, 2, 10),
    );
  });

  test('手动备份文件名格式为 Sync_<平台>_<年-月-日_时-分-秒>.zip', () {
    expect(
      WebDavBackupStore.fileNameFor(
        platform: 'windows',
        at: DateTime(2026, 12, 2, 9, 30, 15),
      ),
      'Sync_windows_2026-12-02_09-30-15.zip',
    );
  });

  test('自动备份文件名固定为 Sync_AutoBackup_<平台>.zip', () {
    expect(
      WebDavBackupStore.autoFileNameFor('android'),
      'Sync_AutoBackup_android.zip',
    );
  });

  test('新命名不含冒号；本地名仍把旧版冒号换成短横', () {
    const name = 'QBackup_windows_2026-12-02_09-30-15.zip';
    expect(WebDavBackupStore.localNameFor(name), name);
    expect(
      WebDavBackupStore.localNameFor('windows_2026-12-02_09:30:15.zip'),
      'windows_2026-12-02_09-30-15.zip',
    );
  });

  test('parse 识别手动备份并解析平台与时间', () {
    final entry = WebDavBackupStore.parse(
      const RemoteEntry(
        path: 'config/backups/Sync_android_2026-12-02_09-30-15.zip',
        isDirectory: false,
        size: 42,
      ),
    )!;

    expect(entry.platform, 'android');
    expect(entry.exportedAt, DateTime(2026, 12, 2, 9, 30, 15));
    expect(entry.isAuto, isFalse);
    expect(entry.size, 42);
  });

  test('parse 兼容旧版 Backup_ 手动备份与自动备份命名', () {
    final manual = WebDavBackupStore.parseName(
      name: 'Backup_android_2026-12-02_09-30-15.zip',
      path: 'config/backups/Backup_android_2026-12-02_09-30-15.zip',
    )!;
    expect(manual.platform, 'android');
    expect(manual.exportedAt, DateTime(2026, 12, 2, 9, 30, 15));

    final auto = WebDavBackupStore.parseName(
      name: 'Backup_AutoBackup_windows.zip',
      path: 'config/backups/Backup_AutoBackup_windows.zip',
    )!;
    expect(auto.isAuto, isTrue);
    expect(auto.platform, 'windows');
  });

  test('parse 也接受旧版 <平台>_<时间>.zip 命名', () {
    for (final name in [
      'windows_2026-12-02_09:30:15.zip',
      'windows_2026-12-02_09-30-15.zip',
    ]) {
      final entry = WebDavBackupStore.parseName(
        name: name,
        path: '/tmp/$name',
      )!;
      expect(entry.platform, 'windows');
      expect(entry.exportedAt, DateTime(2026, 12, 2, 9, 30, 15));
    }
  });

  test('parse 识别固定名自动备份（带平台）', () {
    final entry = WebDavBackupStore.parse(
      const RemoteEntry(
        path: 'config/backups/Sync_AutoBackup_windows.zip',
        isDirectory: false,
      ),
    )!;

    expect(entry.isAuto, isTrue);
    expect(entry.platform, 'windows');
    expect(entry.exportedAt, isNull);
  });

  test('parse 兼容旧版 <平台>_QBackup_AutoBackup.zip', () {
    final entry = WebDavBackupStore.parseName(
      name: 'windows_QBackup_AutoBackup.zip',
      path: 'config/backups/windows_QBackup_AutoBackup.zip',
    )!;

    expect(entry.isAuto, isTrue);
    expect(entry.platform, 'windows');
    expect(entry.exportedAt, isNull);
  });

  test('parse 兼容旧版的 QBackup_* 命名', () {
    final manual = WebDavBackupStore.parseName(
      name: 'QBackup_windows_2026.12.02-09.30.15.zip',
      path: 'config/backups/QBackup_windows_2026.12.02-09.30.15.zip',
    )!;
    expect(manual.platform, 'windows');
    expect(manual.exportedAt, DateTime.utc(2026, 12, 2, 9, 30, 15));

    final auto = WebDavBackupStore.parseName(
      name: 'QBackup_Auto.zip',
      path: 'config/backups/QBackup_Auto.zip',
    )!;
    expect(auto.isAuto, isTrue);
  });

  test('parse 忽略无关文件', () {
    expect(
      WebDavBackupStore.parse(
        const RemoteEntry(path: 'config/backups/notes.txt', isDirectory: false),
      ),
      isNull,
    );
    expect(
      WebDavBackupStore.parse(
        const RemoteEntry(
          path: 'config/backups/windows_broken.zip',
          isDirectory: false,
        ),
      ),
      isNull,
    );
  });

  test('上传后可从远端解回同一份配置', () async {
    final entry = await store.upload(_bundle());

    expect(entry.name, 'Sync_windows_2026-12-02_09-30-15.zip');
    expect(service.uploads, ['config/backups/${entry.name}']);

    final restored = await store.download(entry);
    expect(restored.settings, {'verify.mode': 'fast'});
    expect(restored.manifest.platform, 'windows');
  });

  test('自动备份写固定名并覆盖同名文件', () async {
    await store.upload(_bundle(), auto: true);
    final entry = await store.upload(_bundle(), auto: true);

    expect(entry.name, 'Sync_AutoBackup_windows.zip');
    expect(entry.platform, 'windows');
    expect(entry.isAuto, isTrue);
    expect(service.uploads, [
      'config/backups/Sync_AutoBackup_windows.zip',
      'config/backups/Sync_AutoBackup_windows.zip',
    ]);
    expect(service.files.keys, hasLength(1));
  });

  test('提供 move 时先写 .tmp 再原子替换', () async {
    final moved = <String>[];
    final atomic = WebDavBackupStore(
      service: service,
      remote: _remote,
      rootPath: 'config/backups',
      move: (cfg, from, to) async => moved.add('$from -> $to'),
      removeFile: (cfg, path) async {
        service.deletes.add(path);
        service.files.remove(path);
      },
    );

    await atomic.upload(_bundle());

    expect(moved, [
      'config/backups/Sync_windows_2026-12-02_09-30-15.zip.tmp -> '
          'config/backups/Sync_windows_2026-12-02_09-30-15.zip',
    ]);
  });

  test('带口令上传：正确口令可解，错误口令判为 auth', () async {
    final entry = await store.upload(_bundle(), password: 'p@ss');

    expect(
      (await store.download(entry, password: 'p@ss')).settings,
      isNotEmpty,
    );
    await expectLater(
      store.download(entry, password: 'wrong'),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'bundle.password',
        ),
      ),
    );
  });

  test('list 按时间倒序，自动备份也在列表里', () async {
    await store.upload(_bundle(at: DateTime.utc(2026, 12, 1, 8)));
    await store.upload(_bundle(at: DateTime.utc(2026, 12, 2, 8)));
    await store.upload(_bundle(), auto: true);

    final entries = await store.list();

    expect(entries, hasLength(3));
    // 文件名里的时间按本机时区写，解析回来也是本地时间。
    expect(entries.first.exportedAt, DateTime.utc(2026, 12, 2, 8).toLocal());
    expect(entries.last.exportedAt, DateTime.utc(2026, 12, 1, 8).toLocal());
    expect(entries.where((entry) => entry.isAuto), hasLength(1));
  });

  test('prune 只保留最近 N 份，自动备份不动', () async {
    for (var day = 1; day <= 4; day++) {
      await store.upload(_bundle(at: DateTime.utc(2026, 12, day, 8)));
    }
    await store.upload(_bundle(), auto: true);

    final removed = await store.prune(keep: 2);

    expect(removed, hasLength(2));
    expect(removed.map((entry) => entry.exportedAt!.day), [2, 1]);
    expect(service.deletes, hasLength(2));
    expect(
      service.files.containsKey('config/backups/Sync_AutoBackup_windows.zip'),
      isTrue,
    );
    expect((await store.list()), hasLength(3));
  });

  test('prune 未超限时什么都不删', () async {
    await store.upload(_bundle());

    expect(await store.prune(keep: 10), isEmpty);
    expect(service.deletes, isEmpty);
  });

  test('未提供删除回调时明确报错', () async {
    final readOnly = WebDavBackupStore(
      service: service,
      remote: _remote,
      rootPath: 'config/backups',
    );
    await store.upload(_bundle());
    final entry = (await store.list()).single;

    await expectLater(
      readOnly.delete(entry),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'backup.delete.unsupported',
        ),
      ),
    );
  });
}
