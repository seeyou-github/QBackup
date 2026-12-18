import '../models/remote.dart';
import '../models/remote_capabilities.dart';
import '../models/remote_entry.dart';
import '../models/remote_storage_quota.dart';

/// 局域网预检子阶段（仅用于提示文案与日志，不新增 RunPhase）。
enum LanStage { searching, found, pairing, ready }

/// 可选能力：执行前准备。目前只有局域网后端实现。
///
/// 局域网任务必须在扫描之前完成「寻找设备 → 配对」，否则接收端没打开时
/// 空变化的快路径会直接报成功，用户收不到任何提示。
abstract class RemotePreflight {
  /// [forcePair] 为真时跳过「复用有效会话」的快路径，重新寻找+配对
  /// （添加设备页的「测试连接」用它真正验证接收端配对码）。
  Future<void> prepare(
    RemoteConfig cfg, {
    void Function(LanStage stage)? onStage,
    bool forcePair = false,
  });
}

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
  ///
  /// [onSourceChunk] 收到**真正从源文件读出并发出**的字节，用于在传输管道里
  /// 顺带算摘要（省掉上传前再把文件读一遍）。只有「顺序读整文件」的实现能
  /// 提供它：本地 copy 之类不读源文件的一律不回调，由调用方回退到整文件
  /// 哈希。**绝不能为了省一次读而给出一个不完整的摘要**——它是后续所有增量
  /// 判断的基准。
  ///
  /// [onSourceRestart] 表示「即将从头重新读源文件」（内部重试换连接）。调用方
  /// 必须清空已累计的摘要，否则会拼出一个重复了几段字节的错误值。
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  });

  /// 下载远端文件到本地，[onProgress] 语义同 [upload]。
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  });
}

/// 可选能力：查询远端设备的存储容量（总容量 / 已用）。
///
/// 目前只有 TeraCloud 提供专用接口；其它 WebDAV 服务端不实现它，调用方按
/// 「拿不到容量」处理并隐藏展示。返回 null 表示本次没拿到（不支持或失败）。
abstract class RemoteQuotaReader {
  Future<RemoteStorageQuota?> readQuota(RemoteConfig cfg);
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

/// 一次上传批次的身份：局域网接收端据此把同一任务的文件归到一条进度记录。
class RemoteUploadBatch {
  const RemoteUploadBatch({
    required this.id,
    required this.label,
    required this.totalFiles,
    required this.totalBytes,
    required this.targetDir,
  });

  final String id;
  final String label;
  final int totalFiles;
  final int totalBytes;

  /// 批次目标根目录（远端相对路径，空串表示共享根/根目录）。
  /// 局域网接收端把上传临时目录 `.qbackup-tmp` 放在这个目录内部。
  final String targetDir;
}

/// 可选能力：上传时顺带告知当前属于哪条任务。
///
/// 不放进 [RemoteService]：WebDAV/本地后端不需要它，测试里的假服务也不用
/// 全部跟着改签名；局域网后端实现后由调用方探测使用。
abstract class RemoteUploadBatchUploader {
  Future<TransferHandle> uploadBatch(
    RemoteConfig cfg,
    String localPath,
    String remotePath,
    RemoteUploadBatch batch, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  });
}

/// 一次上传批次的状态：局域网接收端据此同步显示暂停 / 取消 / 继续。
enum RemoteUploadBatchState { running, paused, cancelled }

/// 可选能力：把上传批次的状态变化同步给接收端。
///
/// 目前只有局域网后端实现：WebDAV / 本地没有「接收端进度页」，调用方探测不到
/// 时直接跳过，不影响暂停 / 取消本身。
abstract class RemoteUploadBatchControl {
  Future<void> setUploadBatchState(
    RemoteConfig cfg,
    String batchId,
    RemoteUploadBatchState state,
  );
}

/// 可选能力：同步/上传任务开始前清理目标目录内的上传临时目录。
///
/// 目前只有局域网后端实现：接收端把上传中的 `.part` 放在目标远端路径文件夹
/// 下的 `.qbackup-tmp/`，开始新任务前先删掉上次残留的临时文件。
abstract class RemoteTempCleaner {
  Future<void> cleanupTemp(RemoteConfig cfg, String path);
}

/// 有批次信息且后端支持时走带批次的实现，其余退回普通上传。
Future<TransferHandle> uploadWithBatch(
  RemoteService service,
  RemoteConfig cfg,
  String localPath,
  String remotePath,
  RemoteUploadBatch? batch, {
  void Function(int doneBytes)? onProgress,
  void Function(List<int> chunk)? onSourceChunk,
  void Function()? onSourceRestart,
}) {
  if (batch != null && service is RemoteUploadBatchUploader) {
    return (service as RemoteUploadBatchUploader).uploadBatch(
      cfg,
      localPath,
      remotePath,
      batch,
      onProgress: onProgress,
      onSourceChunk: onSourceChunk,
      onSourceRestart: onSourceRestart,
    );
  }
  return service.upload(
    cfg,
    localPath,
    remotePath,
    onProgress: onProgress,
    onSourceChunk: onSourceChunk,
    onSourceRestart: onSourceRestart,
  );
}
