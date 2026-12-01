import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/security/zip_password.dart';

/// 测试用低开销参数：Argon2 的强度不是这里要验证的对象，
/// 只验证「同口令同 salt 得同摘要、异口令/异 salt 得异摘要」。
const _fastMemory = 64;
const _fastIterations = 1;

PasswordSpec _spec(String password, {Random? random, String? hint}) =>
    ZipPasswordService(random: random).create(
      password,
      hint: hint,
      memoryKib: _fastMemory,
      iterations: _fastIterations,
    );

void main() {
  group('ZipPasswordService', () {
    test('正确口令校验通过，错误口令不通过', () {
      final service = ZipPasswordService();
      final spec = _spec('correct horse');

      expect(service.verify('correct horse', spec), isTrue);
      expect(service.verify('correct hors', spec), isFalse);
      expect(service.verify('', spec), isFalse);
    });

    test('摘要记录 Argon2id 参数与提示，且不含明文', () {
      final spec = _spec('secret-pass', hint: '常用短语');

      expect(spec.algo, 'argon2id');
      expect(spec.m, _fastMemory);
      expect(spec.t, _fastIterations);
      expect(spec.p, 1);
      expect(spec.hint, '常用短语');
      expect(spec.isValid, isTrue);
      expect(spec.hash.contains('secret-pass'), isFalse);
      expect(spec.salt.contains('secret-pass'), isFalse);
    });

    test('同一口令每次生成不同 salt 与摘要', () {
      final a = _spec('same password');
      final b = _spec('same password');

      expect(a.salt, isNot(b.salt));
      expect(a.hash, isNot(b.hash));
      // 但各自都能校验通过。
      final service = ZipPasswordService();
      expect(service.verify('same password', a), isTrue);
      expect(service.verify('same password', b), isTrue);
    });

    test('固定 salt 时摘要稳定（可复现）', () {
      final a = _spec('repeatable', random: Random(7));
      final b = _spec('repeatable', random: Random(7));

      expect(a.salt, b.salt);
      expect(a.hash, b.hash);
    });

    test('摘要被篡改或格式非法时校验失败', () {
      final service = ZipPasswordService();
      final spec = _spec('payload');

      final tampered = PasswordSpec(
        m: spec.m,
        t: spec.t,
        p: spec.p,
        salt: spec.salt,
        hash: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      );
      expect(service.verify('payload', tampered), isFalse);

      const broken = PasswordSpec(salt: 'not-base64!!', hash: 'also-bad');
      expect(service.verify('payload', broken), isFalse);

      const empty = PasswordSpec(salt: '', hash: '');
      expect(service.verify('payload', empty), isFalse);
    });
  });

  group('PasswordLockout', () {
    test('连续 3 次失败锁定 1 分钟', () {
      var now = DateTime.utc(2026, 1, 1, 12);
      final lockout = PasswordLockout(clock: () => now);

      expect(lockout.isLocked, isFalse);
      lockout.recordFailure();
      lockout.recordFailure();
      expect(lockout.isLocked, isFalse);
      expect(lockout.failures, 2);

      lockout.recordFailure();
      expect(lockout.isLocked, isTrue);
      expect(lockout.remaining, const Duration(minutes: 1));
    });

    test('锁定到期后自动解锁并恢复次数', () {
      var now = DateTime.utc(2026, 1, 1, 12);
      final lockout = PasswordLockout(clock: () => now);
      for (var i = 0; i < 3; i++) {
        lockout.recordFailure();
      }
      expect(lockout.isLocked, isTrue);

      now = now.add(const Duration(seconds: 61));
      expect(lockout.isLocked, isFalse);
      expect(lockout.failures, 0);
      expect(lockout.remaining, Duration.zero);
    });

    test('成功一次清零计数', () {
      var now = DateTime.utc(2026, 1, 1, 12);
      final lockout = PasswordLockout(clock: () => now);
      lockout.recordFailure();
      lockout.recordFailure();
      lockout.recordSuccess();

      expect(lockout.failures, 0);
      lockout.recordFailure();
      expect(lockout.isLocked, isFalse);
    });
  });

  group('ZipPasswordGate', () {
    test('口令正确返回 accepted，错误累计到锁定', () {
      final spec = _spec('gate-pass', hint: '提示语');
      final gate = ZipPasswordGate(spec: spec);

      expect(gate.hint, '提示语');
      expect(gate.submit('wrong'), PasswordCheck.wrongPassword);
      expect(gate.submit('wrong'), PasswordCheck.wrongPassword);
      expect(gate.submit('wrong'), PasswordCheck.locked);
      expect(gate.isLocked, isTrue);
      // 锁定期间即使口令正确也拒绝，避免被用来试错。
      expect(gate.submit('gate-pass'), PasswordCheck.locked);
    });

    test('正确口令重置失败计数', () {
      final gate = ZipPasswordGate(spec: _spec('reset-pass'));

      expect(gate.submit('nope'), PasswordCheck.wrongPassword);
      expect(gate.submit('reset-pass'), PasswordCheck.accepted);
      expect(gate.lockout.failures, 0);
      expect(gate.isLocked, isFalse);
    });
  });
}
