import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/models/task.dart';
import '../../../domain/run/cancellation.dart';
import '../../tasks/application/task_run_result.dart';
import 'compress_task_detail_controller.dart';

/// 压缩任务「执行」的实时状态：谁在跑、跑到哪、能不能停。
///
/// 卡片上的进度条、百分比、「停止」按钮都只看这一份状态，不订阅详情页的
/// 表格控制器（那张表只在详情页里存在）。
class CompressTaskRunState {
  const CompressTaskRunState({
    this.taskId,
    this.running = false,
    this.progress,
    this.cancelling = false,
  });

  /// 正在跑的任务 id；为空表示此刻没有压缩任务在跑。
  final String? taskId;

  final bool running;

  /// 0~1 的进度；null 表示还算不出来（刚起步、总数未知）。
  final double? progress;

  /// 已点停止、还在等当前压缩包收尾。
  final bool cancelling;

  bool get busy => taskId != null;
}

final compressTaskRunnerProvider =
    NotifierProvider<CompressTaskRunner, CompressTaskRunState>(
      CompressTaskRunner.new,
    );

/// 压缩任务「执行」的唯一入口。
///
/// 卡片上的「执行」以前走的是老压缩管线（整树计划 + 上传）：它会按自己的
/// 口径把一级子文件夹全部重压一遍，写的是另一份产物清单，所以压完再进详情
/// 页看到的还是「已变更」、点开却说「没有需要处理的变动」。
///
/// 现在卡片和详情页顶部那个按钮共用同一条链路：[CompressTaskDetailController]
/// 先按快照逐根比对，只处理有变动的行，压完由执行器把快照落盘——两边点哪个
/// 结果都一样。
class CompressTaskRunner extends Notifier<CompressTaskRunState> {
  CompressTaskDetailController? _controller;
  CancellationToken? _token;

  @override
  CompressTaskRunState build() => const CompressTaskRunState();

  /// 比对 + 执行整条压缩任务；返回卡片上要显示的结论。
  ///
  /// 返回 null 表示这次点击没跑起来（已经有任务在跑）；并发检查由调用方做。
  ///
  /// [requestPassword] 是**按需**调用的：先扫描比对，只有真有加密产物要重建
  /// 时才向用户索取口令。返回 null 表示用户关掉了口令框，这次执行按取消处理。
  Future<TaskRunResult?> run(
    Task task, {
    Future<String?> Function()? requestPassword,
  }) async {
    if (state.busy) return null;
    final token = CancellationToken();
    _token = token;
    final results = ref.read(taskRunResultsProvider.notifier);
    // 新一次执行先把上一轮结论擦掉：运行中挂着「上次成功」会误导。
    results.clear(task.id);
    state = CompressTaskRunState(taskId: task.id, running: true);
    AppLogger.instance.info('ui', 'compressTask.run', {
      'taskId': task.id,
      'name': task.name,
    });

    CompressTaskDetailController? controller;
    TaskRunResult result;
    try {
      controller = await _createController(task);
      if (token.isCancelled) {
        result = const TaskRunResult(outcome: TaskRunOutcome.cancelled);
      } else {
        _controller = controller;
        controller.addListener(_publish);
        // 和详情页一样：先比对（只读源目录 + 快照），再只处理有变动的行。
        await controller.load(cancel: token);
        result = await _runAfterLoad(
          controller,
          token: token,
          requestPassword: requestPassword,
        );
      }
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'compress',
        'task.cardRunFailed',
        error,
        stack,
        {'taskId': task.id},
      );
      result = TaskRunResult(
        outcome: TaskRunOutcome.failure,
        code: error is AppError ? error.code : 'compress.runFailed',
      );
    } finally {
      // 监听先摘、再销毁：控制器在 dispose 时 notify 会写到已结束的状态上。
      controller?.removeListener(_publish);
      controller?.dispose();
      _controller = null;
      _token = null;
      state = const CompressTaskRunState();
    }

    results.record(task.id, result);
    // 历史是这次执行写进去的：不失效的话进度页还拿着旧列表。
    ref.invalidate(runHistoryProvider);
    ref.invalidate(latestRunProvider(task.id));
    return result;
  }

  /// 扫描比对完成后才决定要不要问口令，然后执行。
  ///
  /// 任务开了加密不等于这次有加密产物要重建——没变的加密文件不重压，
  /// 自然不该在刚点执行时就弹口令框。
  Future<TaskRunResult> _runAfterLoad(
    CompressTaskDetailController controller, {
    required CancellationToken token,
    Future<String?> Function()? requestPassword,
  }) async {
    // 比对中途被叫停：没有完整计划，不能拿半张表去压。
    if (token.isCancelled) {
      return const TaskRunResult(outcome: TaskRunOutcome.cancelled);
    }
    String? password;
    if (controller.plan?.needsZipPassword ?? false) {
      final ask = requestPassword;
      if (ask == null) {
        return const TaskRunResult(
          outcome: TaskRunOutcome.failure,
          code: 'compress.password.required',
        );
      }
      password = await ask();
      if (password == null || token.isCancelled) {
        // 用户关掉了口令框 / 等待期间点了停止，都按取消处理。
        return const TaskRunResult(outcome: TaskRunOutcome.cancelled);
      }
    }
    return _execute(controller, password: password, token: token);
  }

  /// 停止这一轮：已经压好的行不会重做，剩下的行下次比对时还是「待处理」。
  void cancel() {
    final token = _token;
    if (token == null || token.isCancelled) return;
    AppLogger.instance.info('ui', 'compressTask.stop', {
      'taskId': state.taskId ?? '',
    });
    token.cancel();
    final current = state;
    if (!current.busy) return;
    state = CompressTaskRunState(
      taskId: current.taskId,
      running: true,
      progress: current.progress,
      cancelling: true,
    );
  }

  /// 比对完按计划执行；把执行结果收敛成卡片上的那句话。
  Future<TaskRunResult> _execute(
    CompressTaskDetailController controller, {
    required String? password,
    required CancellationToken token,
  }) async {
    if (token.isCancelled) {
      return const TaskRunResult(outcome: TaskRunOutcome.cancelled);
    }
    final plan = controller.plan;
    // 比对整轮失败（目录读不出来等）：没有计划可用，直接报错。
    if (plan == null) {
      return TaskRunResult(
        outcome: TaskRunOutcome.failure,
        code: controller.errorCode ?? 'compress.inspectFailed',
      );
    }
    // 没有待处理的变动：一个包都不碰，和详情页一样只是「无变更」。
    if (!plan.hasWork) {
      return const TaskRunResult(outcome: TaskRunOutcome.success);
    }

    final outcome = await controller.run(password: password, cancel: token);
    final bytes = outcome == null
        ? 0
        : outcome.items.fold<int>(
            0,
            (sum, item) =>
                sum + item.archives.fold<int>(0, (s, a) => s + a.size),
          );
    if (outcome == null) {
      // 计划被判定为空 / 缺口令 / 控制器已在跑：以控制器自己的错误码为准。
      final code = controller.errorCode;
      return code == null
          ? const TaskRunResult(outcome: TaskRunOutcome.success)
          : TaskRunResult(outcome: TaskRunOutcome.failure, code: code);
    }
    if (outcome.cancelled) {
      return TaskRunResult(outcome: TaskRunOutcome.cancelled, bytes: bytes);
    }
    final failed = outcome.failed;
    if (failed.isEmpty) {
      return TaskRunResult(outcome: TaskRunOutcome.success, bytes: bytes);
    }
    return TaskRunResult(
      outcome: TaskRunOutcome.failure,
      bytes: bytes,
      code: failed.first.errorCode ?? 'compress.itemFailed',
    );
  }

  Future<CompressTaskDetailController> _createController(Task task) async {
    final store = await ref.read(compressTaskSnapshotStoreProvider.future);
    final runService = await ref.read(localCompressRunServiceProvider.future);
    final globalExcludes = await ref.read(globalExcludesProvider.future);
    return CompressTaskDetailController(
      task: task,
      snapshotStore: store,
      runService: runService,
      globalExcludes: globalExcludes,
      // 卡片执行同样要进进度页的历史（和详情页点执行一模一样）。
      history: ref.read(runRepositoryProvider),
      scan: ref.read(compressScanProvider),
      batchHasher: ref.read(compressBatchHasherProvider),
    );
  }

  /// 控制器每算完一根 / 压完一个包就 notify 一次，这里翻译成卡片上的进度。
  void _publish() {
    final controller = _controller;
    final current = state;
    if (controller == null || !current.busy) return;
    state = CompressTaskRunState(
      taskId: current.taskId,
      running: true,
      // 比对阶段用 loadingProgress（x/y 个根），执行阶段用计划内进度。
      progress: controller.running
          ? controller.progress
          : controller.loadingProgress,
      cancelling: _token?.isCancelled ?? false,
    );
  }
}
