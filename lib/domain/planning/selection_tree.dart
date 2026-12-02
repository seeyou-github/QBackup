import '../models/fs_entry.dart';
import '../rules/exclude_rule_engine.dart';
import '../rules/path_utils.dart';

/// 三态复选：全选 / 部分选中 / 未选中。
enum SelectionState { none, partial, all }

/// 选择树节点（目录或文件）。
class SelectionNode {
  SelectionNode({
    required this.relPath,
    required this.name,
    required this.isDirectory,
    this.excludedReason,
  });

  /// 相对本地根（local.path）的路径，`/` 分隔。
  final String relPath;

  final String name;
  final bool isDirectory;

  /// 命中排除规则时的原因码；null 表示可选（§9.5「不可选原因提示」）。
  final String? excludedReason;

  final Map<String, SelectionNode> children = {};

  /// 排序结果缓存。
  ///
  /// 界面每帧都会对每个展开的节点取一次子节点列表，几万个子目录时
  /// 「每次重新 sort」本身就是卡顿来源之一。树建好后子节点不再变化，
  /// 所以缓存一次即可（[addChild] 会清掉缓存）。
  List<SelectionNode>? _sorted;

  bool get selectable => excludedReason == null;

  void addChild(SelectionNode node) {
    children[node.name] = node;
    _sorted = null;
  }

  /// 子节点按名称排序，保证界面与计划稳定。
  List<SelectionNode> get sortedChildren =>
      _sorted ??= (children.values.toList()
        ..sort((a, b) {
          if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
          return a.name.compareTo(b.name);
        }));
}

/// 三态选择树（§9.5）：勾选目录即勾选其下全部内容，排除节点不可选。
///
/// 内部只保存「显式勾选/取消」的节点，其余节点继承最近祖先的状态；
/// 因此勾选父目录后再取消某个子项，父目录会自动变成部分选中。
class SelectionTree {
  SelectionTree._(this.root, this._files, this._excludedDirs);

  /// 依据扫描结果构建整棵树；被排除的目录整棵剪枝并标记原因。
  factory SelectionTree.build({
    required Map<String, FsEntry> entries,
    ExcludeRuleEngine? excludes,
    bool defaultSelected = true,
  }) {
    final root = SelectionNode(relPath: '', name: '', isDirectory: true);
    final files = <String, FsEntry>{};
    final excludedDirs = <String, String>{};

    final paths = entries.keys.toList()..sort();
    for (final path in paths) {
      final entry = entries[path]!;
      if (entry.isDirectory) continue;

      final segments = PathUtils.segments(path);
      if (segments.isEmpty) continue;

      // 逐级创建目录节点；任一级被排除则整条路径跳过。
      SelectionNode current = root;
      var blocked = false;
      for (var i = 0; i < segments.length - 1; i++) {
        final relDir = segments.take(i + 1).join('/');
        final existing = current.children[segments[i]];
        if (existing != null) {
          current = existing;
          continue;
        }
        final decision = excludes?.evaluate(relDir, isDir: true);
        final reason = decision != null && decision.excluded
            ? decision.reason?.name ?? 'excluded'
            : null;
        final node = SelectionNode(
          relPath: relDir,
          name: segments[i],
          isDirectory: true,
          excludedReason: reason,
        );
        if (reason != null) {
          blocked = true;
          excludedDirs[relDir] = reason;
        }
        current.addChild(node);
        current = node;
        if (blocked) break;
      }
      if (blocked) continue;

      final decision = excludes?.evaluate(path, isDir: false);
      final reason = decision != null && decision.excluded
          ? decision.reason?.name ?? 'excluded'
          : null;
      final fileNode = SelectionNode(
        relPath: path,
        name: segments.last,
        isDirectory: false,
        excludedReason: reason,
      );
      current.addChild(fileNode);
      if (reason == null) files[path] = entry;
    }

    return SelectionTree._(root, files, excludedDirs)
      .._defaultSelected = defaultSelected;
  }

  final SelectionNode root;

  /// 可选文件（已剔除排除项）。
  final Map<String, FsEntry> _files;

  final Map<String, String> _excludedDirs;

  /// 显式勾选状态：relPath → 是否选中。空串代表根。
  final Map<String, bool> _explicit = {};

  bool _defaultSelected = true;

  /// 可选文件总数。
  int get selectableFileCount => _files.length;

  /// 被排除的文件/目录数（用于界面提示）。
  int get excludedCount => _excludedDirs.length;

  bool isExcluded(String relPath) =>
      _excludedDirs.containsKey(PathUtils.normalize(relPath));

  String? excludedReason(String relPath) =>
      _excludedDirs[PathUtils.normalize(relPath)];

  /// 节点自身是否被选中：取自身或最近祖先的显式状态。
  bool isSelected(String relPath) {
    final path = PathUtils.normalize(relPath);
    if (_isUnderExcluded(path)) return false;
    var cursor = path;
    while (true) {
      final explicit = _explicit[cursor];
      if (explicit != null) return explicit;
      if (cursor.isEmpty) break;
      final index = cursor.lastIndexOf('/');
      cursor = index < 0 ? '' : cursor.substring(0, index);
    }
    return _defaultSelected;
  }

  /// 三态：目录按其下可选文件的勾选比例计算。
  ///
  /// 早期实现是「每次调用都遍历全部文件」，界面每渲染一行就调一次——
  /// 几万个文件时一帧要算上千万次字符串比较，界面直接假死（用户看到的
  /// ANR）。现在改为一次聚合出「每个目录的文件总数 / 已选数」，之后
  /// 查询是 O(1)，勾选变化时整份重算一次即可。
  SelectionState stateOf(String relPath) {
    final path = PathUtils.normalize(relPath);
    if (isExcluded(path)) return SelectionState.none;
    _ensureCounts();
    final total = _totalByDir![path] ?? 0;
    // 文件节点或空目录：没有可统计的后代，直接看自身状态。
    if (total == 0) {
      return isSelected(path) ? SelectionState.all : SelectionState.none;
    }
    final selected = _selectedByDir![path] ?? 0;
    if (selected == 0) return SelectionState.none;
    if (selected == total) return SelectionState.all;
    return SelectionState.partial;
  }

  /// 目录 → 可选文件总数；建树后不再变化。
  Map<String, int>? _totalByDir;

  /// 目录 → 已选文件数；勾选变化时置空重算。
  Map<String, int>? _selectedByDir;

  void _ensureCounts() {
    if (_selectedByDir != null) return;
    final total = <String, int>{};
    final selected = <String, int>{};
    for (final path in _files.keys) {
      final picked = isSelected(path);
      var cursor = path;
      while (true) {
        total[cursor] = (total[cursor] ?? 0) + 1;
        if (picked) selected[cursor] = (selected[cursor] ?? 0) + 1;
        if (cursor.isEmpty) break;
        final index = cursor.lastIndexOf('/');
        cursor = index < 0 ? '' : cursor.substring(0, index);
      }
    }
    _totalByDir = total;
    _selectedByDir = selected;
  }

  /// 勾选/取消：设置显式状态并清空后代覆盖，使后代重新继承。
  void setSelected(String relPath, bool selected) {
    final path = PathUtils.normalize(relPath);
    if (isExcluded(path)) return;
    _explicit[path] = selected;
    final prefix = path.isEmpty ? '' : '$path/';
    _explicit.removeWhere(
      (key, _) => prefix.isEmpty ? key.isNotEmpty : key.startsWith(prefix),
    );
    _selectedByDir = null;
  }

  void toggle(String relPath) => setSelected(relPath, !isSelected(relPath));

  void selectAll() {
    _explicit
      ..clear()
      ..[''] = true;
    _selectedByDir = null;
  }

  void clearSelection() {
    _explicit
      ..clear()
      ..[''] = false;
    _selectedByDir = null;
  }

  /// 最终参与压缩的文件集合（相对 local.path）。
  Set<String> get selectedFiles {
    final result = <String>{};
    for (final path in _files.keys) {
      if (isSelected(path)) result.add(path);
    }
    return result;
  }

  /// 根节点下各一级子项的勾选状态，供界面渲染。
  List<SelectionNode> get topLevel => root.sortedChildren;

  /// 生成某个根的 [RootSelection.includedChildren]：
  /// 全部选中返回空集（表示全部），否则返回相对该根的白名单。
  Set<String> includedChildrenFor(String rootRelPath) {
    final rootPath = PathUtils.normalize(rootRelPath);
    final all = _filesUnder(rootPath);
    if (all.isEmpty) return const {};
    final selected = all.where(isSelected).toSet();
    if (selected.length == all.length) return const {};

    final result = <String>{};
    for (final path in selected) {
      final relative = path.substring(
        rootPath.isEmpty ? 0 : rootPath.length + 1,
      );
      // 若该文件所在的某个祖先目录已整体选中，用祖先代替，保持集合最小。
      final segments = relative.split('/');
      var chosen = relative;
      for (var i = 1; i <= segments.length; i++) {
        final candidate = segments.take(i).join('/');
        if (stateOf(PathUtils.join(rootPath, candidate)) ==
            SelectionState.all) {
          chosen = candidate;
          break;
        }
      }
      result.add(chosen);
    }
    return result;
  }

  /// 文件是否位于某个被排除目录之下。
  bool _isUnderExcluded(String path) {
    for (final dir in _excludedDirs.keys) {
      if (path == dir || PathUtils.isWithin(path, dir)) return true;
    }
    return false;
  }

  Iterable<String> _filesUnder(String dirPath) {
    if (dirPath.isEmpty) return _files.keys;
    return _files.keys.where((path) => PathUtils.isWithin(path, dirPath));
  }
}
