import '../../core/errors/app_error.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/models/run_record.dart';
import '../../domain/models/task.dart';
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
import '../repos/run_repository.dart';
import '../repos/task_repository.dart';
import '../verify/hash.dart';
import '../verify/manifest.dart';
import '../verify/manifest_store.dart';
import '../verify/verify_service.dart';
import '../webdav/remote_scanner.dart';
import '../webdav/transfer_engine.dart';
import '../webdav/webdav_remote_service.dart';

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
  final LocalScanner localScanner;
  final DiffPlanner planner;
  final RetryPolicy Function() _retryFactory;
  final DateTime Function() _clock;
  final String Function() _idFactory;
  final Map<String, CancellationToken> _tokens = {};

  /// 取消进行中的运行；未知 id 静默忽略。
  void cancel(String runId) => _tokens[runId]?.cancel();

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
    final remote = task.remote;
    if (remote is! WebDavTarget) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.remoteUnsupported',
        message: 'Only WebDAV remotes run in direct mode',
      );
    }
    final cfg = await remotes.findById(remote.remoteId);
    if (cfg == null || cfg.kind != RemoteKind.webdav || cfg.webdav == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'remote.notFound',
        message: 'WebDAV remote ${remote.remoteId} not found',
      );
    }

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

    void report() => onProgress?.call(aggregator.snapshot());

    try {
      machine.start();
      record = record.copyWith(
        status: RunStatus.running,
        phase: RunPhase.preflight,
        checkpoint: cp.toJson(),
      );
      await runs.save(record);
      onPhase?.call(RunPhase.preflight);
      token.throwIfCancelled();

      machine.preflightOk();
      record = record.copyWith(phase: RunPhase.scan);
      await runs.update(record);
      onPhase?.call(RunPhase.scan);

      final local = await localScanner.scan(
        task.local.path,
        excludes: excludes,
        isCancelled: () => token.isCancelled,
      );
      final remoteScan = await RemoteScanner(
        list: (path) => service.list(cfg, path),
        excludes: excludes,
        retry: _retryFactory(),
      ).scan(remote.path, isCancelled: () => token.isCancelled);
      token.throwIfCancelled();

      machine.scanOk();
      record = record.copyWith(phase: RunPhase.plan);
      await runs.update(record);
      onPhase?.call(RunPhase.plan);

      final plan = planner.plan(
        local: local.entries,
        remote: remoteScan.entries,
        direction: task.direction,
        modifyWindow: task.modifyWindow,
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
      final plannedBytes = transfers.fold<int>(
        0,
        (sum, op) => sum + (op.source?.size ?? 0),
      );
      machine.planOk(hasChanges: plan.hasChanges, mode: task.mode);
      record = record.copyWith(
        phase: machine.phase,
        plannedFiles: transfers.length,
        plannedBytes: plannedBytes,
      );
      await runs.update(record);
      onPhase?.call(machine.phase);

      if (plan.hasChanges) {
        aggregator.begin(
          phase: RunPhase.transfer,
          files: transfers.length,
          bytes: plannedBytes,
        );
        report();
        final concurrency = task.direction.isRemoteToLocal
            ? task.concurrency.download
            : task.concurrency.upload;
        final engine = TransferEngine(
          service: service,
          remote: cfg,
          localRoot: task.local.path,
          remoteRoot: remote.path,
          delete: delete,
          concurrency: concurrency,
          retry: _retryFactory(),
          isCancelled: () => token.isCancelled,
          skipPaths: cp.completedPaths,
          onFileDone: (op) {
            final size = op.source?.size ?? 0;
            cp.complete(op.path);
            record = record.copyWith(
              doneFiles: record.doneFiles + 1,
              doneBytes: record.doneBytes + size,
            );
            aggregator.fileDone();
            aggregator.addBytes(size);
            onFile?.call(op.path, true);
            report();
            scheduleFlush();
          },
          onFileFailed: (op, error) {
            cp.fail(op.path, error.code);
            aggregator.fileFailed();
            onFile?.call(op.path, false);
            report();
            scheduleFlush();
          },
          onDeleteDone: (_) {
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
        onPhase?.call(RunPhase.verify);

        final verifyError = await _verifyPhase(
          task: task,
          cfg: cfg,
          remoteRoot: remote.path,
          uploads: [
            for (final op in transfers)
              if (op.type == TransferOpType.upload) op,
          ],
          remoteEntries: remoteScan.entries,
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
      onPhase?.call(RunPhase.finalize);
      report();
      return record;
    } on Object catch (error) {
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

  /// 校验阶段（设计文档 §6.6）：md5/sha256 上传后抽样回读或比对
  /// OC-Checksum；失败项整文件重传一次，仍失败记 integrity 错误并保留旧清单。
  Future<AppErrorSummary?> _verifyPhase({
    required Task task,
    required RemoteConfig cfg,
    required String remoteRoot,
    required List<TransferOp> uploads,
    required Map<String, RemoteEntry> remoteEntries,
  }) async {
    if (uploads.isEmpty || task.checksum == ChecksumPolicy.size) return null;

    final read =
        readRange ??
        (service is WebDavRemoteService
            ? (service as WebDavRemoteService).readRange
            : null);
    final verifier = VerifyService(
      remote: cfg,
      policy: task.checksum,
      readRange: read,
    );

    List<VerifyTarget> targetsOf(Iterable<TransferOp> ops) => [
      for (final op in ops)
        VerifyTarget(
          path: op.path,
          localPath: _localPathFor(task.local.path, op.path),
          remotePath: PathUtils.join(remoteRoot, op.path),
          size: op.source?.size ?? 0,
          remoteEntry: remoteEntries[op.path],
        ),
    ];

    var report = await verifier.verify(targetsOf(uploads));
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

    try {
      await _writeManifest(
        task: task,
        cfg: cfg,
        remoteRoot: remoteRoot,
        uploads: uploads,
      );
    } on AppError catch (error) {
      return AppErrorSummary(
        code: 'integrity.manifest',
        message: error.message ?? '',
      );
    }
    return null;
  }

  Future<void> _writeManifest({
    required Task task,
    required RemoteConfig cfg,
    required String remoteRoot,
    required List<TransferOp> uploads,
  }) async {
    final files = <String, ManifestFile>{};
    for (final op in uploads) {
      final localPath = _localPathFor(task.local.path, op.path);
      final hash = await hashFile(localPath, task.checksum);
      files[op.path] = ManifestFile(
        size: op.source?.size ?? 0,
        mtime: op.source?.modified?.toUtc().toIso8601String(),
        sha256: task.checksum == ChecksumPolicy.sha256 ? hash : null,
        md5: task.checksum == ChecksumPolicy.md5 ? hash : null,
      );
    }
    await ManifestStore(
      service: service,
      remote: cfg,
      remoteRoot: remoteRoot,
      move: move,
    ).save(
      VerifyManifest(
        taskId: task.id,
        generatedAt: _clock().toUtc(),
        files: files,
      ),
    );
  }

  String _localPathFor(String root, String relPath) {
    if (root.trim().isEmpty) return relPath;
    return '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
  }
}
