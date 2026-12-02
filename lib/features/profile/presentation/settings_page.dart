import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/log_settings_controller.dart';

/// 设置页（「我的 → 设置」）：外观、日志、关于。
///
/// 校验与并发已按需求迁到「新建/编辑任务」页，这里不再出现。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final themeController = ref.read(themeModeProvider.notifier);
    final logEnabled = ref.watch(logEnabledProvider).value ?? false;
    final logController = ref.read(logEnabledProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _sectionLabel(context, l10n.themeTitle),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(
                  value: ThemeMode.system,
                  label: Text(l10n.themeSystem),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  label: Text(l10n.themeLight),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  label: Text(l10n.themeDark),
                ),
              ],
              selected: {themeMode},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                AppLogger.instance.info('ui', 'settings.theme', {
                  'mode': selection.first.name,
                });
                themeController.set(selection.first);
              },
            ),
          ),
          const Divider(),
          _sectionLabel(context, l10n.logSectionTitle),
          SwitchListTile(
            key: const Key('settings-log-toggle'),
            secondary: const Icon(Icons.receipt_long_outlined),
            title: Text(l10n.logSwitchTitle),
            subtitle: Text(
              logEnabled
                  ? l10n.logSwitchOn(AppLogger.instance.logFilePath ?? '(未初始化)')
                  : l10n.logSwitchOff,
            ),
            value: logEnabled,
            onChanged: (value) => logController.set(value),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(l10n.exportLogs),
            enabled: logEnabled,
            onTap: () async {
              AppLogger.instance.info('ui', 'settings.exportLogs', {
                'file': AppLogger.instance.logFilePath ?? '',
              });
              final path = await AppLogger.instance.export();
              if (!context.mounted) {
                return;
              }
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    path == null
                        ? l10n.exportLogsEmpty
                        : l10n.logExported(path),
                  ),
                ),
              );
            },
          ),
          const Divider(),
          _sectionLabel(context, l10n.about),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(l10n.aboutVersion),
            subtitle: Text(AppInfo.displayVersion),
          ),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: Text(l10n.openSourceLicenses),
            onTap: () => showLicensePage(
              context: context,
              applicationName: l10n.appTitle,
              applicationVersion: AppInfo.displayVersion,
            ),
          ),
        ],
      ),
    );
  }
}

Widget _sectionLabel(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
  child: Text(text, style: Theme.of(context).textTheme.labelLarge),
);
