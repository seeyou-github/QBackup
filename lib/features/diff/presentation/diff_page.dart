import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/reveal_folder.dart';
import '../../progress/application/run_controller.dart';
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
    // 「打开远端路径」只对能落地的目标有意义：本机文件夹交给资源管理器，
    // WebDAV 没有「用资源管理器打开」这回事，弹框把路径列出来；局域网目标
    // 还没实现浏览，按钮置灰。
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

  /// 打开远端路径：本机文件夹交给资源管理器；WebDAV 用弹框列出设备与路径。
  void _openRemote() {
    switch (widget.task.remote) {
      case LocalTarget(:final path):
        unawaited(_openPath(path));
      case WebDavTarget(:final remoteId, :final path):
        unawaited(_showRemotePath(remoteId, path));
      case LanTarget():
        break;
    }
  }

  /// WebDAV 的「远端路径」没法交给资源管理器，弹框把设备名与路径摆出来（路径可
  /// 选中复制）。设备名要等一次查询，拿不到就退回设备 id。
  Future<void> _showRemotePath(String remoteId, String path) async {
    var device = remoteId;
    try {
      final remotes = await ref.read(remotesProvider.future);
      for (final remote in remotes) {
        if (remote.id == remoteId) {
          device = remote.name;
          break;
        }
      }
    } on Object {
      // 查不到设备就用 id 显示，不拦提示。
    }
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(Icons.cloud_outlined, color: scheme.primary),
        title: Text(l10n.diffRemotePathTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${l10n.diffRemotePathDevice} · $device', style: muted),
            const SizedBox(height: 6),
            SelectableText(
              path.isEmpty ? '/' : path,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
        ),
        actions: [
          FilledButton(
            key: const Key('diff-remote-path-ok'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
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

/// 差异列表：按目录层级摊成一棵可折叠的文件树。
class _DiffBody extends StatefulWidget {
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
  State<_DiffBody> createState() => _DiffBodyState();
}

class _DiffBodyState extends State<_DiffBody> {
  /// 折叠起来的目录路径。默认全展开：差异页一进来就该看到「变了哪些文件」，
  /// 让人一下一下点开反而是负担。
  final Set<String> _collapsed = <String>{};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final snapshot = widget.snapshot;
    final plan = snapshot.plan;

    final root = _TreeNode.dir('', '');
    for (final entry in plan.statuses.entries) {
      if (widget.onlyChanges && entry.value == DiffFileStatus.unchanged) {
        continue;
      }
      _insert(root, entry.key, entry.value);
    }
    final rows = <_FlatRow>[];
    _flatten(root, 0, rows);

    return Column(
      children: [
        SwitchListTile(
          dense: true,
          title: Text(l10n.diffOnlyChanges),
          value: widget.onlyChanges,
          onChanged: widget.onOnlyChangesChanged,
        ),
        const Divider(height: 1),
        Expanded(
          child: rows.isEmpty
              ? EmptyState(
                  icon: Icons.check_circle_outline,
                  title: l10n.diffUpToDateTitle,
                  body: l10n.diffUpToDateBody,
                  actionLabel: l10n.refresh,
                  onAction: widget.onRefresh,
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(top: 4, bottom: 12),
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final node = row.node;
                    return _DiffRow(
                      node: node,
                      depth: row.depth,
                      size: snapshot.sizes[node.path] ?? 0,
                      collapsed: _collapsed.contains(node.path),
                      onToggle: () => _toggle(node.path),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _toggle(String path) => setState(() {
    if (!_collapsed.remove(path)) _collapsed.add(path);
  });

  /// 把一条相对路径挂进树里：中间缺失的目录边建边下。
  static void _insert(_TreeNode root, String path, DiffFileStatus status) {
    final segments = path.split('/');
    var node = root;
    var prefix = '';
    for (var i = 0; i < segments.length - 1; i++) {
      prefix = prefix.isEmpty ? segments[i] : '$prefix/${segments[i]}';
      final dirPath = prefix;
      final name = segments[i];
      final existing = node.children[name];
      node = existing ?? (node.children[name] = _TreeNode.dir(name, dirPath));
    }
    final name = segments.last;
    node.children[name] = _TreeNode.file(name, path, status);
  }

  void _flatten(_TreeNode node, int depth, List<_FlatRow> out) {
    for (final child in node.sorted) {
      out.add(_FlatRow(child, depth));
      if (!child.isFile && !_collapsed.contains(child.path)) {
        _flatten(child, depth + 1, out);
      }
    }
  }
}

/// 树里的一项：目录只有子节点，文件才有状态。
class _TreeNode {
  _TreeNode.dir(this.name, this.path) : status = null;

  _TreeNode.file(this.name, this.path, DiffFileStatus this.status);

  final String name;

  /// 相对任务根的路径；根自己的路径是空串。
  final String path;
  final DiffFileStatus? status;
  final Map<String, _TreeNode> children = {};

  bool get isFile => status != null;

  /// 目录在前、文件在后，同类按名字排——和资源管理器的习惯一致。
  List<_TreeNode> get sorted {
    final list = children.values.toList()
      ..sort((a, b) {
        if (a.isFile != b.isFile) return a.isFile ? 1 : -1;
        return a.name.compareTo(b.name);
      });
    return list;
  }
}

class _FlatRow {
  const _FlatRow(this.node, this.depth);

  final _TreeNode node;
  final int depth;
}

class _DiffRow extends StatelessWidget {
  const _DiffRow({
    required this.node,
    required this.depth,
    required this.size,
    required this.collapsed,
    required this.onToggle,
  });

  final _TreeNode node;
  final int depth;
  final int size;
  final bool collapsed;
  final VoidCallback onToggle;

  /// 缩进：每层 18，外加一个 [leadingWidth] 让展开箭头与文件图标各自对齐。
  static const double _step = 18;
  static const double _leading = 22;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final indent = 12.0 + depth * _step;

    if (!node.isFile) {
      return InkWell(
        key: Key('diff-tree-${node.path}'),
        onTap: onToggle,
        child: Padding(
          padding: EdgeInsets.fromLTRB(indent, 7, 12, 7),
          child: Row(
            children: [
              Icon(
                collapsed ? Icons.chevron_right : Icons.expand_more,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 2),
              Icon(Icons.folder_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final status = node.status!;
    // 三种「变了」的状态各占一个颜色：新增绿、修改红、删除灰（文字再加删除线）。
    // 绿色在深色底上用浅一档，否则 shade700 压得太暗；红色直接借主题的 error，
    // 深浅两套都已经是可读的红。
    final green = theme.brightness == Brightness.dark
        ? Colors.green.shade400
        : Colors.green.shade700;
    final (icon, color, tag) = switch (status) {
      DiffFileStatus.added => (
        Icons.add_circle_outline,
        green,
        l10n.diffTagAdded,
      ),
      DiffFileStatus.modified => (
        Icons.edit_outlined,
        scheme.error,
        l10n.diffTagModified,
      ),
      DiffFileStatus.deleted => (
        Icons.remove_circle_outline,
        scheme.onSurfaceVariant,
        l10n.diffTagDeleted,
      ),
      DiffFileStatus.extraKept => (
        Icons.link_off,
        scheme.outline,
        l10n.diffTagKept,
      ),
      DiffFileStatus.unchanged => (
        Icons.insert_drive_file_outlined,
        scheme.onSurfaceVariant,
        null,
      ),
    };
    return Padding(
      key: Key('diff-tree-${node.path}'),
      padding: EdgeInsets.fromLTRB(indent + _leading, 6, 12, 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              node.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                // 只有真变了的文件才染色；未变的留在默认前景色上当背景。
                color: status == DiffFileStatus.unchanged ? null : color,
                decoration: status == DiffFileStatus.deleted
                    ? TextDecoration.lineThrough
                    : null,
                decorationColor: color,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            formatBytes(size),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (tag != null) ...[
            const SizedBox(width: 8),
            _StatusTag(label: tag, color: color),
          ],
        ],
      ),
    );
  }
}

/// 行尾的状态标签：浅色底 + 同色文字，和行内文件名同色系。
class _StatusTag extends StatelessWidget {
  const _StatusTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(31),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}
