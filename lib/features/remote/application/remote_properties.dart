import 'dart:math' as math;

import '../../../domain/models/remote.dart';
import '../../../domain/services/remote_service.dart';

/// 一个远端文件夹的递归统计结果。
class RemoteFolderStats {
  const RemoteFolderStats({
    this.bytes = 0,
    this.files = 0,
    this.folders = 0,
    this.scannedFolders = 0,
  });

  /// 文件夹内所有文件的大小之和（递归）。
  final int bytes;

  /// 文件总数（递归）。
  final int files;

  /// 子文件夹总数（递归，不含被统计的这个文件夹本身）。
  final int folders;

  /// 已经拉完列表的目录数（含根目录自己），统计过程中用来看进度。
  final int scannedFolders;
}

/// 递归统计远端目录：总大小、文件数、子文件夹数。
///
/// 逐层调用 [RemoteService.list] 是唯一对 WebDAV 与本地目标都成立的通用方式
/// （`Depth: infinity` 很多服务端不支持，还可能让网盘一次吐回几十万条）。
///
/// 宽目录按层并发拉取（同一层最多 [concurrency] 个请求同时在途），大目录树
/// 不必一个目录一个目录地排队；[isCancelled] 返回 true 时不再发起新请求，
/// 返回已累计的值（已在途的那一批请求会等它们返回）。
///
/// [onProgress] 每拉完一个目录回调一次，供弹框显示「正在统计…」的实时进度。
Future<RemoteFolderStats> collectRemoteFolderStats(
  RemoteService service,
  RemoteConfig remote,
  String rootPath, {
  bool Function()? isCancelled,
  void Function(RemoteFolderStats stats)? onProgress,
  int concurrency = 4,
}) async {
  final limit = math.max(1, concurrency);
  var bytes = 0;
  var files = 0;
  var folders = 0;
  var scannedFolders = 0;

  bool cancelled() => isCancelled?.call() ?? false;
  var next = <String>[];

  Future<void> listOne(String path) async {
    final children = await service.list(remote, path);
    for (final child in children) {
      if (child.isDirectory) {
        folders++;
        next.add(child.path);
      } else {
        files++;
        bytes += child.size;
      }
    }
    scannedFolders++;
    onProgress?.call(
      RemoteFolderStats(
        bytes: bytes,
        files: files,
        folders: folders,
        scannedFolders: scannedFolders,
      ),
    );
  }

  var frontier = <String>[rootPath];
  while (frontier.isNotEmpty) {
    if (cancelled()) break;
    final batch = frontier;
    next = <String>[];
    for (var start = 0; start < batch.length; start += limit) {
      // 第一批发车前的取消判断已在外层做过，避免重复消耗判断回调；
      // 后续批次发车前再检查一次。
      if (start > 0 && cancelled()) break;
      final end = math.min(start + limit, batch.length);
      await Future.wait([for (var i = start; i < end; i++) listOne(batch[i])]);
    }
    frontier = next;
  }
  return RemoteFolderStats(
    bytes: bytes,
    files: files,
    folders: folders,
    scannedFolders: scannedFolders,
  );
}
