import 'dart:math';

import '../../core/errors/app_error.dart';

/// 指数退避 + 抖动（设计文档 §11.2）。
Duration backoffDelay(
  int attempt, {
  Duration base = const Duration(seconds: 1),
  Duration maxDelay = const Duration(seconds: 60),
  double Function()? jitter,
}) {
  final exponent = (1 << (attempt - 1).clamp(0, 6));
  var delay = base * exponent;
  if (delay > maxDelay) delay = maxDelay;
  final factor = jitter?.call() ?? (0.75 + Random().nextDouble() * 0.5);
  return Duration(milliseconds: (delay.inMilliseconds * factor).round());
}

/// 按错误分类决定是否重试与退避时间。
///
/// `network/server/internal` 走指数退避；`conflict` 最多 2 次；`integrity`
/// 由调用方负责整文件重传，本类仅重试 1 次；其余分类（auth/tls/disk/
/// permission/guard/config/cancelled/archive）不重试。
class RetryPolicy {
  RetryPolicy({
    this.maxAttempts = 5,
    this.serverAttempts = 3,
    this.conflictAttempts = 2,
    this.integrityAttempts = 1,
    this.base = const Duration(seconds: 1),
    this.maxDelay = const Duration(seconds: 60),
    double Function()? jitter,
    Future<void> Function(Duration)? sleep,
  }) : _jitter = jitter,
       _sleep = sleep ?? Future<void>.delayed;

  final int maxAttempts;
  final int serverAttempts;
  final int conflictAttempts;
  final int integrityAttempts;
  final Duration base;
  final Duration maxDelay;
  final double Function()? _jitter;
  final Future<void> Function(Duration) _sleep;

  Future<T> execute<T>(Future<T> Function(int attempt) action) async {
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        return await action(attempt);
      } on AppError catch (error) {
        if (!shouldRetry(error, attempt)) rethrow;
        await _sleep(delayFor(attempt, error));
      }
    }
  }

  bool shouldRetry(AppError error, int attempt) => switch (error.category) {
    AppErrorCategory.network ||
    AppErrorCategory.internal => attempt < maxAttempts,
    AppErrorCategory.server => attempt < serverAttempts,
    AppErrorCategory.conflict => attempt <= conflictAttempts,
    AppErrorCategory.integrity => attempt <= integrityAttempts,
    _ => false,
  };

  Duration delayFor(int attempt, [AppError? error]) {
    final retryAfter = error?.retryAfter;
    if (retryAfter != null) {
      return retryAfter > maxDelay ? maxDelay : retryAfter;
    }
    return backoffDelay(
      attempt,
      base: base,
      maxDelay: maxDelay,
      jitter: _jitter,
    );
  }
}

/// 停摆看门狗：连续 [timeout] 无字节进度判定卡死（设计文档 §6.5）。
class StallWatchdog {
  StallWatchdog({
    this.timeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration timeout;
  final DateTime Function() _clock;
  DateTime? _lastProgress;

  void reset() => _lastProgress = _clock();

  void clear() => _lastProgress = null;

  bool get stalled {
    final last = _lastProgress;
    if (last == null) return false;
    return _clock().difference(last) >= timeout;
  }
}
