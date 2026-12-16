import 'dart:io';

import 'package:flutter/services.dart';

/// Android 局域网前台服务桥：局域网接收开启时让 HTTPS 接收与 UDP 发现
/// 在后台/锁屏继续存活，通知栏常驻「Sync · 局域网服务运行中」。
///
/// 与 [ForegroundService]（同步运行期间临时使用）分开；其它平台一律 no-op。
class LanForegroundService {
  LanForegroundService({MethodChannel? channel, bool Function()? isSupported})
    : _channel = channel ?? const MethodChannel('app.qbackup/lan_service'),
      _isSupported = isSupported ?? (() => Platform.isAndroid);

  final MethodChannel _channel;
  final bool Function() _isSupported;
  bool _started = false;

  /// 当前是否已向原生下发过 start（尚未 stop）。
  bool get isStarted => _started;

  Future<void> start() async {
    if (!_isSupported() || _started) return;
    await _invoke('start');
    _started = true;
  }

  Future<void> stop() async {
    if (!_isSupported() || !_started) return;
    _started = false;
    await _invoke('stop');
  }

  Future<void> _invoke(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on PlatformException {
      // 前台服务通知/启动失败不影响局域网本身。
    } on MissingPluginException {
      // 非 Android 宿主或未注册通道。
    }
  }
}
