import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/range_download.dart';
import 'package:qbackup/domain/run/cancellation.dart';

typedef _Read = ({String path, int offset, int? end});

/// 按请求返回可控内容的假远端：记录 offset/end，并按 [ignoreRange] 决定
/// 是「只给这一段」还是「从头发全量」。
class _FakeSource implements RangeSource {
  _FakeSource(this.content, {int? size, this.ignoreRange = false})
    : size = size ?? content.length;

  final List<int> content;
  int? size;
  bool ignoreRange;
  final List<_Read> reads = [];
  AppError? readError;

  @override
  Future<int?> sizeOf(String path) async => size;

  @override
  Future<RangeStream> read(String path, {required int offset, int? end}) async {
    reads.add((path: path, offset: offset, end: end));
    final error = readError;
    if (error != null) throw error;
    // 带了上界就是分段请求：真服务端会回 206，哪怕 offset 是 0。
    final bounded = end != null;
    final resumed = !ignoreRange && (offset > 0 || bounded);
    final bytes = resumed
        ? content.sublist(offset, end ?? content.length)
        : content;
    return RangeStream(
      resumed: resumed,
      stream: Stream<List<int>>.value(bytes),
      totalBytes: content.length,
    );
  }
}

/// 旧断点续传请求会报 416 的假远端：模拟「暂停很久、服务端已不认旧 Range」。
class _StaleResumeSource extends _FakeSource {
  _StaleResumeSource(super.content);

  @override
  Future<RangeStream> read(String path, {required int offset, int? end}) async {
    if (offset > 0) {
      reads.add((path: path, offset: offset, end: end));
      throw const AppError(AppErrorCategory.server, code: 'webdav.416');
    }
    return super.read(path, offset: offset, end: end);
  }
}

void main() {
  late Directory dir;
  late String target;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('range_download');
    target = '${dir.path}/file.bin';
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> writePartial(List<int> bytes) =>
      File('$target.partial').writeAsBytes(bytes);

  List<int> expected(int length) => List<int>.generate(length, (i) => i);

  test('全新下载：写完 .partial 后原子改名，进度单调', () async {
    final source = _FakeSource(expected(10));
    final progress = <int>[];

    final result = await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
      onProgress: progress.add,
    );

    expect(await File(target).readAsBytes(), expected(10));
    expect(await File('$target.partial').exists(), isFalse);
    expect(result.bytes, 10);
    expect(result.resumed, isFalse);
    expect(source.reads.single.offset, 0);
    expect(progress.first, 0);
    expect(progress.last, 10);
    for (var i = 1; i < progress.length; i++) {
      expect(progress[i], greaterThanOrEqualTo(progress[i - 1]));
    }
  });

  test('断点续传：从 .partial 长度起请求 Range 并追加', () async {
    await writePartial(expected(10).sublist(0, 4));
    final source = _FakeSource(expected(10));

    final result = await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
    );

    expect(source.reads.single.offset, 4);
    expect(result.resumedFrom, 4);
    expect(result.resumed, isTrue);
    expect(await File(target).readAsBytes(), expected(10));
    expect(await File('$target.partial').exists(), isFalse);
  });

  test('续传时服务端报错（旧 Range 失效）：清断点从 0 重下一次', () async {
    await writePartial(expected(10).sublist(0, 4));
    final source = _StaleResumeSource(expected(10));

    final result = await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
    );

    // 第一次按旧断点请求（4），服务端报错后清断点重来（0）。
    expect(source.reads.map((read) => read.offset), [4, 0]);
    expect(result.resumedFrom, 0);
    expect(await File(target).readAsBytes(), expected(10));
  });

  test('服务端忽略 Range（200 全量）时截断重写，不重复追加', () async {
    await writePartial(expected(10).sublist(0, 4));
    final source = _FakeSource(expected(10), ignoreRange: true);

    final result = await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
    );

    expect(source.reads.single.offset, 4);
    expect(result.resumedFrom, 0);
    expect(await File(target).readAsBytes(), expected(10));
  });

  test('已完整（.partial 大小等于远端）时直接改名，不再发请求', () async {
    await writePartial(expected(10));
    final source = _FakeSource(expected(10));

    final result = await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
    );

    expect(source.reads, isEmpty);
    expect(result.bytes, 10);
    expect(await File(target).readAsBytes(), expected(10));
  });

  test('.partial 比远端大时丢弃重下', () async {
    await writePartial(expected(20));
    final source = _FakeSource(expected(10));

    await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
    );

    expect(source.reads.single.offset, 0);
    expect(await File(target).readAsBytes(), expected(10));
  });

  test('大小不符：报 integrity 并删除 .partial', () async {
    final source = _FakeSource(expected(10))..size = 12;

    await expectLater(
      const RangeDownloader().download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
      ),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.integrity,
        ),
      ),
    );
    expect(await File('$target.partial').exists(), isFalse);
    expect(await File(target).exists(), isFalse);
  });

  test('取消：保留 .partial 供下次续传', () async {
    final token = CancellationToken();
    final source = _FakeSource(expected(10));
    final future = const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
      cancel: token,
    );
    token.cancel();

    await expectLater(
      future,
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.cancelled,
        ),
      ),
    );
    expect(await File(target).exists(), isFalse);
  });

  test('远端大小未知时按实际写入字节收尾', () async {
    final source = _FakeSource(expected(10), size: null);
    // 服务端不报 total：RangeStream.totalBytes 仍是内容长度，这里验证
    // 不会因为「没有 expectedSize」而误判。
    final result = await const RangeDownloader().download(
      source: source,
      remotePath: 'a.bin',
      localPath: target,
    );

    expect(result.totalBytes, 10);
    expect(await File(target).readAsBytes(), expected(10));
  });

  test('读取失败时保留 .partial 并抛出原错误', () async {
    final source = _FakeSource(expected(10))
      ..readError = const AppError(
        AppErrorCategory.network,
        code: 'webdav.network',
      );

    await expectLater(
      const RangeDownloader().download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
      ),
      throwsA(
        isA<AppError>().having((error) => error.code, 'code', 'webdav.network'),
      ),
    );
    expect(await File(target).exists(), isFalse);
  });

  group('分段并发', () {
    // 10 字节按 4 字节切 → [0,4) [4,8) [8,10)。
    const segmented = RangeDownloader(segmentSizeBytes: 4, concurrency: 2);

    test('段长为 0（不分段）时走单流，分段并发不生效', () async {
      final source = _FakeSource(expected(10));

      final result = await const RangeDownloader(
        segmentSizeBytes: 0,
        concurrency: 4,
      ).download(source: source, remotePath: 'a.bin', localPath: target);

      expect(await File(target).readAsBytes(), expected(10));
      // 单流只有一次不带 end 的 Range 请求，也不产生任何分段临时文件。
      expect(source.reads.length, 1);
      expect(source.reads.single.end, isNull);
      expect(await File('$target.partial.0').exists(), isFalse);
      expect(await File('$target.partial.json').exists(), isFalse);
      expect(result.bytes, 10);
    });

    File segmentFile(int index) => File('$target.partial.$index');
    File layoutFile() => File('$target.partial.json');

    test('按段并发拉取，拼成完整文件并清掉所有临时文件', () async {
      final source = _FakeSource(expected(10));

      final result = await segmented.download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
      );

      expect(await File(target).readAsBytes(), expected(10));
      expect(result.bytes, 10);
      expect(result.resumedFrom, 0);
      // 三段各发一个带区间的请求。
      expect(source.reads.map((read) => read.offset).toSet(), {0, 4, 8});
      expect(source.reads.every((read) => read.end != null), isTrue);
      for (var index = 0; index < 3; index++) {
        expect(await segmentFile(index).exists(), isFalse);
      }
      expect(await layoutFile().exists(), isFalse);
      expect(await File('$target.partial.seg').exists(), isFalse);
      expect(await File('$target.partial').exists(), isFalse);
    });

    test('段级续传：已完成的段不再重下', () async {
      // 预置前两段，以及一个标记布局（总长 10 / 段长 4）的文件。
      await segmentFile(0).writeAsBytes(expected(4));
      await segmentFile(1).writeAsBytes(expected(10).sublist(4, 8));
      await layoutFile().writeAsString('10/4');
      final source = _FakeSource(expected(10));

      final result = await segmented.download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
      );

      // 只补最后一段。
      expect(source.reads.single.offset, 8);
      expect(result.resumedFrom, 8);
      expect(await File(target).readAsBytes(), expected(10));
      expect(await layoutFile().exists(), isFalse);
    });

    test('段长变化时丢弃上一轮的段，重新下', () async {
      // 上一轮按 5 字节切过：留下段 0/1，布局也不一样。
      await segmentFile(0).writeAsBytes(expected(5));
      await layoutFile().writeAsString('10/5');
      final source = _FakeSource(expected(10));

      await segmented.download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
      );

      expect(source.reads, hasLength(3));
      expect(await File(target).readAsBytes(), expected(10));
    });

    test('服务端忽略 Range 时退回单流，写全量而不是塞进某一段', () async {
      final source = _FakeSource(expected(10), ignoreRange: true);

      final result = await segmented.download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
      );

      expect(await File(target).readAsBytes(), expected(10));
      expect(result.resumedFrom, 0);
      // 只有探测那一次请求，后续段全部放弃。
      expect(source.reads, hasLength(1));
      expect(await layoutFile().exists(), isFalse);
    });

    test('取消时保留已下载的段，供下次续传', () async {
      final token = CancellationToken();
      final source = _FakeSource(expected(10));
      final future = segmented.download(
        source: source,
        remotePath: 'a.bin',
        localPath: target,
        cancel: token,
      );
      token.cancel();

      await expectLater(
        future,
        throwsA(
          isA<AppError>().having(
            (error) => error.category,
            'category',
            AppErrorCategory.cancelled,
          ),
        ),
      );
      expect(await File(target).exists(), isFalse);
      // 布局标记留着，下一轮据此判断段长没变、已完成的段可跳过。
      expect(await layoutFile().exists(), isTrue);
    });
  });

  group('discardDownloadPartials', () {
    test('单流、分段、布局与拼接中间文件一起清掉', () async {
      await File('$target.partial').writeAsBytes([1, 2]);
      await File('$target.partial.0').writeAsBytes([3]);
      await File('$target.partial.12').writeAsBytes([4]);
      await File('$target.partial.json').writeAsString('10/4');
      await File('$target.partial.seg').writeAsBytes([5]);
      // 同前缀但不是数字段的文件、别的文件的残留，都不能误删。
      await File('$target.partial.bak').writeAsString('keep');
      await File('${dir.path}/other.bin.partial').writeAsBytes([6]);

      await discardDownloadPartials(target);

      expect(await File('$target.partial').exists(), isFalse);
      expect(await File('$target.partial.0').exists(), isFalse);
      expect(await File('$target.partial.12').exists(), isFalse);
      expect(await File('$target.partial.json').exists(), isFalse);
      expect(await File('$target.partial.seg').exists(), isFalse);
      expect(await File('$target.partial.bak').exists(), isTrue);
      expect(await File('${dir.path}/other.bin.partial').exists(), isTrue);
    });

    test('目录都不存在时也不抛错', () async {
      await discardDownloadPartials('${dir.path}/missing/sub/file.bin');
    });
  });
}
