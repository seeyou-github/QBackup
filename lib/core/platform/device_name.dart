import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const MethodChannel _lanChannel = MethodChannel('app.qbackup/lan');

/// 本机在局域网中的默认名称（设置页首次打开时的默认值）。
///
/// - Windows：`Windows_<计算机名>`（环境变量 COMPUTERNAME，取不到用主机名）
/// - Android：`Android_<设备名称>`（原生侧 `Settings.Global.DEVICE_NAME`，
///   取不到用机型/主机名）
/// 名称只是昵称：改了不影响设备指纹与已配对任务。
Future<String> defaultLanDeviceName() async {
  if (Platform.isWindows) {
    final computer =
        (Platform.environment['COMPUTERNAME'] ??
                Platform.environment['COMPUTERNAME'] ??
                '')
            .trim();
    final host = computer.isNotEmpty ? computer : _safeHostname();
    return 'Windows_${host.isEmpty ? 'PC' : host}';
  }
  if (Platform.isAndroid) {
    var model = '';
    try {
      model =
          (await _lanChannel.invokeMethod<String>('deviceName'))?.trim() ?? '';
    } on Object {
      // 原生通道不可用（测试/宿主未注册）：退回主机名。
    }
    if (model.isEmpty) model = _safeHostname();
    return 'Android_${model.isEmpty ? 'Device' : model}';
  }
  final host = _safeHostname();
  return '${Platform.operatingSystem}_${host.isEmpty ? 'Device' : host}';
}

String _safeHostname() {
  try {
    return Platform.localHostname.trim();
  } on Object {
    return '';
  }
}

/// 本机默认的局域网接收根目录。
///
/// Windows 默认 `D:\`（D 盘根目录）；Android 默认公共 `Download` 目录
/// （`/storage/emulated/0/Download`，原生通道拿不到时退回系统下载目录 API）。
/// 只计算路径，不在这里创建目录（真正开始监听时由服务创建）。
Future<String> defaultLanReceiveRoot() async {
  if (Platform.isWindows) {
    return 'D:\\';
  }
  if (Platform.isAndroid) {
    try {
      final download = (await _lanChannel.invokeMethod<String>(
        'downloadDirectory',
      ))?.trim();
      if (download != null && download.isNotEmpty) return download;
    } on Object {
      // 原生通道不可用（测试/宿主未注册）：退回 path_provider。
    }
  }
  try {
    final downloads = await getDownloadsDirectory();
    if (downloads != null) return downloads.path;
    final docs = await getApplicationDocumentsDirectory();
    return p.join(docs.path, 'Backup共享');
  } on Object {
    return p.join(Directory.systemTemp.path, 'backup_lan_share');
  }
}

/// 旧版本的默认接收根目录（Windows 文档目录、Android 应用文档目录）。
Future<String> legacyLanReceiveRoot() async {
  if (Platform.isWindows) {
    final home =
        (Platform.environment['USERPROFILE'] ??
                Platform.environment['HOME'] ??
                '')
            .trim();
    final base = home.isNotEmpty
        ? p.join(home, 'Documents')
        : Directory.systemTemp.path;
    return p.join(base, 'Backup共享');
  }
  try {
    final docs = await getApplicationDocumentsDirectory();
    return p.join(docs.path, 'Backup共享');
  } on Object {
    return p.join(Directory.systemTemp.path, 'backup_lan_share');
  }
}

/// [root] 是否就是旧版本的默认值（升级时据此迁移到新默认目录，
/// 用户自己改过的其它路径不动）。
Future<bool> isLegacyLanReceiveRoot(String root) async =>
    p.equals(p.normalize(root), p.normalize(await legacyLanReceiveRoot()));

/// Android 上获取 Wi-Fi 多播锁；其它平台与通道缺失时静默忽略。
class LanPlatform {
  const LanPlatform._();

  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _lanChannel.invokeMethod<void>('acquireMulticastLock');
    } on Object {
      // 未注册通道/权限不足：不影响基本功能。
    }
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _lanChannel.invokeMethod<void>('releaseMulticastLock');
    } on Object {
      // 同上。
    }
  }
}
