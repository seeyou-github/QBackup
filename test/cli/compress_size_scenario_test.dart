import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/cli/scenario.dart';
import 'package:qbackup/core/errors/auto_retry.dart';
import 'package:qbackup/data/db/app_database.dart';

/// 「文件大小与修改时间」档的端到端场景：与 `--cli selftest` 跑同一份 JSON。
///
/// 重点覆盖：不读文件内容也能发现「只改 mtime」「同长度改内容」，
/// 以及大小与时间都没动时保持「无变化」（不会反复重压）。
void main() {
  test('10-compress-size-checksum 场景全部通过', () async {
    final file = File('tool/scenarios/10-compress-size-checksum.json');
    expect(file.existsSync(), isTrue, reason: '缺少 CLI 场景文件');

    final spec = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final steps = spec['steps'];
    expect(steps, isA<List>());

    final temp = await Directory.systemTemp.createTemp('qbackup-cli-size');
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
      name: spec['name'] as String? ?? 'compress-size',
      root: temp.path,
    );
    await runner.run(steps! as List);

    expect(runner.ok, isTrue, reason: runner.failures.join('\n'));
    final ops = runner.results.map((result) => result.op).toList();
    expect(ops.where((op) => op.startsWith('compress.inspect')), isNotEmpty);
    expect(ops.where((op) => op.startsWith('compress.run')), isNotEmpty);
    expect(ops.where((op) => op.startsWith('fs.touch')), isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
