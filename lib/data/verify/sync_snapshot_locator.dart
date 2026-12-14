import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'sync_snapshot.dart';

/// 同步快照的文件名与目录定位。
///
/// 命名规则（按**目标端**，与任务无关）：
/// - 远端：`远程_<设备名>_<远端路径>.json`
/// - 本地：`本地_<盘符>_<路径>.json`
///
/// 名字里只做「可读化」处理：`/ \ : * ? " < > |` 一律换成 `-`，连续 `-` 合并，
/// 超长截断并追加短哈希，Windows 保留名前面加 `_`。真正的身份校验靠文件里的
/// `target` 段，不靠名字。
class SyncSnapshotLocator {
  SyncSnapshotLocator(this.directory);

  final Directory directory;

  /// Windows 保留名：直接当文件名会创建失败。
  static final Set<String> _reservedNames = {
    'CON',
    'PRN',
    'AUX',
    'NUL',
    for (var i = 1; i <= 9; i++) 'COM$i',
    for (var i = 1; i <= 9; i++) 'LPT$i',
  };

  String fileNameFor(SyncSnapshotTarget target) {
    if (target.kind == 'local') {
      final local = _splitLocalPath(target.path);
      final rest = local.rest.isEmpty ? '根目录' : local.rest;
      return '本地_${sanitize(local.drive)}_${sanitize(rest)}.json';
    }
    final name = target.name.trim().isEmpty ? '未知设备' : target.name;
    final path = target.path.trim().isEmpty ? '根目录' : target.path;
    return '远程_${sanitize(name)}_${sanitize(path)}.json';
  }

  File fileFor(SyncSnapshotTarget target) =>
      File(p.join(directory.path, fileNameFor(target)));

  /// 撞名时用的备用文件名：在原名字后追加 8 位哈希。
  File collisionFileFor(SyncSnapshotTarget target) {
    final name = fileNameFor(target);
    final hashed = name.replaceFirst(
      RegExp(r'\.json$'),
      '~${shortHash(target.toString())}.json',
    );
    return File(p.join(directory.path, hashed));
  }

  /// 把任意文本变成可用的文件名片段。
  static String sanitize(String value) {
    var text = value.trim().replaceAll(
      RegExp(r'[\\/:*?"<>|\u0000-\u001f]+'),
      '-',
    );
    text = text.replaceAll(RegExp(r'-{2,}'), '-');
    text = text.replaceAll(RegExp(r'^[-.\s]+'), '');
    text = text.replaceAll(RegExp(r'[-.\s]+$'), '');
    if (text.isEmpty) text = '根目录';
    if (text.length > 100) {
      text = '${text.substring(0, 90)}~${shortHash(value)}';
    }
    if (_reservedNames.contains(text.toUpperCase())) text = '_$text';
    return text;
  }

  static String shortHash(String value) =>
      md5.convert(utf8.encode(value)).toString().substring(0, 8);

  static ({String drive, String rest}) _splitLocalPath(String path) {
    final normalized = path.trim().replaceAll('\\', '/');
    final driveMatch = RegExp(r'^([A-Za-z]):(?:/|$)').firstMatch(normalized);
    if (driveMatch != null) {
      return (
        drive: driveMatch.group(1)!.toUpperCase(),
        rest: _trimSlashes(normalized.substring(driveMatch.end)),
      );
    }
    if (normalized.startsWith('//')) {
      return (drive: 'UNC', rest: _trimSlashes(normalized.substring(2)));
    }
    return (drive: 'root', rest: _trimSlashes(normalized));
  }

  static String _trimSlashes(String value) =>
      value.replaceAll(RegExp(r'^/+|/+$'), '');
}
