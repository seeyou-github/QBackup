import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/planning/selection_tree.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/features/compress_settings/application/compress_settings_controller.dart';

Map<String, FsEntry> _entries() => {
  for (final entry in [
    const FsEntry(path: 'Camera', isDirectory: true),
    const FsEntry(path: 'Camera/2024', isDirectory: true),
    const FsEntry(path: 'Camera/2024/a.jpg', isDirectory: false, size: 10),
    const FsEntry(path: 'Camera/notes.txt', isDirectory: false, size: 5),
    const FsEntry(path: 'Docs', isDirectory: true),
    const FsEntry(path: 'Docs/report.pdf', isDirectory: false, size: 20),
    const FsEntry(path: 'cache', isDirectory: true),
    const FsEntry(path: 'cache/tmp.bin', isDirectory: false, size: 1),
  ])
    entry.path: entry,
};

CompressSettingsController _controller({CompressConfig? initial}) =>
    CompressSettingsController(
      localPath: 'D:/Photos',
      entries: _entries(),
      initial: initial,
    );

void main() {
  group('初始状态', () {
    test('未提供配置时默认全选、不加密', () {
      final controller = _controller();

      expect(controller.roots.map((r) => r.relPath), [
        'Camera',
        'Docs',
        'cache',
      ]);
      expect(controller.selectedRootCount, 3);
      expect(controller.selectedFileCount, 4);
      expect(controller.scopeOf('Camera'), ZipEncryptScope.none);
      expect(controller.needsPassword, isFalse);
      controller.dispose();
    });

    test('已有配置会还原选中、白名单、加密范围与高频标记', () {
      final controller = _controller(
        initial: const CompressConfig(
          outputPath: 'D:/Backup',
          roots: [
            RootSelection(
              relPath: 'Camera',
              includedChildren: {'2024'},
              encrypt: ZipEncryptScope.all,
            ),
            RootSelection(relPath: 'Docs', selected: false),
          ],
          highFreq: HighFreqSpec(paths: ['Camera/2024'], suffix: '-live'),
        ),
      );

      expect(controller.tree.stateOf('Camera'), SelectionState.partial);
      expect(controller.tree.stateOf('Docs'), SelectionState.none);
      expect(controller.scopeOf('Camera'), ZipEncryptScope.all);
      expect(controller.hotSuffix, '-live');
      expect(controller.highFreqPaths, ['Camera/2024']);
      expect(controller.needsPassword, isTrue);
      controller.dispose();
    });
  });

  group('编辑与生成配置', () {
    test('取消整个根后不再生成该根内容', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.setSelected('Docs', false);

      final config = controller.build();
      final docs = config.roots.firstWhere((r) => r.relPath == 'Docs');
      expect(docs.selected, isFalse);
      expect(controller.selectedRootCount, 2);
      controller.dispose();
    });

    test('部分选中时生成 includedChildren 白名单', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.setSelected('Camera/notes.txt', false);

      final camera = controller.build().roots.firstWhere(
        (r) => r.relPath == 'Camera',
      );
      expect(camera.selected, isTrue);
      // 2024 整目录仍全选，白名单用目录名代替逐个文件。
      expect(camera.includedChildren, {'2024'});
      controller.dispose();
    });

    test('高频星标写入 highFreq 并支持移除', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.toggleHighFrequency('Camera/2024');
      expect(controller.isHighFrequency('Camera/2024/a.jpg'), isTrue);
      expect(controller.build().highFreq.paths, ['Camera/2024']);

      controller.removeHighFrequency('Camera/2024');
      expect(controller.isHighFrequency('Camera/2024/a.jpg'), isFalse);
      controller.dispose();
    });

    test('标记子目录会替换已标记的祖先', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.toggleHighFrequency('Camera');
      controller.toggleHighFrequency('Camera/2024');

      expect(controller.highFreqPaths, ['Camera/2024']);
      controller.dispose();
    });

    test('后缀过滤非法分隔符', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.setNormalSuffix('_a/b');
      controller.setHotSuffix('_c\\d');

      expect(controller.normalSuffix, '_ab');
      expect(controller.hotSuffix, '_cd');
      controller.dispose();
    });

    test('加密范围与全部加密快捷操作', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.setScope('Camera', ZipEncryptScope.highFreq);
      expect(controller.scopeOf('Camera'), ZipEncryptScope.highFreq);
      expect(controller.needsPassword, isTrue);

      controller.setAllScopes(ZipEncryptScope.all);
      expect(
        controller.build().roots.every((r) => r.encrypt == ZipEncryptScope.all),
        isTrue,
      );
      controller.dispose();
    });

    test('校验：未选任何根、缺少密码', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.clearSelection();
      expect(controller.validate(), contains('compress.roots.noneSelected'));

      controller.selectAll();
      controller.setAllScopes(ZipEncryptScope.all);
      expect(controller.validate(), contains('compress.password.missing'));

      controller.setPassword(const PasswordSpec(salt: 's', hash: 'h'));
      expect(controller.validate(), isEmpty);
      controller.dispose();
    });

    test('修改任务级排除规则会重建树并保留已选内容', () {
      final controller = _controller(
        initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
      );
      controller.setSelected('Camera/notes.txt', false);
      final before = controller.tree.selectedFiles.length;

      controller.setTaskExcludes(const ExcludeRuleSet(dirs: ['cache']));

      expect(controller.tree.isExcluded('cache'), isTrue);
      expect(controller.selectedFileCount, before - 1);
      expect(controller.tree.isSelected('Camera/2024/a.jpg'), isTrue);
      expect(controller.tree.isSelected('Camera/notes.txt'), isFalse);
      controller.dispose();
    });
  });
}
