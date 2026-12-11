import 'package:material_ui/material_ui.dart';

import '../../../l10n/generated/app_localizations.dart';

/// 多选删除的进度状态。
///
/// 删除循环一项一项推进它，进度对话框只负责展示：`begin` / `succeeded` /
/// `failed` 时对话框自己刷新，`finish` 之后切到结果态。
class RemoteDeleteProgress extends ChangeNotifier {
  RemoteDeleteProgress({required this.total});

  /// 用户确认要删的总项数。
  final int total;

  int _done = 0;
  String? _currentPath;
  final List<String> _deleted = [];
  final List<RemoteDeleteFailure> _failures = [];
  bool _cancelling = false;
  bool _finished = false;
  bool _cancelled = false;

  /// 已经处理完的项数（成功的 + 失败的）。
  int get done => _done;

  /// 正在删的那一项，没有时是 null。
  String? get currentPath => _currentPath;

  List<String> get deleted => List.unmodifiable(_deleted);
  List<RemoteDeleteFailure> get failures => List.unmodifiable(_failures);

  /// 用户已经点了取消，正在等当前这一项收尾。
  bool get cancelling => _cancelling;

  /// 删除循环已经结束（成功、失败、取消都算）。
  bool get finished => _finished;

  /// 这一轮是被取消收尾的。
  bool get cancelled => _cancelled;

  /// 循环每轮开头看它：置位后不再发下一项。
  bool get cancelRequested => _cancelling;

  /// 一项都没落下（没有失败，也不是取消收尾）——对话框可以直接关掉。
  bool get allSucceeded => _failures.isEmpty && !_cancelled;

  /// 进度比例。取消后不会到 1，进度条就停在当前份额上。
  double get fraction => total == 0 ? 1 : _done / total;

  void begin(String path) {
    _currentPath = path;
    notifyListeners();
  }

  void succeeded(String path) {
    _deleted.add(path);
    _done++;
    _currentPath = null;
    notifyListeners();
  }

  void failed(String path, String reason) {
    _failures.add(RemoteDeleteFailure(path: path, reason: reason));
    _done++;
    _currentPath = null;
    notifyListeners();
  }

  /// 用户请求取消：正在发出的那一项没法撤回，从下一项起不再发。
  void requestCancel() {
    if (_finished || _cancelling) return;
    _cancelling = true;
    notifyListeners();
  }

  void finish({required bool cancelled}) {
    _cancelled = cancelled;
    _finished = true;
    _currentPath = null;
    notifyListeners();
  }
}

/// 一项删除失败：哪一项 + 原因。
class RemoteDeleteFailure {
  const RemoteDeleteFailure({required this.path, required this.reason});

  final String path;
  final String reason;
}

/// 删除进度对话框。
///
/// 删除过程中不能点外面关掉（`barrierDismissible: false`，也不响应 Esc）：
/// 进度和失败原因必须让人看完。全部成功时自动关闭；有失败或被取消时停在
/// 结果态，等用户点「关闭」再收尾。
class RemoteDeleteProgressDialog extends StatefulWidget {
  const RemoteDeleteProgressDialog({super.key, required this.progress});

  final RemoteDeleteProgress progress;

  static Future<void> show(
    BuildContext context,
    RemoteDeleteProgress progress,
  ) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => RemoteDeleteProgressDialog(progress: progress),
  );

  @override
  State<RemoteDeleteProgressDialog> createState() =>
      _RemoteDeleteProgressDialogState();
}

class _RemoteDeleteProgressDialogState
    extends State<RemoteDeleteProgressDialog> {
  @override
  void initState() {
    super.initState();
    widget.progress.addListener(_onProgress);
  }

  @override
  void dispose() {
    widget.progress.removeListener(_onProgress);
    super.dispose();
  }

  void _onProgress() {
    if (!mounted) return;
    // 全部删成功：没什么需要用户确认的，直接收起来。
    if (widget.progress.finished && widget.progress.allSucceeded) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {});
  }

  String _title(AppLocalizations l10n) {
    final progress = widget.progress;
    if (!progress.finished) return l10n.remoteDeleteProgressTitle;
    if (progress.cancelled) return l10n.remoteDeleteProgressCancelled;
    if (progress.failures.isNotEmpty) return l10n.remoteDeleteProgressFailed;
    return l10n.remoteDeleteProgressDone;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final progress = widget.progress;
    final current = progress.currentPath;

    return PopScope(
      // 删除过程中不能被 Esc / 点外面关掉，否则看不到结果。
      canPop: false,
      child: AlertDialog(
        title: Text(_title(l10n)),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LinearProgressIndicator(value: progress.fraction, minHeight: 4),
              const SizedBox(height: 10),
              Text(
                l10n.remoteDeleteProgressCount(progress.done, progress.total),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (!progress.finished && current != null) ...[
                const SizedBox(height: 6),
                Text(
                  l10n.remoteDeleteProgressCurrent(current),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (progress.finished)
                ..._result(l10n, theme, progress),
            ],
          ),
        ),
        actions: [
          if (!progress.finished)
            TextButton(
              key: const Key('remote-delete-cancel'),
              onPressed: progress.cancelling ? null : progress.requestCancel,
              child: Text(
                progress.cancelling
                    ? l10n.remoteDeleteCancelling
                    : l10n.cancel,
              ),
            )
          else
            FilledButton(
              key: const Key('remote-delete-close'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.close),
            ),
        ],
      ),
    );
  }

  /// 结果态：取消说明 + 已删除清单 + 失败清单（哪一项、什么原因）。
  List<Widget> _result(
    AppLocalizations l10n,
    ThemeData theme,
    RemoteDeleteProgress progress,
  ) {
    final deleted = progress.deleted;
    final failures = progress.failures;
    return [
      const SizedBox(height: 14),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (progress.cancelled) ...[
                Text(
                  l10n.remoteDeleteCancelledHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (deleted.isNotEmpty) ...[
                Text(
                  l10n.remoteDeleted(deleted.length),
                  style: theme.textTheme.labelMedium,
                ),
                const SizedBox(height: 4),
                for (final path in deleted)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 10),
              ],
              if (failures.isNotEmpty) ...[
                Text(
                  l10n.remoteDeleteFailedCount(failures.length),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
                const SizedBox(height: 4),
                for (final failure in failures)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          failure.path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                        Text(
                          failure.reason,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    ];
  }
}
