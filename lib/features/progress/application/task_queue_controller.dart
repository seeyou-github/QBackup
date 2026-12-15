import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../compress_tasks/application/compress_task_runner.dart';
import '../../tasks/application/task_run_result.dart';
import 'run_controller.dart';

/// 队列中一个任务的状态。
///
/// 等待 / 运行 / 暂停三种会显示在进度图上；成功 / 失败 / 取消都直接出队，
/// 结果写回任务卡片与历史，不再占队列位置。
enum TaskQueueStatus { waiting, running, paused }

/// 队列里的一条任务。
class TaskQueueItem {
  const TaskQueueItem({
    required this.id,
    required this.taskId,
    required this.taskName,
    required this.mode,
    required this.direction,
    this.requestPassword,
    this.resumeRunId,
    this.status = TaskQueueStatus.waiting,
  });

  final String id;
  final String taskId;
  final String taskName;
  final TransferMode mode;

  /// 同步方向：等待列表里用来显示「上传 / 下载 / 同步」类标签。
  final SyncDirection direction;

  /// 加密压缩任务按需索取口令的回调：真正要重建加密产物时才会被调用。
  ///
  /// 入队时不弹框、也不保存明文；队列不持久化，进程退出即丢。
  final Future<String?> Function()? requestPassword;

  /// 继续某一次暂停 / 中断时带上原运行 id；为空表示新起一轮。
  final String? resumeRunId;

  final TaskQueueStatus status;

  bool get isCompress => mode == TransferMode.compress;

  TaskQueueItem copyWith({TaskQueueStatus? status}) => TaskQueueItem(
    id: id,
    taskId: taskId,
    taskName: taskName,
    mode: mode,
    direction: direction,
    requestPassword: requestPassword,
    resumeRunId: resumeRunId,
    status: status ?? this.status,
  );
}

/// 队列快照。
///
/// 约定：[items] 的第一项要么是 running，要么是 paused（它占住队首、阻塞
/// 后面的任务），其余都是 waiting，按「压缩优先、同类 FIFO」排好序。
class TaskQueueState {
  const TaskQueueState({this.items = const []});

  final List<TaskQueueItem> items;

  TaskQueueItem? get active => items.isEmpty ? null : items.first;

  List<TaskQueueItem> get waiting =>
      items.where((item) => item.status == TaskQueueStatus.waiting).toList();

  bool get hasActive => items.isNotEmpty;

  bool get paused =>
      items.isNotEmpty && items.first.status == TaskQueueStatus.paused;

  TaskQueueItem? itemOfTask(String taskId) {
    for (final item in items) {
      if (item.taskId == taskId) return item;
    }
    return null;
  }
}

final taskQueueProvider = NotifierProvider<TaskQueueController, TaskQueueState>(
  TaskQueueController.new,
);

/// 队列执行一个任务时用到的能力。
///
/// 抽成接口有两个目的：队列本身只关心「一次跑一个、按顺序推进」，不关心是
/// 同步还是压缩；单测也可以注入假执行器，不需要真实的远端与文件系统。
abstract class TaskQueueExecutor {
  Future<TaskRunResult?> execute(TaskQueueItem item);

  Future<TaskRunResult?> resume(TaskQueueItem item);

  void pause(TaskQueueItem item);

  void cancel(TaskQueueItem item);

  /// 丢弃一个已暂停的任务：把运行记录标成取消、清掉进度页的暂停卡片。
  Future<void> abandonPaused(TaskQueueItem item);
}

/// 默认执行器：直连走 [RunController]，压缩走 [CompressTaskRunner]。
class _DefaultTaskQueueExecutor implements TaskQueueExecutor {
  _DefaultTaskQueueExecutor(this.ref);

  final Ref ref;

  @override
  Future<TaskRunResult?> execute(TaskQueueItem item) async {
    try {
      final task = await ref.read(taskRepositoryProvider).findById(item.taskId);
      if (task == null) {
        return const TaskRunResult(
          outcome: TaskRunOutcome.cancelled,
          code: 'task.notFound',
        );
      }
      final results = ref.read(taskRunResultsProvider.notifier)..clear(task.id);
      final TaskRunResult? result;
      if (task.mode == TransferMode.compress) {
        result = await ref
            .read(compressTaskRunnerProvider.notifier)
            .run(task, requestPassword: item.requestPassword);
      } else {
        final controller = ref.read(runControllerProvider.notifier);
        final record = item.resumeRunId == null
            ? null
            : await ref.read(runRepositoryProvider).find(item.resumeRunId!);
        if (record != null) {
          await controller.resume(task, record);
        } else {
          await controller.start(task);
        }
        result = _resultOf(ref.read(runControllerProvider), task.id);
      }
      if (result != null) results.record(task.id, result);
      return result;
    } on Object catch (error, stack) {
      AppLogger.instance.exception('queue', 'task.failed', error, stack, {
        'taskId': item.taskId,
      });
      final result = TaskRunResult(
        outcome: TaskRunOutcome.failure,
        code: error is AppError ? error.code : 'run.failed',
      );
      ref.read(taskRunResultsProvider.notifier).record(item.taskId, result);
      return result;
    }
  }

  @override
  Future<TaskRunResult?> resume(TaskQueueItem item) async {
    final task = await ref.read(taskRepositoryProvider).findById(item.taskId);
    if (task == null) {
      return const TaskRunResult(
        outcome: TaskRunOutcome.cancelled,
        code: 'task.notFound',
      );
    }
    final results = ref.read(taskRunResultsProvider.notifier);
    if (task.mode == TransferMode.compress) {
      final result = await ref
          .read(compressTaskRunnerProvider.notifier)
          .resume(requestPassword: item.requestPassword);
      if (result != null) results.record(task.id, result);
      return result;
    }
    final record = ref.read(runControllerProvider).record;
    if (record == null) {
      return const TaskRunResult(
        outcome: TaskRunOutcome.failure,
        code: 'run.notFound',
      );
    }
    await ref.read(runControllerProvider.notifier).resume(task, record);
    final result = _resultOf(ref.read(runControllerProvider), task.id);
    if (result != null) results.record(task.id, result);
    return result;
  }

  @override
  void pause(TaskQueueItem item) {
    if (item.isCompress) {
      ref.read(compressTaskRunnerProvider.notifier).pause();
    } else {
      ref.read(runControllerProvider.notifier).pause();
    }
  }

  @override
  void cancel(TaskQueueItem item) {
    if (item.isCompress) {
      ref.read(compressTaskRunnerProvider.notifier).cancel();
    } else {
      ref.read(runControllerProvider.notifier).cancel();
    }
  }

  @override
  Future<void> abandonPaused(TaskQueueItem item) async {
    if (item.isCompress) {
      final latest = await ref
          .read(runRepositoryProvider)
          .latestForTask(item.taskId);
      if (latest != null && latest.status == RunStatus.paused) {
        await ref.read(runRepositoryProvider).abandon(latest.id);
      }
      ref.read(compressTaskRunnerProvider.notifier).dismissPaused();
      return;
    }
    final record = ref.read(runControllerProvider).record;
    if (record != null) {
      await ref.read(runControllerProvider.notifier).abandon(record);
    }
  }

  /// 与 `resultOfRun` 同口径：把一次运行收敛成卡片结论。
  TaskRunResult? _resultOf(RunViewState state, String taskId) {
    final record = state.record;
    if (record == null && state.errorCode == null) return null;
    // 记录不是这个任务的（例如启动被拒），别张冠李戴。
    if (record != null && record.taskId != taskId) return null;
    final code = state.errorCode ?? record?.error?.code;
    if (state.errorCode == 'run.cancelled' ||
        record?.status == RunStatus.cancelled) {
      return TaskRunResult(
        outcome: TaskRunOutcome.cancelled,
        files: record?.doneFiles ?? 0,
        bytes: record?.doneBytes ?? 0,
      );
    }
    if (record?.status == RunStatus.paused) {
      return TaskRunResult(
        outcome: TaskRunOutcome.paused,
        files: record?.doneFiles ?? 0,
        bytes: record?.doneBytes ?? 0,
      );
    }
    final ok = state.errorCode == null && record?.status == RunStatus.success;
    return TaskRunResult(
      outcome: ok ? TaskRunOutcome.success : TaskRunOutcome.failure,
      files: record?.doneFiles ?? 0,
      bytes: record?.doneBytes ?? 0,
      code: ok ? null : (code ?? record?.status.name ?? 'run.failed'),
    );
  }
}

final taskQueueExecutorProvider = Provider<TaskQueueExecutor>(
  (ref) => _DefaultTaskQueueExecutor(ref),
);

/// 任务队列：同一时刻只跑一个任务，结束后自动取下一个。
///
/// 排序规则（等待区）：
/// - **压缩任务优先**：后加入的压缩任务也排在所有等待中的同步任务前面；
/// - 同一类型内部按入队顺序 FIFO。
///
/// 暂停会占住队首、阻塞后续任务（用户明确暂停，说明他打算稍后继续）；
/// 取消运行中的任务则按需求继续下一个。
class TaskQueueController extends Notifier<TaskQueueState> {
  bool _pumping = false;
  int _seq = 0;
  final Map<String, Completer<TaskRunResult?>> _completions = {};

  @override
  TaskQueueState build() => const TaskQueueState();

  TaskQueueExecutor get _executor => ref.read(taskQueueExecutorProvider);

  /// 入队并返回「这一项跑完」的结果；同一任务已在队列中时返回 null。
  ///
  /// 这条任务暂停在队首时（用户暂停后从任意入口再点「执行」），原地继续——
  /// 再排一条重复项只会让它永远卡在暂停态。
  Future<TaskRunResult?> enqueue(
    Task task, {
    Future<String?> Function()? requestPassword,
  }) {
    final existing = state.itemOfTask(task.id);
    if (existing != null) {
      if (existing.id == state.active?.id &&
          existing.status == TaskQueueStatus.paused) {
        return _resume(existing);
      }
      AppLogger.instance.info('queue', 'duplicate', {'taskId': task.id});
      return Future.value(null);
    }
    return _enqueue(
      TaskQueueItem(
        id: 'q${_seq++}',
        taskId: task.id,
        taskName: task.name,
        mode: task.mode,
        direction: task.direction,
        requestPassword: requestPassword,
      ),
    );
  }

  /// 继续一次暂停 / 中断的运行。
  ///
  /// 这条任务正好暂停在队首（用户就是从这里暂停的），直接原地继续；否则排到
  /// 等待区（压缩任务仍优先）。
  Future<TaskRunResult?> enqueueResume(
    Task task,
    RunRecord record, {
    Future<String?> Function()? requestPassword,
  }) {
    final existing = state.itemOfTask(task.id);
    if (existing != null) {
      if (existing.id == state.active?.id &&
          existing.status == TaskQueueStatus.paused) {
        return _resume(existing);
      }
      return Future.value(null);
    }
    return _enqueue(
      TaskQueueItem(
        id: 'q${_seq++}',
        taskId: task.id,
        taskName: task.name,
        mode: task.mode,
        direction: task.direction,
        requestPassword: requestPassword,
        resumeRunId: record.id,
      ),
    );
  }

  Future<TaskRunResult?> _enqueue(TaskQueueItem item) {
    final completer = Completer<TaskRunResult?>();
    _completions[item.id] = completer;
    state = TaskQueueState(items: _insertWaiting(item));
    AppLogger.instance.info('queue', 'enqueue', {
      'taskId': item.taskId,
      'mode': item.mode.name,
      'waiting': state.waiting.length,
    });
    unawaited(_pump());
    return completer.future;
  }

  /// 按「压缩优先、同类 FIFO」插入等待区；正在运行/暂停的队首不动。
  List<TaskQueueItem> _insertWaiting(TaskQueueItem item) {
    final active = [
      for (final existing in state.items)
        if (existing.status != TaskQueueStatus.waiting) existing,
    ];
    final waiting = [
      for (final existing in state.items)
        if (existing.status == TaskQueueStatus.waiting) existing,
    ];
    if (item.isCompress) {
      final lastCompress = waiting.lastIndexWhere(
        (existing) => existing.isCompress,
      );
      waiting.insert(lastCompress < 0 ? 0 : lastCompress + 1, item);
    } else {
      waiting.add(item);
    }
    return [...active, ...waiting];
  }

  /// 暂停队首正在运行的任务；停下来之后队列保持阻塞，直到继续或取消。
  void pauseActive() {
    final item = state.active;
    if (item == null || item.status != TaskQueueStatus.running) return;
    _executor.pause(item);
  }

  /// 取消队首：
  /// - 运行中：停掉当前任务，跑完后自动继续下一个；
  /// - 已暂停：直接丢弃该项（运行记录标记取消）并继续下一个。
  Future<void> cancelActive() async {
    final item = state.active;
    if (item == null) return;
    if (item.status == TaskQueueStatus.running) {
      _executor.cancel(item);
      return;
    }
    if (item.status != TaskQueueStatus.paused) return;
    // 先同步把暂停项移出队列，并占住推进权：await 清理记录期间用户再点
    // 「继续」或卡片「执行」时，这一项已经不在队首，不会被重新跑起来；
    // 新入队的任务也要等旧记录标记完取消再开始，避免两条同时动同一任务。
    _finish(item, null);
    final wasPumping = _pumping;
    _pumping = true;
    try {
      await _executor.abandonPaused(item);
    } on Object catch (error, stack) {
      AppLogger.instance.exception('queue', 'abandonFailed', error, stack, {
        'taskId': item.taskId,
      });
    } finally {
      _pumping = wasPumping;
    }
    unawaited(_pump());
  }

  /// 取消一个还在等待的任务：只出队，不产生运行记录。
  void cancelWaiting(String id) {
    for (final item in state.items) {
      if (item.id != id || item.status != TaskQueueStatus.waiting) continue;
      _finish(item, null);
      return;
    }
  }

  /// 继续队首已暂停的任务；跑完后自动推进队列。
  ///
  /// 口令沿用入队时存下来的那一份，这里不再弹框。
  Future<void> resumeActive() async {
    final item = state.active;
    if (item == null) return;
    await _resume(item);
  }

  /// 把暂停在队首的一项重新跑起来；结果返回给「继续」的发起方。
  Future<TaskRunResult?> _resume(TaskQueueItem item) async {
    final active = state.active;
    if (active == null ||
        active.id != item.id ||
        active.status != TaskQueueStatus.paused ||
        _pumping) {
      return null;
    }
    _pumping = true;
    var continueQueue = false;
    try {
      _replace(item, TaskQueueStatus.running);
      TaskRunResult? result;
      try {
        result = await _executor.resume(item);
      } on Object catch (error, stack) {
        // 执行器抛错也必须把这一项收尾并让队列继续跑：卡在 running 会让
        // 后面排队的任务永远等不到。
        AppLogger.instance.exception('queue', 'resumeFailed', error, stack, {
          'taskId': item.taskId,
        });
        result = _failureOf(error);
        _recordResult(item.taskId, result);
      }
      if (result?.outcome == TaskRunOutcome.paused) {
        // 又暂停了一次：队列继续被它占着。
        _replace(item, TaskQueueStatus.paused);
        return result;
      }
      _finish(item, result);
      continueQueue = true;
      return result;
    } finally {
      _pumping = false;
      if (continueQueue) unawaited(_pump());
    }
  }

  TaskRunResult _failureOf(Object error) => TaskRunResult(
    outcome: TaskRunOutcome.failure,
    code: error is AppError ? error.code : 'run.failed',
  );

  void _recordResult(String taskId, TaskRunResult result) {
    try {
      ref.read(taskRunResultsProvider.notifier).record(taskId, result);
    } on Object {
      // 容器已销毁（退出中）：不再写界面状态。
    }
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (true) {
        final head = state.active;
        if (head == null) break;
        if (head.status == TaskQueueStatus.paused) break;
        if (head.status != TaskQueueStatus.waiting) break;
        _replace(head, TaskQueueStatus.running);
        TaskRunResult? result;
        try {
          result = await _executor.execute(head);
        } on Object catch (error, stack) {
          // 执行器本身出错（自定义实现、或默认实现没包住的意外）也不能
          // 让队首永远停在 running：按失败收尾后继续推进下一个。
          AppLogger.instance.exception('queue', 'taskCrashed', error, stack, {
            'taskId': head.taskId,
          });
          result = _failureOf(error);
          _recordResult(head.taskId, result);
        }
        if (result?.outcome == TaskRunOutcome.paused) {
          _replace(head, TaskQueueStatus.paused);
          break;
        }
        _finish(head, result);
      }
    } finally {
      _pumping = false;
    }
  }

  void _replace(TaskQueueItem item, TaskQueueStatus status) {
    state = TaskQueueState(
      items: [
        for (final existing in state.items)
          existing.id == item.id ? existing.copyWith(status: status) : existing,
      ],
    );
  }

  void _finish(TaskQueueItem item, TaskRunResult? result) {
    state = TaskQueueState(
      items: [
        for (final existing in state.items)
          if (existing.id != item.id) existing,
      ],
    );
    _completions.remove(item.id)?.complete(result);
    AppLogger.instance.info('queue', 'finish', {
      'taskId': item.taskId,
      'outcome': result?.outcome.name ?? 'cancelled',
      'waiting': state.waiting.length,
    });
  }
}
