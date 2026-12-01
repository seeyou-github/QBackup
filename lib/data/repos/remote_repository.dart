import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm, Value;

import '../../domain/models/remote.dart';
import '../db/app_database.dart';

/// Remotes 表仓储；config_json 只含非敏感字段，口令留在安全存储。
class RemoteRepository {
  RemoteRepository(this._db);

  final AppDatabase _db;

  Future<List<RemoteConfig>> list() async {
    final query = _db.select(_db.remoteRows)
      ..orderBy([(row) => OrderingTerm.asc(row.name)]);
    final rows = await query.get();
    return [for (final row in rows) _toRemote(row)];
  }

  Future<RemoteConfig?> findById(String id) async {
    final row = await (_db.select(
      _db.remoteRows,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toRemote(row);
  }

  Future<void> save(RemoteConfig remote) async {
    await _db.transaction(() async {
      final exists = await _exists(remote.id);
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      final companion = RemoteRowsCompanion(
        name: Value(remote.name),
        kind: Value(remote.kind.name),
        configJson: Value(jsonEncode(remote.toConfigJson())),
        createdAt: exists ? const Value.absent() : Value(now),
        updatedAt: Value(now),
      );
      if (exists) {
        await (_db.update(
          _db.remoteRows,
        )..where((row) => row.id.equals(remote.id))).write(companion);
      } else {
        await _db
            .into(_db.remoteRows)
            .insert(companion.copyWith(id: Value(remote.id)));
      }
    });
  }

  Future<void> delete(String id) =>
      (_db.delete(_db.remoteRows)..where((row) => row.id.equals(id))).go();

  Future<bool> _exists(String id) async {
    final query = _db.selectOnly(_db.remoteRows)
      ..addColumns([_db.remoteRows.id])
      ..where(_db.remoteRows.id.equals(id));
    return await query.getSingleOrNull() != null;
  }

  RemoteConfig _toRemote(RemoteRow row) => RemoteConfig.fromJson({
    'id': row.id,
    'name': row.name,
    'kind': row.kind,
    ...Map<String, dynamic>.from(jsonDecode(row.configJson) as Map),
  });
}
