enum AppErrorCategory {
  auth,
  network,
  server,
  tls,
  disk,
  permission,
  integrity,
  guard,
  conflict,
  cancelled,
  archive,
  config,
  internal,
}

class AppError implements Exception {
  const AppError(this.category, {this.code, this.message, this.retryAfter});

  final AppErrorCategory category;
  final String? code;
  final String? message;

  /// 服务端建议的重试等待（429 `Retry-After`）。
  final Duration? retryAfter;

  bool get isRetryable => switch (category) {
    AppErrorCategory.network ||
    AppErrorCategory.server ||
    AppErrorCategory.integrity ||
    AppErrorCategory.conflict ||
    AppErrorCategory.internal => true,
    _ => false,
  };

  /// 给用户看的简短描述：`code` 或 `code · message`。
  ///
  /// 只显示 code 时定位问题太难（`task.invalid` 到底是哪条校验），
  /// 所以把底层 message 一并带上——它是给人读的，不是堆栈。
  String get summary {
    final label = (code ?? category.name).trim();
    final detail = (message ?? '').trim();
    return detail.isEmpty ? label : '$label · $detail';
  }

  @override
  String toString() {
    final suffix = code == null ? '' : ': $code';
    final detail = message == null ? '' : ' ($message)';
    return 'AppError(${category.name})$suffix$detail';
  }
}
