import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../domain/models/task.dart';

Hash _algorithm(ChecksumPolicy policy) => switch (policy) {
  ChecksumPolicy.md5 => md5,
  ChecksumPolicy.sha256 || ChecksumPolicy.size => sha256,
};

/// 整文件哈希（流式读取，不驻留内存）。
Future<String> hashFile(String path, ChecksumPolicy policy) async =>
    (await _algorithm(policy).bind(File(path).openRead()).first).toString();

/// 前缀哈希：用于抽样回读比对（设计文档 §6.6 L4 抽样思路）。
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
