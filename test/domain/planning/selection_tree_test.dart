import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/planning/selection_tree.dart';
import 'package:qbackup/domain/rules/exclude_rule_engine.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

FsEntry _file(String path) => FsEntry(path: path, isDirectory: false, size: 1);

FsEntry _dir(String path) => FsEntry(path: path, isDirectory: true);

Map<String, FsEntry> _tree() => {
  for (final item in [
    _dir('Camera'),
    _dir('Camera/2024'),
    _dir('Camera/2024/sub'),
    _dir('Docs'),
    _dir('cache'),
    _file('Camera/2024/a.jpg'),
    _file('Camera/2024/sub/b.jpg'),
    _file('Camera/c.jpg'),
    _file('Docs/report.pdf'),
    _file('cache/tmp.bin'),
  ])
    item.path: item,
};

void main() {
  group('SelectionTree 构建', () {
    test('默认全选，目录状态为 all', () {
      final tree = SelectionTree.build(entries: _tree());

      expect(tree.selectableFileCount, 5);
      expect(tree.stateOf('Camera'), SelectionState.all);
      expect(tree.stateOf('Camera/2024'), SelectionState.all);
      expect(tree.selectedFiles.length, 5);
      expect(tree.topLevel.map((n) => n.name), ['Camera', 'Docs', 'cache']);
    });

    test('被排除目录整棵剪枝且不可选', () {
      final tree = SelectionTree.build(
        entries: _tree(),
        excludes: ExcludeRuleEngine(
          task: const ExcludeRuleSet(dirs: ['cache']),
        ),
      );

      expect(tree.selectableFileCount, 4);
      expect(tree.isExcluded('cache'), isTrue);
      expect(tree.excludedReason('cache'), isNotNull);
      expect(tree.stateOf('cache'), SelectionState.none);
      expect(tree.selectedFiles.contains('cache/tmp.bin'), isFalse);

      // 排除节点调用勾选不生效。
      tree.setSelected('cache', true);
      expect(tree.isSelected('cache'), isFalse);
    });
  });

  group('SelectionTree 三态传播', () {
    test('取消一个文件后父目录变为部分选中', () {
      final tree = SelectionTree.build(entries: _tree());

      tree.setSelected('Camera/2024/a.jpg', false);

      expect(tree.stateOf('Camera/2024/a.jpg'), SelectionState.none);
      expect(tree.stateOf('Camera/2024'), SelectionState.partial);
      expect(tree.stateOf('Camera'), SelectionState.partial);
      expect(tree.selectedFiles.contains('Camera/2024/a.jpg'), isFalse);
      expect(tree.selectedFiles.length, 4);
    });

    test('取消整个目录后其下文件全部取消', () {
      final tree = SelectionTree.build(entries: _tree());

      tree.setSelected('Camera/2024', false);

      expect(tree.stateOf('Camera/2024'), SelectionState.none);
      expect(tree.isSelected('Camera/2024/sub/b.jpg'), isFalse);
      expect(tree.stateOf('Camera'), SelectionState.partial);
    });

    test('重新勾选父目录会清空子项的取消覆盖', () {
      final tree = SelectionTree.build(entries: _tree());

      tree.setSelected('Camera/2024/a.jpg', false);
      expect(tree.stateOf('Camera/2024'), SelectionState.partial);

      tree.setSelected('Camera/2024', true);
      expect(tree.stateOf('Camera/2024'), SelectionState.all);
      expect(tree.isSelected('Camera/2024/a.jpg'), isTrue);
    });

    test('全选与清空', () {
      final tree = SelectionTree.build(
        entries: _tree(),
        defaultSelected: false,
      );
      expect(tree.stateOf('Camera'), SelectionState.none);
      expect(tree.selectedFiles, isEmpty);

      tree.selectAll();
      expect(tree.selectedFiles.length, 5);

      tree.clearSelection();
      expect(tree.selectedFiles, isEmpty);
    });

    test('toggle 在两种状态间切换', () {
      final tree = SelectionTree.build(entries: _tree());
      tree.toggle('Docs');
      expect(tree.isSelected('Docs/report.pdf'), isFalse);
      tree.toggle('Docs');
      expect(tree.isSelected('Docs/report.pdf'), isTrue);
    });
  });

  group('SelectionTree 白名单', () {
    test('全部选中时返回空集（表示全部）', () {
      final tree = SelectionTree.build(entries: _tree());
      expect(tree.includedChildrenFor('Camera'), isEmpty);
    });

    test('部分选中时返回相对根的白名单', () {
      final tree = SelectionTree.build(entries: _tree());
      tree.setSelected('Camera/2024/sub', false);

      expect(tree.includedChildrenFor('Camera'), {'2024/a.jpg', 'c.jpg'});
    });

    test('整目录选中时用目录名代替逐个文件', () {
      final tree = SelectionTree.build(
        entries: _tree(),
        defaultSelected: false,
      );
      tree.setSelected('Camera/2024', true);

      expect(tree.includedChildrenFor('Camera'), {'2024'});
    });
  });
}
