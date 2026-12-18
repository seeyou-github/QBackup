import 'transfer_task.dart';

/// 局域网接收端上报给进度页的事件类型。
enum LanIncomingEventType {
  /// 一条接收任务开始（第一条上传 begin 到达）。
  started,

  /// 开始接收某个文件（或续传重新开始）。
  fileStarted,

  /// 某个文件已写入的累计字节。
  fileProgress,

  /// 某个文件校验通过并原子落盘。
  fileCompleted,

  /// 某个文件校验/写入失败。
  fileFailed,

  /// 发送端暂停了整条任务：接收端保留已收进度，等待继续或取消。
  paused,

  /// 发送端从暂停中继续：接收端恢复接收。
  resumed,

  /// 整条任务结束（收齐 / 失败 / 取消 / 空闲超时 / 服务停止）。
  finished,
}

/// 接收端收到的一条上传任务进度事件（发送端通过 upload/begin 带上批次信息）。
///
/// 事件只描述接收端的观察结果；按钮隐藏、历史保留、明细持久化由
/// `TransferTasksController` 按 `TransferTask.incoming` 统一处理。
class LanIncomingEvent {
  const LanIncomingEvent({
    required this.type,
    required this.taskId,
    required this.senderAlias,
    required this.label,
    required this.rootPath,
    required this.time,
    this.totalFiles = 0,
    this.totalBytes = 0,
    this.doneFiles = 0,
    this.failedFiles = 0,
    this.doneBytes = 0,
    this.path = '',
    this.localPath = '',
    this.size = 0,
    this.status,
    this.errorCode,
    this.errorMessage,
  });

  final LanIncomingEventType type;

  /// 接收端为这条任务生成的稳定本地 id（同一发送端任务多次执行沿用）。
  final String taskId;

  final String senderAlias;
  final String label;
  final String rootPath;
  final DateTime time;

  final int totalFiles;
  final int totalBytes;
  final int doneFiles;
  final int failedFiles;
  final int doneBytes;

  /// 当前文件在共享根下的相对路径 / 实际落盘路径。
  final String path;
  final String localPath;
  final int size;

  /// 仅 [LanIncomingEventType.finished] 携带：最终状态与错误。
  final TransferTaskStatus? status;
  final String? errorCode;
  final String? errorMessage;
}
