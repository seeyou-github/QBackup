import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qbackup/data/secure/file_credential_store.dart';

/// 口令存储：落 `config/credentials.json`，文件里只能是密文。
void main() {
  late Directory workspace;
  late String path;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('qbackup-cred-');
    path = p.join(workspace.path, 'config', 'credentials.json');
  });

  tearDown(() async {
    if (await workspace.exists()) {
      await workspace.delete(recursive: true);
    }
  });

  FileCredentialStore store() => FileCredentialStore(path: () async => path);

  test('写入的是密文，读回的是原文', () async {
    final credentials = store();
    await credentials.write('webdav.a', 'p@ssw0rd');

    final raw = await File(path).readAsString();
    expect(raw, isNot(contains('p@ssw0rd')));
    final decoded = jsonDecode(raw) as Map<String, Object?>;
    expect(decoded['version'], 1);
    expect((decoded['secrets']! as Map).isEmpty, isFalse);

    expect(await credentials.read('webdav.a'), 'p@ssw0rd');
    expect(await credentials.read('webdav.missing'), isNull);
  });

  test('并发写入不会互相覆盖', () async {
    final credentials = store();
    await Future.wait([
      credentials.write('webdav.a', 'one'),
      credentials.write('webdav.b', 'two'),
    ]);

    expect(await credentials.read('webdav.a'), 'one');
    expect(await credentials.read('webdav.b'), 'two');
  });

  test('删除后不再命中，文件可以重建', () async {
    final credentials = store();
    await credentials.write('webdav.a', 'secret');
    await credentials.delete('webdav.a');

    expect(await credentials.read('webdav.a'), isNull);
    final decoded =
        jsonDecode(await File(path).readAsString()) as Map<String, Object?>;
    expect((decoded['secrets']! as Map).isEmpty, isTrue);
  });

  test('文件损坏时当空库处理，不抛异常', () async {
    await File(path).parent.create(recursive: true);
    await File(path).writeAsString('{ not json');

    final credentials = store();
    expect(await credentials.read('webdav.a'), isNull);

    await credentials.write('webdav.a', 'ok');
    expect(await credentials.read('webdav.a'), 'ok');
  });
}
