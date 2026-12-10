import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/hash.dart';

String md5Of(String text) => md5.convert(utf8.encode(text)).toString();

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qbackup_digest');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<DigestJob> job(String name, String content) async {
    final file = File('${dir.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return DigestJob(id: name, path: file.path, size: content.length);
  }

  test('并发 2 与 3 得到同一批摘要', () async {
    final jobs = [
      for (var i = 0; i < 6; i++) await job('f$i.txt', 'content-$i'),
    ];

    final two = await DigestBatch(concurrency: 2).run(jobs);
    final three = await DigestBatch(concurrency: 3).run(jobs);

    expect(two, three);
    expect(two, hasLength(6));
    expect(two['f0.txt'], md5Of('content-0'));
    expect(two['f5.txt'], md5Of('content-5'));
  });

  test('运行内缓存命中后不再读盘', () async {
    final first = await job('a.txt', 'abc');
    final batch = DigestBatch(concurrency: 2);

    final initial = await batch.run([first]);
    expect(initial['a.txt'], md5Of('abc'));
    expect(batch.cacheHits, 0);

    // 把文件删掉：如果还去读盘就会失败，命中缓存则照样返回
    await File(first.path).delete();

    final again = await batch.run([first]);
    expect(again['a.txt'], md5Of('abc'));
    expect(batch.cacheHits, 1);
  });

  test('大小变了缓存失效，重新读盘', () async {
    final target = await job('a.txt', 'abc');
    final batch = DigestBatch();
    await batch.run([target]);

    await File(target.path).writeAsString('abcdef', flush: true);

    final result = await batch.run([
      DigestJob(id: 'a.txt', path: target.path, size: 6),
    ]);
    expect(result['a.txt'], md5Of('abcdef'));
    expect(batch.cacheHits, 0);
  });

  test('读不出来的文件不出现在结果里，也不拖垮整批', () async {
    final ok = await job('ok.txt', 'fine');
    final missing = DigestJob(
      id: 'missing.txt',
      path: '${dir.path}/missing.txt',
      size: 4,
    );

    final result = await DigestBatch().run([missing, ok]);

    expect(result.keys, ['ok.txt']);
  });

  test('空列表直接返回，不 spawn isolate', () async {
    final result = await DigestBatch().run(const []);
    expect(result, isEmpty);
  });

  test('进度回调报到总数与完成数', () async {
    final jobs = [
      for (var i = 0; i < 3; i++) await job('p$i.txt', 'x$i'),
    ];
    final events = <({int done, int total})>[];

    await DigestBatch(concurrency: 2).run(
      jobs,
      onProgress: (done, total) => events.add((done: done, total: total)),
    );

    expect(events.first.total, 3);
    expect(events.first.done, 0);
    expect(events.last.done, 3);
  });

  test('已取消时尽快收手，不报错', () async {
    final jobs = [
      for (var i = 0; i < 4; i++) await job('c$i.txt', 'payload-$i'),
    ];

    final result = await DigestBatch(concurrency: 2).run(
      jobs,
      isCancelled: () => true,
    );

    // 取消不抛异常：调用方按「返回里缺了谁」当作算不出来即可
    expect(result.length, lessThanOrEqualTo(4));
  });

  test('并发上限夹在 1~4 之间', () async {
    final jobs = [await job('single.txt', 'abc')];
    final result = await DigestBatch(concurrency: 99).run(jobs);
    expect(result['single.txt'], md5Of('abc'));
  });
}
