import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/local/local_remote_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

void main() {
  late Directory root;
  late LocalRemoteService service;
  late RemoteConfig cfg;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('local_remote');
    service = LocalRemoteService();
    cfg = RemoteConfig(
      id: 'local',
      name: 'local',
      kind: RemoteKind.local,
      local: LocalRemoteConfig(rootPath: root.path),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('lists, creates and uploads inside the root', () async {
    await service.mkdir(cfg, 'photos');
    final source = File('${root.path}${Platform.pathSeparator}src.bin')
      ..writeAsBytesSync([1, 2, 3]);

    await (await service.upload(cfg, source.path, 'photos/a.bin')).done;
    await source.delete();

    final entries = await service.list(cfg, 'photos');
    expect(entries.map((entry) => entry.path), contains('photos/a.bin'));
    expect(entries.single.size, 3);
  });

  test('accepts an absolute path that stays inside the root', () async {
    // 任务里的 remote.path 就是绝对目标目录，必须直接可用。
    final target = '${root.path}${Platform.pathSeparator}inner';
    await Directory(target).create(recursive: true);
    File('$target${Platform.pathSeparator}x.txt').writeAsStringSync('x');

    final entries = await service.list(cfg, target);
    expect(entries.single.path.endsWith('x.txt'), isTrue);

    final absolute = File('$target${Platform.pathSeparator}x.txt')
        .absolute
        .path;
    await service.delete(cfg, absolute);
    expect(File(absolute).existsSync(), isFalse);
  });

  test('rejects absolute paths outside the root', () async {
    final outside = await Directory.systemTemp.createTemp('local_outside');
    addTearDown(() => outside.delete(recursive: true));

    await expectLater(
      service.list(cfg, outside.path),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'local.path.traversal',
        ),
      ),
    );
  });

  test('rejects relative traversal', () async {
    await expectLater(
      service.list(cfg, '../escape'),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'local.path.traversal',
        ),
      ),
    );
  });

  test('reads a byte range for L3 verification', () async {
    File('${root.path}${Platform.pathSeparator}a.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync([9, 8, 7, 6]);

    expect(await service.readRange(cfg, 'a.bin', 1, 2), [8, 7]);
  });

  test('moves and deletes entries', () async {
    await service.mkdir(cfg, 'a');
    File('${root.path}${Platform.pathSeparator}a${Platform.pathSeparator}1.txt')
        .writeAsStringSync('1');

    await service.move(cfg, 'a/1.txt', 'a/2.txt');
    expect(
      File(
        '${root.path}${Platform.pathSeparator}a${Platform.pathSeparator}2.txt',
      ).existsSync(),
      isTrue,
    );

    await service.delete(cfg, 'a/2.txt');
    expect(await service.list(cfg, 'a'), isEmpty);
  });
}
