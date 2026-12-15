import 'path_utils.dart';

/// 排除规则集合，对应持久化 JSON `{ "dirs": [...], "files": [...] }`。
class ExcludeRuleSet {
  const ExcludeRuleSet({
    this.dirs = const <String>[],
    this.files = const <String>[],
  });

  final List<String> dirs;
  final List<String> files;

  bool get isEmpty => dirs.isEmpty && files.isEmpty;

  factory ExcludeRuleSet.fromJson(Map<String, dynamic> json) => ExcludeRuleSet(
    dirs: _stringList(json['dirs']),
    files: _stringList(json['files']),
  );

  Map<String, dynamic> toJson() => {
    'dirs': List<String>.of(dirs),
    'files': List<String>.of(files),
  };

  static List<String> _stringList(Object? value) => value is List
      ? List<String>.unmodifiable(value.whereType<String>())
      : const <String>[];
}

class ExcludeRuleCodec {
  const ExcludeRuleCodec._();

  static const schemaVersion = 1;

  /// 字面路径规则前缀：`literal:Docs/报告{2024,2025}`。
  ///
  /// 普通规则里的 `*`、`?`、`{a,b}` 是通配符；从树行生成的相对路径如果本身
  /// 带这些字符，原样写成规则会被当成通配模式，排错范围。加这个前缀后引擎
  /// 按整条相对路径原样精确匹配，不做通配展开。
  static const literalPrefix = 'literal:';

  /// 规则带字面前缀时取出后面的路径；否则返回 null。
  ///
  /// 只剩前缀（后面是空路径）时返回空串而不是 null：这样校验能按
  /// `rule.empty` 拒绝，而不是把 `literal:` 当成普通路径放行。
  static String? literalPathOf(String pattern) {
    final raw = pattern.trim();
    if (raw.length < literalPrefix.length) return null;
    if (raw.substring(0, literalPrefix.length).toLowerCase() != literalPrefix) {
      return null;
    }
    return raw.substring(literalPrefix.length);
  }

  /// 把一条相对路径写成规则：含通配元字符的路径加字面前缀，其余保持原样。
  static String ruleForPath(String relPath) {
    final normalized = PathUtils.normalize(relPath);
    final magic =
        normalized.contains('*') ||
        normalized.contains('?') ||
        normalized.contains('{');
    return magic ? '$literalPrefix$normalized' : normalized;
  }

  /// 规则是否指向同一条相对路径（忽略字目前缀与大小写，用于去重）。
  static bool ruleTargetsPath(String rule, String other) {
    final left = literalPathOf(rule) ?? rule;
    final right = literalPathOf(other) ?? other;
    return PathUtils.samePath(left, right);
  }

  static Map<String, dynamic> encode(ExcludeRuleSet rules) => {
    'schemaVersion': schemaVersion,
    ...rules.toJson(),
  };

  static ExcludeRuleSet decode(Map<String, dynamic> json) {
    final version = json['schemaVersion'];
    if (version is int && version > schemaVersion) {
      throw FormatException('Unsupported excludes schemaVersion: $version');
    }
    return ExcludeRuleSet.fromJson(json);
  }

  /// 形如 `/^IMG_\d+\.jpg$/` 的正则规则。
  static String? regexBodyOf(String pattern) {
    final raw = pattern.trim();
    if (raw.length > 2 && raw.startsWith('/') && raw.endsWith('/')) {
      return raw.substring(1, raw.length - 1);
    }
    return null;
  }

  /// 返回错误码，合法时返回 null。
  static String? validateRule(String rule) {
    final raw = rule.trim();
    if (raw.isEmpty) return 'rule.empty';

    final literal = literalPathOf(raw);
    if (literal != null) {
      final value = literal.trim();
      if (value.isEmpty) return 'rule.empty';
      if (RegExp(r'^[A-Za-z]:').hasMatch(value) || value.startsWith('\\')) {
        return 'rule.absolute';
      }
      final normalized = PathUtils.normalize(value);
      if (normalized.isEmpty) return 'rule.empty';
      if (PathUtils.segments(normalized).contains('..')) {
        return 'rule.traversal';
      }
      return null;
    }

    final regexBody = regexBodyOf(raw);
    if (regexBody != null) {
      try {
        RegExp(regexBody);
      } on FormatException {
        return 'rule.regex';
      }
      return null;
    }

    if (RegExp(r'^[A-Za-z]:').hasMatch(raw) || raw.startsWith('\\')) {
      return 'rule.absolute';
    }
    final normalized = PathUtils.normalize(raw);
    if (normalized.isEmpty) return 'rule.empty';
    if (PathUtils.segments(normalized).contains('..')) return 'rule.traversal';
    return null;
  }

  static List<String> validate(ExcludeRuleSet rules) {
    final errors = <String>[];
    for (final rule in rules.dirs) {
      final error = validateRule(rule);
      if (error != null) errors.add('dirs: $rule ($error)');
    }
    for (final rule in rules.files) {
      final error = validateRule(rule);
      if (error != null) errors.add('files: $rule ($error)');
    }
    return errors;
  }
}
