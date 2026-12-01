import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/matrix.dart';
import 'package:qbackup/domain/models/task.dart';

void main() {
  const matrix = VerifyMatrix();

  VerifyDecision decide({
    ChecksumPolicy policy = ChecksumPolicy.sha256,
    VerifyMode mode = VerifyMode.fast,
    bool serverHash = false,
    bool range = true,
  }) => matrix.decide(
    policy: policy,
    mode: mode,
    hasServerChecksum: serverHash,
    canReadRange: range,
  );

  group('size 策略', () {
    test('默认只比大小（L1）', () {
      final decision = decide(policy: ChecksumPolicy.size);
      expect(decision.level, VerifyLevel.l1);
      expect(decision.strategy, VerifyStrategy.size);
      expect(decision.canVerify, isTrue);
    });

    test('严格模式且支持 Range 时升级为全量回读（L4）', () {
      final decision = decide(
        policy: ChecksumPolicy.size,
        mode: VerifyMode.strict,
      );
      expect(decision.level, VerifyLevel.l4);
      expect(decision.strategy, VerifyStrategy.fullReadback);
    });

    test('严格模式但不支持 Range 时退回 L1', () {
      final decision = decide(
        policy: ChecksumPolicy.size,
        mode: VerifyMode.strict,
        range: false,
      );
      expect(decision.level, VerifyLevel.l1);
      expect(decision.strategy, VerifyStrategy.size);
    });

    test('服务端哈希不影响 size 策略', () {
      expect(
        decide(policy: ChecksumPolicy.size, serverHash: true).strategy,
        VerifyStrategy.size,
      );
    });
  });

  group('md5/sha256 策略', () {
    test('有服务端哈希时优先 L2，严格模式也不回读', () {
      for (final mode in VerifyMode.values) {
        final decision = decide(mode: mode, serverHash: true);
        expect(decision.level, VerifyLevel.l2);
        expect(decision.strategy, VerifyStrategy.serverChecksum);
      }
    });

    test('无服务端哈希时默认抽样回读（L3）', () {
      final decision = decide();
      expect(decision.level, VerifyLevel.l3);
      expect(decision.strategy, VerifyStrategy.sampledReadback);
    });

    test('无服务端哈希 + 严格模式 → 全量回读（L4）', () {
      final decision = decide(mode: VerifyMode.strict);
      expect(decision.level, VerifyLevel.l4);
      expect(decision.strategy, VerifyStrategy.fullReadback);
    });

    test('不支持 Range 时两级都无从校验', () {
      for (final mode in VerifyMode.values) {
        final decision = decide(mode: mode, range: false);
        expect(decision.strategy, VerifyStrategy.unavailable);
        expect(decision.canVerify, isFalse);
      }
    });

    test('md5 与 sha256 走同一条路径', () {
      expect(
        decide(policy: ChecksumPolicy.md5).strategy,
        decide(policy: ChecksumPolicy.sha256).strategy,
      );
    });
  });

  test('常量与设计文档一致', () {
    expect(VerifyMatrix.sampleBytes, 64 * 1024);
    expect(VerifyMatrix.fullReadChunkBytes, 8 * 1024 * 1024);
    expect(VerifyMatrix.defaultMaxReadbacks, 3);
  });
}
