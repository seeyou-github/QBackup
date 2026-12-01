import '../models/fs_entry.dart';
import '../models/sync_direction.dart';

enum TransferOpType { upload, download, deleteRemote, deleteLocal }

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
  });

  final List<TransferOp> operations;
  final int added;
  final int modified;
  final int unchanged;
  final int extras;
  final bool deleteLimitExceeded;

  int get deleteCount => operations.where((op) => op.isDelete).length;

  /// 目标端多余条目中不会被删除的数量（复制模式全部保留）。
  int get extrasKept => extras - deleteCount;

  bool get hasChanges => operations.isNotEmpty;
}

class DiffPlanner {
  const DiffPlanner();

  DiffPlan plan({
    required Map<String, FsEntry> local,
    required Map<String, FsEntry> remote,
    required SyncDirection direction,
    Duration modifyWindow = const Duration(seconds: 1),
    int maxDelete = 500,
    bool Function(String path)? isExcluded,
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
        added++;
        continue;
      }
      if (_changed(entry, existing, modifyWindow)) {
        operations.add(TransferOp(type: uploadType, path: path, source: entry));
        modified++;
      } else {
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
    );
  }

  bool _changed(FsEntry source, FsEntry destination, Duration window) {
    if (source.size != destination.size) return true;
    final sourceTime = source.modified;
    final destinationTime = destination.modified;
    if (sourceTime == null || destinationTime == null) return false;
    return sourceTime.difference(destinationTime).abs() > window;
  }
}
