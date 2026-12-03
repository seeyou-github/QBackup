import 'dart:io';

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
  late Directory dir;
  late LocalBundleStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qbackup_bundle_local');
    store = LocalBundleStore(directory: dir);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('导出用本地安全名落盘：冒号换成短横', () async {
    final entry = await store.export(_bundle());

    // Windows 文件名不允许冒号，导出到本地必须是安全名。
    expect(entry.name, 'windows_2026-12-02_09-30-15.zip');
    expect(p.basename(entry.path), entry.name);
    expect(await File(entry.path).exists(), isTrue);
    expect(entry.size, greaterThan(0));
    expect(entry.platform, 'windows');
  });

  test('list 只返回能识别的备份包，最新的在前', () async {
    await store.export(_bundle(at: DateTime(2026, 12, 1, 8)));
    await store.export(_bundle(at: DateTime(2026, 12, 2, 8)));
    // 干扰项：不是 zip，或者是 zip 但不是本应用的备份包。
    await File(p.join(dir.path, 'notes.txt')).writeAsString('x');
    await File(p.join(dir.path, 'windows_broken.zip')).writeAsString('x');

    final entries = await store.list();

    expect(entries.map((entry) => entry.name), [
      'windows_2026-12-02_08-00-00.zip',
      'windows_2026-12-01_08-00-00.zip',
    ]);
  });

  test('导出后能原样读回', () async {
    await store.export(_bundle());
    final entry = (await store.list()).single;

    final restored = await store.read(entry);

    expect(restored.settings, {'verify.mode': 'fast'});
    expect(restored.manifest.platform, 'windows');
  });

  test('带口令导出的包，口令不对解不开', () async {
    final entry = await store.export(_bundle(), password: 'p@ss');

    expect((await store.read(entry, password: 'p@ss')).settings, isNotEmpty);
    await expectLater(
      store.read(entry, password: 'wrong'),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'bundle.password',
        ),
      ),
    );
  });

  test('目录里没有包时 list 返回空而不是报错', () async {
    final missing = LocalBundleStore(
      directory: Directory(p.join(dir.path, 'not-created')),
    );

    expect(await missing.list(), isEmpty);
  });

  test('读一个已经不存在的包，明确报 backup.file.missing', () async {
    const entry = BackupEntry(
      name: 'windows_2026-12-02_09-30-15.zip',
      path: '/nowhere/windows_2026-12-02_09-30-15.zip',
    );

    await expectLater(
      store.read(entry),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'backup.file.missing',
        ),
      ),
    );
  });

  test('delete 删掉导出的包', () async {
    final entry = await store.export(_bundle());

    await store.delete(entry);

    expect(await File(entry.path).exists(), isFalse);
    expect(await store.list(), isEmpty);
  });

  test('本地名与远端名可以互相解析，导入不受短横影响', () {
    final remote = WebDavBackupStore.fileNameFor(
      platform: 'android',
      at: DateTime(2026, 12, 2, 9, 30, 15),
    );
    final local = WebDavBackupStore.localNameFor(remote);

    expect(remote, 'android_2026-12-02_09:30:15.zip');
    expect(local, 'android_2026-12-02_09-30-15.zip');
    // 两种名字都能被识别成本应用的备份包，时间一致。
    for (final name in [remote, local]) {
      final parsed = WebDavBackupStore.parseName(name: name, path: name)!;
      expect(parsed.platform, 'android');
      expect(parsed.exportedAt, DateTime(2026, 12, 2, 9, 30, 15));
    }
  });
}
