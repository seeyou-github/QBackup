import '../models/run_record.dart';

/// 一次性进度快照（设计文档 §6.5）：由聚合器按采样窗口计算速度与 ETA。
class RunProgress {
  const RunProgress({
    required this.phase,
    required this.totalFiles,
    required this.doneFiles,
    required this.failedFiles,
    required this.totalBytes,
    required this.doneBytes,
    required this.speed,
  });

  final RunPhase phase;
  final int totalFiles;
  final int doneFiles;
  final int failedFiles;
  final int totalBytes;
  final int doneBytes;

  /// 最近采样窗口内的字节/秒。
  final double speed;

  double get fraction {
    if (totalBytes > 0) {
      return (doneBytes / totalBytes).clamp(0, 1).toDouble();
    }
    if (totalFiles == 0) return 0;
    return (doneFiles / totalFiles).clamp(0, 1).toDouble();
  }

  Duration? get eta {
    if (speed <= 0) return null;
    final remaining = totalBytes - doneBytes;
    if (remaining <= 0) return Duration.zero;
    return Duration(milliseconds: (remaining / speed * 1000).round());
  }
}

/// 进度聚合：500ms 采样由调用方驱动（[addBytes]），速度按滑动窗口计算。
class ProgressAggregator {
  ProgressAggregator({
    this.sampleWindow = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration sampleWindow;
  final DateTime Function() _clock;
  final List<({DateTime time, int bytes})> _samples = [];

  RunPhase phase = RunPhase.idle;
  int totalFiles = 0;
  int totalBytes = 0;
  int doneFiles = 0;
  int failedFiles = 0;
  int doneBytes = 0;

  void begin({
    required RunPhase phase,
    required int files,
    required int bytes,
  }) {
    this.phase = phase;
    totalFiles = files;
    totalBytes = bytes;
    doneFiles = 0;
    failedFiles = 0;
    doneBytes = 0;
    _samples.clear();
  }

  void addBytes(int delta) {
    if (delta <= 0) return;
    doneBytes += delta;
    final now = _clock();
    _samples.add((time: now, bytes: delta));
    _prune(now);
  }

  void fileDone() => doneFiles++;

  void fileFailed() => failedFiles++;

  void setPhase(RunPhase value) => phase = value;

  double get speed {
    final now = _clock();
    _prune(now);
    if (_samples.isEmpty) return 0;
    var total = 0;
    for (final sample in _samples) {
      total += sample.bytes;
    }
    final windowSeconds = sampleWindow.inMilliseconds / 1000;
    return windowSeconds <= 0 ? 0 : total / windowSeconds;
  }

  RunProgress snapshot() => RunProgress(
    phase: phase,
    totalFiles: totalFiles,
    doneFiles: doneFiles,
    failedFiles: failedFiles,
    totalBytes: totalBytes,
    doneBytes: doneBytes,
    speed: speed,
  );

  void _prune(DateTime now) {
    _samples.removeWhere(
      (sample) => now.difference(sample.time) > sampleWindow,
    );
  }
}
