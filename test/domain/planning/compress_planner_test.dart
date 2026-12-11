import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/planning/compress_planner.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

const _planner = CompressPlanner();
const _localRoot = 'D:/Photos';

FsEntry _file(String path, {int size = 100, DateTime? modified}) => FsEntry(
  path: path,
  isDirectory: false,
  size: size,
  modified: modified ?? DateTime.utc(2026, 1, 1),
);

FsEntry _dir(String path) => FsEntry(path: path, isDirectory: true);

CompressConfig _config({
  List<RootSelection>? roots,
  HighFreqSpec highFreq = const HighFreqSpec(),
  String normalSuffix = '',
  String encryptedSuffix = '_enc',
  bool directStore = true,
  ExcludeRuleSet exclude = const ExcludeRuleSet(),
  PasswordSpec? password,
  bool onlySelected = false,
  Set<String> selectedItems = const <String>{},
}) => CompressConfig(
  outputPath: 'D:/Backup',
  roots:
      roots ??
      const [RootSelection(relPath: 'Camera'), RootSelection(relPath: 'Docs')],
  highFreq: highFreq,
  normalSuffix: normalSuffix,
  encryptedSuffix: encryptedSuffix,
  directStore: directStore,
  exclude: exclude,
  password: password,
  onlySelected: onlySelected,
  selectedItems: selectedItems,
);

CompressPlan _plan({
  required CompressConfig config,
  required Map<String, FsEntry> local,
  CompressSnapshot? previous,
  Map<String, ArtifactPresence> presence = const {},
}) => _planner.plan(
  config: config,
  local: local,
  localRootPath: _localRoot,
  previous: previous,
  presence: presence,
);

Map<String, FsEntry> _m(List<FsEntry> items) => {
  for (final item in items) item.path: item,
};

Map<String, FsEntry> _tree() => _m([
  _dir('Camera'),
  _dir('Camera/2024'),
  _dir('Docs'),
  _file('Camera/2024/a.jpg'),
  _file('Camera/2024/b.jpg'),
  _file('Camera/notes.txt'),
  _file('Docs/report.pdf'),
]);

void main() {
  group('CompressPlanner 根选择', () {
    test('首次运行重建所有选中根', () {
      final plan = _plan(config: _config(), local: _tree());

      expect(plan.artifacts.map((a) => a.artifactName), [
        'Camera.zip',
        'Docs.zip',
      ]);
      expect(
        plan.artifacts.every((a) => a.reason == RebuildReason.firstRun),
        isTrue,
      );
      expect(plan.hasWork, isTrue);
      // entry 名保留一级目录前缀。
      expect(plan.artifacts.first.entries.map((e) => e.entryName), [
        'Camera/2024/a.jpg',
        'Camera/2024/b.jpg',
        'Camera/notes.txt',
      ]);
      expect(plan.totalFiles, 4);
    });

    test('未选中根不压缩、不传输，旧包也不清（只是移出范围）', () {
      final previous = CompressSnapshot(
        artifacts: {
          'Camera.zip': ArtifactState(
            name: 'Camera.zip',
            sha256: 'abc',
            files: {'Camera/2024/a.jpg': _file('Camera/2024/a.jpg')},
          ),
          'Docs.zip': ArtifactState(
            name: 'Docs.zip',
            sha256: 'def',
            files: {'Docs/report.pdf': _file('Docs/report.pdf')},
          ),
        },
      );

      final plan = _plan(
        config: _config(
          roots: const [
            RootSelection(relPath: 'Camera', selected: false),
            RootSelection(relPath: 'Docs'),
          ],
        ),
        local: _tree(),
        previous: previous,
        presence: {
          'Docs.zip': const ArtifactPresence(exists: true, sha256: 'def'),
        },
      );

      expect(plan.artifacts, isEmpty);
      // Camera 只是被取消勾选，不是被删掉：远端已有的包要留着，详情页那边
      // 同样不会为它出行。真被删掉的根（不在 roots 里）仍会进待清理清单。
      expect(plan.staleArtifacts, isEmpty);
      expect(
        plan.fileTargets.keys.where((p) => p.startsWith('Camera/')),
        isEmpty,
      );
      final camera = plan.roots.firstWhere((r) => r.relPath == 'Camera');
      expect(camera.selected, isFalse);
      expect(camera.skippedFiles, 3);
      // 取消选中的根：其历史产物下的文件在差异视图里算删除。
      expect(
        plan.changes
            .where((c) => c.status == CompressFileStatus.deleted)
            .map((c) => c.path),
        ['Camera/2024/a.jpg'],
      );
    });

    test('根被删除：旧产物下的文件全部进入删除变化', () {
      final previous = CompressSnapshot(
        artifacts: {
          'Camera.zip': ArtifactState(
            name: 'Camera.zip',
            files: {
              'Camera/2024/a.jpg': _file('Camera/2024/a.jpg'),
              'Camera/notes.txt': _file('Camera/notes.txt'),
            },
          ),
          'Docs.zip': ArtifactState(
            name: 'Docs.zip',
            sha256: 'def',
            files: {'Docs/report.pdf': _file('Docs/report.pdf')},
          ),
        },
      );

      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Docs')]),
        local: _tree(),
        previous: previous,
        presence: {
          'Docs.zip': const ArtifactPresence(exists: true, sha256: 'def'),
        },
      );

      expect(plan.staleArtifacts, ['Camera.zip']);
      final deleted = plan.changes
          .where((c) => c.status == CompressFileStatus.deleted)
          .toList();
      expect(deleted.map((c) => c.path), [
        'Camera/2024/a.jpg',
        'Camera/notes.txt',
      ]);
      expect(deleted.every((c) => c.artifactName == 'Camera.zip'), isTrue);
      // 未变根的产物保留，不产生任何变化项。
      expect(plan.upToDate.map((a) => a.artifactName), ['Docs.zip']);
      expect(plan.changes.where((c) => c.path.startsWith('Docs/')), isEmpty);
    });
  });

  group('CompressPlanner 高频拆分与命名', () {
    test('高频目录被拆到独立 zip', () {
      final plan = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          highFreq: const HighFreqSpec(paths: ['Camera/WhatsApp']),
        ),
        local: _m([
          _file('Camera/WhatsApp/chat.jpg'),
          _file('Camera/2024/a.jpg'),
        ]),
      );

      expect(plan.artifacts.map((a) => a.artifactName), [
        'Camera.zip',
        'Camera_hot.zip',
      ]);
      final hot = plan.artifacts.firstWhere((a) => a.isHighFrequency);
      expect(hot.entries.map((e) => e.entryName), ['Camera/WhatsApp/chat.jpg']);
      final normal = plan.artifacts.firstWhere((a) => !a.isHighFrequency);
      expect(normal.entries.map((e) => e.entryName), ['Camera/2024/a.jpg']);
    });

    test('自定义后缀生效', () {
      final plan = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          highFreq: const HighFreqSpec(
            paths: ['Camera/notes.txt'],
            suffix: '-live',
          ),
          normalSuffix: '_pack',
          encryptedSuffix: '_aes',
        ),
        local: _m([_file('Camera/notes.txt'), _file('Camera/2024/a.jpg')]),
      );

      expect(plan.artifacts.map((a) => a.artifactName).toSet(), {
        'Camera_pack.zip',
        'Camera-live.zip',
      });
      expect(
        plan.artifacts.every((a) => a.outputPath.startsWith('D:/Backup/')),
        isTrue,
      );
    });

    test('加密范围决定加密后缀', () {
      final local = _m([_file('Camera/notes.txt'), _file('Camera/2024/a.jpg')]);
      final base = _config(
        highFreq: const HighFreqSpec(paths: ['Camera/notes.txt']),
        password: const PasswordSpec(salt: 's', hash: 'h'),
      );

      List<String> names(ZipEncryptScope scope) => _plan(
        config: CompressConfig(
          outputPath: base.outputPath,
          roots: [RootSelection(relPath: 'Camera', encrypt: scope)],
          highFreq: base.highFreq,
          password: base.password,
        ),
        local: local,
      ).artifacts.map((a) => a.artifactName).toList();

      expect(names(ZipEncryptScope.none), ['Camera.zip', 'Camera_hot.zip']);
      expect(names(ZipEncryptScope.normal), [
        'Camera_enc.zip',
        'Camera_hot.zip',
      ]);
      expect(names(ZipEncryptScope.highFreq), [
        'Camera.zip',
        'Camera_hot_enc.zip',
      ]);
      expect(names(ZipEncryptScope.all), [
        'Camera_enc.zip',
        'Camera_hot_enc.zip',
      ]);
    });
  });

  group('CompressPlanner 白名单与排除', () {
    test('includedChildren 只保留白名单内的内容', () {
      final plan = _plan(
        config: _config(
          roots: const [
            RootSelection(relPath: 'Camera', includedChildren: {'2024'}),
          ],
        ),
        local: _tree(),
      );

      final artifact = plan.artifacts.single;
      expect(artifact.entries.map((e) => e.entryName), [
        'Camera/2024/a.jpg',
        'Camera/2024/b.jpg',
      ]);
    });

    test('排除规则命中的文件不进入产物并计数', () {
      final plan = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          exclude: const ExcludeRuleSet(files: ['Camera/notes.txt']),
        ),
        local: _tree(),
      );

      final artifact = plan.artifacts.single;
      expect(artifact.entries.map((e) => e.entryName), [
        'Camera/2024/a.jpg',
        'Camera/2024/b.jpg',
      ]);
      expect(plan.excludedFiles, 1);
    });
  });

  group('CompressPlanner 增量重建', () {
    CompressSnapshot snapshotFor(Map<String, FsEntry> files) =>
        CompressSnapshot(
          artifacts: {
            'Camera.zip': ArtifactState(
              name: 'Camera.zip',
              sha256: 'h1',
              files: {
                for (final f in files.entries)
                  if (f.key.startsWith('Camera/') &&
                      !f.key.startsWith('Camera/WhatsApp/'))
                    f.key: f.value,
              },
            ),
            'Camera_hot.zip': ArtifactState(
              name: 'Camera_hot.zip',
              sha256: 'h2',
              files: {
                for (final f in files.entries)
                  if (f.key.startsWith('Camera/WhatsApp/')) f.key: f.value,
              },
            ),
          },
        );

    const presence = {
      'Camera.zip': ArtifactPresence(exists: true, sha256: 'h1'),
      'Camera_hot.zip': ArtifactPresence(exists: true, sha256: 'h2'),
    };

    final base = _m([
      _file('Camera/2024/a.jpg'),
      _file('Camera/WhatsApp/chat.jpg'),
    ]);

    test('无变化时全部跳过', () {
      final plan = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          highFreq: const HighFreqSpec(paths: ['Camera/WhatsApp']),
        ),
        local: base,
        previous: snapshotFor(base),
        presence: presence,
      );

      expect(plan.artifacts, isEmpty);
      expect(plan.upToDate.length, 2);
      expect(plan.hasWork, isFalse);
      expect(plan.changes, isEmpty);
    });

    test('普通集合变化只重建 normal 包', () {
      final changed = _m([
        _file('Camera/2024/a.jpg', size: 999),
        _file('Camera/WhatsApp/chat.jpg'),
      ]);
      final plan = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          highFreq: const HighFreqSpec(paths: ['Camera/WhatsApp']),
        ),
        local: changed,
        previous: snapshotFor(base),
        presence: presence,
      );

      expect(plan.artifacts.map((a) => a.artifactName), ['Camera.zip']);
      expect(plan.artifacts.single.reason, RebuildReason.filesChanged);
      expect(plan.upToDate.map((a) => a.artifactName), ['Camera_hot.zip']);
    });

    test('仅高频变化只重建 hot 包', () {
      final changed = _m([
        _file('Camera/2024/a.jpg'),
        _file('Camera/WhatsApp/chat.jpg', size: 555),
      ]);
      final plan = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          highFreq: const HighFreqSpec(paths: ['Camera/WhatsApp']),
        ),
        local: changed,
        previous: snapshotFor(base),
        presence: presence,
      );

      expect(plan.artifacts.map((a) => a.artifactName), ['Camera_hot.zip']);
      expect(plan.artifacts.single.reason, RebuildReason.hotChanged);
    });

    test('产物缺失或哈希不符时重建', () {
      final missing = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: base,
        previous: snapshotFor(base),
        presence: {'Camera.zip': const ArtifactPresence(exists: false)},
      );
      expect(missing.artifacts.single.reason, RebuildReason.artifactMissing);

      final mismatch = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: base,
        previous: snapshotFor(base),
        presence: {
          'Camera.zip': const ArtifactPresence(exists: true, sha256: 'other'),
        },
      );
      expect(mismatch.artifacts.single.reason, RebuildReason.hashMismatch);
    });

    test('上次失败的产物强制重建', () {
      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: base,
        previous: CompressSnapshot(
          artifacts: snapshotFor(base).artifacts,
          failed: {'Camera.zip'},
        ),
        presence: presence,
      );

      expect(plan.artifacts.single.reason, RebuildReason.previousFailure);
    });
  });

  group('CompressPlanner 差异与直存', () {
    test('差异列表覆盖新增/修改/删除', () {
      final previous = CompressSnapshot(
        artifacts: {
          'Camera.zip': ArtifactState(
            name: 'Camera.zip',
            sha256: 'h1',
            files: {
              'Camera/2024/a.jpg': _file('Camera/2024/a.jpg'),
              'Camera/2024/gone.jpg': _file('Camera/2024/gone.jpg'),
            },
          ),
        },
      );
      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: _m([
          _file('Camera/2024/a.jpg', size: 300),
          _file('Camera/2024/new.jpg'),
        ]),
        previous: previous,
        presence: {
          'Camera.zip': const ArtifactPresence(exists: true, sha256: 'h1'),
        },
      );

      final statuses = {
        for (final change in plan.changes) change.path: change.status,
      };
      expect(statuses['Camera/2024/a.jpg'], CompressFileStatus.modified);
      expect(statuses['Camera/2024/new.jpg'], CompressFileStatus.added);
      expect(statuses['Camera/2024/gone.jpg'], CompressFileStatus.deleted);
      expect(plan.addedCount, 1);
      expect(plan.modifiedCount, 1);
      expect(plan.deletedCount, 1);
      // 差异项标注目标产物。
      expect(plan.fileTargets['Camera/2024/new.jpg'], 'Camera.zip');
    });

    test('已压缩类型直存，可在配置中关闭', () {
      final local = _m([
        _file('Camera/2024/a.jpg'),
        _file('Camera/2024/raw.txt'),
      ]);

      final withStore = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: local,
      ).artifacts.single;
      final entries = {for (final e in withStore.entries) e.entryName: e.store};
      expect(entries['Camera/2024/a.jpg'], isTrue);
      expect(entries['Camera/2024/raw.txt'], isFalse);
      expect(withStore.storedEntries, 1);

      final withoutStore = _plan(
        config: _config(
          roots: const [RootSelection(relPath: 'Camera')],
          directStore: false,
        ),
        local: local,
      ).artifacts.single;
      expect(withoutStore.storedEntries, 0);
    });

    test('entry 源路径使用本地根拼接', () {
      final artifact = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: _m([_file('Camera/2024/a.jpg')]),
      ).artifacts.single;

      expect(artifact.entries.single.srcPath, 'D:/Photos/Camera/2024/a.jpg');
      expect(artifact.entries.single.entryName, 'Camera/2024/a.jpg');
    });
  });

  group('空文件夹与勾选白名单', () {
    test('磁盘上存在但一个文件都没有：产一个只含目录条目的包', () {
      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Empty')]),
        local: _m([_dir('Empty')]),
      );

      final artifact = plan.artifacts.single;
      expect(artifact.artifactName, 'Empty.zip');
      expect(artifact.reason, RebuildReason.firstRun);
      final entry = artifact.entries.single;
      expect(entry.isDirectory, isTrue);
      expect(entry.entryName, 'Empty/');
      expect(artifact.totalBytes, 0);
      // 空包没有文件，清单里也就没有可记的条目，下一轮不会判成「有变动」。
      expect(plan.fileTargets, isEmpty);
    });

    test('空文件夹的包已存在且清单为空文件时不再重建', () {
      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Empty')]),
        local: _m([_dir('Empty')]),
        previous: const CompressSnapshot(
          artifacts: {'Empty.zip': ArtifactState(name: 'Empty.zip', size: 200)},
        ),
        presence: const {'Empty.zip': ArtifactPresence(exists: true)},
      );

      expect(plan.artifacts, isEmpty);
      expect(plan.upToDate.single.artifactName, 'Empty.zip');
    });

    test('目录连条目都没有：不产包，按旧产物清理', () {
      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Gone')]),
        local: _m([_dir('Camera')]),
        previous: const CompressSnapshot(
          artifacts: {'Gone.zip': ArtifactState(name: 'Gone.zip', size: 5)},
        ),
      );

      expect(plan.artifacts, isEmpty);
      expect(plan.staleArtifacts, ['Gone.zip']);
    });

    test('没勾的一级文件夹整块跳过，旧包不进待清理清单', () {
      final plan = _plan(
        config: _config(
          roots: const [
            RootSelection(relPath: 'Camera'),
            RootSelection(relPath: 'Docs', selected: false),
          ],
          onlySelected: true,
          selectedItems: {'Camera'},
        ),
        local: _tree(),
        previous: CompressSnapshot(
          artifacts: {
            'Docs.zip': ArtifactState(
              name: 'Docs.zip',
              size: 10,
              files: {'Docs/report.pdf': _file('Docs/report.pdf')},
            ),
          },
        ),
      );

      expect(plan.artifacts.map((a) => a.artifactName), ['Camera.zip']);
      // 用户只是把 Docs 移出范围：远端那个包该留着，两侧口径必须一致。
      expect(plan.staleArtifacts, isEmpty);
      expect(plan.deletedCount, 0);
    });

    test('根目录散文件不参与压缩', () {
      final plan = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: _m([_file('Camera/2024/a.jpg'), _file('note.txt')]),
      );

      expect(plan.artifacts.single.entries.map((e) => e.entryName), [
        'Camera/2024/a.jpg',
      ]);
      // 散文件不压缩，但要复制到保存目录。
      expect(plan.copies.single.name, 'note.txt');
      expect(plan.copies.single.targetPath, 'D:/Backup/note.txt');
      expect(plan.copies.single.srcPath, 'D:/Photos/note.txt');
    });

    test('散文件内容没变就不再复制，源删了给出清副本', () {
      final previous = CompressSnapshot(
        copies: {'note.txt': _file('note.txt')},
      );

      final unchanged = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: _m([_dir('Camera'), _file('note.txt')]),
        previous: previous,
      );
      expect(unchanged.copies, isEmpty);
      expect(unchanged.staleCopies, isEmpty);

      final gone = _plan(
        config: _config(roots: const [RootSelection(relPath: 'Camera')]),
        local: _m([_dir('Camera')]),
        previous: previous,
      );
      expect(gone.copies, isEmpty);
      expect(gone.staleCopies, ['note.txt']);
    });
  });
}
