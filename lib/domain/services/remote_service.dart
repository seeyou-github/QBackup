import '../models/remote.dart';
import '../models/remote_capabilities.dart';
import '../models/remote_entry.dart';

/// 远端操作的统一接口（设计文档 §8.1）。
abstract class RemoteService {
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg);

  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path);

  Future<void> mkdir(RemoteConfig cfg, String path);

  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath,
  );

  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath,
  );
}

/// 可选能力：支持删除远端文件的实现（WebDAV 的 `DELETE`）。
///
/// 不放进 [RemoteService] 是因为并非所有后端都能删（部分 S3 兼容实现只允许
/// 写）。调用方用 `service is RemoteFileRemover` 探测，探测不到就退化为
/// 「不支持删除」而不是编译期报错。
abstract class RemoteFileRemover {
  Future<void> delete(RemoteConfig cfg, String path);
}

/// 可选能力：按字节区间读取远端文件（HTTP `Range`），用于 L3 抽样回读校验。
///
/// 本地目标不需要它——直接读文件即可；探测不到时校验会退化成整文件回读。
abstract class RemoteRangeReader {
  Future<List<int>> readRange(
    RemoteConfig cfg,
    String path,
    int offset,
    int length,
  );
}

/// 可选能力：支持服务端改名/移动（WebDAV 的 `MOVE`）。
///
/// 备份包靠它实现「先写 `.part` 再 MOVE」的原子发布；缺失时退化为直接写。
abstract class RemoteFileMover {
  Future<void> move(RemoteConfig cfg, String from, String to);
}

/// 单个传输任务的句柄；[done] 完成即传输成功，失败经 [done] 抛出。
class TransferHandle {
  TransferHandle({
    required this.remotePath,
    required this.localPath,
    required this.done,
  });

  final String remotePath;
  final String localPath;
  final Future<void> done;
}
