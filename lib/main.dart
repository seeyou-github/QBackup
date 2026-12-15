import 'dart:async';
import 'dart:io';

import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'app/router.dart';
import 'cli/cli_runner.dart';
import 'core/app_info.dart';
import 'core/app_paths.dart';
import 'core/errors/auto_retry.dart';
import 'core/logging/app_logger.dart';
import 'core/theme/theme_mode_provider.dart';
import 'features/profile/application/log_settings_controller.dart';
import 'platform/foreground_service.dart';
import 'platform/window_bridge.dart';

Future<void> main(List<String> args) async {
  // 启动计时起点（Dart 入口）。到首帧、到收尾完成各记一笔，写进 app.start，
  // 以后调优有数可看，而不是凭感觉。
  final startedAt = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();

  // 命令行模式：不建界面、不跑 runApp，执行完直接退出。
  // Windows runner 只在收到 ready（或超时兜底）后才显示窗口，这条路径全程无窗口。
  if (args.contains('--cli')) {
    // 日志不在这里开：CLI 的数据根（含日志目录）要等 `--db` 解析完才定，
    // 提前开就会写进用户真实安装目录的 `AppData/temp/logs`。CliRunner 在
    // 换完根之后自己 init 一次（见 CliRunner._bootstrap）。
    AppLogger.instance.info('cli', 'start', {'args': args.join(' ')});
    var code = 70;
    try {
      code = await CliRunner.run(args);
    } on Object catch (error, stack) {
      AppLogger.instance.exception('cli', 'failed', error, stack);
      stderr.writeln('CLI 失败：$error\n$stack');
    }
    AppLogger.instance.info('cli', 'exit', {'code': code});
    await stdout.flush();
    exit(code);
  }

  // 关闭 Riverpod 的自动重试：重试语义由 RetryPolicy 负责，
  // 失败要立即反映到界面，而不是静默重试十次。
  final container = ProviderContainer(retry: noAutoRetry);

  // 先把错误处理装上（日志未初始化时是空操作），再立刻 runApp。
  // 之前是先读设置、开日志、中断残留运行、预载主题，全部 await 完才 runApp——
  // 那几件事都要开 SQLite、碰文件系统，首帧被拖到几秒之后，用户看到的就是
  // 「窗口透明 → 一片白 → 才出现控件」。
  _installErrorHandlers();

  // 首帧之后最贵的一步是「第一次碰配置文件」：读盘 + JSON 解析，后面所有
  // 页面都等它。在 runApp 之前先起个头，让它和首帧的构建/光栅化重叠：等界面
  // 真要用设置时，配置多半已经在内存里了，用户面前的转圈能少一截。
  final prewarmedLogEnabled = _prewarmSettings(container);

  runApp(
    UncontrolledProviderScope(container: container, child: const QBackupApp()),
  );
  unawaited(_bootstrap(container, prewarmedLogEnabled, startedAt));
}

/// 预热：先读一次配置文件（`config/settings.json`），把日志开关一起取回来。
///
/// 只需要「读盘 + 解析」这个副作用——顺手读的设置正好是日志开关，省一次查询。
/// 任何失败都按「日志关闭」处理，绝不拦启动。
Future<bool> _prewarmSettings(ProviderContainer container) async {
  try {
    return await container
            .read(settingsRepositoryProvider)
            .getString(logEnabledSettingKey) ==
        'true';
  } on Object {
    return false;
  }
}

/// 首帧之后的启动收尾：这些都是「慢但可以等」的活。
Future<void> _bootstrap(
  ProviderContainer container,
  Future<bool> prewarmedLogEnabled,
  DateTime startedAt,
) async {
  // 等首帧真正画出来，再让 runner 把窗口显示出来（Windows）。
  await WidgetsBinding.instance.endOfFrame;
  final firstFrameMs = DateTime.now().difference(startedAt).inMilliseconds;

  final log = AppLogger.instance;
  // 先把日志开起来再等窗口：万一下面的显示门卡住，至少留下记录。
  // 日志开关是「启动即生效」的：先读设置再初始化，否则关闭状态下会先写几行。
  // 这个 future 在 main 里就已经起跑，这里通常直接拿到结果。
  final logEnabled = await prewarmedLogEnabled;
  try {
    await AppLogger.instance.init(enabled: logEnabled);
  } on Object {
    // 日志目录建不出来也不能拦启动。
  }
  log.info('app', 'start', {
    'version': AppInfo.displayVersion,
    'platform': Platform.operatingSystem,
    'os': Platform.operatingSystemVersion,
    'logFile': log.logFilePath ?? '(unavailable)',
    // 从 Dart 入口算起，不含进程/引擎启动：首帧交给栅格线程的时刻。
    'firstFrameMs': firstFrameMs,
  });

  // 显示门：等「第一帧已栅格化」再显示窗口。
  //
  // `endOfFrame` 只保证这一帧交给了栅格线程，像素真正能看还要走完栅格化与合成。
  // 窗口在这之前显示，用户看到的就是「窗口出来了、只有一块底色，控件过一会儿
  // 才浮出来」。实测（Impeller 关掉后）从首帧提交到栅格化完成约 120ms，正好是
  // 那段空窗期的长度；等它完成再显示，窗口一出现就带着界面。
  //
  // 超时给 1 秒：只防「报告永不到来」这种病态情况——那种时候必须照旧显示窗口，
  // 而 `_bootstrap` 后面的事（中断残留运行、绑任务栏通知）也不能被卡住。
  final rasterized = await _waitFirstFrameRasterized();
  final showWindowMs = DateTime.now().difference(startedAt).inMilliseconds;
  await WindowBridge().ready();

  // exe 同级 AppData 是唯一的数据根，没有任何回退。建不出来就只弹框报错，
  // 不再往系统应用支持目录写文件。
  try {
    await AppPaths.root();
  } on Object catch (error, stack) {
    log.exception('app', 'dataRoot.failed', error, stack);
    container.read(configWriteErrorProvider.notifier).report(error);
    return;
  }

  if (!rasterized) {
    // 走了超时兜底：单独记一笔首帧真正栅格化的时刻，好知道空窗期到底多长。
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) {
        log.info('app', 'frame.rasterized', {
          'rasterizedMs': DateTime.now().difference(startedAt).inMilliseconds,
        });
      }),
    );
  }

  // 这两件事互不依赖，并行等：
  // - 中断残留运行是后台整理，晚一点没有代价；
  // - 预载主题决定界面外观，越早落地，「首帧跟随系统」的跳变时间越短。
  await Future.wait([
    _interruptRunning(container, log),
    _preloadTheme(container, log),
  ]);

  log.info('app', 'boot.ready', {
    'bootMs': DateTime.now().difference(startedAt).inMilliseconds,
    // 窗口可以显示的时刻（不含进程/引擎启动），以及有没有等到栅格化。
    'showWindowMs': showWindowMs,
    'rasterized': rasterized,
  });

  _bindForegroundService();

  // 局域网服务在首帧之后后台启动，不阻塞启动；失败只记日志/状态，不打扰界面。
  unawaited(_startLan(container));
}

Future<void> _startLan(ProviderContainer container) async {
  try {
    await container.read(lanRuntimeProvider).start();
  } on Object catch (error, stack) {
    AppLogger.instance.exception('lan', 'bootstrap.failed', error, stack);
  }
}

/// 把上次进程遗留的 running 记录标记为 interrupted。
Future<void> _interruptRunning(
  ProviderContainer container,
  AppLogger log,
) async {
  try {
    final count = await container
        .read(runRepositoryProvider)
        .interruptRunning();
    if (count > 0) {
      log.info('app', 'run.interrupted', {'count': count});
    }
  } on Object catch (error, stack) {
    log.exception('app', 'run.interruptFailed', error, stack);
  }
}

/// 预载主题设置：避免首帧用 system 再跳变，看起来像闪一下。
Future<void> _preloadTheme(ProviderContainer container, AppLogger log) async {
  try {
    await container.read(themeModeProvider.future);
  } on Object catch (error, stack) {
    log.exception('app', 'settings.preloadFailed', error, stack);
  }
}

/// 等引擎报告「第一帧已栅格化」。
///
/// 实测：隐藏着的窗口照样会栅格化，Impeller 关掉后从首帧提交到栅格化完成约
/// 120ms；这个信号可用，等它完成再显示窗口，界面就是跟着窗口一起出现的。
///
/// [timeout] 只防「报告永不到来」：真等不到就返回 false，窗口照旧显示，最多慢
/// 一点，不会把窗口和后续的启动收尾一起卡死；runner 那边还有 4 秒兜底。
Future<bool> _waitFirstFrameRasterized({
  Duration timeout = const Duration(seconds: 1),
}) async {
  try {
    await Future.any<void>([
      WidgetsBinding.instance.waitUntilFirstFrameRasterized,
      Future<void>.delayed(timeout),
    ]);
    return WidgetsBinding.instance.firstFrameRasterized;
  } on Object {
    return false;
  }
}

/// 任务栏通知与界面之间的两条通路。
///
/// - 运行中用户点通知 → 原生调 `openTasks` → 这里切回任务列表；
/// - 应用被杀后点通知 → 冷启动时 Dart 通道还没注册，原生发不出去，改为
///   启动后主动问一次「是不是通知点开的」，避免这条路径静默失效。
void _bindForegroundService() {
  final service = ForegroundService();
  service.onOpenTasks(() => appRouter.go('/tasks'));
  unawaited(
    service.consumeOpenTasks().then((opened) {
      if (opened) appRouter.go('/tasks');
    }),
  );
}

/// 兜住所有漏网的异常：崩溃前至少把类型、message、堆栈落到日志里。
void _installErrorHandlers() {
  final log = AppLogger.instance;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    log.exception('flutter', 'uncaught', details.exception, details.stack, {
      'library': details.library ?? '',
      'context': details.context?.toString() ?? '',
    });
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    // stdout 句柄无效时的写入失败发生在 dart:io 内部，跟业务无关。
    // 认出来就关掉控制台通道，别把它当成应用异常写进日志吓人。
    if (AppLogger.isConsoleSinkFailure(error, stack)) {
      log.disableConsole();
      return true;
    }
    log.exception('app', 'uncaught.async', error, stack);
    return true;
  };
}
