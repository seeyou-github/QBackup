import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../data/services/target_resolver.dart';
import '../../../data/verify/hash.dart';
import '../../../data/verify/local_sync_snapshot_store.dart';
import '../../../data/verify/sync_snapshot.dart';
import '../../../data/webdav/remote_scanner.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/sync_trash.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/rules/path_utils.dart';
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
  // 局域网目标：差异预览同样先寻找+配对，没开接收端/配对码错时直接给出明确提示。
  final preflight = service is RemotePreflight
      ? service as RemotePreflight
      : null;
  if (preflight != null) {
    await preflight.prepare(cfg);
    token.throwIfCancelled();
  }
  final globalRules = await ref.watch(globalExcludesProvider.future);
  final excludes = ExcludeRuleEngine(
    global: globalRules,
    task: task.compress?.exclude,
    // 与真正跑任务时保持一致：`.Delete` 恒定排除，否则预览会把垃圾箱里的
    // 文件列成「将被删除」，跟实际执行结论对不上。
    builtinDirs: const [SyncTrash.dirName],
  );

  final local = await const LocalScanner().scan(
    task.local.path,
    excludes: excludes,
    isCancelled: () => token.isCancelled,
  );

  // 与 DirectRunService 走同一条判定链路（快照三态 + 分类 + 摘要 + 收口），
  // 否则预览与实际执行会得出相反结论：WebDAV 上传后 mtime 是服务器时间，
  // 按目标端 mtime 比会把所有文件都算成「已修改」。
  final store = await LocalSyncSnapshotStore.forTarget(
    config: cfg,
    targetPath: task.remote.path,
    service: service,
  );
  SyncSnapshot? loaded;
  try {
    loaded = await store.load();
  } on AppError catch (error) {
    if (error.code != 'snapshot.notFound') rethrow;
  }
  const planner = SyncPlanner();

  // 本地没有变化就不必拉远端列表：直接返回「全部未变」。下载方向的源在远端，
  // 不能走这条快路径（不拉列表就无法知道远端有没有更新）。
  // 局域网目标同样不走快路径：接收端文件可能被删除/改动，必须每次拉列表核对。
  if (loaded != null &&
      !task.direction.isRemoteToLocal &&
      cfg.kind != RemoteKind.lan &&
      localMatchesSnapshot(local: local.entries, snapshot: loaded.files)) {
    final files = local.entries.values
        .where((entry) => !entry.isDirectory)
        .length;
    final plan = planner.plan(
      classification: SyncClassification(
        decided: const [],
        pending: const [],
        unchanged: files,
        extras: 0,
        statuses: const {},
      ),
      digests: const {},
      local: local.entries,
      remote: const {},
      direction: task.direction,
      maxDelete: task.maxDelete,
    );
    return DiffSnapshot(
      plan: plan,
      sizes: {
        for (final entry in local.entries.values)
          if (!entry.isDirectory) entry.path: entry.size,
      },
      excludedFiles: local.excludedFiles,
      direction: task.direction,
    );
  }

  final remoteScan = await RemoteScanner(
    list: (path) => service.list(cfg, path),
    excludes: excludes,
  ).scan(task.remote.path, isCancelled: () => token.isCancelled);
  final targetEntries = task.direction.isRemoteToLocal
      ? local.entries
      : remoteScan.entries;
  final snapshot =
      loaded ??
      await store.loadOrColdStart(
        targetHasPayload: targetEntries.values.any(
          (entry) => !entry.isDirectory,
        ),
        remotePath: task.remote.path,
      );
  token.throwIfCancelled();

  final classification = planner.classify(
    local: local.entries,
    remote: remoteScan.entries,
    snapshot: snapshot.files,
    direction: task.direction,
  );

  var digests = const <String, String>{};
  // 摘要只能从「本机读得到的源文件」算：上传方向的源是本地文件；下载方向的源
  // 在远端，读本地目标文件拿到的是上一轮的内容，拿它冒充源端摘要会把远端的
  // 更新静默判成「仅时间戳变化」。所以下载方向不算摘要，待校验候选按「已修改」
  // 处理——预览与实际执行必须得出同一个结论。
  if (classification.pending.isNotEmpty && !task.direction.isRemoteToLocal) {
    digests = await DigestBatch().run([
      for (final candidate in classification.pending)
        DigestJob(
          id: candidate.path,
          path: _localPathFor(task.local.path, candidate.path),
          size: candidate.size,
        ),
    ], isCancelled: () => token.isCancelled);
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

/// `snapshot.missing` 的出路：把**目标端**除 `.qbackup/` 外的内容清空，让下一次
/// 判定回到冷启动。
///
/// 只清目标端：上传方向清远端，下载方向清本地。远端在下载方向是源端，
/// 绝不能被这条路径删掉——那等于把要同步的数据源删了。
Future<void> clearSnapshotMissingTarget(WidgetRef ref, Task task) async {
  final resolved = await resolveTargetConfig(
    ref.read(remoteRepositoryProvider),
    task.remote,
  );
  if (resolved == null || !isUsableTargetConfig(resolved)) {
    throw AppError(
      AppErrorCategory.config,
      code: 'remote.notFound',
      message: task.remote.path,
    );
  }
  if (task.direction.isRemoteToLocal) {
    await _clearLocalRoot(task.local.path);
    return;
  }
  await _clearRemoteRoot(
    ref.read(remoteServiceProvider),
    resolved,
    task.remote.path,
  );
}

/// `snapshot.missing` 的另一条出路：把目标端现有内容**接管**为基准。
///
/// 只扫**源端**（上传方向扫本地、下载方向扫远端）生成 size + mtime 条目，
/// 不传不删；随后差异页会把「目标端多出来的文件」算成待删除，用户先预览再执行。
///
/// 接管条目没有 md5（`adopted`），所以只有「大小与时间完全一致」才会被跳过；
/// 时间变过的文件仍会重算摘要并重传一次——宁可多传，不可漏传。
Future<void> adoptTargetAsSnapshot(WidgetRef ref, Task task) async {
  final resolved = await resolveTargetConfig(
    ref.read(remoteRepositoryProvider),
    task.remote,
  );
  if (resolved == null || !isUsableTargetConfig(resolved)) {
    throw AppError(
      AppErrorCategory.config,
      code: 'remote.notFound',
      message: task.remote.path,
    );
  }
  final service = ref.read(remoteServiceProvider);
  final globalRules = await ref.read(globalExcludesProvider.future);
  final excludes = ExcludeRuleEngine(
    global: globalRules,
    task: task.compress?.exclude,
    builtinDirs: const [SyncTrash.dirName],
  );

  final Map<String, FsEntry> source;
  if (task.direction.isRemoteToLocal) {
    final scan = await RemoteScanner(
      list: (path) => service.list(resolved, path),
      excludes: excludes,
    ).scan(task.remote.path);
    source = {
      for (final entry in scan.entries.entries)
        if (!entry.value.isDirectory) entry.key: entry.value.toFsEntry(),
    };
  } else {
    final scan = await const LocalScanner().scan(
      task.local.path,
      excludes: excludes,
    );
    source = {
      for (final entry in scan.entries.entries)
        if (!entry.value.isDirectory) entry.key: entry.value,
    };
    // 本地扫出空表、远端却还有文件：多半是本地目录没权限或选错了目录。
    // 此时落一份空快照，下一次同步会把远端文件当成「多余」删掉，所以直接拦下。
    if (source.isEmpty) {
      final remoteScan = await RemoteScanner(
        list: (path) => service.list(resolved, path),
        excludes: excludes,
      ).scan(task.remote.path);
      final remoteHasFiles = remoteScan.entries.values.any(
        (entry) => !entry.isDirectory,
      );
      if (remoteHasFiles) {
        throw const AppError(
          AppErrorCategory.integrity,
          code: 'snapshot.adoptLocalEmpty',
        );
      }
    }
  }

  final snapshot = SyncSnapshot(
    generatedAt: DateTime.now().toUtc(),
    files: {
      for (final entry in source.entries)
        entry.key: SyncEntry(
          size: entry.value.size,
          mtime: entry.value.modified?.toUtc().toIso8601String(),
          adopted: true,
        ),
    },
  );
  final store = await LocalSyncSnapshotStore.forTarget(
    config: resolved,
    targetPath: task.remote.path,
    service: service,
  );
  await store.save(snapshot);
}

/// 删掉远端根目录下的顶层条目。WebDAV 的 DELETE 打在 collection 上就是递归
/// 删除，目录只删一次就够；`.qbackup/` 已被扫描器整目录排除，不会被删。
Future<void> _clearRemoteRoot(
  RemoteService service,
  RemoteConfig cfg,
  String root,
) async {
  if (service is! RemoteFileRemover) {
    throw AppError(
      AppErrorCategory.config,
      code: 'run.deleteUnsupported',
      message: root,
    );
  }
  // `is!` + throw 不做类型提升，必须显式转换；否则这里仍被当成 RemoteService。
  final remover = service as RemoteFileRemover;
  final scan = await RemoteScanner(list: (path) => service.list(cfg, path))
      .scan(root);
  final tops = <String>{};
  for (final path in scan.entries.keys) {
    final segments = PathUtils.segments(path);
    if (segments.isEmpty) continue;
    tops.add(segments.first);
  }
  for (final top in tops) {
    await remover.delete(cfg, PathUtils.join(root, top));
  }
}

/// 删掉本地根目录下的全部子项（保留根目录本身与 `.qbackup/`）。
Future<void> _clearLocalRoot(String root) async {
  final dir = Directory(root);
  if (!await dir.exists()) return;
  await for (final entity in dir.list()) {
    if (_basename(entity.path) == '.qbackup') continue;
    if (entity is Directory) {
      await entity.delete(recursive: true);
    } else if (entity is File) {
      await entity.delete();
    } else if (entity is Link) {
      await entity.delete();
    }
  }
}

String _basename(String path) {
  final unified = path.replaceAll('\\', '/');
  final index = unified.lastIndexOf('/');
  return index < 0 ? unified : unified.substring(index + 1);
}
