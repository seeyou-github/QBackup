import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

import '../../support/tmp_config.dart';

void main() {
  late RemoteRepository repo;

  setUp(() async {
    await resetTmpConfig();
    repo = RemoteRepository(tmpRemotes());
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

  test('list 保持保存顺序，reorder 持久化新顺序', () async {
    const a = RemoteConfig(
      id: 'a',
      name: '乙设备',
      kind: RemoteKind.webdav,
      webdav: WebDavRemoteConfig(url: 'https://b.example.com/dav/'),
    );
    const b = RemoteConfig(
      id: 'b',
      name: '甲设备',
      kind: RemoteKind.webdav,
      webdav: WebDavRemoteConfig(url: 'https://a.example.com/dav/'),
    );
    const c = RemoteConfig(
      id: 'c',
      name: '丙设备',
      kind: RemoteKind.lan,
      lan: LanRemoteConfig(fingerprint: 'fp-c', alias: 'PC'),
    );
    await repo.save(a);
    await repo.save(b);
    await repo.save(c);

    // 不再按名称排序：按保存顺序返回。
    expect((await repo.list()).map((remote) => remote.id), ['a', 'b', 'c']);

    await repo.reorder(['c', 'a', 'b']);
    expect((await repo.list()).map((remote) => remote.id), ['c', 'a', 'b']);

    // 未知 id 忽略；未列出的设备按原相对顺序补在末尾（先是 c，再是 a）。
    await repo.reorder(['b', 'missing']);
    expect((await repo.list()).map((remote) => remote.id), ['b', 'c', 'a']);
  });
}
