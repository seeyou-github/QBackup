import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/fs_entry.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/models/run_item.dart';
import '../../domain/models/run_record.dart';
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
import '../verify/manifest.dart';
import '../verify/manifest_store.dart';
import '../verify/verify_service.dart';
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
    this.readRange,
    this.deviceId = '',
    this.verifyMode = VerifyMode.fast,
    this.transferSettings = const TransferSettings(),
    this.localScanner = const LocalScanner(),
    this.planner = const DiffPlanner(),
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
  final ManifestMove? move;
  final ReadRange? readRange;

  /// 写入远端清单的 `deviceId`（仅用于诊断是哪台设备写的，不参与决策）。
  final String deviceId;

  /// 校验强度：fast（默认，抽样）或 strict（全量回读）。
  final VerifyMode verifyMode;

  /// 全局传输参数（「我的 → 设置 → 传输」）：文件级并发取这里的值。
  ///
  /// 与任务解绑是刻意的：同一个远端被十个任务用十种并发去压，服务端限流
  /// 了都查不出是谁干的。
  final TransferSettings transferSettings;

  final LocalScanner localScanner;
  final DiffPlanner planner;
  final RetryPolicy Function() _retryFactory;
  final DateTime Function() _clock;
  final String Function() _idFactory;
  final Map<String, CancellationToken> _tokens = {};

  /// 取消进行中的运行；未知 id 静默忽略。
  ///
  /// 除了置令牌，还要**断掉在途连接**：令牌只在两个文件之间检查，一个正在
  /// 流的大文件不会自己停，用户点了取消会看到进度条不动但磁盘还在涨。
  void cancel(String runId) {
    _tokens[runId]?.cancel();
    final abort = service is RemoteTransferAbort
        ? service as RemoteTransferAbort
        : null;
    abort?.abortTransfers();
  }

  /// 从 interrupted 记录继续：已完成路径跳过，未完成部分重新扫描。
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
    if (previous.status != RunStatus.interrupted) {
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
      // 分块回调可能每几毫秒一次，整页跟着重画没必要；200ms 一次已经够顺滑。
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

      machine.preflightOk();
      record = record.copyWith(phase: RunPhase.scan);
      await runs.update(record);
      phase(RunPhase.scan);

      final local = await localScanner.scan(
        task.local.path,
        excludes: excludes,
        isCancelled: () => token.isCancelled,
      );
      final remoteScan = await RemoteScanner(
        list: (path) => service.list(cfg, path),
        excludes: excludes,
        retry: _retryFactory(),
      ).scan(task.remote.path, isCancelled: () => token.isCancelled);
      token.throwIfCancelled();

      // 上次运行写下的清单：既是增量判断的基准（见 DiffPlanner._changed），
      // 也在收尾时合并写回。只下载一个小文件，失败降级为「无历史」。
      final manifestStore = ManifestStore(
        service: service,
        remote: cfg,
        remoteRoot: task.remote.path,
        move: move,
      );
      final previousManifest = await _loadManifest(manifestStore, task.id);
      token.throwIfCancelled();

      machine.scanOk();
      record = record.copyWith(phase: RunPhase.plan);
      await runs.update(record);
      phase(RunPhase.plan);

      final plan = planner.plan(
        local: local.entries,
        remote: remoteScan.entries,
        direction: task.direction,
        modifyWindow: task.modifyWindow,
        maxDelete: task.maxDelete,
        lastUploaded: manifestBaseline(previousManifest),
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
      final plannedBytes = transfers.fold<int>(
        0,
        (sum, op) => sum + (op.source?.size ?? 0),
      );
      AppLogger.instance.info('run', 'plan', {
        'runId': id,
        'taskId': task.id,
        // 清单条目数=0 说明没有可用基准，本次会按目标端 mtime 判「已修改」，
        // 表现为「全量重传」——排查增量异常时先看这个字段。
        'baseline': previousManifest?.files.length ?? 0,
        'uploads': plan.operations
            .where((op) => op.type == TransferOpType.upload)
            .length,
        'deletes': plan.deleteCount,
        'unchanged': plan.unchanged,
        'bytes': plannedBytes,
        'hasChanges': plan.hasChanges,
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
          concurrency: concurrency,
          retry: _retryFactory(),
          isCancelled: () => token.isCancelled,
          skipPaths: cp.completedPaths,
          onBytes: onBytes,
          onFileDone: (op) {
            final size = op.source?.size ?? 0;
            cp.complete(op.path);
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
        record = record.copyWith(phase: RunPhase.verify);
        await runs.update(record);
        phase(RunPhase.verify);

        final verifyError = await _verifyPhase(
          task: task,
          cfg: cfg,
          remoteRoot: task.remote.path,
          uploads: [
            for (final op in transfers)
              if (op.type == TransferOpType.upload) op,
          ],
          removed: {
            for (final op in plan.operations)
              if (op.type == TransferOpType.deleteRemote) op.path,
          },
          remoteEntries: remoteScan.entries,
          store: manifestStore,
          previous: previousManifest,
        );
        if (verifyError != null && record.error == null) {
          record = record.copyWith(error: verifyError);
          aggregator.fileFailed();
        }

        machine.verifyOk();
      } else {
        record = record.copyWith(skippedFiles: plan.unchanged);
        await runs.update(record);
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
        machine.cancel();
      } else {
        machine.fail();
      }
      record = record.copyWith(
        status: machine.status,
        phase: machine.phase,
        finishedAt: _clock(),
        error: AppErrorSummary(
          code: appError.code ?? 'run.failed',
          message: appError.message ?? '',
        ),
        checkpoint: cp.toJson(),
      );
      await flushQueue;
      await runs.update(record);
      report();
      rethrow;
    } finally {
      _tokens.remove(id);
    }
  }

  /// 只重写校验清单，不重传文件。
  ///
  /// 用在「文件全传完了，只有清单没写进去」（`integrity.manifest`）的场景：
  /// 重跑整个任务会把文件再传一遍，慢网下代价太大。这里按运行明细重建
  /// 「本次写过/删过哪些路径」，走同一套合并规则补写一次。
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
    final store = ManifestStore(
      service: service,
      remote: resolved,
      remoteRoot: task.remote.path,
      move: move,
    );
    final items = await runs.listItems(runId);
    // 清单记的是「上传过什么」，所以只有本地→远端方向有内容；反方向保持
    // 与原运行一致的空集合，别在这里偷偷改变语义。
    final toRemote = !task.direction.isRemoteToLocal;
    final uploads = <TransferOp>[
      if (toRemote)
        for (final item in items)
          if (item.status == RunItemStatus.ok &&
              item.action != RunItemAction.delete)
            TransferOp(
              type: TransferOpType.upload,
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
      if (toRemote)
        for (final item in items)
          if (item.status == RunItemStatus.ok &&
              item.action == RunItemAction.delete)
            item.relPath,
    };
    AppLogger.instance.info('run', 'manifest.rewrite', {
      'taskId': task.id,
      'runId': runId,
      'uploads': uploads.length,
      'removed': removed.length,
    });
    final previous = await _loadManifest(store, task.id);
    return _persistManifest(
      store: store,
      previous: previous,
      task: task,
      uploads: uploads,
      removed: removed,
    );
  }

  /// 校验阶段（设计文档 §6.6）：按 [VerifyMatrix] 选级别（size / 服务端哈希 /
  /// 抽样回读 / 严格全量回读）；失败项整文件重传一次，仍失败记 integrity
  /// 错误并保留旧清单。
  Future<AppErrorSummary?> _verifyPhase({
    required Task task,
    required RemoteConfig cfg,
    required String remoteRoot,
    required List<TransferOp> uploads,
    Set<String> removed = const {},
    required Map<String, RemoteEntry> remoteEntries,
    required ManifestStore store,
    required VerifyManifest? previous,
  }) async {
    // 只有删除、没有上传时也要写清单：否则下次运行仍拿旧条目当基准，
    // 把「源端已删」的路径当成未变。
    if (uploads.isEmpty) {
      if (removed.isEmpty) return null;
      return _persistManifest(
        store: store,
        previous: previous,
        task: task,
        uploads: const [],
        removed: removed,
      );
    }

    // 扫描发生在传输之前，直接拿它比 size/哈希会把「刚覆盖的文件」和旧条目
    // 比出假不一致。上传后按受影响目录重新列一次，成本是每目录一次 PROPFIND。
    final freshEntries = await _refreshEntries(
      cfg: cfg,
      remoteRoot: remoteRoot,
      uploads: uploads,
      scanned: remoteEntries,
    );

    final read =
        readRange ??
        (service is RemoteRangeReader
            ? (service as RemoteRangeReader).readRange
            : null);
    final verifier = VerifyService(
      remote: cfg,
      policy: task.checksum,
      readRange: read,
      mode: verifyMode,
    );

    List<VerifyTarget> targetsOf(Iterable<TransferOp> ops) => [
      for (final op in ops)
        VerifyTarget(
          path: op.path,
          localPath: _localPathFor(task.local.path, op.path),
          remotePath: PathUtils.join(remoteRoot, op.path),
          size: op.source?.size ?? 0,
          remoteEntry: freshEntries[op.path],
        ),
    ];

    var report = await verifier.verify(targetsOf(uploads));
    // 校验强度只在设置里，跑完看不出来到底做了多深；这里记一条，
    // 真实网络下「严格模式到底有没有全量回读」才有据可查。
    AppLogger.instance.info('run', 'verify', {
      'mode': verifyMode.name,
      'policy': task.checksum.name,
      'files': uploads.length,
      'ok': report.ok,
    });
    if (!report.ok) {
      final bad = {for (final mismatch in report.mismatches) mismatch.path};
      final retried = [
        for (final op in uploads)
          if (bad.contains(op.path)) op,
      ];
      final retry = _retryFactory();
      for (final op in retried) {
        try {
          await retry.execute((_) async {
            final handle = await service.upload(
              cfg,
              _localPathFor(task.local.path, op.path),
              PathUtils.join(remoteRoot, op.path),
            );
            await handle.done;
            return true;
          });
        } on AppError {
          // 重传失败同样按 integrity 处理，不中止收尾。
        }
      }
      report = await verifier.verify(targetsOf(retried));
    }
    if (!report.ok) {
      return AppErrorSummary(
        code: 'integrity.failed',
        message: '${report.mismatches.length} file(s) failed verification',
      );
    }

    return _persistManifest(
      store: store,
      previous: previous,
      task: task,
      uploads: uploads,
      removed: removed,
    );
  }

  /// 清单写入包装：清单只是派生元数据，写不进去不该把文件传输判失败，
  /// 所以收成 [AppErrorSummary] 往上抛，由运行层记录。
  Future<AppErrorSummary?> _persistManifest({
    required ManifestStore store,
    required VerifyManifest? previous,
    required Task task,
    required List<TransferOp> uploads,
    Set<String> removed = const {},
  }) async {
    try {
      await _writeManifest(
        task: task,
        store: store,
        previous: previous,
        uploads: uploads,
        removed: removed,
      );
    } on Object catch (error, stack) {
      // 取消必须原样上抛，不能降级成 integrity.manifest 继续收尾。
      if (error is AppError && error.category == AppErrorCategory.cancelled) {
        rethrow;
      }
      AppLogger.instance.exception(
        'run',
        'manifest.writeFailed',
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

  /// 清单写入（设计文档 §6.6）：先读回旧清单再合并，只覆盖本次真正写过的
  /// 路径。增量运行（只传了 1 个文件）因此不会把其余条目清空；旧清单损坏或
  /// 读取失败时退化为整份重写，绝不拿空清单覆盖远端。
  ///
  /// `size` 策略同样写清单：条目里没有哈希，但 size/mtime 正是下次增量判断
  /// 的基准，缺了它每次运行都会全量重传。
  Future<void> _writeManifest({
    required Task task,
    required ManifestStore store,
    required VerifyManifest? previous,
    required List<TransferOp> uploads,
    Set<String> removed = const {},
  }) async {
    final updates = <String, ManifestFile>{};
    for (final op in uploads) {
      // size 策略不需要哈希，别白读一遍文件。
      final hash = task.checksum == ChecksumPolicy.size
          ? null
          : await hashFile(
              _localPathFor(task.local.path, op.path),
              task.checksum,
            );
      updates[op.path] = ManifestFile(
        size: op.source?.size ?? 0,
        mtime: op.source?.modified?.toUtc().toIso8601String(),
        sha256: task.checksum == ChecksumPolicy.sha256 ? hash : null,
        sha1: task.checksum == ChecksumPolicy.sha1 ? hash : null,
        md5: task.checksum == ChecksumPolicy.md5 ? hash : null,
      );
    }
    final base =
        previous ??
        VerifyManifest(taskId: task.id, generatedAt: _clock().toUtc());
    await store.save(
      base.merged(
        updates: updates,
        removed: removed,
        policy: task.checksum,
        deviceId: deviceId,
        generatedAt: _clock().toUtc(),
      ),
    );
  }

  /// 读旧清单用于合并。清单只是派生元数据，读失败不该让整次运行失败——
  /// 返回 null 让上层整份重写（代价是丢掉本次没写过的条目的哈希）。
  ///
  /// 这里刻意兜到 `Object`：后端各异的 IO 异常（本地目标是 `FileSystemException`）
  /// 一旦漏出去，运行会在 verify 阶段整体失败，界面上表现为「传输一直不结束」。
  Future<VerifyManifest?> _loadManifest(
    ManifestStore store,
    String taskId,
  ) async {
    try {
      return await store.load(taskId);
    } on Object catch (error, stack) {
      // 取消必须原样上抛，否则用户点了取消还会被当成「清单读失败」继续跑。
      if (error is AppError && error.category == AppErrorCategory.cancelled) {
        rethrow;
      }
      AppLogger.instance.exception('run', 'manifest.loadFailed', error, stack, {
        'taskId': taskId,
      });
      return null;
    }
  }

  /// 上传后刷新受影响目录的远端条目（按父目录去重，每目录一次 PROPFIND）。
  /// 刷新失败时保留扫描时的旧条目，让校验退化为 unchecked 而不是误报。
  Future<Map<String, RemoteEntry>> _refreshEntries({
    required RemoteConfig cfg,
    required String remoteRoot,
    required List<TransferOp> uploads,
    required Map<String, RemoteEntry> scanned,
  }) async {
    final dirs = {for (final op in uploads) _parentOf(op.path)};
    if (dirs.isEmpty) return scanned;
    final prefix = PathUtils.normalize(remoteRoot);
    final fresh = <String, RemoteEntry>{...scanned};
    for (final dir in dirs) {
      try {
        final entries = await service.list(cfg, PathUtils.join(prefix, dir));
        for (final entry in entries) {
          if (entry.isDirectory) continue;
          final rel = _relativeTo(prefix, PathUtils.normalize(entry.path));
          if (rel.isEmpty) continue;
          fresh[rel] = entry;
        }
      } on AppError {
        // 单目录刷新失败不影响整体校验。
      }
    }
    return fresh;
  }

  String _parentOf(String path) {
    final segments = PathUtils.segments(path);
    if (segments.isEmpty) return '';
    segments.removeLast();
    return segments.join('/');
  }

  String _relativeTo(String prefix, String path) {
    if (prefix.isEmpty) return path;
    if (path == prefix) return '';
    if (path.startsWith('$prefix/')) return path.substring(prefix.length + 1);
    return path;
  }

  String _localPathFor(String root, String relPath) {
    if (root.trim().isEmpty) return relPath;
    return '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
  }
}
