import 'path_utils.dart';
import 'rule_codec.dart';

enum ExclusionReason { globalDir, globalFile, taskDir, taskFile }

class ExcludeDecision {
  const ExcludeDecision.include()
    : excluded = false,
      reason = null,
      matchedRule = null;

  const ExcludeDecision.exclude(ExclusionReason this.reason, this.matchedRule)
    : excluded = true;

  final bool excluded;
  final ExclusionReason? reason;
  final String? matchedRule;
}

/// 排除规则引擎：全局规则优先于任务级规则；目录命中即剪枝整棵子树。
///
/// 路径按大小写不敏感比较；正则规则保持用户语义（可用 `(?i)` 显式忽略大小写）。
/// 规则集中存在正则时 [canPruneDirectories] 为 false，调用方需逐文件匹配。
class ExcludeRuleEngine {
  ExcludeRuleEngine({
    ExcludeRuleSet? global,
    ExcludeRuleSet? task,
    List<String> builtinDirs = const <String>[],
  }) : _groups = [
         if (builtinDirs.isNotEmpty)
           _RuleGroup(
             ExcludeRuleSet(dirs: builtinDirs),
             ExclusionReason.globalDir,
             ExclusionReason.globalFile,
           ),
         if (global != null && !global.isEmpty)
           _RuleGroup(
             global,
             ExclusionReason.globalDir,
             ExclusionReason.globalFile,
           ),
         if (task != null && !task.isEmpty)
           _RuleGroup(task, ExclusionReason.taskDir, ExclusionReason.taskFile),
       ];

  ExcludeRuleEngine._groups(this._groups);

  final List<_RuleGroup> _groups;

  /// 在现有规则之上再叠一条**恒排除**的目录规则（内置目录用，比如同步垃圾箱）。
  ///
  /// 与用户规则分开传，是因为它不可关闭：`.Delete` 一旦被同步逻辑看见，
  /// 就会被判成「目标端多余」再删一遍，删进它自己里面。
  ExcludeRuleEngine withBuiltinDir(String dir) {
    final pattern = dir.trim();
    if (pattern.isEmpty) return this;
    return ExcludeRuleEngine._groups([
      _RuleGroup(
        ExcludeRuleSet(dirs: [pattern]),
        ExclusionReason.globalDir,
        ExclusionReason.globalFile,
      ),
      ..._groups,
    ]);
  }

  bool get hasRegexRules => _groups.any((group) => group.hasRegex);

  bool get canPruneDirectories => !hasRegexRules;

  ExcludeDecision evaluate(String relPath, {required bool isDir}) {
    final normalized = PathUtils.normalize(relPath);
    if (normalized.isEmpty) return const ExcludeDecision.include();
    final segments = normalized.split('/');
    if (segments.contains('..')) return const ExcludeDecision.include();

    final lower = normalized.toLowerCase();
    final dirCandidates = <String>[];
    final lowerCandidates = <String>[];
    final limit = isDir ? segments.length : segments.length - 1;
    for (var i = 1; i <= limit; i++) {
      final original = segments.take(i).join('/');
      dirCandidates.add(original);
      lowerCandidates.add(original.toLowerCase());
    }

    for (final group in _groups) {
      for (var i = 0; i < dirCandidates.length; i++) {
        final rule = group.matchDir(dirCandidates[i], lowerCandidates[i]);
        if (rule != null) {
          return ExcludeDecision.exclude(group.dirReason, rule.pattern);
        }
      }
      if (!isDir) {
        final rule = group.matchFile(normalized, lower);
        if (rule != null) {
          return ExcludeDecision.exclude(group.fileReason, rule.pattern);
        }
      }
    }
    return const ExcludeDecision.include();
  }
}

class _RuleGroup {
  _RuleGroup(ExcludeRuleSet rules, this.dirReason, this.fileReason)
    : _dirRules = [for (final rule in rules.dirs) _CompiledRule.compile(rule)],
      _fileRules = [
        for (final rule in rules.files) _CompiledRule.compile(rule),
      ];

  final ExclusionReason dirReason;
  final ExclusionReason fileReason;
  final List<_CompiledRule> _dirRules;
  final List<_CompiledRule> _fileRules;

  bool get hasRegex =>
      _dirRules.any((rule) => rule.hasRegex) ||
      _fileRules.any((rule) => rule.hasRegex);

  _CompiledRule? matchDir(String originalPath, String lowerPath) {
    for (final rule in _dirRules) {
      if (rule.matches(originalPath, lowerPath)) return rule;
    }
    return null;
  }

  _CompiledRule? matchFile(String originalPath, String lowerPath) {
    for (final rule in _fileRules) {
      if (rule.matches(originalPath, lowerPath)) return rule;
    }
    return null;
  }
}

class _CompiledRule {
  _CompiledRule(this.pattern, this.hasRegex, this._matcher);

  final String pattern;
  final bool hasRegex;
  final bool Function(String originalPath, String lowerPath) _matcher;

  bool matches(String originalPath, String lowerPath) =>
      _matcher(originalPath, lowerPath);

  static _CompiledRule compile(String raw) {
    final error = ExcludeRuleCodec.validateRule(raw);
    if (error != null) {
      throw ArgumentError.value(raw, 'rule', error);
    }

    final literal = ExcludeRuleCodec.literalPathOf(raw);
    if (literal != null) {
      // 字面路径规则：整条相对路径原样精确匹配（忽略大小写），通配符不当语法。
      final exact = _pathPattern(literal);
      return _CompiledRule(raw, false, (_, lower) => lower == exact);
    }

    final regexBody = ExcludeRuleCodec.regexBodyOf(raw);
    if (regexBody != null) {
      final RegExp regex;
      try {
        regex = RegExp(regexBody);
      } on FormatException catch (exception) {
        throw ArgumentError.value(
          raw,
          'rule',
          'rule.regex: ${exception.message}',
        );
      }
      return _CompiledRule(
        raw,
        true,
        (original, _) => regex.hasMatch(original),
      );
    }

    final pattern = _pathPattern(raw);
    final matchBasename = !pattern.contains('/');
    final regex = _globToRegExp(pattern);
    return _CompiledRule(
      raw,
      false,
      (_, lower) => regex.hasMatch(matchBasename ? _basename(lower) : lower),
    );
  }

  static String _pathPattern(String raw) {
    var pattern = raw.replaceAll('\\', '/');
    pattern = pattern.replaceFirst(RegExp(r'^/+'), '');
    pattern = pattern.replaceAll(RegExp(r'/+'), '/');
    pattern = pattern.replaceFirst(RegExp(r'/+$'), '');
    return pattern.toLowerCase();
  }

  static String _basename(String path) {
    final index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }

  static RegExp _globToRegExp(String glob) {
    final buffer = StringBuffer('^');
    var i = 0;
    while (i < glob.length) {
      final char = glob[i];
      if (char == '*') {
        var end = i + 1;
        while (end < glob.length && glob[end] == '*') {
          end++;
        }
        if (end - i >= 2) {
          if (end < glob.length && glob[end] == '/') {
            buffer.write('(?:.*/)?');
            i = end + 1;
          } else {
            buffer.write('.*');
            i = end;
          }
        } else {
          buffer.write('[^/]*');
          i = end;
        }
        continue;
      }
      if (char == '?') {
        buffer.write('[^/]');
        i++;
        continue;
      }
      if (char == '{') {
        final close = glob.indexOf('}', i + 1);
        if (close > i) {
          final options = glob
              .substring(i + 1, close)
              .split(',')
              .map(RegExp.escape)
              .join('|');
          buffer.write('(?:$options)');
          i = close + 1;
          continue;
        }
      }
      buffer.write(RegExp.escape(char));
      i++;
    }
    buffer.write(r'$');
    return RegExp(buffer.toString());
  }
}
