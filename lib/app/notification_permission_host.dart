import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/logging/app_logger.dart';
import '../l10n/generated/app_localizations.dart';
import '../platform/notification_permission.dart';

/// 启动后检查 Android 通知权限：未授权时弹框提示，并提供「去设置」入口。
///
/// 检查放在首帧之后异步执行，不阻塞启动关键路径；其它平台桥接层直接返回
/// 已授权，不会弹框。
class NotificationPermissionHost extends StatefulWidget {
  const NotificationPermissionHost({
    super.key,
    required this.child,
    this.bridge,
  });

  final Widget child;

  /// 测试用：替换原生桥接实现。
  final NotificationPermissionBridge? bridge;

  @override
  State<NotificationPermissionHost> createState() =>
      _NotificationPermissionHostState();
}

class _NotificationPermissionHostState
    extends State<NotificationPermissionHost> {
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    // 首帧画完再查：不占启动关键路径，也不和首帧抢主线程。
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_check()));
  }

  Future<void> _check() async {
    if (_checked || !mounted) return;
    _checked = true;
    final bridge = widget.bridge ?? NotificationPermissionBridge();
    final bool granted;
    try {
      granted = await bridge.hasPermission();
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'notification.permissionCheckFailed',
        error,
        stack,
      );
      return;
    }
    if (granted || !mounted) return;
    final openSettings = await _showPrompt();
    if (openSettings == true) {
      unawaited(bridge.openSettings());
    }
  }

  Future<bool?> _showPrompt() {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('notification-permission-dialog'),
        icon: Icon(Icons.notifications_off_outlined, color: scheme.tertiary),
        title: Text(l10n.notificationPermissionTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Text(
            l10n.notificationPermissionBody,
            style: Theme.of(dialogContext).textTheme.bodyMedium,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('notification-permission-later'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.notificationPermissionLater),
          ),
          FilledButton(
            key: const Key('notification-permission-open-settings'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.notificationPermissionOpenSettings),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
