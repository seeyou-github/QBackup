import 'dart:async';
import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/fs_entry.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/models/run_item.dart';
import '../../domain/models/run_record.dart';
import '../../domain/models/sync_trash.dart';
import '../../domain/models/task.dart';
import '../../domain/models/transfer_settings.dart';
import '../../domain/planning/diff_planner.dart';
import '../../domain/retry/retry_policy.dart';
import '../../domain/rules/exclude_rule_engine.dart';
import '../../domain/rules/path_utils.dart';
import '../../domain/run/cancellation.dart';
import '../../domain/run/checkpoint.dart';
import '../../domain/run/progress.dart';
import '../../domain/run/state_machine.dart';
import '../../domain/scanning/local_scanner.dart';
import '../../domain/services/remote_service.dart';
import '../repos/remote_repository.dart';
import 'target_resolver.dart';
import '../repos/run_repository.dart';
import '../repos/task_repository.dart';
import '../verify/hash.dart';
import '../verify/local_sync_snapshot_store.dart';
import '../verify/sync_snapshot.dart';
import '../verify/sync_snapshot_store.dart';
import '../webdav/remote_scanner.dart';
import '../webdav/transfer_engine.dart';

/// 直连模式运行编排（设计文档 §6.1/§6.2）：状态机推进 + 扫描 → 差异 →
/// 传输 → 校验 → 收尾，全程持久化 [RunRecord] 与 [RunCheckpoint]。
class DirectRunService {
  DirectRunService({
    required this.service,
    required this.remotes,
    required this.tasks,
    required this.runs,
    this.delete,
    this.move,
    this.deviceId = '',
    this.transferSettings = const TransferSettings(),
    this.keepDeleted = false,
    this.localScanner = const LocalScanner(),
    this.planner = const SyncPlanner(),
    RetryPolicy Function()? retryFactory,
    DateTime Function()? clock,
    String Function()? idFactory,
  }) : _retryFactory = retryFactory ?? RetryPolicy.new,
       _clock = clock ?? DateTime.now,
       _idFactory =
           idFactory ??
           (() =>
               'run-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}');

  final RemoteService service;
  final RemoteRepository remotes;
  final TaskRepository tasks;
  final RunRepository runs;
  final RemoteDelete? delete;
  final SnapshotMove? move;

  /// 写入远端清单的 `deviceId`（仅用于诊断是哪台设备写的，不参与决策）。
  final String deviceId;

  /// 校验强度：fast（默认，抽样）或 strict（全量回读）。

  /// 全局传输参数（「我的 → 设置 → 传输」）：文件级并发取这里的值。
  ///
  /// 与任务解绑是刻意的：同一个远端被十个任务用十种并发去压，服务端限流
  /// 了都查不出是谁干的。
  final TransferSettings transferSettings;

  /// 「同步不删除文件」：目标端多余条目挪进 `.Delete/`，而不是真删。
  ///
  /// 这里默认 **false**（删除就是删除），由调用方按用户设置决定：生产入口是
  /// `RunController`，它读 `sync.keepDeleted`（缺省 true，见 [SyncTrash]）。
  /// 局域网远端任务不使用回收站：删除始终直接执行，不受该开关影响。
  /// 不在这里直接读设置，是因为这个服务不持有设置仓库，也不该为一次运行去
  /// 摸全局配置。
  final bool keepDeleted;

  final LocalScanner localScanner;
  final SyncPlanner planner;
  final RetryPolicy Function() _retryFactory;
  final DateTime Function() _clock;
  final String Function() _idFactory;
  final Map<String, CancellationToken> _tokens = {};

  /// 运行中的局域网上传批次上下文：暂停 / 取消时把状态同步给接收端。
  final Map<String, ({RemoteConfig remote, String batchId})> _batchContexts =
      {};

  /// 取消进行中的运行；未知 id 静默忽略。
  ///
  /// 除了置令牌，还要**断掉在途连接**：令牌只在两个文件之间检查，一个正在
  /// 流的大文件不会自己停，用户点了取消会看到进度条不动但磁盘还在涨。
  void cancel(String runId) {
    final token = _tokens[runId];
    token?.cancel();
    if (token != null) {
      _notifyBatchState(runId, RemoteUploadBatchState.cancelled);
    }
    _abortInFlight();
  }

  /// 暂停进行中的运行：动作与 [cancel] 一样（必须立刻断连），区别只在收尾——
  /// 暂停把记录落成 `paused` 并保留检查点，点「继续」时跳过已完成文件，
  /// 停在半路的那个文件从头重传。
  void pause(String runId) {
    final token = _tokens[runId];
    token?.pause();
    if (token != null) {
      _notifyBatchState(runId, RemoteUploadBatchState.paused);
    }
    _abortInFlight();
  }

  void _abortInFlight() {
    final abort = service is RemoteTransferAbort
        ? service as RemoteTransferAbort
        : null;
    abort?.abortTransfers();
  }

  /// 把当前局域网同步上传批次的暂停 / 取消状态同步给接收端进度页。
  ///
  /// 在 [_abortInFlight] 之前调用：客户端要趁现有会话还在时同步拿到它，
  /// 断连清会话后再发就得重新配对了。
  void _notifyBatchState(String runId, RemoteUploadBatchState state) {
    final context = _batchContexts[runId];
    if (context == null || context.remote.kind != RemoteKind.lan) return;
    final control = service is RemoteUploadBatchControl
        ? service as RemoteUploadBatchControl
        : null;
    if (control == null) return;
    unawaited(_sendBatchState(control, context, runId, state));
  }

  Future<void> _sendBatchState(
    RemoteUploadBatchControl control,
    ({RemoteConfig remote, String batchId}) context,
    String runId,
    RemoteUploadBatchState state,
  ) async {
    try {
      await control.setUploadBatchState(context.remote, context.batchId, state);
    } on Object catch (error) {
      AppLogger.instance.debug('run', 'batchState.syncFailed', {
        'runId': runId,
        'state': state.name,
        'error': '$error',
      });
    }
  }

  /// 从 interrupted / paused / failed / partial 记录继续：已完成路径跳过，
  /// 未完成部分重新扫描。
  ///
  /// 失败 / 部分完成也能续：检查点里还留着已完成路径，失败文件重新传一次，
  /// 但「重试」不会把传完的文件再传一遍。
  Future<RunRecord> resume(
    String runId, {
    ExcludeRuleEngine? excludes,
    void Function(RunProgress progress)? onProgress,
    void Function(RunPhase phase)? onPhase,
    void Function(String path, bool ok)? onFile,
  }) async {
    final previous = await runs.find(runId);
    if (previous == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.notFound',
        message: 'Run $runId not found',
      );
    }
    if (previous.status != RunStatus.interrupted &&
        previous.status != RunStatus.paused &&
        previous.status != RunStatus.failed &&
        previous.status != RunStatus.partial) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.notResumable',
        message: 'Run $runId is ${previous.status.name}',
      );
    }
    final task = await tasks.findById(previous.taskId);
    if (task == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'task.notFound',
        message: 'Task ${previous.taskId} not found',
      );
    }
    return run(
      task,
      excludes: excludes,
      checkpoint: RunCheckpoint.fromJson(previous.checkpoint),
      runId: runId,
      onProgress: onProgress,
      onPhase: onPhase,
      onFile: onFile,
    );
  }

  Future<RunRecord> run(
    Task task, {
    ExcludeRuleEngine? excludes,
    RunCheckpoint? checkpoint,
    String? runId,
    void Function(RunProgress progress)? onProgress,
    void Function(RunPhase phase)? onPhase,
    void Function(String path, bool ok)? onFile,
  }) async {
    final errors = task.validate();
    if (errors.isNotEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'task.invalid',
        message: errors.join(', '),
      );
    }
    if (task.mode != TransferMode.direct) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.compressUnsupported',
        message: 'Compress mode is not wired yet',
      );
    }
    if (task.local.kind != LocalRootKind.path) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.localUnsupported',
        message: 'SAF roots are not supported in direct runs yet',
      );
    }
    final resolved = await resolveTargetConfig(remotes, task.remote);
    if (resolved == null || !isUsableTargetConfig(resolved)) {
      throw AppError(
        AppErrorCategory.config,
        code: 'remote.notFound',
        message: 'Remote target ${task.remote.path} is not configured',
      );
    }
    final cfg = resolved;

    final id = runId ?? _idFactory();
    final token = CancellationToken();
    _tokens[id] = token;
    if (cfg.kind == RemoteKind.lan && !task.direction.isRemoteToLocal) {
      _batchContexts[id] = (remote: cfg, batchId: task.id);
    }
    // 垃圾箱目录恒定排除：它就在目标端同步根下，不排除的话每一轮都会被判成
    // 「目标端多余」，然后被挪进它自己里面。源端若有同名目录也一并忽略，
    // 免得把用户的 `.Delete` 传上去（两边语义必须一致，否则会来回打架）。
    final scanExcludes = (excludes ?? ExcludeRuleEngine()).withBuiltinDir(
      SyncTrash.dirName,
    );
    final machine = RunStateMachine();
    var record = RunRecord(
      id: id,
      taskId: task.id,
      status: RunStatus.running,
      phase: RunPhase.preflight,
      startedAt: _clock(),
    );
    final cp = checkpoint ?? RunCheckpoint();
    final aggregator = ProgressAggregator(clock: _clock);
    Future<void> flushQueue = Future<void>.value();

    void scheduleFlush() {
      final snapshot = record.copyWith(checkpoint: cp.toJson());
      flushQueue = flushQueue.then<void>(
        (_) => runs.update(snapshot),
        onError: (Object _) {},
      );
    }

    // 运行明细：任务详情要能回答「这次到底动了哪些文件」。
    // 明细必须按产生顺序落库（先 pending 再 ok），否则覆盖顺序反了会
    // 留下一条永远 pending 的记录，所以同样挂在 flushQueue 上串行执行。
    final itemActions = <String, RunItemAction>{};
    void recordItem(RunItem item) {
      itemActions[item.relPath] = item.action;
      flushQueue = flushQueue.then<void>(
        (_) => runs.recordItem(id, item),
        onError: (Object _) {},
      );
    }

    void report() => onProgress?.call(aggregator.snapshot());

    // 字节级进度：并发传输时多个文件同时在跑，用「已完成文件字节 + 各在途文件
    // 累计字节」的绝对值收口。增量法在重试回退时会重复计数，绝对值不会。
    final inflightBytes = <String, int>{};
    var completedBytes = 0;
    var lastByteReport = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    void publishBytes() => aggregator.setDoneBytes(
      completedBytes + inflightBytes.values.fold<int>(0, (sum, v) => sum + v),
    );
    void onBytes(TransferOp op, int done) {
      if (done <= 0) return;
      inflightBytes[op.path] = done;
      publishBytes();
      // 字节回调可能每几毫秒一次，整页跟着重画没必要；200ms 一次已经够顺滑。
      final now = _clock();
      if (now.difference(lastByteReport) < const Duration(milliseconds: 200)) {
        return;
      }
      lastByteReport = now;
      report();
    }

    void phase(RunPhase next) {
      AppLogger.instance.info('run', 'phase', {
        'runId': id,
        'taskId': task.id,
        'phase': next.name,
      });
      onPhase?.call(next);
    }

    LocalSyncSnapshotStore? snapshotStore;

    try {
      machine.start();
      record = record.copyWith(
        status: RunStatus.running,
        phase: RunPhase.preflight,
        checkpoint: cp.toJson(),
      );
      await runs.save(record);
      phase(RunPhase.preflight);
      token.throwIfCancelled();

      // 局域网目标：扫描之前先完成「寻找设备 → 配对」。这一步必须在快路径
      // 之前：否则本地没变化时直接报成功，接收端没打开用户也收不到提示。
      final preflight = service is RemotePreflight
          ? service as RemotePreflight
          : null;
      if (preflight != null) {
        try {
          await preflight.prepare(
            cfg,
            onStage: (stage) {
              AppLogger.instance.info('lan', 'preflight.stage', {
                'runId': id,
                'taskId': task.id,
                'stage': stage.name,
              });
            },
          );
        } on AppError {
          if (token.isCancelled) {
            throw AppError(
              AppErrorCategory.cancelled,
              code: token.isPaused ? 'run.paused' : 'run.cancelled',
            );
          }
          rethrow;
        }
        token.throwIfCancelled();
      }

      // 局域网目标：同步开始前清理目标远端路径文件夹里上次残留的
      // `.qbackup-tmp`（.part/.json），避免旧临时文件被续传或占用空间。
      if (cfg.kind == RemoteKind.lan && service is RemoteTempCleaner) {
        try {
          await (service as RemoteTempCleaner).cleanupTemp(
            cfg,
            PathUtils.normalize(task.remote.path),
          );
        } on Object catch (error) {
          AppLogger.instance.debug('run', 'temp.cleanupFailed', {
            'runId': id,
            'taskId': task.id,
            'path': task.remote.path,
            'error': '$error',
          });
        }
        token.throwIfCancelled();
      }

      machine.preflightOk();
      record = record.copyWith(phase: RunPhase.scan);
      await runs.update(record);
      phase(RunPhase.scan);

      final local = await localScanner.scan(
        task.local.path,
        excludes: scanExcludes,
        isCancelled: () => token.isCancelled,
      );
      token.throwIfCancelled();

      // 目标目录级快照：本地 `AppData/config/Sync/` 下的 JSON，既是增量判断
      // 的唯一基准，也在收尾时合并写回。找不到时**不能**静默降级成「空快照」
      // ——那会让 3.4 的规则把目标端文件全判成「多余」而删光，见
      // [_loadSnapshot] 的三态判定。
      final createdStore = await LocalSyncSnapshotStore.forTarget(
        config: cfg,
        targetPath: task.remote.path,
        service: service,
        move: move,
      );
      snapshotStore = createdStore;
      final store = createdStore;
      // 先只读本地快照（不联网）：本地与快照完全一致时，本轮没有任何活要干，
      // 连远端文件列表都不必拉（见 [localMatchesSnapshot]）。
      final loaded = await _tryLoadLocalSnapshot(store);
      final localFiles = local.entries.values
          .where((entry) => !entry.isDirectory)
          .length;
      // 局域网目标不走快路径：接收端文件可能被用户或其它程序删除/改动，
      // 本地没变不代表接收端没变，必须每次拉列表做完整三方比对。
      final fastPath =
          loaded != null &&
          !task.direction.isRemoteToLocal &&
          cfg.kind != RemoteKind.lan &&
          localMatchesSnapshot(local: local.entries, snapshot: loaded.files);
      if (fastPath) {
        AppLogger.instance.info('run', 'plan.fastPath', {
          'runId': id,
          'taskId': task.id,
          'files': localFiles,
        });
      }

      final remoteScan = fastPath
          ? const RemoteScanResult(entries: {})
          : await RemoteScanner(
              list: (path) => service.list(cfg, path),
              excludes: scanExcludes,
              retry: _retryFactory(),
            ).scan(task.remote.path, isCancelled: () => token.isCancelled);
      token.throwIfCancelled();

      final snapshot = fastPath
          ? loaded
          : await _loadSnapshot(
              store: store,
              local: local.entries,
              remote: remoteScan.entries,
              task: task,
              // 续跑（暂停 / 中断 / 失败后继续）：远端那些文件正是本 run 自己
              // 传的，只是还没来得及写快照。此时不能用「目标端非空」拦住。
              resuming: checkpoint != null,
              loaded: loaded,
            );
      token.throwIfCancelled();

      machine.scanOk();
      record = record.copyWith(phase: RunPhase.plan);
      await runs.update(record);
      phase(RunPhase.plan);

      // 第一段：只读 size/mtime 的纯分类。快路径下本地与快照完全一致，
      // 直接给出「全部未变」，不碰远端条目。
      final classification = fastPath
          ? SyncClassification(
              decided: const [],
              pending: const [],
              unchanged: localFiles,
              extras: 0,
              statuses: const {},
            )
          : planner.classify(
              local: local.entries,
              remote: remoteScan.entries,
              snapshot: snapshot.files,
              direction: task.direction,
            );

      // 第二段：3.3 的候选（size 没变、mtime 变了）必须读一遍内容才能定论。
      // 这段没有网络开销，但可能有大量磁盘读，所以走独立的并发批处理，并把
      // 进度发到计划阶段——否则用户只看到界面停住却不知道为什么。
      var digests = const <String, String>{};
      // 摘要只能从「本机读得到的源文件」算：上传方向的源是本地文件，直接读盘；
      // 下载方向的源在远端，读本地目标文件拿到的是**上一轮的内容**，拿它冒充源端
      // 摘要会把远端的更新静默判成「仅时间戳变化」而跳过下载。所以下载方向不做
      // 内容校验，待校验候选一律按「已修改」重下——宁可多下一次，不能漏更新。
      if (classification.pending.isNotEmpty &&
          !task.direction.isRemoteToLocal) {
        token.throwIfCancelled();
        aggregator.begin(
          phase: RunPhase.plan,
          files: classification.pending.length,
          bytes: 0,
        );
        report();
        digests = await DigestBatch().run(
          [
            for (final candidate in classification.pending)
              DigestJob(
                id: candidate.path,
                path: _localPathFor(task.local.path, candidate.path),
                size: candidate.size,
              ),
          ],
          isCancelled: () => token.isCancelled,
          onProgress: (done, _) {
            aggregator.doneFiles = done;
            report();
          },
        );
      }
      token.throwIfCancelled();

      // 第三段：用摘要收口。
      final plan = planner.plan(
        classification: classification,
        digests: digests,
        local: local.entries,
        remote: remoteScan.entries,
        direction: task.direction,
        maxDelete: task.maxDelete,
      );
      if (task.deleteGuardEnabled && plan.deleteLimitExceeded) {
        throw AppError(
          AppErrorCategory.guard,
          code: 'run.maxDelete',
          message: '${plan.deleteCount} deletes exceed max ${task.maxDelete}',
        );
      }

      final transfers = [
        for (final op in plan.operations)
          if (!op.isDelete) op,
      ];
      var plannedBytes = 0;
      for (final op in transfers) {
        plannedBytes += op.source?.size ?? 0;
      }
      AppLogger.instance.info('run', 'plan', {
        'runId': id,
        'taskId': task.id,
        // 快照条目数=0：本次没有任何内容基准，全部按「已修改」重传。
        // 排查「为什么每次都全量」时先看这个字段。
        'snapshotFiles': snapshot.length,
        'uploads': plan.operations
            .where((op) => op.type == TransferOpType.upload)
            .length,
        'deletes': plan.deleteCount,
        'unchanged': plan.unchanged,
        // 内容校验确认未变、只刷新 mtime 的文件数：0 传输但仍要写快照。
        'refreshed': plan.refreshed,
        // 本次真正读盘算过摘要的文件数与字节数（3.3 的开销）。
        'digested': classification.pending.length,
        'digestBytes': classification.pending.fold<int>(
          0,
          (sum, candidate) => sum + candidate.size,
        ),
        'bytes': plannedBytes,
        'hasChanges': plan.hasChanges,
        'snapshotWrite': plan.needsSnapshotWrite,
        // 本地与快照一致，本轮没有拉远端列表。
        'fastPath': fastPath,
      });
      machine.planOk(hasChanges: plan.hasChanges, mode: task.mode);
      record = record.copyWith(
        phase: machine.phase,
        plannedFiles: transfers.length,
        plannedBytes: plannedBytes,
      );
      await runs.update(record);
      phase(machine.phase);

      // 先把计划里的每个文件登记成 pending，传输过程中再逐条改成 ok/failed。
      // 删除项没有 op.source，大小与时间取「将被删掉的那个条目」。
      ({int size, DateTime? modified})? destinationOf(String path) {
        if (task.direction.isRemoteToLocal) {
          final entry = local.entries[path];
          if (entry == null) return null;
          return (size: entry.size, modified: entry.modified);
        }
        final entry = remoteScan.entries[path];
        if (entry == null) return null;
        return (size: entry.size, modified: entry.modified);
      }

      for (final op in plan.operations) {
        final entry = destinationOf(op.path);
        recordItem(
          RunItem(
            relPath: op.path,
            action: switch (plan.statuses[op.path]) {
              DiffFileStatus.deleted => RunItemAction.delete,
              DiffFileStatus.modified => RunItemAction.modify,
              _ => RunItemAction.add,
            },
            size: op.source?.size ?? entry?.size ?? 0,
            modified: op.source?.modified ?? entry?.modified,
          ),
        );
      }

      var transferDigests = const <String, String>{};
      var failedPaths = const <String>{};
      if (plan.hasChanges) {
        aggregator.begin(
          phase: RunPhase.transfer,
          files: transfers.length,
          bytes: plannedBytes,
        );
        report();
        final concurrency = task.direction.isRemoteToLocal
            ? transferSettings.downloadConcurrency
            : transferSettings.uploadConcurrency;
        final engine = TransferEngine(
          service: service,
          remote: cfg,
          localRoot: task.local.path,
          remoteRoot: task.remote.path,
          delete: delete,
          move: move,
          // 「同步不删除文件」开着时，删除项一律改走 MOVE 进 `.Delete/`；
          // 局域网同步任务始终直接删除，不受这个全局开关影响。
          trashDir: keepDeleted && cfg.kind != RemoteKind.lan
              ? SyncTrash.dirName
              : null,
          concurrency: concurrency,
          retry: _retryFactory(),
          isCancelled: () => token.isCancelled,
          skipPaths: cp.completedPaths,
          onBytes: onBytes,
          uploadBatchId: task.id,
          uploadBatchLabel: task.name,
          onFileDone: (op, digest) {
            final size = op.source?.size ?? 0;
            cp.complete(op.path);
            // 每成功一个就追加一条记账：进程被杀/断电后，下一次加载会回放
            // journal，已经传完的文件不会被重传。整份 JSON 只在收尾时写一次。
            unawaited(
              store.recordPut(
                path: op.path,
                size: size,
                modified: op.source?.modified,
                md5: digest,
              ),
            );
            recordItem(
              RunItem(
                relPath: op.path,
                action: itemActions[op.path] ?? RunItemAction.add,
                status: RunItemStatus.ok,
                size: size,
                modified: op.source?.modified,
              ),
            );
            record = record.copyWith(
              doneFiles: record.doneFiles + 1,
              doneBytes: record.doneBytes + size,
            );
            completedBytes += size;
            inflightBytes.remove(op.path);
            publishBytes();
            aggregator.fileDone();
            onFile?.call(op.path, true);
            report();
            scheduleFlush();
          },
          onFileFailed: (op, error) {
            AppLogger.instance.exception(
              'run',
              'file.failed',
              error,
              StackTrace.current,
              {
                'runId': id,
                'path': op.path,
                'type': op.type.name,
                'code': error.code ?? '',
                'category': error.category.name,
              },
            );
            cp.fail(op.path, error.code);
            recordItem(
              RunItem(
                relPath: op.path,
                action: itemActions[op.path] ?? RunItemAction.add,
                status: RunItemStatus.failed,
                size: op.source?.size ?? 0,
                modified: op.source?.modified,
                errorCode: error.code ?? 'run.failed',
              ),
            );
            // 失败文件的部分字节不算「已完成」，从在途里摘掉。
            inflightBytes.remove(op.path);
            publishBytes();
            aggregator.fileFailed();
            onFile?.call(op.path, false);
            report();
            scheduleFlush();
          },
          onDeleteDone: (op) {
            final entry = destinationOf(op.path);
            // 删除也要立刻记账：否则中断后重启，快照里还认为远端有它，
            // 下一轮又得先「发现少了」再补删。
            unawaited(store.recordDelete(op.path));
            recordItem(
              RunItem(
                relPath: op.path,
                action: RunItemAction.delete,
                status: RunItemStatus.ok,
                size: entry?.size ?? 0,
                modified: entry?.modified,
              ),
            );
            record = record.copyWith(deletedFiles: record.deletedFiles + 1);
            scheduleFlush();
          },
        );
        final result = await engine.run(plan);
        transferDigests = result.digests;
        failedPaths = {for (final failure in result.failures) failure.path};
        record = record.copyWith(skippedFiles: result.skipped);
        if (result.hasFailures) {
          record = record.copyWith(
            error: AppErrorSummary(
              code: result.failures.first.error.code ?? 'run.failed',
              message: '${result.failures.length} file(s) failed',
            ),
          );
        }
        await flushQueue;
        machine.transferOk();
        // 不再有独立的回读校验阶段：只要上传过程中服务器没抛异常就算成功。
        // 快照照样写（它是下次增量判断的基准），但不再回读、不再按 size/哈希
        // 反查远端，也不再因为「比对不一致」重传。
        machine.verifyOk();
        record = record.copyWith(phase: RunPhase.finalize);
        await runs.update(record);
        phase(RunPhase.finalize);
      } else {
        record = record.copyWith(skippedFiles: plan.unchanged);
        await runs.update(record);
      }

      // 快照写入：传了东西、删了东西、或只是刷新了时间戳，任意一项成立都要写。
      // 「只刷新时间戳」的运行没有任何传输操作，漏掉它下次还要把同样的文件
      // 重新算一遍 md5。
      if (plan.needsSnapshotWrite) {
        final snapshotError = await _persistSnapshot(
          store: store,
          previous: snapshot,
          task: task,
          // 上传与下载都要记账：下载方向如果只认上传项，快照永远不会生成，
          // 第二轮就会因为「目标端有文件但没有快照」被三态判定拦下。
          // 只写**真正成功**的条目：失败项写进去等于把「本地新内容」记成
          // 「目标端已有」，下一轮大小与时间一致就直接跳过，旧内容永远修不回来。
          writes: [
            for (final op in transfers)
              if (!failedPaths.contains(op.path)) op,
          ],
          digests: transferDigests,
          refreshes: plan.refreshes,
          removed: {
            for (final op in plan.operations)
              if (op.isDelete && !failedPaths.contains(op.path)) op.path,
          },
        );
        if (snapshotError != null && record.error == null) {
          record = record.copyWith(error: snapshotError);
        }
      } else if (await store.hasPendingJournal()) {
        // 本轮没有东西要写（快路径无变更 / 下载方向无变更），但上次崩溃留下
        // 了 journal：读的时候虽然已经回放到内存，磁盘上的 JSON 与最后同步
        // 时间还停在旧状态，`.journal` 也永远删不掉。这里顺手合并写回一次，
        // 让快照收敛成单份 JSON。
        await store.save(snapshot);
        AppLogger.instance.info('run', 'snapshot.compacted', {
          'runId': id,
          'taskId': task.id,
          'files': snapshot.length,
        });
      }

      final partial = record.error != null;
      machine.finish(partial: partial);
      record = record.copyWith(
        status: machine.status,
        phase: RunPhase.finalize,
        finishedAt: _clock(),
        checkpoint: cp.toJson(),
      );
      await flushQueue;
      await runs.update(record);
      aggregator.setPhase(RunPhase.finalize);
      phase(RunPhase.finalize);
      report();
      AppLogger.instance.info('run', 'finished', {
        'runId': id,
        'taskId': task.id,
        'status': record.status.name,
        'plannedFiles': record.plannedFiles,
        'doneFiles': record.doneFiles,
        // 之前写成 doneFiles - skippedFiles，跑成功也会显示 failedFiles=1，
        // 完全误导；真正的失败数只能是「计划数 - 成功数」。
        'failedFiles': (record.plannedFiles - record.doneFiles).clamp(
          0,
          record.plannedFiles,
        ),
        'skippedFiles': record.skippedFiles,
        'doneBytes': record.doneBytes,
        'deleted': record.deletedFiles,
        'ms': _clock().difference(record.startedAt).inMilliseconds,
        'error': record.error?.code ?? '',
      });
      return record;
    } on Object catch (error, stack) {
      AppLogger.instance.exception('run', 'failed', error, stack, {
        'runId': id,
        'taskId': task.id,
        'phase': record.phase.name,
      });
      final appError = error is AppError
          ? error
          : AppError(
              AppErrorCategory.internal,
              code: 'run.failed',
              message: error.toString(),
            );
      if (appError.category == AppErrorCategory.cancelled) {
        if (token.isPaused) {
          machine.pause();
        } else {
          machine.cancel();
        }
      } else {
        machine.fail();
      }
      // 暂停不是失败：不留错误摘要，进度页只显示「已暂停 + 继续」。
      final paused = machine.status == RunStatus.paused;
      record = record.copyWith(
        status: machine.status,
        phase: machine.phase,
        finishedAt: _clock(),
        error: paused
            ? null
            : AppErrorSummary(
                code: appError.code ?? 'run.failed',
                message: appError.message ?? '',
              ),
        clearError: paused,
        checkpoint: cp.toJson(),
      );
      await flushQueue;
      await runs.update(record);
      report();
      rethrow;
    } finally {
      // 暂停/取消/失败都可能跳过收尾写快照：这里把 journal 队列刷完，
      // 下一次加载才能看到「已经传成功的文件」，不会重复上传。
      await snapshotStore?.flush();
      _tokens.remove(id);
      _batchContexts.remove(id);
    }
  }

  /// 只重写快照，不重传文件。
  ///
  /// 用在「文件全传完了，只有快照没写进去」（`integrity.manifest`）的场景：
  /// 重跑整个任务会把文件再传一遍，慢网下代价太大。这里按运行明细重建
  /// 「本次写过/删过哪些路径」，走同一套合并规则补写一次。
  ///
  /// 明细里没有摘要，`_persistSnapshot` 会为这些路径回退一次整文件哈希——
  /// 补写是低频路径，多读一遍可以接受，摘要写错不可以。
  ///
  /// 返回 null 表示补写成功；否则仍是错误摘要（错误码还是 `integrity.manifest`）。
  Future<AppErrorSummary?> rewriteManifest(Task task, String runId) async {
    final resolved = await resolveTargetConfig(remotes, task.remote);
    if (resolved == null || !isUsableTargetConfig(resolved)) {
      return const AppErrorSummary(
        code: 'remote.notFound',
        message: 'Remote target is not configured',
      );
    }
    final store = await LocalSyncSnapshotStore.forTarget(
      config: resolved,
      targetPath: task.remote.path,
      service: service,
      move: move,
    );
    final items = await runs.listItems(runId);
    // 上传与下载都要补写：下载方向的条目同样要进快照，否则下一轮会被三态判定
    // 当成「目标端有文件但没有快照」拦下。只取状态为成功的明细，失败项不写。
    final writeType = task.direction.isRemoteToLocal
        ? TransferOpType.download
        : TransferOpType.upload;
    final writes = <TransferOp>[
      for (final item in items)
        if (item.status == RunItemStatus.ok &&
            item.action != RunItemAction.delete)
          TransferOp(
            type: writeType,
            path: item.relPath,
            source: FsEntry(
              path: item.relPath,
              isDirectory: false,
              size: item.size,
              modified: item.modified,
            ),
          ),
    ];
    final removed = <String>{
      for (final item in items)
        if (item.status == RunItemStatus.ok &&
            item.action == RunItemAction.delete)
          item.relPath,
    };
    AppLogger.instance.info('run', 'snapshot.rewrite', {
      'taskId': task.id,
      'runId': runId,
      'writes': writes.length,
      'removed': removed.length,
    });
    final previous = await _tryLoadSnapshot(store);
    return _persistSnapshot(
      store: store,
      previous: previous,
      task: task,
      writes: writes,
      // 明细里没有摘要：交给 _persistSnapshot 回退整文件哈希。
      digests: const {},
      refreshes: const [],
      removed: removed,
    );
  }

  /// 快照写入包装：快照只是派生元数据，写不进去不该把文件传输判失败，
  /// 所以收成 [AppErrorSummary] 往上抛，由运行层记录。
  Future<AppErrorSummary?> _persistSnapshot({
    required SyncSnapshotStorage store,
    required SyncSnapshot? previous,
    required Task task,
    required List<TransferOp> writes,
    required Map<String, String> digests,
    required List<TimestampRefresh> refreshes,
    Set<String> removed = const {},
  }) async {
    // 这次没传、没删、也没刷新时间戳：不用为了「写一份空快照」多发一次 PUT。
    // 「只刷新时间戳」必须算作非空变更，否则这次算过的 md5 白算，下次还要
    // 再把同样的文件读一遍。
    if (writes.isEmpty && refreshes.isEmpty && removed.isEmpty) return null;
    try {
      await _writeSnapshot(
        task: task,
        store: store,
        previous: previous,
        writes: writes,
        digests: digests,
        refreshes: refreshes,
        removed: removed,
      );
    } on Object catch (error, stack) {
      // 取消必须原样上抛，不能降级成 integrity.manifest 继续收尾。
      if (error is AppError && error.category == AppErrorCategory.cancelled) {
        rethrow;
      }
      AppLogger.instance.exception(
        'run',
        'snapshot.writeFailed',
        error,
        stack,
        {
          'taskId': task.id,
          'code': error is AppError ? (error.code ?? '') : '',
        },
      );
      return AppErrorSummary(
        code: 'integrity.manifest',
        message: error is AppError ? (error.message ?? '') : error.toString(),
      );
    }
    return null;
  }

  /// 快照写入（设计文档 §7.3）：先读回旧快照再合并，只覆盖本次真正写过的
  /// 路径。增量运行（只传了 1 个文件）因此不会把其余条目清空。
  ///
  /// [writes] 同时覆盖上传与下载：条目的 `size` / `mtime` 一律取**源端**条目
  /// （上传是本地文件，下载是远端条目），因为下一轮判定比的就是源端时间。
  /// 下载方向回退读盘时读的是刚落地的本地副本——它就是刚传过来的源内容，
  /// 不是「上一轮的旧内容」，与分类阶段严禁读目标文件不是一回事。
  ///
  /// 摘要优先用传输管道里顺带算出的（[digests]）；没拿到就回退整文件哈希。
  /// 快照是后续所有增量的基准，**绝不能为了省一次读而写进一个可疑值**。
  Future<void> _writeSnapshot({
    required Task task,
    required SyncSnapshotStorage store,
    required SyncSnapshot? previous,
    required List<TransferOp> writes,
    required Map<String, String> digests,
    required List<TimestampRefresh> refreshes,
    Set<String> removed = const {},
  }) async {
    final updates = <String, SyncEntry>{};
    for (final op in writes) {
      final expected = op.source?.size ?? 0;
      var digest = digests[op.path];
      if (digest == null) {
        // 没有内联摘要（本地 copy / 补写快照 / 管道字节不完整）：回退读盘。
        // **只有当前文件大小仍与记录一致时**才可信——补写场景下文件可能已经
        // 又被改过，把新内容的摘要配旧 size 写进快照，下次判定就废了。
        // 读不出来（被删、被独占、空文件读不到摘要）一律按「摘要未知」跳过，
        // 绝不因为算不出摘要把整次运行判失败。
        final path = _localPathFor(task.local.path, op.path);
        try {
          final length = await File(path).length();
          if (length == expected) {
            digest = await hashFile(path, ChecksumPolicy.md5);
          }
        } on Object {
          digest = null;
        }
      }
      if (digest == null) {
        AppLogger.instance.warn('run', 'snapshot.skipEntry', {
          'taskId': task.id,
          'path': op.path,
          'size': expected,
        });
        continue;
      }
      updates[op.path] = SyncEntry(
        size: expected,
        mtime: op.source?.modified?.toUtc().toIso8601String(),
        md5: digest,
      );
    }
    final base = previous ?? SyncSnapshot(generatedAt: _clock().toUtc());
    await store.save(
      base.merged(
        updates: updates,
        mtimeRefreshes: {
          for (final refresh in refreshes) refresh.path: refresh.mtime,
        },
        removed: removed,
        generatedAt: _clock().toUtc(),
      ),
    );
  }

  /// 只读本地快照：没有就返回 null（不触发「目标端是否为空」的判定）。
  ///
  /// 用于在拉远端列表之前判断「本地是否真的变了」；有旧远端快照时会顺带导入。
  Future<SyncSnapshot?> _tryLoadLocalSnapshot(SyncSnapshotStorage store) async {
    try {
      return await store.load();
    } on AppError catch (error) {
      if (error.code == 'snapshot.notFound') return null;
      rethrow;
    }
  }

  /// 加载快照并做三态判定。
  ///
  /// 判定本体在 [SyncSnapshotStorage.loadOrColdStart]（预览页用同一份逻辑）：
  /// - 目标端没有任何用户文件：冷启动，允许全量上传并写快照；
  /// - 目标端有文件但没有快照：**报错停止**——此时按 3.4 的规则远端文件会
  ///   全被判成「多余」而删光，必须让用户自己决定怎么处理；
  /// - 快照存在但损坏：报错停止，不静默当成空快照。
  ///
  /// [resuming] 表示这是同一 run 的续跑：远端已有的文件就是本 run 之前传上去
  /// 的，只是还没写快照。这时按冷启动处理，否则「暂停后无法继续」——用户传了
  /// 几百个文件暂停，回来只看到一个 snapshot.missing。
  Future<SyncSnapshot> _loadSnapshot({
    required SyncSnapshotStorage store,
    required Map<String, FsEntry> local,
    required Map<String, FsEntry> remote,
    required Task task,
    bool resuming = false,
    SyncSnapshot? loaded,
  }) async {
    // 调用方已经只读加载过本地快照：直接用，不必再问一次「目标端是否为空」。
    if (loaded != null) return loaded;
    final target = task.direction.isRemoteToLocal ? local : remote;
    final payload = target.values.where((entry) => !entry.isDirectory).length;
    try {
      final snapshot = await store.loadOrColdStart(
        targetHasPayload: payload > 0 && !resuming,
        remotePath: task.remote.path,
      );
      AppLogger.instance.info(
        'run',
        snapshot.isEmpty ? 'snapshot.coldStart' : 'snapshot.loaded',
        {
          'taskId': task.id,
          'files': snapshot.length,
          'targetFiles': payload,
          'resuming': resuming,
        },
      );
      return snapshot;
    } on AppError catch (error) {
      // 取消必须原样上抛，否则用户点了取消还会被当成「快照读失败」继续跑。
      if (error.category == AppErrorCategory.cancelled) rethrow;
      AppLogger.instance.warn('run', 'snapshot.blocked', {
        'taskId': task.id,
        'code': error.code ?? '',
        'remotePath': task.remote.path,
        'targetFiles': payload,
      });
      rethrow;
    } on Object catch (error, stack) {
      AppLogger.instance.exception('run', 'snapshot.loadFailed', error, stack, {
        'taskId': task.id,
      });
      rethrow;
    }
  }

  /// 尽力读取快照：不存在或损坏都返回 null，用于「补写」这种不依赖旧数据
  /// 的低频路径。**只有在调用方明确接受「丢掉没写过的条目」时才能用**。
  Future<SyncSnapshot?> _tryLoadSnapshot(SyncSnapshotStorage store) async {
    try {
      return await store.load();
    } on Object catch (error, stack) {
      if (error is AppError && error.category == AppErrorCategory.cancelled) {
        rethrow;
      }
      AppLogger.instance.exception(
        'run',
        'snapshot.loadFailed',
        error,
        stack,
        const {},
      );
      return null;
    }
  }

  String _localPathFor(String root, String relPath) {
    if (root.trim().isEmpty) return relPath;
    return '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
  }
}
