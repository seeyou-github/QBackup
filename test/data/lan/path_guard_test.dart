import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/lan/path_guard.dart';
import 'package:qbackup/data/lan/protocol.dart';

Matcher _throwsLanCode(String code) =>
    throwsA(isA<AppError>().having((error) => error.code, 'code', code));

void main() {
  group('相对路径规范化', () {
    test('允许空串（根目录）与正常相对路径', () {
      expect(LanPathGuard.tryNormalize(''), '');
      expect(
        LanPathGuard.tryNormalize('Backup/Photos/2026'),
        'Backup/Photos/2026',
      );
      expect(LanPathGuard.tryNormalize('中文 目录/a.txt'), '中文 目录/a.txt');
      expect(LanPathGuard.tryNormalize('.Delete/old.txt'), '.Delete/old.txt');
      expect(LanPathGuard.tryNormalize(''), '');
      expect(LanPathGuard.tryNormalize('', allowEmpty: false), isNull);
    });

    test('拒绝绝对路径、穿越、非法字符与保留名', () {
      const invalid = [
        '/etc/passwd',
        'C:/Windows',
        r'a\b',
        '..',
        'a/../b',
        'a/./b',
        'a//b',
        'a/',
        '/a',
        '.qbackup-tmp',
        'a/.QBACKUP-TMP/x',
        'CON',
        'con.txt',
        'folder/NUL',
        'folder/COM1',
        'bad|name',
        'bad?name',
        'trail.',
        'trail ',
        'bad\u0001name',
        'a\u0000b',
      ];
      for (final raw in invalid) {
        expect(
          LanPathGuard.tryNormalize(raw),
          isNull,
          reason: 'should reject "$raw"',
        );
      }
    });

    test('normalize 对非法路径抛出 lan.path.outsideRoot', () {
      expect(
        () => LanPathGuard.normalize('../escape'),
        _throwsLanCode(lanErrPathOutsideRoot),
      );
    });
  });

  group('共享根目录内解析', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('lan_guard_');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('已存在路径可以解析，缺失路径报 lan.path.notFound', () async {
      await Directory(p.join(root.path, 'Backup', 'Photos'))
          .create(recursive: true);
      final resolved = await LanPathGuard.existingUnderRoot(
        root.path,
        'Backup/Photos',
      );
      expect(resolved, p.join(root.path, 'Backup', 'Photos'));
      expect(await LanPathGuard.existingUnderRoot(root.path, ''), root.path);

      await expectLater(
        LanPathGuard.existingUnderRoot(root.path, 'Backup/Missing'),
        _throwsLanCode(lanErrPathNotFound),
      );
    });

    test('mkdir 逐段创建目录；遇到同名文件报冲突', () async {
      final created = await LanPathGuard.mkdirUnderRoot(
        root.path,
        'Backup/2026',
      );
      expect(Directory(created).existsSync(), isTrue);

      await File(p.join(root.path, 'Backup', 'file.txt')).writeAsString('x');
      await expectLater(
        LanPathGuard.mkdirUnderRoot(root.path, 'Backup/file.txt'),
        _throwsLanCode(lanErrPathConflict),
      );
      await expectLater(
        LanPathGuard.mkdirUnderRoot(root.path, 'Backup/file.txt/sub'),
        _throwsLanCode(lanErrPathConflict),
      );
    });

    test('上传目标文件：创建父目录；目标是目录时报冲突', () async {
      final target = await LanPathGuard.targetFileUnderRoot(
        root.path,
        'Backup/a/b.txt',
      );
      expect(target, p.join(root.path, 'Backup', 'a', 'b.txt'));
      expect(Directory(p.join(root.path, 'Backup', 'a')).existsSync(), isTrue);
      // 已存在的文件允许覆盖。
      await File(target).writeAsString('old');
      expect(
        await LanPathGuard.targetFileUnderRoot(root.path, 'Backup/a/b.txt'),
        target,
      );
      // 目标是目录：拒绝。
      await Directory(p.join(root.path, 'Backup', 'dir')).create();
      await expectLater(
        LanPathGuard.targetFileUnderRoot(root.path, 'Backup/dir'),
        _throwsLanCode(lanErrPathConflict),
      );
    });

    test('越界路径不会触碰根目录之外的位置', () async {
      final outside = await Directory.systemTemp.createTemp('lan_outside_');
      addTearDown(() async {
        if (await outside.exists()) await outside.delete(recursive: true);
      });
      await expectLater(
        LanPathGuard.targetFileUnderRoot(
          root.path,
          '../${p.basename(outside.path)}/x',
        ),
        _throwsLanCode(lanErrPathOutsideRoot),
      );
      await expectLater(
        LanPathGuard.existingUnderRoot(
          root.path,
          '../${p.basename(outside.path)}',
        ),
        _throwsLanCode(lanErrPathOutsideRoot),
      );
    });
  });
}
