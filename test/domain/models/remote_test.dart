import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

void main() {
  group('RemoteConfig JSON', () {
    test('WebDAV 往返', () {
      const remote = RemoteConfig(
        id: 'r1',
        name: 'NAS',
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(
          url: 'https://nas.local/dav/',
          vendor: 'nextcloud',
          username: 'u',
          passwordRef: 'ref',
          insecureTls: true,
        ),
      );
      expect(RemoteConfig.fromJson(remote.toJson()).toJson(), remote.toJson());
    });

    test('局域网往返', () {
      const remote = RemoteConfig(
        id: 'd1',
        name: 'PC',
        kind: RemoteKind.lan,
        lan: LanRemoteConfig(
          fingerprint: 'fp',
          alias: 'Desk',
          host: '10.0.0.2',
          port: 9443,
          trusted: true,
        ),
      );
      expect(RemoteConfig.fromJson(remote.toJson()).toJson(), remote.toJson());
    });

    test('config_json 只含非敏感子对象', () {
      const remote = RemoteConfig(
        id: 'r1',
        name: 'NAS',
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(url: 'https://nas.local/dav/'),
      );
      expect(remote.toConfigJson().keys, ['webdav']);
    });
  });

  group('RemoteConfig.validate', () {
    test('合法配置无错误', () {
      const remote = RemoteConfig(
        id: 'r1',
        name: 'NAS',
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(url: 'http://192.168.1.10:8080/dav/'),
      );
      expect(remote.validate(), isEmpty);
    });

    test('id 与名称必填', () {
      const remote = RemoteConfig(
        id: ' ',
        name: '',
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(url: 'https://a.b/'),
      );
      expect(
        remote.validate(),
        containsAll(['remote.id.empty', 'remote.name.empty']),
      );
    });

    test('WebDAV 配置缺失或 URL 非法', () {
      expect(
        const RemoteConfig(
          id: 'r',
          name: 'n',
          kind: RemoteKind.webdav,
        ).validate(),
        contains('remote.webdav.missing'),
      );
      for (final url in ['', 'not a url', 'ftp://host/x']) {
        expect(
          RemoteConfig(
            id: 'r',
            name: 'n',
            kind: RemoteKind.webdav,
            webdav: WebDavRemoteConfig(url: url),
          ).validate(),
          contains('remote.webdav.url.invalid'),
        );
      }
    });

    test('局域网配置与指纹校验', () {
      expect(
        const RemoteConfig(id: 'd', name: 'n', kind: RemoteKind.lan).validate(),
        contains('remote.lan.missing'),
      );
      expect(
        const RemoteConfig(
          id: 'd',
          name: 'n',
          kind: RemoteKind.lan,
          lan: LanRemoteConfig(fingerprint: '', alias: 'x'),
        ).validate(),
        contains('remote.lan.fingerprint.empty'),
      );
    });
  });
}
