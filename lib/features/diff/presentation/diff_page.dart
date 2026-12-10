import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/file_tree.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/go_to_progress.dart';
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
  void _start() {
    AppLogger.instance.info('ui', 'diff.start', {
      'taskId': widget.task.id,
      'name': widget.task.name,
      'mode': widget.task.mode.name,
    });
    unawaited(ref.read(runControllerProvider.notifier).start(widget.task));
    // 详情页是压在「同步」分支上的子路由：先弹掉它再切到进度页，否则切回
    // 「同步」时又回到这张详情页（时序细节见 goToProgress）。
    unawaited(goToProgress(context));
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
    // 压缩模式有自己的 provider，别在这里触发直连模式的扫描（会直接报错）。
    final diffAsync = isCompress ? null : ref.watch(diffProvider(widget.task));
    // 没有差异就没有可执行的东西；刷新扫描期间旧计划已过期，也不能点执行。
    final canRun =
        diffAsync != null &&
        !diffAsync.isLoading &&
        (diffAsync.value?.plan.hasChanges ?? false);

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
      // 默认 skipLoadingOnRefresh 会拿旧数据渲染，刷新扫描期间页面毫无提示。
      skipLoadingOnRefresh: false,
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
        onRefresh: () => ref.invalidate(diffProvider(widget.task)),
      ),
    );
  }
}

/// 差异列表：按目录层级摊成一棵可折叠的文件树。
///
/// 只列**变了的**文件：差异页要回答的就是「这次会动什么」，没变的文件混在
/// 里面只会把真正的变动淹掉，所以不再提供「显示全部」的开关。
class _DiffBody extends StatefulWidget {
  const _DiffBody({required this.snapshot, required this.onRefresh});

  final DiffSnapshot snapshot;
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

    final root = buildFileTree<DiffFileStatus>({
      // 未变的文件不进树：差异页只回答「这次会动什么」。
      for (final entry in plan.statuses.entries)
        if (entry.value != DiffFileStatus.unchanged) entry.key: entry.value,
    });
    final lines = flattenFileTree(root, _collapsed);

    if (lines.isEmpty) {
      return EmptyState(
        icon: Icons.check_circle_outline,
        title: l10n.diffUpToDateTitle,
        body: l10n.diffUpToDateBody,
        actionLabel: l10n.refresh,
        onAction: widget.onRefresh,
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      itemCount: lines.length,
      itemBuilder: (context, index) {
        final line = lines[index];
        return _DiffRow(
          node: line.node,
          depth: line.depth,
          size: snapshot.sizes[line.node.path] ?? 0,
          collapsed: _collapsed.contains(line.node.path),
          onToggle: () => _toggle(line.node.path),
        );
      },
    );
  }

  void _toggle(String path) => setState(() {
    if (!_collapsed.remove(path)) _collapsed.add(path);
  });
}

class _DiffRow extends StatelessWidget {
  const _DiffRow({
    required this.node,
    required this.depth,
    required this.size,
    required this.collapsed,
    required this.onToggle,
  });

  final FileTreeNode<DiffFileStatus> node;
  final int depth;
  final int size;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final key = Key('diff-tree-${node.path}');

    if (!node.isFile) {
      return FileTreeRow(
        key: key,
        name: node.name,
        depth: depth,
        isDirectory: true,
        collapsed: collapsed,
        onTap: onToggle,
      );
    }

    // 三种「变了」的状态各占一个颜色：新增绿、修改红、删除灰（文字再加删除线）。
    // 颜色口径与进度页「任务详情」的明细树共用同一套（见 FileTreeRow）。
    final (icon, color, tag) = switch (node.data!) {
      DiffFileStatus.added => (
        Icons.add_circle_outline,
        fileTreeAddedColor(theme),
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
    return FileTreeRow(
      key: key,
      name: node.name,
      depth: depth,
      isDirectory: false,
      icon: icon,
      color: color,
      sizeText: formatBytes(size),
      tag: tag,
      strikethrough: node.data == DiffFileStatus.deleted,
    );
  }
}
