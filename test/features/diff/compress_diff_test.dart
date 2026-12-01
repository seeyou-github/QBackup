import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/archive.dart';
import 'package:qbackup/domain/planning/compress_planner.dart';
import 'package:qbackup/features/diff/compress_diff.dart';

CompressArtifactPlan _artifact({
  required String name,
  String root = 'Camera',
  CompressArtifactKind kind = CompressArtifactKind.normal,
  RebuildReason? reason = RebuildReason.filesChanged,
  Map<String, int> files = const {},
  bool encrypted = false,
}) => CompressArtifactPlan(
  rootRelPath: root,
  kind: kind,
  artifactName: name,
  outputPath: '/out/$name',
  encrypted: encrypted,
  entries: [
    for (final file in files.entries)
      ZipEntryPlan(
        srcPath: '/src/${file.key}',
        entryName: file.key,
        size: file.value,
      ),
  ],
  rebuild: reason != null,
  reason: reason,
);

CompressFileChange _change(
  String path,
  CompressFileStatus status,
  String artifact,
) => CompressFileChange(path: path, status: status, artifactName: artifact);

CompressPlan _plan({
  List<CompressArtifactPlan> artifacts = const [],
  List<CompressArtifactPlan> upToDate = const [],
  List<CompressFileChange> changes = const [],
  List<String> stale = const [],
  List<CompressRootPlan> roots = const [],
  int excludedFiles = 0,
}) => CompressPlan(
  artifacts: artifacts,
  upToDate: upToDate,
  roots: roots,
  changes: changes,
  fileTargets: const {},
  staleArtifacts: stale,
  excludedFiles: excludedFiles,
);

void main() {
  group('CompressDiff.fromPlan', () {
    test('首次运行：全部产物标 firstRun，所有文件算新增', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [
            _artifact(
              name: 'Camera.zip',
              reason: RebuildReason.firstRun,
              files: {'Camera/a.jpg': 100, 'Camera/b.jpg': 200},
            ),
          ],
          changes: [
            _change('Camera/a.jpg', CompressFileStatus.added, 'Camera.zip'),
            _change('Camera/b.jpg', CompressFileStatus.added, 'Camera.zip'),
          ],
          roots: const [
            CompressRootPlan(relPath: 'Camera', selected: true, fileCount: 2),
          ],
        ),
      );

      expect(diff.firstRun, isTrue);
      expect(diff.hasWork, isTrue);
      expect(diff.artifacts, hasLength(1));
      expect(diff.addedCount, 2);
      expect(diff.modifiedCount, 0);
      expect(diff.deletedCount, 0);
      expect(diff.changedFileCount, 2);
      expect(diff.artifacts.single.fileCount, 2);
      expect(diff.artifacts.single.totalBytes, 300);
      expect(diff.totalFiles, 2);
      expect(diff.totalInputBytes, 300);
      expect(diff.artifacts.single.reason, RebuildReason.firstRun);
    });

    test('变化按产物分组，产物按根排序，行内按路径排序', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [
            _artifact(
              name: 'Work.zip',
              root: 'Work',
              files: {'Work/x.txt': 10},
            ),
            _artifact(
              name: 'Camera.zip',
              files: {'Camera/a.jpg': 100, 'Camera/b.jpg': 200},
            ),
          ],
          changes: [
            _change('Work/x.txt', CompressFileStatus.modified, 'Work.zip'),
            _change('Camera/b.jpg', CompressFileStatus.added, 'Camera.zip'),
            _change('Camera/a.jpg', CompressFileStatus.modified, 'Camera.zip'),
          ],
        ),
      );

      expect(diff.artifacts.map((a) => a.name), ['Camera.zip', 'Work.zip']);
      final camera = diff.artifacts.first;
      expect(camera.changes.map((row) => row.path), [
        'Camera/a.jpg',
        'Camera/b.jpg',
      ]);
      expect(camera.modifiedCount, 1);
      expect(camera.addedCount, 1);
      // 大小取自该产物的条目清单，界面无需再查扫描结果。
      expect(camera.changes.first.size, 100);
      expect(diff.artifacts.last.changes.single.size, 10);
    });

    test('内容未变的产物进入 upToDate，不计入待重建', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [_artifact(name: 'Camera.zip')],
          upToDate: [
            _artifact(
              name: 'Work.zip',
              root: 'Work',
              reason: null,
              files: {'Work/x.txt': 10},
            ),
          ],
        ),
      );

      expect(diff.artifacts, hasLength(1));
      expect(diff.upToDate, hasLength(1));
      expect(diff.upToDate.single.name, 'Work.zip');
      expect(diff.upToDate.single.rebuild, isFalse);
      expect(diff.upToDate.single.reason, isNull);
      expect(diff.upToDate.single.changes, isEmpty);
      expect(diff.hasWork, isTrue);
    });

    test('删除的文件挂在原产物下，大小取不到时按 0', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [
            _artifact(name: 'Camera.zip', files: {'Camera/a.jpg': 100}),
          ],
          changes: [
            _change('Camera/a.jpg', CompressFileStatus.modified, 'Camera.zip'),
            _change(
              'Camera/gone.jpg',
              CompressFileStatus.deleted,
              'Camera.zip',
            ),
          ],
        ),
      );

      final rows = diff.artifacts.single.changes;
      expect(rows, hasLength(2));
      final deleted = rows.firstWhere(
        (row) => row.status == CompressFileStatus.deleted,
      );
      expect(deleted.path, 'Camera/gone.jpg');
      expect(deleted.name, 'gone.jpg');
      expect(deleted.size, 0);
      expect(diff.deletedCount, 1);
    });

    test('删根后旧产物进入待清理，其文件算作删除', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          changes: [
            _change('Old/a.jpg', CompressFileStatus.deleted, 'Old.zip'),
          ],
          stale: ['Old.zip'],
        ),
      );

      expect(diff.artifacts, isEmpty);
      expect(diff.upToDate, isEmpty);
      expect(diff.stale, ['Old.zip']);
      expect(diff.orphanChanges.keys, ['Old.zip']);
      expect(diff.orphanChanges['Old.zip']!.single.path, 'Old/a.jpg');
      // 只剩清理动作时仍然算「有活要干」。
      expect(diff.hasWork, isTrue);
      expect(diff.isUpToDate, isFalse);
      expect(diff.deletedCount, 1);
      expect(diff.changedFileCount, 1);
    });

    test('未选中的根不产出产物，只计入 skippedRoots', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [_artifact(name: 'Camera.zip')],
          roots: const [
            CompressRootPlan(relPath: 'Camera', selected: true, fileCount: 1),
            CompressRootPlan(
              relPath: 'Music',
              selected: false,
              skippedFiles: 9,
            ),
          ],
        ),
      );

      expect(diff.roots, hasLength(2));
      expect(diff.skippedRoots, 1);
      expect(diff.artifacts.map((a) => a.name), ['Camera.zip']);
    });

    test('完全没有变化时 upToDate 为真，计数全 0', () {
      final diff = CompressDiff.fromPlan(_plan());

      expect(diff.hasWork, isFalse);
      expect(diff.isUpToDate, isTrue);
      expect(diff.firstRun, isFalse);
      expect(diff.addedCount, 0);
      expect(diff.modifiedCount, 0);
      expect(diff.deletedCount, 0);
      expect(diff.totalFiles, 0);
      expect(diff.orphanChanges, isEmpty);
    });

    test('加密与高频标记原样透传', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [
            _artifact(
              name: 'Camera_hot_enc.zip',
              kind: CompressArtifactKind.hot,
              encrypted: true,
              reason: RebuildReason.hotChanged,
            ),
          ],
        ),
      );

      final artifact = diff.artifacts.single;
      expect(artifact.isHighFrequency, isTrue);
      expect(artifact.encrypted, isTrue);
      expect(artifact.reason, RebuildReason.hotChanged);
      expect(diff.firstRun, isFalse);
    });

    test('排除计数透传', () {
      final diff = CompressDiff.fromPlan(_plan(), excludedFiles: 7);
      expect(diff.excludedFiles, 7);
    });

    test('普通产物与高频产物同根时按普通在前排序', () {
      final diff = CompressDiff.fromPlan(
        _plan(
          artifacts: [
            _artifact(name: 'Camera_hot.zip', kind: CompressArtifactKind.hot),
            _artifact(name: 'Camera.zip'),
          ],
        ),
      );

      expect(diff.artifacts.map((a) => a.name), [
        'Camera.zip',
        'Camera_hot.zip',
      ]);
    });
  });
}
