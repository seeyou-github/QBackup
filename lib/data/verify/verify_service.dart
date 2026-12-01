import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/models/task.dart';
import 'hash.dart';
import 'matrix.dart';

export 'matrix.dart';

typedef ReadRange = Future<List<int>> Function(
  RemoteConfig cfg,
  String path,
  int offset,
  int length,
);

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
    this.levels = const {},
  });

  final int checked;
  final List<VerifyMismatch> mismatches;

  /// 本次未校验的路径（无服务端哈希且抽样回读额度已用尽等）。
  final List<String> unchecked;

  /// 每个已校验文件实际使用的级别，便于日志与差异页展示。
  final Map<String, VerifyLevel> levels;

  bool get ok => mismatches.isEmpty;
}

/// 校验体系（设计文档 §6.6）：具体走哪一级由 [VerifyMatrix] 决定——
/// L1 比 size；L2 比服务端哈希；L3 抽样回读前缀；L4 严格全量回读。
class VerifyService {
  VerifyService({
    required this.remote,
    required this.policy,
    this.readRange,
    this.mode = VerifyMode.fast,
    this.matrix = const VerifyMatrix(),
    this.sampleBytes = VerifyMatrix.sampleBytes,
    this.fullReadChunkBytes = VerifyMatrix.fullReadChunkBytes,
    this.maxReadbacks = VerifyMatrix.defaultMaxReadbacks,
    this.cancel,
  });

  final RemoteConfig remote;
  final ChecksumPolicy policy;
  final ReadRange? readRange;
  final VerifyMode mode;
  final VerifyMatrix matrix;
  final int sampleBytes;
  final int fullReadChunkBytes;
  final int maxReadbacks;

  /// 取消回调：严格全量回读可能耗时很久，每段检查一次。
  final bool Function()? cancel;

  Future<VerifyReport> verify(List<VerifyTarget> targets) async {
    var checked = 0;
    var readbacks = 0;
    final mismatches = <VerifyMismatch>[];
    final unchecked = <String>[];
    final levels = <String, VerifyLevel>{};

    for (final target in targets) {
      if (cancel?.call() ?? false) break;

      final serverHash = target.remoteEntry?.serverChecksums[policy.name];
      final decision = matrix.decide(
        policy: policy,
        mode: mode,
        hasServerChecksum: (serverHash ?? '').isNotEmpty,
        canReadRange: readRange != null,
      );

      if (decision.strategy == VerifyStrategy.unavailable) {
        unchecked.add(target.path);
        continue;
      }

      if (decision.strategy == VerifyStrategy.size) {
        final entry = target.remoteEntry;
        if (entry == null) {
          unchecked.add(target.path);
          continue;
        }
        checked++;
        levels[target.path] = decision.level;
        if (entry.size != target.size) {
          mismatches.add(
            VerifyMismatch(
              path: target.path,
              level: decision.level,
              expected: '${target.size}',
              actual: '${entry.size}',
            ),
          );
        }
        continue;
      }

      if (decision.strategy == VerifyStrategy.serverChecksum) {
        final local = await hashFile(target.localPath, policy);
        checked++;
        levels[target.path] = decision.level;
        if (local.toLowerCase() != serverHash!.toLowerCase()) {
          mismatches.add(
            VerifyMismatch(
              path: target.path,
              level: decision.level,
              expected: local,
              actual: serverHash,
            ),
          );
        }
        continue;
      }

      if (decision.strategy == VerifyStrategy.sampledReadback) {
        if (readbacks >= maxReadbacks) {
          unchecked.add(target.path);
          continue;
        }
        readbacks++;
        checked++;
        levels[target.path] = decision.level;
        final length = target.size < sampleBytes ? target.size : sampleBytes;
        if (length <= 0) continue;
        final expected = await hashPrefix(target.localPath, length, policy);
        final bytes = await readRange!(remote, target.remotePath, 0, length);
        final actual = hashBytes(bytes, policy);
        if (actual != expected) {
          mismatches.add(
            VerifyMismatch(
              path: target.path,
              level: decision.level,
              expected: expected,
              actual: actual,
            ),
          );
        }
        continue;
      }

      checked++;
      levels[target.path] = decision.level;
      final mismatch = await _fullReadback(target, decision.level);
      if (mismatch != null) mismatches.add(mismatch);
    }

    return VerifyReport(
      checked: checked,
      mismatches: mismatches,
      unchecked: unchecked,
      levels: levels,
    );
  }

  /// 分段全量回读：边拉边增量哈希，内存占用与文件大小无关。
  Future<VerifyMismatch?> _fullReadback(
    VerifyTarget target,
    VerifyLevel level,
  ) async {
    final expected = await hashFile(target.localPath, policy);
    final hasher = IncrementalHasher(policy);
    var offset = 0;
    while (offset < target.size) {
      if (cancel?.call() ?? false) break;
      final remaining = target.size - offset;
      final length = remaining < fullReadChunkBytes
          ? remaining
          : fullReadChunkBytes;
      final bytes = await readRange!(remote, target.remotePath, offset, length);
      if (bytes.isEmpty) break;
      hasher.add(bytes);
      offset += bytes.length;
    }
    final actual = hasher.finish();
    // 远端比本地短（提前结束）同样算不一致：摘要不会相等，这里额外判长度
    // 是为了给出可读的 expected/actual。
    if (offset != target.size) {
      return VerifyMismatch(
        path: target.path,
        level: level,
        expected: '${target.size}B',
        actual: '${offset}B',
      );
    }
    if (actual != expected) {
      return VerifyMismatch(
        path: target.path,
        level: level,
        expected: expected,
        actual: actual,
      );
    }
    return null;
  }
}
