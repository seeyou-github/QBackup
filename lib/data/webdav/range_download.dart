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

  /// 从 [offset] 起读取。
  ///
  /// [end] 是开区间上界（分段下载用），省略表示一直读到文件尾。服务端忽略
  /// Range 时 [RangeStream.resumed] 为 false，此时拿到的是**从字节 0 开始
  /// 的整个文件**，调用方不能当成分段内容写进去。
  Future<RangeStream> read(String path, {required int offset, int? end});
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

  /// 本次开始前已落盘的字节数（0 表示全新下载）。
  final int resumedFrom;

  final int? totalBytes;

  bool get resumed => resumedFrom > 0;
}

/// 单个分段的默认大小（10MiB）。
const int defaultSegmentSizeBytes = 10 * 1024 * 1024;

/// 默认同时下载的分段数。
const int defaultSegmentConcurrency = 4;

/// 带 Range 的断点下载（设计文档 §6.9）。
///
/// 语义：
/// - 所有 WebDAV 下载都走这里，不按大小挑路线；
/// - [segmentSizeBytes] 为 0 表示**不分段**：整个文件单流下载，[concurrency] 不生效；
/// - 段长大于 0 且文件大于一个段才**分段并发**：按固定段长切段，N 条连接同时
///   `Range` 拉，每段先写自己的 `<local>.partial.<i>`，全部到齐后按序拼成目标文件；
/// - 不足一段的小文件自然退化成单流（从 `<local>.partial` 长度处续）；
/// - 段级续传：临时文件长度正确的段直接跳过，中断后只补没下完的；
/// - 服务端忽略 Range（返回 200 全量）时退回单流，绝不把全量内容塞进某一段；
/// - 取消或网络失败保留已下载的段，完整性不符则删除。
///
/// 为什么不用「一个 `.partial` + 多句柄定位写」：Dart 的 `FileMode.writeOnly`
/// 打开时会截断文件，`FileMode.append` 在 POSIX 上是 `O_APPEND`——每次 write
/// 都强制追加到文件尾，`setPosition` 形同虚设。分段临时文件绕开了这两个坑。
class RangeDownloader {
  const RangeDownloader({
    this.segmentSizeBytes = defaultSegmentSizeBytes,
    this.concurrency = defaultSegmentConcurrency,
  });

  final int segmentSizeBytes;
  final int concurrency;

  /// 生效的段长：非正值退回默认，避免除零/死循环。
  ///
  /// 只在 [segmentSizeBytes] > 0 时才会被调用；非正值在 download() 里直接走单流。
  int get _effectiveSegmentSize =>
      segmentSizeBytes <= 0 ? defaultSegmentSizeBytes : segmentSizeBytes;

  Future<RangeDownloadResult> download({
    required RangeSource source,
    required String remotePath,
    required String localPath,
    int? expectedSize,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
    final target = File(localPath);
    await target.parent.create(recursive: true);
    final hadResumeState = await _hasResumeState(localPath);
    try {
      return await _downloadOnce(
        source: source,
        remotePath: remotePath,
        localPath: localPath,
        expectedSize: expectedSize,
        onProgress: onProgress,
        cancel: cancel,
      );
    } on AppError catch (error) {
      // 暂停很久后再继续：服务端可能已经不认旧的 Range / 分段（416、404、
      // 409…）。这种错用原断点重试没有意义，清掉断点、这个文件从 0 下一次。
      if (!hadResumeState || !_restartFromZeroAfter(error)) rethrow;
      await discardDownloadPartials(localPath);
      return _downloadOnce(
        source: source,
        remotePath: remotePath,
        localPath: localPath,
        expectedSize: expectedSize,
        onProgress: onProgress,
        cancel: cancel,
      );
    }
  }

  Future<RangeDownloadResult> _downloadOnce({
    required RangeSource source,
    required String remotePath,
    required String localPath,
    int? expectedSize,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
    final target = File(localPath);
    final partial = File('$localPath.partial');

    final total = expectedSize ?? await source.sizeOf(remotePath);
    // 段长本身就是门槛：只有一段的文件分段没有意义，直接单流。
    // 段长为 0（「不分段」）时连门槛都不看，无条件走单流——分段并发也不生效。
    final useSegments =
        segmentSizeBytes > 0 &&
        total != null &&
        concurrency > 1 &&
        total > _effectiveSegmentSize;

    if (!useSegments) {
      await _discardSegments(localPath);
      return _single(
        source: source,
        remotePath: remotePath,
        target: target,
        partial: partial,
        total: total,
        onProgress: onProgress,
        cancel: cancel,
      );
    }

    return _segmented(
      source: source,
      remotePath: remotePath,
      localPath: localPath,
      target: target,
      total: total,
      onProgress: onProgress,
      cancel: cancel,
    );
  }

  /// 本地是否留着可续的断点：单流 `.partial`，或分段下载的布局文件。
  Future<bool> _hasResumeState(String localPath) async {
    final partial = File('$localPath.partial');
    if (await partial.exists() && await partial.length() > 0) return true;
    return File('$localPath.partial.json').exists();
  }

  /// 续传断点失效时是否该丢掉重来。
  ///
  /// 只认服务端/配置/冲突/完整性错误（例如旧 Range 返回 416、旧分段目录被
  /// 服务端清掉）：重来一次能救。网络错误保留断点交给上层重试；鉴权、磁盘、
  /// 取消这些重来也没用。
  static bool _restartFromZeroAfter(AppError error) => switch (error.category) {
    AppErrorCategory.server ||
    AppErrorCategory.config ||
    AppErrorCategory.conflict ||
    AppErrorCategory.integrity => true,
    _ => false,
  };

  /// 单流下载：从 `.partial` 长度处发一个 `Range` 请求，顺序追加。
  Future<RangeDownloadResult> _single({
    required RangeSource source,
    required String remotePath,
    required File target,
    required File partial,
    required int? total,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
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

  /// 分段并发下载：N 条连接各拉一段，全部到齐后按序拼成目标文件。
  Future<RangeDownloadResult> _segmented({
    required RangeSource source,
    required String remotePath,
    required String localPath,
    required File target,
    required int total,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
    final segments = _planSegments(total);
    await _resetLayoutIfChanged(localPath, total);

    // 段是否已完成只看临时文件长度：不用额外的状态文件，也就不存在
    // 「状态说完成了、数据其实是空洞」这种不一致。
    final pending = <_Segment>[];
    var initialDone = 0;
    for (final segment in segments) {
      final file = File(_segmentPath(localPath, segment.index));
      if (await file.exists() && await file.length() == segment.length) {
        initialDone += segment.length;
      } else {
        pending.add(segment);
      }
    }
    var doneBytes = initialDone;
    onProgress?.call(doneBytes);

    if (pending.isEmpty) {
      final merged = await _merge(localPath, segments, target);
      return RangeDownloadResult(
        bytes: merged,
        resumedFrom: initialDone,
        totalBytes: total,
      );
    }

    // 第一段兼作能力探测：服务端不认 Range 会回 200 全量，此时整条分段路线
    // 都走不通，直接用这条响应退回单流。
    final head = pending.first;
    final probe = await source.read(
      remotePath,
      offset: head.start,
      end: head.end,
    );
    if (!probe.resumed) {
      await _discardSegments(localPath);
      return _writeFull(
        probe,
        target: target,
        partial: File('$localPath.partial'),
        total: total,
        onProgress: onProgress,
        cancel: cancel,
      );
    }

    final prefetched = <int, RangeStream>{head.index: probe};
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
        final segment = pending[index];
        try {
          final response =
              prefetched.remove(segment.index) ??
              await source.read(
                remotePath,
                offset: segment.start,
                end: segment.end,
              );
          if (!response.resumed) {
            // 探过第 0 段是 206，后面的段却回了 200：服务端行为不稳定，
            // 继续写只会把全量内容塞进某一段。放弃并让上层按失败处理。
            await response.stream.listen(null).cancel();
            throw AppError(
              AppErrorCategory.network,
              code: 'webdav.rangeIgnored',
              message: 'Server stopped honoring Range at ${segment.start}',
            );
          }
          await _writeSegment(
            file: File(_segmentPath(localPath, segment.index)),
            segment: segment,
            stream: response.stream,
            cancel: cancel,
            onBytes: (bytes) {
              doneBytes += bytes;
              onProgress?.call(doneBytes);
            },
          );
        } on Object catch (error, stack) {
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

    final merged = await _merge(localPath, segments, target);
    return RangeDownloadResult(
      bytes: merged,
      resumedFrom: initialDone,
      totalBytes: total,
    );
  }

  /// 把一条「服务端不认 Range」的 200 响应整份写进 `.partial`。
  Future<RangeDownloadResult> _writeFull(
    RangeStream response, {
    required File target,
    required File partial,
    required int total,
    void Function(int doneBytes)? onProgress,
    CancellationToken? cancel,
  }) async {
    final sink = partial.openWrite();
    var done = 0;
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
      await _closeQuietly(sink);
      rethrow;
    }

    if (done != total) {
      await _deleteQuietly(partial);
      throw AppError(
        AppErrorCategory.integrity,
        code: 'download.sizeMismatch',
        message: 'Expected $total bytes, got $done',
      );
    }

    await _promote(partial, target);
    return RangeDownloadResult(bytes: done, resumedFrom: 0, totalBytes: total);
  }

  /// 把一段写进它自己的临时文件；长度不符就整段作废。
  Future<void> _writeSegment({
    required File file,
    required _Segment segment,
    required Stream<List<int>> stream,
    required CancellationToken? cancel,
    required void Function(int bytes) onBytes,
  }) async {
    final sink = file.openWrite();
    var written = 0;
    try {
      await for (final chunk in stream) {
        cancel?.throwIfCancelled();
        sink.add(chunk);
        written += chunk.length;
        onBytes(chunk.length);
      }
      await sink.flush();
      await sink.close();
    } on Object {
      await _closeQuietly(sink);
      // 半截的段留着会被下一轮当成「长度不对」重下，这里直接删掉更干净。
      await _deleteQuietly(file);
      rethrow;
    }

    if (written != segment.length) {
      await _deleteQuietly(file);
      throw AppError(
        AppErrorCategory.integrity,
        code: 'download.segmentShort',
        message:
            'Segment ${segment.index} wrote $written/${segment.length} bytes',
      );
    }
  }

  /// 按序拼接各段到目标文件；每拼完一段就删掉它的临时文件，
  /// 峰值磁盘占用只多出一个段。
  Future<int> _merge(
    String localPath,
    List<_Segment> segments,
    File target,
  ) async {
    final merged = File('$localPath.partial.seg');
    if (await merged.exists()) await merged.delete();
    final sink = merged.openWrite();
    var total = 0;
    try {
      for (final segment in segments) {
        final file = File(_segmentPath(localPath, segment.index));
        final length = await file.length();
        if (length != segment.length) {
          throw AppError(
            AppErrorCategory.integrity,
            code: 'download.segmentShort',
            message: 'Segment ${segment.index} has $length/${segment.length}',
          );
        }
        await sink.addStream(file.openRead());
        total += length;
        await file.delete();
      }
      await sink.flush();
      await sink.close();
    } on Object {
      await _closeQuietly(sink);
      await _deleteQuietly(merged);
      rethrow;
    }

    await _promote(merged, target);
    await _deleteQuietly(File('$localPath.partial.json'));
    return total;
  }

  List<_Segment> _planSegments(int total) {
    final size = _effectiveSegmentSize;
    final segments = <_Segment>[];
    for (var start = 0, index = 0; start < total; start += size, index++) {
      final end = start + size > total ? total : start + size;
      segments.add(_Segment(index: index, start: start, end: end));
    }
    return segments;
  }

  String _segmentPath(String localPath, int index) =>
      '$localPath.partial.$index';

  /// 远端文件大小或段长变了（被替换过），上一轮的段全部作废。
  ///
  /// 用一个几十字节的布局文件判断，比把段长编进文件名更好清理。
  Future<void> _resetLayoutIfChanged(String localPath, int total) async {
    final layoutFile = File('$localPath.partial.json');
    final layout = '$total/$_effectiveSegmentSize';
    if (await layoutFile.exists()) {
      final stored = await layoutFile.readAsString();
      if (stored.trim() == layout) return;
    }
    await _discardSegments(localPath);
    await layoutFile.writeAsString(layout);
  }

  /// 清掉分段下载留下的临时文件与布局标记。
  ///
  /// 布局文件是「这个文件走过分段下载」的唯一标记：没有它就什么都不用做，
  /// 否则每下一个普通文件都要把整个目标目录列一遍。
  Future<void> _discardSegments(String localPath) async {
    final layoutFile = File('$localPath.partial.json');
    if (!await layoutFile.exists()) return;
    await _deleteQuietly(layoutFile);
    await _deleteQuietly(File('$localPath.partial.seg'));
    final dir = Directory(File(localPath).parent.path);
    final prefix = '${File(localPath).uri.pathSegments.last}.partial.';
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.startsWith(prefix)) continue;
      final suffix = name.substring(prefix.length);
      if (int.tryParse(suffix) == null) continue;
      await _deleteQuietly(entity);
    }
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

/// 清掉某个目标文件的下载残留：`.partial`、`.partial.<i>`、`.partial.json`、
/// `.partial.seg`。
///
/// **只在用户手动取消时调用**：网络失败、进程被杀都要靠这些断点续传，删了
/// 下次就得从 0 重下。手动取消的语义是「这次不要了」，留个几百 MB 的半成品
/// 在用户目录里反而更糟。
Future<void> discardDownloadPartials(String localPath) async {
  final target = File(localPath);
  // 单流用的 `.partial`，以及分段拼接的中间文件与布局标记。
  await _deleteQuietlyPath('$localPath.partial');
  await _deleteQuietlyPath('$localPath.partial.seg');
  await _deleteQuietlyPath('$localPath.partial.json');
  final dir = target.parent;
  if (!await dir.exists()) return;
  final prefix = '${target.uri.pathSegments.last}.partial.';
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is! File) continue;
    final child = entity.uri.pathSegments.last;
    if (!child.startsWith(prefix)) continue;
    // `.partial.json` / `.partial.seg` 上面已经删过，这里只认数字段。
    if (int.tryParse(child.substring(prefix.length)) == null) continue;
    await _deleteQuietlyPath(entity.path);
  }
}

Future<void> _deleteQuietlyPath(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // 清理失败不影响主流程：用户至少已经取消成功。
  }
}

/// 一个分段：`[start, end)`。
class _Segment {
  const _Segment({required this.index, required this.start, required this.end});

  final int index;
  final int start;
  final int end;

  int get length => end - start;
}
