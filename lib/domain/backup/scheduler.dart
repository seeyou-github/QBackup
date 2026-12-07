import 'dart:async';

import 'bundle.dart';

/// 自动备份的持久状态：上次上传时间与内容摘要。
class AutoBackupState {
  const AutoBackupState({this.lastUploadedAt, this.digest});

  static const empty = AutoBackupState();

  final DateTime? lastUploadedAt;
  final String? digest;
}

/// 状态存取端口；实现落在 Settings 表，domain 只依赖接口。
abstract class AutoBackupStateStore {
  Future<AutoBackupState> load();

  Future<void> save(AutoBackupState state);
}

/// 定时器端口，便于测试手动触发。
abstract class BackupTimer {
  void cancel();
}

typedef BackupTimerFactory = BackupTimer Function(
  Duration delay,
  void Function() callback,
);

BackupTimer _defaultTimerFactory(Duration delay, void Function() callback) =>
    _RealTimer(Timer(delay, callback));

class _RealTimer implements BackupTimer {
  _RealTimer(this._timer);

  final Timer _timer;

  @override
  void cancel() => _timer.cancel();
}

/// 一次自动备份的结果。
enum AutoBackupOutcome {
  /// 已上传。
  uploaded,

  /// 内容与上次相同，跳过。
  skippedUnchanged,

  /// 还原/导入期间暂停，本次不执行。
  skippedPaused,

  /// 距上次上传还没到 [AutoBackupScheduler.minGap]：这次不做，但已经排到
  /// 间隔末尾，改动不会丢。
  deferred,

  /// 上传或汇总失败（不抛出，交给调用方记日志）。
  failed,
}

/// 自动备份调度器（设计文档 §6.10）：变更防抖 → 最小间隔 → 内容摘要比对 → 上传。
///
/// - 变更触发：每次 [markChanged] 重置 30s 防抖窗口，窗口结束只上传一次；
/// - 最小间隔 [minGap]：两次上传至少隔 10 分钟。配置改得频繁时（连着调几个
///   设置、跑完任务又改任务）别把 WebDAV 当实时同步用，凑到间隔末尾再传一次；
/// - 启动补备：距上次上传超过 24h 才跑，延迟 1 分钟避开冷启动高峰；
/// - 摘要相同则跳过，避免频繁编辑任务时反复上传；
/// - 还原期间 [pause]，结束后 [resume] 并补一次。
class AutoBackupScheduler {
  AutoBackupScheduler({
    required this.stateStore,
    required this.snapshot,
    required this.upload,
    this.debounce = const Duration(seconds: 30),
    this.startupDelay = const Duration(minutes: 1),
    this.minInterval = const Duration(hours: 24),
    this.minGap = const Duration(minutes: 10),
    DateTime Function()? clock,
    BackupTimerFactory? timerFactory,
  }) : _clock = clock ?? DateTime.now,
       _timerFactory = timerFactory ?? _defaultTimerFactory;

  final AutoBackupStateStore stateStore;

  /// 汇总当前配置（通常是 `BackupService.collect()`）。
  final Future<BackupBundle> Function() snapshot;

  /// 上传（固定名自动备份）。
  final Future<void> Function(BackupBundle bundle) upload;

  final Duration debounce;

  /// 冷启动补备的延迟，避开启动高峰。
  final Duration startupDelay;

  /// 「上次上传」距今超过这么久，冷启动才补一次。
  final Duration minInterval;

  /// 两次上传之间的最小间隔。
  final Duration minGap;

  final DateTime Function() _clock;
  final BackupTimerFactory _timerFactory;

  BackupTimer? _timer;
  bool _paused = false;
  bool _dirtyWhilePaused = false;
  bool _running = false;
  bool _disposed = false;

  /// 是否处于暂停（还原/导入期间）。
  bool get paused => _paused;

  /// 冷启动补备：距上次上传超过 [minInterval] 才安排一次。
  /// 返回是否真的安排了补备。
  Future<bool> start() async {
    if (_disposed || _paused) return false;
    final state = await stateStore.load();
    final last = state.lastUploadedAt;
    if (last != null && _clock().difference(last) < minInterval) return false;
    _schedule(startupDelay);
    return true;
  }

  /// 配置变更：重置防抖窗口。
  void markChanged() {
    if (_disposed) return;
    if (_paused) {
      _dirtyWhilePaused = true;
      return;
    }
    _schedule(debounce);
  }

  void pause() => _paused = true;

  /// 恢复后若暂停期间有变更，补一次（仍走防抖）。
  void resume() {
    if (!_paused) return;
    _paused = false;
    if (_dirtyWhilePaused) {
      _dirtyWhilePaused = false;
      _schedule(debounce);
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }

  /// 立即执行一次（测试与「立即备份」按钮）。
  ///
  /// 距上次上传不足 [minGap] 时不做，但会把这次排到间隔末尾再跑：
  /// 改动本身不能因为「刚刚传过」被丢掉。
  Future<AutoBackupOutcome> runNow() async {
    if (_disposed) return AutoBackupOutcome.skippedPaused;
    if (_paused) return AutoBackupOutcome.skippedPaused;
    if (_running) return AutoBackupOutcome.skippedUnchanged;
    _running = true;
    try {
      final previous = await stateStore.load();
      final last = previous.lastUploadedAt;
      if (last != null) {
        final elapsed = _clock().difference(last);
        if (elapsed < minGap) {
          final wait = minGap - elapsed;
          // 排到间隔末尾；期间再有变更只会重置到同一位置附近（防抖更短时）。
          _schedule(wait);
          return AutoBackupOutcome.deferred;
        }
      }
      final bundle = await snapshot();
      if (previous.digest != null && previous.digest == bundle.digest) {
        return AutoBackupOutcome.skippedUnchanged;
      }
      await upload(bundle);
      await stateStore.save(
        AutoBackupState(
          lastUploadedAt: _clock().toUtc(),
          digest: bundle.digest,
        ),
      );
      return AutoBackupOutcome.uploaded;
    } on Object {
      return AutoBackupOutcome.failed;
    } finally {
      _running = false;
    }
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = _timerFactory(delay, () {
      _timer = null;
      // 定时器回调是同步的，结果交给 runNow 的调用方语义（内部已吞异常）。
      unawaited(runNow());
    });
  }
}
