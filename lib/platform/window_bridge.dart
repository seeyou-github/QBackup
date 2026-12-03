import 'dart:io';

import 'package:flutter/services.dart';

/// Windows runner 的窗口桥。
///
/// runner 不再「引擎出第一帧就显示窗口」——那时 Dart 侧可能还在做初始化，
/// 客户区是空的，用户看到的就是「透明 → 纯白 → 才出控件」。改成 Dart 画完首帧
/// 后主动调 [ready]，runner 收到才把窗口显示出来。其它平台 no-op。
class WindowBridge {
  WindowBridge({MethodChannel? channel, bool Function()? isSupported})
    : _channel = channel ?? const MethodChannel('app.qbackup/window'),
      _isSupported = isSupported ?? (() => Platform.isWindows);

  final MethodChannel _channel;
  final bool Function() _isSupported;

  Future<void> ready() async {
    if (!_isSupported()) return;
    try {
      await _channel.invokeMethod<void>('ready');
    } on PlatformException {
      // 老 runner 没有这个通道：窗口按它自己的逻辑显示。
    } on MissingPluginException {
      // 同上。
    }
  }
}
