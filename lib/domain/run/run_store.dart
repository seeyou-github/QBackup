import '../models/run_record.dart';

/// 运行记录持久化接口；数据层实现见 RunRepository。
abstract class RunStore {
  Future<void> save(RunRecord record);

  Future<void> update(RunRecord record);
}
