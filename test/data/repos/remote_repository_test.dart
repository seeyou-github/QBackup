import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

import '../../support/tmp_config.dart';

void main() {
  late RemoteRepository repo;

  setUp(() async {
    await resetTmpConfig();
    repo = RemoteRepository(tmpJsonFile('remotes'));
  });

  const webdav = RemoteConfig(
    id: 'r1',
    name: '家庭 NAS',
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: 'https://nas.example.com/dav/',
      vendor: 'synology',
      username: 'alice',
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

  test('删除远端', () async {
    await repo.save(webdav);
    await repo.delete('r1');
    expect(await repo.list(), isEmpty);
  });
}
