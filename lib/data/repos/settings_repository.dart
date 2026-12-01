import 'package:drift/drift.dart' show Value;

import '../db/app_database.dart';

/// Settings 表（key-value）仓储；只做字符串编解码，键语义由调用方定义。
class SettingsRepository {
  SettingsRepository(this._db);

  final AppDatabase _db;

  Future<String?> getString(String key) async {
    final row = await (_db.select(
      _db.settingRows,
    )..where((row) => row.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setString(String key, String value) => _db
      .into(_db.settingRows)
      .insertOnConflictUpdate(
        SettingRowsCompanion(key: Value(key), value: Value(value)),
      );

  Future<void> remove(String key) =>
      (_db.delete(_db.settingRows)..where((row) => row.key.equals(key))).go();

  Future<Map<String, String>> readAll() async {
    final rows = await _db.select(_db.settingRows).get();
    return {for (final row in rows) row.key: row.value};
  }
}
