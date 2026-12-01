import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../data/webdav/remote_scanner.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/run/cancellation.dart';
import '../../../domain/scanning/local_scanner.dart';

/// 差异页一次扫描的结果；页面刷新即重新计算。
class DiffSnapshot {
  const DiffSnapshot({
    required this.plan,
    required this.sizes,
    required this.excludedFiles,
    required this.direction,
  });

  final DiffPlan plan;

  /// 相对路径 → 字节数；用于列表行展示。
  final Map<String, int> sizes;

  final int excludedFiles;
  final SyncDirection direction;

  bool get upToDate => plan.statuses.isEmpty;
}

final diffProvider = FutureProvider.autoDispose.family<DiffSnapshot, Task>((
  ref,
  task,
) async {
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
      message: 'Diff preview is direct-mode only for now',
    );
  }
  if (task.local.kind != LocalRootKind.path) {
    throw AppError(
      AppErrorCategory.config,
      code: 'run.localUnsupported',
      message: 'SAF roots are not supported yet',
    );
  }
  final remote = task.remote;
  if (remote is! WebDavTarget) {
    throw AppError(
      AppErrorCategory.config,
      code: 'run.remoteUnsupported',
      message: 'Only WebDAV remotes are supported',
    );
  }
  final cfg = await ref
      .watch(remoteRepositoryProvider)
      .findById(remote.remoteId);
  if (cfg == null || cfg.kind != RemoteKind.webdav || cfg.webdav == null) {
    throw AppError(
      AppErrorCategory.config,
      code: 'remote.notFound',
      message: 'WebDAV remote ${remote.remoteId} not found',
    );
  }

  final token = CancellationToken();
  ref.onDispose(token.cancel);
  final service = ref.watch(remoteServiceProvider);
  final globalRules = await ref.watch(globalExcludesProvider.future);
  final excludes = ExcludeRuleEngine(
    global: globalRules,
    task: task.compress?.exclude,
  );

  final local = await const LocalScanner().scan(
    task.local.path,
    excludes: excludes,
    isCancelled: () => token.isCancelled,
  );
  final remoteScan = await RemoteScanner(
    list: (path) => service.list(cfg, path),
    excludes: excludes,
  ).scan(remote.path, isCancelled: () => token.isCancelled);

  final plan = const DiffPlanner().plan(
    local: local.entries,
    remote: remoteScan.entries,
    direction: task.direction,
    modifyWindow: task.modifyWindow,
    maxDelete: task.maxDelete,
  );

  final sizes = <String, int>{
    for (final entry in remoteScan.entries.values)
      if (!entry.isDirectory) entry.path: entry.size,
    for (final entry in local.entries.values)
      if (!entry.isDirectory) entry.path: entry.size,
  };
  return DiffSnapshot(
    plan: plan,
    sizes: sizes,
    excludedFiles: local.excludedFiles + remoteScan.excludedFiles,
    direction: task.direction,
  );
}, retry: noAutoRetry);
