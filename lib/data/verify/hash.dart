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
  IncrementalHasher(this.policy) : _digest = _DigestSink() {
    _input = _algorithm(policy).startChunkedConversion(_digest);
  }

  final ChecksumPolicy policy;
  final _DigestSink _digest;
  late final ByteConversionSink _input;
  var _bytes = 0;
  var _closed = false;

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
