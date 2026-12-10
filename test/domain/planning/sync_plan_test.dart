import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/planning/diff_planner.dart';

/// 第三段：用摘要结果收口（3.3 的两个分支 + 目录删除合并 + 删除保护）。
void main() {
  final t0 = DateTime.utc(2026, 12, 1, 10, 0, 0);
  final t1 = DateTime.utc(2026, 12, 2, 10, 0, 0);

  FsEntry file(String path, {int size = 4, DateTime? at}) => FsEntry(
    path: path,
    isDirectory: false,
    size: size,
    modified: at ?? t1,
  );

  SyncEntry snap({int size = 4, DateTime? at, String md5 = 'old'}) => SyncEntry(
    size: size,
    mtime: (at ?? t0).toUtc().toIso8601String(),
    md5: md5,
  );

  const planner = SyncPlanner();

  DiffPlan plan({
    required Map<String, FsEntry> local,
    Map<String, FsEntry> remote = const {},
    Map<String, SyncEntry> snapshot = const {},
    Map<String, String> digests = const {},
    SyncDirection direction = SyncDirection.localToRemoteSync,
    int maxDelete = 500,
  }) {
    final classification = planner.classify(
      local: local,
      remote: remote,
      snapshot: snapshot,
      direction: direction,
    );
    return planner.plan(
      classification: classification,
      digests: digests,
      local: local,
      remote: remote,
      direction: direction,
      maxDelete: maxDelete,
    );
  }

  test('3.3 摘要相同 → 只刷新时间戳，一个字节都不传', () {
    final result = plan(
      local: {'a.txt': file('a.txt')},
      remote: {'a.txt': file('a.txt', at: t0)},
      snapshot: {'a.txt': snap()},
      digests: {'a.txt': 'old'},
    );

    expect(result.operations, isEmpty);
    expect(result.statuses['a.txt'], DiffFileStatus.timestampOnly);
    expect(result.refreshed, 1);
    expect(result.refreshes.single.md5, 'old');
    expect(result.refreshes.single.mtime, t1.toUtc().toIso8601String());
    // 没有任何传输，但快照必须落地，否则下次还要重新算一遍摘要
    expect(result.hasChanges, isFalse);
    expect(result.needsSnapshotWrite, isTrue);
  });

  test('3.3 摘要不同 → 上传并先删目标端', () {
    final result = plan(
      local: {'a.txt': file('a.txt')},
      remote: {'a.txt': file('a.txt', at: t0)},
      snapshot: {'a.txt': snap()},
      digests: {'a.txt': 'new'},
    );

    expect(result.operations.single.type, TransferOpType.upload);
    expect(result.operations.single.replaceBeforeUpload, isTrue);
    expect(result.statuses['a.txt'], DiffFileStatus.modified);
    expect(result.refreshed, 0);
    expect(result.modified, 1);
  });

  test('算不出摘要 → 按已修改处理，宁可多传一次', () {
    final result = plan(
      local: {'a.txt': file('a.txt')},
      remote: {'a.txt': file('a.txt', at: t0)},
      snapshot: {'a.txt': snap()},
      digests: const {},
    );

    expect(result.operations.single.type, TransferOpType.upload);
    expect(result.statuses['a.txt'], DiffFileStatus.modified);
  });

  test('整目录被删 → 只发一条目录删除，去掉其下的逐文件删除', () {
    final result = plan(
      local: const {},
      remote: {
        'old': const FsEntry(path: 'old', isDirectory: true),
        'old/a.txt': file('old/a.txt'),
        'old/deep': const FsEntry(path: 'old/deep', isDirectory: true),
        'old/deep/b.txt': file('old/deep/b.txt'),
      },
      snapshot: {'old/a.txt': snap(), 'old/deep/b.txt': snap()},
    );

    final deletes = result.operations.where((op) => op.isDelete).toList();
    expect(deletes, hasLength(1));
    expect(deletes.single.path, 'old');
    expect(deletes.single.isDir, isTrue);
    // 逐文件删除已被目录删除取代
    expect(result.deleteCount, 1);
  });

  test('目录下还有要保留的文件时，目录不能整体删', () {
    final result = plan(
      local: {'old/keep.txt': file('old/keep.txt')},
      remote: {
        'old': const FsEntry(path: 'old', isDirectory: true),
        'old/keep.txt': file('old/keep.txt'),
        'old/gone.txt': file('old/gone.txt'),
      },
      snapshot: {
        'old/keep.txt': snap(),
        'old/gone.txt': snap(),
      },
    );

    final deletes = result.operations.where((op) => op.isDelete).toList();
    expect(deletes, hasLength(1));
    expect(deletes.single.path, 'old/gone.txt');
    expect(deletes.single.isDir, isFalse);
  });

  test('删除数超过阈值 → deleteLimitExceeded，由运行层决定是否中止', () {
    final result = plan(
      local: const {},
      remote: {
        for (var i = 0; i < 3; i++) 'f$i.txt': file('f$i.txt'),
      },
      snapshot: {
        for (var i = 0; i < 3; i++) 'f$i.txt': snap(),
      },
      maxDelete: 2,
    );

    expect(result.deleteCount, 3);
    expect(result.deleteLimitExceeded, isTrue);
  });

  test('全部未变 → 无需传输也不需要写快照', () {
    final result = plan(
      local: {'a.txt': file('a.txt', at: t0)},
      remote: {'a.txt': file('a.txt', at: t0)},
      snapshot: {'a.txt': snap()},
    );

    expect(result.operations, isEmpty);
    expect(result.unchanged, 1);
    expect(result.needsSnapshotWrite, isFalse);
  });
}
