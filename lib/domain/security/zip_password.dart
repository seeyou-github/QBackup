import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import '../models/compress_config.dart';

/// 口令校验结果。
enum PasswordCheck { accepted, wrongPassword, locked }

/// Argon2id 口令派生（设计文档 §9.5）。
///
/// 只保存 `hash + salt + 提示`；明文口令仅存在于内存中的本次调用栈里，
/// 既不落盘也不做任何缓存。参数默认 m=64MiB、t=3、p=1、salt 16B。
class ZipPasswordService {
  ZipPasswordService({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  /// 内存成本，单位 KiB（Argon2 的 memory 参数按 1KiB 块计）。
  static const defaultMemoryKib = 65536;

  /// 迭代次数。
  static const defaultIterations = 3;

  /// 并行度。
  static const defaultLanes = 1;

  static const saltBytes = 16;
  static const keyBytes = 32;

  /// 生成口令摘要，可直接存入 [CompressConfig.password]。
  PasswordSpec create(
    String password, {
    String? hint,
    int memoryKib = defaultMemoryKib,
    int iterations = defaultIterations,
    int lanes = defaultLanes,
  }) {
    final salt = Uint8List.fromList(
      List<int>.generate(saltBytes, (_) => _random.nextInt(256)),
    );
    final digest = _derive(
      password: password,
      salt: salt,
      memoryKib: memoryKib,
      iterations: iterations,
      lanes: lanes,
    );
    return PasswordSpec(
      algo: 'argon2id',
      m: memoryKib,
      t: iterations,
      p: lanes,
      salt: base64Encode(salt),
      hash: base64Encode(digest),
      hint: hint,
    );
  }

  /// 校验口令；参数取自 [spec]，因此改动默认参数不会让旧摘要失效。
  bool verify(String password, PasswordSpec spec) {
    final Uint8List salt;
    final Uint8List expected;
    try {
      salt = base64Decode(spec.salt);
      expected = base64Decode(spec.hash);
    } on FormatException {
      return false;
    }
    if (salt.isEmpty || expected.isEmpty) return false;

    final actual = _derive(
      password: password,
      salt: salt,
      memoryKib: spec.m,
      iterations: spec.t,
      lanes: spec.p,
    );
    return _constantTimeEquals(actual, expected);
  }

  Uint8List _derive({
    required String password,
    required Uint8List salt,
    required int memoryKib,
    required int iterations,
    required int lanes,
  }) {
    final generator = Argon2BytesGenerator();
    generator.init(
      Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        salt,
        desiredKeyLength: keyBytes,
        iterations: iterations,
        memory: memoryKib,
        lanes: lanes,
      ),
    );
    final output = Uint8List(keyBytes);
    generator.deriveKey(utf8.encode(password), 0, output, 0);
    return output;
  }

  /// 定长比较，避免按字节短路泄露匹配长度。
  bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

/// 口令尝试限制：连续错误 3 次锁定 1 分钟（§9.5）。
class PasswordLockout {
  PasswordLockout({
    this.maxAttempts = 3,
    this.lockDuration = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int maxAttempts;
  final Duration lockDuration;
  final DateTime Function() _clock;

  int _failures = 0;
  DateTime? _lockedUntil;

  int get failures => _failures;

  bool get isLocked {
    final until = _lockedUntil;
    if (until == null) return false;
    if (_clock().isBefore(until)) return true;
    // 锁定到期后清零，重新给满次数。
    _lockedUntil = null;
    _failures = 0;
    return false;
  }

  /// 剩余锁定时间；未锁定时为零。
  Duration get remaining {
    final until = _lockedUntil;
    if (until == null || !isLocked) return Duration.zero;
    return until.difference(_clock());
  }

  void recordFailure() {
    if (isLocked) return;
    _failures++;
    if (_failures >= maxAttempts) {
      _lockedUntil = _clock().add(lockDuration);
      _failures = 0;
    }
  }

  void recordSuccess() {
    _failures = 0;
    _lockedUntil = null;
  }
}

/// 运行时口令门禁：把 [ZipPasswordService] 与 [PasswordLockout] 组合成
/// 一次「输入 → 校验」的判定，界面只消费结果，不接触 hash 细节。
class ZipPasswordGate {
  ZipPasswordGate({
    required this.spec,
    ZipPasswordService? service,
    PasswordLockout? lockout,
  }) : _service = service ?? ZipPasswordService(),
       lockout = lockout ?? PasswordLockout();

  final PasswordSpec spec;
  final ZipPasswordService _service;
  final PasswordLockout lockout;

  /// 提示语，界面在输入框上方展示（可为空）。
  String? get hint => spec.hint;

  bool get isLocked => lockout.isLocked;

  Duration get lockRemaining => lockout.remaining;

  PasswordCheck submit(String password) {
    if (lockout.isLocked) return PasswordCheck.locked;
    if (_service.verify(password, spec)) {
      lockout.recordSuccess();
      return PasswordCheck.accepted;
    }
    lockout.recordFailure();
    return lockout.isLocked
        ? PasswordCheck.locked
        : PasswordCheck.wrongPassword;
  }
}
