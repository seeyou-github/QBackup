import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/cli/scenario.dart';
import 'package:qbackup/core/errors/auto_retry.dart';
import 'package:qbackup/data/db/app_database.dart';

/// CLI 场景的「正式」用例：与 `qbackup.exe --cli selftest` 跑的是同一份
/// JSON 和同一个执行器，这里只是把它搬进单元测试，省去打包 exe。
/// 场景里的 `${root}` 由执行器替换，所以固定路径在临时目录里也能跑。
void main() {
  test('09-compress-task 场景全部通过', () async {
    final file = File('tool/scenarios/09-compress-task.json');
    expect(file.existsSync(), isTrue, reason: '缺少 CLI 场景文件');

    final spec = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final steps = spec['steps'];
    expect(steps, isA<List>());

    final temp = await Directory.systemTemp.createTemp('qbackup-cli-compress');
    final db = AppDatabase(executor: NativeDatabase.memory());
    final container = ProviderContainer(
      retry: noAutoRetry,
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
      try {
        if (await temp.exists()) await temp.delete(recursive: true);
      } on FileSystemException {
        // Windows 句柄偶尔没释放，临时目录留着不影响结论。
      }
    });

    final runner = ScenarioRunner(
      container: container,
      name: spec['name'] as String? ?? 'compress-task',
      root: temp.path,
    );
    await runner.run(steps! as List);

    expect(
      runner.ok,
      isTrue,
      reason: runner.failures.join('\n'),
    );
    // 场景里既有 compress.inspect 也有 compress.run，别让它静默空跑。
    expect(runner.results.length, greaterThan(20));
    final ops = runner.results.map((result) => result.op).toList();
    expect(ops.where((op) => op.startsWith('compress.inspect')), isNotEmpty);
    expect(ops.where((op) => op.startsWith('compress.run')), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
