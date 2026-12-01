import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/range_download.dart';
import 'package:qbackup/domain/run/cancellation.dart';

typedef _Read = ({String path, int offset});

/// 按请求返回可控内容的假远端：记录 offset，并按 [ignoreRange] 决定
/// 是「只给剩余字节」还是「从头发全量」。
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
  Future<RangeStream> read(String path, {required int offset}) async {
    reads.add((path: path, offset: offset));
    final error = readError;
    if (error != null) throw error;
    final resumed = offset > 0 && !ignoreRange;
    final bytes = resumed ? content.sublist(offset) : content;
    return RangeStream(
      resumed: resumed,
      stream: Stream<List<int>>.value(bytes),
      totalBytes: content.length,
    );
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
}
