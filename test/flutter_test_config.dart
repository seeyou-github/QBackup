import 'dart:async';
import 'dart:io';

import 'package:qbackup/core/app_paths.dart';

/// 所有 Flutter 测试的统一前置。
///
/// 应用的数据根目录默认是「exe 同级 AppData」；测试进程里那指向 Flutter SDK，
/// 绝不能让它在那儿建目录。这里给**每个测试文件**开一个独立临时目录：
/// 既隔离了配置文件与快照库，也保证多个测试文件并行跑时互不干扰。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final root = await Directory.systemTemp.createTemp('qbackup-test-');
  AppPaths.overrideRoot(root);
  try {
    await testMain();
  } finally {
    AppPaths.overrideRoot(null);
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } on FileSystemException {
      // sqlite 之类的连接可能还占着句柄：交给系统临时目录清理。
    }
  }
}
