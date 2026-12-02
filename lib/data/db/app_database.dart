import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    TaskRows,
    RemoteRows,
    LanDeviceRows,
    GlobalExcludeRows,
    RunRows,
    RunItemRows,
    FileIndexRows,
    SettingRows,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase({QueryExecutor? executor}) : super(executor ?? _open());

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement(
        'CREATE INDEX idx_runs_task_started ON runs(task_id, started_at DESC)',
      );
    },
    onUpgrade: (m, from, to) async {
      // v2：run_items 增加 mtime —— 任务详情要显示「文件修改时间」，
      // 之前只存了字节数，事后无从还原。
      if (from < 2) {
        await m.addColumn(runItemRows, runItemRows.mtime);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}

QueryExecutor _open() => LazyDatabase(() async {
  if (Platform.isAndroid) {
    applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
  }
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return NativeDatabase.createInBackground(
    File(p.join(dir.path, 'qbackup.sqlite')),
  );
});
