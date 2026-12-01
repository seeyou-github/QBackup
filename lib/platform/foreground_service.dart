import 'dart:io';

import 'package:flutter/services.dart';

/// Android 前台服务桥（设计文档 §6.5）：进度通知 + 取消按钮 + 唤醒锁。
/// 其它平台一律 no-op。
class ForegroundService {
  ForegroundService({MethodChannel? channel, bool Function()? isSupported})
    : _channel = channel ?? const MethodChannel('app.qbackup/foreground'),
      _isSupported = isSupported ?? (() => Platform.isAndroid);

  final MethodChannel _channel;
  final bool Function() _isSupported;
  void Function()? _onCancel;
  bool _started = false;

  bool get isSupported => _isSupported();

  void onCancel(void Function()? callback) => _onCancel = callback;

  Future<void> start({required String taskName}) async {
    if (!isSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'cancel') _onCancel?.call();
      return null;
    });
    await _invoke('start', {'taskName': taskName});
    _started = true;
  }

  Future<void> update({required int done, required int total}) async {
    if (!_started) return;
    await _invoke('update', {'done': done, 'total': total});
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _channel.setMethodCallHandler(null);
    await _invoke('stop', const {});
  }

  Future<void> _invoke(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException {
      // 通知失败不影响备份运行。
    } on MissingPluginException {
      // 非 Android 宿主或未注册通道。
    }
  }
}
