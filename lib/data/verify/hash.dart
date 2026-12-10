import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import '../../domain/models/task.dart';

Hash _algorithm(ChecksumPolicy policy) => switch (policy) {
  ChecksumPolicy.md5 => md5,
  ChecksumPolicy.sha1 => sha1,
  // `size` 不产出摘要；这里给 sha256 只是为了让严格回读（L4）有一条可用的
  // 内容比对路径。调用方必须先用 `policyUsesDigest` 判断，否则默认档会把
  // 每个文件都白读一遍。
  ChecksumPolicy.sha256 || ChecksumPolicy.size => sha256,
};

/// 整文件哈希（流式读取，不驻留内存）。
Future<String> hashFile(String path, ChecksumPolicy policy) async =>
    (await _algorithm(policy).bind(File(path).openRead()).first).toString();

/// 整文件哈希，但丢到后台 isolate 里算。
///
/// 摘要档下详情页要读整个文件（压缩包可能有几百 MB），摘要计算是纯 CPU 的
/// 分块转换，留在主 isolate 会把界面卡住；文件 IO 本身在两边都是异步的。
Future<String> hashFileInIsolate(String path, ChecksumPolicy policy) =>
    Isolate.run(() => hashFile(path, policy));

/// 批量算整文件摘要：一次 isolate 处理一整批文件。
///
/// 每文件起一个 isolate 时，spawn 的固定开销（几毫秒）会盖过小文件的摘要
/// 时间；详情页一次要算的可能是上千个文件，所以按批走。
/// 单个文件读不出来（权限、被独占）不打断整批，调用方拿不到就退化成按时间判断。
Future<Map<String, String>> hashFilesInIsolate(
  List<String> paths,
  ChecksumPolicy policy,
) => Isolate.run(() async {
  final result = <String, String>{};
  for (final path in paths) {
    try {
      result[path] = await hashFile(path, policy);
    } on Object catch (_) {
      continue;
    }
  }
  return result;
});

/// 前缀哈希：用于抽样回读比对（设计文档 §6.6 L3）。
Future<String> hashPrefix(
  String path,
  int maxBytes,
  ChecksumPolicy policy,
) async {
  final handle = await File(path).open();
  try {
    final bytes = await handle.read(maxBytes);
    return hashBytes(bytes, policy);
  } finally {
    await handle.close();
  }
}

String hashBytes(List<int> bytes, ChecksumPolicy policy) =>
    _algorithm(policy).convert(bytes).toString();

/// 增量哈希器：远端分段回读时按顺序喂入，最后一次性取值。
///
/// 严格校验（L4）要把整个文件比对一遍，但绝不能把整个文件读进内存，
/// 所以用 chunked conversion 累积摘要。
class IncrementalHasher {
  IncrementalHasher(this.policy) {
    _start();
  }

  final ChecksumPolicy policy;
  late _DigestSink _digest;
  late ByteConversionSink _input;
  var _bytes = 0;
  var _closed = false;

  void _start() {
    _digest = _DigestSink();
    _input = _algorithm(policy).startChunkedConversion(_digest);
    _bytes = 0;
    _closed = false;
  }

  /// 清空已累计的字节，从零重新开始。
  ///
  /// 上传重试会从头再读一遍源文件，调用方必须在这里把摘要清零，否则会得到
  /// 一个「前半截出现了两次」的错误值。
  void reset() => _start();

  /// 已喂入的字节数。
  int get bytes => _bytes;

  void add(List<int> bytes) {
    _bytes += bytes.length;
    _input.add(bytes);
  }

  /// 收尾并返回十六进制摘要；重复调用返回同一结果。
  String finish() {
    if (!_closed) {
      _closed = true;
      _input.close();
    }
    return _digest.value?.toString() ?? '';
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// 一个待算摘要的本地文件。
///
/// [id] 是调用方的标识（相对路径），[path] 是本机绝对路径。分开是因为
/// 「读哪个文件」和「结果回填到哪个键」在跨设备场景里不是同一个字符串。
class DigestJob {
  const DigestJob({required this.id, required this.path, required this.size});

  final String id;
  final String path;

  /// 预期大小，用于缓存命中校验与结果完整性判断。
  final int size;
}

/// 批量摘要计算：并发 2~3 个 worker isolate，可取消、带进度、运行内缓存。
///
/// 为什么不用 [hashFilesInIsolate]：它一次把整批塞进一个 isolate，既无法
/// 逐个回报进度，也没法中途取消。3.3 分支可能要对上万文件读盘，用户必须
/// 能看到「校验到第几个」并且能随时停下。
///
/// 并发上限刻意压到 3（Android 2）：这不是 CPU 密集而是随机 IO，8 路并发
/// 在移动端会把闪存和 CPU 一起打满，触发温控后总耗时反而更长。
class DigestBatch {
  DigestBatch({int? concurrency})
    : concurrency = concurrency ?? defaultConcurrency;

  /// Windows 3、Android 2。
  static int get defaultConcurrency => Platform.isAndroid ? 2 : 3;

  final int concurrency;

  /// 运行内缓存：绝对路径 → (size, md5)。同一个文件在一轮运行里被问两次
  /// （硬链接、重复目录）时不再读第二遍。
  final Map<String, ({int size, String md5})> _cache = {};

  int _cacheHits = 0;

  /// 命中缓存的次数，测试与日志用。
  int get cacheHits => _cacheHits;

  void clearCache() {
    _cache.clear();
    _cacheHits = 0;
  }

  /// 返回 `id → md5`。算不出来的文件**不出现在结果里**，由调用方按
  /// 「已修改」处理（宁可多传一次，也不漏改动）。
  Future<Map<String, String>> run(
    List<DigestJob> jobs, {
    int? concurrency,
    bool Function()? isCancelled,
    void Function(int done, int total)? onProgress,
  }) async {
    final result = <String, String>{};
    final pending = <DigestJob>[];
    for (final job in jobs) {
      final cached = _cache[job.path];
      if (cached != null && cached.size == job.size) {
        result[job.id] = cached.md5;
        _cacheHits++;
      } else {
        pending.add(job);
      }
    }
    final total = jobs.length;
    var done = result.length;
    onProgress?.call(done, total);
    if (pending.isEmpty) return result;

    final wanted = (concurrency ?? this.concurrency).clamp(1, 4).toInt();
    final bucketCount = pending.length < wanted ? pending.length : wanted;
    final buckets = List.generate(bucketCount, (_) => <DigestJob>[]);
    for (var index = 0; index < pending.length; index++) {
      buckets[index % bucketCount].add(pending[index]);
    }

    final replies = ReceivePort();
    final finished = Completer<void>();
    final isolates = <Isolate>[];
    final byId = {for (final job in pending) job.id: job};
    var live = buckets.length;
    var cancelled = false;

    void stopAll() {
      for (final isolate in isolates) {
        isolate.kill(priority: Isolate.immediate);
      }
      if (!finished.isCompleted) finished.complete();
    }

    // 取消不能只靠「收到下一条回报」来发现：一个几百 MB 的文件可能要读
    // 十几秒，那期间没有任何消息，用户点了取消却要干等。这里定时轮询令牌，
    // 触发后直接 kill worker（算摘要没有副作用，随时可以打断）。
    final watchdog = isCancelled == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 200), (_) {
            if (!cancelled && isCancelled()) {
              cancelled = true;
              stopAll();
            }
          });

    replies.listen((Object? message) {
      if (message is! List || message.length < 3) return;
      final id = message[0] as String;
      if (id == _endSignal) {
        live--;
        if (live == 0 && !finished.isCompleted) finished.complete();
        return;
      }
      final path = message[1] as String;
      final digest = message[2] as String?;
      if (digest != null && digest.isNotEmpty) {
        result[id] = digest;
        final job = byId[id];
        if (job != null) _cache[path] = (size: job.size, md5: digest);
      }
      done++;
      onProgress?.call(done, total);
    });

    try {
      for (final bucket in buckets) {
        if (cancelled) break;
        isolates.add(
          await Isolate.spawn(_digestWorker, [
            replies.sendPort,
            [
              for (final job in bucket) <Object>[job.id, job.path, job.size],
            ],
          ]),
        );
      }
      // 取消时可能只 spawn 了一部分 worker，没被 spawn 的分片永远不会发结束
      // 信号，只能主动收口，否则这里会一直等下去。
      if (isolates.length < buckets.length) stopAll();
      await finished.future;
    } finally {
      watchdog?.cancel();
      replies.close();
      stopAll();
    }
    return result;
  }
}

const _endSignal = '__digest.end__';

/// worker 入口：顶层函数，`Isolate.spawn` 只保证顶层/静态入口可用。
///
/// 消息协议：`[SendPort, [[id, path, size], ...]]`；每个文件回
/// `[id, path, md5?]`，处理完回 `[_endSignal, '', null]`。
void _digestWorker(List<Object?> message) async {
  final reply = message[0] as SendPort;
  final jobs = (message[1] as List).cast<List<Object?>>();
  for (final job in jobs) {
    final id = job[0] as String;
    final path = job[1] as String;
    String? digest;
    try {
      digest = await hashFile(path, ChecksumPolicy.md5);
    } on Object {
      // 读不出来（权限、被独占、文件被删）：回报 null，调用方按「已修改」处理。
      digest = null;
    }
    reply.send(<Object?>[id, path, digest]);
  }
  reply.send(<Object?>[_endSignal, '', null]);
}

