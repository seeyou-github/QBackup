import 'package:flutter/foundation.dart';

import '../../../domain/models/compress_config.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/planning/selection_tree.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/rules/rule_codec.dart';
import '../../../domain/security/zip_password.dart';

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
    // 已有摘要的任务（编辑场景）直接显示并允许修改 sha-256；新建任务则输入明文。
    final password = initial?.password;
    if (password != null) {
      _passwordAsHash = true;
      _passwordText = password.hash;
      _passwordHint = password.hint ?? '';
    }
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

  /// 密码输入框的原文；[passwordAsHash] 决定它是明文还是 sha-256。
  String _passwordText = '';
  String _passwordHint = '';
  bool _passwordAsHash = false;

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

  /// 界面上「密码」输入框里的原文。
  ///
  /// [passwordAsHash] 为真时它是用户直接编辑的 sha-256（编辑已有密码的任务），
  /// 否则是新建任务时输入的明文口令——明文只在这里过一遍摘要，不会被保存。
  String get passwordText => _passwordText;

  String get passwordHint => _passwordHint;

  /// 是否把输入框里的内容当作 sha-256 摘要（而非明文）。
  bool get passwordAsHash => _passwordAsHash;

  void setPasswordText(String value) {
    _passwordText = value;
    _syncPassword();
  }

  void setPasswordHint(String value) {
    _passwordHint = value;
    _syncPassword();
  }

  void _syncPassword() {
    final text = _passwordText.trim();
    if (text.isEmpty) {
      _password = null;
    } else {
      _password = _passwordAsHash
          ? PasswordSpec.sha256(
              hash: text.toLowerCase(),
              hint: _passwordHint.trim().isEmpty ? null : _passwordHint.trim(),
            )
          : ZipPasswordService().create(
              _passwordText,
              hint: _passwordHint.trim().isEmpty ? null : _passwordHint.trim(),
            );
    }
    notifyListeners();
  }

  /// 任务级排除：新增一条规则。
  void addExcludeRule({required bool dirs, required String rule}) {
    final value = rule.trim();
    if (value.isEmpty) return;
    _applyExclude(
      dirs ? [..._exclude.dirs, value] : _exclude.dirs,
      dirs ? _exclude.files : [..._exclude.files, value],
    );
  }

  /// 任务级排除：改写第 [index] 条规则（`rule` 为空表示删除）。
  void updateExcludeRule({
    required bool dirs,
    required int index,
    required String rule,
  }) {
    final list = [...(dirs ? _exclude.dirs : _exclude.files)];
    if (index < 0 || index >= list.length) return;
    final value = rule.trim();
    if (value.isEmpty) {
      list.removeAt(index);
    } else {
      list[index] = value;
    }
    _applyExclude(dirs ? list : _exclude.dirs, dirs ? _exclude.files : list);
  }

  void removeExcludeRule({required bool dirs, required int index}) =>
      updateExcludeRule(dirs: dirs, index: index, rule: '');

  void _applyExclude(List<String> dirs, List<String> files) {
    setTaskExcludes(ExcludeRuleSet(dirs: dirs, files: files));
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
    // 直接编辑摘要的场景：写错长度/字符集会让运行期永远校验不过，提前拦下。
    final text = _passwordText.trim();
    if (_passwordAsHash && text.isNotEmpty && !_isSha256Hex(text)) {
      errors.add('compress.password.invalidHash');
    }
    return errors;
  }

  static bool _isSha256Hex(String value) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value);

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
