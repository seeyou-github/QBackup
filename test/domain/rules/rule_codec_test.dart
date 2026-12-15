import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

void main() {
  group('ExcludeRuleSet/Codec', () {
    test('encode adds schemaVersion and keeps rules', () {
      const rules = ExcludeRuleSet(
        dirs: ['a/b', '*/cache'],
        files: ['*.log', r'/^IMG_\d+\.jpg$/'],
      );
      final json = ExcludeRuleCodec.encode(rules);
      expect(json['schemaVersion'], ExcludeRuleCodec.schemaVersion);
      expect(json['dirs'], ['a/b', '*/cache']);
      expect(json['files'], ['*.log', r'/^IMG_\d+\.jpg$/']);
    });

    test('decode round-trips and tolerates missing lists', () {
      const rules = ExcludeRuleSet(dirs: ['x'], files: ['*.tmp']);
      final decoded = ExcludeRuleCodec.decode(ExcludeRuleCodec.encode(rules));
      expect(decoded.toJson(), rules.toJson());

      final empty = ExcludeRuleCodec.decode(const {});
      expect(empty.isEmpty, isTrue);
    });

    test('decode rejects newer schema', () {
      expect(
        () => ExcludeRuleCodec.decode(const {'schemaVersion': 2}),
        throwsFormatException,
      );
    });

    test('ruleForPath：含通配元字符的路径加字面前缀', () {
      expect(ExcludeRuleCodec.ruleForPath('Docs/Hot'), 'Docs/Hot');
      expect(
        ExcludeRuleCodec.ruleForPath(r'Docs\报告{2024,2025}'),
        r'literal:Docs/报告{2024,2025}',
      );
      expect(
        ExcludeRuleCodec.literalPathOf(r'literal:Docs/报告{2024,2025}'),
        r'Docs/报告{2024,2025}',
      );
      expect(ExcludeRuleCodec.literalPathOf('Docs/Hot'), isNull);
      expect(
        ExcludeRuleCodec.ruleTargetsPath(
          r'literal:Docs/报告{2024,2025}',
          r'Docs/报告{2024,2025}',
        ),
        isTrue,
      );
      expect(
        ExcludeRuleCodec.validateRule(r'literal:Docs/报告{2024,2025}'),
        isNull,
      );
      expect(ExcludeRuleCodec.validateRule('literal:../x'), 'rule.traversal');
      expect(ExcludeRuleCodec.validateRule('literal:'), 'rule.empty');
    });

    test('validateRule classifies rule errors', () {
      expect(ExcludeRuleCodec.validateRule(''), 'rule.empty');
      expect(ExcludeRuleCodec.validateRule(r'C:\abs'), 'rule.absolute');
      expect(ExcludeRuleCodec.validateRule('a/../b'), 'rule.traversal');
      expect(ExcludeRuleCodec.validateRule('/[/'), 'rule.regex');
      expect(ExcludeRuleCodec.validateRule('a/b'), isNull);
      expect(ExcludeRuleCodec.validateRule('/a/b'), isNull);
      expect(ExcludeRuleCodec.validateRule(r'/^IMG_\d+\.jpg$/'), isNull);
    });

    test('validate reports every invalid rule', () {
      const rules = ExcludeRuleSet(dirs: ['', 'ok'], files: ['/[/']);
      final errors = ExcludeRuleCodec.validate(rules);
      expect(errors, hasLength(2));
      expect(errors[0], contains('rule.empty'));
      expect(errors[1], contains('rule.regex'));
    });

    test('regexBodyOf recognizes slash-delimited rules', () {
      expect(ExcludeRuleCodec.regexBodyOf(r'/^a+$/'), r'^a+$');
      expect(ExcludeRuleCodec.regexBodyOf('/a/b'), isNull);
      expect(ExcludeRuleCodec.regexBodyOf('//'), isNull);
    });
  });
}
