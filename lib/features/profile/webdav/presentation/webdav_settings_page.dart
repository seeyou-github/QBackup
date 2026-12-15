import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../core/widgets/app_alert.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../l10n/generated/app_localizations.dart';

class WebDavSettingsPage extends ConsumerWidget {
  const WebDavSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final remotesAsync = ref.watch(remotesProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.webdavConfig)),
      floatingActionButton: FloatingActionButton(
        tooltip: l10n.addRemote,
        onPressed: () => context.push('/profile/remotes/edit'),
        child: const Icon(Icons.add),
      ),
      body: remotesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => EmptyState(
          icon: Icons.error_outline,
          title: l10n.loadFailed,
          body: switch (error) {
            AppError(:final summary) => summary,
            _ => error.toString(),
          },
          actionLabel: l10n.retry,
          onAction: () => ref.invalidate(remotesProvider),
        ),
        data: (remotes) {
          final configured = [
            for (final remote in remotes)
              if (remote.kind == RemoteKind.webdav ||
                  remote.kind == RemoteKind.lan)
                remote,
          ];
          if (configured.isEmpty) {
            return EmptyState(
              icon: Icons.cloud_outlined,
              title: l10n.remoteEmptyTitle,
              body: l10n.remoteEmptyBody,
              actionLabel: l10n.addRemote,
              onAction: () => context.push('/profile/remotes/edit'),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            itemCount: configured.length,
            separatorBuilder: (context, index) => const Divider(height: 1),
            itemBuilder: (context, index) =>
                _RemoteTile(remote: configured[index]),
          );
        },
      ),
    );
  }
}

class _RemoteTile extends ConsumerWidget {
  const _RemoteTile({required this.remote});

  final RemoteConfig remote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final lastSeen = ref.watch(remoteLastSeenProvider(remote.id));
    final tested = lastSeen.asData?.value != null;
    final isLan = remote.kind == RemoteKind.lan;
    final alias = remote.lan?.alias.trim() ?? '';
    final subtitle = isLan
        ? l10n.remoteLanSubtitle(alias.isEmpty ? remote.name : alias)
        : (remote.webdav?.url ?? '');

    return ListTile(
      leading: Tooltip(
        message: tested ? l10n.remoteLastSeenTooltip : l10n.remoteNeverTested,
        child: Icon(
          Icons.circle,
          size: 12,
          color: tested
              ? Colors.green.shade600
              : Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      title: Text(remote.name),
      subtitle: Text(subtitle),
      onTap: () => context.push('/profile/remotes/edit', extra: remote),
      trailing: IconButton(
        tooltip: l10n.delete,
        icon: const Icon(Icons.delete_outline),
        onPressed: () => _delete(context, ref),
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final container = ProviderScope.containerOf(context, listen: false);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteRemoteTitle),
        content: Text(l10n.deleteRemoteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await ref.read(remoteRepositoryProvider).delete(remote.id);
      await ref.read(remoteHealthProvider).clear(remote.id);
    } on AppError catch (error) {
      if (context.mounted) {
        showAppAlert(context, l10n.saveFailed(error.code ?? ''));
      }
    }
    container.invalidate(remotesProvider);
    container.invalidate(remoteLastSeenProvider(remote.id));
  }
}
