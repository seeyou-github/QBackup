import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/models/task.dart';
import '../../../domain/run/cancellation.dart';
import '../../tasks/application/task_run_result.dart';
import 'compress_task_detail_controller.dart';

/// 压缩任务跑到哪一段了。
enum CompressRunPhase {
  /// 扫描源目录、与快照逐项比对，算出这一次到底要动哪些包。
  inspecting,

  /// 真正在压缩 / 复制。
  executing,
}

/// 压缩任务「执行」的实时状态：谁在跑、跑到哪、能不能停。
///
/// 卡片上只摆一句「执行中…」，真正的进度（百分比、进度条、已处理项数）都在
/// 进度页顶部那张卡上——那才是「看进度」的地方，卡片列表不必跟着抖。
class CompressTaskRunState {
  const CompressTaskRunState({
    this.taskId,
    this.taskName,
    this.running = false,
    this.phase = CompressRunPhase.inspecting,
    this.progress,
    this.done = 0,
    this.total = 0,
    this.doneBytes = 0,
    this.cancelling = false,
  });

  /// 正在跑的任务 id；为空表示此刻没有压缩任务在跑。
  final String? taskId;

  /// 任务名：进度页那张卡片的标题要用它。
  final String? taskName;

  final bool running;

  /// 当前阶段（比对 / 执行）。
  final CompressRunPhase phase;

  /// 0~1 的整体进度；null 表示还算不出来（刚起步、总数未知）。
  ///
  /// 这是**整条任务**的进度：比对阶段是「已比对项/总项」，执行阶段是
  /// 「已处理行/待处理行」，不是某一个压缩包自己的百分比。
  final double? progress;

  /// 已处理的项数（进度页显示 x/y）。
  final int done;

  /// 本次要处理的总项数。
  final int total;

  /// 已产出的字节数（压缩包 + 同步过去的副本）。
  final int doneBytes;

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
    state = CompressTaskRunState(
      taskId: task.id,
      taskName: task.name,
      running: true,
      phase: CompressRunPhase.inspecting,
    );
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
    // 跑完了：让自动备份重新看一遍配置（要不要真传由它比对摘要决定）。
    try {
      ref.read(configRevisionProvider.notifier).bump();
    } on Object {
      // 容器已销毁（退出中）：不必再通知。
    }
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
      taskName: current.taskName,
      running: true,
      phase: current.phase,
      progress: current.progress,
      done: current.done,
      total: current.total,
      doneBytes: current.doneBytes,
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

  /// 控制器每算完一项 / 压完一个包就 notify 一次，这里翻译成进度页上的总进度。
  ///
  /// 两段的「总进度」口径不同，但都是**整条任务**的：
  /// - 比对阶段：已比对项 / 总项（[CompressTaskDetailController.loadingProgress]）；
  /// - 执行阶段：已处理行 / 待处理行（[CompressTaskDetailController.progress]）。
  void _publish() {
    final controller = _controller;
    final current = state;
    if (controller == null || !current.busy) return;
    final executing = controller.running;
    var bytes = 0;
    for (final result in controller.results.values) {
      for (final archive in result.archives) {
        bytes += archive.size;
      }
    }
    state = CompressTaskRunState(
      taskId: current.taskId,
      taskName: current.taskName,
      running: true,
      phase: executing
          ? CompressRunPhase.executing
          : CompressRunPhase.inspecting,
      progress: executing ? controller.progress : controller.loadingProgress,
      done: executing ? controller.completed : controller.loadingDone,
      total: executing ? controller.total : controller.loadingTotal,
      doneBytes: bytes,
      cancelling: _token?.isCancelled ?? false,
    );
  }
}
