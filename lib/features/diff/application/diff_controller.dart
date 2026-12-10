import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../data/services/target_resolver.dart';
import '../../../data/verify/hash.dart';
import '../../../data/verify/sync_snapshot_store.dart';
import '../../../data/webdav/remote_scanner.dart';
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

  // 与 DirectRunService 走同一条判定链路（快照三态 + 分类 + 摘要 + 收口），
  // 否则预览与实际执行会得出相反结论：WebDAV 上传后 mtime 是服务器时间，
  // 按目标端 mtime 比会把所有文件都算成「已修改」。
  final store = SyncSnapshotStore(
    service: service,
    remote: cfg,
    remoteRoot: task.remote.path,
  );
  final targetEntries = task.direction.isRemoteToLocal
      ? local.entries
      : remoteScan.entries;
  final snapshot = await store.loadOrColdStart(
    targetHasPayload: targetEntries.values.any((entry) => !entry.isDirectory),
    remotePath: task.remote.path,
  );
  token.throwIfCancelled();

  const planner = SyncPlanner();
  final classification = planner.classify(
    local: local.entries,
    remote: remoteScan.entries,
    snapshot: snapshot.files,
    direction: task.direction,
  );

  var digests = const <String, String>{};
  if (classification.pending.isNotEmpty) {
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
    );
  }
  token.throwIfCancelled();

  final plan = planner.plan(
    classification: classification,
    digests: digests,
    local: local.entries,
    remote: remoteScan.entries,
    direction: task.direction,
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

/// 本地相对路径 → 本机绝对路径。
String _localPathFor(String root, String relPath) {
  if (root.trim().isEmpty) return relPath;
  return '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
}
