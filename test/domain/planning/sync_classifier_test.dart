import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/planning/diff_planner.dart';

/// 判定矩阵（设计文档 §5.6）。
///
/// 这里只测「纯分类」这一段：不读文件、不算摘要，只看 size 与 mtime 能得出
/// 什么结论。需要摘要才能定论的那些进 [pending]，由 plan 收口。
void main() {
  final t0 = DateTime.utc(2026, 12, 1, 10, 0, 0);

  FsEntry file(String path, {int size = 4, DateTime? at}) => FsEntry(
    path: path,
    isDirectory: false,
    size: size,
    modified: at ?? t0,
  );

  SyncEntry snap({int size = 4, DateTime? at, String? md5 = 'digest'}) =>
      SyncEntry(
        size: size,
        mtime: (at ?? t0).toUtc().toIso8601String(),
        md5: md5,
      );

  const planner = SyncPlanner();

  SyncClassification classify({
    Map<String, FsEntry> local = const {},
    Map<String, FsEntry> remote = const {},
    Map<String, SyncEntry> snapshot = const {},
    SyncDirection direction = SyncDirection.localToRemoteSync,
    bool Function(String path)? isExcluded,
  }) => planner.classify(
    local: local,
    remote: remote,
    snapshot: snapshot,
    direction: direction,
    isExcluded: isExcluded,
  );

  group('本地→远端', () {
    test('目标端没有 → 新增上传', () {
      final result = classify(local: {'a.txt': file('a.txt')});

      expect(result.statuses['a.txt'], DiffFileStatus.added);
      expect(result.decided.single.type, TransferOpType.upload);
      expect(result.decided.single.replaceBeforeUpload, isFalse);
      expect(result.pending, isEmpty);
    });

    test('快照没有该条目 → 保守重传，并标记为「已修改」', () {
      final result = classify(
        local: {'a.txt': file('a.txt')},
        remote: {'a.txt': file('a.txt')},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.modified);
      expect(result.decided.single.type, TransferOpType.upload);
      expect(result.pending, isEmpty);
    });

    test('size 与 mtime 都没变 → 直接跳过，不进入待算摘要', () {
      final result = classify(
        local: {'a.txt': file('a.txt')},
        remote: {'a.txt': file('a.txt')},
        snapshot: {'a.txt': snap()},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.unchanged);
      expect(result.unchanged, 1);
      expect(result.decided, isEmpty);
      expect(result.pending, isEmpty);
    });

    test('mtime 只差毫秒（同一秒）→ 仍算未变', () {
      final result = classify(
        local: {
          'a.txt': file(
            'a.txt',
            at: t0.add(const Duration(milliseconds: 700)),
          ),
        },
        remote: {'a.txt': file('a.txt')},
        snapshot: {'a.txt': snap()},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.unchanged);
      expect(result.pending, isEmpty);
    });

    test('size 变了 → 直接上传并先删目标端（3.2）', () {
      final result = classify(
        local: {'a.txt': file('a.txt', size: 9)},
        remote: {'a.txt': file('a.txt')},
        snapshot: {'a.txt': snap()},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.modified);
      expect(result.decided.single.type, TransferOpType.upload);
      expect(result.decided.single.replaceBeforeUpload, isTrue);
    });

    test('size 没变、mtime 变了 → 进入待算摘要（3.3）', () {
      final result = classify(
        local: {'a.txt': file('a.txt', at: t0.add(const Duration(hours: 1)))},
        remote: {'a.txt': file('a.txt')},
        snapshot: {'a.txt': snap()},
      );

      expect(result.pending, hasLength(1));
      expect(result.pending.single.path, 'a.txt');
      expect(result.pending.single.knownMd5, 'digest');
      expect(result.pending.single.canCompare, isTrue);
      // 还没定论，不能出现在 statuses 里
      expect(result.statuses.containsKey('a.txt'), isFalse);
    });

    test('快照条目缺 md5 → 视为没有基准', () {
      final result = classify(
        local: {'a.txt': file('a.txt')},
        remote: {'a.txt': file('a.txt')},
        snapshot: {'a.txt': snap(md5: null)},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.modified);
      expect(result.pending, isEmpty);
    });

    test('远端大小与快照不符（被外部改过）→ 替换重传（3.4）', () {
      final result = classify(
        local: {'a.txt': file('a.txt')},
        remote: {'a.txt': file('a.txt', size: 2)},
        snapshot: {'a.txt': snap()},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.modified);
      expect(result.decided.single.replaceBeforeUpload, isTrue);
    });

    test('快照有、远端丢了 → 重新上传（3.4）', () {
      final result = classify(
        local: {'a.txt': file('a.txt')},
        snapshot: {'a.txt': snap()},
      );

      expect(result.statuses['a.txt'], DiffFileStatus.added);
      expect(result.decided.single.type, TransferOpType.upload);
    });

    test('源已删除 → 删除目标端', () {
      final result = classify(
        remote: {'gone.txt': file('gone.txt')},
        snapshot: {'gone.txt': snap()},
      );

      expect(result.statuses['gone.txt'], DiffFileStatus.deleted);
      expect(result.decided.single.type, TransferOpType.deleteRemote);
      expect(result.extras, 1);
    });

    test('复制模式保留目标端多余文件', () {
      final result = classify(
        remote: {'gone.txt': file('gone.txt')},
        direction: SyncDirection.localToRemoteCopy,
      );

      expect(result.statuses['gone.txt'], DiffFileStatus.extraKept);
      expect(result.decided, isEmpty);
      expect(result.extras, 1);
    });

    test('排除规则命中的文件不参与判定', () {
      final result = classify(
        local: {'skip.log': file('skip.log')},
        isExcluded: (path) => path.endsWith('.log'),
      );

      expect(result.statuses, isEmpty);
      expect(result.decided, isEmpty);
    });

    test('目录不参与文件判定', () {
      final result = classify(
        local: {
          'dir': const FsEntry(path: 'dir', isDirectory: true),
        },
        remote: {'olddir': const FsEntry(path: 'olddir', isDirectory: true)},
      );

      expect(result.decided, isEmpty);
      expect(result.extras, 0);
    });

    test('空文件（size 0）同样按 size + mtime 判定', () {
      final result = classify(
        local: {'empty.txt': file('empty.txt', size: 0)},
        remote: {'empty.txt': file('empty.txt', size: 0)},
        snapshot: {'empty.txt': snap(size: 0)},
      );

      expect(result.statuses['empty.txt'], DiffFileStatus.unchanged);
    });
  });

  group('远端→本地（方向镜像）', () {
    test('源端是远端：本地缺失时下载', () {
      final result = classify(
        local: {},
        remote: {'r.txt': file('r.txt')},
        direction: SyncDirection.remoteToLocalSync,
      );

      expect(result.decided.single.type, TransferOpType.download);
      expect(result.statuses['r.txt'], DiffFileStatus.added);
    });

    test('本地多余 → 删除本地文件', () {
      final result = classify(
        local: {'extra.txt': file('extra.txt')},
        remote: {},
        direction: SyncDirection.remoteToLocalSync,
      );

      expect(result.decided.single.type, TransferOpType.deleteLocal);
    });
  });
}
