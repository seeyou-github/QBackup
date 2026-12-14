import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_task_planner.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

const _planner = CompressTaskPlanner();

CompressConfig _config({
  List<RootSelection>? roots,
  List<String> highFreq = const [],
  String output = '/backup/zip',
  ExcludeRuleSet exclude = const ExcludeRuleSet(),
  bool onlySelected = false,
  Set<String> selectedItems = const <String>{},
}) => CompressConfig(
  outputPath: output,
  roots:
      roots ??
      const [RootSelection(relPath: 'Docs'), RootSelection(relPath: 'Pics')],
  highFreq: HighFreqSpec(paths: highFreq),
  exclude: exclude,
  onlySelected: onlySelected,
  selectedItems: selectedItems,
);

Map<String, FsEntry> _entries(
  Map<String, int> files, {
  DateTime? modified,
  List<String> dirs = const [],
}) {
  final when = modified ?? DateTime.utc(2026, 1, 1);
  return {
    for (final dir in dirs) dir: FsEntry(path: dir, isDirectory: true),
    for (final entry in files.entries)
      entry.key: FsEntry(
        path: entry.key,
        isDirectory: false,
        size: entry.value,
        modified: when,
      ),
  };
}

CompressTaskSnapshot _snapshot(
  Map<String, int> files, {
  String checksum = 'h',
  String policy = 'md5',
  DateTime? modified,
}) => CompressTaskSnapshot(
  checksumPolicy: policy,
  files: {
    for (final entry in files.entries)
      entry.key: SnapshotFile(
        size: entry.value,
        modified: modified ?? DateTime.utc(2026, 1, 1),
        checksum: checksum == '' ? '' : '$checksum-${entry.key}',
      ),
  },
  archives: const {},
);

void main() {
  group('首次运行', () {
    test('每个一级子文件夹都是「新增」，并生成普通包', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(),
        entries: _entries({'Docs/a.txt': 10, 'Pics/b.txt': 20}),
      );

      expect(plan.rows, hasLength(2));
      expect(
        plan.rows.map((row) => row.status),
        everyElement(CompressRowStatus.added),
      );
      expect(
        plan.rows.map((row) => row.action),
        everyElement(CompressRowAction.compress),
      );
      expect(plan.rows.first.artifacts.single.name, 'Docs.zip');
      expect(plan.compressCount, 2);
      expect(plan.deleteCount, 0);
    });

    test('高频目录拆出 _hot 包，并按加密范围改名', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(
          roots: const [
            RootSelection(relPath: 'Docs', encrypt: ZipEncryptScope.normal),
          ],
          highFreq: const ['Docs/Hot'],
        ),
        entries: _entries({'Docs/Hot/a.txt': 1, 'Docs/cold.txt': 2}),
      );

      final row = plan.rows.single;
      expect(row.artifacts, hasLength(2));
      final names = row.artifacts.map((artifact) => artifact.name).toSet();
      expect(names, {'Docs_enc.zip', 'Docs_hot.zip'});
      final hot = row.artifacts.firstWhere((artifact) => artifact.hot);
      expect(hot.encrypted, isFalse);
      expect(hot.files.single.path, 'Docs/Hot/a.txt');
    });
  });

  group('文件变动判定', () {
    final previous = _snapshot({'Docs/a.txt': 10});

    test('大小变了直接算修改，不需要校验值', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/a.txt': 11}),
        previous: previous,
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.modified);
      expect(row.action, CompressRowAction.compress);
      expect(row.changes.single.status, CompressFileChangeStatus.modified);
    });

    test('大小相同、时间变了、校验值相同 → 不算变动', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({
          'Docs/a.txt': 10,
        }, modified: DateTime.utc(2026, 2, 1)),
        previous: previous,
        fileChecksums: const {'Docs/a.txt': 'h-Docs/a.txt'},
      );

      expect(plan.rows.single.status, CompressRowStatus.unchanged);
      expect(plan.hasWork, isFalse);
    });

    test('大小相同、校验值不同 → 修改', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({
          'Docs/a.txt': 10,
        }, modified: DateTime.utc(2026, 2, 1)),
        previous: previous,
        fileChecksums: const {'Docs/a.txt': 'changed'},
      );

      expect(plan.rows.single.status, CompressRowStatus.modified);
    });

    test('新增文件与删除文件都记为变动', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/new.txt': 3}),
        previous: previous,
      );

      final row = plan.rows.single;
      expect(row.addedCount, 1);
      expect(row.deletedCount, 1);
      expect(row.status, CompressRowStatus.modified);
    });

    test('hashCandidates 只挑「大小同、时间不同」的文件', () {
      final candidates = _planner.hashCandidates(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        previous: previous,
        entries: _entries({
          'Docs/a.txt': 10,
          'Docs/b.txt': 5,
        }, modified: DateTime.utc(2026, 3, 1)),
      );

      expect(candidates, {'Docs/a.txt'});
    });
  });

  group('高频 / 非高频按包分别判定', () {
    CompressTaskSnapshot twoArchives({
      required int coldSize,
      required int hotSize,
    }) => CompressTaskSnapshot(
      checksumPolicy: 'md5',
      files: {
        'Docs/cold.txt': SnapshotFile(
          size: coldSize,
          modified: DateTime.utc(2026, 1, 1),
          checksum: 'h-cold',
        ),
        'Docs/Hot/a.txt': SnapshotFile(
          size: hotSize,
          modified: DateTime.utc(2026, 1, 1),
          checksum: 'h-hot',
        ),
      },
      archives: {
        'Docs.zip': SnapshotArchive(
          name: 'Docs.zip',
          rootRelPath: 'Docs',
          size: 100,
          checksum: 'z-normal',
        ),
        'Docs_hot.zip': SnapshotArchive(
          name: 'Docs_hot.zip',
          rootRelPath: 'Docs',
          size: 50,
          checksum: 'z-hot',
        ),
      },
    );

    CompressTaskPlan planFor({required int coldSize, required int hotSize}) =>
        _planner.plan(
          checksum: ChecksumPolicy.md5,
          config: _config(
            roots: const [RootSelection(relPath: 'Docs')],
            highFreq: const ['Docs/Hot'],
          ),
          entries: _entries({
            'Docs/cold.txt': coldSize,
            'Docs/Hot/a.txt': hotSize,
          }),
          previous: twoArchives(coldSize: 10, hotSize: 1),
          archives: const {
            'Docs.zip': ArchiveStat(size: 100),
            'Docs_hot.zip': ArchiveStat(size: 50),
          },
        );

    test('只有高频文件变了：只标高频包重建，普通包沿用旧包', () {
      final row = planFor(coldSize: 10, hotSize: 2).rows.single;

      expect(row.status, CompressRowStatus.modified);
      expect(row.action, CompressRowAction.compress);
      expect(row.artifacts, hasLength(2));
      final normal = row.artifacts.firstWhere((artifact) => !artifact.hot);
      final hot = row.artifacts.firstWhere((artifact) => artifact.hot);
      expect(normal.rebuild, isFalse);
      expect(hot.rebuild, isTrue);
      expect(row.rebuildArtifacts.map((artifact) => artifact.name), [
        'Docs_hot.zip',
      ]);
      expect(row.changes.map((change) => change.path), ['Docs/Hot/a.txt']);
    });

    test('只有非高频文件变了：只标普通包重建，高频包沿用旧包', () {
      final row = planFor(coldSize: 11, hotSize: 1).rows.single;

      expect(row.rebuildArtifacts.map((artifact) => artifact.name), [
        'Docs.zip',
      ]);
      expect(
        row.artifacts.firstWhere((artifact) => artifact.hot).rebuild,
        isFalse,
      );
      expect(row.changes.map((change) => change.path), ['Docs/cold.txt']);
    });

    test('两组都变了：两个包都重建', () {
      final row = planFor(coldSize: 11, hotSize: 2).rows.single;

      expect(row.rebuildArtifacts.map((artifact) => artifact.name).toSet(), {
        'Docs.zip',
        'Docs_hot.zip',
      });
      expect(row.changes, hasLength(2));
    });
  });

  group('压缩包变动判定', () {
    CompressTaskSnapshot withArchive({
      int size = 100,
      String checksum = 'arch',
    }) => CompressTaskSnapshot(
      checksumPolicy: 'md5',
      files: const {
        'Docs/a.txt': SnapshotFile(size: 10, modified: null, checksum: 'h'),
      },
      archives: {
        'Docs.zip': SnapshotArchive(
          name: 'Docs.zip',
          rootRelPath: 'Docs',
          size: size,
          checksum: checksum,
        ),
      },
    );

    test('压缩包被删 → 「压缩包被删」，动作为重新压缩', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/a.txt': 10}),
        previous: withArchive(),
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.archiveMissing);
      expect(row.action, CompressRowAction.recompress);
      expect(row.archives.single.exists, isFalse);
      expect(plan.compressCount, 1);
    });

    test('压缩包大小变了 → 已变更', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/a.txt': 10}),
        previous: withArchive(),
        archives: const {'Docs.zip': ArchiveStat(size: 120)},
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.modified);
      expect(row.action, CompressRowAction.compress);
      expect(row.archives.single.changed, isTrue);
    });

    test('压缩包大小相同但校验值不同 → 已变更', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/a.txt': 10}),
        previous: withArchive(),
        archives: const {'Docs.zip': ArchiveStat(size: 100, checksum: 'other')},
      );

      expect(plan.rows.single.status, CompressRowStatus.modified);
    });

    test('压缩包大小与校验值都相同 → 无变化', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/a.txt': 10}),
        previous: withArchive(),
        archives: const {'Docs.zip': ArchiveStat(size: 100, checksum: 'arch')},
      );

      // 快照里没有 mtime，只能按「大小 + 校验值」判断；两者都没变就是无变化。
      expect(plan.rows.single.status, CompressRowStatus.unchanged);
      expect(plan.rows.single.action, CompressRowAction.none);
    });

    test('文件夹整个被删 → 「文件夹删除」，动作为删除压缩包', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Pics/b.txt': 1}),
        previous: withArchive(),
        archives: const {'Docs.zip': ArchiveStat(size: 100, checksum: 'arch')},
      );

      final row = plan.rows.firstWhere((row) => row.rootRelPath == 'Docs');
      expect(row.status, CompressRowStatus.folderDeleted);
      expect(row.action, CompressRowAction.deleteArchive);
      expect(plan.deleteCount, 1);
    });
  });

  group('排除规则', () {
    test('任务级规则命中的文件不参与压缩，也不再算变动', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(
          roots: const [RootSelection(relPath: 'Docs')],
          exclude: const ExcludeRuleSet(files: ['*.log']),
        ),
        entries: _entries({'Docs/a.txt': 10, 'Docs/x.log': 99}),
        previous: _snapshot({'Docs/a.txt': 10, 'Docs/x.log': 99}),
        fileChecksums: const {'Docs/a.txt': 'h-Docs/a.txt'},
        globalExcludes: const ExcludeRuleSet(),
      );

      final row = plan.rows.single;
      expect(row.artifacts.single.files.map((file) => file.path), [
        'Docs/a.txt',
      ]);
      // 快照里还记着 x.log：排除它意味着压缩包内容要变，所以这一行仍需重压。
      expect(row.status, CompressRowStatus.modified);
      expect(row.changes.single.path, 'Docs/x.log');
      expect(row.changes.single.status, CompressFileChangeStatus.deleted);
    });

    test('全局规则命中的目录整块不进压缩范围', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.md5,
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        entries: _entries({'Docs/cache/x.bin': 5, 'Docs/a.txt': 10}),
        globalExcludes: const ExcludeRuleSet(dirs: ['Docs/cache']),
      );

      expect(plan.rows.single.artifacts.single.files.map((file) => file.path), [
        'Docs/a.txt',
      ]);
    });
  });

  group('「文件大小与修改时间」档', () {
    final previous = _snapshot(
      {'Docs/a.txt': 10},
      policy: 'size',
      checksum: '',
      modified: DateTime.utc(2026, 1, 1),
    );
    const config = CompressConfig(
      outputPath: '/backup/zip',
      roots: [RootSelection(relPath: 'Docs')],
    );

    test('时间变了直接算修改，不需要读取任何摘要', () {
      final entries = _entries({
        'Docs/a.txt': 10,
      }, modified: DateTime.utc(2026, 2, 1));

      final plan = _planner.plan(
        config: config,
        checksum: ChecksumPolicy.size,
        entries: entries,
        previous: previous,
      );

      expect(plan.rows.single.status, CompressRowStatus.modified);
      expect(
        _planner.hashCandidates(
          config: config,
          checksum: ChecksumPolicy.size,
          previous: previous,
          entries: entries,
        ),
        isEmpty,
      );
    });

    test('大小与时间都没变 → 无变化', () {
      final plan = _planner.plan(
        config: config,
        checksum: ChecksumPolicy.size,
        entries: _entries({
          'Docs/a.txt': 10,
        }, modified: DateTime.utc(2026, 1, 1, 0, 0, 0, 900)),
        previous: previous,
      );

      // 亚秒差异不算改：快照与扫描的毫秒数常常对不上。
      expect(plan.rows.single.status, CompressRowStatus.unchanged);
    });

    test('时间不同但传了摘要也不比摘要：照样判修改', () {
      final plan = _planner.plan(
        config: config,
        checksum: ChecksumPolicy.size,
        entries: _entries({
          'Docs/a.txt': 10,
        }, modified: DateTime.utc(2026, 2, 1)),
        previous: previous,
        // 摘要完全相同也不该救回来——这一档只看大小与时间。
        fileChecksums: const {'Docs/a.txt': ''},
      );

      expect(plan.rows.single.status, CompressRowStatus.modified);
    });

    test('摘要档换了算法 → 重建基准，全部算修改', () {
      final plan = _planner.plan(
        config: config,
        checksum: ChecksumPolicy.sha256,
        entries: _entries({
          'Docs/a.txt': 10,
        }, modified: DateTime.utc(2026, 1, 1)),
        previous: _snapshot(
          {'Docs/a.txt': 10},
          policy: 'md5',
          modified: DateTime.utc(2026, 1, 1),
        ),
      );

      // md5 与 sha256 直接比必然不等，只能整盘重压一次把基准换成新算法。
      expect(plan.rows.single.status, CompressRowStatus.modified);
      expect(
        _planner.hashCandidates(
          config: config,
          checksum: ChecksumPolicy.sha256,
          previous: _snapshot({'Docs/a.txt': 10}, policy: 'md5'),
          entries: _entries({'Docs/a.txt': 10}),
        ),
        isEmpty,
      );
    });

    test('压缩包时间变了 → 已变更（大小相同也能发现）', () {
      final snapshot = CompressTaskSnapshot(
        checksumPolicy: 'size',
        files: {
          'Docs/a.txt': SnapshotFile(
            size: 10,
            modified: DateTime.utc(2026, 1, 1),
          ),
        },
        archives: {
          'Docs.zip': SnapshotArchive(
            name: 'Docs.zip',
            rootRelPath: 'Docs',
            size: 100,
            checksum: '',
            modified: DateTime.utc(2026, 1, 1),
          ),
        },
      );

      final plan = _planner.plan(
        config: const CompressConfig(
          outputPath: '/backup/zip',
          roots: [RootSelection(relPath: 'Docs')],
        ),
        checksum: ChecksumPolicy.size,
        entries: _entries({'Docs/a.txt': 10}),
        previous: snapshot,
        archives: {
          'Docs.zip': ArchiveStat(
            size: 100,
            modified: DateTime.utc(2026, 2, 1),
          ),
        },
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.modified);
      expect(row.archives.single.changed, isTrue);
    });

    test('压缩包大小与时间都没变 → 无变化', () {
      final snapshot = CompressTaskSnapshot(
        checksumPolicy: 'size',
        files: {
          'Docs/a.txt': SnapshotFile(
            size: 10,
            modified: DateTime.utc(2026, 1, 1),
          ),
        },
        archives: {
          'Docs.zip': SnapshotArchive(
            name: 'Docs.zip',
            rootRelPath: 'Docs',
            size: 100,
            checksum: '',
            modified: DateTime.utc(2026, 1, 1),
          ),
        },
      );

      final plan = _planner.plan(
        config: const CompressConfig(
          outputPath: '/backup/zip',
          roots: [RootSelection(relPath: 'Docs')],
        ),
        checksum: ChecksumPolicy.size,
        entries: _entries({'Docs/a.txt': 10}),
        previous: snapshot,
        archives: {
          'Docs.zip': ArchiveStat(
            size: 100,
            modified: DateTime.utc(2026, 1, 1, 0, 0, 0, 400),
          ),
        },
      );

      expect(plan.rows.single.status, CompressRowStatus.unchanged);
    });
  });

  group('逐根会话', () {
    test('session 的根顺序与逐根结果和 plan() 完全一致', () {
      final entries = _entries({
        'Docs/a.txt': 10,
        'Pics/b.txt': 20,
        'New/c.txt': 3,
      });
      final previous = _snapshot({'Docs/a.txt': 10, 'Pics/b.txt': 20});

      final session = CompressTaskSession(
        planner: _planner,
        config: _config(),
        checksum: ChecksumPolicy.md5,
        entries: entries,
        previous: previous,
        archives: const {
          'Docs.zip': ArchiveStat(size: 1),
          'Pics.zip': ArchiveStat(size: 1),
        },
      );
      final plan = _planner.plan(
        config: _config(),
        checksum: ChecksumPolicy.md5,
        entries: entries,
        previous: previous,
        archives: const {
          'Docs.zip': ArchiveStat(size: 1),
          'Pics.zip': ArchiveStat(size: 1),
        },
      );

      expect(session.roots, plan.rows.map((row) => row.rootRelPath).toList());
      for (final root in session.roots) {
        final row = session.rowFor(root, const {})!;
        final expected = plan.rows.firstWhere(
          (candidate) => candidate.rootRelPath == root,
        );
        expect(row.status, expected.status, reason: root);
        expect(row.action, expected.action, reason: root);
        expect(row.changes.length, expected.changes.length, reason: root);
      }
    });
  });

  group('根目录散文件（不压缩，直接复制）', () {
    final when = DateTime.utc(2026, 1, 1);

    test('散文件单独成行，不产出压缩包', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(),
        entries: _entries({'a.txt': 3, 'Docs/a.txt': 10}),
      );

      final rows = {for (final row in plan.rows) row.rootRelPath: row};
      expect(rows.keys, ['Docs', 'a.txt']);
      final file = rows['a.txt']!;
      expect(file.kind, CompressRowKind.file);
      expect(file.status, CompressRowStatus.added);
      expect(file.action, CompressRowAction.copyFile);
      // 不压成 a.txt.zip；输出列里只有「保存文件夹里的同名副本」。
      expect(file.artifacts, isEmpty);
      expect(file.archives.single.name, 'a.txt');
      expect(rows['Docs']!.artifacts.single.name, 'Docs.zip');
      expect(plan.compressCount, 1);
      expect(plan.copyCount, 1);
    });

    test('散文件改了大小 → 已变更，动作仍是复制', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(roots: const []),
        entries: _entries({'a.txt': 9}),
        previous: CompressTaskSnapshot(
          files: {'a.txt': SnapshotFile(size: 3, modified: when)},
          copies: {'a.txt': SnapshotFile(size: 3, modified: when)},
        ),
        archives: {'a.txt': ArchiveStat(size: 3, modified: when)},
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.modified);
      expect(row.action, CompressRowAction.copyFile);
    });

    test('散文件没变、副本也没被删 → 无变化', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(roots: const []),
        entries: _entries({'a.txt': 3}),
        previous: CompressTaskSnapshot(
          files: {'a.txt': SnapshotFile(size: 3, modified: when)},
          copies: {'a.txt': SnapshotFile(size: 3, modified: when)},
        ),
        archives: {'a.txt': ArchiveStat(size: 3, modified: when)},
      );

      expect(plan.rows.single.status, CompressRowStatus.unchanged);
      expect(plan.hasWork, isFalse);
    });

    test('副本被删 → 「副本被删」状态，动作复制', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(roots: const []),
        entries: _entries({'a.txt': 3}),
        previous: CompressTaskSnapshot(
          files: {'a.txt': SnapshotFile(size: 3, modified: when)},
          copies: {'a.txt': SnapshotFile(size: 3, modified: when)},
        ),
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.archiveMissing);
      expect(row.action, CompressRowAction.copyFile);
      expect(row.archives.single.exists, isFalse);
    });

    test('源文件删掉 → 出一行删副本，快照里的记录也算', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(roots: const []),
        entries: const {},
        previous: CompressTaskSnapshot(
          files: {'a.txt': SnapshotFile(size: 3, modified: when)},
          copies: {'a.txt': SnapshotFile(size: 3, modified: when)},
        ),
        archives: {'a.txt': ArchiveStat(size: 3, modified: when)},
      );

      final row = plan.rows.single;
      expect(row.kind, CompressRowKind.file);
      expect(row.status, CompressRowStatus.folderDeleted);
      expect(row.action, CompressRowAction.deleteArchive);
      expect(plan.deleteCount, 1);
    });

    test('散文件不会被当成一级文件夹去压 zip', () {
      final session = CompressTaskSession(
        planner: _planner,
        config: _config(),
        checksum: ChecksumPolicy.size,
        entries: _entries({'a.txt': 3}),
        previous: null,
      );

      expect(session.roots, isEmpty);
      expect(session.rowFor('a.txt', const {}), isNull);
    });
  });

  group('仅压缩选中的文件夹', () {
    final when = DateTime.utc(2026, 1, 1);

    test('没勾的一级文件夹整块不参与，勾了的照常出包', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(
          roots: const [RootSelection(relPath: 'Docs')],
          onlySelected: true,
          selectedItems: {'Docs'},
        ),
        entries: _entries({
          'Docs/a.txt': 10,
          'Pics/b.txt': 20,
          'Extra/c.txt': 30,
        }),
      );

      expect(plan.rows.map((row) => row.rootRelPath), ['Docs']);
      expect(plan.rows.single.artifacts.single.name, 'Docs.zip');
      expect(plan.compressCount, 1);
    });

    test('没勾的散文件不复制，勾了的才出复制行', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(
          roots: const [],
          onlySelected: true,
          selectedItems: {'a.txt'},
        ),
        entries: _entries({'a.txt': 3, 'b.txt': 4}),
      );

      expect(plan.rows.map((row) => row.rootRelPath), ['a.txt']);
      expect(plan.rows.single.action, CompressRowAction.copyFile);
      expect(plan.copyCount, 1);
    });

    test('勾选的文件夹内部新增文件照常压：白名单只认一级', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(
          roots: const [RootSelection(relPath: 'Docs')],
          onlySelected: true,
          selectedItems: {'Docs'},
        ),
        entries: _entries({'Docs/a.txt': 10, 'Docs/new/deep.txt': 11}),
      );

      final row = plan.rows.single;
      expect(row.status, CompressRowStatus.added);
      expect(row.artifacts.single.files.map((file) => file.path), [
        'Docs/a.txt',
        'Docs/new/deep.txt',
      ]);
    });

    test('快照里属于未勾选文件夹的旧包显示为待删除', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(
          roots: const [RootSelection(relPath: 'Docs')],
          onlySelected: true,
          selectedItems: {'Docs'},
        ),
        entries: _entries({'Docs/a.txt': 10}),
        previous: CompressTaskSnapshot(
          files: {
            'Docs/a.txt': SnapshotFile(size: 10, modified: when),
            'Pics/b.txt': SnapshotFile(size: 20, modified: when),
          },
          archives: {
            'Docs.zip': SnapshotArchive(
              name: 'Docs.zip',
              rootRelPath: 'Docs',
              size: 10,
              checksum: '',
            ),
            'Pics.zip': SnapshotArchive(
              name: 'Pics.zip',
              rootRelPath: 'Pics',
              size: 20,
              checksum: '',
            ),
          },
        ),
      );

      // 取消勾选 = 不要这个包了：Pics 出行标成「文件夹删除」，执行时清包。
      expect(plan.rows.map((row) => row.rootRelPath), ['Docs', 'Pics']);
      final pics = plan.rows.firstWhere((row) => row.rootRelPath == 'Pics');
      expect(pics.status, CompressRowStatus.folderDeleted);
      expect(pics.action, CompressRowAction.deleteArchive);
      expect(pics.staleArchives, ['Pics.zip']);
      expect(plan.deleteCount, 1);
    });

    test('排除规则在勾选项上同样生效', () {
      final plan = _planner.plan(
        checksum: ChecksumPolicy.size,
        config: _config(
          roots: const [RootSelection(relPath: 'Docs')],
          onlySelected: true,
          selectedItems: {'Docs', 'a.txt'},
          exclude: const ExcludeRuleSet(dirs: ['Docs/cache']),
        ),
        entries: _entries({
          'Docs/a.txt': 10,
          'Docs/cache/skip.bin': 99,
          'a.txt': 3,
        }),
      );

      final rows = {for (final row in plan.rows) row.rootRelPath: row};
      expect(rows.keys, ['Docs', 'a.txt']);
      expect(rows['Docs']!.artifacts.single.files.map((file) => file.path), [
        'Docs/a.txt',
      ]);
    });
  });

  group('空文件夹', () {
    test('存在但一个文件都没有的根照常成行：新增，并产出一个普通包', () {
      final session = CompressTaskSession(
        planner: _planner,
        config: _config(roots: const [RootSelection(relPath: 'Empty')]),
        checksum: ChecksumPolicy.md5,
        entries: const {},
        previous: null,
        // 扫描回来一个文件都没有，但目录确实还在。
        existingRoots: const {'Empty'},
      );

      final row = session.rowFor('Empty', const {})!;
      expect(row.status, CompressRowStatus.added);
      expect(row.action, CompressRowAction.compress);
      final artifact = row.artifacts.single;
      expect(artifact.name, 'Empty.zip');
      expect(artifact.files, isEmpty);
      // 包里只放一个目录条目：解压后能还原这个空目录。
      final entry = artifact.entries('/src').single;
      expect(entry.isDirectory, isTrue);
      expect(entry.entryName, 'Empty/');
    });

    test('目录已经没了（快照里还有包）仍按「文件夹删除」处理', () {
      final session = CompressTaskSession(
        planner: _planner,
        config: _config(roots: const [RootSelection(relPath: 'Empty')]),
        checksum: ChecksumPolicy.md5,
        entries: const {},
        previous: const CompressTaskSnapshot(
          archives: {
            'Empty.zip': SnapshotArchive(
              name: 'Empty.zip',
              rootRelPath: 'Empty',
              size: 120,
              checksum: '',
            ),
          },
        ),
      );

      final row = session.rowFor('Empty', const {})!;
      expect(row.status, CompressRowStatus.folderDeleted);
      expect(row.action, CompressRowAction.deleteArchive);
    });

    test('这一次没读成功：不出行，既不当空文件夹也不当已删除', () {
      final session = CompressTaskSession(
        planner: _planner,
        config: _config(roots: const [RootSelection(relPath: 'Locked')]),
        checksum: ChecksumPolicy.md5,
        entries: const {},
        previous: const CompressTaskSnapshot(
          archives: {
            'Locked.zip': SnapshotArchive(
              name: 'Locked.zip',
              rootRelPath: 'Locked',
              size: 120,
              checksum: '',
            ),
          },
        ),
        unreadableRoots: const {'Locked'},
      );

      // 判成删除会引导用户清掉远端正常的包；判成空文件夹又会拿空包顶掉它。
      expect(session.rowFor('Locked', const {}), isNull);
    });
  });
}
