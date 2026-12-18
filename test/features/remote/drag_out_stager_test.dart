import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/application/drag_out_stager.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('qbackup_drag_out_');
    AppPaths.overrideRoot(root);
  });

  tearDown(() {
    AppPaths.overrideRoot(null);
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('单个文件导出：缓存目录在 drag-out 下，就绪前不算命中', () async {
    const entry = RemoteEntry(path: 'a.txt', isDirectory: false, size: 5);
    final stager = DragOutStager();

    final plan = await stager.prepare(remote: _remote, entries: const [entry]);

    expect(plan.cached, isFalse);
    expect(plan.directory.contains('drag-out'), isTrue);
    expect(plan.paths, hasLength(1));
    expect(plan.paths.single.endsWith('a.txt'), isTrue);
    expect(plan.paths.single.startsWith(plan.directory), isTrue);
    expect(Directory(plan.directory).existsSync(), isTrue);

    await File(plan.paths.single).writeAsString('hello');
    await stager.markReady(plan);

    final again = await stager.prepare(remote: _remote, entries: const [entry]);
    expect(again.cached, isTrue);
    expect(again.directory, plan.directory);
    expect(again.paths, plan.paths);
  });

  test('远端条目大小或修改时间变化后不复用旧缓存', () async {
    final stager = DragOutStager();
    const first = RemoteEntry(path: 'a.txt', isDirectory: false, size: 5);
    final plan = await stager.prepare(remote: _remote, entries: const [first]);
    await File(plan.paths.single).writeAsString('hello');
    await stager.markReady(plan);

    final second = await stager.prepare(
      remote: _remote,
      entries: [
        RemoteEntry(
          path: 'a.txt',
          isDirectory: false,
          size: 6,
          modified: DateTime(2026, 12, 19),
        ),
      ],
    );
    expect(second.cached, isFalse);
    expect(second.directory, isNot(plan.directory));
  });

  test('文件夹不缓存：每次导出都重新准备新目录', () async {
    const folder = RemoteEntry(path: 'folder', isDirectory: true);
    final stager = DragOutStager();

    final first = await stager.prepare(
      remote: _remote,
      entries: const [folder],
    );
    expect(first.cached, isFalse);
    expect(first.paths.single.endsWith('folder'), isTrue);
    // 模拟上次导出留下的文件与就绪标记：不能当成命中，也不能被覆盖。
    final stale = File('${first.paths.single}/old.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    await stager.markReady(first);
    expect(stale.existsSync(), isTrue);

    final second = await stager.prepare(
      remote: _remote,
      entries: const [folder],
    );
    expect(second.cached, isFalse);
    expect(second.directory, isNot(first.directory));
    expect(second.paths.single.endsWith('folder'), isTrue);
    // 上一次导出的副本保留给可能仍在进行的资源管理器复制。
    expect(stale.existsSync(), isTrue);
  });

  test('去重键对同一批条目稳定、条目变化后不同', () {
    const a = RemoteEntry(path: 'a.txt', isDirectory: false, size: 5);
    const b = RemoteEntry(path: 'b.txt', isDirectory: false, size: 6);
    final key = DragOutStager.dedupeKey(_remote, const [a, b]);
    expect(DragOutStager.dedupeKey(_remote, const [a, b]), key);
    expect(DragOutStager.dedupeKey(_remote, const [a]), isNot(key));
    expect(
      DragOutStager.dedupeKey(_remote, const [
        RemoteEntry(path: 'a.txt', isDirectory: false, size: 7),
        b,
      ]),
      isNot(key),
    );
  });
}
