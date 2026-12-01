import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(executor: NativeDatabase.memory()));
  tearDown(() => db.close());

  test('schema v1 建立全部表与索引', () async {
    final tables = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
        .get();
    final names = {for (final row in tables) row.read<String>('name')};
    expect(
      names,
      containsAll(<String>[
        'tasks',
        'remotes',
        'lan_devices',
        'global_excludes',
        'runs',
        'run_items',
        'file_index',
        'settings',
      ]),
    );

    final indexes = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'index' "
          "AND name = 'idx_runs_task_started'",
        )
        .get();
    expect(indexes, hasLength(1));
  });

  test('外键级联依赖 tasks 行存在', () async {
    await expectLater(
      db
          .into(db.runRows)
          .insert(
            RunRowsCompanion(
              id: const Value('r1'),
              taskId: const Value('missing-task'),
              status: const Value('pending'),
              phase: const Value('idle'),
              startedAt: const Value(0),
            ),
          ),
      throwsA(predicate((error) => '$error'.contains('FOREIGN KEY'))),
    );
  });
}
