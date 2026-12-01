import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../domain/run/cancellation.dart';

/// 一次 Range 读取的响应。
class RangeStream {
  const RangeStream({
    required this.resumed,
    required this.stream,
    this.totalBytes,
  });

  /// 服务端是否接受了 Range（206）。false 表示它把整个文件从头发了回来。
  final bool resumed;

  final Stream<List<int>> stream;

  /// 远端文件总大小；服务端未提供时为 null。
  final int? totalBytes;
}

/// 断点下载所需的最小远端能力（便于用假实现单测）。
abstract class RangeSource {
  /// 远端文件大小；未知返回 null。
  Future<int?> sizeOf(String path);

  /// 从 [offset] 起读取；[offset] 为 0 时按普通 GET 处理。
  Future<RangeStream> read(String path, {required int offset});
}

/// 一次断点下载的结果。
class RangeDownloadResult {
  const RangeDownloadResult({
    required this.bytes,
    required this.resumedFrom,
    this.totalBytes,
  });

  /// 最终文件字节数。
  final int bytes;

  /// 本次开始前已存在的 `.partial` 字节数（0 表示全新下载）。
  final int resumedFrom;

  final int? totalBytes;

  bool get resumed => resumedFrom > 0;
}

/// 带 Range 的断点下载（设计文档 §6.9）。
///
/// 语义：
/// - 写入 `<local>.partial`，完成后原子重命名到目标路径；
/// - 已有 `.partial` 时用 `Range: bytes=<len>-` 续传；
/// - 服务端忽略 Range（返回 200 全量）时截断重写，绝不重复追加；
/// - 取消或网络失败保留 `.partial` 以便下次续传，完整性不符则删除。
class RangeDownloader {
  const RangeDownloader();

  Future<RangeDownloadResult> download({
    required RangeSource source,
    required String remotePath,
    required String localPath,
    int? expectedSize,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
    final target = File(localPath);
    final partial = File('$localPath.partial');
    await target.parent.create(recursive: true);

    final total = expectedSize ?? await source.sizeOf(remotePath);
    var existing = await partial.exists() ? await partial.length() : 0;

    // 已有的 .partial 比远端还大（远端被替换/大小变小）→ 丢弃重下。
    if (total != null && existing > total) {
      await partial.delete();
      existing = 0;
    }

    // 已经完整：不浪费流量，直接改名。
    if (total != null && existing == total && existing > 0) {
      await _promote(partial, target);
      onProgress?.call(existing);
      return RangeDownloadResult(
        bytes: existing,
        resumedFrom: existing,
        totalBytes: total,
      );
    }

    final response = await source.read(remotePath, offset: existing);
    final resumedFrom = response.resumed ? existing : 0;

    // 服务端没接受 Range：从 0 重写，避免把全量内容追加到已有字节后面。
    var sink = partial.openWrite(
      mode: resumedFrom > 0 ? FileMode.append : FileMode.write,
    );
    var done = resumedFrom;
    onProgress?.call(done);

    try {
      await for (final chunk in response.stream) {
        cancel?.throwIfCancelled();
        sink.add(chunk);
        done += chunk.length;
        onProgress?.call(done);
      }
      await sink.flush();
      await sink.close();
    } on Object {
      // 取消/网络失败：保留 .partial，下次从这里续。
      await _closeQuietly(sink);
      rethrow;
    }

    final size = await partial.length();
    // 列表里拿到的大小更权威：服务端 Content-Range 可能缺失或口径不同。
    final remoteTotal = total ?? response.totalBytes;
    if (remoteTotal != null && size != remoteTotal) {
      await _deleteQuietly(partial);
      throw AppError(
        AppErrorCategory.integrity,
        code: 'download.sizeMismatch',
        message: 'Expected $remoteTotal bytes, got $size',
      );
    }

    await _promote(partial, target);
    return RangeDownloadResult(
      bytes: size,
      resumedFrom: resumedFrom,
      totalBytes: remoteTotal,
    );
  }

  Future<void> _promote(File partial, File target) async {
    if (await target.exists()) await target.delete();
    await partial.rename(target.path);
  }

  Future<void> _closeQuietly(IOSink sink) async {
    try {
      await sink.close();
    } on IOException {
      // 关闭失败不掩盖原始错误。
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 清理失败不影响主错误。
    }
  }
}
