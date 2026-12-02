import '../models/fs_entry.dart';
import '../models/sync_direction.dart';

enum TransferOpType { upload, download, deleteRemote, deleteLocal }

/// 差异页展示用：每个文件在本次计划中的状态。
enum DiffFileStatus { added, modified, deleted, extraKept, unchanged }

class TransferOp {
  const TransferOp({required this.type, required this.path, this.source});

  final TransferOpType type;
  final String path;
  final FsEntry? source;

  bool get isDelete =>
      type == TransferOpType.deleteRemote || type == TransferOpType.deleteLocal;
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
  });

  final List<TransferOp> operations;
  final int added;
  final int modified;
  final int unchanged;
  final int extras;
  final bool deleteLimitExceeded;

  /// 相对路径 → 状态；仅差异页使用，未填充时为空。
  final Map<String, DiffFileStatus> statuses;

  int get deleteCount => operations.where((op) => op.isDelete).length;

  /// 目标端多余条目中不会被删除的数量（复制模式全部保留）。
  int get extrasKept => extras - deleteCount;

  bool get hasChanges => operations.isNotEmpty;
}

class DiffPlanner {
  const DiffPlanner();

  /// [lastUploaded] 是上次成功传输时记录的源文件元数据（来自远端清单）。
  /// 给出时以它为「目标端现状」的基准，理由见 [_changed]。
  DiffPlan plan({
    required Map<String, FsEntry> local,
    required Map<String, FsEntry> remote,
    required SyncDirection direction,
    Duration modifyWindow = const Duration(seconds: 1),
    int maxDelete = 500,
    bool Function(String path)? isExcluded,
    Map<String, FsEntry> lastUploaded = const {},
  }) {
    final source = direction.isRemoteToLocal ? remote : local;
    final destination = direction.isRemoteToLocal ? local : remote;
    final uploadType = direction.isRemoteToLocal
        ? TransferOpType.download
        : TransferOpType.upload;
    final deleteType = direction.isRemoteToLocal
        ? TransferOpType.deleteLocal
        : TransferOpType.deleteRemote;

    final operations = <TransferOp>[];
    final statuses = <String, DiffFileStatus>{};
    var added = 0;
    var modified = 0;
    var unchanged = 0;
    var extras = 0;

    for (final path in source.keys.toList()..sort()) {
      final entry = source[path]!;
      if (entry.isDirectory) continue;
      if (isExcluded?.call(path) ?? false) continue;

      final existing = destination[path];
      if (existing == null || existing.isDirectory) {
        operations.add(TransferOp(type: uploadType, path: path, source: entry));
        statuses[path] = DiffFileStatus.added;
        added++;
        continue;
      }
      if (_changed(entry, existing, modifyWindow, lastUploaded[path])) {
        operations.add(TransferOp(type: uploadType, path: path, source: entry));
        statuses[path] = DiffFileStatus.modified;
        modified++;
      } else {
        statuses[path] = DiffFileStatus.unchanged;
        unchanged++;
      }
    }

    for (final path in destination.keys.toList()..sort()) {
      final entry = destination[path]!;
      if (entry.isDirectory) continue;
      if (source.containsKey(path)) continue;
      if (isExcluded?.call(path) ?? false) continue;

      extras++;
      if (direction.deletesExtras) {
        operations.add(TransferOp(type: deleteType, path: path));
        statuses[path] = DiffFileStatus.deleted;
      } else {
        statuses[path] = DiffFileStatus.extraKept;
      }
    }

    final deleteCount = operations.where((op) => op.isDelete).length;
    return DiffPlan(
      operations: operations,
      added: added,
      modified: modified,
      unchanged: unchanged,
      extras: extras,
      deleteLimitExceeded: deleteCount > maxDelete,
      statuses: statuses,
    );
  }

  /// 判断目标端文件是否与源不一致。
  ///
  /// [known] 是上次成功传输时记下的源元数据（远端清单里的 size/mtime）。
  /// 有它就用它当基准，而不是目标端条目的 mtime：WebDAV 上传后 mtime 由服务器
  /// 写成「当前时间」，本地设备目标复制后 mtime 是复制时间，两者都与源 mtime
  /// 不同，直接比较会**每次运行都判定全部文件已修改**，增量退化为全量重传。
  ///
  /// 没有清单（首次运行、换了设备、清单被删）时退回比较目标端条目：此时
  /// 最坏结果是多传一轮，传完写出清单后即稳定。
  bool _changed(
    FsEntry source,
    FsEntry destination,
    Duration window,
    FsEntry? known,
  ) {
    final reference = known ?? destination;
    if (source.size != reference.size) return true;
    final sourceTime = source.modified;
    final referenceTime = reference.modified;
    if (sourceTime == null || referenceTime == null) return false;
    return sourceTime.difference(referenceTime).abs() > window;
  }
}
