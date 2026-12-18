import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qbackup/data/lan/protocol.dart';
import 'package:qbackup/data/lan/server.dart';

void main() {
  test('临时目录为空时删除，有残留文件时保留', () async {
    final root = await Directory.systemTemp.createTemp('lan_temp_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final temp = Directory(p.join(root.path, lanTempDirName));
    await temp.create();
    expect(await temp.exists(), isTrue);

    await removeLanTempDirIfEmpty(root.path);
    expect(await temp.exists(), isFalse);

    // 仍有 .part/.json 残留（可续传）时保留目录与文件。
    await temp.create();
    final part = File(p.join(temp.path, 'u1.part'));
    await part.writeAsString('x');
    await removeLanTempDirIfEmpty(root.path);
    expect(await temp.exists(), isTrue);
    expect(await part.exists(), isTrue);

    // 删掉残留后再收尾，目录消失。
    await part.delete();
    await removeLanTempDirIfEmpty(root.path);
    expect(await temp.exists(), isFalse);
  });

  test('目录不存在或根为空时静默跳过', () async {
    final root = await Directory.systemTemp.createTemp('lan_temp_none_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    await removeLanTempDirIfEmpty(root.path);
    await removeLanTempDirIfEmpty('');
    expect(await root.exists(), isTrue);
  });

  test('目标远端路径文件夹内的临时目录可整体清空残留', () async {
    final root = await Directory.systemTemp.createTemp('lan_temp_clear_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final targetDir = Directory(p.join(root.path, 'backup'));
    final temp = Directory(p.join(targetDir.path, lanTempDirName));
    await temp.create(recursive: true);
    await File(p.join(temp.path, 'u1.part')).writeAsString('partial');
    await File(p.join(temp.path, 'u1.json')).writeAsString('{}');

    expect(await clearLanTempDir(targetDir.path), isTrue);
    expect(await temp.exists(), isFalse);
    // 目标目录本身与用户文件不受影响。
    expect(await targetDir.exists(), isTrue);
    // 再清一次：目录已不存在，幂等返回 false。
    expect(await clearLanTempDir(targetDir.path), isFalse);
    expect(await clearLanTempDir(''), isFalse);
  });
}
