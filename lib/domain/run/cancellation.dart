import '../../core/errors/app_error.dart';

class CancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) {
      throw const AppError(AppErrorCategory.cancelled, code: 'run.cancelled');
    }
  }
}
