import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/app_paths.dart';
import '../core/errors/app_error.dart';
import '../core/errors/auto_retry.dart';
import '../data/backup/auto_backup_state_store.dart';
import '../data/backup/backup_service.dart';
import '../data/archive/archive_engine.dart';
import '../data/backup/local_bundle_store.dart';
import '../data/config/json_file_store.dart';
import '../data/lan/lan_runtime.dart';
import '../data/lan/client.dart';
import '../data/local/compress_task_snapshot_store.dart';
import '../data/local/transfer_item_store.dart';
import '../data/local/transfer_task_store.dart';
import '../data/local/local_remote_service.dart';
import '../data/repos/exclude_repository.dart';
import '../data/repos/remote_health.dart';
import '../data/repos/remote_repository.dart';
import '../data/repos/run_repository.dart';
import '../data/repos/settings_repository.dart';
import '../data/repos/task_repository.dart';
import '../data/repos/window_size_repository.dart';
import '../data/services/local_compress_run_service.dart';
import '../data/services/lan_remote_service.dart';
import '../data/services/routing_remote_service.dart';
import '../data/verify/hash.dart';
import '../data/webdav/webdav_remote_service.dart';
import '../domain/backup/auto_backup_config.dart';
import '../domain/backup/scheduler.dart';
import '../domain/models/lan_device.dart';
import '../domain/models/remote.dart';
import '../domain/models/remote_config.dart';
import '../domain/models/run_item.dart';
import '../domain/models/run_record.dart';
import '../domain/models/task.dart';
import '../domain/rules/rule_codec.dart';
import '../domain/run/compress_run.dart';
import '../domain/services/remote_service.dart';
import '../domain/services/task_service.dart';
import '../features/compress_tasks/application/compress_task_detail_controller.dart';
import '../features/profile/application/lan_settings_controller.dart';
import '../features/profile/application/proxy_settings_controller.dart';
import '../features/profile/application/transfer_settings_controller.dart';
import '../features/profile/backup_restore/application/auto_backup_config_controller.dart';
import '../platform/system_proxy.dart';

/// 配置版本号：只要「备份包里会出现的内容」变了就 +1。
///
/// 自动备份据此精确触发，不再轮询：
/// - 配置文件写盘成功（设置 / 任务 / 远端 / 排除规则）→ [configStoreProvider] 里挂的回调；
/// - 同步 / 压缩任务执行结束 → 两个执行器各自在收尾时 bump 一次。
///
/// 只是个计数器：监听方关心的是「变过」，不是「变成几」。
class ConfigRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final configRevisionProvider = NotifierProvider<ConfigRevision, int>(
  ConfigRevision.new,
);

/// 配置写盘失败：界面层监听后弹框，避免只在日志里留一行。
///
/// 写操作本身仍然把原始异常抛给调用方；这里只负责让用户看见。
class ConfigWriteError extends Notifier<AppError?> {
  @override
  AppError? build() => null;

  void report(Object error) {
    state = error is AppError
        ? error
        : AppError(
            AppErrorCategory.disk,
            code: 'config.writeFailed',
            message: '$error',
          );
  }

  void clear() => state = null;
}

final configWriteErrorProvider = NotifierProvider<ConfigWriteError, AppError?>(
  ConfigWriteError.new,
);

/// 唯一的配置文件：`config/settings.json`。
///
/// 设置、远端、任务、排除规则、窗口尺寸都在同一份里；各仓储用
/// [JsonFileStore.section] 只碰自己那段，写入共享同一个串行队列，所以不会
/// 互相覆盖。落盘仍是「写 tmp 再 rename」。
///
/// 顶层 `window` 段也会被 Windows runner 读改写，所以这里开启跨进程锁：
/// 两边都锁 `settings.json.lock`，不会拿旧快照把对方刚保存的内容盖掉。
final configStoreProvider = Provider<JsonFileStore>(
  (ref) => JsonFileStore(
    () => AppPaths.configFile('settings.json'),
    crossProcessLock: true,
    onChanged: () {
      // 写盘成功才走到这里。容器可能已经销毁（退出中），那样就不必再通知。
      try {
        ref.read(configRevisionProvider.notifier).bump();
      } on Object {
        // 忽略：没人听本次改动。
      }
    },
    onWriteFailed: (error) {
      // 界面层会弹框；容器已销毁时没有人看，错误仍会向上抛给调用方。
      try {
        ref.read(configWriteErrorProvider.notifier).report(error);
      } on Object {
        // 忽略：退出过程中不再打扰用户。
      }
    },
  ),
);

/// 任务与远端在文件里是**顶层列表**（`"tasks": [...]` / `"remotes": [...]`），
/// 所以拿整份文件视图、按顶层键读写——`section()` 只适用于对象形态的段
/// （`settings`、`excludes`），套在列表段上会多出一层 `tasks.tasks`。
final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => TaskRepository(ref.watch(configStoreProvider)),
);

/// 运行记录（同步/压缩任务的历史）：`temp/runs/`。
///
/// 摘要一份 `index.json`，文件级明细按 runId 追加成 `.items.jsonl`——
/// 11 万个文件明细整份重写会爆，追加写是 O(1)。
final runRepositoryProvider = Provider<RunRepository>((ref) {
  Future<String> runsDir() async =>
      p.join((await AppPaths.temp()).path, 'runs');
  final repository = RunRepository(
    JsonFileStore(() async => p.join(await runsDir(), 'index.json')),
    () async => Directory(await runsDir()),
  );
  // 进度更新是攒着写的：容器销毁前把最后一批落盘。
  ref.onDispose(() => unawaited(repository.dispose()));
  return repository;
});

final latestRunProvider = FutureProvider.autoDispose.family<RunRecord?, String>(
  (ref, taskId) => ref.watch(runRepositoryProvider).latestForTask(taskId),
  retry: noAutoRetry,
);

final runHistoryProvider = FutureProvider.autoDispose<List<RunRecord>>(
  (ref) => ref.watch(runRepositoryProvider).listRecent(),
  retry: noAutoRetry,
);

/// 某次运行的文件明细；任务详情弹窗用。
final runItemsProvider = FutureProvider.autoDispose
    .family<List<RunItem>, String>(
      (ref, runId) => ref.watch(runRepositoryProvider).listItems(runId),
      retry: noAutoRetry,
    );

final remoteRepositoryProvider = Provider<RemoteRepository>(
  (ref) => RemoteRepository(ref.watch(configStoreProvider)),
);

final excludeRepositoryProvider = Provider<ExcludeRepository>(
  (ref) =>
      ExcludeRepository(ref.watch(configStoreProvider).section('excludes')),
);

final taskServiceProvider = Provider<TaskService>(
  (ref) => TaskServiceImpl(
    ref.watch(taskRepositoryProvider),
    // 任务删除后同步清掉它的压缩快照：快照不能脱离任务存在。
    onDeleted: (id) async {
      final store = await ref.read(compressTaskSnapshotStoreProvider.future);
      await store.delete(id);
    },
  ),
);

final tasksProvider = FutureProvider<List<Task>>(
  (ref) => ref.watch(taskServiceProvider).list(),
  retry: noAutoRetry,
);

/// 同步分类：只列直连任务。
///
/// 「压缩」已经单独成类（[compressTasksProvider]），同一张表里的压缩任务
/// 不该再出现在同步列表里——两者的执行方式、详情页完全不同。
final syncTasksProvider = FutureProvider<List<Task>>((ref) async {
  final tasks = await ref.watch(tasksProvider.future);
  return tasks.where((task) => !task.isCompress).toList();
}, retry: noAutoRetry);

/// 压缩分类：只列压缩任务（含老版本里「压缩模式」的同步任务）。
final compressTasksProvider = FutureProvider<List<Task>>((ref) async {
  final tasks = await ref.watch(tasksProvider.future);
  return tasks.where((task) => task.isCompress).toList();
}, retry: noAutoRetry);

final remotesProvider = FutureProvider<List<RemoteConfig>>(
  (ref) => ref.watch(remoteRepositoryProvider).list(),
  retry: noAutoRetry,
);

final globalExcludesProvider = FutureProvider<ExcludeRuleSet>(
  (ref) => ref.watch(excludeRepositoryProvider).load(),
  retry: noAutoRetry,
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) =>
      SettingsRepository(ref.watch(configStoreProvider).section('settings')),
);

/// `settings.json` 顶层 `window` 段：Windows runner 与 Dart 共用。
final windowSizeRepositoryProvider = Provider<WindowSizeRepository>(
  (ref) => WindowSizeRepository(ref.watch(configStoreProvider)),
);

final remoteHealthProvider = Provider<RemoteHealth>(
  (ref) => RemoteHealth(ref.watch(settingsRepositoryProvider)),
);

final remoteLastSeenProvider = FutureProvider.family<DateTime?, String>(
  (ref, remoteId) => ref.watch(remoteHealthProvider).lastSeen(remoteId),
  retry: noAutoRetry,
);

/// 系统代理读取器（Windows 读「Internet 选项」）。
///
/// 做成单个 Provider 是为了共享缓存：`findProxy` 每个请求都同步问一次，
/// 没有缓存的话一次备份里的几千个请求就要读几千次注册表。
final systemProxyReaderProvider = Provider<SystemProxyReader>(
  (ref) => SystemProxyReader(),
);

final webdavRemoteServiceProvider = Provider<WebDavRemoteService>((ref) {
  final proxyReader = ref.watch(systemProxyReaderProvider);
  final service = WebDavRemoteService(
    // 现读设置而不是构造时取值：改并发/段长后立刻生效，不用重启应用，
    // 也不会因为重建服务把在途连接断掉。
    transferSettings: () => ref.transferSettings,
    // 默认走系统代理；开关与系统代理都在每个请求时现读，中途改设置也立刻生效。
    httpClientFactory: () => createHttpClient(
      useSystemProxy: () => ref.systemProxyEnabled,
      reader: proxyReader,
    ),
  );
  ref.onDispose(service.close);
  return service;
});

/// 按远端类型路由：WebDAV 走自研客户端，`local` 走本机文件系统。
final localRemoteServiceProvider = Provider<LocalRemoteService>(
  (ref) => LocalRemoteService(),
);

/// 局域网运行时：身份、接收服务、UDP 发现。由 main 启动流程调用 start()；
/// 测试/未启动时仍然安全（设备列表为空，不监听端口）。
final lanRuntimeProvider = Provider<LanRuntime>((ref) {
  return LanRuntime(loadSettings: () => ref.read(lanSettingsProvider.future));
});

/// 当前在线（最近 15 秒内公告过）的局域网设备，供任务编辑页下拉使用。
final lanDevicesProvider = StreamProvider.autoDispose<List<LanDevice>>(
  (ref) => ref.watch(lanRuntimeProvider).watchDevices(),
);

/// 局域网远端后端：把 RemoteService 调用转给 LanClient，配对成功后回写设备
/// 档案的最新地址与实时名称（IP 变了下次仍能快速直连）。
final lanRemoteServiceProvider = Provider<LanRemoteService>((ref) {
  final runtime = ref.watch(lanRuntimeProvider);
  final remotes = ref.watch(remoteRepositoryProvider);
  final client = LanClient(
    locator: runtime,
    identityProvider: runtime.ensureIdentity,
    aliasProvider: () => runtime.deviceName,
    platformProvider: () => runtime.platformName,
    onDeviceResolved: (remoteId, host, port, alias) async {
      final row = await remotes.findById(remoteId);
      if (row == null || row.kind != RemoteKind.lan) return;
      final lan = row.lan;
      if (lan == null) return;
      if (lan.host == host && lan.port == port && lan.alias == alias) return;
      await remotes.save(
        RemoteConfig(
          id: row.id,
          name: row.name,
          kind: row.kind,
          lan: lan.copyWith(host: host, port: port, alias: alias),
        ),
      );
      try {
        ref.invalidate(remotesProvider);
      } on Object {
        // 容器退出中：不用再刷新界面。
      }
    },
  );
  return LanRemoteService(client: client);
});

final remoteServiceProvider = Provider<RemoteService>((ref) {
  final routing = RoutingRemoteService(
    webdav: ref.watch(webdavRemoteServiceProvider),
    local: ref.watch(localRemoteServiceProvider),
    lan: ref.watch(lanRemoteServiceProvider),
  );
  return routing;
});

/// 压缩产物清单：每个任务一个 JSON，落在 `AppData/config/compress`。
///
/// 差异预览与运行共用同一份清单，避免「预览说跳过、执行又重建」。
final compressSnapshotStoreProvider = FutureProvider<CompressSnapshotStore>((
  ref,
) async {
  final config = await AppPaths.config();
  return FileCompressSnapshotStore(p.join(config.path, 'compress'));
}, retry: noAutoRetry);

/// 压缩任务快照：`config/db/compress.sqlite`，按一级文件夹行级读写。
///
/// 一个任务可能有 11 万个文件条目，整份 JSON 每次重写会产生几百 MB 写入，
/// 所以换成按 root 整块替换的 SQLite 表。
final compressTaskSnapshotStoreProvider =
    FutureProvider<CompressTaskSnapshotStore>((ref) async {
      final store = await CompressTaskSnapshotStore.open();
      ref.onDispose(store.close);
      return store;
    }, retry: noAutoRetry);

/// 压缩任务执行器：只压缩/删包，不上传。
final localCompressRunServiceProvider = FutureProvider<LocalCompressRunService>(
  (ref) async {
    final store = await ref.watch(compressTaskSnapshotStoreProvider.future);
    return LocalCompressRunService(engine: DartArchiveEngine(), store: store);
  },
  retry: noAutoRetry,
);

/// 远端传输（下载 / 上传）的任务记录：`temp/downloads/tasks.json`，最多 100 条。
///
/// 传输不写 runs 表（没有 Task、清单、校验），但用户要能在进度页里回看，
/// 所以单独落一份轻量记录。它不参与备份还原，放 temp。
///
/// 目录名沿用 `downloads/`：上传记录也写这份文件，但改路径等于把用户已有的
/// 下载历史丢掉（temp 不参与备份，换不回），不值当。
final transferTaskStoreProvider = FutureProvider<TransferTaskStore>((
  ref,
) async {
  final temp = await AppPaths.temp();
  return TransferTaskStore(p.join(temp.path, 'downloads', 'tasks.json'));
}, retry: noAutoRetry);

/// 传输任务的文件明细：`temp/downloads/items/<taskId>.json`，一条任务一个。
///
/// 清单可能有几百上千条路径，和 `tasks.json` 放一起会让那份记录每次开始 /
/// 结束都整体重写一遍；拆开之后写一条任务不碰别人，清记录时删文件也干净。
final transferItemStoreProvider = FutureProvider<TransferItemStore>((
  ref,
) async {
  final temp = await AppPaths.temp();
  return TransferItemStore(p.join(temp.path, 'downloads', 'items'));
}, retry: noAutoRetry);

/// 源目录扫描：默认后台 isolate，测试可替换成同步实现。
final compressScanProvider = Provider<CompressScan>((ref) => scanInParallel);

/// 文件摘要：一整批丢进一个后台 isolate 算，测试可替换成固定摘要，
/// 免得为了比对去真读大文件。
final compressBatchHasherProvider =
    Provider<
      Future<Map<String, String>> Function(
        List<String> paths,
        ChecksumPolicy policy,
      )
    >((ref) => hashFilesInIsolate);

/// 应用配置的备份/还原（设计文档 §6.10）。
final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    tasks: ref.watch(taskRepositoryProvider),
    remotes: ref.watch(remoteRepositoryProvider),
    excludes: ref.watch(excludeRepositoryProvider),
    settings: ref.watch(settingsRepositoryProvider),
    windowSize: ref.watch(windowSizeRepositoryProvider),
    snapshotStore: () => ref.read(compressTaskSnapshotStoreProvider.future),
  ),
);

/// 本地备份包读写：位置由用户在系统对话框里选，没有默认目录。
final localBundleStoreProvider = Provider<LocalBundleStore>(
  (ref) => const LocalBundleStore(),
);

/// 自动备份状态（上次上传时间 + 摘要）。
final autoBackupStateStoreProvider = Provider<AutoBackupStateStore>(
  (ref) => SettingsAutoBackupStateStore(ref.watch(settingsRepositoryProvider)),
);

/// 自动备份配置（开关 + 目标设备 + 目录 + 保留份数）。
final autoBackupConfigProvider =
    AsyncNotifierProvider<AutoBackupConfigController, AutoBackupConfig>(
      AutoBackupConfigController.new,
    );
