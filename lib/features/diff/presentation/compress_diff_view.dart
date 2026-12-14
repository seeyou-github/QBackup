import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/file_tree.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/compress_planner.dart';
import '../../../domain/security/zip_password.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../compress_settings/presentation/password_prompt_dialog.dart';
import '../../compress_tasks/application/compress_task_runner.dart';
import '../../common/go_to_progress.dart';
import '../application/compress_diff_controller.dart';
import '../compress_diff.dart';

/// 压缩模式的差异页主体：自带加载/错误态与「仅显示待重建」开关。
class CompressDiffBody extends ConsumerStatefulWidget {
  const CompressDiffBody({super.key, required this.task});

  final Task task;

  @override
  ConsumerState<CompressDiffBody> createState() => _CompressDiffBodyState();
}

class _CompressDiffBodyState extends ConsumerState<CompressDiffBody> {
  bool _onlyRebuild = true;

  Future<void> _start() async {
    // 和任务卡片、详情页共用同一条链路（CompressTaskRunner → 详情页那套逐行
    // 比对与执行）。走老管线（RunController → CompressRunService）会按另一份
    // 口径重算一遍，散文件复制也只在新区有实现。
    //
    // 口令按需索取：扫完确认真有加密产物要重建才弹框，没变动就不打扰。
    final runner = ref.read(compressTaskRunnerProvider.notifier);
    unawaited(
      runner.run(
        widget.task,
        requestPassword: () async {
          if (!mounted) return null;
          final spec = widget.task.compress?.password;
          if (spec == null || !spec.isValid) return null;
          return PasswordPromptDialog.show(
            context,
            ZipPasswordGate(spec: spec),
          );
        },
      ),
    );
    if (!mounted) return;
    // 与同步差异页一致：先把压在「压缩」分支上的详情页弹掉再切到进度页，
    // 否则切回「压缩」时又回到这张详情页（时序细节见 goToProgress）。
    unawaited(goToProgress(context));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final async = ref.watch(compressDiffProvider(widget.task));

    return async.when(
      // 刷新时保留旧数据会让人以为「没在扫描」，和直连差异页保持一致。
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
        onAction: () => ref.invalidate(compressDiffProvider(widget.task)),
      ),
      data: (diff) => CompressDiffView(
        diff: diff,
        onlyRebuild: _onlyRebuild,
        onOnlyRebuildChanged: (value) => setState(() => _onlyRebuild = value),
        onRefresh: () => ref.invalidate(compressDiffProvider(widget.task)),
        onStart: _start,
      ),
    );
  }
}

/// 压缩差异视图：按产物分组列出变化，并标注每个产物为何重建。
class CompressDiffView extends StatefulWidget {
  const CompressDiffView({
    super.key,
    required this.diff,
    required this.onlyRebuild,
    required this.onOnlyRebuildChanged,
    required this.onRefresh,
    required this.onStart,
  });

  final CompressDiff diff;
  final bool onlyRebuild;
  final ValueChanged<bool> onOnlyRebuildChanged;
  final VoidCallback onRefresh;
  final VoidCallback onStart;

  @override
  State<CompressDiffView> createState() => _CompressDiffViewState();
}

class _CompressDiffViewState extends State<CompressDiffView> {
  /// 每个分组已放出多少行；键是产物名，末尾的「旧产物 / 孤儿改动」单独一档。
  final Map<String, int> _revealed = {};

  /// 一组一页放多少行。
  static const _pageSize = 100;

  static const _staleGroup = '\u0000stale';

  int _revealedOf(String group) => _revealed[group] ?? _pageSize;

  void _loadMore(String group, int visible) =>
      setState(() => _revealed[group] = visible + _pageSize);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final diff = widget.diff;
    final artifacts = widget.onlyRebuild
        ? diff.artifacts
        : [...diff.artifacts, ...diff.upToDate];
    final hasRows =
        artifacts.isNotEmpty ||
        diff.stale.isNotEmpty ||
        diff.orphanChanges.isNotEmpty;

    // 分组数量 = 产物数 + 1，很少；但一组里的变动行可能上万条。所以外层用
    // ListView.builder 只建可见的分组，组内再按页放行——否则一个几万行的
    // 产物会在进页面那一帧就把整棵树建出来。
    final sections = <WidgetBuilder>[
      for (final artifact in artifacts)
        (_) => _ArtifactSection(
          artifact: artifact,
          revealed: _revealedOf(artifact.name),
          onLoadMore: (visible) => _loadMore(artifact.name, visible),
        ),
      if (diff.stale.isNotEmpty || diff.orphanChanges.isNotEmpty)
        (_) => _StaleSection(
          diff: diff,
          revealed: _revealedOf(_staleGroup),
          onLoadMore: (visible) => _loadMore(_staleGroup, visible),
        ),
    ];

    return Column(
      children: [
        _CompressStatsBar(diff: diff),
        if (diff.firstRun)
          _HintBanner(
            icon: Icons.info_outline,
            text: l10n.compressDiffFirstRunHint,
          ),
        SwitchListTile(
          dense: true,
          title: Text(l10n.compressDiffOnlyRebuild),
          value: widget.onlyRebuild,
          onChanged: widget.onOnlyRebuildChanged,
        ),
        const Divider(height: 1),
        Expanded(
          child: hasRows
              ? ListView.builder(
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: sections.length,
                  itemBuilder: (context, index) => sections[index](context),
                )
              : EmptyState(
                  icon: Icons.check_circle_outline,
                  title: l10n.compressDiffUpToDateTitle,
                  body: l10n.compressDiffUpToDateBody,
                  actionLabel: l10n.refresh,
                  onAction: widget.onRefresh,
                ),
        ),
        if (diff.hasWork)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: widget.onStart,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(l10n.diffStart),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _CompressStatsBar extends StatelessWidget {
  const _CompressStatsBar({required this.diff});

  final CompressDiff diff;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final chips = <Widget>[
      _StatChip(
        label: l10n.diffAdded(diff.addedCount),
        color: Colors.green.shade700,
      ),
      _StatChip(
        label: l10n.diffModified(diff.modifiedCount),
        color: Colors.blue.shade700,
      ),
      _StatChip(
        label: l10n.diffDeleted(diff.deletedCount),
        color: theme.colorScheme.error,
      ),
      _StatChip(
        label: l10n.compressDiffRebuild(diff.artifacts.length),
        color: theme.colorScheme.primary,
      ),
      if (diff.upToDate.isNotEmpty)
        _StatChip(
          label: l10n.compressDiffSkipped(diff.upToDate.length),
          color: theme.colorScheme.onSurfaceVariant,
        ),
      if (diff.stale.isNotEmpty)
        _StatChip(
          label: l10n.compressDiffStale(diff.stale.length),
          color: theme.colorScheme.outline,
        ),
      if (diff.excludedFiles > 0)
        _StatChip(
          label: l10n.diffExcluded(diff.excludedFiles),
          color: theme.colorScheme.outline,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Wrap(spacing: 8, runSpacing: 8, children: chips),
    );
  }
}

class _HintBanner extends StatelessWidget {
  const _HintBanner({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withAlpha(24),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一个产物：标题行（名字 + 重建原因 + 规模）+ 其下的变化行。
///
/// 变化行按页放行：一个产物里可能有上万个文件，全摊出来既建不动也看不过来。
class _ArtifactSection extends StatelessWidget {
  const _ArtifactSection({
    required this.artifact,
    required this.revealed,
    required this.onLoadMore,
  });

  final CompressDiffArtifact artifact;

  /// 已经放出多少行（父级按产物名记着）。
  final int revealed;

  /// 点「加载更多」：把当前已放出的行数回传，父级再放一页。
  final ValueChanged<int> onLoadMore;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final rebuild = artifact.rebuild;
    final meta = l10n.compressDiffArtifactMeta(
      artifact.fileCount,
      formatBytes(artifact.totalBytes),
    );
    final changes = artifact.changes;
    final shown = changes.length > revealed ? revealed : changes.length;

    return Column(
      key: Key('compress-artifact-${artifact.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Row(
            children: [
              Icon(
                rebuild ? Icons.archive_outlined : Icons.check_circle_outline,
                size: 18,
                color: rebuild
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  artifact.name,
                  style: theme.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (artifact.isHighFrequency)
                _MiniTag(label: l10n.compressDiffHot),
              if (artifact.encrypted)
                _MiniTag(
                  label: l10n.compressDiffEncrypted,
                  color: theme.colorScheme.tertiary,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(42, 0, 16, 4),
          child: Text(
            [
              meta,
              if (rebuild)
                _reasonLabel(l10n, artifact.reason!)
              else
                l10n.compressDiffSkipHint,
            ].join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(
              color: rebuild
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        for (var i = 0; i < shown; i++)
          _ChangeTile(
            row: changes[i],
            key: Key('compress-row-${changes[i].path}'),
          ),
        if (changes.length > shown)
          FileTreeLoadMoreRow(
            key: Key('compress-diff-more-${artifact.name}'),
            remaining: changes.length - shown,
            onPressed: () => onLoadMore(shown),
            // 与 _ChangeTile 的 contentPadding 左内边距对齐。
            indent: 42,
          ),
      ],
    );
  }
}

/// 上次产出、本次不再产出的产物：同步模式清理，复制模式保留。
///
/// 孤儿改动（快照里有、磁盘上已经没了的文件）同样按页放行：删掉的旧目录可能
/// 有上万条，一次全建出来会把页面卡住。
class _StaleSection extends StatelessWidget {
  const _StaleSection({
    required this.diff,
    required this.revealed,
    required this.onLoadMore,
  });

  final CompressDiff diff;

  /// 孤儿改动已经放出多少行。
  final int revealed;

  final ValueChanged<int> onLoadMore;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final groups = [
      for (final entry in diff.orphanChanges.entries)
        if (entry.value.isNotEmpty) entry,
    ];
    final total = groups.fold<int>(0, (sum, entry) => sum + entry.value.length);
    final shown = total > revealed ? revealed : total;
    var budget = shown;
    final orphanRows = <Widget>[];
    for (final entry in groups) {
      if (budget <= 0) break;
      final take = entry.value.length > budget ? budget : entry.value.length;
      if (entry.key.isNotEmpty) {
        orphanRows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 8, 16, 0),
            child: Text(
              entry.key,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        );
      }
      for (var i = 0; i < take; i++) {
        orphanRows.add(_ChangeTile(row: entry.value[i]));
      }
      budget -= take;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Row(
            children: [
              Icon(
                Icons.delete_outline,
                size: 18,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 8),
              Text(
                l10n.compressDiffOrphanTitle,
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
        ),
        for (final name in diff.stale)
          ListTile(
            key: Key('compress-stale-$name'),
            dense: true,
            leading: Icon(
              Icons.archive_outlined,
              size: 20,
              color: theme.colorScheme.error,
            ),
            title: Text(name, style: theme.textTheme.bodyMedium),
            subtitle: Text(l10n.compressDiffStaleHint),
          ),
        ...orphanRows,
        if (total > shown)
          FileTreeLoadMoreRow(
            key: const Key('compress-diff-more-stale'),
            remaining: total - shown,
            onPressed: () => onLoadMore(shown),
            indent: 42,
          ),
      ],
    );
  }
}

class _ChangeTile extends StatelessWidget {
  const _ChangeTile({required this.row, super.key});

  final CompressDiffRow row;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (icon, color) = switch (row.status) {
      CompressFileStatus.added => (
        Icons.add_circle_outline,
        Colors.green.shade700,
      ),
      CompressFileStatus.modified => (
        Icons.edit_outlined,
        Colors.blue.shade700,
      ),
      CompressFileStatus.deleted => (
        Icons.remove_circle_outline,
        theme.colorScheme.error,
      ),
    };
    final hint = switch (row.status) {
      CompressFileStatus.deleted => ' · ${l10n.diffDeleteHint}',
      _ => '',
    };
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 42, right: 16),
      leading: Icon(icon, color: color, size: 20),
      title: Text(
        row.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium,
      ),
      subtitle: Text('${formatBytes(row.size)}$hint'),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = color ?? theme.colorScheme.secondary;
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: tint.withAlpha(28),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(color: tint),
      ),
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

String _reasonLabel(AppLocalizations l10n, RebuildReason reason) =>
    switch (reason) {
      RebuildReason.firstRun => l10n.compressDiffReasonFirstRun,
      RebuildReason.filesChanged => l10n.compressDiffReasonFilesChanged,
      RebuildReason.hotChanged => l10n.compressDiffReasonHotChanged,
      RebuildReason.artifactMissing => l10n.compressDiffReasonMissing,
      RebuildReason.hashMismatch => l10n.compressDiffReasonHashMismatch,
      RebuildReason.previousFailure => l10n.compressDiffReasonFailure,
    };
