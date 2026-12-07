import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:qbackup/core/app_paths.dart';

/// 所有 Flutter 测试的统一前置。
///
/// 应用的数据根目录默认是「exe 同级 AppData」；测试进程里那指向 Flutter SDK，
/// 绝不能让它在那儿建目录。这里统一钉到系统临时目录，测试之间也不会互相踩到
/// 用户真实数据。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  AppPaths.overrideRoot(
    Directory(p.join(Directory.systemTemp.path, 'qbackup-test-data')),
  );
  await testMain();
}
