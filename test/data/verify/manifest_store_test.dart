import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/verify/manifest.dart';
import 'package:qbackup/data/verify/manifest_store.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

class _StoreService extends FakeRemoteService {
  final Map<String, List<int>> files = {};
  final List<String> uploaded = [];
  final List<({String from, String to})> moves = [];

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath,
  ) async {
    uploaded.add(remotePath);
    files[remotePath] = await File(localPath).readAsBytes();
    return super.upload(cfg, localPath, remotePath);
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath,
  ) async {
    final bytes = files[remotePath];
    if (bytes == null) {
      throw const AppError(AppErrorCategory.config, code: 'webdav.notFound');
    }
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
    return super.download(cfg, remotePath, localPath);
  }
}

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
    passwordRef: 'remote.r1.password',
  ),
);

void main() {
  late _StoreService service;

  setUp(() {
    service = _StoreService();
  });

  VerifyManifest manifest() => VerifyManifest(
    taskId: 't1',
    generatedAt: DateTime.utc(2026, 12, 1),
    files: const {'a.txt': ManifestFile(size: 3, sha256: 'aa')},
  );

  test('无 move 时直接上传正式清单路径', () async {
    final store = ManifestStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
    );

    await store.save(manifest());

    expect(service.uploaded, ['backup/.qbackup/manifest/t1.manifest.json.gz']);
    final loaded = await store.load('t1');
    expect(loaded!.files['a.txt']!.sha256, 'aa');
    expect(loaded.version, VerifyManifest.currentVersion);
  });

  test('有 move 时先传 .tmp 再原子替换', () async {
    final store = ManifestStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
      move: (cfg, from, to) async => service.moves.add((from: from, to: to)),
    );

    await store.save(manifest());

    expect(service.uploaded, [
      'backup/.qbackup/manifest/t1.manifest.json.gz.tmp',
    ]);
    expect(service.moves, [
      (
        from: 'backup/.qbackup/manifest/t1.manifest.json.gz.tmp',
        to: 'backup/.qbackup/manifest/t1.manifest.json.gz',
      ),
    ]);
  });

  test('清单不存在返回 null', () async {
    final store = ManifestStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
    );

    expect(await store.load('missing'), isNull);
  });

  test('清单内容损坏时返回 null 而不是空清单', () async {
    final store = ManifestStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
    );
    service.files['backup/.qbackup/manifest/t1.manifest.json.gz'] =
        'not a gzip payload'.codeUnits;

    expect(await store.load('t1'), isNull);
  });

  test('save 写出 v2 清单，load 读回策略与设备标识', () async {
    final store = ManifestStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
    );

    await store.save(
      VerifyManifest(
        taskId: 't1',
        generatedAt: DateTime.utc(2026, 12, 1),
        policy: ChecksumPolicy.md5,
        deviceId: 'pc-01',
        files: const {'a.txt': ManifestFile(size: 3, md5: 'aa')},
      ),
    );

    final loaded = (await store.load('t1'))!;
    expect(loaded.policy, ChecksumPolicy.md5);
    expect(loaded.deviceId, 'pc-01');
    expect(loaded.files['a.txt']!.md5, 'aa');
  });
}
