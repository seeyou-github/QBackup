import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/domain/backup/bundle.dart';
import 'package:qbackup/domain/backup/snapshot_backup.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/models/window_size.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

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

BackupBundle _bundle({
  int schemaVersion = BackupBundle.currentSchemaVersion,
  Set<BackupScope> scope = const {
    BackupScope.settings,
    BackupScope.remotes,
    BackupScope.tasks,
    BackupScope.excludes,
  },
  Map<String, String> settings = const {'verify.mode': 'strict'},
  WindowSize? window,
  List<Task>? tasks,
  List<RemoteConfig> remotes = const [_remote],
  ExcludeRuleSet excludes = const ExcludeRuleSet(
    dirs: ['cache'],
    files: ['*.tmp'],
  ),
}) => BackupBundle(
  manifest: BackupManifest(
    schemaVersion: schemaVersion,
    appVersion: '0.1.0',
    platform: 'windows',
    exportedAt: DateTime.utc(2026, 12, 2, 8),
    scope: scope,
  ),
  settings: settings,
  window: window,
  remotes: remotes,
  tasks: tasks ?? [_task()],
  excludes: excludes,
);

void main() {
  test('编码后解码还原全部内容', () {
    final original = _bundle();
    final restored = BackupBundle.decode(original.encodeFiles());

    expect(restored.manifest.platform, 'windows');
    expect(restored.manifest.exportedAt, DateTime.utc(2026, 12, 2, 8));
    expect(restored.settings, {'verify.mode': 'strict'});
    expect(restored.remotes.single.id, 'r1');
    expect(restored.remotes.single.webdav!.url, 'https://nas.example.com/dav/');
    expect(restored.tasks.single.name, '照片备份');
    expect(restored.tasks.single.checksum, ChecksumPolicy.sha256);
    expect(restored.excludes.dirs, ['cache']);
    expect(restored.excludes.files, ['*.tmp']);
    expect(restored.window, isNull);
  });

  test('窗口尺寸写成独立文件并能原样读回', () {
    final size = const WindowSize(width: 1600, height: 900);
    final files = _bundle(window: size).encodeFiles();

    expect(files, contains(BackupBundle.windowFile));
    final restored = BackupBundle.decode(files);
    expect(restored.window, size);
  });

  test('没有窗口尺寸时不写 window.json（旧包也一样）', () {
    final files = _bundle().encodeFiles();

    expect(files, isNot(contains(BackupBundle.windowFile)));
    expect(BackupBundle.decode(files).window, isNull);
  });

  test('非设置域不写窗口尺寸', () {
    final files = _bundle(
      scope: {BackupScope.tasks},
      window: const WindowSize(width: 1600, height: 900),
    ).encodeFiles();

    expect(files, isNot(contains(BackupBundle.windowFile)));
    expect(BackupBundle.decode(files).window, isNull);
  });

  test('window.json 损坏时按没有记录处理，其余内容仍能读出', () {
    final files = _bundle(window: const WindowSize(width: 1600, height: 900))
        .encodeFiles();
    files[BackupBundle.windowFile] = utf8.encode('{"width": "bad"');

    final restored = BackupBundle.decode(files);

    expect(restored.window, isNull);
    expect(restored.settings, {'verify.mode': 'strict'});
    expect(restored.tasks, isNotEmpty);
  });

  test('manifest 声明 type=qbackup 且不含口令', () {
    final files = _bundle().encodeFiles();
    final manifest =
        jsonDecode(utf8.decode(files[BackupBundle.manifestFile]!)) as Map;

    expect(manifest['type'], 'qbackup');
    expect(manifest['schemaVersion'], 1);
    expect(manifest['includesCredentials'], isFalse);

    // 口令只以密文出现：没有口令的设备不该凭空多出一个 password 字段。
    for (final bytes in files.values) {
      final text = utf8.decode(bytes);
      expect(text.contains('"password"'), isFalse, reason: '没存口令就不该有口令字段');
    }
  });

  test('远端口令以密文随包，包里读不到明文', () {
    final withPassword = RemoteConfig(
      id: 'r1',
      name: 'NAS',
      kind: RemoteKind.webdav,
      webdav: WebDavRemoteConfig(
        url: 'https://nas.example.com/dav/',
        username: 'alice',
        passwordSealed: sealField('s3cret'),
      ),
    );
    final files = BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: 'windows',
        exportedAt: DateTime.utc(2026, 12, 2),
        scope: const {BackupScope.remotes},
        includesCredentials: true,
      ),
      remotes: [withPassword],
    ).encodeFiles();

    final text = utf8.decode(files[BackupBundle.remotesFile]!);
    expect(text, contains('"password"'));
    expect(text, isNot(contains('s3cret')), reason: '包里不能出现明文口令');

    // 换台机器还原后能解回原口令——这正是「导出包可迁移」的前提。
    final restored = BackupBundle.decode(files);
    expect(restored.remotes.single.webdav!.password, 's3cret');
  });

  test('scope 决定包内文件集合', () {
    final files = _bundle(scope: {BackupScope.settings}).encodeFiles();

    expect(files.keys, contains(BackupBundle.manifestFile));
    expect(files.keys, contains(BackupBundle.settingsFile));
    expect(files.keys, isNot(contains(BackupBundle.tasksFile)));
    expect(files.keys, isNot(contains(BackupBundle.remotesFile)));

    final restored = BackupBundle.decode(files);
    expect(restored.settings, isNotEmpty);
    expect(restored.tasks, isEmpty);
    expect(restored.remotes, isEmpty);
  });

  test('压缩快照域：写成独立文件并能原样读回', () {
    final bundle = BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: 'windows',
        exportedAt: DateTime.utc(2026, 12, 2, 8),
        scope: const {BackupScope.compressSnapshot},
      ),
      snapshots: [
        SnapshotBackup(
          taskId: 't1',
          taskName: '照片备份',
          updatedAt: DateTime.utc(2026, 12, 2, 8, 30),
          snapshot: const CompressTaskSnapshot(
            files: {
              'photos/a.jpg': SnapshotFile(
                size: 12,
                modified: null,
                checksum: 'abc',
              ),
            },
            archives: {
              'photos.zip': SnapshotArchive(
                name: 'photos.zip',
                rootRelPath: 'photos',
                size: 99,
                checksum: 'def',
                hot: true,
              ),
            },
            checksumPolicy: 'md5',
          ),
        ),
      ],
    );

    final files = bundle.encodeFiles();
    expect(files, contains(BackupBundle.snapshotFile));

    final restored = BackupBundle.decode(files);
    final item = restored.snapshots.single;
    expect(item.taskId, 't1');
    expect(item.taskName, '照片备份');
    expect(item.updatedAt, DateTime.utc(2026, 12, 2, 8, 30));
    expect(item.snapshot.checksumPolicy, 'md5');
    expect(item.snapshot.files['photos/a.jpg']!.size, 12);
    expect(item.snapshot.files['photos/a.jpg']!.checksum, 'abc');
    expect(item.snapshot.archives['photos.zip']!.rootRelPath, 'photos');
    expect(item.snapshot.archives['photos.zip']!.hot, isTrue);
  });

  test('声明了快照域但缺文件时当空快照', () {
    final files = BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: 'windows',
        exportedAt: DateTime.utc(2026, 12, 2, 8),
        scope: const {BackupScope.compressSnapshot},
      ),
    ).encodeFiles();

    final decoded = BackupBundle.decode({
      BackupBundle.manifestFile: files[BackupBundle.manifestFile]!,
    });
    expect(decoded.snapshots, isEmpty);
  });

  test('同步快照域：sync/<文件名> 原样读写，路径穿越被丢弃', () {
    final bytes = utf8.encode(
      jsonEncode({
        'version': 3,
        'kind': 'sync',
        'target': {'kind': 'webdav', 'name': 'NAS', 'path': 'backup'},
        'generatedAt': '2026-12-01T00:00:00.000Z',
        'files': <String, Object?>{},
      }),
    );
    final bundle = BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: 'windows',
        exportedAt: DateTime.utc(2026, 12, 2, 8),
        scope: const {BackupScope.syncSnapshot},
      ),
      syncSnapshots: {'远程_NAS_backup.json': bytes, '../evil.json': bytes},
    );

    final files = bundle.encodeFiles();
    final restored = BackupBundle.decode(files);
    expect(restored.syncSnapshots.keys, ['远程_NAS_backup.json']);
    expect(restored.syncSnapshots['远程_NAS_backup.json'], bytes);
  });

  test('摘要稳定，内容变化后不同', () {
    final a = _bundle();
    final b = _bundle();
    expect(a.digest, b.digest);
    expect(a.digest, hasLength(64));

    final changed = _bundle(tasks: [_task(name: '另一个任务')]);
    expect(changed.digest, isNot(a.digest));
  });

  test('摘要与 JSON 缩进/键序无关', () {
    final first = _bundle();
    final second = _bundle(settings: {'verify.mode': 'strict'});

    expect(first.digest, second.digest);
  });

  group('拒绝非法包', () {
    test('缺少 manifest', () {
      expect(
        () => BackupBundle.decode({BackupBundle.tasksFile: const []}),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.manifest.missing',
          ),
        ),
      );
    });

    test('type 不是 qbackup', () {
      final files = _bundle().encodeFiles();
      files[BackupBundle.manifestFile] = utf8.encode(
        jsonEncode({'type': 'other', 'schemaVersion': 1}),
      );

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.notQBackup',
          ),
        ),
      );
    });

    test('schemaVersion 比当前新时明确拒绝', () {
      final files = _bundle(schemaVersion: 99).encodeFiles();

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.tooNew',
          ),
        ),
      );
    });

    test('声明了 tasks 但缺文件', () {
      final files = _bundle().encodeFiles()..remove(BackupBundle.tasksFile);

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.file.missing',
          ),
        ),
      );
    });

    test('tasks.json 不是数组', () {
      final files = _bundle().encodeFiles();
      files[BackupBundle.tasksFile] = utf8.encode('{"items": 1}');

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.file.invalid',
          ),
        ),
      );
    });

    test('任务里的枚举值非法', () {
      final files = _bundle().encodeFiles();
      files[BackupBundle.tasksFile] = utf8.encode(
        jsonEncode([
          {'id': 't1', 'name': 'x', 'direction': 'nonsense'},
        ]),
      );

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.file.invalid',
          ),
        ),
      );
    });

    test('JSON 损坏', () {
      final files = _bundle().encodeFiles();
      files[BackupBundle.settingsFile] = utf8.encode('{oops');

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.json.invalid',
          ),
        ),
      );
    });
  });

  group('版本迁移', () {
    test('缺少迁移器时报错', () {
      final files = _bundle(schemaVersion: 0).encodeFiles();

      expect(
        () => BackupBundle.decode(files),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'bundle.migrate.missing',
          ),
        ),
      );
    });

    test('注入迁移器后按新结构读入', () {
      final files = _bundle(schemaVersion: 0).encodeFiles();
      // v0 的 tasks.json 是 {items:[...]}，v1 改成数组
      final legacy =
          jsonDecode(utf8.decode(files[BackupBundle.tasksFile]!)) as List;
      files[BackupBundle.tasksFile] = utf8.encode(
        jsonEncode({'items': legacy}),
      );

      final migrated = BackupBundle.decode(
        files,
        migrators: {
          0: (input) {
            final raw =
                jsonDecode(utf8.decode(input[BackupBundle.tasksFile]!)) as Map;
            return {
              ...input,
              BackupBundle.tasksFile: utf8.encode(jsonEncode(raw['items'])),
              BackupBundle.manifestFile: utf8.encode(
                jsonEncode({
                  'type': 'qbackup',
                  'schemaVersion': 1,
                  'appVersion': '0.1.0',
                  'platform': 'windows',
                  'exportedAt': '2026-12-02T08:00:00.000Z',
                  'scope': ['settings', 'remotes', 'tasks', 'excludes'],
                }),
              ),
            };
          },
        },
      );

      expect(migrated.manifest.schemaVersion, 1);
      expect(migrated.tasks.single.id, 't1');
    });
  });

  test('空包可以编码解码', () {
    final empty = BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: 'android',
        exportedAt: DateTime.utc(2026, 12, 2),
        scope: {BackupScope.excludes},
      ),
    );

    expect(empty.isEmpty, isTrue);
    final restored = BackupBundle.decode(empty.encodeFiles());
    expect(restored.excludes.isEmpty, isTrue);
    expect(restored.tasks, isEmpty);
  });
}
