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
  void Function()? _onOpenTasks;
  bool _started = false;

  bool get isSupported => _isSupported();

  void onCancel(void Function()? callback) => _onCancel = callback;

  /// 用户点了任务栏通知：把界面切回任务列表。
  void onOpenTasks(void Function()? callback) => _onOpenTasks = callback;

  Future<void> start({required String taskName}) async {
    if (!isSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'cancel') _onCancel?.call();
      if (call.method == 'openTasks') _onOpenTasks?.call();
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

  /// 应用是被通知点开的吗？是则清掉原生标记并返回 true。
  ///
  /// 冷启动时原生发不出去（Dart 侧通道还没注册），所以改成 Dart 主动问一次，
  /// 比「原生等一会儿再 invoke」可靠。
  Future<bool> consumeOpenTasks() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('consumeOpenTasks') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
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
