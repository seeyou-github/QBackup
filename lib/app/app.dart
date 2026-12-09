import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/app_error.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/theme_mode_provider.dart';
import '../core/widgets/app_alert.dart';
import '../features/profile/backup_restore/presentation/auto_backup_host.dart';
import '../l10n/generated/app_localizations.dart';
import 'providers.dart';
import 'router.dart';

class QBackupApp extends ConsumerWidget {
  const QBackupApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 配置文件写盘失败：统一弹框，不能只在日志里留痕。
    ref.listen<AppError?>(configWriteErrorProvider, (previous, next) {
      if (next == null) return;
      final navigatorContext =
          appRouter.routerDelegate.navigatorKey.currentContext;
      if (navigatorContext == null) return;
      unawaited(
        Future<void>.microtask(() async {
          if (!navigatorContext.mounted) return;
          await showAppAlert(navigatorContext, next.summary);
          try {
            ref.read(configWriteErrorProvider.notifier).clear();
          } on Object {
            // 应用正在退出：没人需要清状态了。
          }
        }),
      );
    });

    return AutoBackupHost(
      child: MaterialApp.router(
        onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ref.watch(themeModeProvider).value ?? ThemeMode.system,
        routerConfig: appRouter,
        // material_ui 自带 MaterialLocalizations 类型，需使用它的全局 delegate，
        // 生成类里的 flutter_localizations 版本在非英文语言下无法满足组件查找。
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
  }
}
