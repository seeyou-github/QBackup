import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/compress_task_planner.dart';
import '../../../domain/security/zip_password.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/reveal_folder.dart';
import '../../compress_settings/presentation/password_prompt_dialog.dart';
import '../application/compress_task_detail_controller.dart';

/// 压缩任务详情：先比对，再决定压什么。
///
/// 表格一行 = 一个一级子文件夹。行里能展开看到「只变动的文件」；
/// 状态与操作直接来自 [CompressRowStatus]/[CompressRowAction]，
/// 界面不重新判断任何东西。
class CompressTaskDetailPage extends ConsumerStatefulWidget {
  const CompressTaskDetailPage({
    super.key,
    required this.task,
    this.controller,
  });

  final Task task;

  /// 已加载好的控制器；测试注入用，正常进入页面时为 null（页面自己建）。
  final CompressTaskDetailController? controller;

  @override
  ConsumerState<CompressTaskDetailPage> createState() =>
      _CompressTaskDetailPageState();
}

class _CompressTaskDetailPageState
    extends ConsumerState<CompressTaskDetailPage> {
  CompressTaskDetailController? _controller;

  /// 只有页面自己建的控制器才由页面销毁；外部注入的归调用方管。
  bool _ownsController = false;
  final Set<String> _expanded = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    final injected = widget.controller;
    if (injected != null) {
      injected.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _controller = injected);
      return;
    }
    final store = await ref.read(compressTaskSnapshotStoreProvider.future);
    final runService = await ref.read(localCompressRunServiceProvider.future);
    final globalExcludes = await ref.read(globalExcludesProvider.future);
    if (!mounted) return;
    final controller = CompressTaskDetailController(
      task: widget.task,
      snapshotStore: store,
      runService: runService,
      globalExcludes: globalExcludes,
      scan: ref.read(compressScanProvider),
      hasher: ref.read(compressHasherProvider),
    );
    controller.addListener(() {
      if (mounted) setState(() {});
    });
    setState(() {
      _controller = controller;
      _ownsController = true;
    });
    await controller.load();
  }

  @override
  void dispose() {
    if (_ownsController) _controller?.dispose();
    super.dispose();
  }

  Future<void> _openFolder(String path) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      await openFolder(path);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'compress.openFolderFailed',
        error,
        stack,
        {'path': path},
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.compressOpenFailed)));
      }
    }
  }

  Future<void> _run({CompressRow? only}) async {
    final controller = _controller;
    if (controller == null) return;
    final config = widget.task.compress;
    String? password;
    if (config != null && config.hasEncryption) {
      final spec = config.password;
      if (spec != null && spec.isValid) {
        password = await PasswordPromptDialog.show(
          context,
          ZipPasswordGate(spec: spec),
        );
        if (password == null || !mounted) return;
      }
    }
    final l10n = AppLocalizations.of(context)!;
    final outcome = await controller.run(password: password, only: only);
    // 成功不弹底部提示（状态已经直接落在表格里）；失败必须让人看见。
    if (!mounted || outcome == null || outcome.ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.compressDetailFailed(outcome.failed.length))),
    );
  }

  /// 窄屏（手机）上顶栏放不下四个带文字的按钮，退化成图标 + tooltip。
  bool get _compact => MediaQuery.sizeOf(context).width < 720;

  Widget _topAction({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    if (_compact) {
      return IconButton(
        key: key,
        tooltip: label,
        icon: Icon(icon, size: 20),
        onPressed: onPressed,
      );
    }
    return TextButton.icon(
      key: key,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = _controller;
    final plan = controller?.plan;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.task.name, overflow: TextOverflow.ellipsis),
        actions: [
          _topAction(
            key: const Key('compress-detail-open-source'),
            icon: Icons.folder_open,
            label: l10n.compressDetailOpenSource,
            onPressed: () => _openFolder(widget.task.local.path),
          ),
          _topAction(
            key: const Key('compress-detail-open-archive'),
            icon: Icons.folder_zip_outlined,
            label: l10n.compressDetailOpenArchive,
            onPressed: () =>
                _openFolder(widget.task.compress?.outputPath ?? ''),
          ),
          _topAction(
            key: const Key('compress-detail-redetect'),
            icon: Icons.refresh,
            label: l10n.compressDetailRedetect,
            onPressed:
                controller == null || controller.loading || controller.running
                ? null
                : controller.load,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FilledButton(
              key: const Key('compress-detail-run'),
              onPressed:
                  controller == null ||
                      controller.loading ||
                      controller.running ||
                      plan == null ||
                      !plan.hasWork
                  ? null
                  : () => _run(),
              child: Text(
                controller?.running ?? false
                    ? l10n.compressDetailRunning
                    : l10n.compressDetailRun,
              ),
            ),
          ),
        ],
      ),
      body: _buildBody(l10n, controller),
    );
  }

  Widget _buildBody(
    AppLocalizations l10n,
    CompressTaskDetailController? controller,
  ) {
    // 不再显示整页加载动画：进页面就有表头，行随比对逐条追加。
    if (controller == null) return const SizedBox.shrink();
    if (controller.errorCode != null && controller.plan == null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: l10n.loadFailed,
        body: controller.errorCode!,
        actionLabel: l10n.retry,
        onAction: controller.load,
      );
    }
    final plan = controller.plan;
    if (plan == null) return const SizedBox.shrink();
    if (plan.rows.isEmpty && !controller.loading) {
      return EmptyState(
        icon: Icons.folder_off_outlined,
        title: l10n.compressDetailEmptyTitle,
        body: l10n.compressDetailEmptyBody,
        actionLabel: l10n.compressDetailRedetect,
        onAction: controller.load,
      );
    }

    return Column(
      children: [
        _SummaryBar(plan: plan, firstRun: controller.firstRun),
        if (controller.running || controller.loading)
          _ProgressStrip(controller: controller, l10n: l10n),
        const Divider(height: 1),
        _TableHeader(l10n: l10n, compact: _compact),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: plan.rows.length,
            itemBuilder: (context, index) =>
                _buildRow(l10n, controller, plan.rows[index], index),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(
    AppLocalizations l10n,
    CompressTaskDetailController controller,
    CompressRow row,
    int index,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = _compact;
    final statusWidth = compact ? 92.0 : 116.0;
    final actionWidth = compact ? 88.0 : 112.0;
    final expanded = _expanded.contains(row.rootRelPath);
    final result = controller.results[row.rootRelPath];
    // 只有正在处理的那一行显示「进行中」，其余待办行保持原状态。
    final running =
        controller.running && controller.currentRoot == row.rootRelPath;

    return Column(
      key: Key('compress-row-${row.rootRelPath}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: Key('compress-row-toggle-${row.rootRelPath}'),
          onTap: () => setState(() {
            if (!_expanded.remove(row.rootRelPath)) {
              _expanded.add(row.rootRelPath);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: compact ? 28 : 44,
                  child: Row(
                    children: [
                      Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      if (!compact) ...[
                        const SizedBox(width: 2),
                        Text(
                          '${index + 1}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    row.rootRelPath,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      decoration: row.status == CompressRowStatus.folderDeleted
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                ),
                Expanded(flex: 3, child: _archivesCell(theme, l10n, row)),
                SizedBox(
                  width: statusWidth,
                  child: _statusChip(theme, l10n, row.status, running),
                ),
                SizedBox(
                  width: actionWidth,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _actionButton(l10n, controller, row),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded) _changesList(l10n, theme, row, result),
        const Divider(height: 1),
      ],
    );
  }

  Widget _archivesCell(
    ThemeData theme,
    AppLocalizations l10n,
    CompressRow row,
  ) {
    // 只列**真实存在**的包。规划里那些还没产出的包（新增/待压缩）写成
    // `Xxx.zip [0 B]` 会让人以为已经有包了，0 B 还像是个空包；这种行直接
    // 显示「无」，包名在「一级子文件夹」列已经能看出来。
    final present = [
      for (final archive in row.archives)
        if (archive.exists) archive,
    ];
    if (present.isEmpty) {
      return Text(
        l10n.compressArchiveNone,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final archive in present)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  '${archive.name} [${formatBytes(archive.size)}]',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: archive.changed || !archive.exists
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              ),
              if (archive.hot)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.local_fire_department_outlined,
                    size: 12,
                    color: theme.colorScheme.tertiary,
                  ),
                ),
              if (archive.encrypted)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.lock_outline,
                    size: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _statusChip(
    ThemeData theme,
    AppLocalizations l10n,
    CompressRowStatus status,
    bool running,
  ) {
    if (running) {
      return Row(
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 6),
          Text(l10n.compressDetailRunning, style: theme.textTheme.bodySmall),
        ],
      );
    }
    final (label, color) = switch (status) {
      CompressRowStatus.unchanged => (
        l10n.compressStatusUnchanged,
        theme.colorScheme.onSurfaceVariant,
      ),
      CompressRowStatus.added => (
        l10n.compressStatusAdded,
        theme.colorScheme.error,
      ),
      CompressRowStatus.modified => (
        l10n.compressStatusModified,
        theme.colorScheme.error,
      ),
      CompressRowStatus.archiveMissing => (
        l10n.compressStatusArchiveMissing,
        theme.colorScheme.error,
      ),
      CompressRowStatus.folderDeleted => (
        l10n.compressStatusFolderDeleted,
        theme.colorScheme.error,
      ),
    };
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _actionButton(
    AppLocalizations l10n,
    CompressTaskDetailController controller,
    CompressRow row,
  ) {
    if (row.action == CompressRowAction.none) return const SizedBox.shrink();
    final label = switch (row.action) {
      CompressRowAction.compress => l10n.compressActionCompress,
      CompressRowAction.recompress => l10n.compressActionRecompress,
      CompressRowAction.deleteArchive => l10n.compressActionDeleteArchive,
      CompressRowAction.none => '',
    };
    return TextButton(
      key: Key('compress-row-action-${row.rootRelPath}'),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: controller.running || controller.loading
          ? null
          : () => _run(only: row),
      child: Text(label),
    );
  }

  Widget _changesList(
    AppLocalizations l10n,
    ThemeData theme,
    CompressRow row,
    Object? result,
  ) {
    final scheme = theme.colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest.withAlpha(40),
      padding: const EdgeInsets.fromLTRB(56, 8, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row.changes.isEmpty
                ? l10n.compressDetailNoChanges
                : l10n.compressDetailChangedFiles(row.changes.length),
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          for (final change in row.changes)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                children: [
                  Icon(
                    switch (change.status) {
                      CompressFileChangeStatus.added =>
                        Icons.add_circle_outline,
                      CompressFileChangeStatus.modified => Icons.edit_outlined,
                      CompressFileChangeStatus.deleted =>
                        Icons.remove_circle_outline,
                    },
                    size: 14,
                    color: switch (change.status) {
                      CompressFileChangeStatus.added => scheme.primary,
                      CompressFileChangeStatus.modified => scheme.tertiary,
                      CompressFileChangeStatus.deleted => scheme.error,
                    },
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      change.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          if (row.status == CompressRowStatus.archiveMissing &&
              row.changes.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                l10n.compressDetailArchiveMissingHint,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

class _SummaryBar extends StatelessWidget {
  const _SummaryBar({required this.plan, required this.firstRun});

  final CompressTaskPlan plan;
  final bool firstRun;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.compressDetailSummary(plan.compressCount, plan.deleteCount),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: plan.hasWork
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (firstRun)
            Flexible(
              child: Text(
                l10n.compressDetailFirstRun,
                textAlign: TextAlign.right,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.l10n, this.compact = false});

  final AppLocalizations l10n;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Container(
      color: theme.colorScheme.surfaceContainerHighest.withAlpha(60),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(
        children: [
          SizedBox(
            width: compact ? 28 : 44,
            child: Text(compact ? '' : l10n.compressColumnIndex, style: style),
          ),
          Expanded(flex: 3, child: Text(l10n.compressColumnRoot, style: style)),
          Expanded(
            flex: 3,
            child: Text(l10n.compressColumnArchive, style: style),
          ),
          SizedBox(
            width: compact ? 92 : 116,
            child: Text(l10n.compressColumnStatus, style: style),
          ),
          SizedBox(
            width: compact ? 88 : 112,
            child: Text(l10n.compressColumnAction, style: style),
          ),
        ],
      ),
    );
  }
}

/// 进度条：压缩时显示当前处理的文件夹，比对时显示「x/y」。
///
/// 执行完到列表状态刷新之间，控制器会重新逐根比对；这段时间也走这里，
/// 用户能看到「正在与快照对比 3/8」，而不是只看到旧状态。
class _ProgressStrip extends StatelessWidget {
  const _ProgressStrip({required this.controller, required this.l10n});

  final CompressTaskDetailController controller;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = controller.running;
    final label = running
        ? [
            l10n.compressDetailRunning,
            if (controller.currentLabel.isNotEmpty) controller.currentLabel,
          ].join(' · ')
        : l10n.compressDetailComparing(
            controller.loadingDone,
            controller.loadingTotal,
          );
    return Column(
      children: [
        if (running)
          LinearProgressIndicator(
            value: controller.progress > 0 ? controller.progress : null,
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              key: const Key('compress-detail-progress-label'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
