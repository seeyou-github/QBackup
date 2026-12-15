import 'dart:io';

import 'package:flutter/services.dart';

/// Android 共享存储权限桥。
///
/// Android 11+ 访问共享存储里的普通目录（本地同步/压缩的源目录）需要
/// 「所有文件访问」权限；更低版本需要运行时读写权限。未授权时目录列举可能
/// 静默返回空结果，所以扫描前先检查并在缺失时拉起授权页面。
const _storageChannel = MethodChannel('app.qbackup/storage');

/// 当前是否已具备读取共享存储的权限；非 Android 平台恒为 true。
Future<bool> hasAndroidStorageAccess() async {
  if (!Platform.isAndroid) return true;
  try {
    return await _storageChannel.invokeMethod<bool>('hasAccess') ?? false;
  } on MissingPluginException {
    // 非 Android 宿主或未注册通道：不阻塞其它平台。
    return true;
  } on PlatformException {
    return false;
  }
}

/// 请求共享存储权限，返回用户操作后是否已授权。
Future<bool> requestAndroidStorageAccess() async {
  if (!Platform.isAndroid) return true;
  try {
    return await _storageChannel.invokeMethod<bool>('requestAccess') ?? false;
  } on MissingPluginException {
    return true;
  } on PlatformException {
    return false;
  }
}
