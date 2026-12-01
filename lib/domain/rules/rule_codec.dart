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
