import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/models/task.dart';
import 'hash.dart';

typedef ReadRange = Future<List<int>> Function(
  RemoteConfig cfg,
  String path,
  int offset,
  int length,
);

enum VerifyLevel { l1, l2, l3 }

/// 单个待校验文件：本地路径、远端全路径与（扫描时的）远端条目。
class VerifyTarget {
  const VerifyTarget({
    required this.path,
    required this.localPath,
    required this.remotePath,
    required this.size,
    this.remoteEntry,
  });

  final String path;
  final String localPath;
  final String remotePath;
  final int size;
  final RemoteEntry? remoteEntry;
}

class VerifyMismatch {
  const VerifyMismatch({
    required this.path,
    required this.level,
    required this.expected,
    required this.actual,
  });

  final String path;
  final VerifyLevel level;
  final String expected;
  final String actual;
}

class VerifyReport {
  const VerifyReport({
    this.checked = 0,
    this.mismatches = const [],
    this.unchecked = const [],
  });

  final int checked;
  final List<VerifyMismatch> mismatches;

  /// 本次未校验的路径（无服务端哈希且抽样回读额度已用尽等）。
  final List<String> unchecked;

  bool get ok => mismatches.isEmpty;
}

/// 校验体系（设计文档 §6.6）：size 走 L1；md5/sha256 优先 L2
/// （服务端 OC-Checksum），否则抽样回读前缀做 L3 比对。
class VerifyService {
  VerifyService({
    required this.remote,
    required this.policy,
    this.readRange,
    this.sampleBytes = 64 * 1024,
    this.maxReadbacks = 3,
  });

  final RemoteConfig remote;
  final ChecksumPolicy policy;
  final ReadRange? readRange;
  final int sampleBytes;
  final int maxReadbacks;

  Future<VerifyReport> verify(List<VerifyTarget> targets) async {
    var checked = 0;
    var readbacks = 0;
    final mismatches = <VerifyMismatch>[];
    final unchecked = <String>[];

    for (final target in targets) {
      if (policy == ChecksumPolicy.size) {
        final entry = target.remoteEntry;
        if (entry == null) {
          unchecked.add(target.path);
          continue;
        }
        checked++;
        if (entry.size != target.size) {
          mismatches.add(
            VerifyMismatch(
              path: target.path,
              level: VerifyLevel.l1,
              expected: '${target.size}',
              actual: '${entry.size}',
            ),
          );
        }
        continue;
      }

      final serverHash = target.remoteEntry?.serverChecksums[policy.name];
      if (serverHash != null && serverHash.isNotEmpty) {
        final local = await hashFile(target.localPath, policy);
        checked++;
        if (local.toLowerCase() != serverHash.toLowerCase()) {
          mismatches.add(
            VerifyMismatch(
              path: target.path,
              level: VerifyLevel.l2,
              expected: local,
              actual: serverHash,
            ),
          );
        }
        continue;
      }

      final read = readRange;
      if (read == null || readbacks >= maxReadbacks) {
        unchecked.add(target.path);
        continue;
      }
      readbacks++;
      checked++;
      final length = target.size < sampleBytes ? target.size : sampleBytes;
      if (length <= 0) continue;
      final expected = await hashPrefix(target.localPath, length, policy);
      final bytes = await read(remote, target.remotePath, 0, length);
      final actual = hashBytes(bytes, policy);
      if (actual != expected) {
        mismatches.add(
          VerifyMismatch(
            path: target.path,
            level: VerifyLevel.l3,
            expected: expected,
            actual: actual,
          ),
        );
      }
    }

    return VerifyReport(
      checked: checked,
      mismatches: mismatches,
      unchecked: unchecked,
    );
  }
}
