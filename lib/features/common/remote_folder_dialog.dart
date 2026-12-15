import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../core/widgets/app_alert.dart';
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

  /// 在当前目录下新建文件夹。
  ///
  /// 远端路径经常是一个还不存在的目录（第一次备份），只能新建而不是从
  /// 已有目录里挑——所以这个入口必须放在选择器里，而不是让用户去别处建。
  Future<void> _createFolder() async {
    final l10n = AppLocalizations.of(context)!;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NewFolderDialog(
        title: l10n.remoteNewFolderTitle,
        label: l10n.remoteNewFolderLabel,
      ),
    );
    if (name == null || !mounted) return;
    final folder = name.trim();
    if (folder.isEmpty) {
      showAppAlert(
        context,
        l10n.remoteNewFolderEmpty,
        kind: AppAlertKind.warning,
      );
      return;
    }
    if (folder.contains('/') || folder.contains('\\')) {
      showAppAlert(
        context,
        l10n.remoteNewFolderInvalid,
        kind: AppAlertKind.warning,
      );
      return;
    }
    final target = _path.isEmpty ? folder : '$_path/$folder';
    try {
      await ref.read(remoteServiceProvider).mkdir(widget.remote, target);
      if (!mounted) return;
      AppLogger.instance.info('ui', 'remote.mkdir', {
        'remote': widget.remote.name,
        'path': target,
      });
      setState(() => _path = target);
      await _load();
    } on AppError catch (error) {
      if (!mounted) return;
      showAppAlert(
        context,
        '${l10n.remoteNewFolderFailed}：${error.code ?? error.message ?? ''}',
      );
    }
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
                  key: const Key('remote-new-folder'),
                  icon: const Icon(Icons.create_new_folder_outlined),
                  tooltip: l10n.remoteNewFolder,
                  onPressed: _loading ? null : _createFolder,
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
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.remoteFolderLoading,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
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

/// 新建文件夹的输入框。
///
/// 单独做成 StatefulWidget 是为了让 TextEditingController 跟着弹框一起销毁：
/// 在 showDialog 之后立刻 dispose 会撞上退场动画，报「controller used after
/// being disposed」。
class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.title, required this.label});

  final String title;
  final String label;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('remote-new-folder-name'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: widget.label),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context)!.cancel),
        ),
        FilledButton(
          key: const Key('remote-new-folder-confirm'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(AppLocalizations.of(context)!.remoteNewFolder),
        ),
      ],
    );
  }
}
