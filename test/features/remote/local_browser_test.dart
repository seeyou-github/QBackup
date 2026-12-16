import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/features/remote/application/local_browser.dart';

void main() {
  group('本地路径工具', () {
    test('归一化盘符、斜杠与 ..', () {
      expect(normalizeLocalPath(r'D:\Download\Test'), 'D:/Download/Test');
      expect(normalizeLocalPath('D:/Download/../Test/./a'), 'D:/Test/a');
      expect(normalizeLocalPath(r'D:\'), 'D:/');
      expect(normalizeLocalPath('/home//user/'), '/home/user');
      expect(normalizeLocalPath(r'\\server\share\dir'), '//server/share/dir');
    });

    test('拼接、取父路径与面包屑', () {
      expect(localJoin('D:/', 'Download'), 'D:/Download');
      expect(localJoin('D:/Download', 'a.txt'), 'D:/Download/a.txt');
      expect(localParent('D:/Download/Test'), 'D:/Download');
      expect(localParent('D:/Download'), 'D:/');
      expect(localParent('D:/'), isNull);
      expect(localParent('/'), isNull);
      expect(localParent('/home/user'), '/home');
      expect(
        localCrumbs('D:/Download/Test').map((crumb) => crumb.path).toList(),
        ['D:/', 'D:/Download', 'D:/Download/Test'],
      );
    });
  });

  group('本地目录操作', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('local_browser_test');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    String pathOf(String name) => normalizeLocalPath('${root.path}/$name');

    test('列出目录：文件夹在前，按名称排序，跳过受保护系统条目', () async {
      final dir = Directory(pathOf('listing'));
      await dir.create(recursive: true);
      await Directory(pathOf('listing/b_dir')).create();
      await Directory(pathOf('listing/a_dir')).create();
      await File(pathOf('listing/z.txt')).writeAsString('z');
      await File(pathOf('listing/A.txt')).writeAsString('A');
      await File(pathOf('listing/desktop.ini')).writeAsString('hidden');

      final entries = await listLocalDirectory(pathOf('listing'));

      expect(entries.map((entry) => entry.name).toList(), [
        'a_dir',
        'b_dir',
        'A.txt',
        'z.txt',
      ]);
      expect(entries.first.isDirectory, isTrue);
      expect(entries.first.path, endsWith('a_dir'));
      expect(entries.last.size, 1);
    });

    test('目录不存在时报 local.notFound', () async {
      await expectLater(
        listLocalDirectory(pathOf('missing')),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'local.notFound',
          ),
        ),
      );
    });

    test('复制目录含子文件并阻止复制到自身/子目录', () async {
      await Directory(pathOf('src/sub')).create(recursive: true);
      await File(pathOf('src/a.txt')).writeAsString('a');
      await File(pathOf('src/sub/b.txt')).writeAsString('b');

      await copyLocalEntry(pathOf('src'), pathOf('copy'));

      expect(await File(pathOf('copy/a.txt')).readAsString(), 'a');
      expect(await File(pathOf('copy/sub/b.txt')).readAsString(), 'b');
      await expectLater(
        copyLocalEntry(pathOf('src'), pathOf('src/sub/self')),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'local.copyIntoSelf',
          ),
        ),
      );
    });

    test('移动与删除；目标已存在时报冲突', () async {
      await File(pathOf('a.txt')).writeAsString('a');
      await File(pathOf('b.txt')).writeAsString('b');
      await Directory(pathOf('dir')).create();
      await File(pathOf('dir/c.txt')).writeAsString('c');

      await moveLocalEntry(pathOf('a.txt'), pathOf('moved.txt'));
      expect(File(pathOf('a.txt')).existsSync(), isFalse);
      expect(await File(pathOf('moved.txt')).readAsString(), 'a');
      await expectLater(
        moveLocalEntry(pathOf('b.txt'), pathOf('moved.txt')),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'local.targetExists',
          ),
        ),
      );

      await deleteLocalEntry(pathOf('dir'));
      expect(Directory(pathOf('dir')).existsSync(), isFalse);
      await deleteLocalEntry(pathOf('missing'));
    });
  });
}
