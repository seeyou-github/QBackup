import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/theme_mode_provider.dart';
import '../features/profile/backup_restore/presentation/auto_backup_host.dart';
import '../l10n/generated/app_localizations.dart';
import 'router.dart';

class QBackupApp extends ConsumerWidget {
  const QBackupApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
