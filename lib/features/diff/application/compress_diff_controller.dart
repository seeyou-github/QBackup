import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/compress_planner.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/run/cancellation.dart';
import '../../../domain/run/compress_run.dart';
import '../../../domain/scanning/local_scanner.dart';
import '../compress_diff.dart';

/// 压缩模式差异预览：扫描本地 + 读上次清单 + 探测远端产物，跑一遍计划器。
///
/// 与运行期共用 [CompressPlanner] 与 [resolveArtifactPresence]，
/// 因此预览结论与执行结论一致（判定逻辑不重复实现）。
final compressDiffProvider = FutureProvider.autoDispose
    .family<CompressDiff, Task>((ref, task) async {
      final config = task.compress;
      if (task.mode != TransferMode.compress || config == null) {
        throw AppError(
          AppErrorCategory.config,
          code: 'diff.notCompressTask',
          message: 'Task ${task.id} is not a compress task',
        );
      }
      final errors = config.validate();
      if (errors.isNotEmpty) {
        throw AppError(
          AppErrorCategory.config,
          code: 'compress.invalid',
          message: errors.join(', '),
        );
      }
      if (task.local.kind != LocalRootKind.path) {
        throw AppError(
          AppErrorCategory.config,
          code: 'run.localUnsupported',
          message: '压缩模式要求本地路径根（SAF 仅支持直连模式）',
        );
      }
      final target = task.remote;
      if (target is! WebDavTarget) {
        throw AppError(
          AppErrorCategory.config,
          code: 'run.remoteUnsupported',
          message: 'Only WebDAV remotes are supported',
        );
      }
      final remote = await ref
          .watch(remoteRepositoryProvider)
          .findById(target.remoteId);
      if (remote == null ||
          remote.kind != RemoteKind.webdav ||
          remote.webdav == null) {
        throw AppError(
          AppErrorCategory.config,
          code: 'remote.notFound',
          message: 'WebDAV remote ${target.remoteId} not found',
        );
      }

      final token = CancellationToken();
      ref.onDispose(token.cancel);

      final globalRules = await ref.watch(globalExcludesProvider.future);
      final excludes = ExcludeRuleEngine(
        global: globalRules,
        task: config.exclude,
      );
      final scanned = await const LocalScanner().scan(
        task.local.path,
        excludes: excludes,
        isCancelled: () => token.isCancelled,
      );

      final store = await ref.watch(compressSnapshotStoreProvider.future);
      final previous = await store.load(task.id);

      final presence = await resolveArtifactPresence(
        service: ref.watch(remoteServiceProvider),
        remote: remote,
        remotePath: target.path,
        config: config,
        previous: previous,
      );

      final plan = const CompressPlanner().plan(
        config: config,
        local: scanned.entries,
        localRootPath: task.local.path,
        previous: previous,
        presence: presence,
      );
      return CompressDiff.fromPlan(plan, excludedFiles: scanned.excludedFiles);
    }, retry: noAutoRetry);
