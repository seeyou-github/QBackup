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

  group('IncrementalHasher', () {
    test('分段喂入与整文件哈希一致', () async {
      final hasher = IncrementalHasher(ChecksumPolicy.sha256);
      hasher.add('a'.codeUnits);
      hasher.add('bc'.codeUnits);

      expect(hasher.finish(), await hashFile(file.path, ChecksumPolicy.sha256));
      expect(hasher.bytes, 3);
    });

    test('md5 同样一致', () async {
      final hasher = IncrementalHasher(ChecksumPolicy.md5);
      hasher.add('ab'.codeUnits);
      hasher.add('c'.codeUnits);

      expect(hasher.finish(), await hashFile(file.path, ChecksumPolicy.md5));
    });

    test('size 策略内部用 sha256，可与 hashFile 对齐', () async {
      final hasher = IncrementalHasher(ChecksumPolicy.size)
        ..add('abc'.codeUnits);

      expect(hasher.finish(), await hashFile(file.path, ChecksumPolicy.sha256));
    });

    test('重复 finish 返回同一结果', () {
      final hasher = IncrementalHasher(ChecksumPolicy.sha256)
        ..add('abc'.codeUnits);

      final first = hasher.finish();
      expect(hasher.finish(), first);
    });

    test('空内容哈希等于空输入摘要', () {
      final hasher = IncrementalHasher(ChecksumPolicy.sha256);

      expect(hasher.finish(), hashBytes(const [], ChecksumPolicy.sha256));
      expect(hasher.bytes, 0);
    });
  });
}
