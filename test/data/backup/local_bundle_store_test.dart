import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/backup/local_bundle_store.dart';
import 'package:qbackup/data/backup/webdav_backup.dart';
import 'package:qbackup/domain/backup/bundle.dart';

BackupBundle _bundle({DateTime? at, String platform = 'windows'}) =>
    BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: '0.1.0',
        platform: platform,
        // 本地时间：导出名按 toLocal() 写，传 UTC 会让断言依赖跑测机器时区。
        exportedAt: at ?? DateTime(2026, 12, 2, 9, 30, 15),
        scope: {BackupScope.settings},
      ),
      settings: const {'verify.mode': 'fast'},
    );

void main() {
  const store = LocalBundleStore();
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qbackup_bundle_local');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  String target([String name = 'windows_2026-12-02_09-30-15.zip']) =>
      p.join(dir.path, name);

  test('导出到用户选定的路径', () async {
    final entry = await store.export(_bundle(), path: target());

    expect(entry.name, 'windows_2026-12-02_09-30-15.zip');
    expect(entry.path, target());
    expect(await File(entry.path).exists(), isTrue);
    expect(entry.size, greaterThan(0));
    expect(entry.platform, 'windows');
  });

  test('导出后能原样读回', () async {
    await store.export(_bundle(), path: target());

    final restored = await store.readPath(target());

    expect(restored.settings, {'verify.mode': 'fast'});
    expect(restored.manifest.platform, 'windows');
  });

  test('带口令导出的包，口令不对解不开', () async {
    await store.export(_bundle(), path: target(), password: 'p@ss');

    expect(
      (await store.readPath(target(), password: 'p@ss')).settings,
      isNotEmpty,
    );
    await expectLater(
      store.readPath(target(), password: 'wrong'),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'bundle.password',
        ),
      ),
    );
  });

  test('读一个已经不存在的包，明确报 backup.file.missing', () async {
    await expectLater(
      store.readPath(target('nope.zip')),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'backup.file.missing',
        ),
      ),
    );
  });

  test('目标目录不存在时直接失败，不替用户建目录', () async {
    final missing = p.join(dir.path, 'not-created', 'bundle.zip');

    await expectLater(
      store.export(_bundle(), path: missing),
      throwsA(isA<FileSystemException>()),
    );
    expect(await Directory(p.join(dir.path, 'not-created')).exists(), isFalse);
  });

  test('导出到 Android content:// 文档时通过平台通道写入', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('app.qbackup/document');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    const uri =
        'content://com.android.externalstorage.documents/document/'
        'primary%3ADownload%2FQBackup_android_2026-12-02_09-30-15.zip';
    final entry = await store.export(_bundle(platform: 'android'), path: uri);

    expect(entry.path, uri);
    expect(entry.name, 'QBackup_android_2026-12-02_09-30-15.zip');
    expect(entry.platform, 'android');
    expect(calls.single.method, 'writeFile');
    final args = calls.single.arguments as Map<Object?, Object?>;
    expect(args['uri'], uri);
    expect(args['bytes'], isA<Uint8List>());
    expect((args['bytes']! as Uint8List), isNotEmpty);
  });

  test('本地名与远端名可以互相解析，导入不受短横影响', () {
    final remote = WebDavBackupStore.fileNameFor(
      platform: 'android',
      at: DateTime(2026, 12, 2, 9, 30, 15),
    );
    final local = WebDavBackupStore.localNameFor(remote);

    expect(remote, 'QBackup_android_2026-12-02_09-30-15.zip');
    expect(local, remote);
    // 两种名字都能被识别成本应用的备份包，时间一致。
    for (final name in [remote, local]) {
      final parsed = WebDavBackupStore.parseName(name: name, path: name)!;
      expect(parsed.platform, 'android');
      expect(parsed.exportedAt, DateTime(2026, 12, 2, 9, 30, 15));
    }
  });
}
