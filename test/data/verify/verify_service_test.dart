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
}
