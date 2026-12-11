import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/snapshot_exporter.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/domain/models/sync_trash.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('snapshot_export');
    final src = Directory('${root.path}/src');
    await Directory('${src.path}/Docs/Sub').create(recursive: true);
    await File('${src.path}/Docs/report.txt').writeAsString('report');
    await File('${src.path}/Docs/Sub/deep.txt').writeAsString('deep');
    await File('${src.path}/note.txt').writeAsString('note');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<SnapshotExportResult> export({
    ExcludeRuleSet rules = const ExcludeRuleSet(),
    bool excludeTrash = true,
    String name = SyncSnapshot.fileName,
  }) => exportSyncSnapshot(
    root: '${root.path}/src',
    outputPath: '${root.path}/out/$name',
    rules: rules,
    excludeTrash: excludeTrash,
  );

  test('导出后可回读：条目、大小、md5 与源文件一致', () async {
    final result = await export();

    expect(result.fileCount, 3);
    expect(result.snapshot.length, 3);
    expect(result.snapshot.version, SyncSnapshot.currentVersion);
    expect(result.skipped, isEmpty);
    expect(result.totalBytes, 'report'.length + 'deep'.length + 'note'.length);

    final report = result.snapshot.entryOf('Docs/report.txt')!;
    expect(report.size, 'report'.length);
    expect(report.mtime, isNotNull);
    // mtime 统一存 UTC，应用那边才能直接比。
    expect(report.mtime, endsWith('Z'));
    expect(report.hasDigest, isTrue);
    expect(report.md5, hasLength(32));
    expect(report.md5, report.md5!.toLowerCase());

    // 文件真的落盘，且是 gzip 包（能被应用解码）。
    final file = File('${root.path}/out/${SyncSnapshot.fileName}');
    expect(file.existsSync(), isTrue);
    expect(SyncSnapshot.decode(file.readAsBytesSync()).length, 3);
  });

  test('垃圾箱目录默认不进快照，可关掉', () async {
    final trash = Directory('${root.path}/src/${SyncTrash.dirName}');
    await trash.create(recursive: true);
    await File('${trash.path}/old.bin').writeAsString('x');

    final without = await export();
    expect(without.snapshot.entryOf('${SyncTrash.dirName}/old.bin'), isNull);

    final withTrash = await export(excludeTrash: false);
    expect(
      withTrash.snapshot.entryOf('${SyncTrash.dirName}/old.bin'),
      isNotNull,
    );
  });

  test('排除规则与运行期同语义，被排除的目录不进快照', () async {
    final result = await export(rules: const ExcludeRuleSet(dirs: ['Docs']));

    expect(result.snapshot.entryOf('Docs/report.txt'), isNull);
    expect(result.snapshot.entryOf('Docs/Sub/deep.txt'), isNull);
    expect(result.snapshot.entryOf('note.txt'), isNotNull);
    expect(result.snapshot.length, 1);
  });

  test('空目录不进快照：格式只记录文件', () async {
    await Directory('${root.path}/src/Empty').create();

    final result = await export();

    expect(result.snapshot.files.keys, isNot(contains('Empty')));
    expect(result.snapshot.length, 3);
  });
}
