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

class WebDavSettingsPage extends ConsumerStatefulWidget {
  const WebDavSettingsPage({super.key});

  @override
  ConsumerState<WebDavSettingsPage> createState() => _WebDavSettingsPageState();
}

class _WebDavSettingsPageState extends ConsumerState<WebDavSettingsPage> {
  /// 拖动后的乐观顺序（所有远端设备 id）；写盘并刷新完成后清空。
  List<String>? _pendingOrder;

  /// 拖动序号：连续快速拖动时只有最后一次负责清掉 [_pendingOrder]，
  /// 避免前一次请求收尾把后一次的乐观顺序擦掉。
  int _reorderSeq = 0;

  List<RemoteConfig> _applyPending(List<RemoteConfig> remotes) {
    final order = _pendingOrder;
    if (order == null) return remotes;
    final byId = {for (final remote in remotes) remote.id: remote};
    final ordered = <RemoteConfig>[];
    for (final id in order) {
      final remote = byId.remove(id);
      if (remote != null) ordered.add(remote);
    }
    ordered.addAll(byId.values);
    return ordered;
  }

  /// 拖动结束：先本地立即换序，再持久化并刷新设备列表。
  ///
  /// [allRemotes] 是整张设备列表，[configured] 是当前页显示的设备顺序；
  /// 只替换已配置设备占据的槽位，其余类型保持原位置。
  Future<void> _reorder(
    List<RemoteConfig> allRemotes,
    List<RemoteConfig> configured,
    int oldIndex,
    int newIndex,
  ) async {
    // onReorderItem 已经替我们处理过「先移除再插入」的索引偏移。
    if (oldIndex == newIndex) return;
    final reordered = [...configured];
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    final configuredIds = {for (final remote in configured) remote.id};
    final queue = reordered.map((remote) => remote.id).toList();
    final fullOrder = [
      for (final remote in allRemotes)
        if (configuredIds.contains(remote.id)) queue.removeAt(0) else remote.id,
    ];
    final seq = ++_reorderSeq;
    setState(() => _pendingOrder = fullOrder);
    try {
      await ref.read(remoteRepositoryProvider).reorder(fullOrder);
      ref.invalidate(remotesProvider);
      await ref.read(remotesProvider.future);
      if (!mounted || seq != _reorderSeq) return;
      setState(() => _pendingOrder = null);
    } on Object catch (error) {
      if (!mounted || seq != _reorderSeq) return;
      setState(() => _pendingOrder = null);
      final l10n = AppLocalizations.of(context)!;
      await showAppAlert(
        context,
        l10n.saveFailed(error is AppError ? (error.code ?? '') : ''),
        kind: AppAlertKind.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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
          final configured = _applyPending([
            for (final remote in remotes)
              if (remote.kind == RemoteKind.webdav ||
                  remote.kind == RemoteKind.lan)
                remote,
          ]);
          if (configured.isEmpty) {
            return EmptyState(
              icon: Icons.cloud_outlined,
              title: l10n.remoteEmptyTitle,
              body: l10n.remoteEmptyBody,
              actionLabel: l10n.addRemote,
              onAction: () => context.push('/profile/remotes/edit'),
            );
          }
          return ReorderableListView.builder(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            buildDefaultDragHandles: false,
            itemCount: configured.length,
            onReorderItem: (oldIndex, newIndex) =>
                _reorder(remotes, configured, oldIndex, newIndex),
            proxyDecorator: (child, index, animation) => Material(
              elevation: 4,
              color: Theme.of(context).colorScheme.surface,
              child: child,
            ),
            itemBuilder: (context, index) {
              final remote = configured[index];
              return _RemoteTile(
                key: ValueKey(remote.id),
                remote: remote,
                index: index,
              );
            },
          );
        },
      ),
    );
  }
}

class _RemoteTile extends ConsumerWidget {
  const _RemoteTile({super.key, required this.remote, required this.index});

  final RemoteConfig remote;
  final int index;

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
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l10n.delete,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _delete(context, ref),
          ),
          ReorderableDragStartListener(
            key: Key('remote-drag-handle-${remote.id}'),
            index: index,
            child: Tooltip(
              message: l10n.remoteReorderTooltip,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                child: Icon(
                  Icons.drag_handle,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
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
