import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android 上打开目录的平台通道（SAF 树 URI / 应用内目录都交给系统处理）。
const _folderChannel = MethodChannel('app.qbackup/folder');

/// 用系统文件管理器打开一个目录。
///
/// 只做「打开」：不判断路径是否存在，也不吞异常——调用方拿到异常后
/// 提示用户即可。Windows 的 explorer 即使成功也常返回非 0 退出码，
/// 所以不检查 exitCode。
Future<void> openFolder(String path) async {
  if (path.trim().isEmpty) return;
  if (Platform.isAndroid) {
    await _folderChannel.invokeMethod<void>('openFolder', {'path': path});
    return;
  }
  if (defaultTargetPlatform == TargetPlatform.windows) {
    await Process.run('explorer', [path]);
    return;
  }
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    await Process.run('open', [path]);
    return;
  }
  await Process.run('xdg-open', [path]);
}
