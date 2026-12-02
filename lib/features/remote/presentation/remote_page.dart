import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/remote_browser.dart';

class RemotePage extends ConsumerWidget {
  const RemotePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final remotesAsync = ref.watch(remotesProvider);

    return remotesAsync.when(
      loading: () => const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Scaffold(
        backgroundColor: Colors.transparent,
        body: EmptyState(
          icon: Icons.error_outline,
          title: l10n.loadFailed,
          body: switch (error) {
            AppError(:final summary) => summary,
            _ => error.toString(),
          },
          actionLabel: l10n.retry,
          onAction: () => ref.invalidate(remotesProvider),
        ),
      ),
      data: (all) {
        final remotes = [
          for (final remote in all)
            if (remote.kind == RemoteKind.webdav) remote,
        ];
        if (remotes.isEmpty) {
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: EmptyState(
              icon: Icons.cloud_outlined,
              title: l10n.remoteEmptyTitle,
              body: l10n.remoteEmptyBody,
              actionLabel: l10n.addRemote,
              onAction: () => context.push('/remote/edit'),
            ),
          );
        }
        return _BrowserView(remotes: remotes);
      },
    );
  }
}

class _BrowserView extends ConsumerWidget {
  const _BrowserView({required this.remotes});

  final List<RemoteConfig> remotes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.watch(remoteBrowserProvider);
    var current = remotes.first;
    for (final remote in remotes) {
      if (remote.id == browser.remoteId) {
        current = remote;
        break;
      }
    }
    final location = (remoteId: current.id, path: browser.path);
    final listingAsync = ref.watch(remoteListingProvider(location));
    final entries = listingAsync.asData?.value;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            _createFolder(context, ref, current, location, entries),
        icon: const Icon(Icons.create_new_folder_outlined),
        label: Text(l10n.newFolder),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _toolbar(context, ref, l10n, current, location),
          _breadcrumb(ref, current, browser.path),
          const Divider(height: 1),
          Expanded(
            child: listingAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyState(
                icon: Icons.error_outline,
                title: l10n.loadFailed,
                body: switch (error) {
                  AppError(:final summary) => summary,
                  _ => error.toString(),
                },
                actionLabel: l10n.retry,
                onAction: () => _refresh(ref, location),
              ),
              data: (entries) => _listing(context, ref, l10n, entries),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolbar(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    RemoteConfig current,
    RemoteLocation location,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: current.id,
                isExpanded: true,
                items: [
                  for (final remote in remotes)
                    DropdownMenuItem(
                      value: remote.id,
                      child: Text(
                        remote.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) {
                  if (id != null) {
                    ref.read(remoteBrowserProvider.notifier).selectRemote(id);
                  }
                },
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.refresh,
            icon: const Icon(Icons.refresh),
            onPressed: () => _refresh(ref, location),
          ),
          IconButton(
            tooltip: l10n.addRemote,
            icon: const Icon(Icons.add),
            onPressed: () => context.push('/remote/edit'),
          ),
        ],
      ),
    );
  }

  Widget _breadcrumb(WidgetRef ref, RemoteConfig current, String path) {
    final segments = PathUtils.segments(path);
    final controller = ref.read(remoteBrowserProvider.notifier);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Row(
        children: [
          TextButton(
            onPressed: () => controller.enter(''),
            child: Text(current.name),
          ),
          for (var index = 0; index < segments.length; index++) ...[
            const Icon(Icons.chevron_right, size: 16),
            TextButton(
              onPressed: () =>
                  controller.enter(segments.take(index + 1).join('/')),
              child: Text(segments[index]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _listing(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    List<RemoteEntry> entries,
  ) {
    final theme = Theme.of(context);
    if (entries.isEmpty) {
      return Center(
        child: Text(
          l10n.remoteDirEmpty,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final sorted = [...entries]
      ..sort((a, b) {
        if (a.isDirectory != b.isDirectory) {
          return a.isDirectory ? -1 : 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return ListView.separated(
      itemCount: sorted.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final entry = sorted[index];
        return ListTile(
          leading: Icon(_iconFor(entry)),
          title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(_subtitle(entry)),
          trailing: entry.isDirectory ? const Icon(Icons.chevron_right) : null,
          onTap: () {
            if (entry.isDirectory) {
              ref.read(remoteBrowserProvider.notifier).enter(entry.path);
            } else {
              ScaffoldMessenger.maybeOf(context)
                  ?.showSnackBar(SnackBar(content: Text(l10n.comingSoon)));
            }
          },
        );
      },
    );
  }

  String _subtitle(RemoteEntry entry) {
    final modified = _formatTime(entry.modified);
    if (entry.isDirectory) return modified;
    if (modified.isEmpty) return formatBytes(entry.size);
    return '${formatBytes(entry.size)} · $modified';
  }

  String _formatTime(DateTime? time) =>
      time == null ? '' : DateFormat('yyyy-MM-dd HH:mm').format(time.toLocal());

  void _refresh(WidgetRef ref, RemoteLocation location) {
    AppLogger.instance.debug('ui', 'remote.refresh', {'path': location.path});
    ref.read(remoteListingCacheProvider).invalidate(location);
    ref.invalidate(remoteListingProvider(location));
  }

  Future<void> _createFolder(
    BuildContext context,
    WidgetRef ref,
    RemoteConfig remote,
    RemoteLocation location,
    List<RemoteEntry>? entries,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final existing = {
      for (final entry in entries ?? const <RemoteEntry>[])
        entry.name.toLowerCase(),
    };
    final name = await showDialog<String>(
      context: context,
      builder: (context) => _NewFolderDialog(l10n: l10n, existing: existing),
    );
    if (name == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final target = PathUtils.join(location.path, name);
      AppLogger.instance.info('ui', 'remote.mkdir', {
        'remoteId': remote.id,
        'kind': remote.kind.name,
        'path': target,
      });
      await ref.read(remoteServiceProvider).mkdir(remote, target);
      ref.read(remoteListingCacheProvider).invalidate(location);
      container.invalidate(remoteListingProvider(location));
      messenger?.showSnackBar(SnackBar(content: Text(l10n.folderCreated)));
    } on AppError catch (error, stack) {
      AppLogger.instance.exception('ui', 'remote.mkdir.failed', error, stack, {
        'remoteId': remote.id,
        'path': location.path,
        'code': error.code ?? '',
      });
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.folderCreateFailed(error.code ?? ''))),
      );
    }
  }
}

IconData _iconFor(RemoteEntry entry) {
  if (entry.isDirectory) return Icons.folder_outlined;
  final dot = entry.name.lastIndexOf('.');
  final extension = dot < 0 ? '' : entry.name.substring(dot + 1).toLowerCase();
  return switch (extension) {
    'jpg' ||
    'jpeg' ||
    'png' ||
    'gif' ||
    'webp' ||
    'heic' ||
    'bmp' => Icons.image_outlined,
    'mp4' || 'mov' || 'mkv' || 'avi' || 'webm' => Icons.movie_outlined,
    'mp3' ||
    'flac' ||
    'wav' ||
    'aac' ||
    'm4a' ||
    'ogg' => Icons.audiotrack_outlined,
    'pdf' => Icons.picture_as_pdf_outlined,
    'zip' || '7z' || 'rar' || 'gz' || 'tar' => Icons.folder_zip_outlined,
    'doc' || 'docx' || 'txt' || 'md' || 'rtf' => Icons.description_outlined,
    'xls' || 'xlsx' || 'csv' => Icons.table_chart_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.l10n, required this.existing});

  final AppLocalizations l10n;
  final Set<String> existing;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String name) {
    final l10n = widget.l10n;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return l10n.folderNameRequired;
    if (trimmed.contains('/') ||
        trimmed.contains('\\') ||
        PathUtils.validateRelative(trimmed) != null) {
      return l10n.folderNameInvalid;
    }
    if (widget.existing.contains(trimmed.toLowerCase())) {
      return l10n.folderExists;
    }
    return null;
  }

  void _submit() {
    final name = _controller.text.trim();
    final error = _validate(name);
    setState(() => _error = error);
    if (error == null) {
      Navigator.of(context).pop(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.newFolder),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: l10n.folderNameLabel,
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.folderCreateAction)),
      ],
    );
  }
}
