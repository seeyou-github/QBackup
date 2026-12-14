import 'fs_entry.dart';

class RemoteEntry extends FsEntry {
  const RemoteEntry({
    required super.path,
    required super.isDirectory,
    super.size,
    super.modified,
    this.created,
    this.etag,
    this.serverChecksums = const {},
  });

  /// 创建时间。WebDAV 的 `creationdate` / 本地文件的 ctime；服务端不提供时为空。
  ///
  /// 与 [modified] 不同：它是「这份内容是什么时候建出来的」，属性弹框要显示它，
  /// 增量判断仍然只看 [modified] 与大小。
  final DateTime? created;

  final String? etag;
  final Map<String, String> serverChecksums;

  FsEntry toFsEntry() => FsEntry(
    path: path,
    isDirectory: isDirectory,
    size: size,
    modified: modified,
  );
}
