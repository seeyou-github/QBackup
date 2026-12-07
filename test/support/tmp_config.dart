import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/data/config/json_file_store.dart';

final Map<String, JsonFileStore> _stores = {};

/// 测试用的配置文件：**同名共享**同一个文件与缓存。
///
/// 路径就是应用本身的 `AppData/config/<name>.json`——测试进程的数据根已被
/// `flutter_test_config.dart` 换到独立临时目录，所以这里和 provider 里
/// `_configFile()` 打开的是同一个文件。仓储不再是数据库表之后，这一点很关键：
/// 测试里种的数据必须被页面真的读到。
JsonFileStore tmpJsonFile([String name = 'config']) =>
    _stores.putIfAbsent(name, () {
      return JsonFileStore(() => AppPaths.configFile('$name.json'));
    });

/// 测试用的运行记录目录：就是应用自己的 `temp/runs`。
///
/// 测试进程的数据根已被换到独立临时目录，所以这里和 `runRepositoryProvider`
/// 指向同一处——测试里写进去的记录，页面才读得到。
Future<Directory> tmpRunDirectory() async =>
    Directory(p.join((await AppPaths.temp()).path, 'runs'));

/// 每个测试开始时调用：删掉上一轮写下的配置文件并丢掉缓存。
Future<void> resetTmpConfig() async {
  for (final name in _stores.keys) {
    for (final suffix in const ['', '.tmp']) {
      final file = File('${await AppPaths.configFile('$name.json')}$suffix');
      try {
        if (await file.exists()) await file.delete();
      } on FileSystemException {
        // 删不掉也不影响：丢掉缓存后下一次写入直接覆盖。
      }
    }
  }
  _stores.clear();
  final dir = await tmpRunDirectory();
  if (await dir.exists()) {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // 句柄没放开的文件留给系统临时目录清理。
    }
  }
}
