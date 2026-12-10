import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/chunk_uploader.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/run/cancellation.dart';

typedef _Put = ({
  String path,
  int length,
  List<int> bytes,
  Map<String, String>? headers,
});

typedef _Move = ({String from, String to, Map<String, String>? headers});

class _FakeSink implements ChunkSink {
  final List<String> mkdirs = [];
  final List<_Put> puts = [];
  final List<_Move> moves = [];
  final List<String> deletes = [];
  final Map<String, List<RemoteEntry>> listings = {};
  AppError? putError;
  AppError? listError;

  @override
  Future<void> mkdir(String path) async => mkdirs.add(path);

  @override
  Future<List<RemoteEntry>> list(String path) async {
    final error = listError;
    if (error != null) throw error;
    return listings[path] ?? const [];
  }

  @override
  Future<void> putChunk(
    String path,
    Stream<List<int>> data, {
    required int length,
    Map<String, String>? headers,
  }) async {
    final error = putError;
    if (error != null) throw error;
    final bytes = <int>[];
    await for (final chunk in data) {
      bytes.addAll(chunk);
    }
    puts.add((path: path, length: length, bytes: bytes, headers: headers));
  }

  @override
  Future<void> move(
    String from,
    String to, {
    Map<String, String>? headers,
  }) async => moves.add((from: from, to: to, headers: headers));

  @override
  Future<void> delete(String path) async => deletes.add(path);
}

/// 卡在闸门上的 sink：用来验证「多块同时在传」。
class _GatedSink extends _FakeSink {
  _GatedSink(this.expected);

  /// 期望同时在传的块数；到齐了就放行。
  final int expected;
  final Completer<void> allStarted = Completer<void>();
  Completer<void>? gate;
  int inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<void> putChunk(
    String path,
    Stream<List<int>> data, {
    required int length,
    Map<String, String>? headers,
  }) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    if (!allStarted.isCompleted && inFlight >= expected) allStarted.complete();
    try {
      await gate!.future;
      await super.putChunk(path, data, length: length, headers: headers);
    } finally {
      inFlight--;
    }
  }
}

/// 旧分块会话失效的假服务端：第一次补传就报错，清掉目录后第二次能正常传。
class _StaleSessionSink extends _FakeSink {
  _StaleSessionSink() {
    listings['backup/big.bin-chunking-t1'] = const [
      RemoteEntry(
        path: 'backup/big.bin-chunking-t1/0000000000',
        isDirectory: false,
        size: 4,
      ),
    ];
  }

  bool failedOnce = false;

  @override
  Future<void> putChunk(
    String path,
    Stream<List<int>> data, {
    required int length,
    Map<String, String>? headers,
  }) async {
    if (!failedOnce) {
      failedOnce = true;
      throw const AppError(AppErrorCategory.server, code: 'webdav.409');
    }
    return super.putChunk(path, data, length: length, headers: headers);
  }

  @override
  Future<void> delete(String path) async {
    deletes.add(path);
    listings.remove(path);
  }
}

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chunk_upload');
    file = File('${dir.path}/big.bin');
    // 10 字节，配合 4 字节分块 → 4/4/2 三块。
    await file.writeAsBytes(List<int>.generate(10, (i) => i));
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('ChunkPlanner', () {
    test('按固定大小切片，最后一块取余数', () {
      const planner = ChunkPlanner(chunkSizeBytes: 10 * 1024 * 1024);
      final plan = planner.plan(
        remotePath: 'backup/a.bin',
        totalBytes: 25 * 1024 * 1024,
        transferId: 't1',
      );

      expect(plan.chunkDir, 'backup/a.bin-chunking-t1');
      expect(plan.chunkCount, 3);
      expect(plan.chunks.map((c) => c.offset), [0, 10485760, 20971520]);
      expect(plan.chunks.map((c) => c.length), [
        10485760,
        10485760,
        5 * 1024 * 1024,
      ]);
      // 定长零填充：字典序 == 偏移序。
      expect(plan.chunks.map((c) => c.name), [
        '0000000000',
        '0010485760',
        '0020971520',
      ]);
    });

    test('根目录下的文件不产生前导斜杠', () {
      const planner = ChunkPlanner(chunkSizeBytes: 4);
      final plan = planner.plan(
        remotePath: 'a.bin',
        totalBytes: 5,
        transferId: 'x',
      );
      expect(plan.chunkDir, 'a.bin-chunking-x');
      expect(plan.chunkCount, 2);
    });

    test('默认分块大小取 10MiB', () {
      const planner = ChunkPlanner();
      final plan = planner.plan(
        remotePath: 'a.bin',
        totalBytes: RemoteCapabilities.defaultChunkSizeBytes * 2,
        transferId: 'x',
      );
      expect(plan.chunkCount, 2);
    });

    test('missing/existingBytes 按已存在块计算续传', () {
      const planner = ChunkPlanner(chunkSizeBytes: 4);
      final plan = planner.plan(
        remotePath: 'a.bin',
        totalBytes: 10,
        transferId: 'x',
      );

      expect(plan.missing({'0000000000'}).map((c) => c.name), [
        '0000000004',
        '0000000008',
      ]);
      expect(plan.existingBytes({'0000000000', '0000000004'}), 8);
      expect(plan.missing({'0000000000', '0000000004', '0000000008'}), isEmpty);
    });
  });

  group('WebDavChunkUploader', () {
    late _FakeSink sink;
    late WebDavChunkUploader uploader;

    setUp(() {
      sink = _FakeSink();
      uploader = WebDavChunkUploader(sink: sink, chunkSizeBytes: 4);
    });
    Future<ChunkUploadPlan> upload({CancellationToken? cancel}) =>
        uploader.upload(
          remotePath: 'backup/big.bin',
          file: file,
          totalBytes: 10,
          transferId: 't1',
          cancel: cancel,
        );

    test('逐块 PUT 后 MOVE .file 组装到目标路径', () async {
      final progress = <int>[];
      final plan = await uploader.upload(
        remotePath: 'backup/big.bin',
        file: file,
        totalBytes: 10,
        transferId: 't1',
        onProgress: progress.add,
      );

      expect(plan.chunkCount, 3);
      expect(sink.mkdirs, ['backup/big.bin-chunking-t1']);
      // 块是并发传的，落到 puts 的顺序不保证；按路径排序后再断言内容。
      final puts = [...sink.puts]..sort((a, b) => a.path.compareTo(b.path));
      expect(puts.map((p) => p.path), [
        'backup/big.bin-chunking-t1/0000000000',
        'backup/big.bin-chunking-t1/0000000004',
        'backup/big.bin-chunking-t1/0000000008',
      ]);
      // 块内容按偏移取，且长度正确。
      expect(puts[0].bytes, [0, 1, 2, 3]);
      expect(puts[1].bytes, [4, 5, 6, 7]);
      expect(puts[2].bytes, [8, 9]);
      expect(puts.map((p) => p.length), [4, 4, 2]);
      // 每块都带总长度，服务端据此校验配额。
      expect(
        sink.puts.every((p) => p.headers?['OC-Total-Length'] == '10'),
        isTrue,
      );

      final move = sink.moves.single;
      expect(move.from, 'backup/big.bin-chunking-t1/.file');
      expect(move.to, 'backup/big.bin');
      expect(move.headers?['OC-Total-Length'], '10');
      expect(sink.deletes, isEmpty);

      expect(progress.first, 0);
      expect(progress.last, 10);
    });

    test('续传：跳过已存在块，只补缺失块并从已上传字节起报进度', () async {
      sink.listings['backup/big.bin-chunking-t1'] = const [
        RemoteEntry(
          path: 'backup/big.bin-chunking-t1/0000000000',
          isDirectory: false,
          size: 4,
        ),
        RemoteEntry(
          path: 'backup/big.bin-chunking-t1/0000000004',
          isDirectory: false,
          size: 4,
        ),
        // 目录标记与 `.file` 不能当分块。
        RemoteEntry(
          path: 'backup/big.bin-chunking-t1/.file',
          isDirectory: false,
          size: 0,
        ),
      ];
      final progress = <int>[];

      await uploader.upload(
        remotePath: 'backup/big.bin',
        file: file,
        totalBytes: 10,
        transferId: 't1',
        onProgress: progress.add,
      );

      expect(sink.puts.map((p) => p.path), [
        'backup/big.bin-chunking-t1/0000000008',
      ]);
      expect(sink.puts.single.bytes, [8, 9]);
      expect(progress.first, 8);
      expect(progress.last, 10);
    });

    test('长度不符的分块当作没传过，重新上传（防半截块拼进文件）', () async {
      sink.listings['backup/big.bin-chunking-t1'] = const [
        RemoteEntry(
          path: 'backup/big.bin-chunking-t1/0000000000',
          isDirectory: false,
          // 计划里这块是 4 字节：断线时只写了一半。
          size: 2,
        ),
      ];

      await upload();

      expect(sink.puts, hasLength(3));
      expect(sink.moves, hasLength(1));
    });

    test('旧分块会话失效：清掉目录从 0 重传一次', () async {
      final stale = _StaleSessionSink();
      // 串行，保证「第一次补传报错」发生时没有别的块已经写进去。
      final retrying = WebDavChunkUploader(
        sink: stale,
        chunkSizeBytes: 4,
        concurrency: 1,
      );

      await retrying.upload(
        remotePath: 'backup/big.bin',
        file: file,
        totalBytes: 10,
        transferId: 't1',
      );

      // 旧目录被清掉，三块全部重传，最后照常 MOVE 组装。
      expect(stale.deletes, ['backup/big.bin-chunking-t1']);
      expect(stale.puts, hasLength(3));
      expect(stale.moves, hasLength(1));
    });

    test('分块目录列不出来时按「无已完成块」继续', () async {
      sink.listError = const AppError(
        AppErrorCategory.config,
        code: 'webdav.notFound',
      );

      await upload();

      expect(sink.puts, hasLength(3));
      expect(sink.moves, hasLength(1));
    });

    test('上传失败时清理分块目录并抛出原错误', () async {
      sink.putError = const AppError(
        AppErrorCategory.server,
        code: 'webdav.500',
      );

      await expectLater(
        upload(),
        throwsA(isA<AppError>().having((e) => e.code, 'code', 'webdav.500')),
      );
      expect(sink.deletes, ['backup/big.bin-chunking-t1']);
      expect(sink.moves, isEmpty);
    });

    test('网络中断保留分块目录，下次继续时按块续传', () async {
      sink.putError = const AppError(
        AppErrorCategory.network,
        code: 'webdav.network',
      );

      await expectLater(
        upload(),
        throwsA(
          isA<AppError>().having((e) => e.code, 'code', 'webdav.network'),
        ),
      );
      // 断线不是「服务端不支持分块」：已经传上去的块留着，重试/继续时跳过。
      expect(sink.deletes, isEmpty);
      expect(sink.moves, isEmpty);
    });

    test('取消后停止并清理', () async {
      final token = CancellationToken();
      final future = upload(cancel: token);
      token.cancel();

      await expectLater(
        future,
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.cancelled,
          ),
        ),
      );
      expect(sink.deletes, ['backup/big.bin-chunking-t1']);
    });

    test('空文件拒绝走分块，交给整文件 PUT', () async {
      await expectLater(
        uploader.upload(
          remotePath: 'backup/empty.bin',
          file: file,
          totalBytes: 0,
          transferId: 't1',
        ),
        throwsA(
          isA<AppError>().having((e) => e.code, 'code', 'webdav.chunk.empty'),
        ),
      );
      expect(sink.mkdirs, isEmpty);
    });

    test('分块并发：多块同时在传，不是一块接一块', () async {
      final gated = _GatedSink(3)..gate = Completer<void>();
      final concurrent = WebDavChunkUploader(
        sink: gated,
        chunkSizeBytes: 4,
        concurrency: 3,
      );

      final future = concurrent.upload(
        remotePath: 'backup/big.bin',
        file: file,
        totalBytes: 10,
        transferId: 't1',
      );
      // 三块都开传了才放行；如果退化成串行，这里会一直等到超时。
      await gated.allStarted.future.timeout(const Duration(seconds: 5));
      expect(gated.maxInFlight, 3);

      gated.gate!.complete();
      final plan = await future;
      expect(plan.chunkCount, 3);
      expect(gated.puts, hasLength(3));
    });

    test('concurrency = 1 时退回串行，块顺序固定', () async {
      final serial = WebDavChunkUploader(
        sink: sink,
        chunkSizeBytes: 4,
        concurrency: 1,
      );

      await serial.upload(
        remotePath: 'backup/big.bin',
        file: file,
        totalBytes: 10,
        transferId: 't1',
      );

      expect(sink.puts.map((p) => p.path), [
        'backup/big.bin-chunking-t1/0000000000',
        'backup/big.bin-chunking-t1/0000000004',
        'backup/big.bin-chunking-t1/0000000008',
      ]);
    });

    test('源文件被截断时报 shortRead，而不是让 HTTP 层报网络错误', () async {
      final short = File('${dir.path}/short.bin');
      await short.writeAsBytes([1, 2, 3]);

      await expectLater(
        uploader.upload(
          remotePath: 'backup/short.bin',
          file: short,
          totalBytes: 10,
          transferId: 't1',
        ),
        throwsA(
          isA<AppError>().having(
            (e) => e.code,
            'code',
            'webdav.chunk.shortRead',
          ),
        ),
      );
      expect(sink.deletes, ['backup/short.bin-chunking-t1']);
    });
  });
}
