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
///
/// 例外是「仅压缩选中的文件夹」开关：打开后不再用树，改成一级子项（一级子
/// 文件夹 + 根目录散文件）的平铺勾选清单，只有勾上的才参与压缩/复制。清单
/// 是**固定白名单**：之后源目录里新出现的一级子项不会自动纳入。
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
       _exclude = initial?.exclude ?? const ExcludeRuleSet(),
       _onlySelected = initial?.onlySelected ?? false,
       _selectedItems = {
         for (final item in initial?.selectedItems ?? const <String>{})
           PathUtils.normalize(item),
       } {
    final password = initial?.password;
    if (password != null) {
      _passwordAsHash = true;
      _passwordText = password.hash;
      _passwordHint = password.hint ?? '';
    }
    _tree = _buildTree();
    _items = _buildItems();
    _applyInitial(initial);
  }

  final String sourcePath;
  final Map<String, FsEntry> _entries;

  /// 全局排除规则：树上右键「排除此文件夹/文件（全局）」后要立刻生效，
  /// 所以不是 final——加完规则由 [applyGlobalExcludes] 换掉再重建树。
  ExcludeRuleSet? globalExcludes;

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

  /// 「仅压缩选中的文件夹」开关与勾选清单（一级相对路径）。
  bool _onlySelected;
  final Set<String> _selectedItems;

  /// 一级子项清单（目录在前、文件在后），排除规则命中的置灰。
  late List<SelectionNode> _items;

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

  /// 加密压缩包后缀（有密码提示时默认 `_<提示>`，否则 `_【加密】`）。
  String get encryptedSuffix => _encryptedSuffix;

  /// 一级子文件夹（压缩单元），按名称排序。
  List<SelectionNode> get roots =>
      _tree.topLevel.where((node) => node.isDirectory).toList();

  /// 勾选模式下要展示的平铺清单：所有一级子文件夹 + 根目录下的散文件。
  ///
  /// 直接读扫描结果而不是树，是因为树只为「有文件」的目录建节点——空目录
  /// 在树里根本不存在，而用户眼里它就是该出现在清单里的一个文件夹。
  List<SelectionNode> get selectionItems => _items;

  bool get onlySelected => _onlySelected;

  /// 已勾选的一级子项（按名称排序，供界面/测试断言）。
  List<String> get selectedItems => _selectedItems.toList()..sort();

  int get selectedItemCount => _selectedItems.length;

  /// 勾选项里至少有一条没被排除规则挡住——有它才算「有活可干」。
  bool get _pickedParticipates => _items.any(
    (item) => item.selectable && _selectedItems.contains(item.relPath),
  );

  bool isItemSelected(String relPath) =>
      _selectedItems.contains(PathUtils.normalize(relPath));

  /// 一级子文件夹数（含空目录：它们不在树里，但确实是用户要压的文件夹）。
  int get rootCount => _items.where((item) => item.isDirectory).length;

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

  /// 这次要不要口令：只看真正参与压缩的一级文件夹。
  ///
  /// 勾选模式下要按清单取而不是按树取——空文件夹不在树里，却同样可以设
  /// 加密范围，按树算会把它的口令要求漏掉。
  bool get needsPassword {
    if (_onlySelected) {
      return _items.any(
        (item) =>
            item.isDirectory &&
            _selectedItems.contains(item.relPath) &&
            scopeOf(item.relPath) != ZipEncryptScope.none,
      );
    }
    return roots.any((root) => scopeOf(root.relPath) != ZipEncryptScope.none);
  }

  /// 开关切换。关掉时保留勾选清单：用户再打开还是上次那批，不用重勾一遍。
  void setOnlySelected(bool value) {
    if (_onlySelected == value) return;
    _onlySelected = value;
    notifyListeners();
  }

  /// 勾选/取消某个一级子项。排除规则命中的项不可勾选。
  void toggleItem(String relPath) {
    final path = PathUtils.normalize(relPath);
    if (path.isEmpty || path.contains('/')) return;
    SelectionNode? item;
    for (final candidate in _items) {
      if (candidate.relPath == path) {
        item = candidate;
        break;
      }
    }
    if (item == null || !item.selectable) return;
    if (!_selectedItems.remove(path)) _selectedItems.add(path);
    notifyListeners();
  }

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
    // 用户没动过后缀时，让它跟着提示在「_<提示>/_【加密】」之间切换。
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

  /// 树上右键加的全局规则已经落盘：换成这一份再重建树。
  ///
  /// 不重建的话，刚排除的文件夹/文件要等下一次扫描才置灰，用户会以为没生效。
  void applyGlobalExcludes(ExcludeRuleSet rules) {
    globalExcludes = rules;
    _tree = _buildTree();
    _items = _buildItems();
    notifyListeners();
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
    // 规则变了，树要重建：被排除的节点会重新置灰。清单同理，但已勾选项
    // 不从这里删——规则是可撤的，勾选意图该留着，真正生效与否交给规划器。
    _tree = _buildTree();
    _items = _buildItems();
    notifyListeners();
  }

  /// 生成可直接存进任务的压缩配置。
  ///
  /// 勾选模式下以**一级子项清单**为准生成 roots（含空文件夹）：树只为「有文件」
  /// 的目录建节点，空目录在树里不存在，按树生成就永远压不出空文件夹的包，
  /// 它的加密范围也会一起丢。
  ///
  /// 没勾的文件夹同样保留、只把 `selected` 置 false：执行器据此跳过压缩，同时
  /// 还能认出「属于它的旧包不该因为移出范围而被清掉」。若干脆不写进配置，
  /// 执行器就分不清「用户主动移出」和「文件夹被删了」，表现是「预览说不动、
  /// 跑完包没了」。
  /// 拆成两个方法而不是写在 collection-if 里：Dart 的 `else` 会就近绑定到
  /// 内层的 `if (item.isDirectory)`，一不小心就让两条分支都执行。
  List<RootSelection> _selectionRoots() => [
    for (final item in _items)
      if (item.isDirectory)
        RootSelection(
          relPath: item.relPath,
          selected: _selectedItems.contains(item.relPath),
          encrypt: scopeOf(item.relPath),
        ),
  ];

  List<RootSelection> _treeRoots() => [
    for (final root in roots)
      RootSelection(
        relPath: root.relPath,
        selected: true,
        encrypt: scopeOf(root.relPath),
      ),
  ];

  CompressConfig build() => CompressConfig(
    outputPath: _outputPath,
    roots: _onlySelected ? _selectionRoots() : _treeRoots(),
    highFreq: HighFreqSpec(paths: highFreqPaths, suffix: _hotSuffix.trim()),
    normalSuffix: _normalSuffix,
    encryptedSuffix: _encryptedSuffix.trim(),
    level: _level,
    password: _password,
    exclude: _exclude,
    directStore: _directStore,
    onlySelected: _onlySelected,
    selectedItems: Set<String>.of(_selectedItems),
  );

  /// 保存前校验；返回错误码列表，空表示通过。
  List<String> validate() {
    final errors = <String>[];
    if (sourcePath.trim().isEmpty) errors.add('task.local.empty');
    if (_outputPath.trim().isEmpty) errors.add('compress.outputPath.empty');
    if (_onlySelected) {
      // 只勾根目录散文件是合法配置：它们不压缩，但会复制到保存文件夹。
      if (_selectedItems.isEmpty) {
        errors.add('compress.selection.empty');
      } else if (!_pickedParticipates) {
        // 勾了，但每一条都被排除规则挡住：跑起来会「成功但什么都没做」。
        errors.add('compress.selection.excluded');
      }
    } else if (roots.isEmpty) {
      errors.add('compress.roots.empty');
    }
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

  /// 一级子项清单：目录在前、文件在后，各自按名称排序。
  ///
  /// 只认一级相对路径（不含 `/`）：更深的层级归各自的一级文件夹管，列出来
  /// 反而会让用户以为能单独挑某一层。
  List<SelectionNode> _buildItems() {
    final engine = ExcludeRuleEngine(global: globalExcludes, task: _exclude);
    final dirs = <SelectionNode>[];
    final files = <SelectionNode>[];
    for (final entry in _entries.values) {
      final path = PathUtils.normalize(entry.path);
      if (path.isEmpty || path.contains('/')) continue;
      final decision = engine.evaluate(path, isDir: entry.isDirectory);
      final node = SelectionNode(
        relPath: path,
        name: path,
        isDirectory: entry.isDirectory,
        excludedReason: decision.excluded
            ? decision.reason?.name ?? 'excluded'
            : null,
      );
      (entry.isDirectory ? dirs : files).add(node);
    }
    dirs.sort((a, b) => a.name.compareTo(b.name));
    files.sort((a, b) => a.name.compareTo(b.name));
    return [...dirs, ...files];
  }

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
    // 源目录里已经不存在的勾选项留着只会在界面上变成一条勾不上的幽灵项；
    // 被排除规则命中的项仍在清单里（只是置灰），勾选意图保留。
    if (initial.onlySelected) {
      final known = {for (final item in _items) item.relPath};
      _selectedItems.removeWhere((item) => !known.contains(item));
    }
  }
}
