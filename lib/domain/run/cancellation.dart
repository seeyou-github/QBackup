import '../../core/errors/app_error.dart';

/// 运行控制令牌：**取消**（放弃这次运行）与**暂停**（可以继续）共用。
///
/// 两者在传输层是一回事——正在流的连接必须立刻断掉，否则「点了没反应」；
/// 区别只在收尾：
/// - 取消 → 运行记成 `cancelled`，检查点虽然留着但不再提供「继续」入口；
/// - 暂停 → 运行记成 `paused`，检查点保留，点「继续」从断点接着跑。
///
/// 所以 [pause] 也会让 [isCancelled] 变真，让所有已有的 `isCancelled` 检查
/// （逐文件循环、扫描器、流式读写）立刻停手；上层用 [isPaused] 决定最终状态。
class CancellationToken {
  bool _cancelled = false;
  bool _paused = false;

  bool get isCancelled => _cancelled;

  /// 这次停止是「暂停」而不是「取消」。
  bool get isPaused => _paused;

  void cancel() => _cancelled = true;

  void pause() {
    _paused = true;
    _cancelled = true;
  }

  void throwIfCancelled() {
    if (!_cancelled) return;
    throw AppError(
      AppErrorCategory.cancelled,
      code: _paused ? 'run.paused' : 'run.cancelled',
    );
  }
}
