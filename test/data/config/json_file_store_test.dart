import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/app_paths.dart';

import '../../support/tmp_config.dart';

void main() {
  late File file;

  setUp(() async {
    await resetTmpConfig();
    file = File(await AppPaths.configFile('settings.json'));
  });

  Future<Map<String, Object?>> readFile() async =>
      (jsonDecode(await file.readAsString()) as Map).cast<String, Object?>();

  test('各段写进同一个文件，互不覆盖', () async {
    await tmpConfigStore()
        .section('settings')
        .update((data) => data['theme'] = 'dark');
    await tmpConfigStore()
        .section('tasks')
        .update(
          (data) => data['tasks'] = [
            {'id': 't1'},
          ],
        );

    final raw = await readFile();
    expect(raw['version'], 1);
    expect(raw['settings'], {'theme': 'dark'});
    expect(raw['tasks'], [
      {'id': 't1'},
    ]);
  });

  test('不存在的段读到空表，写入时才创建', () async {
    final section = tmpConfigStore().section('remotes');
    expect(await section.read(), isEmpty);
    expect(await file.exists(), isFalse);

    await section.update((data) => data['remotes'] = <Object?>[]);
    expect(await readFile(), {'version': 1, 'remotes': <Object?>[]});
  });

  test('外部改过的段在下次写入时保留', () async {
    await tmpConfigStore()
        .section('settings')
        .update((data) => data['theme'] = 'dark');

    // runner 保存窗口尺寸：整份重写文件，只动 window 段。
    final data = await readFile();
    data['window'] = {'width': 1600, 'height': 900};
    await file.writeAsString(jsonEncode(data));
    // 让文件时间戳跨过一刻，模拟「两次写入不是同一瞬间」。
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await tmpConfigStore()
        .section('settings')
        .update((data) => data['theme'] = 'light');

    final raw = await readFile();
    expect(raw['window'], {'width': 1600, 'height': 900});
    expect((raw['settings']! as Map)['theme'], 'light');
  });

  test('read 返回副本，改它不影响缓存', () async {
    final section = tmpConfigStore().section('settings');
    await section.update((data) => data['theme'] = 'dark');

    final copy = await section.read();
    copy['theme'] = 'modified';
    expect((await section.read())['theme'], 'dark');
  });

  test('写入是原子替换，不留 .tmp', () async {
    await tmpConfigStore()
        .section('settings')
        .update((data) => data['theme'] = 'dark');
    expect(await File('${file.path}.tmp').exists(), isFalse);
    expect(await file.exists(), isTrue);
  });
}
