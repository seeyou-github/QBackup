import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../application/run_controller.dart';

/// 「文件都传完了，只有校验清单没写进去」的补救提示。
///
/// 这种情况重跑整个任务会把文件再传一遍（慢网下代价极大），所以弹框只提供
/// 「重试写入清单」：内部走 [RunController.retryManifest]，成功后运行记录从
/// partial 改回 success。
class ManifestRetryDialog {
  const ManifestRetryDialog._();

  /// 需要弹框时弹；返回是否补写成功。不满足条件（没记录、正在跑、错误码
  /// 不是清单问题）时直接返回 false，调用方不用自己判断。
  static Future<bool> showIfNeeded(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final state = ref.read(runControllerProvider);
    final record = state.record;
    if (state.running || record == null) return false;
    if (record.error?.code != manifestErrorCode) return false;

    final l10n = AppLocalizations.of(context)!;
    final retry = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.manifestRetryTitle),
        content: Text(l10n.manifestRetryBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.manifestRetryLater),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.manifestRetryAction),
          ),
        ],
      ),
    );
    if (retry != true) return false;

    final ok = await ref.read(runControllerProvider.notifier).retryManifest();
    if (!context.mounted) return ok;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? l10n.manifestRetryOk : l10n.manifestRetryFailed),
      ),
    );
    return ok;
  }
}
