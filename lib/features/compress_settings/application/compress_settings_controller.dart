import 'package:flutter/foundation.dart';

import '../../../domain/models/compress_config.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/planning/selection_tree.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/rules/rule_codec.dart';

/// 压缩设置页的状态与编辑逻辑（设计文档 §9.5）。
///
/// 页面只负责渲染，所有规则（三态传播、白名单、后缀、加密范围、
/// 高频拆分、校验）都在这里完成，便于单测覆盖。
class CompressSettingsController extends ChangeNotifier {
  CompressSettingsController({
    required this.localPath,
    required Map<String, FsEntry> entries,
    CompressConfig? initial,
    this.globalExcludes,
  }) : _entries = Map.unmodifiable(entries),
       _outputPath = initial?.outputPath ?? '',
       _level = initial?.level ?? CompressionLevel.normal,
       _normalSuffix = initial?.normalSuffix ?? '',
       _hotSuffix = initial?.highFreq.suffix ?? '_hot',
       _encryptedSuffix = initial?.encryptedSuffix ?? '_enc',
       _directStore = initial?.directStore ?? true,
       _password = initial?.password,
       _exclude = initial?.exclude ?? const ExcludeRuleSet() {
    _tree = _buildTree();
    _applyInitial(initial);
  }

  final String localPath;
  final Map<String, FsEntry> _entries;

  /// 全局排除规则（只读，用于把被全局规则命中的节点置灰）。
  final ExcludeRuleSet? globalExcludes;

  late SelectionTree _tree;
  String _outputPath;
  CompressionLevel _level;
  String _normalSuffix;
  String _hotSuffix;
  String _encryptedSuffix;
  bool _directStore;
  PasswordSpec? _password;
  ExcludeRuleSet _exclude;

  final Map<String, ZipEncryptScope> _scopes = {};
  final Set<String> _highFreq = {};

  SelectionTree get tree => _tree;

  CompressionLevel get level => _level;

  /// 压缩产物输出目录（绝对路径）。
  String get outputPath => _outputPath;

  String get normalSuffix => _normalSuffix;

  String get hotSuffix => _hotSuffix;

  String get encryptedSuffix => _encryptedSuffix;

  bool get directStore => _directStore;

  PasswordSpec? get password => _password;

  ExcludeRuleSet get exclude => _exclude;

  /// 一级子文件夹（压缩任务单元），按名称排序。
  List<SelectionNode> get roots =>
      _tree.topLevel.where((node) => node.isDirectory).toList();

  List<String> get highFreqPaths => _highFreq.toList()..sort();

  ZipEncryptScope scopeOf(String rootRelPath) =>
      _scopes[PathUtils.normalize(rootRelPath)] ?? ZipEncryptScope.none;

  bool isHighFrequency(String relPath) {
    final path = PathUtils.normalize(relPath);
    for (final marked in _highFreq) {
      if (path == marked || PathUtils.isWithin(path, marked)) return true;
    }
    return false;
  }

  /// 是否有任意根启用了加密（决定密码是否必填）。
  bool get needsPassword => roots.any(
    (root) =>
        _tree.stateOf(root.relPath) != SelectionState.none &&
        scopeOf(root.relPath) != ZipEncryptScope.none,
  );

  int get selectedRootCount => roots
      .where((root) => _tree.stateOf(root.relPath) != SelectionState.none)
      .length;

  int get selectedFileCount => _tree.selectedFiles.length;

  void toggle(String relPath) {
    _tree.toggle(relPath);
    notifyListeners();
  }

  void setSelected(String relPath, bool selected) {
    _tree.setSelected(relPath, selected);
    notifyListeners();
  }

  void selectAll() {
    _tree.selectAll();
    notifyListeners();
  }

  void clearSelection() {
    _tree.clearSelection();
    notifyListeners();
  }

  void setLevel(CompressionLevel value) {
    if (_level == value) return;
    _level = value;
    notifyListeners();
  }

  void setNormalSuffix(String value) {
    _normalSuffix = _sanitizeSuffix(value);
    notifyListeners();
  }

  void setHotSuffix(String value) {
    _hotSuffix = _sanitizeSuffix(value);
    notifyListeners();
  }

  void setEncryptedSuffix(String value) {
    _encryptedSuffix = _sanitizeSuffix(value);
    notifyListeners();
  }

  void setDirectStore(bool value) {
    _directStore = value;
    notifyListeners();
  }

  void setScope(String rootRelPath, ZipEncryptScope scope) {
    _scopes[PathUtils.normalize(rootRelPath)] = scope;
    notifyListeners();
  }

  void setAllScopes(ZipEncryptScope scope) {
    for (final root in roots) {
      _scopes[root.relPath] = scope;
    }
    notifyListeners();
  }

  /// 星标切换：标记目录即其下全部视为高频。
  void toggleHighFrequency(String relPath) {
    final path = PathUtils.normalize(relPath);
    if (_highFreq.contains(path)) {
      _highFreq.remove(path);
    } else {
      // 若已标记了某个祖先，去掉祖先改标自身，避免重复包含。
      _highFreq.removeWhere((marked) => PathUtils.isWithin(path, marked));
      _highFreq.add(path);
    }
    notifyListeners();
  }

  void removeHighFrequency(String relPath) {
    _highFreq.remove(PathUtils.normalize(relPath));
    notifyListeners();
  }

  void setPassword(PasswordSpec? value) {
    _password = value;
    notifyListeners();
  }

  void setTaskExcludes(ExcludeRuleSet value) {
    if (identical(value, _exclude)) return;
    _exclude = value;
    // 排除规则变化会改变可选集合，重建树并保留原有勾选。
    final keep = _tree.selectedFiles;
    _tree = _buildTree();
    _tree.clearSelection();
    for (final path in keep) {
      if (_entries.containsKey(path) && !_tree.isExcluded(path)) {
        _tree.setSelected(path, true);
      }
    }
    notifyListeners();
  }

  /// 生成可直接保存的配置。
  CompressConfig build() {
    final selections = <RootSelection>[];
    for (final root in roots) {
      final state = _tree.stateOf(root.relPath);
      selections.add(
        RootSelection(
          relPath: root.relPath,
          selected: state != SelectionState.none,
          encrypt: scopeOf(root.relPath),
          includedChildren: state == SelectionState.all
              ? const <String>{}
              : _tree.includedChildrenFor(root.relPath),
        ),
      );
    }
    return CompressConfig(
      outputPath: _outputPath,
      roots: selections,
      highFreq: HighFreqSpec(paths: highFreqPaths, suffix: _hotSuffix),
      normalSuffix: _normalSuffix,
      encryptedSuffix: _encryptedSuffix,
      level: _level,
      password: _password,
      exclude: _exclude,
      directStore: _directStore,
    );
  }

  /// 保存前校验；返回本地化错误码列表，空表示通过。
  List<String> validate() {
    final errors = build().validate();
    if (selectedRootCount == 0) {
      errors.add('compress.roots.noneSelected');
    }
    return errors;
  }

  void setOutputPath(String value) {
    _outputPath = value;
    notifyListeners();
  }

  SelectionTree _buildTree() => SelectionTree.build(
    entries: _entries,
    excludes: ExcludeRuleEngine(global: globalExcludes, task: _exclude),
  );

  void _applyInitial(CompressConfig? initial) {
    if (initial == null) {
      for (final root in roots) {
        _scopes[root.relPath] = ZipEncryptScope.none;
      }
      return;
    }
    for (final selection in initial.roots) {
      final path = PathUtils.normalize(selection.relPath);
      _scopes[path] = selection.encrypt;
      if (!selection.selected) {
        _tree.setSelected(path, false);
        continue;
      }
      final children = selection.includedChildren;
      if (children.isEmpty) {
        _tree.setSelected(path, true);
        continue;
      }
      _tree.setSelected(path, false);
      for (final child in children) {
        _tree.setSelected(PathUtils.join(path, child), true);
      }
    }
    _highFreq.addAll(
      initial.highFreq.paths
          .map(PathUtils.normalize)
          .where((p) => p.isNotEmpty),
    );
  }

  static String _sanitizeSuffix(String value) =>
      value.replaceAll('/', '').replaceAll('\\', '');
}
