import 'dart:io';

import 'package:flutter/services.dart';

/// Android 通知权限桥：检查是否已开启通知权限，并跳转系统通知设置页。
///
/// 其它平台一律视为已授权，不弹提示。
class NotificationPermissionBridge {
  NotificationPermissionBridge({
    MethodChannel? channel,
    bool Function()? isSupported,
  }) : _channel = channel ?? const MethodChannel('app.qbackup/notifications'),
       _isSupported = isSupported ?? (() => Platform.isAndroid);

  final MethodChannel _channel;
  final bool Function() _isSupported;

  /// 是否已具备通知权限；非 Android 平台恒为 true。
  ///
  /// 检测失败也按已授权处理：权限检测只是提醒，不该拦用户使用应用。
  Future<bool> hasPermission() async {
    if (!_isSupported()) return true;
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  /// 打开本应用的通知设置页；没有通知设置页的 ROM 由原生回退到应用详情页。
  Future<void> openSettings() async {
    if (!_isSupported()) return;
    try {
      await _channel.invokeMethod<void>('openSettings');
    } on MissingPluginException {
      // 非 Android 宿主或未注册通道。
    } on PlatformException {
      // 系统页面打不开时不打断界面。
    }
  }
}
