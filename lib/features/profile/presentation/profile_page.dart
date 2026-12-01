import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/app_info.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../data/verify/matrix.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/verify_mode_controller.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final themeMode = ref.watch(themeModeProvider);
    final controller = ref.read(themeModeProvider.notifier);

    void comingSoon() {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.comingSoon)));
    }

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            l10n.themeTitle,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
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
            onSelectionChanged: (selection) => controller.set(selection.first),
          ),
        ),
        const Divider(),
        SwitchListTile(
          secondary: const Icon(Icons.verified_outlined),
          title: Text(l10n.verifyStrictTitle),
          subtitle: Text(l10n.verifyStrictHint),
          value:
              (ref.watch(verifyModeProvider).value ?? VerifyMode.fast) ==
              VerifyMode.strict,
          onChanged: (on) => ref
              .read(verifyModeProvider.notifier)
              .set(on ? VerifyMode.strict : VerifyMode.fast),
        ),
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
          onTap: comingSoon,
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
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(l10n.about),
          subtitle: Text(AppInfo.displayVersion),
          onTap: () {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(AppInfo.displayVersion)));
          },
        ),
      ],
    );
  }
}
