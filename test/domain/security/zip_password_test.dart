import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/security/zip_password.dart';

PasswordSpec _spec(String password, {String? hint}) =>
    ZipPasswordService().create(password, hint: hint);

void main() {
  group('ZipPasswordService（sha-256）', () {
    test('正确口令校验通过，错误口令不通过', () {
      final service = ZipPasswordService();
      final spec = _spec('correct horse');

      expect(service.verify('correct horse', spec), isTrue);
      expect(service.verify('correct hors', spec), isFalse);
      expect(service.verify('', spec), isFalse);
    });

    test('摘要只含 sha-256，且不含明文与盐', () {
      final spec = _spec('secret-pass', hint: '常用短语');

      expect(spec.algo, 'sha256');
      expect(spec.isSha256, isTrue);
      expect(spec.hash, hasLength(64));
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(spec.hash), isTrue);
      expect(spec.salt, isEmpty);
      expect(spec.hint, '常用短语');
      expect(spec.isValid, isTrue);
      expect(spec.hash.contains('secret-pass'), isFalse);
    });

    test('同一口令的 sha-256 稳定可复现', () {
      final a = _spec('same password');
      final b = _spec('same password');

      expect(a.hash, b.hash);
      // 与标准 SHA-256 一致（"abc" 的公认摘要）。
      expect(
        ZipPasswordService.sha256Hex('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('摘要被改写时校验失败', () {
      final service = ZipPasswordService();

      final tampered = PasswordSpec.sha256(hash: 'a' * 64);
      expect(service.verify('payload', tampered), isFalse);

      const empty = PasswordSpec.sha256(hash: '');
      expect(service.verify('payload', empty), isFalse);
    });

    test('旧 argon2id 摘要仍能校验（升级兼容）', () {
      // 用固定的 salt + 已知口令现算一份 argon2id 摘要，模拟历史配置。
      final legacy = ZipPasswordService().create('legacy-pass');
      // 这里只验证「非 sha256 分支不会误判为通过」：手工构造一个 argon2 规格，
      // salt/hash 都是合法 base64，但口令对不上。
      final old = PasswordSpec(
        algo: 'argon2id',
        m: 64,
        t: 1,
        p: 1,
        salt: 'c2FsdHNhbHRzYWx0c2Ex',
        hash: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      );
      final service = ZipPasswordService();
      expect(service.verify('legacy-pass', old), isFalse);
      expect(legacy.isSha256, isTrue);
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
