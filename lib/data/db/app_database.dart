import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import '../../core/app_paths.dart';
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
      // 排序/去重等操作的临时表放内存：默认会写系统临时目录，
      // 那是应用数据目录之外的位置。
      await customStatement('PRAGMA temp_store = MEMORY');
    },
  );
}

QueryExecutor _open() => LazyDatabase(() async {
  if (Platform.isAndroid) {
    applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
  }
  // 数据库固定落在 `<exe目录>/AppData/config/db`：设置、任务配置、运行历史
  // 全在这一个库里，用户换机时整目录拷走即可。
  final dir = await AppPaths.database();
  return NativeDatabase.createInBackground(
    File(p.join(dir.path, AppPaths.databaseFileName)),
  );
});
