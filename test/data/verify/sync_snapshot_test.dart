import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';

void main() {
  final now = DateTime.utc(2026, 12, 10, 12);

  SyncSnapshot sample() => SyncSnapshot(
    generatedAt: now,
    files: {
      'a.txt': SyncEntry(
        size: 12,
        mtime: '2026-12-01T08:30:00.000Z',
        md5: 'abc',
      ),
      'dir/b.txt': SyncEntry(
        size: 34,
        mtime: '2026-12-02T09:00:00.000Z',
        md5: 'def',
      ),
    },
  );

  test('编解码往返', () {
    final restored = SyncSnapshot.decode(sample().encode());

    expect(restored.version, SyncSnapshot.currentVersion);
    expect(restored.generatedAt, now);
    expect(restored.files.keys.toSet(), {'a.txt', 'dir/b.txt'});
    expect(restored.files['dir/b.txt']!.size, 34);
    expect(restored.files['dir/b.txt']!.md5, 'def');
    expect(restored.files['dir/b.txt']!.modified, DateTime.utc(2026, 12, 2, 9));
  });

  test('序列化只留相对路径 + size/mtime/md5，不含任何设备或任务标识', () {
    final json = sample().toJson();

    expect(json.keys.toSet(), {'version', 'kind', 'generatedAt', 'files'});
    final files = (json['files']! as Map).cast<String, Object?>();
    // 键是相对路径，没有盘符、没有设备根
    expect(files.keys, everyElement(isNot(contains(':'))));
    expect(files.keys, everyElement(isNot(startsWith('/'))));
    final entry = (files['a.txt']! as Map).cast<String, Object?>();
    expect(entry.keys.toSet(), {'size', 'mtime', 'md5'});
    // 历史清单里的字段不该再出现
    expect(json.toString(), isNot(contains('deviceId')));
    expect(json.toString(), isNot(contains('taskId')));
    expect(json.toString(), isNot(contains('sha256')));
  });

  test('路径常量：一个远端目录一份快照', () {
    expect(SyncSnapshot.directory, '.qbackup');
    expect(SyncSnapshot.fileName, 'sync.snapshot.json.gz');
    expect(SyncSnapshot.relativePath, '.qbackup/sync.snapshot.json.gz');
  });

  group('merged', () {
    test('没写到的条目保留、写过的覆盖、被删的移除', () {
      final next = sample().merged(
        updates: {
          'a.txt': const SyncEntry(size: 99, mtime: 'x', md5: 'new'),
          'c.txt': const SyncEntry(size: 7, mtime: 'y', md5: 'ccc'),
        },
        removed: {'dir/b.txt'},
        generatedAt: now.add(const Duration(hours: 1)),
      );

      expect(next.files['a.txt']!.size, 99);
      expect(next.files['a.txt']!.md5, 'new');
      expect(next.files['c.txt']!.md5, 'ccc');
      expect(next.files.containsKey('dir/b.txt'), isFalse);
      expect(next.generatedAt, now.add(const Duration(hours: 1)));
    });

    test('只刷新 mtime：size 与 md5 保持原值', () {
      final next = sample().merged(
        mtimeRefreshes: {'a.txt': '2026-12-09T00:00:00.000Z'},
        generatedAt: now,
      );

      expect(next.files['a.txt']!.size, 12);
      expect(next.files['a.txt']!.md5, 'abc');
      expect(next.files['a.txt']!.mtime, '2026-12-09T00:00:00.000Z');
    });

    test('刷新与更新命中同一路径时以更新为准', () {
      final next = sample().merged(
        updates: {'a.txt': const SyncEntry(size: 99, mtime: 'u', md5: 'new')},
        mtimeRefreshes: {'a.txt': '2026-12-09T00:00:00.000Z'},
        generatedAt: now,
      );

      expect(next.files['a.txt']!.size, 99);
      expect(next.files['a.txt']!.mtime, 'u');
    });

    test('快照里没有的路径不会被凭空刷新出来', () {
      final next = sample().merged(
        mtimeRefreshes: {'ghost.txt': '2026-12-09T00:00:00.000Z'},
        generatedAt: now,
      );

      expect(next.files.containsKey('ghost.txt'), isFalse);
    });

    test('空更新 + 空刷新 + 空删除 → 内容不变', () {
      final next = sample().merged(generatedAt: now);

      expect(next.files.keys.toSet(), sample().files.keys.toSet());
    });
  });

  group('decode 的失败模式', () {
    test('不是 gzip → FormatException', () {
      expect(
        () => SyncSnapshot.decode(utf8.encode('not gzip')),
        throwsFormatException,
      );
    });

    test('gzip 里不是对象 → FormatException', () {
      final bytes = GZipCodec().encode(utf8.encode('[1,2,3]'));
      expect(() => SyncSnapshot.decode(bytes), throwsFormatException);
    });

    test('版本不认识 → FormatException，不静默当成空快照', () {
      final bytes = GZipCodec().encode(
        utf8.encode(
          jsonEncode({
            'version': 2,
            'kind': 'sync',
            'generatedAt': '2026-12-01T00:00:00.000Z',
            'files': {},
          }),
        ),
      );

      expect(() => SyncSnapshot.decode(bytes), throwsFormatException);
    });
  });

  test('hasDigest 只在 md5 非空时为真', () {
    expect(const SyncEntry(size: 1).hasDigest, isFalse);
    expect(const SyncEntry(size: 1, md5: '').hasDigest, isFalse);
    expect(const SyncEntry(size: 1, md5: 'x').hasDigest, isTrue);
  });
}
