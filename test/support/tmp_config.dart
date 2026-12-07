import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/data/config/json_file_store.dart';

JsonFileStore? _store;

/// 测试用的配置文件：就是应用自己的 `AppData/config/settings.json`。
///
/// 测试进程的数据根已被 `flutter_test_config.dart` 换到独立临时目录，所以这里
/// 和 `configStoreProvider` 打开的是同一个文件——测试里种的数据，页面才真的读得到。
/// 整个进程共用一个实例：section 视图共享缓存与写队列，与真实的单文件语义一致。
JsonFileStore tmpConfigStore() =>
    _store ??= JsonFileStore(() => AppPaths.configFile('settings.json'));

/// 各段视图，与 `configStoreProvider.section(...)` 一一对应。
JsonFileStore tmpSettings() => tmpConfigStore().section('settings');

JsonFileStore tmpTasks() => tmpConfigStore().section('tasks');

JsonFileStore tmpRemotes() => tmpConfigStore().section('remotes');

JsonFileStore tmpExcludes() => tmpConfigStore().section('excludes');

/// 测试用的运行记录目录：就是应用自己的 `temp/runs`。
///
/// 测试进程的数据根已被换到独立临时目录，所以这里和 `runRepositoryProvider`
/// 指向同一处——测试里写进去的记录，页面才读得到。
Future<Directory> tmpRunDirectory() async =>
    Directory(p.join((await AppPaths.temp()).path, 'runs'));

/// 每个测试开始时调用：删掉上一轮写下的配置文件并丢掉缓存。
Future<void> resetTmpConfig() async {
  final path = await AppPaths.configFile('settings.json');
  for (final suffix in const ['', '.tmp']) {
    final file = File('$path$suffix');
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 删不掉也不影响：丢掉缓存后下一次写入直接覆盖。
    }
  }
  _store = null;
  final dir = await tmpRunDirectory();
  if (await dir.exists()) {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // 句柄没放开的文件留给系统临时目录清理。
    }
  }
}
