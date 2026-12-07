import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/reveal_folder.dart';
import '../../progress/application/run_controller.dart';
import '../../remote/application/remote_browser.dart';
import '../application/compress_diff_controller.dart';
import '../application/diff_controller.dart';
import 'compress_diff_view.dart';

class DiffPage extends ConsumerStatefulWidget {
  const DiffPage({super.key, required this.task});

  final Task task;

  @override
  ConsumerState<DiffPage> createState() => _DiffPageState();
}

class _DiffPageState extends ConsumerState<DiffPage> {
  bool _onlyChanges = true;

  void _start() {
    AppLogger.instance.info('ui', 'diff.start', {
      'taskId': widget.task.id,
      'name': widget.task.name,
      'mode': widget.task.mode.name,
    });
    unawaited(ref.read(runControllerProvider.notifier).start(widget.task));
    context.go('/progress');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isCompress = widget.task.mode == TransferMode.compress;
    // 「打开远端路径」只对能落地的目标有意义：WebDAV 跳到应用的远端浏览页，
    // 本机文件夹直接交给资源管理器；局域网目标还没实现浏览，按钮置灰。
    final remote = widget.task.remote;
    final canOpenRemote = remote is WebDavTarget || remote is LocalTarget;
    // 没有差异就没有可执行的东西：按钮直接不出现，和原来底栏的条件一致。
    final canRun =
        !isCompress &&
        (ref.watch(diffProvider(widget.task)).value?.plan.hasChanges ?? false);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.diffTitle(widget.task.name)),
        actions: [
          if (!isCompress) ...[
            IconButton(
              tooltip: l10n.diffOpenLocal,
              icon: const Icon(Icons.folder_open_outlined),
              onPressed: () => _openPath(widget.task.local.path),
            ),
            IconButton(
              tooltip: l10n.diffOpenRemote,
              icon: const Icon(Icons.folder_shared_outlined),
              onPressed: canOpenRemote ? _openRemote : null,
            ),
          ],
          IconButton(
            tooltip: l10n.refresh,
            icon: const Icon(Icons.refresh),
            onPressed: () => isCompress
                ? ref.invalidate(compressDiffProvider(widget.task))
                : ref.invalidate(diffProvider(widget.task)),
          ),
          if (canRun)
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 12),
              child: FilledButton.icon(
                onPressed: _start,
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(l10n.diffStart),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
        ],
      ),
      body: isCompress
          ? CompressDiffBody(task: widget.task)
          : _buildDirectBody(l10n),
    );
  }

  /// 用系统文件管理器打开本地目录；打不开就提示，不拦页面。
  Future<void> _openPath(String path) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      await openFolder(path);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'diff.openFolderFailed',
        error,
        stack,
        {'path': path},
      );
      if (mounted) showAppAlert(context, l10n.diffOpenFailed);
    }
  }

  /// 打开远端路径：本机文件夹交给资源管理器，WebDAV 跳到应用的远端浏览页并
  /// 定位到该设备的目标目录——WebDAV 没有「用资源管理器打开」这回事。
  void _openRemote() {
    switch (widget.task.remote) {
      case LocalTarget(:final path):
        unawaited(_openPath(path));
      case WebDavTarget(:final remoteId, :final path):
        ref.read(remoteBrowserProvider.notifier)
          ..selectRemote(remoteId)
          ..enter(path);
        context.go('/remote');
      case LanTarget():
        break;
    }
  }

  Widget _buildDirectBody(AppLocalizations l10n) {
    final async = ref.watch(diffProvider(widget.task));
    return async.when(
      loading: () => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(l10n.diffScanning),
          ],
        ),
      ),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: l10n.loadFailed,
        body: switch (error) {
          AppError(:final summary) => summary,
          _ => error.toString(),
        },
        actionLabel: l10n.retry,
        onAction: () => ref.invalidate(diffProvider(widget.task)),
      ),
      data: (snapshot) => _DiffBody(
        snapshot: snapshot,
        onlyChanges: _onlyChanges,
        onOnlyChangesChanged: (value) => setState(() => _onlyChanges = value),
        onRefresh: () => ref.invalidate(diffProvider(widget.task)),
      ),
    );
  }
}

class _DiffBody extends StatelessWidget {
  const _DiffBody({
    required this.snapshot,
    required this.onlyChanges,
    required this.onOnlyChangesChanged,
    required this.onRefresh,
  });

  final DiffSnapshot snapshot;
  final bool onlyChanges;
  final ValueChanged<bool> onOnlyChangesChanged;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final plan = snapshot.plan;

    final rows = <_Row>[];
    String? currentGroup;
    final entries = [
      for (final entry in plan.statuses.entries)
        if (!onlyChanges || entry.value != DiffFileStatus.unchanged) entry,
    ]..sort((a, b) => a.key.compareTo(b.key));
    for (final entry in entries) {
      final group = _parentOf(entry.key);
      if (group != currentGroup) {
        currentGroup = group;
        rows.add(_Row.header(group));
      }
      rows.add(_Row.file(entry.key, entry.value));
    }

    return Column(
      children: [
        _StatsBar(snapshot: snapshot),
        SwitchListTile(
          dense: true,
          title: Text(l10n.diffOnlyChanges),
          value: onlyChanges,
          onChanged: onOnlyChangesChanged,
        ),
        const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? EmptyState(
                  icon: Icons.check_circle_outline,
                  title: l10n.diffUpToDateTitle,
                  body: l10n.diffUpToDateBody,
                  actionLabel: l10n.refresh,
                  onAction: onRefresh,
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    if (row.isHeader) {
                      return _GroupHeader(row: row);
                    }
                    return _FileTile(
                      row: row,
                      size: snapshot.sizes[row.path] ?? 0,
                    );
                  },
                ),
        ),
      ],
    );
  }

  static String _parentOf(String path) {
    final index = path.lastIndexOf('/');
    return index < 0 ? '' : path.substring(0, index);
  }
}

class _StatsBar extends StatelessWidget {
  const _StatsBar({required this.snapshot});

  final DiffSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plan = snapshot.plan;
    final chips = <Widget>[
      _StatChip(
        label: l10n.diffAdded(plan.added),
        color: Colors.green.shade700,
      ),
      _StatChip(
        label: l10n.diffModified(plan.modified),
        color: Colors.blue.shade700,
      ),
      _StatChip(
        label: l10n.diffDeleted(plan.deleteCount),
        color: theme.colorScheme.error,
      ),
      _StatChip(
        label: l10n.diffUnchanged(plan.unchanged),
        color: theme.colorScheme.onSurfaceVariant,
      ),
      if (!snapshot.direction.deletesExtras && plan.extrasKept > 0)
        _StatChip(
          label: l10n.diffExtrasKept(plan.extrasKept),
          color: theme.colorScheme.outline,
        ),
      if (snapshot.excludedFiles > 0)
        _StatChip(
          label: l10n.diffExcluded(snapshot.excludedFiles),
          color: theme.colorScheme.outline,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Wrap(spacing: 8, runSpacing: 8, children: chips),
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(31),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}

class _Row {
  const _Row.header(this.path) : status = null;

  const _Row.file(this.path, DiffFileStatus this.status);

  final String path;
  final DiffFileStatus? status;

  bool get isHeader => status == null;
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.row});

  final _Row row;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Row(
        children: [
          Icon(
            Icons.folder_outlined,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              row.path.isEmpty ? '/' : row.path,
              style: theme.textTheme.titleSmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({required this.row, required this.size});

  final _Row row;
  final int size;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final status = row.status!;
    final (icon, color) = switch (status) {
      DiffFileStatus.added => (Icons.add_circle_outline, Colors.green.shade700),
      DiffFileStatus.modified => (Icons.edit_outlined, Colors.blue.shade700),
      DiffFileStatus.deleted => (
        Icons.remove_circle_outline,
        theme.colorScheme.error,
      ),
      DiffFileStatus.extraKept => (Icons.link_off, theme.colorScheme.outline),
      DiffFileStatus.unchanged => (
        Icons.insert_drive_file_outlined,
        theme.colorScheme.onSurfaceVariant,
      ),
    };
    final hint = switch (status) {
      DiffFileStatus.deleted => ' · ${l10n.diffDeleteHint}',
      DiffFileStatus.extraKept => ' · ${l10n.diffExtraKeptHint}',
      _ => '',
    };
    final name = row.path.substring(row.path.lastIndexOf('/') + 1);
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color, size: 20),
      title: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium,
      ),
      subtitle: Text('${formatBytes(size)}$hint'),
    );
  }
}
