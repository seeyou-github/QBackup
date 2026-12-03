import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/errors/app_error.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/rules/path_utils.dart';
import '../../l10n/generated/app_localizations.dart';

/// 远端文件夹浏览器：选一个目录作为任务的远端路径。
///
/// 只列目录、只往下钻，返回的是相对设备根的路径，与 [PathUtils.validateRelative]
/// 的约束一致——不会给表单塞进一个绝对路径。
class RemoteFolderDialog extends ConsumerStatefulWidget {
  const RemoteFolderDialog({
    super.key,
    required this.remote,
    this.initialPath = '',
  });

  final RemoteConfig remote;
  final String initialPath;

  static Future<String?> show(
    BuildContext context, {
    required RemoteConfig remote,
    String? initialPath,
  }) => showDialog<String>(
    context: context,
    builder: (_) =>
        RemoteFolderDialog(remote: remote, initialPath: initialPath ?? ''),
  );

  @override
  ConsumerState<RemoteFolderDialog> createState() => _RemoteFolderDialogState();
}

class _RemoteFolderDialogState extends ConsumerState<RemoteFolderDialog> {
  late String _path = PathUtils.normalize(widget.initialPath);
  bool _loading = true;
  List<RemoteEntry> _entries = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await ref
          .read(remoteServiceProvider)
          .list(widget.remote, _path);
      if (!mounted) return;
      final directories = entries.where((entry) => entry.isDirectory).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      setState(() {
        _entries = directories;
        _loading = false;
      });
    } on AppError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.code ?? 'webdav.failed';
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _enter(String path) {
    setState(() => _path = path);
    _load();
  }

  void _up() {
    final segments = PathUtils.segments(_path);
    if (segments.isEmpty) return;
    _enter(segments.sublist(0, segments.length - 1).join('/'));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(l10n.remoteFolderPickerTitle),
      content: SizedBox(
        width: 460,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const Key('remote-folder-up'),
                  icon: const Icon(Icons.arrow_upward),
                  tooltip: l10n.cancel,
                  onPressed: _path.isEmpty ? null : _up,
                ),
                Expanded(
                  child: Text(
                    _path.isEmpty ? '/' : '/$_path',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: l10n.retry,
                  onPressed: _loading ? null : _load,
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(child: _buildBody(l10n, theme)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('remote-folder-confirm'),
          onPressed: () => Navigator.of(context).pop(_path),
          child: Text(l10n.pickThisFolder),
        ),
      ],
    );
  }

  Widget _buildBody(AppLocalizations l10n, ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            error,
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      );
    }
    if (_entries.isEmpty) {
      return Center(
        child: Text(l10n.remoteFolderEmpty, style: theme.textTheme.bodySmall),
      );
    }
    return ListView.builder(
      itemCount: _entries.length,
      itemBuilder: (context, index) {
        final entry = _entries[index];
        return ListTile(
          key: Key('remote-folder-${entry.path}'),
          dense: true,
          leading: const Icon(Icons.folder_outlined),
          title: Text(entry.path.split('/').last),
          onTap: () => _enter(entry.path),
        );
      },
    );
  }
}
