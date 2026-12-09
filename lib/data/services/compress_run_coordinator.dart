import 'dart:async';
import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/archive.dart';
import '../../domain/models/run_item.dart';
import '../../domain/models/run_record.dart';
import '../../domain/models/task.dart';
import '../../domain/run/cancellation.dart';
import '../../domain/run/compress_run.dart';
import '../../domain/run/progress.dart';
import '../../domain/run/state_machine.dart';
import '../../domain/services/remote_service.dart';
import '../repos/remote_repository.dart';
import 'target_resolver.dart';
import '../repos/run_repository.dart';
import '../webdav/transfer_engine.dart';

/// 压缩模式运行协调器（设计文档 §6.1/§6.3/§6.7）。
///
/// 职责边界：
/// - [CompressRunService] 只管「扫描 → 计划 → 构建 → 上传 → 清理」；
/// - 本类负责状态机推进、[RunRecord] 持久化、阶段加权进度（压缩 35% / 传输 65%）
///   与取消令牌管理，形状与 `DirectRunService` 对齐，供进度页统一消费。
class CompressRunCoordinator {
  CompressRunCoordinator({
    required this.compress,
    required this.service,
    required this.remotes,
    required this.runs,
    this.delete,
    DateTime Function()? clock,
    String Function()? idFactory,
  }) : _clock = clock ?? DateTime.now,
       _idFactory =
           idFactory ??
           (() =>
               'run-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}');

  final CompressRunService compress;
  final RemoteService service;
  final RemoteRepository remotes;
  final RunRepository runs;
  final RemoteDelete? delete;
  final DateTime Function() _clock;
  final String Function() _idFactory;

  final Map<String, CancellationToken> _tokens = {};

  /// 取消进行中的运行；未知 id 静默忽略。
  ///
  /// 同时断掉在途连接：压缩产物上传可能是一个几百 MB 的流，只置令牌停不下来。
  void cancel(String runId) {
    _tokens[runId]?.cancel();
    _abortInFlight();
  }

  /// 暂停：动作与取消相同（必须断连），收尾记成 `paused` 而不是 `cancelled`。
  ///
  /// 压缩没有「半个 zip 接着写」这回事：停在一半的产物不会写进快照，续跑时
  /// 重新比对会把它判成待压缩，从头再压一遍。
  void pause(String runId) {
    _tokens[runId]?.pause();
    _abortInFlight();
  }

  void _abortInFlight() {
    final abort = service is RemoteTransferAbort
        ? service as RemoteTransferAbort
        : null;
    abort?.abortTransfers();
  }

  Future<RunRecord> run(
    Task task, {
    String? password,
    String? runId,
    void Function(RunProgress progress)? onRunProgress,
    void Function(RunPhase phase)? onPhase,
    void Function(String artifactName, int files, int bytes)? onArtifactStart,
    void Function(ArchiveProgress progress, String artifactName)?
    onArchiveProgress,
    void Function(String artifactName, bool ok)? onArtifact,
    void Function(String artifactName)? onArtifactDeleted,
  }) async {
    final errors = task.validate();
    if (errors.isNotEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'task.invalid',
        message: errors.join(', '),
      );
    }
    final config = task.compress;
    if (task.mode != TransferMode.compress || config == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.notCompressTask',
        message: 'Task ${task.id} is not a compress task',
      );
    }
    if (task.local.kind != LocalRootKind.path) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.localUnsupported',
        message: '压缩模式要求本地路径根（SAF 仅支持直连模式）',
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
    final aggregator = ProgressAggregator(clock: _clock);
    var record = RunRecord(
      id: id,
      taskId: task.id,
      status: RunStatus.running,
      phase: RunPhase.preflight,
      startedAt: _clock(),
    );

    // 压缩阶段：分母来自计划摘要，分子随 ArchiveProgress 累加。
    var summary = const CompressPlanSummary(
      artifacts: 0,
      files: 0,
      inputBytes: 0,
    );
    var artifactDoneBytes = 0;
    var artifactDoneFiles = 0;
    var currentBytes = 0;
    var currentFiles = 0;
    var currentOutput = '';
    var currentOverall = 0;
    var currentFilesDone = 0;
    var failedArtifacts = 0;

    // 传输阶段：分母是所有已构建 zip 的实际大小（构建完成后才可知）。
    var builtBytes = 0;
    var uploadedCount = 0;
    var uploadedBytes = 0;
    var deletedCount = 0;

    // 持久化串行化：多个回调可能同时触发 update，落库顺序必须与产生顺序一致。
    var flushQueue = Future<void>.value();
    void persist() {
      final snapshot = record;
      flushQueue = flushQueue.then<void>(
        (_) => runs.update(snapshot),
        onError: (Object _) {},
      );
    }

    /// 任务详情用：产物在「开始构建」时是否已存在，决定显示「新增」还是「修改」。
    final artifactAction = <String, RunItemAction>{};
    void recordArtifact(
      String name,
      String outputPath,
      RunItemAction action, {
      RunItemStatus status = RunItemStatus.pending,
      String? errorCode,
    }) {
      artifactAction[name] = action;
      flushQueue = flushQueue.then<void>(
        (_) => runs.recordItem(
          id,
          RunItem(
            relPath: name,
            action: action,
            status: status,
            size: _fileSize(outputPath) ?? 0,
            modified: _modifiedAt(outputPath),
            errorCode: errorCode,
          ),
        ),
        onError: (Object _) {},
      );
    }

    void report() {
      final phase = machine.phase;
      if (phase == RunPhase.compress) {
        final doneBytes = artifactDoneBytes + currentOverall;
        final inner = summary.inputBytes <= 0
            ? 0.0
            : (doneBytes / summary.inputBytes).clamp(0.0, 1.0);
        onRunProgress?.call(
          RunProgress(
            phase: phase,
            totalFiles: summary.files,
            doneFiles: artifactDoneFiles + currentFilesDone,
            failedFiles: failedArtifacts,
            totalBytes: summary.inputBytes,
            doneBytes: doneBytes,
            speed: aggregator.speed,
            completedWeight: 0,
            phaseWeight: compressPhaseWeight,
            phaseFraction: inner,
          ),
        );
        return;
      }
      if (phase == RunPhase.transfer) {
        final inner = summary.artifacts <= 0
            ? 0.0
            : (uploadedCount / summary.artifacts).clamp(0.0, 1.0);
        onRunProgress?.call(
          RunProgress(
            phase: phase,
            totalFiles: summary.artifacts,
            doneFiles: uploadedCount,
            failedFiles: failedArtifacts,
            totalBytes: builtBytes,
            doneBytes: uploadedBytes,
            speed: aggregator.speed,
            smoothSpeed: aggregator.smoothSpeed,
            completedWeight: compressPhaseWeight,
            phaseWeight: transferPhaseWeight,
            phaseFraction: inner,
          ),
        );
        return;
      }
      onRunProgress?.call(
        RunProgress(
          phase: phase,
          totalFiles: summary.files,
          doneFiles: artifactDoneFiles,
          failedFiles: failedArtifacts,
          totalBytes: summary.inputBytes,
          doneBytes: artifactDoneBytes,
          speed: aggregator.speed,
        ),
      );
    }

    void advance(RunPhase phase) {
      switch (phase) {
        case RunPhase.scan:
          if (machine.phase == RunPhase.preflight) machine.preflightOk();
        case RunPhase.plan:
          if (machine.phase == RunPhase.scan) machine.scanOk();
        case RunPhase.compress:
          if (machine.phase == RunPhase.plan) {
            machine.planOk(hasChanges: true, mode: TransferMode.compress);
          }
        case RunPhase.transfer:
          if (machine.phase == RunPhase.compress) machine.compressOk();
        case RunPhase.verify:
        case RunPhase.finalize:
        case RunPhase.preflight:
        case RunPhase.idle:
          break;
      }
    }

    try {
      machine.start();
      await runs.save(record);
      onPhase?.call(RunPhase.preflight);
      AppLogger.instance.info('run', 'compress.start', {
        'runId': id,
        'taskId': task.id,
        'roots': config.roots.where((root) => root.selected).length,
        'output': config.outputPath,
        'level': config.level.name,
        'encrypted': config.hasEncryption,
      });
      token.throwIfCancelled();

      final result = await compress.run(
        task: task,
        config: config,
        service: service,
        remote: cfg,
        remotePath: task.remote.path,
        password: password,
        delete: delete,
        cancel: token,
        onPhase: (phase) {
          advance(phase);
          record = record.copyWith(phase: machine.phase);
          persist();
          AppLogger.instance.info('run', 'phase', {
            'runId': id,
            'taskId': task.id,
            'phase': machine.phase.name,
          });
          onPhase?.call(machine.phase);
          report();
        },
        onPlan: (value) {
          summary = value;
          record = record.copyWith(
            plannedFiles: value.files,
            plannedBytes: value.inputBytes,
            skippedFiles: value.skipped,
          );
          persist();
          AppLogger.instance.info('run', 'compress.plan', {
            'runId': id,
            'taskId': task.id,
            'artifacts': value.artifacts,
            'files': value.files,
            'inputBytes': value.inputBytes,
            'skipped': value.skipped,
          });
          report();
        },
        onArtifactStart: (name, files, bytes, outputPath) {
          currentBytes = bytes;
          currentFiles = files;
          currentOutput = outputPath;
          currentOverall = 0;
          currentFilesDone = 0;
          // 构建前先记一次「新增 / 修改」：构建本身失败时详情里也得有这一行。
          recordArtifact(
            name,
            outputPath,
            File(outputPath).existsSync()
                ? RunItemAction.modify
                : RunItemAction.add,
          );
          onArtifactStart?.call(name, files, bytes);
          report();
        },
        onProgress: (progress, name) {
          final delta = progress.overallBytes - currentOverall;
          if (delta > 0) aggregator.addBytes(delta);
          currentOverall = progress.overallBytes;
          currentFilesDone = progress.filesDone;
          if (progress.phase == ArchivePhase.done) {
            // 构建完成：把该产物的输入字节结算进基数，并记录 zip 实际大小。
            artifactDoneBytes += currentBytes;
            artifactDoneFiles += currentFiles;
            final size = _fileSize(currentOutput);
            if (size != null) builtBytes += size;
            currentOverall = 0;
            currentFilesDone = 0;
          }
          onArchiveProgress?.call(progress, name);
          report();
        },
        onArtifactUploaded: (name, bytes) {
          uploadedCount++;
          uploadedBytes += bytes;
          aggregator.addBytes(bytes);
          record = record.copyWith(doneBytes: uploadedBytes);
          persist();
          report();
        },
        onArtifact: (name, ok) {
          if (!ok) failedArtifacts++;
          // 构建完成后再记一次：此时才拿得到产物的真实大小与时间。
          recordArtifact(
            name,
            currentOutput,
            artifactAction[name] ?? RunItemAction.add,
            status: ok ? RunItemStatus.ok : RunItemStatus.failed,
            errorCode: ok ? null : 'compress.artifactFailed',
          );
          AppLogger.instance.info(
            'run',
            ok ? 'compress.artifact' : 'compress.artifactFailed',
            {
              'runId': id,
              'taskId': task.id,
              'name': name,
              'files': currentFiles,
              'bytes': currentBytes,
            },
          );
          record = record.copyWith(
            doneFiles: artifactDoneFiles,
            doneBytes: uploadedBytes,
            error: ok
                ? record.error
                : AppErrorSummary(
                    code: record.error?.code ?? 'compress.artifactFailed',
                    message: name,
                  ),
          );
          persist();
          onArtifact?.call(name, ok);
          report();
        },
        onArtifactDeleted: (name) {
          deletedCount++;
          flushQueue = flushQueue.then<void>(
            (_) => runs.recordItem(
              id,
              RunItem(
                relPath: name,
                action: RunItemAction.delete,
                status: RunItemStatus.ok,
              ),
            ),
            onError: (Object _) {},
          );
          record = record.copyWith(deletedFiles: deletedCount);
          persist();
          onArtifactDeleted?.call(name);
        },
      );

      // 无产物可做（全部跳过）时计划阶段直接收尾。
      if (machine.phase == RunPhase.plan) {
        machine.planOk(hasChanges: false, mode: TransferMode.compress);
      }
      if (machine.phase == RunPhase.compress) machine.compressOk();
      if (machine.phase == RunPhase.transfer) machine.transferOk();
      if (machine.phase == RunPhase.verify) machine.verifyOk();

      final partial = result.hasFailures || record.error != null;
      machine.finish(partial: partial);
      record = record.copyWith(
        status: machine.status,
        phase: RunPhase.finalize,
        finishedAt: _clock(),
        plannedFiles: summary.files,
        plannedBytes: summary.inputBytes,
        doneFiles: artifactDoneFiles,
        doneBytes: uploadedBytes,
        deletedFiles: deletedCount,
        skippedFiles: summary.skipped,
        error: partial && record.error == null
            ? AppErrorSummary(
                code: 'compress.artifactFailed',
                message: '${result.failed.length} artifact(s) failed',
              )
            : record.error,
      );
      await flushQueue;
      await runs.update(record);
      onPhase?.call(RunPhase.finalize);
      AppLogger.instance.info('run', 'compress.finished', {
        'runId': id,
        'taskId': task.id,
        'status': record.status.name,
        'artifacts': summary.artifacts,
        'failedArtifacts': failedArtifacts,
        'uploaded': uploadedCount,
        'uploadedBytes': uploadedBytes,
        'deleted': deletedCount,
        'error': record.error?.code ?? '',
        'ms': _clock().difference(record.startedAt).inMilliseconds,
      });
      onRunProgress?.call(
        RunProgress(
          phase: RunPhase.finalize,
          totalFiles: summary.files,
          doneFiles: artifactDoneFiles,
          failedFiles: failedArtifacts,
          totalBytes: summary.inputBytes,
          doneBytes: artifactDoneBytes,
          speed: 0,
          completedWeight: 1,
          phaseWeight: 0,
          phaseFraction: 1,
        ),
      );
      return record;
    } on Object catch (error, stack) {
      final appError = error is AppError
          ? error
          : AppError(
              AppErrorCategory.internal,
              code: 'run.failed',
              message: error.toString(),
            );
      AppLogger.instance.exception('run', 'compress.failed', error, stack, {
        'runId': id,
        'taskId': task.id,
        'phase': machine.phase.name,
        'code': appError.code ?? '',
      });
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
      );
      await flushQueue;
      await runs.update(record);
      report();
      rethrow;
    } finally {
      _tokens.remove(id);
    }
  }

  static int? _fileSize(String path) {
    if (path.isEmpty) return null;
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      return file.lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  static DateTime? _modifiedAt(String path) {
    if (path.isEmpty) return null;
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      return file.lastModifiedSync();
    } on FileSystemException {
      return null;
    }
  }
}
