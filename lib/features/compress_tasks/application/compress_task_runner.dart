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
    this.task,
    this.taskName,
    this.running = false,
    this.paused = false,
    this.phase = CompressRunPhase.inspecting,
    this.progress,
    this.done = 0,
    this.total = 0,
    this.doneBytes = 0,
    this.cancelling = false,
    this.pausing = false,
  });

  /// 正在跑（或已暂停）的任务：暂停后「继续」要拿它重新起一轮。
  final Task? task;

  /// 任务名：进度页那张卡片的标题要用它。
  final String? taskName;

  final bool running;

  /// 用户暂停：卡片留在进度页上，给「继续」；停下后已压好的包不会重做。
  final bool paused;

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

  /// 已点暂停、还在等当前压缩包收尾。
  ///
  /// 和 [cancelling] 分开：暂停与取消在传输层都是「立刻停手」，但界面文案必须
  /// 区分（「正在暂停…」而不是「正在取消…」）。
  final bool pausing;

  String? get taskId => task?.id;

  /// 运行中才算忙：暂停的卡片不该一直挡着别的任务启动。
  bool get busy => running;

  /// 卡片要不要留在进度页上（运行中或已暂停）。
  bool get visible => running || paused;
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
      task: task,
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
        result = _interruptedResult(token);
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
      // 暂停：卡片留着（带「继续」），其余收尾照常；取消/失败/完成则清空。
      state = token.isPaused
          ? CompressTaskRunState(
              task: task,
              taskName: state.taskName,
              paused: true,
              phase: state.phase,
              progress: state.progress,
              done: state.done,
              total: state.total,
              doneBytes: state.doneBytes,
            )
          : const CompressTaskRunState();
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

  /// 继续被暂停的那一轮：压缩没有「半个 zip 接着写」，重新比对后只压有变动的
  /// 行——停在半路的那个包没写进快照，会被判成待压缩，从头再压一遍。
  Future<TaskRunResult?> resume({
    Future<String?> Function()? requestPassword,
  }) async {
    final task = state.task;
    if (task == null || state.busy) return null;
    AppLogger.instance.info('ui', 'compressTask.resume', {'taskId': task.id});
    return run(task, requestPassword: requestPassword);
  }

  /// 丢弃已暂停的运行：清掉进度页的暂停卡片（运行记录由队列标记取消）。
  void dismissPaused() {
    if (state.running) return;
    state = const CompressTaskRunState();
  }

  /// 暂停这一轮：正在压的那个包会中断（下次从头再压），已压好的不重做。
  void pause() {
    final token = _token;
    if (token == null || token.isCancelled) return;
    AppLogger.instance.info('ui', 'compressTask.pause', {
      'taskId': state.taskId ?? '',
    });
    token.pause();
    final current = state;
    if (!current.running) return;
    state = CompressTaskRunState(
      task: current.task,
      taskName: current.taskName,
      running: true,
      phase: current.phase,
      progress: current.progress,
      done: current.done,
      total: current.total,
      doneBytes: current.doneBytes,
      pausing: true,
    );
  }

  /// 被暂停/取消打断时的结论：暂停单独一类，卡片上写「已暂停」。
  TaskRunResult _interruptedResult(CancellationToken token) => TaskRunResult(
    outcome: token.isPaused ? TaskRunOutcome.paused : TaskRunOutcome.cancelled,
  );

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
      return _interruptedResult(token);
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
        // 用户关掉了口令框 / 等待期间点了停止：按取消（或暂停）收尾。
        return _interruptedResult(token);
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
      task: current.task,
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
      return _interruptedResult(token);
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
      return TaskRunResult(
        outcome: token.isPaused
            ? TaskRunOutcome.paused
            : TaskRunOutcome.cancelled,
        bytes: bytes,
      );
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
    if (controller == null || !current.running) return;
    final executing = controller.running;
    final token = _token;
    var bytes = 0;
    for (final result in controller.results.values) {
      for (final archive in result.archives) {
        bytes += archive.size;
      }
    }
    state = CompressTaskRunState(
      task: current.task,
      taskName: current.taskName,
      running: true,
      phase: executing
          ? CompressRunPhase.executing
          : CompressRunPhase.inspecting,
      progress: executing ? controller.progress : controller.loadingProgress,
      done: executing ? controller.completed : controller.loadingDone,
      total: executing ? controller.total : controller.loadingTotal,
      doneBytes: bytes,
      // 暂停也会让令牌的 isCancelled 变真，所以「正在取消」必须再排除暂停，
      // 否则暂停收尾期间卡片会显示成「正在取消…」。
      cancelling: token != null && token.isCancelled && !token.isPaused,
      pausing: token?.isPaused ?? false,
    );
  }
}
