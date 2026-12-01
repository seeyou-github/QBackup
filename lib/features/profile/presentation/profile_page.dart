import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../../l10n/generated/app_localizations.dart';

/// 「我的」页：只放四个入口，具体内容都在二级页面里。
///
/// 顺序：设置 → WebDAV 配置 → 全局排除规则 → 备份还原。
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        ListTile(
          leading: const Icon(Icons.settings_outlined),
          title: Text(l10n.settingsTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/profile/settings'),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_outlined),
          title: Text(l10n.webdavConfig),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/profile/remotes'),
        ),
        ListTile(
          leading: const Icon(Icons.block_outlined),
          title: Text(l10n.globalExcludes),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/profile/excludes'),
        ),
        ListTile(
          leading: const Icon(Icons.restore_outlined),
          title: Text(l10n.backupRestore),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/profile/backup'),
        ),
      ],
    );
  }
}
