import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/app_info.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../data/verify/matrix.dart';
import '../../../domain/models/task.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/default_concurrency_controller.dart';
import '../application/verify_mode_controller.dart';

/// 「我的」页（设计文档 §9.9）：外观、校验与并发默认值、WebDAV、全局排除、
/// 备份还原、日志与关于。
class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final themeController = ref.read(themeModeProvider.notifier);
    final verifyMode = ref.watch(verifyModeProvider).value ?? VerifyMode.fast;
    final defaultConcurrency =
        ref.watch(defaultConcurrencyProvider).value ??
        const Concurrency().upload;

    return ListView(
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
              ButtonSegment(value: ThemeMode.dark, label: Text(l10n.themeDark)),
            ],
            selected: {themeMode},
            showSelectedIcon: false,
            onSelectionChanged: (selection) =>
                themeController.set(selection.first),
          ),
        ),
        const Divider(),
        _sectionLabel(context, l10n.settingsAdvancedTitle),
        SwitchListTile(
          secondary: const Icon(Icons.verified_outlined),
          title: Text(l10n.verifyStrictTitle),
          subtitle: Text(l10n.verifyStrictHint),
          value: verifyMode == VerifyMode.strict,
          onChanged: (on) => ref
              .read(verifyModeProvider.notifier)
              .set(on ? VerifyMode.strict : VerifyMode.fast),
        ),
        ListTile(
          leading: const Icon(Icons.speed_outlined),
          title: Text(l10n.defaultConcurrencyTitle),
          subtitle: Text('${l10n.defaultConcurrencyHint} $defaultConcurrency'),
          trailing: DropdownButton<int>(
            value: defaultConcurrency,
            underline: const SizedBox.shrink(),
            items: [
              for (
                var value = Concurrency.min;
                value <= Concurrency.max;
                value++
              )
                DropdownMenuItem(value: value, child: Text('$value')),
            ],
            onChanged: (value) {
              if (value == null) return;
              ref.read(defaultConcurrencyProvider.notifier).set(value);
            },
          ),
        ),
        const Divider(),
        _sectionLabel(context, l10n.settingsDataTitle),
        ListTile(
          leading: const Icon(Icons.block_outlined),
          title: Text(l10n.globalExcludes),
          onTap: () => context.push('/profile/excludes'),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_outlined),
          title: Text(l10n.webdavConfig),
          onTap: () => context.push('/profile/remotes'),
        ),
        ListTile(
          leading: const Icon(Icons.restore_outlined),
          title: Text(l10n.backupRestore),
          onTap: () => context.push('/profile/backup'),
        ),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: Text(l10n.exportLogs),
          onTap: () async {
            final path = await AppLogger.instance.export();
            if (!context.mounted) {
              return;
            }
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  path == null ? l10n.exportLogsEmpty : l10n.logExported(path),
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
    );
  }
}

Widget _sectionLabel(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
  child: Text(text, style: Theme.of(context).textTheme.labelLarge),
);
