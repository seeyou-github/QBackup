import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/app_info.dart';
import '../../core/app_paths.dart';
import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/backup/bundle.dart';
import '../../domain/backup/snapshot_backup.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/models/task.dart';
import '../../domain/rules/rule_codec.dart';
import '../local/compress_task_snapshot_store.dart';
import '../repos/exclude_repository.dart';
import '../repos/remote_repository.dart';
import '../repos/settings_repository.dart';
import '../repos/task_repository.dart';
import '../repos/window_size_repository.dart';
import '../verify/sync_snapshot.dart';

/// 还原结果：写入了多少条，以及哪些远端设备缺口令需要重新输入。
class RestoreResult {
  const RestoreResult({
    this.tasks = 0,
    this.remotes = 0,
    this.excludeRules = 0,
    this.settings = 0,
    this.snapshots = 0,
    this.syncSnapshots = 0,
    this.remotesMissingCredentials = const [],
  });

  final int tasks;
  final int remotes;
  final int excludeRules;
  final int settings;

  /// 覆盖了多少个压缩任务快照。
  final int snapshots;

  /// 覆盖了多少个同步任务快照（按「版本 + 最后同步时间」新覆盖旧）。
  final int syncSnapshots;

  /// 包里没带口令密文的 WebDAV 设备：还原后要用户补填。
  ///
  /// 口令是密封后随包走的（`qb1:` 前缀），所以正常情况这里是空的；只有
  /// 「远端本来就还没设口令」或「包被手工裁剪过」才会出现在这里。
  final List<String> remotesMissingCredentials;
}

/// 应用配置的备份/还原（设计文档 §6.10）：从各仓储汇总成 [BackupBundle]。
///
/// 配置现在是 `config/*.json` 文件，没有数据库事务可用；[restore] 用
/// 「先留一份当前配置，失败时写回」来保证「还原失败，现有数据不变」。
class BackupService {
  BackupService({
    required this.tasks,
    required this.remotes,
    required this.excludes,
    required this.settings,
    this.windowSize,
    this.snapshotStore,
    this.appVersion = AppInfo.version,
    this.platform,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final TaskRepository tasks;
  final RemoteRepository remotes;
  final ExcludeRepository excludes;
  final SettingsRepository settings;

  /// `settings.json` 顶层 `window` 段；为空时包里不含窗口尺寸（CLI 等场合）。
  final WindowSizeRepository? windowSize;

  /// 压缩任务快照库。为空时包里不含快照域（CLI、纯配置测试用）。
  final Future<CompressTaskSnapshotStore> Function()? snapshotStore;

  final String appVersion;

  /// `android` / `windows`；为空时按当前运行平台推断。
  final String? platform;
  final DateTime Function() _clock;

  static const allScopes = {
    BackupScope.settings,
    BackupScope.remotes,
    BackupScope.tasks,
    BackupScope.excludes,
    BackupScope.compressSnapshot,
    BackupScope.syncSnapshot,
  };

  /// 内部簿记键：不进备份包，也不参与内容摘要。
  ///
  /// `backup.state.*` 存的是自动备份自己的「上次上传时间 + 摘要」，如果把它
  /// 算进摘要，每次上传都会让摘要变化，从而无限自我触发。
  /// `remote.lastSeen.*` 是运行期健康标记，同样只属于本机。
  static const internalSettingPrefixes = ['backup.state.', 'remote.lastSeen.'];

  static bool isBackedUpSetting(String key) =>
      !internalSettingPrefixes.any(key.startsWith);

  /// 汇总当前配置。
  Future<BackupBundle> collect({Set<BackupScope> scope = allScopes}) async {
    final includeSettings = scope.contains(BackupScope.settings);
    final includeTasks = scope.contains(BackupScope.tasks);
    final includeRemotes = scope.contains(BackupScope.remotes);
    final includeSnapshots = scope.contains(BackupScope.compressSnapshot);
    final remoteList = includeRemotes
        ? await remotes.list()
        : const <RemoteConfig>[];
    final taskList = includeTasks ? await tasks.list() : const <Task>[];
    return BackupBundle(
      manifest: BackupManifest(
        schemaVersion: BackupBundle.currentSchemaVersion,
        appVersion: appVersion,
        platform: platform ?? currentPlatform,
        exportedAt: _clock().toUtc(),
        scope: scope,
        // 远端口令以密文随包走（见 local_field_codec），这里如实标记。
        includesCredentials: remoteList.any(
          (remote) => remote.webdav?.password.isNotEmpty ?? false,
        ),
      ),
      settings: includeSettings
          ? {
              for (final entry in (await settings.readAll()).entries)
                if (isBackedUpSetting(entry.key)) entry.key: entry.value,
            }
          : const {},
      // 窗口尺寸属于设置域：一键导出与 WebDAV 备份都走 collect，这里带上后
      // 两种备份包都会包含它。
      window: includeSettings ? await windowSize?.load() : null,
      remotes: remoteList,
      tasks: taskList,
      excludes: scope.contains(BackupScope.excludes)
          ? await excludes.load()
          : const ExcludeRuleSet(),
      snapshots: includeSnapshots ? await _snapshots(taskList) : const [],
      syncSnapshots: scope.contains(BackupScope.syncSnapshot)
          ? await _collectSyncSnapshots()
          : const {},
    );
  }

  /// 收集 `config/Sync/*.json`（不含运行期的 `.journal`）。
  ///
  /// 同步快照不与任务绑定，所以不按 taskId 过滤：任务删了也要带着走，
  /// 否则换个任务指回同一目标就得全量重传。
  Future<Map<String, List<int>>> _collectSyncSnapshots() async {
    final dir = await AppPaths.syncSnapshots();
    final result = <String, List<int>>{};
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.endsWith('.json')) continue;
      try {
        result[name] = await entity.readAsBytes();
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'backup',
          'syncSnapshot.readFailed',
          error,
          stack,
          {'name': name},
        );
        // 读不出来就整包失败：宁可这次不备份，也不能产出少一段数据的包。
        throw const AppError(
          AppErrorCategory.config,
          code: 'backup.syncSnapshot.failed',
        );
      }
    }
    return result;
  }

  /// 读出「能绑定到任务」的压缩快照。
  ///
  /// 快照不能单独存在：只导出 [tasks] 里确实存在的 taskId，其余（任务已删、
  /// 快照残留）一律不带进包。
  ///
  /// 读失败直接抛错：宁可这次备份/还原失败，也不能产出「快照为空」的包——
  /// 那样包里就少了一整段数据，用户会以为已经备份好了。
  Future<List<SnapshotBackup>> _snapshots(List<Task> tasks) async {
    final open = snapshotStore;
    if (open == null || tasks.isEmpty) return const [];
    try {
      final all = await (await open()).loadAll();
      final byId = {for (final task in tasks) task.id: task};
      return [
        for (final entry in all.entries)
          if (byId[entry.key] != null)
            SnapshotBackup(
              taskId: entry.key,
              taskName: byId[entry.key]!.name,
              updatedAt: entry.value.updatedAt,
              snapshot: entry.value.snapshot,
            ),
      ];
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'backup',
        'snapshot.readFailed',
        error,
        stack,
      );
      throw const AppError(
        AppErrorCategory.config,
        code: 'backup.snapshot.failed',
      );
    }
  }

  /// 还原前快照：与 `collect(allScopes)` 等价，单独命名以表达用途。
  Future<BackupBundle> preSnapshot() => collect();

  /// 还原：只处理包里声明过的域，未声明的域保持现状。
  ///
  /// 语义按域分开（详见 [_apply]）：**任务 / 远端 / 排除规则合并**（本地多出来
  /// 的保留），**设置覆盖**（包里没有的键删掉），压缩快照逐个任务比较时间、
  /// 包里的更新才覆盖。任何一步抛错都会把现有配置按「覆盖」方式写回去——
  /// 调用方据此提示「现有数据未变」。
  Future<RestoreResult> restore(BackupBundle bundle) async {
    final before = await collect();
    try {
      return await _apply(bundle);
    } on Object catch (error, stack) {
      AppLogger.instance.exception('backup', 'restore.failed', error, stack);
      try {
        // 回滚必须覆盖式：合并写法只会往里加，撤不掉这次新写入的任务/远端。
        await _apply(before, merge: false);
      } on Object catch (rollbackError, rollbackStack) {
        // 回滚也失败只能记日志：此时配置可能是半新半旧的，界面会重新读一遍。
        AppLogger.instance.exception(
          'backup',
          'restore.rollbackFailed',
          rollbackError,
          rollbackStack,
        );
      }
      rethrow;
    }
  }

  /// 写入配置。
  ///
  /// 合并口径按域分开，别指望「全合并」：
  /// - **任务 / 远端 / 排除规则：合并**。包里有的并进来（同 id 覆盖），本地多
  ///   出来的保留——换机还原不该把本机新加的任务抹掉；
  /// - **设置：覆盖**。设置是一份完整偏好，半新半旧没有意义：包里没有的键会被
  ///   删掉，包里的值原样写回（内部簿记键除外）；
  /// - **压缩快照：按任务合并**，同一个任务只接受包里更新的那份。
  ///
  /// [merge] 为假（失败回滚）时一律按「覆盖」写回，把这次新增的条目一并清掉。
  Future<RestoreResult> _apply(BackupBundle bundle, {bool merge = true}) async {
    final scope = bundle.manifest.scope;
    var taskCount = 0;
    var remoteCount = 0;
    var ruleCount = 0;
    var settingCount = 0;
    var snapshotCount = 0;
    var syncSnapshotCount = 0;

    if (scope.contains(BackupScope.remotes)) {
      if (!merge) {
        final keep = {for (final remote in bundle.remotes) remote.id};
        for (final existing in await remotes.list()) {
          if (!keep.contains(existing.id)) await remotes.delete(existing.id);
        }
      }
      for (final remote in bundle.remotes) {
        await remotes.save(remote);
      }
      remoteCount = bundle.remotes.length;
    }

    if (scope.contains(BackupScope.tasks)) {
      if (!merge) {
        final keep = {for (final task in bundle.tasks) task.id};
        for (final existing in await tasks.list()) {
          if (!keep.contains(existing.id)) await tasks.delete(existing.id);
        }
      }
      for (final task in bundle.tasks) {
        final found = await tasks.findById(task.id);
        if (found == null) {
          await tasks.insert(task);
        } else {
          await tasks.update(task);
        }
      }
      taskCount = bundle.tasks.length;
    }

    if (scope.contains(BackupScope.excludes)) {
      if (merge) {
        // 合并：本地规则一条不丢，包里的并进来；重复的由 Set 去掉。
        final current = await excludes.load();
        final merged = ExcludeRuleSet(
          dirs: {...current.dirs, ...bundle.excludes.dirs}.toList(),
          files: {...current.files, ...bundle.excludes.files}.toList(),
        );
        await excludes.replaceAll(merged);
      } else {
        await excludes.replaceAll(bundle.excludes);
      }
      // 计数口径与任务/远端一致：都报「包里带来了几条」，不是合并后的总数。
      ruleCount = bundle.excludes.dirs.length + bundle.excludes.files.length;
    }

    if (scope.contains(BackupScope.compressSnapshot)) {
      final open = snapshotStore;
      if (open != null) {
        final store = await open();
        // 快照必须挂在真实任务上：任务域已在上面合并过，这里再兜一次底。
        final taskIds = {for (final task in await tasks.list()) task.id};
        final local = await store.loadAll();
        if (!merge) {
          final keep = {for (final item in bundle.snapshots) item.taskId};
          for (final taskId in local.keys) {
            if (!keep.contains(taskId)) await store.delete(taskId);
          }
        }
        var applied = 0;
        for (final item in bundle.snapshots) {
          if (!taskIds.contains(item.taskId)) continue;
          final existing = local[item.taskId];
          // 同一个任务：包里的快照更旧（或一样旧）说明本地压过更新的，不覆盖。
          if (merge &&
              existing != null &&
              !item.updatedAt.isAfter(existing.updatedAt)) {
            continue;
          }
          await store.restore(
            item.taskId,
            item.snapshot,
            updatedAt: item.updatedAt,
          );
          applied++;
        }
        snapshotCount = applied;
      }
    }

    if (scope.contains(BackupScope.syncSnapshot)) {
      syncSnapshotCount = await _applySyncSnapshots(
        bundle.syncSnapshots,
        merge: merge,
      );
    }

    if (scope.contains(BackupScope.settings)) {
      final current = await settings.readAll();
      for (final key in current.keys) {
        // 内部簿记键不随还原删除：它们描述的是本机状态，不是用户配置。
        if (!isBackedUpSetting(key)) continue;
        if (!bundle.settings.containsKey(key)) await settings.remove(key);
      }
      for (final entry in bundle.settings.entries) {
        if (!isBackedUpSetting(entry.key)) continue;
        await settings.setString(entry.key, entry.value);
      }
      settingCount = bundle.settings.length;

      // 窗口尺寸跟随设置域。旧包 / Android 包没有这个文件：合并还原时保留
      // 本机尺寸；失败回滚（merge=false）则把这次新写的那段删掉。
      final size = bundle.window;
      if (size != null) {
        await windowSize?.save(size);
      } else if (!merge) {
        await windowSize?.clear();
      }
    }

    return RestoreResult(
      tasks: taskCount,
      remotes: remoteCount,
      excludeRules: ruleCount,
      settings: settingCount,
      snapshots: snapshotCount,
      syncSnapshots: syncSnapshotCount,
      remotesMissingCredentials: await _missingCredentials(bundle),
    );
  }

  /// 还原同步快照：同名文件只有「版本更高 / 版本相同且最后同步时间更新」才覆盖。
  ///
  /// 同名但 `target` 对不上（不同远端恰好同名）时不覆盖，避免把别人的账本当
  /// 自己的基准。回滚（`merge=false`）时按覆盖写回，保证「还原失败现有数据不变」。
  Future<int> _applySyncSnapshots(
    Map<String, List<int>> incoming, {
    required bool merge,
  }) async {
    if (incoming.isEmpty) return 0;
    final dir = await AppPaths.syncSnapshots();
    await dir.create(recursive: true);
    var applied = 0;
    for (final entry in incoming.entries) {
      final target = File(p.join(dir.path, entry.key));
      final writes = !merge || !await target.exists()
          ? true
          : _incomingIsNewer(entry.value, await target.readAsBytes());
      if (!writes) continue;
      await _writeSyncSnapshot(target, entry.value);
      applied++;
    }
    return applied;
  }

  bool _incomingIsNewer(List<int> incomingBytes, List<int> localBytes) {
    final incoming = _decodeSyncSnapshot(incomingBytes);
    final local = _decodeSyncSnapshot(localBytes);
    if (incoming == null) return false;
    if (local == null) return true;
    final incomingTarget = incoming.target;
    final localTarget = local.target;
    if (incomingTarget != null &&
        localTarget != null &&
        !incomingTarget.matches(localTarget)) {
      // 同名但目标不同：不是同一份账本，不覆盖。
      return false;
    }
    if (incoming.version != local.version) {
      return incoming.version > local.version;
    }
    return incoming.generatedAt.isAfter(local.generatedAt);
  }

  SyncSnapshot? _decodeSyncSnapshot(List<int> bytes) {
    try {
      return SyncSnapshot.decodeJson(bytes);
    } on FormatException {
      return null;
    }
  }

  Future<void> _writeSyncSnapshot(File target, List<int> bytes) async {
    await target.parent.create(recursive: true);
    // 旧 journal 属于被替换掉的那份快照，必须先删掉再换 JSON：留在旁边时
    // 下次 load 会把它回放到刚还原的新账本上（基准变了，回放不再幂等，
    // 会把还原结果污染掉）。顺序反过来或删失败吞掉都会留下这个窗口。
    final journal = File('${target.path}.journal');
    if (await journal.exists()) {
      try {
        await journal.delete();
      } on FileSystemException catch (error) {
        throw AppError(
          AppErrorCategory.config,
          code: 'backup.syncSnapshot.failed',
          message: '${error.message}: ${journal.path}',
        );
      }
    }
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }

  /// 包里哪些 WebDAV 远端没有口令（配置里没密文），还原后需要用户补填。
  Future<List<String>> _missingCredentials(BackupBundle bundle) async {
    final missing = <String>[];
    for (final remote in bundle.remotes) {
      // 局域网与本机文件夹目标不需要 WebDAV 口令。
      if (remote.kind != RemoteKind.webdav) continue;
      final webdav = remote.webdav;
      if (webdav == null || webdav.passwordSealed.isEmpty) {
        missing.add(remote.id);
      }
    }
    return missing;
  }
}

/// 当前运行平台名，与备份包 `platform` 字段同一取值域。
String get currentPlatform {
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isIOS) return 'ios';
  return 'unknown';
}
