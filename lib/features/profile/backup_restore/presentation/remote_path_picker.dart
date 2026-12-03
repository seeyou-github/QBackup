import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/models/remote_entry.dart';
import '../../../../domain/rules/path_utils.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../remote/application/remote_browser.dart';

/// 远端目录选择器：在指定设备里逐层进入子目录，返回相对设备根的路径。
///
/// 备份目标目录以前是手输的文本框，用户得自己记住远端目录名，输错了要到
/// 备份失败才知道。这里复用远端页的目录列表接口，点进去选一层就行。
class RemotePathPicker extends ConsumerStatefulWidget {
  const RemotePathPicker({
    super.key,
    required this.remoteId,
    this.initial = '',
  });

  final String remoteId;

  /// 打开时定位到的目录（通常是当前已配置的备份目录）。
  final String initial;

  /// 弹出选择器；返回选中路径（相对设备根），取消返回 null。
  static Future<String?> show(
    BuildContext context, {
    required String remoteId,
    String initial = '',
  }) => showDialog<String>(
    context: context,
    builder: (_) => RemotePathPicker(remoteId: remoteId, initial: initial),
  );

  @override
  ConsumerState<RemotePathPicker> createState() => _RemotePathPickerState();
}

class _RemotePathPickerState extends ConsumerState<RemotePathPicker> {
  late String _path = widget.initial.trim().replaceAll(RegExp(r'^/+'), '');

  void _enter(String child) =>
      setState(() => _path = PathUtils.join(_path, child));

  void _up() {
    final segments = PathUtils.segments(_path);
    if (segments.isEmpty) return;
    setState(() => _path = segments.take(segments.length - 1).join('/'));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final listing = ref.watch(
      remoteListingProvider((remoteId: widget.remoteId, path: _path)),
    );
    final dirs = listing.when(
      data: (entries) => [
        for (final entry in entries)
          if (entry.isDirectory) entry,
      ],
      loading: () => const <RemoteEntry>[],
      error: (_, _) => const <RemoteEntry>[],
    );

    return AlertDialog(
      key: const Key('remote-path-picker'),
      title: Text(l10n.backupPickPathTitle),
      content: SizedBox(
        width: 460,
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.folder_open,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _path.isEmpty ? '/' : '/$_path',
                    key: const Key('picker-path'),
                    style: theme.textTheme.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  key: const Key('picker-up'),
                  onPressed: _path.isEmpty ? null : _up,
                  child: Text(l10n.backupPickPathUp),
                ),
              ],
            ),
            const Divider(height: 12),
            Expanded(
              child: listing.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('$error', textAlign: TextAlign.center),
                  ),
                ),
                data: (_) => dirs.isEmpty
                    ? Center(
                        child: Text(
                          l10n.backupPickPathEmpty,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView(
                        children: [
                          for (final dir in dirs)
                            ListTile(
                              key: Key('picker-entry-${dir.name}'),
                              dense: true,
                              leading: const Icon(Icons.folder, size: 18),
                              title: Text(dir.name),
                              onTap: () => _enter(dir.name),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('picker-confirm'),
          onPressed: () => Navigator.of(context).pop(_path),
          child: Text(l10n.backupPickPathHere),
        ),
      ],
    );
  }
}
