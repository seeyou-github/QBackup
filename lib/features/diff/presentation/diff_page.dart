import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/button_spinner.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/file_tree.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/diff_planner.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/go_to_progress.dart';
import '../../common/reveal_folder.dart';
import '../../common/task_run.dart';
import '../../tasks/application/task_run_result.dart';
import '../../progress/application/task_queue_controller.dart';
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 同步任务点卡片即进差异页（任务详情）：进入后清掉卡片执行按钮下方的
      // 任何结果提示（成功/失败/取消等），返回列表不再挂着旧文字。
      ref.read(taskRunResultsProvider.notifier).clear(widget.task.id);
    });
  }

  Future<void> _start() async {
    AppLogger.instance.info('ui', 'diff.start', {
      'taskId': widget.task.id,
      'name': widget.task.name,
      'mode': widget.task.mode.name,
    });
    // 交给任务队列：同一时刻只跑一个任务，排在后面等前一个结束。
    // 加密任务先过口令框，确认真的入队了再切页；用户取消就留在差异页。
    final submitted = await enqueueTaskFromCard(
      ref,
      widget.task,
      context: context,
    );
    if (!mounted || !submitted) return;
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
    // 压缩分支的扫描状态由它自己的 provider 管；顶栏刷新按钮与主体一起打转。
    final scanning = isCompress
        ? ref.watch(
            compressDiffProvider(widget.task)
                .select((value) => value.isLoading),
          )
        : (diffAsync?.isLoading ?? false);
    // 已入队仍在等待：按钮显示「已在队列」并置灰，而不是还能重复入队。
    final queued = ref.watch(
      taskQueueProvider.select((queue) {
        final item = queue.itemOfTask(widget.task.id);
        return item != null && item.status == TaskQueueStatus.waiting;
      }),
    );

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
              onPressed: canOpenRemote ? () => unawaited(_openRemote()) : null,
            ),
          ],
          IconButton(
            tooltip: l10n.refresh,
            icon: scanning
                ? const ButtonSpinner(size: 18)
                : const Icon(Icons.refresh),
            onPressed: scanning
                ? null
                : () => isCompress
                      ? ref.invalidate(compressDiffProvider(widget.task))
                      : ref.invalidate(diffProvider(widget.task)),
          ),
          if (canRun)
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 12),
              child: FilledButton.icon(
                onPressed: queued ? null : _start,
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(queued ? l10n.taskQueued : l10n.diffStart),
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

  /// 快照缺失的出路。
  ///
  /// 两条路：接管现有内容作为基准（不传不删，随后预览再执行）；或清空目标端
  /// （保留 `.qbackup/`）按首次同步重来。「取消」就是什么都不做。
  Future<void> _resolveSnapshotMissing() async {
    final l10n = AppLocalizations.of(context)!;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.loadFailed),
        content: SingleChildScrollView(
          child: Text(
            '${l10n.snapshotMissing}\n\n'
            '${l10n.snapshotAdoptConfirm}\n\n'
            '${l10n.snapshotMissingConfirm}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.cancel),
          ),
          TextButton(
            key: const Key('snapshot-missing-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop('clear'),
            child: Text(l10n.snapshotMissingAction),
          ),
          FilledButton(
            key: const Key('snapshot-missing-adopt'),
            onPressed: () => Navigator.of(dialogContext).pop('adopt'),
            child: Text(l10n.snapshotAdoptAction),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    try {
      if (choice == 'adopt') {
        await adoptTargetAsSnapshot(ref, widget.task);
      } else {
        await clearSnapshotMissingTarget(ref, widget.task);
      }
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'diff.snapshotMissing.resolveFailed',
        error,
        stack,
        {'taskId': widget.task.id, 'choice': choice},
      );
      if (!mounted) return;
      await showAppAlert(
        context,
        error is AppError ? error.summary : error.toString(),
      );
      return;
    }
    ref.invalidate(diffProvider(widget.task));
  }

  /// 快照缺失时按「远端与本地文件一致」的前提，在本地创建同步快照。
  ///
  /// 复用接管逻辑：扫描源端文件（上传方向扫本地、下载方向扫远端），只记
  /// 大小与修改时间作为基准，不传输也不删除。
  Future<void> _createLocalSnapshot() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.snapshotCreateLocalAction),
        content: Text(l10n.snapshotCreateLocalConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('snapshot-create-local-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.alertOk),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await adoptTargetAsSnapshot(ref, widget.task);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'diff.snapshotMissing.createLocalFailed',
        error,
        stack,
        {'taskId': widget.task.id},
      );
      if (!mounted) return;
      await showAppAlert(
        context,
        error is AppError ? error.summary : error.toString(),
      );
      return;
    }
    ref.invalidate(diffProvider(widget.task));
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

  /// 打开远端路径：本机文件夹交给系统文件管理器；WebDAV 直接跳到「远端」页，
  /// 切到对应设备并进入对应目录，不再弹框只给用户看一串路径。
  Future<void> _openRemote() async {
    switch (widget.task.remote) {
      case LocalTarget(:final path):
        await _openPath(path);
      case WebDavTarget(:final remoteId, :final path):
        // 先把设备与目录写进浏览器状态，RemotePage 一进页面就显示目标目录。
        final browser = ref.read(remoteBrowserProvider.notifier);
        browser.selectRemote(remoteId);
        browser.enter(PathUtils.normalize(path));
        // 与「开始执行」跳进度页同理：先关掉压在任务分支上的详情页，等分支
        // 栈更新完再切分支，否则详情页会残留在任务分支里。
        final router = GoRouter.of(context);
        if (router.canPop()) {
          router.pop();
          await SchedulerBinding.instance.endOfFrame;
        }
        router.go('/remote');
      case LanTarget():
        break;
    }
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
      error: (error, _) {
        // 快照缺失有专门出路：只有它能给出「清空目标端并重新开始」这个动作，
        // 其它错误一律只给「重试」——重试对快照缺失没有任何帮助。
        if (error is AppError && error.code == 'snapshot.missing') {
          return EmptyState(
            icon: Icons.error_outline,
            title: l10n.loadFailed,
            body: l10n.snapshotMissing,
            actionLabel: l10n.snapshotMissingAction,
            onAction: () => unawaited(_resolveSnapshotMissing()),
            secondaryActionLabel: l10n.snapshotCreateLocalAction,
            onSecondaryAction: () => unawaited(_createLocalSnapshot()),
          );
        }
        return EmptyState(
          icon: Icons.error_outline,
          title: l10n.loadFailed,
          body: switch (error) {
            AppError(:final summary) => summary,
            _ => error.toString(),
          },
          actionLabel: l10n.retry,
          onAction: () => ref.invalidate(diffProvider(widget.task)),
        );
      },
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

  /// 已放出的行数：几万个变动全摊出来，滚动条会失去意义（也让人找不到头），
  /// 先给一页，点「加载更多」再放。
  int _revealed = _pageSize;

  static const _pageSize = 100;

  @override
  void didUpdateWidget(covariant _DiffBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 重新扫描过：行集合变了，回到第一页。
    if (!identical(oldWidget.snapshot, widget.snapshot)) _revealed = _pageSize;
  }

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
    final shown = lines.length > _revealed ? _revealed : lines.length;
    final hasMore = lines.length > shown;
    return ListView.builder(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      itemCount: shown + (hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= shown) {
          return FileTreeLoadMoreRow(
            key: const Key('diff-load-more'),
            remaining: lines.length - shown,
            onPressed: () => setState(() => _revealed += _pageSize),
          );
        }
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
      // 内容指纹确认未变，只是 mtime 变了：不传也不删，单独标出来，
      // 否则用户看到「0 个上传」却跑了很久会以为卡死。
      DiffFileStatus.timestampOnly => (
        Icons.schedule_outlined,
        scheme.onSurfaceVariant,
        l10n.diffTagTimestampOnly,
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
