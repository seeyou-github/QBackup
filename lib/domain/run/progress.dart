import '../models/run_record.dart';

/// 压缩模式的阶段权重（设计文档 §6.7）：压缩占 35%，传输占 65%。
///
/// 两阶段的字节口径不同（压缩读的是源文件字节，传输发的是 zip 字节），
/// 因此不能放进同一个字节分母，改用阶段内比例加权合成整体进度。
const double compressPhaseWeight = 0.35;
const double transferPhaseWeight = 0.65;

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
    this.completedWeight = 0,
    this.phaseWeight = 1,
    this.phaseFraction,
  });

  final RunPhase phase;
  final int totalFiles;
  final int doneFiles;
  final int failedFiles;
  final int totalBytes;
  final int doneBytes;

  /// 进入当前阶段前已完成的整体比重（压缩模式：0 或 0.35）。
  final double completedWeight;

  /// 当前阶段在整体中的比重（压缩模式：0.35 或 0.65）；1 表示不分阶段。
  final double phaseWeight;

  /// 当前阶段内部的 0~1 进度；为空时按字节/文件数推导。
  final double? phaseFraction;

  /// 最近采样窗口内的字节/秒。
  final double speed;

  double get fraction {
    final inner = phaseFraction ?? _innerFraction;
    if (phaseWeight >= 1) return inner;
    return (completedWeight + phaseWeight * inner).clamp(0.0, 1.0).toDouble();
  }

  double get _innerFraction {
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

  RunProgress copyWith({
    RunPhase? phase,
    int? totalFiles,
    int? doneFiles,
    int? failedFiles,
    int? totalBytes,
    int? doneBytes,
    double? speed,
    double? completedWeight,
    double? phaseWeight,
    double? phaseFraction,
  }) => RunProgress(
    phase: phase ?? this.phase,
    totalFiles: totalFiles ?? this.totalFiles,
    doneFiles: doneFiles ?? this.doneFiles,
    failedFiles: failedFiles ?? this.failedFiles,
    totalBytes: totalBytes ?? this.totalBytes,
    doneBytes: doneBytes ?? this.doneBytes,
    speed: speed ?? this.speed,
    completedWeight: completedWeight ?? this.completedWeight,
    phaseWeight: phaseWeight ?? this.phaseWeight,
    phaseFraction: phaseFraction ?? this.phaseFraction,
  );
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
