import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qbackup/core/app_paths.dart';

/// 数据目录布局：`AppData/{config, config/db, temp, temp/logs}`。
///
/// 这些路径决定用户能不能「整个文件夹拷走就换机」，改错一处就会又散落回
/// 系统目录，所以逐条钉死。
void main() {
  late Directory workspace;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('qbackup-paths-');
  });

  tearDown(() async {
    AppPaths.overrideRoot(null);
    if (await workspace.exists()) {
      await workspace.delete(recursive: true);
    }
  });

  test('config / config/db / temp 三层目录按约定创建', () async {
    final root = Directory(p.join(workspace.path, 'AppData'));
    AppPaths.overrideRoot(root);

    expect((await AppPaths.root()).path, root.path);
    expect((await AppPaths.config()).path, p.join(root.path, 'config'));
    expect((await AppPaths.database()).path, p.join(root.path, 'config', 'db'));
    expect((await AppPaths.temp()).path, p.join(root.path, 'temp'));
    expect((await AppPaths.logs()).path, p.join(root.path, 'temp', 'logs'));

    expect(await Directory(p.join(root.path, 'config')).exists(), isTrue);
    expect(await Directory(p.join(root.path, 'config', 'db')).exists(), isTrue);
    expect(await Directory(p.join(root.path, 'temp')).exists(), isTrue);
  });

  test('configFile / tempFile 落在对应层，父目录自动建好', () async {
    final root = Directory(p.join(workspace.path, 'AppData'));
    AppPaths.overrideRoot(root);

    final configFile = await AppPaths.configFile('settings.json');
    final tempFile = await AppPaths.tempFile('downloads/tasks.json');

    expect(configFile, p.join(root.path, 'config', 'settings.json'));
    expect(tempFile, p.join(root.path, 'temp', 'downloads', 'tasks.json'));
    expect(await Directory(p.join(root.path, 'config')).exists(), isTrue);
    expect(await Directory(p.join(root.path, 'temp')).exists(), isTrue);
  });
}
