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
    this.smoothSpeed = 0,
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

  /// 最近 1 秒的平均字节/秒：给用户看的实时网速，够灵敏。
  final double speed;

  /// 展示用的网速：优先用 5 秒平滑值。
  ///
  /// 1 秒窗口在逐文件 PUT 的链路上抖动很大：MKCOL、等响应、代理缓冲区排空
  /// 期间没有字节回调，速度会掉到 0；一次回调补上一批字节时又冲到峰值。直接
  /// 展示 1 秒值会出现「0 B/s 与峰值来回跳」，而且和下面的剩余时间对不上。
  /// 平滑值更接近真实吞吐，也正好是 ETA 的估算依据。
  double get displaySpeed => smoothSpeed > 0 ? smoothSpeed : speed;

  /// 最近 5 秒的平均字节/秒：只用来算剩余时间。
  ///
  /// 1 秒窗口抖动太大，直接拿它推 ETA 会出现「剩余 3 分钟 / 剩余 1 天」来回跳；
  /// 展示用灵敏值、估算用平滑值，两边都说得通。为 0 时退回 [speed]。
  final double smoothSpeed;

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
    final rate = smoothSpeed > 0 ? smoothSpeed : speed;
    if (rate <= 0) return null;
    final remaining = totalBytes - doneBytes;
    if (remaining <= 0) return Duration.zero;
    return Duration(milliseconds: (remaining / rate * 1000).round());
  }

  RunProgress copyWith({
    RunPhase? phase,
    int? totalFiles,
    int? doneFiles,
    int? failedFiles,
    int? totalBytes,
    int? doneBytes,
    double? speed,
    double? smoothSpeed,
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
    smoothSpeed: smoothSpeed ?? this.smoothSpeed,
    completedWeight: completedWeight ?? this.completedWeight,
    phaseWeight: phaseWeight ?? this.phaseWeight,
    phaseFraction: phaseFraction ?? this.phaseFraction,
  );
}

/// 进度聚合：500ms 采样由调用方驱动（[addBytes]），速度按滑动窗口计算。
class ProgressAggregator {
  ProgressAggregator({
    this.sampleWindow = const Duration(seconds: 5),
    this.recentWindow = const Duration(seconds: 1),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// ETA 用的平滑窗口。
  final Duration sampleWindow;

  /// 展示用的实时网速窗口（1 秒平均）。
  final Duration recentWindow;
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
    setDoneBytes(doneBytes + delta);
  }

  /// 直接把「已完成字节」设为绝对值。
  ///
  /// 传输层给的是「这个文件累计传到哪了」，多个文件并发时不能简单累加增量：
  /// 重试会让累计值回退，增量法会重复计数。这里用绝对值收口，增量只用于
  /// 速度采样。
  void setDoneBytes(int value) {
    final next = value < 0 ? 0 : value;
    final delta = next - doneBytes;
    doneBytes = next;
    if (delta <= 0) return;
    final now = _clock();
    _samples.add((time: now, bytes: delta));
    _prune(now);
  }

  void fileDone() => doneFiles++;

  void fileFailed() => failedFiles++;

  void setPhase(RunPhase value) => phase = value;

  /// 最近 [recentWindow]（默认 1 秒）的平均字节/秒。
  double get speed => _averageOver(recentWindow);

  /// 最近 [sampleWindow]（默认 5 秒）的平均字节/秒，ETA 专用。
  double get smoothSpeed => _averageOver(sampleWindow);

  double _averageOver(Duration window) {
    final now = _clock();
    _prune(now);
    if (_samples.isEmpty) return 0;
    final seconds = window.inMilliseconds / 1000;
    if (seconds <= 0) return 0;
    var total = 0;
    for (final sample in _samples) {
      if (now.difference(sample.time) <= window) total += sample.bytes;
    }
    return total / seconds;
  }

  RunProgress snapshot() => RunProgress(
    phase: phase,
    totalFiles: totalFiles,
    doneFiles: doneFiles,
    failedFiles: failedFiles,
    totalBytes: totalBytes,
    doneBytes: doneBytes,
    speed: speed,
    smoothSpeed: smoothSpeed,
  );

  void _prune(DateTime now) {
    _samples.removeWhere(
      (sample) => now.difference(sample.time) > sampleWindow,
    );
  }
}
