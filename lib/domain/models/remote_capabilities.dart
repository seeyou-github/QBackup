/// WebDAV 服务端能力探测结果（设计文档 §6.4）；无法确认时按最小能力集处理。
///
/// 只看服务端**声明了什么**，不看它是哪个品牌的实现。上传不再有分块路线：
/// 通用 WebDAV 没有可移植的分块组装约定，一律整文件流式 PUT。
class RemoteCapabilities {
  const RemoteCapabilities({
    this.ocChecksum = false,
    this.canWrite = false,
    this.davClasses = const <String>[],
    this.server = '',
    this.quotaAvailableBytes,
    this.quotaUsedBytes,
  });

  /// 服务端支持 `OC-Checksum`（服务端算好的文件哈希）。
  final bool ocChecksum;

  final bool canWrite;
  final List<String> davClasses;
  final String server;

  /// 根目录可用字节；服务端未提供或表示「不限」时为 null。
  final int? quotaAvailableBytes;

  /// 根目录已用字节；同上。
  final int? quotaUsedBytes;

  static const unknown = RemoteCapabilities();

  RemoteCapabilities copyWith({
    bool? ocChecksum,
    bool? canWrite,
    List<String>? davClasses,
    String? server,
    int? quotaAvailableBytes,
    int? quotaUsedBytes,
  }) => RemoteCapabilities(
    ocChecksum: ocChecksum ?? this.ocChecksum,
    canWrite: canWrite ?? this.canWrite,
    davClasses: davClasses ?? this.davClasses,
    server: server ?? this.server,
    quotaAvailableBytes: quotaAvailableBytes ?? this.quotaAvailableBytes,
    quotaUsedBytes: quotaUsedBytes ?? this.quotaUsedBytes,
  );

  @override
  String toString() =>
      'RemoteCapabilities(oc=$ocChecksum, '
      'write=$canWrite, server=$server, '
      'quota=$quotaAvailableBytes/$quotaUsedBytes)';
}
