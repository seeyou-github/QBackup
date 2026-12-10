import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../logging/app_logger.dart';

/// 本项目**不使用任何底部浮层提示**（`SnackBar` / Toast）。
///
/// 这是硬约定，不是风格偏好：
///
/// - **成功一律静默**。列表、状态文字、进度条已经把结果摆在页面上了，再飘一条
///   「已保存」只是噪音，还会盖住底部内容。
/// - **异常、错误、输入校验、功能未实现一律走对话框**。底部条会自己消失，
///   用户切页/滚动时就漏掉了；失败必须让人看见并确认。
///
/// 新代码不要再引入 `ScaffoldMessenger.showSnackBar`，
/// `test/no_bottom_toast_test.dart` 会拦下来。
enum AppAlertKind {
  /// 操作失败：远端/磁盘/数据库报错。
  error,

  /// 输入不合法或前置条件不满足，用户改一下就能继续。
  warning,

  /// 纯告知：功能未实现、导出结果路径之类。
  info,
}

/// 同一时刻只留一个提示框。
///
/// 写盘失败会同时走全局监听（给没人接的错误兜底）和各页面自己的 catch，
/// 两处都弹就会叠出两层对话框。先出现的那个已经把失败说清楚了，后来的直接
/// 忽略，用户点掉「确定」后后续操作会重新触发。
///
/// 被忽略不等于可以无痕吞掉：调用方可以从返回值知道「这次没弹出来」，据此
/// 决定要不要保留待提示的状态；这里也会记一条日志，避免连排查线索都没有。
bool _alertVisible = false;

/// 弹一个只有「确定」按钮的对话框。
///
/// [context] 必须仍然挂载——调用方在 `await` 之后要先判 `mounted`，
/// 否则会往一个已经销毁的页面里 push 路由。
///
/// 返回是否真的弹出了：已有提示框在显示时返回 false（本次提示被丢弃），
/// 调用方可以据此保留需要重试的状态。
Future<bool> showAppAlert(
  BuildContext context,
  String message, {
  AppAlertKind kind = AppAlertKind.error,
}) async {
  if (_alertVisible) {
    AppLogger.instance.warn('ui', 'alert.suppressed', {
      'kind': kind.name,
      'message': message,
    });
    return false;
  }
  _alertVisible = true;
  try {
    await _showAppAlert(context, message, kind: kind);
    return true;
  } finally {
    _alertVisible = false;
  }
}

Future<void> _showAppAlert(
  BuildContext context,
  String message, {
  AppAlertKind kind = AppAlertKind.error,
}) {
  final l10n = AppLocalizations.of(context)!;
  final scheme = Theme.of(context).colorScheme;
  final (title, icon, tint) = switch (kind) {
    AppAlertKind.error => (
      l10n.alertErrorTitle,
      Icons.error_outline,
      scheme.error,
    ),
    AppAlertKind.warning => (
      l10n.alertNoticeTitle,
      Icons.warning_amber_outlined,
      scheme.tertiary,
    ),
    AppAlertKind.info => (
      l10n.alertNoticeTitle,
      Icons.info_outline,
      scheme.primary,
    ),
  };
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(icon, color: tint),
      title: Text(title),
      // 错误信息可能很长（HTTP 响应体、后端返回的字段）：限高后可滚动，
      // 并且用 SelectableText 让用户能选中复制去反馈问题。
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
        FilledButton(
          key: const Key('app-alert-ok'),
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(l10n.alertOk),
        ),
      ],
    ),
  );
}
