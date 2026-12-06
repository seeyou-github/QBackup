import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/local/download_task_store.dart';
import 'package:qbackup/domain/models/download_task.dart';

DownloadTask _task(
  String id, {
  DownloadTaskStatus status = DownloadTaskStatus.success,
}) => DownloadTask(
  id: id,
  label: '下载 $id',
  targetDir: 'D:/dl',
  status: status,
  startedAt: DateTime.utc(2026, 12, 6, 10),
  finishedAt: status == DownloadTaskStatus.running
      ? null
      : DateTime.utc(2026, 12, 6, 10, 1),
  totalFiles: 3,
  doneFiles: status == DownloadTaskStatus.running ? 1 : 3,
  failedFiles: 0,
  totalBytes: 300,
  doneBytes: status == DownloadTaskStatus.running ? 100 : 300,
  errorCode: status == DownloadTaskStatus.failed
      ? 'webdav.downloadFailed'
      : null,
);

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qbackup_dl_store_');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('保存后能原样读回来（含状态、时间与计数）', () async {
    final store = DownloadTaskStore('${dir.path}/downloads/tasks.json');
    final tasks = [
      _task('dl-1'),
      _task('dl-2', status: DownloadTaskStatus.running),
      _task('dl-3', status: DownloadTaskStatus.failed),
    ];

    await store.save(tasks);
    final loaded = await store.load();

    expect([for (final task in loaded) task.id], ['dl-1', 'dl-2', 'dl-3']);
    expect(loaded[1].status, DownloadTaskStatus.running);
    expect(loaded[1].finishedAt, isNull);
    expect(loaded[0].doneBytes, 300);
    expect(loaded[2].errorCode, 'webdav.downloadFailed');
    expect(loaded[0].targetDir, 'D:/dl');
  });

  test('文件不存在或内容损坏时返回空列表，不抛错', () async {
    final store = DownloadTaskStore('${dir.path}/none/tasks.json');
    expect(await store.load(), isEmpty);

    final broken = File('${dir.path}/broken/tasks.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{not json');
    expect(await DownloadTaskStore(broken.path).load(), isEmpty);

    final wrongShape = File('${dir.path}/shape/tasks.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'tasks': []}));
    expect(await DownloadTaskStore(wrongShape.path).load(), isEmpty);
  });

  test('只保留最近 100 条，避免记录无限长', () async {
    final store = DownloadTaskStore('${dir.path}/tasks.json');
    await store.save([for (var i = 0; i < 120; i++) _task('dl-$i')]);

    final loaded = await store.load();
    expect(loaded, hasLength(DownloadTaskStore.maxTasks));
    // 列表中最新在前：保留前 100 条。
    expect(loaded.first.id, 'dl-0');
    expect(loaded.last.id, 'dl-99');
  });
}
