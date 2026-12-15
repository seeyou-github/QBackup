import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/lan/pairing.dart';

void main() {
  group('配对码格式', () {
    test('默认生成 8 位、只含安全字符集内的字母数字', () {
      for (var i = 0; i < 50; i++) {
        final code = generatePairingCode();
        expect(code.length, 8);
        expect(isValidPairingCode(code), isTrue);
        expect(RegExp(r'^[A-HJ-NP-Z2-9]+$').hasMatch(code), isTrue);
      }
    });

    test('归一化忽略大小写、空白与连字符', () {
      expect(normalizePairingCode(' abcd-23ef '), 'ABCD23EF');
      expect(isValidPairingCode('abcd23ef'), isTrue);
      expect(isValidPairingCode('ABCD-23EF'), isTrue);
      expect(formatPairingCode('abcd23ef'), 'ABCD-23EF');
    });

    test('自定义配对码可自由输入，空码与超长码被拒绝', () {
      expect(isValidPairingCode(''), isFalse);
      expect(isValidPairingCode('  -  '), isFalse);
      expect(isValidPairingCode('1234567'), isTrue);
      expect(isValidPairingCode('123456789'), isTrue);
      expect(isValidPairingCode('1234567!'), isTrue);
      expect(isValidPairingCode('配对码ABCD23'), isTrue);
      expect(isValidPairingCode(List.filled(64, 'A').join()), isTrue);
      expect(isValidPairingCode(List.filled(65, 'A').join()), isFalse);
    });

    test('明显偏弱的自定义码会被提示', () {
      expect(isWeakPairingCode('AAAAAAAA'), isTrue);
      expect(isWeakPairingCode('12345678'), isTrue);
      expect(isWeakPairingCode('87654321'), isTrue);
      expect(isWeakPairingCode('ABABABAB'), isTrue);
      expect(isWeakPairingCode('12341234'), isTrue);
      expect(isWeakPairingCode('K7M2Q9X4'), isFalse);
    });
  });

  group('配对证明', () {
    test('同一配对码与指纹派生相同密钥（与输入大小写/分隔无关）', () {
      final a = deriveLanPairingKey('ABCD23EF', 'receiver-fp', iterations: 100);
      final b = deriveLanPairingKey(
        'abcd-23ef',
        'receiver-fp',
        iterations: 100,
      );
      expect(a, b);
      final otherSalt = deriveLanPairingKey(
        'ABCD23EF',
        'other-receiver',
        iterations: 100,
      );
      expect(a, isNot(otherSalt));
    });

    test('接收端证明符合约定公式；发送端证明不能互换', () {
      final key = deriveLanPairingKey('ABCD23EF', 'recv', iterations: 100);
      final receiverProof = lanPairProofReceiver(
        key: key,
        receiverFingerprint: 'recv',
        senderFingerprint: 'send',
        nonceS: 'nonce-s',
        nonceR: 'nonce-r',
      );
      final senderProof = lanPairProofSender(
        key: key,
        senderFingerprint: 'send',
        receiverFingerprint: 'recv',
        nonceS: 'nonce-s',
        nonceR: 'nonce-r',
      );
      expect(receiverProof, isNot(senderProof));
      expect(constantTimeEquals(receiverProof, receiverProof), isTrue);
      expect(constantTimeEquals(receiverProof, senderProof), isFalse);
      expect(constantTimeEquals('abc', 'abcd'), isFalse);
      // 任意一个握手随机数变化都会改变证明。
      final otherNonce = lanPairProofReceiver(
        key: key,
        receiverFingerprint: 'recv',
        senderFingerprint: 'send',
        nonceS: 'nonce-s',
        nonceR: 'other',
      );
      expect(constantTimeEquals(receiverProof, otherNonce), isFalse);
      // 错误配对码派生的密钥算出不同证明。
      final wrongKey = deriveLanPairingKey('ZZZZ9999', 'recv', iterations: 100);
      final wrongProof = lanPairProofReceiver(
        key: wrongKey,
        receiverFingerprint: 'recv',
        senderFingerprint: 'send',
        nonceS: 'nonce-s',
        nonceR: 'nonce-r',
      );
      expect(constantTimeEquals(receiverProof, wrongProof), isFalse);
    });
  });

  group('配对失败限速', () {
    test('同一来源 1 分钟内失败 5 次后被锁定，窗口过后恢复', () {
      var now = DateTime.utc(2026, 1, 1, 12);
      final limiter = LanPairingLimiter(clock: () => now);
      for (var i = 0; i < 4; i++) {
        limiter.recordFailure('sender-a');
        expect(limiter.retryAfter('sender-a'), isNull);
      }
      limiter.recordFailure('sender-a');
      final wait = limiter.retryAfter('sender-a');
      expect(wait, isNotNull);
      expect(wait!.inSeconds, inInclusiveRange(1, 60));
      // 另一来源不受影响。
      expect(limiter.retryAfter('sender-b'), isNull);

      now = now.add(const Duration(seconds: 61));
      expect(limiter.retryAfter('sender-a'), isNull);
    });

    test('成功一次清零该来源的失败计数', () {
      final now = DateTime.utc(2026, 1, 1, 12);
      final limiter = LanPairingLimiter(clock: () => now);
      for (var i = 0; i < 5; i++) {
        limiter.recordFailure('sender-a');
      }
      expect(limiter.retryAfter('sender-a'), isNotNull);
      limiter.recordSuccess('sender-a');
      expect(limiter.retryAfter('sender-a'), isNull);
    });

    test('全局连续失败 10 次后所有来源都被锁定', () {
      final now = DateTime.utc(2026, 1, 1, 12);
      final limiter = LanPairingLimiter(clock: () => now);
      for (var i = 0; i < 10; i++) {
        limiter.recordFailure('sender-$i');
      }
      expect(limiter.retryAfter('fresh-sender'), isNotNull);
    });
  });
}
