import '../../../domain/models/remote.dart';
import '../../../domain/services/remote_service.dart';

/// 一个远端文件夹的递归统计结果。
class RemoteFolderStats {
  const RemoteFolderStats({this.bytes = 0, this.files = 0, this.folders = 0});

  /// 文件夹内所有文件的大小之和（递归）。
  final int bytes;

  /// 文件总数（递归）。
  final int files;

  /// 子文件夹总数（递归，不含被统计的这个文件夹本身）。
  final int folders;
}

/// 递归统计远端目录：总大小、文件数、子文件夹数。
///
/// 逐层调用 [RemoteService.list] 是唯一对 WebDAV 与本地目标都成立的通用方式
/// （`Depth: infinity` 很多服务端不支持，还可能让网盘一次吐回几十万条）。
///
/// [isCancelled] 返回 true 时提前收尾并返回已累计的值：属性弹框关掉后不该
/// 继续在后台一层层拉目录。
Future<RemoteFolderStats> collectRemoteFolderStats(
  RemoteService service,
  RemoteConfig remote,
  String rootPath, {
  bool Function()? isCancelled,
}) async {
  var bytes = 0;
  var files = 0;
  var folders = 0;
  final pending = <String>[rootPath];

  while (pending.isNotEmpty) {
    if (isCancelled?.call() ?? false) break;
    final path = pending.removeLast();
    final children = await service.list(remote, path);
    for (final child in children) {
      if (child.isDirectory) {
        folders++;
        pending.add(child.path);
      } else {
        files++;
        bytes += child.size;
      }
    }
  }
  return RemoteFolderStats(bytes: bytes, files: files, folders: folders);
}
