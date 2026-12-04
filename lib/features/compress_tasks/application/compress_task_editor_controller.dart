import 'package:flutter/foundation.dart';

import '../../../domain/models/compress_config.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/selection_tree.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/rules/rule_codec.dart';
import '../../../domain/security/zip_password.dart';

/// 「新建/编辑压缩任务」页的状态与规则。
///
/// 与老的「压缩设置」最大的不同：文件树不再有勾选框——所有文件默认参与压缩，
/// 想少压点东西只能靠排除规则。因此树在这里只有三个可交互点：
/// 一级子文件夹的加密范围、任意节点的「高频」星标、以及规则的增删改。
class CompressTaskEditorController extends ChangeNotifier {
  CompressTaskEditorController({
    required this.sourcePath,
    required Map<String, FsEntry> entries,
    CompressConfig? initial,
    this.globalExcludes,
    ChecksumPolicy? checksum,
  }) : _entries = Map.unmodifiable(entries),
       _outputPath = initial?.outputPath ?? '',
       _checksum = checksum ?? ChecksumPolicy.size,
       _level = initial?.level ?? CompressionLevel.normal,
       _normalSuffix = initial?.normalSuffix ?? '',
       _hotSuffix = initial?.highFreq.suffix ?? defaultHighFreqSuffix,
       _encryptedSuffix =
           initial?.encryptedSuffix ??
           defaultEncryptedSuffixFor(initial?.password?.hint),
       _directStore = initial?.directStore ?? true,
       _password = initial?.password,
       _exclude = initial?.exclude ?? const ExcludeRuleSet() {
    final password = initial?.password;
    if (password != null) {
      _passwordAsHash = true;
      _passwordText = password.hash;
      _passwordHint = password.hint ?? '';
    }
    _tree = _buildTree();
    _applyInitial(initial);
  }

  final String sourcePath;
  final Map<String, FsEntry> _entries;
  final ExcludeRuleSet? globalExcludes;

  late SelectionTree _tree;
  String _outputPath;
  ChecksumPolicy _checksum;
  final CompressionLevel _level;
  final String _normalSuffix;
  String _hotSuffix;
  String _encryptedSuffix;
  final bool _directStore;
  PasswordSpec? _password;
  ExcludeRuleSet _exclude;

  String _passwordText = '';
  String _passwordHint = '';
  bool _passwordAsHash = false;

  final Map<String, ZipEncryptScope> _scopes = {};
  final Set<String> _highFreq = {};

  SelectionTree get tree => _tree;

  String get outputPath => _outputPath;

  ChecksumPolicy get checksum => _checksum;

  ExcludeRuleSet get exclude => _exclude;

  PasswordSpec? get password => _password;

  String get passwordText => _passwordText;

  String get passwordHint => _passwordHint;

  bool get passwordAsHash => _passwordAsHash;

  /// 高频文件压缩包后缀（默认 `_Data`）。
  String get highFreqSuffix => _hotSuffix;

  /// 加密压缩包后缀（有密码提示时默认 `_【密码提示】`，否则 `_【加密】`）。
  String get encryptedSuffix => _encryptedSuffix;

  /// 一级子文件夹（压缩单元），按名称排序。
  List<SelectionNode> get roots =>
      _tree.topLevel.where((node) => node.isDirectory).toList();

  int get rootCount => roots.length;

  /// 参与压缩的文件数（已剔除排除项）。
  int get fileCount => _tree.selectableFileCount;

  int get excludedCount => _tree.excludedCount;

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

  /// 一级子文件夹里有没有被标成高频的内容——有才显示「高频」标签。
  bool rootHasHighFrequency(String rootRelPath) {
    final root = PathUtils.normalize(rootRelPath);
    for (final path in _highFreq) {
      if (path == root || PathUtils.isWithin(path, root)) return true;
    }
    return false;
  }

  bool get needsPassword =>
      roots.any((root) => scopeOf(root.relPath) != ZipEncryptScope.none);

  void setChecksum(ChecksumPolicy value) {
    if (_checksum == value) return;
    _checksum = value;
    notifyListeners();
  }

  void setOutputPath(String value) {
    _outputPath = value;
    notifyListeners();
  }

  void setScope(String rootRelPath, ZipEncryptScope scope) {
    _scopes[PathUtils.normalize(rootRelPath)] = scope;
    notifyListeners();
  }

  /// 星标切换：标记目录即其下全部视为高频。
  void toggleHighFrequency(String relPath) {
    final path = PathUtils.normalize(relPath);
    if (_highFreq.contains(path)) {
      _highFreq.remove(path);
    } else {
      // 已标了祖先时改标自身会重复包含，先把祖先去掉。
      _highFreq.removeWhere((marked) => PathUtils.isWithin(path, marked));
      _highFreq.add(path);
    }
    notifyListeners();
  }

  void setPasswordText(String value) {
    _passwordText = value;
    _syncPassword();
  }

  void setPasswordHint(String value) {
    final previousAuto = defaultEncryptedSuffixFor(_passwordHint);
    _passwordHint = value;
    // 用户没动过后缀时，让它跟着提示在「_【密码提示】/_【加密】」之间切换。
    if (_encryptedSuffix.trim().isEmpty || _encryptedSuffix == previousAuto) {
      _encryptedSuffix = defaultEncryptedSuffixFor(value);
    }
    _syncPassword();
  }

  void setHighFreqSuffix(String value) {
    if (_hotSuffix == value) return;
    _hotSuffix = value;
    notifyListeners();
  }

  void setEncryptedSuffix(String value) {
    if (_encryptedSuffix == value) return;
    _encryptedSuffix = value;
    notifyListeners();
  }

  void _syncPassword() {
    final text = _passwordText.trim();
    final hint = _passwordHint.trim().isEmpty ? null : _passwordHint.trim();
    if (text.isEmpty) {
      _password = null;
    } else {
      _password = _passwordAsHash
          ? PasswordSpec.sha256(hash: text.toLowerCase(), hint: hint)
          : ZipPasswordService().create(_passwordText, hint: hint);
    }
    notifyListeners();
  }

  void addExcludeRule({required bool dirs, required String rule}) {
    final value = rule.trim();
    if (value.isEmpty) return;
    _applyExclude(
      dirs ? [..._exclude.dirs, value] : _exclude.dirs,
      dirs ? _exclude.files : [..._exclude.files, value],
    );
  }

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

  void _applyExclude(List<String> dirs, List<String> files) {
    _exclude = ExcludeRuleSet(dirs: dirs, files: files);
    // 规则变了，树要重建：被排除的节点会重新置灰。
    _tree = _buildTree();
    notifyListeners();
  }

  /// 生成可直接存进任务的压缩配置。
  CompressConfig build() => CompressConfig(
    outputPath: _outputPath,
    roots: [
      for (final root in roots)
        RootSelection(
          relPath: root.relPath,
          selected: true,
          encrypt: scopeOf(root.relPath),
        ),
    ],
    highFreq: HighFreqSpec(paths: highFreqPaths, suffix: _hotSuffix.trim()),
    normalSuffix: _normalSuffix,
    encryptedSuffix: _encryptedSuffix.trim(),
    level: _level,
    password: _password,
    exclude: _exclude,
    directStore: _directStore,
  );

  /// 保存前校验；返回错误码列表，空表示通过。
  List<String> validate() {
    final errors = <String>[];
    if (sourcePath.trim().isEmpty) errors.add('task.local.empty');
    if (_outputPath.trim().isEmpty) errors.add('compress.outputPath.empty');
    if (roots.isEmpty) errors.add('compress.roots.empty');
    errors.addAll(ExcludeRuleCodec.validate(_exclude));
    if (needsPassword && (_password == null || !_password!.isValid)) {
      errors.add('compress.password.missing');
    }
    final text = _passwordText.trim();
    if (_passwordAsHash && text.isNotEmpty && !_isSha256Hex(text)) {
      errors.add('compress.password.invalidHash');
    }
    final overlap = _outputOverlapsSource();
    if (overlap) errors.add('task.compress.outputOverlapsLocal');
    return errors;
  }

  bool _outputOverlapsSource() {
    final output = _outputPath.trim();
    final source = sourcePath.trim();
    if (output.isEmpty || source.isEmpty) return false;
    return PathUtils.samePath(output, source) ||
        PathUtils.isWithin(output, source) ||
        PathUtils.isWithin(source, output);
  }

  static bool _isSha256Hex(String value) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value);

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
      _scopes[PathUtils.normalize(selection.relPath)] = selection.encrypt;
    }
    _highFreq.addAll(
      initial.highFreq.paths
          .map(PathUtils.normalize)
          .where((path) => path.isNotEmpty),
    );
  }
}
