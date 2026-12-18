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

    test('上传临时目录宿主：优先任务目标根，其次目标文件父目录', () {
      // 远端路径 backup：临时目录放在 backup/.qbackup-tmp，不放在共享根。
      expect(
        LanPathGuard.tempBaseRel('backup/a.txt', taskRoot: 'backup'),
        'backup',
      );
      expect(
        LanPathGuard.tempBaseRel('backup/sub/a.txt', taskRoot: 'backup'),
        'backup',
      );
      // 任务目标就是共享根：临时目录只能落在共享根。
      expect(LanPathGuard.tempBaseRel('backup/a.txt', taskRoot: ''), '');
      expect(LanPathGuard.tempBaseRel('a.txt', taskRoot: ''), '');
      // 旧发送端不带 taskRoot：退回目标文件父目录。
      expect(LanPathGuard.tempBaseRel('backup/a.txt'), 'backup');
      expect(LanPathGuard.tempBaseRel('backup/sub/a.txt'), 'backup/sub');
      expect(LanPathGuard.tempBaseRel('a.txt'), '');
      // taskRoot 与文件不匹配时不能把临时目录放到无关目录，退回父目录。
      expect(
        LanPathGuard.tempBaseRel('backup/a.txt', taskRoot: 'other'),
        'backup',
      );
      expect(
        LanPathGuard.tempBaseRel('backup2/a.txt', taskRoot: 'backup'),
        'backup2',
      );
    });
  });

  group('受保护的操作系统条目过滤', () {
    test('常见 Windows/macOS 系统文件与目录不区分大小写', () {
      for (final name in const [
        'System Volume Information',
        r'$RECYCLE.BIN',
        'pagefile.sys',
        'Hiberfil.SYS',
        'swapfile.sys',
        'DumpStack.log.tmp',
        'desktop.ini',
        'Thumbs.db',
        'bootmgr',
        r'$Windows.~BT',
        '.DS_Store',
      ]) {
        expect(
          LanPathGuard.isProtectedSystemEntry(name),
          isTrue,
          reason: 'should hide "$name"',
        );
      }
      // 只在卷根目录隐藏的目录名：子目录里同名的用户目录不误伤。
      expect(LanPathGuard.isProtectedSystemEntry('Recovery'), isFalse);
      expect(
        LanPathGuard.isProtectedSystemEntry('Recovery', atVolumeRoot: true),
        isTrue,
      );
      expect(
        LanPathGuard.isProtectedSystemEntry('Boot', atVolumeRoot: true),
        isTrue,
      );
      // 普通文件名与只沾边的名字不隐藏。
      expect(LanPathGuard.isProtectedSystemEntry('Backup'), isFalse);
      expect(LanPathGuard.isProtectedSystemEntry('pagefile.sys.txt'), isFalse);
    });

    test('识别卷根目录（跨平台）', () {
      expect(LanPathGuard.isVolumeRoot('D:\\'), isTrue);
      expect(LanPathGuard.isVolumeRoot('D:/'), isTrue);
      expect(LanPathGuard.isVolumeRoot('/'), isTrue);
      expect(LanPathGuard.isVolumeRoot('D:\\Backup'), isFalse);
      expect(
        LanPathGuard.isVolumeRoot('/storage/emulated/0/Download'),
        isFalse,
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
