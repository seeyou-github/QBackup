import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/manifest.dart';
import 'package:qbackup/domain/models/task.dart';

void main() {
  test('JSON 往返保留条目字段与 v2 元数据', () {
    final manifest = VerifyManifest(
      taskId: 't1',
      generatedAt: DateTime.utc(2026, 12, 1, 8),
      policy: ChecksumPolicy.sha256,
      deviceId: 'nas-laptop',
      files: const {
        'a.txt': ManifestFile(
          size: 3,
          mtime: '2026-12-01T08:00:00.000Z',
          sha256: 'aa',
        ),
        'b.txt': ManifestFile(size: 5, md5: 'bb'),
      },
    );

    final restored = VerifyManifest.fromJson(manifest.toJson());

    expect(restored.taskId, 't1');
    expect(restored.version, 2);
    expect(restored.policy, ChecksumPolicy.sha256);
    expect(restored.deviceId, 'nas-laptop');
    expect(restored.isLegacy, isFalse);
    expect(restored.generatedAt, DateTime.utc(2026, 12, 1, 8));
    expect(restored.files['a.txt']!.size, 3);
    expect(restored.files['a.txt']!.sha256, 'aa');
    expect(restored.files['a.txt']!.md5, isNull);
    expect(restored.files['b.txt']!.md5, 'bb');
  });

  test('gzip 编码可被解码', () {
    final manifest = VerifyManifest(
      taskId: 't2',
      generatedAt: DateTime.utc(2026, 12, 1),
      files: const {'x': ManifestFile(size: 1)},
    );

    final bytes = manifest.encode();
    expect(bytes, isNotEmpty);
    final restored = VerifyManifest.decode(bytes);

    expect(restored.taskId, 't2');
    expect(restored.files['x']!.size, 1);
  });

  test('清单路径位于任务根下的 .qbackup/manifest', () {
    expect(
      VerifyManifest.pathFor('t1'),
      '.qbackup/manifest/t1.manifest.json.gz',
    );
  });

  group('v1 兼容', () {
    Map<String, Object?> legacyJson() => {
      'version': 1,
      'taskId': 't1',
      'generatedAt': '2026-11-01T00:00:00.000Z',
      'files': {
        'a.txt': {'size': 3, 'md5': 'aa'},
      },
    };

    test('缺 policy/deviceId 的 v1 清单按 size 策略读入', () {
      final manifest = VerifyManifest.fromJson(legacyJson());

      expect(manifest.isLegacy, isTrue);
      expect(manifest.policy, ChecksumPolicy.size);
      expect(manifest.deviceId, isEmpty);
      expect(manifest.files['a.txt']!.md5, 'aa');
    });

    test('v1 gzip 清单仍可解码', () {
      final bytes = GZipCodec().encode(utf8.encode(jsonEncode(legacyJson())));

      final manifest = VerifyManifest.decode(bytes);

      expect(manifest.taskId, 't1');
      expect(manifest.isLegacy, isTrue);
      expect(manifest.files['a.txt']!.size, 3);
    });

    test('v1 清单合并后升级为当前版本', () {
      final upgraded = VerifyManifest.fromJson(legacyJson()).merged(
        updates: const {'b.txt': ManifestFile(size: 1, sha256: 'bb')},
        policy: ChecksumPolicy.sha256,
        deviceId: 'pc',
        generatedAt: DateTime.utc(2026, 12, 2),
      );

      expect(upgraded.version, VerifyManifest.currentVersion);
      expect(upgraded.isLegacy, isFalse);
      expect(upgraded.policy, ChecksumPolicy.sha256);
      expect(upgraded.deviceId, 'pc');
      expect(upgraded.files.keys, containsAll(['a.txt', 'b.txt']));
    });
  });

  group('损坏内容', () {
    test('非 gzip 字节抛 FormatException', () {
      expect(
        () => VerifyManifest.decode(utf8.encode('not gzip')),
        throwsFormatException,
      );
    });

    test('gzip 里不是 JSON 对象时抛 FormatException', () {
      final bytes = GZipCodec().encode(utf8.encode('[1,2,3]'));
      expect(() => VerifyManifest.decode(bytes), throwsFormatException);
    });
  });

  group('merged 合并更新', () {
    VerifyManifest base() => VerifyManifest(
      taskId: 't1',
      generatedAt: DateTime.utc(2026, 12, 1),
      policy: ChecksumPolicy.sha256,
      deviceId: 'old',
      files: const {
        'keep.txt': ManifestFile(size: 1, sha256: 'k'),
        'same.txt': ManifestFile(size: 2, sha256: 's'),
        'gone.txt': ManifestFile(size: 3, sha256: 'g'),
      },
    );

    test('未涉及的条目原样保留，本次写过的条目被覆盖', () {
      final merged = base().merged(
        updates: const {'same.txt': ManifestFile(size: 4, sha256: 'S')},
        policy: ChecksumPolicy.sha256,
        deviceId: 'new',
        generatedAt: DateTime.utc(2026, 12, 2),
      );

      expect(merged.files['keep.txt']!.sha256, 'k');
      expect(merged.files['same.txt']!.size, 4);
      expect(merged.files['same.txt']!.sha256, 'S');
      expect(merged.files['gone.txt']!.sha256, 'g');
      expect(merged.files, hasLength(3));
    });

    test('removed 中的路径被剔除', () {
      final merged = base().merged(
        updates: const {},
        removed: {'gone.txt'},
        policy: ChecksumPolicy.sha256,
        deviceId: 'new',
        generatedAt: DateTime.utc(2026, 12, 2),
      );

      expect(merged.files.containsKey('gone.txt'), isFalse);
      expect(merged.files, hasLength(2));
    });

    test('同时出现在 updates 与 removed 时以本次结果为准', () {
      final merged = base().merged(
        updates: const {'gone.txt': ManifestFile(size: 9, sha256: 'G')},
        removed: {'gone.txt'},
        policy: ChecksumPolicy.sha256,
        deviceId: 'new',
        generatedAt: DateTime.utc(2026, 12, 2),
      );

      expect(merged.files['gone.txt']!.sha256, 'G');
    });

    test('更新生成时间、策略与设备标识，taskId 不变', () {
      final merged = base().merged(
        updates: const {},
        policy: ChecksumPolicy.md5,
        deviceId: 'new',
        generatedAt: DateTime.utc(2026, 12, 3),
      );

      expect(merged.taskId, 't1');
      expect(merged.policy, ChecksumPolicy.md5);
      expect(merged.deviceId, 'new');
      expect(merged.generatedAt, DateTime.utc(2026, 12, 3));
    });

    test('空清单合并空更新仍是空清单', () {
      final empty =
          VerifyManifest(
            taskId: 't1',
            generatedAt: DateTime.utc(2026, 12, 1),
          ).merged(
            updates: const {},
            policy: ChecksumPolicy.sha256,
            deviceId: 'pc',
            generatedAt: DateTime.utc(2026, 12, 2),
          );

      expect(empty.files, isEmpty);
    });
  });

  group('跨设备复用', () {
    final manifest = VerifyManifest(
      taskId: 't1',
      generatedAt: DateTime.utc(2026, 12, 1),
      policy: ChecksumPolicy.sha256,
      files: const {
        'both.txt': ManifestFile(size: 5, sha256: 'aa', md5: 'bb'),
        'only-md5.txt': ManifestFile(size: 5, md5: 'cc'),
        'bare.txt': ManifestFile(size: 5),
      },
    );

    test('路径与大小一致且带所需哈希时可复用', () {
      expect(
        manifest
            .reusable('both.txt', size: 5, policy: ChecksumPolicy.sha256)!
            .sha256,
        'aa',
      );
    });

    test('大小不一致不复用', () {
      expect(
        manifest.reusable('both.txt', size: 6, policy: ChecksumPolicy.sha256),
        isNull,
      );
    });

    test('路径不存在不复用', () {
      expect(
        manifest.reusable('nope.txt', size: 5, policy: ChecksumPolicy.sha256),
        isNull,
      );
    });

    test('条目缺少所需策略的哈希时不复用', () {
      expect(
        manifest.reusable(
          'only-md5.txt',
          size: 5,
          policy: ChecksumPolicy.sha256,
        ),
        isNull,
      );
      expect(
        manifest.reusable('bare.txt', size: 5, policy: ChecksumPolicy.sha256),
        isNull,
      );
    });

    test('size 策略无哈希可用，一律不复用', () {
      expect(
        manifest.reusable('both.txt', size: 5, policy: ChecksumPolicy.size),
        isNull,
      );
    });

    test('未指定策略时用清单自身的策略', () {
      expect(manifest.reusable('both.txt', size: 5)!.sha256, 'aa');
      final md5Manifest = manifest.merged(
        updates: const {},
        policy: ChecksumPolicy.md5,
        deviceId: 'pc',
        generatedAt: DateTime.utc(2026, 12, 2),
      );
      expect(md5Manifest.reusable('only-md5.txt', size: 5)!.md5, 'cc');
    });
  });

  group('ManifestFile 哈希查询', () {
    const file = ManifestFile(size: 5, sha256: 'aa', md5: 'bb');
    const bare = ManifestFile(size: 5);

    test('hasHash 按策略判断', () {
      expect(file.hasHash(ChecksumPolicy.size), isTrue);
      expect(file.hasHash(ChecksumPolicy.sha256), isTrue);
      expect(file.hasHash(ChecksumPolicy.md5), isTrue);
      expect(bare.hasHash(ChecksumPolicy.size), isTrue);
      expect(bare.hasHash(ChecksumPolicy.sha256), isFalse);
    });

    test('空字符串哈希视为缺失', () {
      const empty = ManifestFile(size: 5, sha256: '', md5: '');
      expect(empty.hasHash(ChecksumPolicy.sha256), isFalse);
      expect(empty.hasHash(ChecksumPolicy.md5), isFalse);
    });

    test('hashFor 返回对应字段，size 策略返回 null', () {
      expect(file.hashFor(ChecksumPolicy.sha256), 'aa');
      expect(file.hashFor(ChecksumPolicy.md5), 'bb');
      expect(file.hashFor(ChecksumPolicy.size), isNull);
    });
  });
}
