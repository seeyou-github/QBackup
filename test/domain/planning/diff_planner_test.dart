import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/planning/diff_planner.dart';

FsEntry _file(String path, {int size = 1, DateTime? modified}) =>
    FsEntry(path: path, isDirectory: false, size: size, modified: modified);

FsEntry _dir(String path) => FsEntry(path: path, isDirectory: true);

void main() {
  const planner = DiffPlanner();
  final t0 = DateTime.utc(2026, 12, 1, 8);

  group('DiffPlanner', () {
    test('local-to-remote sync uploads changes and deletes extras', () {
      final plan = planner.plan(
        local: {
          'a.txt': _file('a.txt', size: 10, modified: t0),
          'shared.txt': _file('shared.txt', size: 5, modified: t0),
        },
        remote: {
          'b.txt': _file('b.txt', size: 5, modified: t0),
          'shared.txt': _file('shared.txt', size: 5, modified: t0),
        },
        direction: SyncDirection.localToRemoteSync,
      );

      expect(plan.added, 1);
      expect(plan.unchanged, 1);
      expect(plan.extras, 1);
      expect(plan.deleteCount, 1);
      expect(plan.deleteLimitExceeded, isFalse);
      expect(plan.operations.map((op) => '${op.type.name}:${op.path}'), [
        'upload:a.txt',
        'deleteRemote:b.txt',
      ]);
    });

    test('remote-to-local copy downloads extras without deleting', () {
      final plan = planner.plan(
        local: {'only-local.txt': _file('only-local.txt')},
        remote: {'only-remote.txt': _file('only-remote.txt')},
        direction: SyncDirection.remoteToLocalCopy,
      );

      expect(plan.added, 1);
      expect(plan.extras, 1);
      expect(plan.deleteCount, 0);
      expect(plan.operations.single.type, TransferOpType.download);
      expect(plan.operations.single.path, 'only-remote.txt');
      expect(plan.operations.single.source?.path, 'only-remote.txt');
    });

    test('modify window treats close timestamps as unchanged', () {
      final plan = planner.plan(
        local: {
          'near.txt': _file('near.txt', modified: t0),
          'far.txt': _file('far.txt', modified: t0),
        },
        remote: {
          'near.txt': _file(
            'near.txt',
            modified: t0.add(const Duration(milliseconds: 500)),
          ),
          'far.txt': _file(
            'far.txt',
            modified: t0.add(const Duration(seconds: 2)),
          ),
        },
        direction: SyncDirection.localToRemoteCopy,
      );

      expect(plan.modified, 1);
      expect(plan.unchanged, 1);
      expect(plan.operations.single.path, 'far.txt');
    });

    test('equal size with missing mtime counts as unchanged', () {
      final plan = planner.plan(
        local: {'a.txt': _file('a.txt', size: 7)},
        remote: {'a.txt': _file('a.txt', size: 7, modified: t0)},
        direction: SyncDirection.localToRemoteCopy,
      );
      expect(plan.unchanged, 1);
      expect(plan.operations, isEmpty);
    });

    test('size mismatch wins over timestamps', () {
      final plan = planner.plan(
        local: {'a.txt': _file('a.txt', size: 7, modified: t0)},
        remote: {'a.txt': _file('a.txt', size: 9, modified: t0)},
        direction: SyncDirection.localToRemoteCopy,
      );
      expect(plan.modified, 1);
    });

    test('excluded paths are neither transferred nor deleted', () {
      final plan = planner.plan(
        local: {'keep.txt': _file('keep.txt'), 'skip.tmp': _file('skip.tmp')},
        remote: {'old.tmp': _file('old.tmp'), 'keep.txt': _file('keep.txt')},
        direction: SyncDirection.localToRemoteSync,
        isExcluded: (path) => path.endsWith('.tmp'),
      );

      expect(plan.extras, 0);
      expect(plan.operations, isEmpty);
    });

    test('delete limit is reported before deletion starts', () {
      final plan = planner.plan(
        local: const {},
        remote: {'a': _file('a'), 'b': _file('b'), 'c': _file('c')},
        direction: SyncDirection.localToRemoteSync,
        maxDelete: 2,
      );

      expect(plan.deleteCount, 3);
      expect(plan.deleteLimitExceeded, isTrue);
    });

    test('directories do not produce operations or extras', () {
      final plan = planner.plan(
        local: {'Camera': _dir('Camera')},
        remote: {
          'Camera': _dir('Camera'),
          'Camera/a.jpg': _file('Camera/a.jpg'),
        },
        direction: SyncDirection.localToRemoteCopy,
      );

      expect(plan.operations, isEmpty);
      expect(plan.extras, 1);
      expect(plan.hasChanges, isFalse);
    });

    test('copy mode keeps extras, sync mode deletes them', () {
      final source = {'a.txt': _file('a.txt', size: 1, modified: t0)};
      final extras = {
        'a.txt': _file('a.txt', size: 1, modified: t0),
        'b.txt': _file('b.txt'),
        'c.txt': _file('c.txt'),
      };

      final copy = planner.plan(
        local: source,
        remote: extras,
        direction: SyncDirection.localToRemoteCopy,
      );
      expect(copy.extras, 2);
      expect(copy.deleteCount, 0);
      expect(copy.extrasKept, 2);

      final sync = planner.plan(
        local: source,
        remote: extras,
        direction: SyncDirection.localToRemoteSync,
      );
      expect(sync.extras, 2);
      expect(sync.deleteCount, 2);
      expect(sync.extrasKept, 0);
    });

    test('remote-to-local sync deletes local extras', () {
      final plan = planner.plan(
        local: {'old.txt': _file('old.txt')},
        remote: {'new.txt': _file('new.txt')},
        direction: SyncDirection.remoteToLocalSync,
      );

      expect(plan.operations.map((op) => '${op.type.name}:${op.path}'), [
        'download:new.txt',
        'deleteLocal:old.txt',
      ]);
    });

    test('statuses cover added/modified/unchanged/deleted', () {
      final plan = planner.plan(
        local: {
          'added.txt': _file('added.txt', size: 2),
          'changed.txt': _file('changed.txt', size: 9, modified: t0),
          'same.txt': _file('same.txt', size: 1, modified: t0),
        },
        remote: {
          'changed.txt': _file('changed.txt', size: 3, modified: t0),
          'same.txt': _file('same.txt', size: 1, modified: t0),
          'extra.txt': _file('extra.txt'),
        },
        direction: SyncDirection.localToRemoteSync,
      );

      expect(plan.statuses, {
        'added.txt': DiffFileStatus.added,
        'changed.txt': DiffFileStatus.modified,
        'same.txt': DiffFileStatus.unchanged,
        'extra.txt': DiffFileStatus.deleted,
      });
    });

    test('copy mode marks extras as extraKept', () {
      final plan = planner.plan(
        local: {'extra.txt': _file('extra.txt')},
        remote: const {},
        direction: SyncDirection.remoteToLocalCopy,
      );

      expect(plan.statuses, {'extra.txt': DiffFileStatus.extraKept});
      expect(plan.operations, isEmpty);
    });

    test('excluded paths are absent from statuses', () {
      final plan = planner.plan(
        local: {'a.log': _file('a.log'), 'b.txt': _file('b.txt')},
        remote: const {},
        direction: SyncDirection.localToRemoteSync,
        isExcluded: (path) => path.endsWith('.log'),
      );

      expect(plan.statuses.keys, ['b.txt']);
      expect(plan.added, 1);
    });

    test('destination directory with the same name counts as added', () {
      final plan = planner.plan(
        local: {'album': _file('album', size: 4)},
        remote: {'album': _dir('album')},
        direction: SyncDirection.localToRemoteSync,
      );

      expect(plan.added, 1);
      expect(plan.operations.single.type, TransferOpType.upload);
      expect(plan.statuses, {'album': DiffFileStatus.added});
    });

    test('delete limit boundary is inclusive', () {
      final exactly = planner.plan(
        local: const {},
        remote: {'a': _file('a'), 'b': _file('b')},
        direction: SyncDirection.localToRemoteSync,
        maxDelete: 2,
      );
      expect(exactly.deleteCount, 2);
      expect(exactly.deleteLimitExceeded, isFalse);

      final over = planner.plan(
        local: const {},
        remote: {'a': _file('a'), 'b': _file('b'), 'c': _file('c')},
        direction: SyncDirection.localToRemoteSync,
        maxDelete: 2,
      );
      expect(over.deleteLimitExceeded, isTrue);
    });

    test('zero modify window treats any timestamp drift as modified', () {
      final plan = planner.plan(
        local: {'a.txt': _file('a.txt', size: 3, modified: t0)},
        remote: {
          'a.txt': _file(
            'a.txt',
            size: 3,
            modified: t0.add(const Duration(milliseconds: 5)),
          ),
        },
        direction: SyncDirection.localToRemoteSync,
        modifyWindow: Duration.zero,
      );

      expect(plan.modified, 1);
      expect(plan.unchanged, 0);
    });

    test('operations are emitted in path order regardless of input order', () {
      final plan = planner.plan(
        local: {
          'z.txt': _file('z.txt'),
          'a/b.txt': _file('a/b.txt'),
          'm.txt': _file('m.txt'),
        },
        remote: const {},
        direction: SyncDirection.localToRemoteSync,
      );

      expect(plan.operations.map((op) => op.path), [
        'a/b.txt',
        'm.txt',
        'z.txt',
      ]);
    });
  });

  test('整目录被删时产生一条目录删除，不再逐文件删除', () {
    // 本地 Test-src 整个删掉了（连同里面的 a.txt）。
    final plan = planner.plan(
      local: const {},
      remote: {
        'Test-src': _dir('Test-src'),
        'Test-src/a.txt': _file('Test-src/a.txt', size: 10, modified: t0),
        'Test-src/sub': _dir('Test-src/sub'),
        'Test-src/sub/b.txt': _file('Test-src/sub/b.txt', modified: t0),
      },
      direction: SyncDirection.localToRemoteSync,
    );

    // 只保留最上层的那条：删 Test-src 已经连子目录一起带走。
    expect(plan.operations.map((op) => '${op.type.name}:${op.path}'), [
      'deleteRemote:Test-src',
    ]);
    expect(plan.operations.single.isDir, isTrue);
  });

  test('目录里还有保留文件时不删目录', () {
    final plan = planner.plan(
      local: const {},
      remote: {
        'keep': _dir('keep'),
        'keep/keep.log': _file('keep/keep.log', modified: t0),
        'keep/gone.txt': _file('keep/gone.txt', modified: t0),
      },
      direction: SyncDirection.localToRemoteSync,
      isExcluded: (path) => path.endsWith('.log'),
    );

    expect(plan.operations.map((op) => '${op.type.name}:${op.path}'), [
      'deleteRemote:keep/gone.txt',
    ]);
  });

  test('复制模式不删目录', () {
    final plan = planner.plan(
      local: const {},
      remote: {'old': _dir('old'), 'old/a.txt': _file('old/a.txt')},
      direction: SyncDirection.localToRemoteCopy,
    );

    expect(plan.operations, isEmpty);
  });

  test('远端到本地的同步同样删本地目录', () {
    final plan = planner.plan(
      local: {'gone': _dir('gone'), 'gone/a.txt': _file('gone/a.txt')},
      remote: const {},
      direction: SyncDirection.remoteToLocalSync,
    );

    expect(plan.operations.map((op) => '${op.type.name}:${op.path}'), [
      'deleteLocal:gone',
    ]);
    expect(plan.operations.single.isDir, isTrue);
  });
}
