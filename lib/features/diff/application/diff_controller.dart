import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/services/target_resolver.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../data/verify/manifest.dart';
import '../../../data/verify/manifest_store.dart';
import '../../../data/webdav/remote_scanner.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/run/cancellation.dart';
import '../../../domain/scanning/local_scanner.dart';
import '../../../domain/services/remote_service.dart';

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
  final resolved = await resolveTargetConfig(
    ref.watch(remoteRepositoryProvider),
    task.remote,
  );
  if (resolved == null || !isUsableTargetConfig(resolved)) {
    throw AppError(
      AppErrorCategory.config,
      code: 'remote.notFound',
      message: 'Remote target ${task.remote.path} is not configured',
    );
  }
  final cfg = resolved;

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
  ).scan(task.remote.path, isCancelled: () => token.isCancelled);

  // 与 DirectRunService 用同一份基准（上次运行写下的清单），否则预览与
  // 实际执行会得出相反结论：WebDAV 上传后 mtime 是服务器时间，按目标端
  // mtime 比会把所有文件都算成「已修改」。
  final plan = const DiffPlanner().plan(
    local: local.entries,
    remote: remoteScan.entries,
    direction: task.direction,
    modifyWindow: task.modifyWindow,
    maxDelete: task.maxDelete,
    lastUploaded: await _baseline(
      service: service,
      cfg: cfg,
      remoteRoot: task.remote.path,
      taskId: task.id,
    ),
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

/// 读上次运行的清单作为增量基准。预览页只是「看看」，
/// 清单读不出来就退回比较目标端条目，不该整页报错。
Future<Map<String, FsEntry>> _baseline({
  required RemoteService service,
  required RemoteConfig cfg,
  required String remoteRoot,
  required String taskId,
}) async {
  try {
    final store = ManifestStore(
      service: service,
      remote: cfg,
      remoteRoot: remoteRoot,
    );
    return manifestBaseline(await store.load(taskId));
  } on Object catch (error) {
    AppLogger.instance.debug('diff', 'baseline.unavailable', {
      'taskId': taskId,
      'error': error is AppError ? (error.code ?? '') : error.runtimeType,
    });
    return const {};
  }
}
