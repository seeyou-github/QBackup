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

/// 分块名宽度：10 位十进制可表示 10GB 偏移，Nextcloud 侧足够。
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

/// Nextcloud / ownCloud 分块上传（设计文档 §6.4/§6.9）。
///
/// 流程：`MKCOL <dir>/<name>-chunking-<id>` → 逐块 PUT（块名=偏移）→
/// `MOVE <chunkDir>/.file` 到目标路径完成服务端组装。
/// 续传靠「先列分块目录、跳过已存在块」实现，中断后重跑不会重传已完成块。
class WebDavChunkUploader {
  WebDavChunkUploader({
    required this.sink,
    this.chunkSizeBytes = RemoteCapabilities.defaultChunkSizeBytes,
    this.concurrency = 2,
  }) : planner = ChunkPlanner(chunkSizeBytes: chunkSizeBytes);

  final ChunkSink sink;
  final int chunkSizeBytes;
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

    var created = false;
    try {
      await sink.mkdir(plan.chunkDir);
      created = true;

      final existing = await _existingChunks(plan.chunkDir);
      final pending = plan.missing(existing);
      var done = plan.existingBytes(existing);
      onProgress?.call(done);

      final source = await file.open();
      try {
        for (final chunk in pending) {
          cancel?.throwIfCancelled();
          await source.setPosition(chunk.offset);
          final bytes = await source.read(chunk.length);
          if (bytes.length != chunk.length) {
            throw AppError(
              AppErrorCategory.disk,
              code: 'webdav.chunk.shortRead',
              message:
                  'Short read at ${chunk.offset}: ${bytes.length}/${chunk.length}',
            );
          }
          await sink.putChunk(
            '${plan.chunkDir}/${chunk.name}',
            Stream<List<int>>.value(bytes),
            length: chunk.length,
            headers: {'OC-Total-Length': '$totalBytes'},
          );
          done += chunk.length;
          onProgress?.call(done);
        }
      } finally {
        await source.close();
      }

      cancel?.throwIfCancelled();
      // 组装：Nextcloud 用 `.file` 作为「把该目录的块拼成目标文件」的标记。
      await sink.move(
        '${plan.chunkDir}/.file',
        remotePath,
        headers: {'OC-Total-Length': '$totalBytes'},
      );
      return plan;
    } catch (error) {
      // 失败时清掉分块目录，避免服务端堆积半成品；已完成的块也一并丢弃
      // （重跑会重新上传，语义比残留脏目录更可预期）。
      if (created) await _cleanup(plan.chunkDir);
      rethrow;
    }
  }

  /// 分块目录里已存在的块名（只认纯数字命名，忽略 `.file` 等标记）。
  Future<Set<String>> _existingChunks(String chunkDir) async {
    try {
      final entries = await sink.list(chunkDir);
      return {
        for (final entry in entries)
          if (!entry.isDirectory && _isChunkName(entry.name)) entry.name,
      };
    } on AppError catch (error) {
      if (error.category == AppErrorCategory.network) rethrow;
      // 目录不存在/不可读按「没有已完成块」处理，后续 MKCOL 会补建。
      return const {};
    }
  }

  static bool _isChunkName(String name) =>
      name.isNotEmpty && int.tryParse(name) != null;

  Future<void> _cleanup(String chunkDir) async {
    try {
      await sink.delete(chunkDir);
    } on AppError {
      // 清理失败不掩盖原始错误。
    }
  }
}
