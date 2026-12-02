/// 单个文件在本次运行里的处理方式（任务详情里显示的「增 / 改 / 删」）。
enum RunItemAction { add, modify, delete }

/// 单个文件在本次运行里的结果。
enum RunItemStatus { pending, ok, failed, skipped }

/// 运行明细：一条记录对应「本次运行对某个文件做了什么」。
///
/// 只保存展示需要的元数据（大小、修改时间、错误码），不保存文件内容。
/// 之所以要单独落库而不是塞进 checkpoint：任务详情是**事后**查看的，
/// 而 checkpoint 的语义是「还没做完的部分」，两者生命周期不同。
class RunItem {
  const RunItem({
    required this.relPath,
    required this.action,
    this.status = RunItemStatus.pending,
    this.size = 0,
    this.modified,
    this.errorCode,
    this.durationMs = 0,
  });

  /// 相对任务根的路径（源端或目标端，取决于方向）。
  final String relPath;
  final RunItemAction action;
  final RunItemStatus status;

  /// 文件字节数；删除项取被删文件原本的大小。
  final int size;

  /// 文件修改时间；删除项取被删文件原本的时间。
  final DateTime? modified;
  final String? errorCode;
  final int durationMs;

  RunItem copyWith({RunItemStatus? status, String? errorCode}) => RunItem(
    relPath: relPath,
    action: action,
    status: status ?? this.status,
    size: size,
    modified: modified,
    errorCode: errorCode ?? this.errorCode,
    durationMs: durationMs,
  );
}
