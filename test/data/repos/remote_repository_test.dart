import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

void main() {
  late AppDatabase db;
  late RemoteRepository repo;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    repo = RemoteRepository(db);
  });
  tearDown(() => db.close());

  const webdav = RemoteConfig(
    id: 'r1',
    name: '家庭 NAS',
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: 'https://nas.example.com/dav/',
      vendor: 'synology',
      username: 'alice',
      passwordRef: 'remote.r1.password',
      insecureTls: true,
    ),
  );

  const lan = RemoteConfig(
    id: 'd1',
    name: '书房电脑',
    kind: RemoteKind.lan,
    lan: LanRemoteConfig(
      fingerprint: 'fp-123',
      alias: 'DeskPC',
      host: '192.168.1.20',
      port: 8443,
      trusted: true,
    ),
  );

  test('WebDAV 远端往返', () async {
    await repo.save(webdav);
    final loaded = (await repo.list()).single;
    expect(loaded.toJson(), webdav.toJson());
  });

  test('局域网远端往返', () async {
    await repo.save(lan);
    final loaded = await repo.findById('d1');
    expect(loaded!.toJson(), lan.toJson());
  });

  test('保存更新名称但保留创建时间', () async {
    await repo.save(webdav);
    final before = await db.select(db.remoteRows).getSingle();

    await repo.save(
      const RemoteConfig(
        id: 'r1',
        name: 'NAS 改名',
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
      ),
    );
    final after = await db.select(db.remoteRows).getSingle();
    expect(after.name, 'NAS 改名');
    expect(after.createdAt, before.createdAt);
    expect(after.updatedAt, greaterThanOrEqualTo(before.updatedAt));
  });

  test('删除远端', () async {
    await repo.save(webdav);
    await repo.delete('r1');
    expect(await repo.list(), isEmpty);
  });
}
