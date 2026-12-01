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

  @override
  String toString() {
    final suffix = code == null ? '' : ': $code';
    final detail = message == null ? '' : ' ($message)';
    return 'AppError(${category.name})$suffix$detail';
  }
}
