import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/domain/rules/exclude_rule_engine.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('qbackup_scan_');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  void write(String relative, {int bytes = 1}) {
    final file = File('${temp.path}/$relative');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(List.filled(bytes, 7));
  }

  test('walks the tree with relative slash paths and sizes', () async {
    write('a.txt', bytes: 3);
    write('sub/b.txt', bytes: 5);
    write('sub/deep/c.txt');

    final result = await const LocalScanner().scan(temp.path);

    expect(result.entries.keys.toSet(), {
      'a.txt',
      'sub',
      'sub/b.txt',
      'sub/deep',
      'sub/deep/c.txt',
    });
    expect(result.entries['a.txt']!.size, 3);
    expect(result.entries['sub/b.txt']!.size, 5);
    expect(result.entries['a.txt']!.isDirectory, isFalse);
    expect(result.entries['sub']!.isDirectory, isTrue);
    expect(result.entries['a.txt']!.modified, isNotNull);
    expect(result.excludedFiles, 0);
  });

  test('scanTree 只读结构：有目录与文件，但不带大小与 mtime', () async {
    write('a.txt', bytes: 3);
    write('sub/b.txt', bytes: 5);

    final entries = await const LocalScanner().scanTree(temp.path);

    expect(entries.keys.toSet(), {'a.txt', 'sub', 'sub/b.txt'});
    expect(entries['sub']!.isDirectory, isTrue);
    expect(entries['sub/b.txt']!.isDirectory, isFalse);
    // 画树用不到大小/时间，也就不去 stat：这是它比 scan() 快一个量级的原因。
    expect(entries['sub/b.txt']!.size, 0);
    expect(entries['sub/b.txt']!.modified, isNull);
  });

  test('scanTree 根目录不存在时报 local.notFound', () async {
    await expectLater(
      const LocalScanner().scanTree('${temp.path}/missing'),
      throwsA(isA<AppError>().having((e) => e.code, 'code', 'local.notFound')),
    );
  });

  test('prunes excluded directories and filters excluded files', () async {
    write('keep.txt');
    write('cache/hidden.bin');
    write('sub/skip.log');
    write('sub/keep2.txt');

    final excludes = ExcludeRuleEngine(
      global: const ExcludeRuleSet(dirs: ['cache'], files: ['*.log']),
    );
    final result = await const LocalScanner().scan(
      temp.path,
      excludes: excludes,
    );

    expect(result.entries.keys.toSet(), {'keep.txt', 'sub', 'sub/keep2.txt'});
    expect(result.excludedFiles, 1);
  });

  test(
    'descends into excluded dirs when regex rules disable pruning',
    () async {
      write('root.txt');
      write('skip/inner.txt');

      final excludes = ExcludeRuleEngine(
        global: const ExcludeRuleSet(dirs: [r'/^skip$/']),
      );
      expect(excludes.canPruneDirectories, isFalse);

      final result = await const LocalScanner().scan(
        temp.path,
        excludes: excludes,
      );

      expect(result.entries.keys, ['root.txt']);
      expect(result.excludedFiles, 1);
    },
  );

  test('throws a config error when the root is missing', () async {
    final missing = '${temp.path}/missing';

    await expectLater(
      const LocalScanner().scan(missing),
      throwsA(
        isA<AppError>().having((error) => error.code, 'code', 'local.notFound'),
      ),
    );
  });

  test('stops when the cancellation callback flips', () async {
    write('a.txt');

    await expectLater(
      const LocalScanner().scan(temp.path, isCancelled: () => true),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.cancelled,
        ),
      ),
    );
  });
}
