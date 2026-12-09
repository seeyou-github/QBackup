import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 一次执行的收尾结论：决定卡片上那行结果文字的颜色与文案。
enum TaskRunOutcome { success, failure, cancelled, paused }

/// 任务卡片上的「本次执行结果」。
///
/// 只活在内存里：软件退出后这些结果自然消失，下次启动不会看到「上次成功」
/// 这种过期状态——用户要的是「我刚点的那一下结果如何」，不是历史。
class TaskRunResult {
  const TaskRunResult({
    required this.outcome,
    this.files = 0,
    this.bytes = 0,
    this.code,
  });

  final TaskRunOutcome outcome;

  /// 本次成功传输的文件数与字节数（失败时也保留已完成的部分）。
  final int files;
  final int bytes;

  /// 失败时的错误码；成功/取消为空。
  final String? code;
}

/// 每个任务最近一次执行结果；按任务 id 存，互不覆盖。
///
/// 用独立 provider 而不是塞进 [RunViewState]：运行态是「当前正在跑的那一个」，
/// 而结果要留在各自任务卡片上，跑完别的任务也不该被冲掉。
class TaskRunResults extends Notifier<Map<String, TaskRunResult>> {
  @override
  Map<String, TaskRunResult> build() => const {};

  void record(String taskId, TaskRunResult result) {
    state = {...state, taskId: result};
  }

  /// 开始新一次执行前先清掉旧结果，避免「运行中」还挂着上一轮的绿字。
  void clear(String taskId) {
    if (!state.containsKey(taskId)) return;
    state = {...state}..remove(taskId);
  }

  /// 清空全部结果（进度页「清空」时用：历史都没了，卡片上不该还挂着结论）。
  void clearAll() {
    if (state.isEmpty) return;
    state = const {};
  }
}

final taskRunResultsProvider =
    NotifierProvider<TaskRunResults, Map<String, TaskRunResult>>(
      TaskRunResults.new,
    );
