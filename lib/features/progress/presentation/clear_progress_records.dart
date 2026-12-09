import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/logging/app_logger.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../tasks/application/task_run_result.dart';
import '../application/run_controller.dart';
import '../application/transfer_tasks_controller.dart';

/// 进度页右上角「清空」：确认后删掉运行历史与已结束的传输记录。
///
/// 四件事一起做，缺一件都会让页面看起来「没清干净」：
/// - `temp/runs/` 里的运行摘要与明细文件；
/// - 进度页顶部那张已结束的运行卡片（否则历史没了、卡片还挂着上次的结论）；
/// - 已结束的传输记录（下载 / 上传；进行中的保留）；
/// - 任务卡片上那句「上次执行结果」。
Future<void> clearProgressRecords(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context)!;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.progressClearTitle),
      content: Text(l10n.progressClearBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('progress-clear-confirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.progressClear),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  AppLogger.instance.info('ui', 'progress.clear');
  await ref.read(runRepositoryProvider).clearAll();
  ref.invalidate(runHistoryProvider);
  ref.invalidate(latestRunProvider);
  ref.read(runControllerProvider.notifier).dismissFinished();
  ref.read(taskRunResultsProvider.notifier).clearAll();
  await ref.read(transferTasksProvider.notifier).clearFinished();
}
