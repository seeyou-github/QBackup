import '../models/fs_entry.dart';
import '../models/sync_direction.dart';
import '../../data/verify/sync_snapshot.dart';
import 'mtime.dart';

enum TransferOpType { upload, download, deleteRemote, deleteLocal }

/// 差异页展示用：每个文件在本次计划中的状态。
enum DiffFileStatus {
  /// 目标端没有（或上次传过但目标端丢了）。
  added,

  /// 目标端有，但内容/大小与基准不符，需要重传。
  modified,

  /// 目标端多余，将被删除。
  deleted,

  /// 目标端多余，但方向是「复制」，保留。
  extraKept,

  /// size + mtime 都未变，直接跳过（3.1）。
  unchanged,

  /// 内容校验确认未变，只是 mtime 变了，不传也不删（3.3）。
  timestampOnly,
}

class TransferOp {
  const TransferOp({
    required this.type,
    required this.path,
    this.source,
    this.isDir = false,
  });

  final TransferOpType type;
  final String path;
  final FsEntry? source;

  /// 删除的是目录（整棵子树一起删）；上传/下载永远针对文件。
  final bool isDir;

  bool get isDelete =>
      type == TransferOpType.deleteRemote || type == TransferOpType.deleteLocal;
}

/// 内容确认未变、只需把 mtime 写回快照的文件。
class TimestampRefresh {
  const TimestampRefresh({
    required this.path,
    required this.size,
    required this.mtime,
    required this.md5,
  });

  final String path;
  final int size;

  /// 本地 mtime（UTC ISO-8601）。
  final String mtime;
  final String md5;
}

class DiffPlan {
  const DiffPlan({
    required this.operations,
    required this.added,
    required this.modified,
    required this.unchanged,
    required this.extras,
    required this.deleteLimitExceeded,
    this.statuses = const {},
    this.refreshes = const [],
  });

  final List<TransferOp> operations;
  final int added;
  final int modified;
  final int unchanged;
  final int extras;
  final bool deleteLimitExceeded;

  /// 相对路径 → 状态；仅差异页使用，未填充时为空。
  final Map<String, DiffFileStatus> statuses;

  /// 内容确认未变、仅刷新快照 mtime 的文件（不产生任何传输）。
  final List<TimestampRefresh> refreshes;

  int get refreshed => refreshes.length;

  int get deleteCount => operations.where((op) => op.isDelete).length;

  /// 目标端多余条目中不会被删除的数量（复制模式全部保留）。
  int get extrasKept => extras - deleteCount;

  bool get hasChanges => operations.isNotEmpty;

  /// 是否需要写快照。
  ///
  /// **只看 [hasChanges] 会漏**：「只刷新时间戳」的运行没有任何传输操作，
  /// 但快照必须落地，否则下次还要把同样的文件重新算一遍 md5。
  bool get needsSnapshotWrite => operations.isNotEmpty || refreshes.isNotEmpty;
}

/// 需要算 md5 才能定论的文件（3.3：size 同、mtime 不同）。
class HashCandidate {
  const HashCandidate({required this.path, required this.size, this.knownMd5});

  final String path;
  final int size;

  /// 快照里记着的上次摘要；为空说明算出来也没得比，只能按「已修改」处理。
  final String? knownMd5;

  bool get canCompare => (knownMd5 ?? '').isNotEmpty;
}

/// 第一段（纯分类）的结果。
class SyncClassification {
  const SyncClassification({
    required this.decided,
    required this.pending,
    required this.unchanged,
    required this.extras,
    required this.statuses,
  });

  /// 已经能定论的操作：新增、替换型上传、删除。
  final List<TransferOp> decided;

  /// 3.3：需要算 md5 才能定论。
  final List<HashCandidate> pending;

  final int unchanged;
  final int extras;
  final Map<String, DiffFileStatus> statuses;

  bool get isEmpty => decided.isEmpty && pending.isEmpty && extras == 0;
}

/// 本地文件是否与快照完全一致。
///
/// 用于「本地没有变化就不必拉远端列表」的快路径：只比大小与秒级 mtime，口径
/// 与 [SyncPlanner.classify] 的 3.1 命中一致；快照里还有本地已删掉的条目时
/// 同样算差异（那种情况需要去目标端删文件）。
///
/// 入口必须与 classify 同口径：快照条目不可信（无 md5 且不是接管基准）时，
/// 完整比对会保守重传一遍来补内容基准，快路径不能把它当成「未变」——
/// 否则这类文件永远补不上摘要，也永远传不上去。
///
/// 只适用于「本地是源」的上传方向；下载方向的源在远端，不拉列表无法判断更新。
bool localMatchesSnapshot({
  required Map<String, FsEntry> local,
  required Map<String, SyncEntry> snapshot,
}) {
  var files = 0;
  for (final entry in local.values) {
    if (entry.isDirectory) continue;
    files++;
    final known = snapshot[entry.path];
    if (known == null) return false;
    if (!known.trusted) return false;
    if (known.size != entry.size) return false;
    if (!sameModifiedAtSecond(known.modified, entry.modified)) return false;
  }
  return files == snapshot.length;
}

/// 差异判定（设计文档 §5.6）。
///
/// 判定基准是**远端目录级快照**，不是目标端条目的 mtime：WebDAV 上传后
/// mtime 由服务器写成「当前时间」，与源 mtime 永远不同，直接比会把全部文件
/// 判成已修改。
///
/// 分三段执行，因为 3.3 需要读文件算摘要，不能塞进纯函数：
///
/// ```
/// classify()  纯分类：size / mtime → 确定项 + 待算哈希项
/// DigestBatch 并发算 md5（可取消、带进度、运行内缓存）
/// plan()      纯函数：用摘要收口，产出 DiffPlan
/// ```
class SyncPlanner {
  const SyncPlanner();

  /// 第一段：只读 size 与 mtime，产出确定项和待校验清单。
  SyncClassification classify({
    required Map<String, FsEntry> local,
    required Map<String, FsEntry> remote,
    required Map<String, SyncEntry> snapshot,
    required SyncDirection direction,
    bool Function(String path)? isExcluded,
  }) {
    final source = direction.isRemoteToLocal ? remote : local;
    final destination = direction.isRemoteToLocal ? local : remote;
    final writeType = direction.isRemoteToLocal
        ? TransferOpType.download
        : TransferOpType.upload;
    final deleteType = direction.isRemoteToLocal
        ? TransferOpType.deleteLocal
        : TransferOpType.deleteRemote;

    final decided = <TransferOp>[];
    final pending = <HashCandidate>[];
    final statuses = <String, DiffFileStatus>{};
    var unchanged = 0;
    var extras = 0;

    for (final path in source.keys.toList()..sort()) {
      final entry = source[path]!;
      if (entry.isDirectory) continue;
      if (isExcluded?.call(path) ?? false) continue;

      final existing = destination[path];
      final known = _trusted(snapshot[path]);

      if (existing == null || existing.isDirectory) {
        // 目标端没有：要么是新增，要么是上次传过但目标端丢了（3.4 重传）。
        decided.add(TransferOp(type: writeType, path: path, source: entry));
        statuses[path] = DiffFileStatus.added;
        continue;
      }

      if (known == null) {
        // 没有任何内容基准：保守重传一遍。传完这份快照就有基准了。
        decided.add(TransferOp(type: writeType, path: path, source: entry));
        statuses[path] = DiffFileStatus.modified;
        continue;
      }

      if (existing.size != known.size) {
        // 目标端被外部改过（3.4）：按快照重传一份回去。
        decided.add(TransferOp(type: writeType, path: path, source: entry));
        statuses[path] = DiffFileStatus.modified;
        continue;
      }

      if (entry.size != known.size) {
        // 3.2：大小变了，必然要传。
        decided.add(TransferOp(type: writeType, path: path, source: entry));
        statuses[path] = DiffFileStatus.modified;
        continue;
      }

      if (sameModifiedAtSecond(entry.modified, known.modified)) {
        // 3.1：size 与 mtime 都没变，不读文件直接跳过。
        statuses[path] = DiffFileStatus.unchanged;
        unchanged++;
        continue;
      }

      // 3.3：大小没变、时间变了（换设备、移动、拷贝都可能只动 mtime）。
      pending.add(
        HashCandidate(path: path, size: entry.size, knownMd5: known.md5),
      );
    }

    for (final path in destination.keys.toList()..sort()) {
      final entry = destination[path]!;
      if (entry.isDirectory) continue;
      if (source.containsKey(path)) continue;
      if (isExcluded?.call(path) ?? false) continue;

      extras++;
      if (direction.deletesExtras) {
        decided.add(TransferOp(type: deleteType, path: path));
        statuses[path] = DiffFileStatus.deleted;
      } else {
        statuses[path] = DiffFileStatus.extraKept;
      }
    }

    return SyncClassification(
      decided: decided,
      pending: pending,
      unchanged: unchanged,
      extras: extras,
      statuses: statuses,
    );
  }

  /// 第三段：用摘要结果收口。
  ///
  /// [digests] 缺某个候选（读不出来 / 被取消）时按「已修改」处理——宁可多传
  /// 一次，也不能把改动漏掉。
  DiffPlan plan({
    required SyncClassification classification,
    required Map<String, String> digests,
    required Map<String, FsEntry> local,
    required Map<String, FsEntry> remote,
    required SyncDirection direction,
    int maxDelete = 500,
    bool Function(String path)? isExcluded,
  }) {
    final source = direction.isRemoteToLocal ? remote : local;
    final destination = direction.isRemoteToLocal ? local : remote;
    final writeType = direction.isRemoteToLocal
        ? TransferOpType.download
        : TransferOpType.upload;
    final deleteType = direction.isRemoteToLocal
        ? TransferOpType.deleteLocal
        : TransferOpType.deleteRemote;

    final operations = <TransferOp>[...classification.decided];
    final statuses = <String, DiffFileStatus>{...classification.statuses};
    final refreshes = <TimestampRefresh>[];
    var added = 0;
    var modified = 0;

    for (final status in statuses.values) {
      if (status == DiffFileStatus.added) added++;
      if (status == DiffFileStatus.modified) modified++;
    }

    for (final candidate in classification.pending) {
      final entry = source[candidate.path];
      if (entry == null) continue;
      final digest = digests[candidate.path] ?? '';
      if (digest.isNotEmpty && digest == candidate.knownMd5) {
        // 3.3 相同：内容没变，只把 mtime 写回快照，一个字节都不传。
        statuses[candidate.path] = DiffFileStatus.timestampOnly;
        refreshes.add(
          TimestampRefresh(
            path: candidate.path,
            size: entry.size,
            mtime: _iso(entry.modified),
            md5: digest,
          ),
        );
        continue;
      }
      // 3.3 不同（或算不出来）：上传。
      operations.add(
        TransferOp(type: writeType, path: candidate.path, source: entry),
      );
      statuses[candidate.path] = DiffFileStatus.modified;
      modified++;
    }

    // 整目录被删掉时，只删里面的文件会留下一个空壳目录（远端尤其明显：
    // 源端 Test-src 整个没了，目标端 Test-src/ 还在）。这里把「子树里没有
    // 一个文件需要保留」的目录补成一条删除操作，并把下面的逐文件删除去掉，
    // 因为删目录本身就是递归的。
    if (direction.deletesExtras) {
      final dirDeletes = _directoryDeletes(
        source: source,
        destination: destination,
        deleteType: deleteType,
        isExcluded: isExcluded,
      );
      if (dirDeletes.isNotEmpty) {
        final prefixes = [for (final op in dirDeletes) '${op.path}/'];
        operations.removeWhere(
          (op) =>
              op.isDelete &&
              !op.isDir &&
              prefixes.any((prefix) => op.path.startsWith(prefix)),
        );
        operations.addAll(dirDeletes);
      }
    }

    final deleteCount = operations.where((op) => op.isDelete).length;
    return DiffPlan(
      operations: operations,
      added: added,
      modified: modified,
      unchanged: classification.unchanged,
      extras: classification.extras,
      deleteLimitExceeded: deleteCount > maxDelete,
      statuses: statuses,
      refreshes: refreshes,
    );
  }

  /// 快照条目是否可用作内容基准：必须有 md5，或由「接管现有内容」显式生成。
  static SyncEntry? _trusted(SyncEntry? entry) =>
      entry != null && entry.trusted ? entry : null;

  static String _iso(DateTime? value) =>
      (value ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
          .toUtc()
          .toIso8601String();

  /// 找出可以整目录删除的目录（目标端有、源端没有，且子树里没有要保留的文件）。
  ///
  /// 只保留「最上层」的那个：删父目录本身就把整棵子树带走了，再给子目录发
  /// 一条删除只会换来一个 404。
  List<TransferOp> _directoryDeletes({
    required Map<String, FsEntry> source,
    required Map<String, FsEntry> destination,
    required TransferOpType deleteType,
    bool Function(String path)? isExcluded,
  }) {
    final sourcePaths = source.keys.toList();
    final candidates = <String>[];
    for (final path in destination.keys) {
      if (!destination[path]!.isDirectory) continue;
      if (source.containsKey(path)) continue;
      if (isExcluded?.call(path) ?? false) continue;
      final prefix = '$path/';
      if (sourcePaths.any((candidate) => candidate.startsWith(prefix))) {
        continue;
      }
      // 目标端这个目录下还有文件被保留（例如被排除规则挡住），整个目录都不能删。
      final keepsSomething = destination.keys.any(
        (candidate) =>
            candidate.startsWith(prefix) &&
            !destination[candidate]!.isDirectory &&
            (source.containsKey(candidate) ||
                (isExcluded?.call(candidate) ?? false)),
      );
      if (keepsSomething) continue;
      candidates.add(path);
    }
    if (candidates.isEmpty) return const [];

    final set = candidates.toSet();
    final topmost = [
      for (final path in candidates)
        if (!_parentsOf(path).any(set.contains)) path,
    ]..sort();
    return [
      for (final path in topmost)
        TransferOp(type: deleteType, path: path, isDir: true),
    ];
  }

  static Iterable<String> _parentsOf(String path) sync* {
    var index = path.lastIndexOf('/');
    while (index > 0) {
      yield path.substring(0, index);
      index = path.lastIndexOf('/', index - 1);
    }
  }
}
