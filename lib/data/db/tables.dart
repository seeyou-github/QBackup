import 'package:drift/drift.dart';

/// 表定义与设计文档 §7.2 一一对应；类名加 `Rows` 后缀避免与领域模型重名
/// （生成的数据类为 TaskRow / RemoteRow …）。
class TaskRows extends Table {
  @override
  String get tableName => 'tasks';

  TextColumn get id => text()();
  TextColumn get name => text().unique()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get direction => text()();
  TextColumn get mode => text()();
  TextColumn get checksum => text()();
  TextColumn get localKind => text()();
  TextColumn get localPath => text()();
  TextColumn get localUri => text().nullable()();
  TextColumn get compressJson => text().nullable()();
  TextColumn get remoteKind => text()();
  TextColumn get remoteId => text()();
  TextColumn get remotePath => text()();

  /// 遗留列：并发已迁到「我的 → 设置 → 传输」全局生效，任务上不再有并发。
  ///
  /// 列留着不删是因为删列要重跑 `build_runner`（`app_database.g.dart` 是签入
  /// 的生成物，常规流程不重新生成）。读不再读、写不再写，老库里那点数据
  /// 不影响任何行为。
  IntColumn get uploadConcurrency => integer().withDefault(const Constant(3))();
  IntColumn get downloadConcurrency =>
      integer().withDefault(const Constant(3))();
  BoolColumn get deleteGuard => boolean().withDefault(const Constant(true))();
  IntColumn get maxDelete => integer().withDefault(const Constant(500))();
  IntColumn get modifyWindowMs => integer().withDefault(const Constant(1000))();
  RealColumn get sortOrder => real().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class RemoteRows extends Table {
  @override
  String get tableName => 'remotes';

  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get kind => text()();

  /// 仅非敏感字段；口令存系统安全存储，本列只保存其引用键。
  TextColumn get configJson => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class LanDeviceRows extends Table {
  @override
  String get tableName => 'lan_devices';

  TextColumn get fingerprint => text()();
  TextColumn get alias => text()();
  TextColumn get host => text().nullable()();
  IntColumn get port => integer().nullable()();
  BoolColumn get trusted => boolean().withDefault(const Constant(false))();
  IntColumn get lastSeen => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {fingerprint};
}

class GlobalExcludeRows extends Table {
  @override
  String get tableName => 'global_excludes';

  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get pattern => text()();
  BoolColumn get isRegex => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class RunRows extends Table {
  @override
  String get tableName => 'runs';

  TextColumn get id => text()();
  TextColumn get taskId =>
      text().references(TaskRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get status => text()();
  TextColumn get phase => text()();
  IntColumn get startedAt => integer()();
  IntColumn get finishedAt => integer().nullable()();
  IntColumn get plannedFiles => integer().withDefault(const Constant(0))();
  IntColumn get plannedBytes => integer().withDefault(const Constant(0))();
  IntColumn get doneFiles => integer().withDefault(const Constant(0))();
  IntColumn get doneBytes => integer().withDefault(const Constant(0))();
  IntColumn get deletedFiles => integer().withDefault(const Constant(0))();
  IntColumn get skippedFiles => integer().withDefault(const Constant(0))();
  TextColumn get errorCode => text().nullable()();
  TextColumn get errorMessage => text().nullable()();
  TextColumn get checkpointJson => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class RunItemRows extends Table {
  @override
  String get tableName => 'run_items';

  TextColumn get runId =>
      text().references(RunRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get relPath => text()();
  TextColumn get action => text()();
  TextColumn get status => text()();
  IntColumn get bytes => integer().withDefault(const Constant(0))();

  /// 文件修改时间（epoch ms）；删除项记录被删文件原本的时间。
  IntColumn get mtime => integer().nullable()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  TextColumn get errorCode => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {runId, relPath, action};
}

class FileIndexRows extends Table {
  @override
  String get tableName => 'file_index';

  TextColumn get taskId =>
      text().references(TaskRows, #id, onDelete: KeyAction.cascade)();
  TextColumn get relPath => text()();
  IntColumn get size => integer()();
  IntColumn get mtime => integer()();
  TextColumn get sha256 => text().nullable()();
  TextColumn get md5 => text().nullable()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {taskId, relPath};
}

class SettingRows extends Table {
  @override
  String get tableName => 'settings';

  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
