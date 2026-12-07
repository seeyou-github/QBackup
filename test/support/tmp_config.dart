import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/data/config/json_file_store.dart';

import 'memory_config_store.dart';

JsonFileStore? _store;
MemoryJsonStore? _memory;
bool _useMemory = false;

/// 切到内存版配置：**widget 测试必须在 `resetTmpConfig()` 之后调它**。
///
/// `testWidgets` 体内（以及页面里发起的 provider 请求）跑在 fake-async 区，
/// 真实文件 IO 的 future 不会完成——页面会一直停在 loading。单元测试用真实
/// 文件（要断言文件内容），widget 测试用内存树。
void useMemoryConfig() => _useMemory = true;

/// 测试用的配置存储。
///
/// 文件版就是应用自己的 `AppData/config/settings.json`；测试进程的数据根已被
/// `flutter_test_config.dart` 换到独立临时目录，所以这里和 `configStoreProvider`
/// 打开的是同一个文件——测试里种的数据，页面才真的读得到。
/// 整个进程共用一个实例：section 视图共享缓存与写队列，与真实的单文件语义一致。
JsonFileStore tmpConfigStore() {
  if (_useMemory) return _memory ??= MemoryJsonStore();
  return _store ??= JsonFileStore(() => AppPaths.configFile('settings.json'));
}

/// 各段视图，与 `configStoreProvider.section(...)` 一一对应。
JsonFileStore tmpSettings() => tmpConfigStore().section('settings');

/// 任务与远端是**顶层列表**，用整份文件视图（与 `TaskRepository` 一致）。
JsonFileStore tmpTasks() => tmpConfigStore();

JsonFileStore tmpRemotes() => tmpConfigStore();

JsonFileStore tmpExcludes() => tmpConfigStore().section('excludes');

/// 测试用的运行记录目录：就是应用自己的 `temp/runs`。
///
/// 测试进程的数据根已被换到独立临时目录，所以这里和 `runRepositoryProvider`
/// 指向同一处——测试里写进去的记录，页面才读得到。
Future<Directory> tmpRunDirectory() async =>
    Directory(p.join((await AppPaths.temp()).path, 'runs'));

/// 每个测试开始时调用：删掉上一轮写下的配置文件，丢掉缓存，回到文件版。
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
  _memory = null;
  _useMemory = false;
  final dir = await tmpRunDirectory();
  if (await dir.exists()) {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // 句柄没放开的文件留给系统临时目录清理。
    }
  }
}
