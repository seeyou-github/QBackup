import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/models/run_record.dart';
import '../../domain/models/task.dart';
import '../../domain/models/transfer_task.dart';
import '../../features/progress/application/run_controller.dart';
import '../../features/progress/application/task_queue_controller.dart';
import '../../features/progress/application/transfer_tasks_controller.dart';
import '../../l10n/generated/app_localizations.dart';

/// 网络失败后的「重试」弹框宿主：挂在应用外壳上，用户切到哪个分类都能看到。
///
/// 只提示「页面打开之后新结束」的失败，历史失败不重复打扰；同步运行与上传 /
/// 下载各弹一次。重试交给对应控制器——它们只跑没完成的文件，进度不丢。
class RetryPromptHost extends ConsumerStatefulWidget {
  const RetryPromptHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RetryPromptHost> createState() => _RetryPromptHostState();
}

class _RetryPromptHostState extends ConsumerState<RetryPromptHost> {
  /// 页面打开时间：早于它的失败都是历史记录，不再弹框。
  final DateTime _openedAt = DateTime.now();
  final Set<String> _promptedRuns = {};
  final Set<String> _promptedTransfers = {};
  final List<_RetryPrompt> _queue = [];
  bool _pumping = false;

  @override
  Widget build(BuildContext context) {
    ref.listen(
      runControllerProvider.select(
        (state) => (
          running: state.running,
          id: state.record?.id,
          status: state.record?.status,
          errorCode: state.errorCode,
          // 部分完成（有文件失败）不会走异常通道，错误码只在记录里。
          recordError: state.record?.error?.code,
          // 完整错误描述（HTTP 状态 / 响应体 / 套接字错误），弹框里原样展示。
          recordErrorMessage: state.record?.error?.message,
          finishedAt: state.record?.finishedAt,
          // 压缩任务有独立的重跑入口（还要过口令门禁），不在这里弹重试。
          compress: state.task?.mode == TransferMode.compress,
        ),
      ),
      (previous, next) => _onRun(next),
    );
    ref.listen(
      transferTasksProvider.select((state) => state.tasks),
      (previous, next) => _onTransfers(next),
    );
    return widget.child;
  }

  void _onRun(
    ({
      bool running,
      String? id,
      RunStatus? status,
      String? errorCode,
      String? recordError,
      String? recordErrorMessage,
      DateTime? finishedAt,
      bool compress,
    })
    view,
  ) {
    if (view.running || view.compress) return;
    final id = view.id;
    final code = view.errorCode ?? view.recordError;
    final finishedAt = view.finishedAt;
    if (id == null || code == null || finishedAt == null) return;
    if (!finishedAt.isAfter(_openedAt)) return;
    if (code == 'run.cancelled' || code == manifestErrorCode) return;
    if (view.status != RunStatus.failed && view.status != RunStatus.partial) {
      return;
    }
    if (!_promptedRuns.add('$id:${finishedAt.microsecondsSinceEpoch}')) return;
    // 重试要入队：队列保证同一时刻只跑一个任务。任务与记录在这里就取下来，
    // 等用户点「重试」时队列可能已经在跑下一条，那时的运行态已经换了人。
    final state = ref.read(runControllerProvider);
    final task = state.task;
    final record = state.record;
    _enqueue(
      _RetryPrompt(
        code: code,
        detail: view.recordErrorMessage,
        onRetry: () async {
          if (task == null || record == null) return;
          await ref
              .read(taskQueueProvider.notifier)
              .enqueueResume(task, record);
        },
      ),
    );
  }

  void _onTransfers(List<TransferTask> tasks) {
    for (final task in tasks) {
      // 接收任务由发送端驱动，本机没有可重试的上传队列。
      if (task.incoming || task.active || task.paused) continue;
      final code = task.errorCode;
      final finishedAt = task.finishedAt;
      if (code == null || code == 'run.cancelled' || finishedAt == null) {
        continue;
      }
      if (!finishedAt.isAfter(_openedAt)) continue;
      if (task.status != TransferTaskStatus.failed &&
          task.status != TransferTaskStatus.partial) {
        continue;
      }
      if (!_promptedTransfers.add(
        '${task.id}:${finishedAt.microsecondsSinceEpoch}',
      )) {
        continue;
      }
      _enqueue(
        _RetryPrompt(
          code: code,
          detail: task.errorMessage,
          failedFiles: task.failedFiles,
          onRetry: () =>
              ref.read(transferTasksProvider.notifier).retry(task.id),
        ),
      );
    }
  }

  void _enqueue(_RetryPrompt prompt) {
    _queue.add(prompt);
    // 监听回调可能发生在 build / 状态更新期间，等这一帧画完再弹。
    WidgetsBinding.instance.addPostFrameCallback((_) => _pump());
  }

  Future<void> _pump() async {
    if (_pumping || !mounted) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        // 上一轮 showDialog 之后可能已经卸载：每次用 context 前重新确认。
        if (!mounted) return;
        final prompt = _queue.removeAt(0);
        final l10n = AppLocalizations.of(context)!;
        final message = [
          if (prompt.code != null) l10n.progressError(prompt.code!),
          // 完整错误描述：HTTP 状态与响应体、套接字错误等。内容可能很长
          // （服务端返回的 XML / HTML），所以下面放进可滚动、可选择的文本。
          if (prompt.detail?.trim().isNotEmpty ?? false) prompt.detail!.trim(),
          if (prompt.failedFiles > 0)
            l10n.progressFailedFiles(prompt.failedFiles),
        ].join('\n\n');
        final retry = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            icon: Icon(
              Icons.error_outline,
              color: Theme.of(dialogContext).colorScheme.error,
            ),
            title: Text(l10n.alertErrorTitle),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 360),
              child: SingleChildScrollView(
                child: SelectableText(
                  message,
                  style: Theme.of(dialogContext).textTheme.bodyMedium,
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(l10n.close),
              ),
              FilledButton(
                key: const Key('retry-prompt-retry'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(l10n.retry),
              ),
            ],
          ),
        );
        // 重试可能跑很久（大文件续传），不要堵住后续失败提示。
        if (retry == true) unawaited(prompt.onRetry());
      }
    } finally {
      _pumping = false;
    }
  }
}

class _RetryPrompt {
  const _RetryPrompt({
    this.code,
    this.detail,
    this.failedFiles = 0,
    required this.onRetry,
  });

  final String? code;

  /// 底层错误的完整描述；没有就只显示错误码。
  final String? detail;
  final int failedFiles;
  final Future<void> Function() onRetry;
}
