import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/application/drag_out_stager.dart';

import '../../support/fake_remote_service.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

void main() {
  test('导出单个远端文件到临时目录并读出内容', () async {
    final service = FakeRemoteService()
      ..seed('r1', '', const [
        RemoteEntry(path: 'a.txt', isDirectory: false, size: 5),
      ])
      ..seedFile('a.txt', 'hello'.codeUnits);

    final staged = await const DragOutStager().stageRemoteEntry(
      service: service,
      remote: _remote,
      entry: const RemoteEntry(path: 'a.txt', isDirectory: false, size: 5),
    );

    expect(staged.endsWith('a.txt'), isTrue);
    expect(staged.contains('drag-out'), isTrue);
    expect(await File(staged).readAsString(), 'hello');
  });

  test('导出远端文件夹保留目录结构与空目录', () async {
    final service = FakeRemoteService()
      ..seed('r1', '', const [RemoteEntry(path: 'folder', isDirectory: true)])
      ..seed('r1', 'folder', const [
        RemoteEntry(path: 'folder/a.txt', isDirectory: false, size: 1),
        RemoteEntry(path: 'folder/empty', isDirectory: true),
      ])
      ..seedFile('folder/a.txt', [65]);

    final staged = await const DragOutStager().stageRemoteEntry(
      service: service,
      remote: _remote,
      entry: const RemoteEntry(path: 'folder', isDirectory: true),
    );

    expect(Directory(staged).existsSync(), isTrue);
    expect(staged.endsWith('folder'), isTrue);
    expect(await File('$staged/a.txt').readAsString(), 'A');
    expect(Directory('$staged/empty').existsSync(), isTrue);
  });
}
