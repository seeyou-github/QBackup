import '../rules/path_utils.dart';
import '../rules/rule_codec.dart';

/// 新建压缩任务时产物的默认后缀。
///
/// 只作为「编辑器默认值」：已有任务继续用配置里存的后缀，避免改名后
/// 旧压缩包被判成「过期产物」全部重压。
const defaultHighFreqSuffix = '_Data';
const defaultEncryptedSuffix = '_【加密】';

/// 加密后缀跟着密码提示走：填了提示就用「_【<提示内容>】」（如提示 `123` →
/// `_【123】`），没填才退回「_【加密】」。
///
/// 提示本来就是给用户认包的线索，直接落在文件名上比一句固定的「密码提示」有用；
/// 外面那层「_【】」是包名和后缀之间的固定分隔，一眼能看出这是加密包。
String defaultEncryptedSuffixFor(String? hint) {
  // 提示是自由文本，可能带路径分隔符或方括号：前者会让配置校验失败，后者会把
  // 外面那层「_【】」套成两层。自动填进去的值必须先是合法后缀。
  final text = (hint ?? '')
      .trim()
      .replaceAll(RegExp(r'[\\/]+'), '-')
      .replaceAll(RegExp(r'[【】]'), '');
  return text.isEmpty ? defaultEncryptedSuffix : '_【$text】';
}

enum ZipEncryptScope { none, normal, highFreq, all }

enum CompressionLevel { store, fast, normal, max }

class RootSelection {
  const RootSelection({
    required this.relPath,
    this.selected = true,
    this.encrypt = ZipEncryptScope.none,
    this.includedChildren = const <String>{},
  });

  final String relPath;
  final bool selected;
  final ZipEncryptScope encrypt;

  /// 空表示全部；否则为相对该根的白名单。
  final Set<String> includedChildren;

  factory RootSelection.fromJson(Map<String, dynamic> json) => RootSelection(
    relPath: json['relPath'] as String? ?? '',
    selected: json['selected'] as bool? ?? true,
    encrypt: _enumByName(
      ZipEncryptScope.values,
      json['encrypt'] as String?,
      ZipEncryptScope.none,
    ),
    includedChildren:
        (json['includedChildren'] as List?)?.whereType<String>().toSet() ??
        const <String>{},
  );

  Map<String, dynamic> toJson() => {
    'relPath': relPath,
    'selected': selected,
    'encrypt': encrypt.name,
    'includedChildren': includedChildren.toList()..sort(),
  };
}

class HighFreqSpec {
  const HighFreqSpec({this.paths = const <String>[], this.suffix = '_hot'});

  final List<String> paths;
  final String suffix;

  factory HighFreqSpec.fromJson(Map<String, dynamic> json) => HighFreqSpec(
    paths: (json['paths'] as List?)?.whereType<String>().toList() ?? const [],
    suffix: json['suffix'] as String? ?? '_hot',
  );

  Map<String, dynamic> toJson() => {
    'paths': List<String>.of(paths),
    'suffix': suffix,
  };
}

/// 压缩口令摘要。
///
/// 新版只存口令的 SHA-256（`algo = sha256`，`hash` 为 64 位小写 hex，`salt` 留空），
/// 明文口令既不落盘也不缓存。旧配置可能是 `argon2id + salt`，[ZipPasswordService]
/// 仍按 `algo` 分流校验，不会让已存在的任务失效。
class PasswordSpec {
  const PasswordSpec({
    this.algo = 'sha256',
    this.m = 65536,
    this.t = 3,
    this.p = 1,
    this.salt = '',
    required this.hash,
    this.hint,
  });

  /// SHA-256 摘要：`hash` 就是口令的 hex 摘要。
  const PasswordSpec.sha256({required this.hash, this.hint})
    : algo = 'sha256',
      m = 65536,
      t = 3,
      p = 1,
      salt = '';

  final String algo;
  final int m;
  final int t;
  final int p;
  final String salt;
  final String hash;
  final String? hint;

  /// 只有 argon2id 才需要盐；sha256 摘要自带校验位。
  bool get isValid => hash.isNotEmpty && (algo == 'sha256' || salt.isNotEmpty);

  bool get isSha256 => algo == 'sha256';

  factory PasswordSpec.fromJson(Map<String, dynamic> json) => PasswordSpec(
    algo: json['algo'] as String? ?? 'sha256',
    m: json['m'] as int? ?? 65536,
    t: json['t'] as int? ?? 3,
    p: json['p'] as int? ?? 1,
    salt: json['salt'] as String? ?? '',
    hash: json['hash'] as String? ?? '',
    hint: json['hint'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'algo': algo,
    'm': m,
    't': t,
    'p': p,
    'salt': salt,
    'hash': hash,
    if (hint != null) 'hint': hint,
  };
}

class CompressConfig {
  const CompressConfig({
    required this.outputPath,
    required this.roots,
    this.highFreq = const HighFreqSpec(),
    this.normalSuffix = '',
    this.encryptedSuffix = '_enc',
    this.level = CompressionLevel.normal,
    this.password,
    this.exclude = const ExcludeRuleSet(),
    this.directStore = true,
    this.onlySelected = false,
    this.selectedItems = const <String>{},
  });

  final String outputPath;
  final List<RootSelection> roots;
  final HighFreqSpec highFreq;
  final String normalSuffix;
  final String encryptedSuffix;
  final CompressionLevel level;
  final PasswordSpec? password;
  final ExcludeRuleSet exclude;

  /// 已压缩类型（jpg/mp4/zip…）直存，不再 deflate（§6.7，可在设置中关闭）。
  final bool directStore;

  /// 「仅压缩选中的文件夹」：只处理 [selectedItems] 里列出的内容。
  ///
  /// 与 [RootSelection.includedChildren] 的区别是**作用范围**：白名单只认
  /// 一级子项（一级子文件夹或根目录下的散文件），一旦确定就固定下来——
  /// 之后源目录里新增的一级子文件夹/散文件不会被自动纳入，用户想压就得回
  /// 编辑器重新勾选。老配置没有这个字段，读出来是 false（全量处理）。
  final bool onlySelected;

  /// 勾选的一级子项：一级子文件夹名，或根目录下的散文件名（都不含 `/`）。
  ///
  /// 只有 [onlySelected] 为真时才有意义；关掉开关时保留这份清单，方便用户
  /// 再次打开时接着上次的选择，规划阶段不看它。
  final Set<String> selectedItems;

  /// 开关开着却一个都没勾：等于「什么都不压」，必须拦在保存前。
  bool get selectionEmpty => onlySelected && selectedItems.isEmpty;

  bool get hasEncryption => roots.any(
    (root) => root.selected && root.encrypt != ZipEncryptScope.none,
  );

  /// 产物命名：`<root><suffix><encSuffix>.zip`。
  String artifactName({
    required String rootName,
    bool highFrequency = false,
    bool encrypted = false,
  }) {
    final suffix = highFrequency ? highFreq.suffix : normalSuffix;
    final encSuffix = encrypted ? encryptedSuffix : '';
    return '$rootName$suffix$encSuffix.zip';
  }

  List<String> validate() {
    final errors = <String>[];
    if (outputPath.trim().isEmpty) errors.add('compress.outputPath.empty');
    // 勾选模式下「只选了根目录散文件」是合法配置：它们不压缩，但会复制到
    // 保存文件夹，一个包都没有不代表没有活可干。真正的空任务由
    // [selectionEmpty] 判，别按「没有可压缩的文件夹」拦。
    final pickedSomething = !onlySelected || selectedItems.isNotEmpty;
    if (roots.isEmpty && !pickedSomething) errors.add('compress.roots.empty');
    if (selectionEmpty) errors.add('compress.selection.empty');

    final seen = <String>{};
    for (final root in roots) {
      final error = PathUtils.validateRelative(root.relPath);
      if (error != null) {
        errors.add('compress.root.invalid: ${root.relPath} ($error)');
        continue;
      }
      if (!seen.add(PathUtils.lower(root.relPath))) {
        errors.add('compress.root.duplicate: ${root.relPath}');
      }
      if (root.relPath.contains('/')) {
        errors.add('compress.root.notFirstLevel: ${root.relPath}');
      }
    }

    // 勾选项只允许一级名字：带 `/` 的会绕开「只认一级」的规划口径，
    // 变成一条永远匹配不上的死规则。
    for (final item in selectedItems) {
      final value = PathUtils.normalize(item);
      if (value.isEmpty || value.contains('/') || value == '..') {
        errors.add('compress.selection.invalid: $item');
      }
    }

    for (final suffix in [normalSuffix, highFreq.suffix, encryptedSuffix]) {
      if (suffix.contains('/') || suffix.contains('\\')) {
        errors.add('compress.suffix.invalid: $suffix');
      }
    }

    final password = this.password;
    if (hasEncryption && (password == null || !password.isValid)) {
      errors.add('compress.password.missing');
    }
    errors.addAll(ExcludeRuleCodec.validate(exclude));
    return errors;
  }

  factory CompressConfig.fromJson(Map<String, dynamic> json) => CompressConfig(
    outputPath: json['outputPath'] as String? ?? '',
    roots: [
      for (final root in (json['roots'] as List? ?? const []))
        if (root is Map)
          RootSelection.fromJson(Map<String, dynamic>.from(root)),
    ],
    highFreq: HighFreqSpec.fromJson(_mapOf(json['highFreq'])),
    normalSuffix: json['normalSuffix'] as String? ?? '',
    encryptedSuffix: json['encryptedSuffix'] as String? ?? '_enc',
    level: _enumByName(
      CompressionLevel.values,
      json['level'] as String?,
      CompressionLevel.normal,
    ),
    password: json['password'] is Map
        ? PasswordSpec.fromJson(_mapOf(json['password']))
        : null,
    exclude: ExcludeRuleSet.fromJson(_mapOf(json['exclude'])),
    directStore: json['directStore'] as bool? ?? true,
    onlySelected: json['onlySelected'] as bool? ?? false,
    selectedItems:
        (json['selectedItems'] as List?)?.whereType<String>().toSet() ??
        const <String>{},
  );

  Map<String, dynamic> toJson() => {
    'outputPath': outputPath,
    'roots': roots.map((root) => root.toJson()).toList(),
    'highFreq': highFreq.toJson(),
    'normalSuffix': normalSuffix,
    'encryptedSuffix': encryptedSuffix,
    'level': level.name,
    if (password != null) 'password': password!.toJson(),
    'exclude': exclude.toJson(),
    'directStore': directStore,
    'onlySelected': onlySelected,
    'selectedItems': selectedItems.toList()..sort(),
  };
}

T _enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Unknown enum value: $name');
}

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};
