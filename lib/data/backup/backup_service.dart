import 'dart:io' show Platform;

import '../../core/app_info.dart';
import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/backup/bundle.dart';
import '../../domain/models/compress_task_snapshot.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/rules/rule_codec.dart';
import '../local/compress_task_snapshot_store.dart';
import '../repos/exclude_repository.dart';
import '../repos/remote_repository.dart';
import '../repos/settings_repository.dart';
import '../repos/task_repository.dart';

/// 还原结果：写入了多少条，以及哪些远端设备缺口令需要重新输入。
class RestoreResult {
  const RestoreResult({
    this.tasks = 0,
    this.remotes = 0,
    this.excludeRules = 0,
    this.settings = 0,
    this.snapshots = 0,
    this.remotesMissingCredentials = const [],
  });

  final int tasks;
  final int remotes;
  final int excludeRules;
  final int settings;

  /// 覆盖了多少个压缩任务快照。
  final int snapshots;

  /// 包里不含口令（设计上永远不含），这些设备的凭据要用户重新填。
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
    this.snapshotStore,
    this.appVersion = AppInfo.version,
    this.platform,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final TaskRepository tasks;
  final RemoteRepository remotes;
  final ExcludeRepository excludes;
  final SettingsRepository settings;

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
    final includeTasks = scope.contains(BackupScope.tasks);
    final includeRemotes = scope.contains(BackupScope.remotes);
    final includeSnapshots = scope.contains(BackupScope.compressSnapshot);
    final remoteList = includeRemotes
        ? await remotes.list()
        : const <RemoteConfig>[];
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
      settings: scope.contains(BackupScope.settings)
          ? {
              for (final entry in (await settings.readAll()).entries)
                if (isBackedUpSetting(entry.key)) entry.key: entry.value,
            }
          : const {},
      remotes: remoteList,
      tasks: includeTasks ? await tasks.list() : const [],
      excludes: scope.contains(BackupScope.excludes)
          ? await excludes.load()
          : const ExcludeRuleSet(),
      snapshots: includeSnapshots ? await _snapshots() : const {},
    );
  }

  /// 读出全部压缩任务快照。
  ///
  /// 读失败直接抛错：宁可这次备份/还原失败，也不能产出「快照为空」的包——
  /// 拿那样一份包还原会把本地快照清掉，所有压缩任务都要全量重压。
  Future<Map<String, CompressTaskSnapshot>> _snapshots() async {
    final open = snapshotStore;
    if (open == null) return const {};
    try {
      return await (await open()).loadAll();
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
  /// 任何一步抛错都会尽力把现有配置写回去——调用方据此提示「现有数据未变」。
  Future<RestoreResult> restore(BackupBundle bundle) async {
    final before = await collect();
    try {
      return await _apply(bundle);
    } on Object catch (error, stack) {
      AppLogger.instance.exception('backup', 'restore.failed', error, stack);
      try {
        await _apply(before);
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

  Future<RestoreResult> _apply(BackupBundle bundle) async {
    final scope = bundle.manifest.scope;
    var taskCount = 0;
    var remoteCount = 0;
    var ruleCount = 0;
    var settingCount = 0;
    var snapshotCount = 0;

    if (scope.contains(BackupScope.remotes)) {
      final keep = {for (final remote in bundle.remotes) remote.id};
      for (final existing in await remotes.list()) {
        if (!keep.contains(existing.id)) await remotes.delete(existing.id);
      }
      for (final remote in bundle.remotes) {
        await remotes.save(remote);
      }
      remoteCount = bundle.remotes.length;
    }

    if (scope.contains(BackupScope.tasks)) {
      final keep = {for (final task in bundle.tasks) task.id};
      for (final existing in await tasks.list()) {
        if (!keep.contains(existing.id)) await tasks.delete(existing.id);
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
      await excludes.replaceAll(bundle.excludes);
      ruleCount = bundle.excludes.dirs.length + bundle.excludes.files.length;
    }

    if (scope.contains(BackupScope.compressSnapshot)) {
      final open = snapshotStore;
      if (open != null) {
        // 覆盖式：包里没有的任务，本地快照一并清掉。
        await (await open()).replaceAll(bundle.snapshots);
        snapshotCount = bundle.snapshots.length;
      }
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
    }

    return RestoreResult(
      tasks: taskCount,
      remotes: remoteCount,
      excludeRules: ruleCount,
      settings: settingCount,
      snapshots: snapshotCount,
      remotesMissingCredentials: await _missingCredentials(bundle),
    );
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
