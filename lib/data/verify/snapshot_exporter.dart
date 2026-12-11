import 'dart:io';

import '../../domain/models/sync_trash.dart';
import '../../domain/rules/exclude_rule_engine.dart';
import '../../domain/rules/rule_codec.dart';
import '../../domain/scanning/local_scanner.dart';
import 'hash.dart';
import 'sync_snapshot.dart';

/// 手动导出「远端同步快照」的结果。
class SnapshotExportResult {
  const SnapshotExportResult({
    required this.path,
    required this.bytes,
    required this.snapshot,
    required this.skipped,
    required this.fileCount,
    required this.excludedFiles,
    required this.totalBytes,
  });

  final String path;

  /// 写出的字节数（gzip 头里带时间戳，两次导出不一定等长）。
  final int bytes;

  /// 回读一次后得到的快照：解码失败会直接抛 [FormatException]。
  final SyncSnapshot snapshot;

  /// 算不出 md5 的文件：不进快照，下一轮会被当成新内容重传一次。
  final List<String> skipped;

  /// 扫描到的文件数（不含被排除的）。
  final int fileCount;

  /// 被排除规则挡掉的文件数。
  final int excludedFiles;

  /// 写进快照的字节总数。
  final int totalBytes;
}

/// 扫描本地目录，写出一份 `sync.snapshot.json.gz`。
///
/// 一个目录早就被别的同步软件传到了远端、现在改用本应用时，不必为了建立内容
/// 基准把几十 GB 再传一遍：把这里产出的快照放到远端的
/// `.qbackup/sync.snapshot.json.gz`，下一轮就会按「size + mtime 命中即跳过」
/// 直接接管已有文件。
///
/// 格式不在这里重新实现：扫描用 [LocalScanner]、摘要用 [DigestBatch]、编码用
/// [SyncSnapshot.encode]，全部走应用自己的代码，保证与真正跑一次任务写出来的
/// 文件**格式与内容**同构（同一套排除规则、mtime 取 UTC、md5 小写十六进制）。
/// 注意不是字节级相同：gzip 头里带压缩时间戳。
///
/// 快照只记录文件，空目录不会出现（远端空目录由扫描阶段按需创建）。
Future<SnapshotExportResult> exportSyncSnapshot({
  required String root,
  required String outputPath,
  ExcludeRuleSet rules = const ExcludeRuleSet(),
  bool excludeTrash = true,
  void Function(int done, int total)? onProgress,
  DigestBatch? digests,
}) async {
  final excludes = ExcludeRuleEngine(
    global: rules,
    // 与运行期一致：垃圾箱目录恒定排除。
    builtinDirs: excludeTrash ? const [SyncTrash.dirName] : const [],
  );
  final scan = await const LocalScanner().scan(root, excludes: excludes);
  final files = {
    for (final entry in scan.entries.entries)
      if (!entry.value.isDirectory) entry.key: entry.value,
  };

  final sorted = files.keys.toList()..sort();
  final batch = digests ?? DigestBatch();
  final hashes = await batch.run(
    [
      for (final path in sorted)
        DigestJob(id: path, path: _join(root, path), size: files[path]!.size),
    ],
    onProgress: onProgress,
  );

  final entries = <String, SyncEntry>{};
  final skipped = <String>[];
  var totalBytes = 0;
  for (final path in sorted) {
    final file = files[path]!;
    final digest = hashes[path];
    if (digest == null || digest.isEmpty) {
      skipped.add(path);
      continue;
    }
    entries[path] = SyncEntry(
      size: file.size,
      mtime: file.modified?.toUtc().toIso8601String(),
      md5: digest,
    );
    totalBytes += file.size;
  }

  final snapshot = SyncSnapshot(
    generatedAt: DateTime.now().toUtc(),
    files: entries,
  );
  final bytes = snapshot.encode();
  final target = File(outputPath);
  await target.parent.create(recursive: true);
  await target.writeAsBytes(bytes, flush: true);

  // 回读一遍：宁可现在发现写坏了，也别等用户传到远端才被应用报「快照损坏」。
  final reloaded = SyncSnapshot.decode(await target.readAsBytes());

  return SnapshotExportResult(
    path: target.path,
    bytes: bytes.length,
    snapshot: reloaded,
    skipped: skipped,
    fileCount: files.length,
    excludedFiles: scan.excludedFiles,
    totalBytes: totalBytes,
  );
}

String _join(String root, String relPath) =>
    '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
