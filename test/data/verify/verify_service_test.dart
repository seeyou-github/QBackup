import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/hash.dart';
import 'package:qbackup/data/verify/verify_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/task.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
    passwordRef: 'remote.r1.password',
  ),
);

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('verify_service');
    file = File('${dir.path}/a.txt');
    await file.writeAsString('abc');
  });

  tearDown(() => dir.delete(recursive: true));

  VerifyTarget target({RemoteEntry? entry}) => VerifyTarget(
    path: 'a.txt',
    localPath: file.path,
    remotePath: 'backup/a.txt',
    size: 3,
    remoteEntry: entry,
  );

  test('size 策略按 L1 比对远端大小', () async {
    final verifier = VerifyService(
      remote: _remote,
      policy: ChecksumPolicy.size,
    );

    final ok = await verifier.verify([
      target(
        entry: const RemoteEntry(path: 'a.txt', isDirectory: false, size: 3),
      ),
    ]);
    expect(ok.ok, isTrue);
    expect(ok.checked, 1);

    final bad = await verifier.verify([
      target(
        entry: const RemoteEntry(path: 'a.txt', isDirectory: false, size: 9),
      ),
    ]);
    expect(bad.ok, isFalse);
    expect(bad.mismatches.single.level, VerifyLevel.l1);
  });

  test('OC-Checksum 可用时按 L2 比对', () async {
    final verifier = VerifyService(remote: _remote, policy: ChecksumPolicy.md5);
    final md5Hex = await hashFile(file.path, ChecksumPolicy.md5);

    final ok = await verifier.verify([
      target(
        entry: RemoteEntry(
          path: 'a.txt',
          isDirectory: false,
          size: 3,
          serverChecksums: {'md5': md5Hex},
        ),
      ),
    ]);
    expect(ok.ok, isTrue);

    final bad = await verifier.verify([
      target(
        entry: const RemoteEntry(
          path: 'a.txt',
          isDirectory: false,
          size: 3,
          serverChecksums: {'md5': 'deadbeef'},
        ),
      ),
    ]);
    expect(bad.ok, isFalse);
    expect(bad.mismatches.single.level, VerifyLevel.l2);
  });

  test('无服务端哈希时抽样回读按 L3 比对', () async {
    late int maxLength;
    var served = 'abc';
    final verifier = VerifyService(
      remote: _remote,
      policy: ChecksumPolicy.sha256,
      readRange: (cfg, path, offset, length) async {
        expect(path, 'backup/a.txt');
        expect(offset, 0);
        maxLength = length;
        return served.codeUnits;
      },
    );

    final ok = await verifier.verify([target()]);
    expect(ok.ok, isTrue);
    expect(maxLength, 3);

    served = 'abd';
    final bad = await verifier.verify([target()]);
    expect(bad.ok, isFalse);
    expect(bad.mismatches.single.level, VerifyLevel.l3);
  });

  test('回读额度耗尽后标记未校验', () async {
    final verifier = VerifyService(
      remote: _remote,
      policy: ChecksumPolicy.sha256,
      readRange: (cfg, path, offset, length) async => 'abc'.codeUnits,
      maxReadbacks: 1,
    );

    final report = await verifier.verify([target(), target()]);

    expect(report.checked, 1);
    expect(report.unchecked, ['a.txt']);
    expect(report.ok, isTrue);
  });

  test('无回读能力时哈希策略仅记录未校验', () async {
    final verifier = VerifyService(
      remote: _remote,
      policy: ChecksumPolicy.sha256,
    );

    final report = await verifier.verify([target()]);

    expect(report.checked, 0);
    expect(report.unchecked, ['a.txt']);
  });

  test('报告记录每个文件实际使用的级别', () async {
    final report = await VerifyService(
      remote: _remote,
      policy: ChecksumPolicy.sha256,
      readRange: (cfg, path, offset, length) async => 'abc'.codeUnits,
    ).verify([target()]);

    expect(report.levels, {'a.txt': VerifyLevel.l3});
  });

  group('严格校验（L4 全量回读）', () {
    /// 模拟远端完整内容，按 Range 分段返回。
    ReadRange serverOf(String content, {List<int>? requested}) =>
        (cfg, path, offset, length) async {
          requested?.add(offset);
          final end = (offset + length).clamp(0, content.length);
          if (offset >= content.length) return const [];
          return content.substring(offset, end).codeUnits;
        };

    test('内容一致时通过，且只发一次请求（文件小于分段长度）', () async {
      final offsets = <int>[];
      final report = await VerifyService(
        remote: _remote,
        policy: ChecksumPolicy.sha256,
        mode: VerifyMode.strict,
        readRange: serverOf('abc', requested: offsets),
      ).verify([target()]);

      expect(report.ok, isTrue);
      expect(report.checked, 1);
      expect(report.levels, {'a.txt': VerifyLevel.l4});
      expect(offsets, [0]);
    });

    test('按分段长度多次回读，拼接后与整文件哈希一致', () async {
      final content = 'x' * 10;
      await file.writeAsString(content);
      final offsets = <int>[];
      final report =
          await VerifyService(
            remote: _remote,
            policy: ChecksumPolicy.sha256,
            mode: VerifyMode.strict,
            fullReadChunkBytes: 4,
            readRange: serverOf(content, requested: offsets),
          ).verify([
            VerifyTarget(
              path: 'a.txt',
              localPath: file.path,
              remotePath: 'backup/a.txt',
              size: content.length,
            ),
          ]);

      expect(report.ok, isTrue);
      expect(offsets, [0, 4, 8]);
    });

    test('内容被篡改时报告 L4 不一致', () async {
      final report = await VerifyService(
        remote: _remote,
        policy: ChecksumPolicy.sha256,
        mode: VerifyMode.strict,
        readRange: serverOf('abd'),
      ).verify([target()]);

      expect(report.ok, isFalse);
      expect(report.mismatches.single.level, VerifyLevel.l4);
      expect(report.mismatches.single.actual, isNot('abd'));
    });

    test('远端比本地短时按长度不一致报告', () async {
      final report = await VerifyService(
        remote: _remote,
        policy: ChecksumPolicy.sha256,
        mode: VerifyMode.strict,
        readRange: serverOf('ab'),
      ).verify([target()]);

      expect(report.ok, isFalse);
      expect(report.mismatches.single.expected, '3B');
      expect(report.mismatches.single.actual, '2B');
    });

    test('size 策略在严格模式下也做内容比对', () async {
      final report = await VerifyService(
        remote: _remote,
        policy: ChecksumPolicy.size,
        mode: VerifyMode.strict,
        readRange: serverOf('abd'),
      ).verify([target()]);

      expect(report.ok, isFalse);
      expect(report.mismatches.single.level, VerifyLevel.l4);
    });

    test('严格模式不受抽样额度限制', () async {
      final report = await VerifyService(
        remote: _remote,
        policy: ChecksumPolicy.sha256,
        mode: VerifyMode.strict,
        maxReadbacks: 1,
        readRange: serverOf('abc'),
      ).verify([target(), target(), target()]);

      expect(report.checked, 3);
      expect(report.unchecked, isEmpty);
    });

    test('取消回调中断回读', () async {
      final report = await VerifyService(
        remote: _remote,
        policy: ChecksumPolicy.sha256,
        mode: VerifyMode.strict,
        readRange: serverOf('abc'),
        cancel: () => true,
      ).verify([target()]);

      expect(report.checked, 0);
      expect(report.ok, isTrue);
    });
  });
}
