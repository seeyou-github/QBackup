import '../models/remote.dart';
import '../models/remote_capabilities.dart';
import '../models/remote_entry.dart';

/// 远端操作的统一接口（设计文档 §8.1）。
abstract class RemoteService {
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg);

  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path);

  Future<void> mkdir(RemoteConfig cfg, String path);

  /// 上传本地文件到远端。
  ///
  /// [onProgress] 收到**本次文件**的累计已传字节（从 0 起，重试时可能回退），
  /// 用于进度页显示实时大小/网速。不支持的实现可以不回调，调用方按文件粒度
  /// 记进度即可——所以它是可选的，不属于必选能力。
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  });

  /// 下载远端文件到本地，[onProgress] 语义同 [upload]。
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  });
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

/// 可选能力：强制中断在途传输（WebDAV 断开底层 HTTP 连接）。
///
/// 为什么需要它：取消令牌只在「每个文件之间」被检查，一个正在流的 10GB
/// 文件可能几分钟都不返回——用户点了取消，界面显示已取消，后台却还在把
/// 文件下完。这里给运行层一个「立刻断线」的把手，断掉后 `.partial` 保留，
/// 下次运行照常续传。
abstract class RemoteTransferAbort {
  void abortTransfers();
}

/// 可选能力：支持服务端改名/移动（WebDAV 的 `MOVE`）。
///
/// 备份包靠它实现「先写 `.part` 再 MOVE」的原子发布；缺失时退化为直接写。
abstract class RemoteFileMover {
  Future<void> move(RemoteConfig cfg, String from, String to);
}

/// 可选能力：支持服务端复制（WebDAV 的 `COPY`）。
///
/// 远端页的「复制 / 粘贴」走它，避免「下载到本地再传回去」这种把流量翻倍、
/// 还可能因为本地磁盘不够而中途失败的实现。
abstract class RemoteFileCopier {
  Future<void> copy(RemoteConfig cfg, String from, String to);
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
