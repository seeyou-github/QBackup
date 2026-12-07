import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/backup/bundle_zip.dart';

void main() {
  Map<String, List<int>> files() => {
    'manifest.json': utf8.encode('{"type":"qbackup"}'),
    'tasks.json': utf8.encode('[]'),
  };

  test('编码后可原样解出', () {
    final decoded = BundleZip.decode(BundleZip.encode(files().entries));

    expect(decoded.keys.toSet(), {'manifest.json', 'tasks.json'});
    expect(utf8.decode(decoded['manifest.json']!), '{"type":"qbackup"}');
  });

  test('带口令：正确口令可解，错误口令判为 auth', () {
    final bytes = BundleZip.encode(files().entries, password: 'p@ss');

    expect(BundleZip.decode(bytes, password: 'p@ss')['tasks.json'], isNotNull);

    expect(
      () => BundleZip.decode(bytes, password: 'wrong'),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'bundle.password',
        ),
      ),
    );
  });

  test('非 zip 字节判为 config 错误', () {
    expect(
      () => BundleZip.decode(utf8.encode('not a zip at all')),
      throwsA(
        isA<AppError>()
            .having(
              (error) => error.category,
              'category',
              AppErrorCategory.config,
            )
            .having((error) => error.code, 'code', 'bundle.zip.invalid'),
      ),
    );
  });

  test('空 zip 判为 bundle.zip.empty', () {
    final empty = ZipEncoder().encodeBytes(Archive());

    expect(
      () => BundleZip.decode(empty),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'bundle.zip.empty',
        ),
      ),
    );
  });

  test('带目录层级的条目被忽略', () {
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('manifest.json', utf8.encode('{}')))
      ..addFile(ArchiveFile.bytes('nested/evil.json', utf8.encode('{}')));

    final decoded = BundleZip.decode(ZipEncoder().encodeBytes(archive));

    expect(decoded.keys, ['manifest.json']);
  });
}
