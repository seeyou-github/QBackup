import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/rules/exclude_rule_engine.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

void main() {
  group('ExcludeRuleEngine 目录规则', () {
    final engine = ExcludeRuleEngine(
      global: const ExcludeRuleSet(dirs: ['a/b']),
    );

    test('排除目录本身及其后代', () {
      final dir = engine.evaluate('a/b', isDir: true);
      expect(dir.excluded, isTrue);
      expect(dir.reason, ExclusionReason.globalDir);
      expect(dir.matchedRule, 'a/b');

      final file = engine.evaluate('a/b/c.txt', isDir: false);
      expect(file.excluded, isTrue);
      expect(file.reason, ExclusionReason.globalDir);
    });

    test('按目录段匹配，不受前缀字符串干扰', () {
      expect(engine.evaluate('a/bc.txt', isDir: false).excluded, isFalse);
      expect(engine.evaluate('a/bc', isDir: true).excluded, isFalse);
    });

    test('大小写不敏感', () {
      expect(engine.evaluate('A/B/file.bin', isDir: false).excluded, isTrue);
    });

    test('无斜杠目录规则按任意层级目录名匹配', () {
      final basenameEngine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(dirs: ['cache']),
      );
      expect(basenameEngine.evaluate('x/cache', isDir: true).excluded, isTrue);
      expect(
        basenameEngine.evaluate('x/cache/file.bin', isDir: false).excluded,
        isTrue,
      );
      expect(
        basenameEngine.evaluate('x/cache2', isDir: true).excluded,
        isFalse,
      );
    });

    test('glob 目录规则不跨层级', () {
      final globEngine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(dirs: ['*/cache']),
      );
      expect(globEngine.evaluate('x/cache', isDir: true).excluded, isTrue);
      expect(globEngine.evaluate('x/y/cache', isDir: true).excluded, isFalse);
    });

    test('带路径的目录规则只排这一个（树上右键写的最小范围规则）', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(dirs: ['a/b/c']),
      );
      expect(engine.evaluate('a/b/c', isDir: true).excluded, isTrue);
      expect(engine.evaluate('a/b/c/x.txt', isDir: false).excluded, isTrue);
      // 别的层级里的同名目录、名字只是前缀相同的目录都不受影响。
      expect(engine.evaluate('x/a/b/c', isDir: true).excluded, isFalse);
      expect(engine.evaluate('x/a/b/c/y.txt', isDir: false).excluded, isFalse);
      expect(engine.evaluate('a/b/c2', isDir: true).excluded, isFalse);
      expect(engine.evaluate('a/b', isDir: true).excluded, isFalse);
    });
  });

  group('ExcludeRuleEngine 文件规则', () {
    test('后缀规则匹配任意层级文件名', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(files: ['*.log']),
      );
      final decision = engine.evaluate('logs/x.LOG', isDir: false);
      expect(decision.excluded, isTrue);
      expect(decision.reason, ExclusionReason.taskFile);
      expect(decision.matchedRule, '*.log');
      expect(engine.evaluate('x/y/z.log', isDir: false).excluded, isTrue);
      expect(engine.evaluate('a.log.txt', isDir: false).excluded, isFalse);
    });

    test('glob 的 * 不跨目录，** 跨目录', () {
      final engine = ExcludeRuleEngine(
        global: const ExcludeRuleSet(files: ['temp/**/*.tmp']),
      );
      expect(engine.evaluate('temp/x.tmp', isDir: false).excluded, isTrue);
      expect(engine.evaluate('temp/a/b/x.tmp', isDir: false).excluded, isTrue);
      expect(engine.evaluate('temp/a/b/x.txt', isDir: false).excluded, isFalse);
      expect(engine.evaluate('other/x.tmp', isDir: false).excluded, isFalse);
    });

    test('花括号多选', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(files: ['{a,b}.bin']),
      );
      expect(engine.evaluate('a.bin', isDir: false).excluded, isTrue);
      expect(engine.evaluate('x/b.bin', isDir: false).excluded, isTrue);
      expect(engine.evaluate('c.bin', isDir: false).excluded, isFalse);
    });

    test('带路径的文件规则只排这一个文件', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(files: ['a/b/c.txt']),
      );
      final decision = engine.evaluate('a/b/c.txt', isDir: false);
      expect(decision.excluded, isTrue);
      expect(decision.matchedRule, 'a/b/c.txt');
      // 同名文件在别的目录里照旧参与压缩。
      expect(engine.evaluate('a/c.txt', isDir: false).excluded, isFalse);
      expect(engine.evaluate('x/a/b/c.txt', isDir: false).excluded, isFalse);
    });

    test('字面路径规则：名字里有花括号也不会被当通配符', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(dirs: ['literal:Docs/{2024,2025}']),
      );

      expect(engine.evaluate('Docs/{2024,2025}', isDir: true).excluded, isTrue);
      expect(
        engine.evaluate('Docs/{2024,2025}/a.txt', isDir: false).excluded,
        isTrue,
      );
      // 不按通配模式展开：Docs/2024、Docs/2025 不该被排掉。
      expect(engine.evaluate('Docs/2024', isDir: true).excluded, isFalse);
      expect(engine.evaluate('Docs/2025', isDir: true).excluded, isFalse);
      // 只匹配整条相对路径：其它层级的同名目录不受影响。
      expect(
        engine.evaluate('x/Docs/{2024,2025}', isDir: true).excluded,
        isFalse,
      );
    });

    test('正则规则匹配完整相对路径且区分大小写', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(files: [r'/^IMG_\d+\.jpg$/']),
      );
      expect(engine.evaluate('IMG_12.jpg', isDir: false).excluded, isTrue);
      expect(engine.evaluate('sub/IMG_12.jpg', isDir: false).excluded, isFalse);
      expect(engine.evaluate('img_12.jpg', isDir: false).excluded, isFalse);
    });
  });

  group('ExcludeRuleEngine 优先级与剪枝', () {
    test('内置目录规则：同步垃圾箱恒定排除，且压过用户规则', () {
      // 用户把 `.Delete` 从全局排除里删掉也照样排除：它一旦被同步逻辑看见，
      // 就会被判成「目标端多余」再挪进自己里面。
      final engine = ExcludeRuleEngine(
        global: const ExcludeRuleSet(dirs: ['cache']),
      ).withBuiltinDir('.Delete');

      expect(engine.evaluate('.Delete', isDir: true).excluded, isTrue);
      expect(
        engine.evaluate('.Delete/Txt/a.txt', isDir: false).excluded,
        isTrue,
      );
      // 任意层级的同名目录一并排除。
      expect(
        engine.evaluate('Txt/.Delete/a.txt', isDir: false).excluded,
        isTrue,
      );
      // 名字只是前缀相同的目录不能误伤。
      expect(engine.evaluate('.Deleted/a.txt', isDir: false).excluded, isFalse);
      // 原有规则不受影响。
      expect(engine.evaluate('cache/x.bin', isDir: false).excluded, isTrue);
    });

    test('空的内置目录名不产生规则', () {
      final engine = ExcludeRuleEngine().withBuiltinDir('  ');
      expect(engine.evaluate('anything/a.txt', isDir: false).excluded, isFalse);
    });

    test('全局规则优先于任务规则', () {
      final engine = ExcludeRuleEngine(
        global: const ExcludeRuleSet(files: ['*.tmp']),
        task: const ExcludeRuleSet(dirs: ['x']),
      );
      final decision = engine.evaluate('x/a.tmp', isDir: false);
      expect(decision.reason, ExclusionReason.globalFile);
    });

    test('全局目录规则先于任务文件规则', () {
      final engine = ExcludeRuleEngine(
        global: const ExcludeRuleSet(dirs: ['x']),
        task: const ExcludeRuleSet(files: ['*.tmp']),
      );
      expect(
        engine.evaluate('x/a.tmp', isDir: false).reason,
        ExclusionReason.globalDir,
      );
    });

    test('无正则时可做目录剪枝', () {
      final engine = ExcludeRuleEngine(
        global: const ExcludeRuleSet(dirs: ['cache'], files: ['*.log']),
      );
      expect(engine.hasRegexRules, isFalse);
      expect(engine.canPruneDirectories, isTrue);
    });

    test('存在正则时退化为逐文件匹配', () {
      final engine = ExcludeRuleEngine(
        task: const ExcludeRuleSet(files: [r'/^IMG_\d+\.jpg$/']),
      );
      expect(engine.hasRegexRules, isTrue);
      expect(engine.canPruneDirectories, isFalse);
    });

    test('空引擎与含 .. 的路径不排除', () {
      final empty = ExcludeRuleEngine(
        global: const ExcludeRuleSet(files: ['*']),
      );
      expect(empty.evaluate('', isDir: false).excluded, isFalse);
      expect(empty.evaluate('../a', isDir: false).excluded, isFalse);
    });

    test('非法规则在构造时抛错', () {
      expect(
        () => ExcludeRuleEngine(task: const ExcludeRuleSet(files: ['/[/'])),
        throwsArgumentError,
      );
      expect(
        () => ExcludeRuleEngine(task: const ExcludeRuleSet(dirs: [r'C:\abs'])),
        throwsArgumentError,
      );
    });
  });
}
