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

  test('scanParallel 与 scan 结果逐条一致（含根目录散文件与多级子目录）', () async {
    write('root.txt', bytes: 3);
    write('a/one.bin', bytes: 7);
    write('a/deep/two.bin', bytes: 11);
    write('b/three.txt');
    write('c/four.txt', bytes: 2);

    final sequential = await const LocalScanner().scan(temp.path);
    final parallel = await const LocalScanner().scanParallel(temp.path);

    expect(parallel.entries.keys.toSet(), sequential.entries.keys.toSet());
    for (final entry in sequential.entries.entries) {
      final other = parallel.entries[entry.key]!;
      expect(other.isDirectory, entry.value.isDirectory, reason: entry.key);
      expect(other.size, entry.value.size, reason: entry.key);
      expect(other.modified, entry.value.modified, reason: entry.key);
    }
  });

  test('scanParallel 只有一个一级目录时也照样扫全', () async {
    write('only/a.txt', bytes: 4);
    write('only/sub/b.txt', bytes: 6);

    final result = await const LocalScanner().scanParallel(
      temp.path,
      workers: 4,
    );

    expect(result.entries.keys.toSet(), {
      'only',
      'only/a.txt',
      'only/sub',
      'only/sub/b.txt',
    });
    expect(result.entries['only/sub/b.txt']!.size, 6);
  });

  test('scanParallel 根目录不存在时报 local.notFound', () async {
    await expectLater(
      const LocalScanner().scanParallel('${temp.path}/missing'),
      throwsA(isA<AppError>().having((e) => e.code, 'code', 'local.notFound')),
    );
  });

  test('listTopLevels 只列一级子项，按名称排序，不递归不 stat', () async {
    write('b.txt', bytes: 3);
    write('a/deep/one.bin', bytes: 7);
    write('c/two.txt');

    final levels = await const LocalScanner().listTopLevels(temp.path);

    expect(levels, ['a', 'b.txt', 'c']);
  });

  test('listTopLevels 根目录不存在时返回空，不抛错', () async {
    expect(
      await const LocalScanner().listTopLevels('${temp.path}/missing'),
      isEmpty,
    );
  });

  test('listTopLevelItems 目录与散文件一起返回，散文件带大小', () async {
    write('b.txt', bytes: 3);
    write('a/deep/one.bin', bytes: 7);
    write('c/two.txt');

    final items = await const LocalScanner().listTopLevelItems(temp.path);

    // 压缩任务的一行要么是一级子目录（压成 zip），要么是根目录散文件
    // （不压缩、直接复制），所以两类都要列出来。
    expect(items.map((item) => item.path), ['a', 'b.txt', 'c']);
    expect(items.map((item) => item.isDirectory), [true, false, true]);
    expect(items[1].size, 3);
    expect(items[1].modified, isNotNull);
    expect(
      await const LocalScanner().listTopLevelItems('${temp.path}/missing'),
      isEmpty,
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
