import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/byte_format.dart';
import '../../../core/widgets/file_tree.dart';
import '../../../domain/models/transfer_task.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/run/progress.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/transfer_tasks_controller.dart';

/// 一条传输任务的文件列表：看每个文件「传了没 / 传到几成」。
///
/// 下载树按本地落盘路径搭，上传树按远端目标路径搭；整目录传输时根就是那个
/// 目录本身，子目录可以折叠。每行给文件大小和状态（未传 / 传输中 xx% /
/// 已完成 / 失败），已完成的标签是绿的。
///
/// 明细按任务单独存进 `temp/downloads/items/`，重启后打开弹框再读回来；
/// 旧版本留下的记录没有明细时，退回任务里残留的「剩余计划」，没有计划就
/// 只能给一句空提示。
class TransferDetailDialog extends ConsumerStatefulWidget {
  const TransferDetailDialog({super.key, required this.taskId});

  final String taskId;

  static Future<void> show(BuildContext context, {required String taskId}) =>
      showDialog<void>(
        context: context,
        builder: (_) => TransferDetailDialog(taskId: taskId),
      );

  @override
  ConsumerState<TransferDetailDialog> createState() =>
      _TransferDetailDialogState();
}

class _TransferDetailDialogState extends ConsumerState<TransferDetailDialog> {
  @override
  void initState() {
    super.initState();
    // 明细可能只在磁盘上（重启后的记录）：打开弹框时按需读回，读到会通知
    // 界面重建一次。
    unawaited(
      ref.read(transferTasksProvider.notifier).ensureFiles(widget.taskId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = ref.watch(transferTasksProvider);
    TransferTask? task;
    for (final value in state.tasks) {
      if (value.id == widget.taskId) {
        task = value;
        break;
      }
    }
    // 记录被「清空」了：弹框自己关掉（这一帧先不占位）。
    if (task == null) return const SizedBox.shrink();

    final files = state.files[widget.taskId];
    final items = files?.items ?? task.plan;
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 640;

    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: wide ? 40 : 12,
        vertical: wide ? 40 : 12,
      ),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 12, 0),
      title: Row(
        children: [
          Expanded(
            child: Text(
              task.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: l10n.close,
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        height: wide ? 460 : screen.height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _meta(l10n, task, state.progress[widget.taskId]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(l10n.runDetailFiles, style: theme.textTheme.titleSmall),
                const SizedBox(width: 8),
                if (items.isNotEmpty)
                  Text(
                    l10n.runDetailFilesCount(items.length),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        l10n.transferDetailEmpty,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : _FileTree(
                      items: items,
                      files: files,
                      root: task.targetDir,
                      upload: task.isUpload,
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }

  /// 一行汇总：已传 / 总数、已传字节 / 总字节、失败数、目标目录。
  String _meta(
    AppLocalizations l10n,
    TransferTask task,
    RunProgress? progress,
  ) {
    final doneFiles = progress?.doneFiles ?? task.doneFiles;
    final totalFiles = progress?.totalFiles ?? task.totalFiles;
    final doneBytes = progress?.doneBytes ?? task.doneBytes;
    final totalBytes = progress?.totalBytes ?? task.totalBytes;
    final failed = progress?.failedFiles ?? task.failedFiles;
    final parts = <String>[
      if (totalFiles > 0) l10n.progressFiles(doneFiles, totalFiles),
      if (totalBytes > 0)
        l10n.progressTransferSize(
          formatBytes(doneBytes),
          formatBytes(totalBytes),
        ),
      if (failed > 0) l10n.progressFailedFiles(failed),
      if (task.targetDir.isNotEmpty)
        '${l10n.transferDetailTarget} ${task.targetDir}',
    ];
    return parts.join(' · ');
  }
}

/// 传输明细的文件树：目录可折叠，文件行带大小与传输状态。
class _FileTree extends StatefulWidget {
  const _FileTree({
    required this.items,
    required this.files,
    required this.root,
    required this.upload,
  });

  final List<TransferPlanItem> items;
  final TransferFileProgress? files;

  /// 任务的目标目录：下载是本地落地目录，上传是远端目标目录。
  final String root;

  /// 上传取远端路径，下载取本地路径。
  final bool upload;

  @override
  State<_FileTree> createState() => _FileTreeState();
}

class _FileTreeState extends State<_FileTree> {
  /// 折叠起来的目录路径；默认全展开。
  final Set<String> _collapsed = <String>{};

  /// 建好的树：清单不变就不用每秒重建一次（大目录有上千个节点）。
  FileTreeNode<TransferPlanItem>? _tree;

  @override
  void initState() {
    super.initState();
    _tree = _build();
  }

  @override
  void didUpdateWidget(covariant _FileTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items) ||
        oldWidget.items.length != widget.items.length ||
        oldWidget.root != widget.root ||
        oldWidget.upload != widget.upload) {
      _tree = _build();
    }
  }

  FileTreeNode<TransferPlanItem> _build() => buildFileTree<TransferPlanItem>({
    for (final item in widget.items) _relative(_pathOf(item)): item,
  });

  String _pathOf(TransferPlanItem item) =>
      widget.upload ? item.remote : item.local;

  /// 路径去掉任务目标目录的前缀；对不上就原样（至少不会把文件漏掉）。
  String _relative(String raw) {
    final root = PathUtils.normalize(widget.root);
    final path = PathUtils.normalize(raw);
    if (root.isEmpty) return path;
    if (path.startsWith('$root/')) return path.substring(root.length + 1);
    return path;
  }

  @override
  Widget build(BuildContext context) {
    final lines = flattenFileTree(_tree!, _collapsed);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 8),
      itemCount: lines.length,
      itemBuilder: (context, index) {
        final line = lines[index];
        final node = line.node;
        final key = Key('transfer-file-${node.path}');
        if (!node.isFile) {
          return FileTreeRow(
            key: key,
            name: node.name,
            depth: line.depth,
            isDirectory: true,
            collapsed: _collapsed.contains(node.path),
            onTap: () => setState(() {
              if (!_collapsed.remove(node.path)) _collapsed.add(node.path);
            }),
          );
        }
        return _FileRow(
          key: key,
          item: node.data!,
          name: node.name,
          depth: line.depth,
          files: widget.files,
          upload: widget.upload,
        );
      },
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    super.key,
    required this.item,
    required this.name,
    required this.depth,
    required this.files,
    required this.upload,
  });

  final TransferPlanItem item;
  final String name;
  final int depth;
  final TransferFileProgress? files;
  final bool upload;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    // 没有明细（旧记录）时一律当「未完成」：剩下的计划就是还没传的。
    final state = files?.stateOf(item.key) ?? TransferFileState.pending;
    final percent = _percent();
    final (icon, color, label) = switch (state) {
      TransferFileState.complete => (
        Icons.check_circle_outline,
        fileTreeAddedColor(theme),
        upload ? l10n.transferFileUploaded : l10n.transferFileDownloaded,
      ),
      TransferFileState.active => (
        upload ? Icons.upload_outlined : Icons.download_outlined,
        theme.colorScheme.primary,
        percent == null
            ? (upload ? l10n.uploadStatusRunning : l10n.downloadStatusRunning)
            : upload
            ? l10n.transferFileUploading(percent)
            : l10n.transferFileDownloading(percent),
      ),
      TransferFileState.failed => (
        Icons.error_outline,
        theme.colorScheme.error,
        l10n.runItemFailed,
      ),
      TransferFileState.pending => (
        Icons.schedule,
        theme.colorScheme.onSurfaceVariant,
        upload ? l10n.transferFilePending : l10n.transferFilePendingDownload,
      ),
    };

    return FileTreeRow(
      name: name,
      depth: depth,
      isDirectory: false,
      icon: icon,
      // 只有「失败」把文件名也染红：已完成只看标签绿就够了，满屏绿字反而吵。
      color: state == TransferFileState.failed ? color : null,
      sizeText: item.size > 0 ? formatBytes(item.size) : null,
      tag: label,
      tagColor: color,
      tooltip: upload ? item.remote : item.local,
    );
  }

  /// 在途文件传到几成；大小未知（stat 失败）时不报百分比。
  int? _percent() {
    if (item.size <= 0) return null;
    final done = files?.inFlightBytes(item.key) ?? 0;
    return ((done * 100) / item.size).clamp(0, 100).round();
  }
}
