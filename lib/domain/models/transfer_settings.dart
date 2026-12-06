/// 全局传输参数（「我的 → 设置 → 传输」）。
///
/// 这些参数**与任务无关**：作用范围是所有任务、所有远端。早先放在任务编辑页
/// 上，结果是同一个远端被十个任务用十种并发去压——服务端限流了都不知道是谁
/// 干的。统一成一份，用户调一次就够了。
///
/// 四个参数的分工：
/// - [uploadConcurrency]：同时上传几个文件；分块上传时也是同时 PUT 几个块，
///   所以它是「这个方向最多开几条连接」的上限；
/// - [downloadConcurrency]：同时下载几个文件；
/// - [segmentSizeBytes]：单个文件下载时按多大切段；0 表示**不分段**；
/// - [segmentConcurrency]：单个文件内同时拉几段，不分段时这一项不生效。
///
/// 注意乘数关系：实际连接数 ≈ 文件并发 × 单文件连接数。默认 2×4 = 8 条，
/// 再高对家用 WebDAV 服务端收益递减，还容易被限流。
class TransferSettings {
  const TransferSettings({
    this.uploadConcurrency = defaultUploadConcurrency,
    this.downloadConcurrency = defaultDownloadConcurrency,
    this.segmentSizeBytes = defaultSegmentSizeBytes,
    this.segmentConcurrency = defaultSegmentConcurrency,
  });

  static const int defaultUploadConcurrency = 2;
  static const int defaultDownloadConcurrency = 2;

  /// 「不分段」的哨兵值：段长 0 表示整个文件走单流。
  ///
  /// 这也是出厂默认。绝大多数家用 WebDAV 服务端单连接就能跑满带宽，硬切段只会
  /// 多开连接、多占内存、还更容易撞上服务端限流；需要时用户在设置里手动打开。
  static const int segmentSizeOff = 0;

  static const int defaultSegmentSizeBytes = segmentSizeOff;
  static const int defaultSegmentConcurrency = 4;

  /// 文件级并发的取值范围（与任务编辑页原下拉一致，1~16）。
  static const int minConcurrency = 1;
  static const int maxConcurrency = 16;

  /// 分段并发的取值范围。
  static const int minSegmentConcurrency = 1;
  static const int maxSegmentConcurrency = 8;

  /// 段长的可选项与硬边界；首项 0 = 不分段。
  static const List<int> segmentSizeChoices = [
    segmentSizeOff,
    1024 * 1024,
    2 * 1024 * 1024,
    5 * 1024 * 1024,
    10 * 1024 * 1024,
    20 * 1024 * 1024,
    50 * 1024 * 1024,
  ];
  static const int minSegmentSizeBytes = 1024 * 1024;
  static const int maxSegmentSizeBytes = 128 * 1024 * 1024;

  final int uploadConcurrency;
  final int downloadConcurrency;
  final int segmentSizeBytes;
  final int segmentConcurrency;

  /// 是否启用分段下载；false 时 [segmentConcurrency] 不生效。
  bool get segmentEnabled => segmentSizeBytes > 0;

  TransferSettings copyWith({
    int? uploadConcurrency,
    int? downloadConcurrency,
    int? segmentSizeBytes,
    int? segmentConcurrency,
  }) => TransferSettings(
    uploadConcurrency: uploadConcurrency ?? this.uploadConcurrency,
    downloadConcurrency: downloadConcurrency ?? this.downloadConcurrency,
    segmentSizeBytes: segmentSizeBytes ?? this.segmentSizeBytes,
    segmentConcurrency: segmentConcurrency ?? this.segmentConcurrency,
  );

  /// 从设置表（key-value 字符串）还原；缺失或越界的项各自回落到默认值。
  ///
  /// 逐项校验而不是「一处不合法就整份丢弃」：用户手改过数据库、或老版本
  /// 留下一个 0，也只该让那一项回默认，不该把另外三项也重置。
  factory TransferSettings.fromMap(Map<String, String> values) {
    int read(String key, int fallback, int min, int max) {
      final parsed = int.tryParse(values[key] ?? '');
      if (parsed == null || parsed < min || parsed > max) return fallback;
      return parsed;
    }

    return TransferSettings(
      uploadConcurrency: read(
        uploadConcurrencyKey,
        defaultUploadConcurrency,
        minConcurrency,
        maxConcurrency,
      ),
      downloadConcurrency: read(
        downloadConcurrencyKey,
        defaultDownloadConcurrency,
        minConcurrency,
        maxConcurrency,
      ),
      segmentSizeBytes: _segmentSizeFrom(values[segmentSizeKey]),
      segmentConcurrency: read(
        segmentConcurrencyKey,
        defaultSegmentConcurrency,
        minSegmentConcurrency,
        maxSegmentConcurrency,
      ),
    );
  }

  /// 段长单独解析：0（不分段）是合法值，不能按「低于下限就回默认」处理。
  static int _segmentSizeFrom(String? raw) {
    final parsed = int.tryParse(raw ?? '');
    if (parsed == null) return defaultSegmentSizeBytes;
    if (parsed == segmentSizeOff) return segmentSizeOff;
    if (parsed < minSegmentSizeBytes || parsed > maxSegmentSizeBytes) {
      return defaultSegmentSizeBytes;
    }
    return parsed;
  }

  Map<String, String> toMap() => {
    uploadConcurrencyKey: '$uploadConcurrency',
    downloadConcurrencyKey: '$downloadConcurrency',
    segmentSizeKey: '$segmentSizeBytes',
    segmentConcurrencyKey: '$segmentConcurrency',
  };

  /// 段长的展示文案：`10 MB`（1024 进制，跟文件管理器口径一致）。
  static String formatSegmentSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    final text = mb == mb.roundToDouble()
        ? mb.toStringAsFixed(0)
        : mb.toStringAsFixed(1);
    return '$text MB';
  }

  @override
  bool operator ==(Object other) =>
      other is TransferSettings &&
      other.uploadConcurrency == uploadConcurrency &&
      other.downloadConcurrency == downloadConcurrency &&
      other.segmentSizeBytes == segmentSizeBytes &&
      other.segmentConcurrency == segmentConcurrency;

  @override
  int get hashCode => Object.hash(
    uploadConcurrency,
    downloadConcurrency,
    segmentSizeBytes,
    segmentConcurrency,
  );

  @override
  String toString() =>
      'TransferSettings(up=$uploadConcurrency, down=$downloadConcurrency, '
      'segment=$segmentSizeBytes/$segmentConcurrency)';
}

const String uploadConcurrencyKey = 'transfer.uploadConcurrency';
const String downloadConcurrencyKey = 'transfer.downloadConcurrency';
const String segmentSizeKey = 'transfer.segmentSizeBytes';
const String segmentConcurrencyKey = 'transfer.segmentConcurrency';
