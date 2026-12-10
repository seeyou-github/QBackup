import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/local/transfer_item_store.dart';
import 'package:qbackup/domain/models/transfer_task.dart';

TransferFileProgress _progress() =>
    TransferFileProgress(const [
        TransferPlanItem(local: 'D:/dl/a.txt', remote: 'src/a.txt', size: 10),
        TransferPlanItem(local: 'D:/dl/b.txt', remote: 'src/b.txt', size: 20),
        TransferPlanItem(local: 'D:/dl/c.txt', remote: 'src/c.txt', size: 30),
      ])
      ..done.add('src/a.txt')
      ..failed.add('src/b.txt')
      ..inFlight['src/c.txt'] = 15;

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qbackup_transfer_items_');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('保存后能读回清单与每项状态，在途字节不落盘', () async {
    final store = TransferItemStore('${dir.path}/items');
    await store.save('dl-1', _progress());

    final loaded = await store.load('dl-1');
    expect(loaded, isNotNull);
    expect(
      [for (final item in loaded!.items) item.remote],
      ['src/a.txt', 'src/b.txt', 'src/c.txt'],
    );
    expect(loaded.items[0].local, 'D:/dl/a.txt');
    expect(loaded.stateOf('src/a.txt'), TransferFileState.complete);
    expect(loaded.stateOf('src/b.txt'), TransferFileState.failed);
    expect(loaded.stateOf('src/c.txt'), TransferFileState.pending);
    // 重启后那条任务已经停了，不应该还显示「传了一半」。
    expect(loaded.inFlight, isEmpty);
  });

  test('清空记录时删掉对应明细，孤儿文件也能清理', () async {
    final store = TransferItemStore('${dir.path}/items');
    await store.save('dl-1', _progress());
    await store.save('dl-2', _progress());
    await store.save('dl-3', _progress());

    await store.remove(['dl-1']);
    expect(await store.load('dl-1'), isNull);
    expect(await store.load('dl-2'), isNotNull);

    // 记录只留最近的若干条：被挤出去的明细在启动时一并删掉。
    await store.prune({'dl-2'});
    expect(await store.load('dl-2'), isNotNull);
    expect(await store.load('dl-3'), isNull);
  });

  test('明细不存在或损坏时返回 null，不抛错', () async {
    final store = TransferItemStore('${dir.path}/items');
    expect(await store.load('missing'), isNull);

    final broken = File('${dir.path}/items/broken.json')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{not json');
    expect(await TransferItemStore(broken.parent.path).load('broken'), isNull);
  });
}
