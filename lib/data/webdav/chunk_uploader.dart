import 'dart:io';
import 'dart:math';

import '../../core/errors/app_error.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/run/cancellation.dart';
import 'webdav_path.dart';

/// 一个分块的定位信息。
class ChunkSlice {
  const ChunkSlice({required this.offset, required this.length});

  /// 起始字节（同时也是服务端分块名）。
  final int offset;
  final int length;

  /// 分块名：定长零填充，保证服务端按字典序即按偏移排序。
  String get name => offset.toString().padLeft(chunkNameWidth, '0');

  int get end => offset + length;

  @override
  String toString() => 'ChunkSlice($name, +$length)';
}

/// 分块名宽度：10 位十进制可表示 10GB 偏移，够用。
const int chunkNameWidth = 10;

/// 一次分块上传的静态计划（可单测，不碰网络）。
class ChunkUploadPlan {
  const ChunkUploadPlan({
    required this.remotePath,
    required this.chunkDir,
    required this.chunks,
    required this.totalBytes,
  });

  final String remotePath;

  /// 服务端分块目录：`<dir>/<name>-chunking-<transferId>`。
  final String chunkDir;

  final List<ChunkSlice> chunks;
  final int totalBytes;

  int get chunkCount => chunks.length;

  /// 已存在（续传）的分块名集合 → 仍需上传的分块。
  List<ChunkSlice> missing(Set<String> existing) => [
    for (final chunk in chunks)
      if (!existing.contains(chunk.name)) chunk,
  ];

  /// 已存在的分块字节数，用于续传时的起始进度。
  int existingBytes(Set<String> existing) {
    var total = 0;
    for (final chunk in chunks) {
      if (existing.contains(chunk.name)) total += chunk.length;
    }
    return total;
  }
}

/// 分块计划器：只做切片与命名，不做 IO。
class ChunkPlanner {
  const ChunkPlanner({
    this.chunkSizeBytes = RemoteCapabilities.defaultChunkSizeBytes,
  });

  final int chunkSizeBytes;

  ChunkUploadPlan plan({
    required String remotePath,
    required int totalBytes,
    required String transferId,
  }) {
    final directory = WebDavPath.dirname(remotePath);
    final base = WebDavPath.basename(remotePath);
    final chunkDir = directory.isEmpty
        ? '$base-chunking-$transferId'
        : '$directory/$base-chunking-$transferId';

    final size = chunkSizeBytes <= 0
        ? RemoteCapabilities.defaultChunkSizeBytes
        : chunkSizeBytes;
    final chunks = <ChunkSlice>[];
    for (var offset = 0; offset < totalBytes; offset += size) {
      chunks.add(
        ChunkSlice(offset: offset, length: min(size, totalBytes - offset)),
      );
    }
    return ChunkUploadPlan(
      remotePath: remotePath,
      chunkDir: chunkDir,
      chunks: chunks,
      totalBytes: totalBytes,
    );
  }
}

/// 分块上传所需的最小远端能力（便于用假实现单测）。
abstract class ChunkSink {
  Future<void> mkdir(String path);

  Future<List<RemoteEntry>> list(String path);

  Future<void> putChunk(
    String path,
    Stream<List<int>> data, {
    required int length,
    Map<String, String>? headers,
  });

  Future<void> move(String from, String to, {Map<String, String>? headers});

  Future<void> delete(String path);
}

/// WebDAV 分块上传（设计文档 §6.4/§6.9）。
///
/// 流程：`MKCOL <dir>/<name>-chunking-<id>` → 并发 PUT 各块（块名=偏移）→
/// `MOVE <chunkDir>/.file` 到目标路径完成服务端组装。
/// 续传靠「先列分块目录、跳过已存在块」实现，中断后重跑不会重传已完成块。
///
/// 块之间是并发的（[concurrency] 条连接同时 PUT）：组装顺序只由块名决定，
/// 与到达顺序无关，所以并发不影响正确性，只是把「单连接带宽」变成
/// 「N 条连接带宽」。
class WebDavChunkUploader {
  WebDavChunkUploader({
    required this.sink,
    this.chunkSizeBytes = RemoteCapabilities.defaultChunkSizeBytes,
    this.concurrency = 3,
  }) : planner = ChunkPlanner(chunkSizeBytes: chunkSizeBytes);

  final ChunkSink sink;
  final int chunkSizeBytes;

  /// 同时在传的分块数。
  ///
  /// 与文件级并发相乘（`TransferEngine` 默认 3 个文件）：3×3 = 9 条连接。
  /// 再高对家用 WebDAV 服务端收益递减，还容易被限流。
  final int concurrency;
  final ChunkPlanner planner;

  /// 上传一个本地文件；[onProgress] 收到累计已上传字节（含续传已存在块）。
  Future<ChunkUploadPlan> upload({
    required String remotePath,
    required File file,
    required int totalBytes,
    required String transferId,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
    final plan = planner.plan(
      remotePath: remotePath,
      totalBytes: totalBytes,
      transferId: transferId,
    );
    if (plan.chunks.isEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'webdav.chunk.empty',
        message: 'Empty files should use a plain PUT',
      );
    }

    // 第一次先按「跳过已存在块」续传；如果服务端已经不认这个旧会话（分块目录
    // 被清掉、会话过期、组装 404…），把目录清掉从 0 重传一次。
    var resumeRetryUsed = false;
    while (true) {
      var created = false;
      var hadExisting = false;
      try {
        await sink.mkdir(plan.chunkDir);
        created = true;

        final existing = await _existingChunks(plan);
        hadExisting = existing.isNotEmpty;
        final pending = plan.missing(existing);
        var done = plan.existingBytes(existing);
        onProgress?.call(done);

        if (pending.isNotEmpty) {
          await _putChunks(
            plan: plan,
            file: file,
            pending: pending,
            totalBytes: totalBytes,
            cancel: cancel,
            onChunkDone: (bytes) {
              done += bytes;
              onProgress?.call(done);
            },
          );
        }

        cancel?.throwIfCancelled();
        // 组装：`.file` 是「把该目录的块拼成目标文件」的约定标记。
        await sink.move(
          '${plan.chunkDir}/.file',
          remotePath,
          headers: {'OC-Total-Length': '$totalBytes'},
        );
        return plan;
      } catch (error) {
        // 暂停很久后再继续：旧分块会话可能已被服务端清掉 / 不认。跳过旧块
        // 没有意义，清掉目录从 0 重传一次。
        if (!resumeRetryUsed && hadExisting && _restartFromZeroAfter(error)) {
          resumeRetryUsed = true;
          await _cleanup(plan.chunkDir);
          continue;
        }
        // 网络中断（含暂停断连 / 自动重试）保留分块目录：下次按已存在的块续传，
        // 删了就只能从头再传。其余错误（目录冲突、服务端不认分块、源文件被
        // 截断…）照旧清理，别在服务端堆积半成品。
        if (created && !_keepChunksAfter(error)) await _cleanup(plan.chunkDir);
        rethrow;
      }
    }
  }

  /// 并发传块：N 个 worker 从同一个游标里取块，任一块失败就整体失败。
  ///
  /// 每块用 `openRead(offset, end)` 自己开一个读流，不复用共享句柄：
  /// `RandomAccessFile` 的读位置是共享状态，多 worker 会互相抢位置、读到
  /// 别人的字节。流式读还有个附带好处——10 MiB 的块不再整个读进内存。
  Future<void> _putChunks({
    required ChunkUploadPlan plan,
    required File file,
    required List<ChunkSlice> pending,
    required int totalBytes,
    required void Function(int bytes) onChunkDone,
    CancellationToken? cancel,
  }) async {
    var next = 0;
    Object? failure;
    StackTrace? failureStack;

    Future<void> worker() async {
      while (true) {
        if (failure != null) return;
        if (cancel?.isCancelled ?? false) {
          failure = const AppError(
            AppErrorCategory.cancelled,
            code: 'run.cancelled',
          );
          failureStack = StackTrace.current;
          return;
        }
        final index = next++;
        if (index >= pending.length) return;
        final chunk = pending[index];
        try {
          await sink.putChunk(
            '${plan.chunkDir}/${chunk.name}',
            _exactLength(
              file.openRead(chunk.offset, chunk.end),
              chunk.length,
              chunk.offset,
            ),
            length: chunk.length,
            headers: {'OC-Total-Length': '$totalBytes'},
          );
          onChunkDone(chunk.length);
        } on Object catch (error, stack) {
          // 先记下第一个错误并让其它 worker 自行收尾（它们最多再传完手上
          // 那一块），再统一抛出去触发分块目录清理。
          failure ??= error;
          failureStack ??= stack;
          return;
        }
      }
    }

    final workers = concurrency < 1 ? 1 : concurrency;
    await Future.wait([
      for (var index = 0; index < workers && index < pending.length; index++)
        worker(),
    ]);

    final error = failure;
    if (error != null) {
      Error.throwWithStackTrace(error, failureStack ?? StackTrace.empty);
    }
  }

  /// 校验读到的字节数与分块长度一致。
  ///
  /// 上传途中源文件被截断时，`openRead` 会安静地少读几个字节，而请求头里的
  /// `Content-Length` 还是计划时的长度——那种错要等到 HTTP 层才炸，报出来的
  /// 是网络错误，查不到根因。这里提前把它变成磁盘错误。
  Stream<List<int>> _exactLength(
    Stream<List<int>> source,
    int expected,
    int offset,
  ) async* {
    var seen = 0;
    await for (final bytes in source) {
      seen += bytes.length;
      yield bytes;
    }
    if (seen != expected) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'webdav.chunk.shortRead',
        message: 'Short read at $offset: $seen/$expected',
      );
    }
  }

  /// 分块目录里已存在、且长度与当前计划一致的块名（忽略 `.file` 等标记）。
  ///
  /// 只认名字的话，断线时只写了一半的块会被当成已完成，拼出来的文件是坏的；
  /// 这里用 PROPFIND 的大小再核一遍（服务端不报大小时宁可重传这一块）。
  Future<Set<String>> _existingChunks(ChunkUploadPlan plan) async {
    final expected = {
      for (final chunk in plan.chunks) chunk.name: chunk.length,
    };
    try {
      final entries = await sink.list(plan.chunkDir);
      return {
        for (final entry in entries)
          if (!entry.isDirectory &&
              _isChunkName(entry.name) &&
              expected[entry.name] == entry.size)
            entry.name,
      };
    } on AppError catch (error) {
      if (error.category == AppErrorCategory.network) rethrow;
      // 目录不存在/不可读按「没有已完成块」处理，后续 MKCOL 会补建。
      return const {};
    }
  }

  static bool _isChunkName(String name) =>
      name.isNotEmpty && int.tryParse(name) != null;

  /// 网络错误只说明这次连接断了，不代表分块路线走不通：保留分块目录续传。
  static bool _keepChunksAfter(Object error) =>
      error is AppError && error.category == AppErrorCategory.network;

  /// 旧分块会话失效时是否该丢掉目录、从 0 重传一次。
  ///
  /// 只认服务端/配置/冲突/完整性错误（旧会话 404、组装 409…）；网络错误保留
  /// 分块等上层重试，鉴权/磁盘/取消重来也没用。
  static bool _restartFromZeroAfter(Object error) =>
      error is AppError &&
      switch (error.category) {
        AppErrorCategory.server ||
        AppErrorCategory.config ||
        AppErrorCategory.conflict ||
        AppErrorCategory.integrity => true,
        _ => false,
      };

  Future<void> _cleanup(String chunkDir) async {
    try {
      await sink.delete(chunkDir);
    } on AppError {
      // 清理失败不掩盖原始错误。
    }
  }
}
