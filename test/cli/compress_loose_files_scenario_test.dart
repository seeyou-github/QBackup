import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/cli/scenario.dart';
import 'package:qbackup/core/errors/auto_retry.dart';
import 'package:qbackup/data/db/app_database.dart';

/// 根目录散文件：不压缩，直接复制（覆盖）到压缩包保存文件夹。
///
/// 与 `qbackup.exe --cli selftest` 跑同一份 JSON、同一个执行器。
void main() {
  test('11-compress-loose-files 场景全部通过', () async {
    final file = File('tool/scenarios/11-compress-loose-files.json');
    expect(file.existsSync(), isTrue, reason: '缺少 CLI 场景文件');

    final spec = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final steps = spec['steps'];
    expect(steps, isA<List>());

    final temp = await Directory.systemTemp.createTemp('qbackup-cli-loose');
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
      name: spec['name'] as String? ?? 'compress-loose',
      root: temp.path,
    );
    await runner.run(steps! as List);

    expect(runner.ok, isTrue, reason: runner.failures.join('\n'));
    final ops = runner.results.map((result) => result.op).toList();
    expect(ops.where((op) => op.startsWith('compress.inspect')), isNotEmpty);
    expect(ops.where((op) => op.startsWith('compress.run')), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
