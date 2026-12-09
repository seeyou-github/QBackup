import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/local/transfer_task_store.dart';
import 'package:qbackup/domain/models/transfer_task.dart';

TransferTask _task(
  String id, {
  TransferTaskStatus status = TransferTaskStatus.success,
  TransferTaskKind kind = TransferTaskKind.download,
}) => TransferTask(
  id: id,
  label: '传输 $id',
  kind: kind,
  targetDir: 'D:/dl',
  status: status,
  startedAt: DateTime.utc(2026, 12, 6, 10),
  finishedAt: status == TransferTaskStatus.running
      ? null
      : DateTime.utc(2026, 12, 6, 10, 1),
  totalFiles: 3,
  doneFiles: status == TransferTaskStatus.running ? 1 : 3,
  failedFiles: 0,
  totalBytes: 300,
  doneBytes: status == TransferTaskStatus.running ? 100 : 300,
  errorCode: status == TransferTaskStatus.failed
      ? 'webdav.downloadFailed'
      : null,
);

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qbackup_transfer_store_');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('保存后能原样读回来（含方向、状态、时间与计数）', () async {
    final store = TransferTaskStore('${dir.path}/downloads/tasks.json');
    final tasks = [
      _task('dl-1'),
      _task(
        'up-2',
        status: TransferTaskStatus.running,
        kind: TransferTaskKind.upload,
      ),
      _task('dl-3', status: TransferTaskStatus.failed),
    ];

    await store.save(tasks);
    final loaded = await store.load();

    expect([for (final task in loaded) task.id], ['dl-1', 'up-2', 'dl-3']);
    expect(loaded[1].status, TransferTaskStatus.running);
    expect(loaded[1].kind, TransferTaskKind.upload);
    expect(loaded[1].isUpload, isTrue);
    expect(loaded[1].finishedAt, isNull);
    expect(loaded[0].doneBytes, 300);
    expect(loaded[2].errorCode, 'webdav.downloadFailed');
    expect(loaded[0].targetDir, 'D:/dl');
  });

  test('暂停的任务把剩余计划和远端设备 id 一起存下来', () async {
    final store = TransferTaskStore('${dir.path}/downloads/tasks.json');
    final paused = TransferTask(
      id: 'dl-paused',
      label: 'Photos',
      remoteId: 'r1',
      targetDir: 'D:/dl',
      status: TransferTaskStatus.paused,
      startedAt: DateTime.utc(2026, 12, 8, 10),
      totalFiles: 3,
      doneFiles: 1,
      totalBytes: 300,
      doneBytes: 100,
      plan: const [
        TransferPlanItem(local: 'D:/dl/b.txt', remote: 'src/b.txt', size: 100),
        TransferPlanItem(local: 'D:/dl/c.txt', remote: 'src/c.txt', size: 100),
      ],
    );

    await store.save([paused]);
    final loaded = (await store.load()).single;

    // 继续时要靠这三样重新起一轮：状态、远端设备、还没传完的项。
    expect(loaded.status, TransferTaskStatus.paused);
    expect(loaded.paused, isTrue);
    expect(loaded.remoteId, 'r1');
    expect(
      [for (final item in loaded.plan) item.remote],
      ['src/b.txt', 'src/c.txt'],
    );
    expect(loaded.plan.first.size, 100);
    // 进度条停在暂停那一刻，不是 0 也不是满格。
    expect(loaded.fraction, closeTo(1 / 3, 0.001));
  });

  test('跑完的任务不再驮着计划，文件里也不写这个字段', () async {
    final store = TransferTaskStore('${dir.path}/done/tasks.json');
    await store.save([_task('dl-1')]);

    // plan 为空就不落盘：一条历史记录没必要背着几万条路径。
    final raw = File('${dir.path}/done/tasks.json').readAsStringSync();
    expect(raw.contains('"plan"'), isFalse);
    expect((await store.load()).single.plan, isEmpty);
  });

  test('旧记录没有 kind 字段时按下载处理', () async {
    final legacy = File('${dir.path}/legacy/tasks.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode([
          {
            'id': 'dl-old',
            'label': '老记录',
            'status': 'success',
            'startedAt': '2026-12-05T10:00:00.000Z',
            'totalFiles': 1,
            'doneFiles': 1,
          },
        ]),
      );

    final loaded = await TransferTaskStore(legacy.path).load();
    expect(loaded.single.kind, TransferTaskKind.download);
    expect(loaded.single.isUpload, isFalse);
  });

  test('文件不存在或内容损坏时返回空列表，不抛错', () async {
    final store = TransferTaskStore('${dir.path}/none/tasks.json');
    expect(await store.load(), isEmpty);

    final broken = File('${dir.path}/broken/tasks.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{not json');
    expect(await TransferTaskStore(broken.path).load(), isEmpty);

    final wrongShape = File('${dir.path}/shape/tasks.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'tasks': []}));
    expect(await TransferTaskStore(wrongShape.path).load(), isEmpty);
  });

  test('只保留最近 100 条，避免记录无限长', () async {
    final store = TransferTaskStore('${dir.path}/tasks.json');
    await store.save([for (var i = 0; i < 120; i++) _task('dl-$i')]);

    final loaded = await store.load();
    expect(loaded, hasLength(TransferTaskStore.maxTasks));
    // 列表中最新在前：保留前 100 条。
    expect(loaded.first.id, 'dl-0');
    expect(loaded.last.id, 'dl-99');
  });
}
