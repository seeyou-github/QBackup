/// WebDAV 服务端能力探测结果（设计文档 §6.4）；无法确认时按最小能力集处理。
///
/// 只看服务端**声明了什么**，不看它是哪个品牌的实现：早先按 `Server` 头里的
/// 品牌名来决定要不要分块上传，结果换个发行版（或反向代理改写了 Server 头）
/// 就退化成单流。现在统一按 DAV 扩展判断。
class RemoteCapabilities {
  const RemoteCapabilities({
    this.ocChecksum = false,
    this.chunkUpload = false,
    this.canWrite = false,
    this.davClasses = const <String>[],
    this.server = '',
    this.quotaAvailableBytes,
    this.quotaUsedBytes,
  });

  /// 服务端支持 `OC-Checksum`（服务端算好的文件哈希）。
  final bool ocChecksum;

  /// 服务端声明支持分块上传（`DAV: extended-mkcol`）。
  ///
  /// 分块上传靠「建分块目录 → 逐块 PUT → MOVE `.file` 触发合并」这套约定，
  /// 支持它的实现会在 `DAV` 头里带上 `extended-mkcol`。不带的服务器走整文件
  /// 流式 PUT——硬试只会白传一遍再回退。
  final bool chunkUpload;

  final bool canWrite;
  final List<String> davClasses;
  final String server;

  /// 根目录可用字节；服务端未提供或表示「不限」时为 null。
  final int? quotaAvailableBytes;

  /// 根目录已用字节；同上。
  final int? quotaUsedBytes;

  static const unknown = RemoteCapabilities();

  /// 单个分块大小（设计文档 §6.4：默认 10MiB）。
  static const defaultChunkSizeBytes = 10 * 1024 * 1024;

  RemoteCapabilities copyWith({
    bool? ocChecksum,
    bool? chunkUpload,
    bool? canWrite,
    List<String>? davClasses,
    String? server,
    int? quotaAvailableBytes,
    int? quotaUsedBytes,
  }) => RemoteCapabilities(
    ocChecksum: ocChecksum ?? this.ocChecksum,
    chunkUpload: chunkUpload ?? this.chunkUpload,
    canWrite: canWrite ?? this.canWrite,
    davClasses: davClasses ?? this.davClasses,
    server: server ?? this.server,
    quotaAvailableBytes: quotaAvailableBytes ?? this.quotaAvailableBytes,
    quotaUsedBytes: quotaUsedBytes ?? this.quotaUsedBytes,
  );

  @override
  String toString() =>
      'RemoteCapabilities(chunk=$chunkUpload, oc=$ocChecksum, '
      'write=$canWrite, server=$server, '
      'quota=$quotaAvailableBytes/$quotaUsedBytes)';
}

/// 分块上传阈值默认值（设计文档 §8.2 `chunkThresholdBytes`）。
///
/// 10MB 与单块大小一致：达到这个大小就走「分块 PUT + MOVE」，暂停 / 断线后
/// 能按块续传；再小的文件用整份 PUT 更省往返。
const int defaultChunkThresholdBytes = 10 * 1024 * 1024;
