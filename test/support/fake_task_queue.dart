import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/features/progress/application/task_queue_controller.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';

/// 页面测试用的队列替身：不真的推进队列，只记录调用。
///
/// 页面只该关心「点了按钮有没有把任务交给队列」，队列自身的排序与推进由
/// task_queue_controller_test 覆盖；所以这里不接执行器，用回调把「入队」
/// 转交给测试自己安排（例如直接调被替身的执行器）。
class FakeTaskQueueController extends TaskQueueController {
  FakeTaskQueueController({
    this.initial = const TaskQueueState(),
    this.onEnqueue,
    this.onResume,
    this.onCancel,
  });

  /// 页面一进来看到的队列快照（默认空队列）。
  final TaskQueueState initial;

  /// 「执行 / 继续」交给队列后要做什么；返回本次结论。
  final Future<TaskRunResult?> Function(Task task)? onEnqueue;

  /// 队首暂停项点「继续」后要做什么。
  final Future<TaskRunResult?> Function()? onResume;

  /// 点「停止 / 取消」后要做什么。
  final void Function()? onCancel;

  /// 入队过的任务 id（按调用顺序）。
  final List<String> enqueued = [];

  /// 入队时带上的按需口令回调：页面测试用来确认口令已在入队前拿到并传入队列。
  final List<Future<String?> Function()?> passwordRequests = [];

  /// 续跑入队过的任务 id。
  final List<String> resumedTasks = [];

  /// 从等待区取消掉的队列项 id。
  final List<String> waitingCancelled = [];

  int pauseCalls = 0;
  int cancelCalls = 0;
  int resumeCalls = 0;

  @override
  TaskQueueState build() => initial;

  @override
  Future<TaskRunResult?> enqueue(
    Task task, {
    Future<String?> Function()? requestPassword,
  }) async {
    enqueued.add(task.id);
    passwordRequests.add(requestPassword);
    return onEnqueue?.call(task);
  }

  @override
  Future<TaskRunResult?> enqueueResume(
    Task task,
    RunRecord record, {
    Future<String?> Function()? requestPassword,
  }) async {
    resumedTasks.add(task.id);
    passwordRequests.add(requestPassword);
    return onEnqueue?.call(task);
  }

  @override
  void pauseActive() => pauseCalls++;

  @override
  Future<void> cancelActive() async {
    cancelCalls++;
    onCancel?.call();
  }

  @override
  Future<void> resumeActive() async {
    resumeCalls++;
    await onResume?.call();
  }

  @override
  void cancelWaiting(String id) => waitingCancelled.add(id);
}
