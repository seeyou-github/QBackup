import '../models/run_item.dart';
import '../models/run_record.dart';

/// 运行记录持久化接口；数据层实现见 RunRepository。
abstract class RunStore {
  Future<void> save(RunRecord record);

  Future<void> update(RunRecord record);
}

/// 带明细的运行记录：进度页「历史」点开后的「任务详情」读的就是这里写进去的
/// 一条条 [RunItem]。
///
/// 单独拆一个接口是因为压缩任务的执行器只需要「记一条运行 + 记它动了哪些
/// 压缩包」，不关心查询与清理；同步/直连的 [RunRepository] 两个接口都实现。
abstract class RunHistoryWriter implements RunStore {
  /// 写入/覆盖一条明细（同一 runId + relPath + action 覆盖）。
  Future<void> recordItem(String runId, RunItem item);
}
