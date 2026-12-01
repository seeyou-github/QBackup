import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/hash.dart';
import 'package:qbackup/domain/models/task.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('verify_hash');
    file = File('${dir.path}/a.txt');
    await file.writeAsString('abc');
  });

  tearDown(() => dir.delete(recursive: true));

  test('sha256 与 md5 已知向量', () async {
    expect(
      await hashFile(file.path, ChecksumPolicy.sha256),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(
      await hashFile(file.path, ChecksumPolicy.md5),
      '900150983cd24fb0d6963f7d28e17f72',
    );
  });

  test('前缀哈希只读取指定字节数', () async {
    expect(
      await hashPrefix(file.path, 2, ChecksumPolicy.md5),
      hashBytes('ab'.codeUnits, ChecksumPolicy.md5),
    );
    expect(
      await hashPrefix(file.path, 100, ChecksumPolicy.sha256),
      hashBytes('abc'.codeUnits, ChecksumPolicy.sha256),
    );
  });
}
