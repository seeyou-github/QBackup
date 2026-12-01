/// WebDAV 服务端能力探测结果（设计文档 §6.4）；无法确认时按最小能力集处理。
class RemoteCapabilities {
  const RemoteCapabilities({
    this.ocChecksum = false,
    this.nextcloudChunking = false,
    this.canWrite = false,
    this.davClasses = const <String>[],
    this.server = '',
    this.nextcloudVersion,
    this.quotaAvailableBytes,
    this.quotaUsedBytes,
    this.chunkThresholdBytes = defaultChunkThresholdBytes,
  });

  final bool ocChecksum;
  final bool nextcloudChunking;
  final bool canWrite;
  final List<String> davClasses;
  final String server;

  /// 形如 `27.1.4`；无法识别时为 null。
  final String? nextcloudVersion;

  /// 根目录可用字节；服务端未提供或表示「不限」时为 null。
  final int? quotaAvailableBytes;

  /// 根目录已用字节；同上。
  final int? quotaUsedBytes;

  /// 启用分块上传的文件大小阈值（默认 256MiB）。
  final int chunkThresholdBytes;

  static const unknown = RemoteCapabilities();

  /// 单个分块大小（设计文档 §6.4：默认 10MiB）。
  static const defaultChunkSizeBytes = 10 * 1024 * 1024;

  bool get supportsChunking => nextcloudChunking;

  /// 该大小的文件是否应走分块上传：仅 Nextcloud 且达到阈值。
  bool shouldChunk(int fileSize) =>
      nextcloudChunking && fileSize >= chunkThresholdBytes;

  RemoteCapabilities copyWith({
    bool? ocChecksum,
    bool? nextcloudChunking,
    bool? canWrite,
    List<String>? davClasses,
    String? server,
    String? nextcloudVersion,
    int? quotaAvailableBytes,
    int? quotaUsedBytes,
    int? chunkThresholdBytes,
  }) => RemoteCapabilities(
    ocChecksum: ocChecksum ?? this.ocChecksum,
    nextcloudChunking: nextcloudChunking ?? this.nextcloudChunking,
    canWrite: canWrite ?? this.canWrite,
    davClasses: davClasses ?? this.davClasses,
    server: server ?? this.server,
    nextcloudVersion: nextcloudVersion ?? this.nextcloudVersion,
    quotaAvailableBytes: quotaAvailableBytes ?? this.quotaAvailableBytes,
    quotaUsedBytes: quotaUsedBytes ?? this.quotaUsedBytes,
    chunkThresholdBytes: chunkThresholdBytes ?? this.chunkThresholdBytes,
  );

  @override
  String toString() =>
      'RemoteCapabilities(chunk=$nextcloudChunking, oc=$ocChecksum, '
      'write=$canWrite, v=$nextcloudVersion, '
      'quota=$quotaAvailableBytes/$quotaUsedBytes)';
}

/// 分块上传阈值默认值（设计文档 §8.2 `chunkThresholdBytes`）。
const int defaultChunkThresholdBytes = 256 * 1024 * 1024;
