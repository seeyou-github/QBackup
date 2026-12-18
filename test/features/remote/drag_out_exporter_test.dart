import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/application/drag_out_exporter.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

void main() {
  test('去重键对同一批条目与同一目标文件夹稳定', () {
    const a = RemoteEntry(path: 'a.txt', isDirectory: false, size: 5);
    const b = RemoteEntry(path: 'b.txt', isDirectory: false, size: 6);
    final key = DragOutExporter.dedupeKey(_remote, const [
      a,
      b,
    ], targetDir: r'C:\Users\me\Desktop');
    expect(
      DragOutExporter.dedupeKey(_remote, const [
        a,
        b,
      ], targetDir: r'C:\Users\me\Desktop'),
      key,
    );
    expect(
      DragOutExporter.dedupeKey(_remote, const [
        a,
      ], targetDir: r'C:\Users\me\Desktop'),
      isNot(key),
    );
    // 目标文件夹不同是两条独立任务，不能合并去重。
    expect(
      DragOutExporter.dedupeKey(_remote, const [
        a,
        b,
      ], targetDir: r'D:\Download'),
      isNot(key),
    );
    expect(
      DragOutExporter.dedupeKey(_remote, const [
        RemoteEntry(path: 'a.txt', isDirectory: false, size: 7),
        b,
      ], targetDir: r'C:\Users\me\Desktop'),
      isNot(key),
    );
  });
}
