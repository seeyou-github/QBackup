/// WebDAV 服务端能力探测结果（设计文档 §6.4）；无法确认时按最小能力集处理。
class RemoteCapabilities {
  const RemoteCapabilities({
    this.ocChecksum = false,
    this.nextcloudChunking = false,
    this.canWrite = false,
    this.davClasses = const <String>[],
    this.server = '',
  });

  final bool ocChecksum;
  final bool nextcloudChunking;
  final bool canWrite;
  final List<String> davClasses;
  final String server;

  static const unknown = RemoteCapabilities();
}
