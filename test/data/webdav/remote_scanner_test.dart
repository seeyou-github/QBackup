import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/remote_scanner.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/retry/retry_policy.dart';
import 'package:qbackup/domain/rules/exclude_rule_engine.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

RemoteEntry _dir(String path) => RemoteEntry(path: path, isDirectory: true);

RemoteEntry _file(String path, {int size = 1}) =>
    RemoteEntry(path: path, isDirectory: false, size: size);

void main() {
  late Map<String, List<RemoteEntry>> tree;
  late List<String> calls;
  late Set<String> failOnce;

  setUp(() {
    tree = {
      '': [_dir('A'), _file('root.txt')],
      'A': [_dir('A/B'), _file('A/a.txt')],
      'A/B': [_file('A/B/b.txt')],
    };
    calls = [];
    failOnce = {};
  });

  RemoteScanner scanner({
    ExcludeRuleEngine? excludes,
    int maxAttempts = 2,
    int concurrency = 2,
  }) => RemoteScanner(
    list: (path) async {
      calls.add(path);
      if (failOnce.remove(path)) {
        throw const AppError(AppErrorCategory.network, code: 'webdav.network');
      }
      return tree[path] ?? const [];
    },
    excludes: excludes,
    concurrency: concurrency,
    retry: RetryPolicy(maxAttempts: maxAttempts, sleep: (_) async {}),
  );

  test('walks nested folders with one PROPFIND per directory', () async {
    final result = await scanner().scan('');

    expect(result.entries.keys.toSet(), {
      'A',
      'root.txt',
      'A/B',
      'A/a.txt',
      'A/B/b.txt',
    });
    expect(result.entries['A/B/b.txt']!.size, 1);
    expect(calls, ['', 'A', 'A/B']);
    expect(result.excludedFiles, 0);
  });

  test('normalizes a non-empty root prefix', () async {
    tree = {
      'backup': [_dir('backup/B')],
      'backup/B': [_file('backup/B/x.txt')],
    };

    final result = await scanner().scan('backup/');

    expect(result.entries.keys.toSet(), {'B', 'B/x.txt'});
    expect(calls, ['backup', 'backup/B']);
  });

  test('retries a failing directory independently', () async {
    failOnce.add('A');

    final result = await scanner().scan('');

    expect(result.entries.containsKey('A/a.txt'), isTrue);
    expect(calls.where((path) => path == 'A'), hasLength(2));
  });

  test('auth failures are not retried', () async {
    final failing = RemoteScanner(
      list: (path) async {
        calls.add(path);
        throw const AppError(AppErrorCategory.auth, code: 'webdav.401');
      },
      retry: RetryPolicy(maxAttempts: 3, sleep: (_) async {}),
    );

    await expectLater(failing.scan(''), throwsA(isA<AppError>()));
    expect(calls, ['']);
  });

  test('prunes excluded directories without listing them', () async {
    final excludes = ExcludeRuleEngine(
      global: const ExcludeRuleSet(dirs: ['A']),
    );

    final result = await scanner(excludes: excludes).scan('');

    expect(result.entries.keys.toSet(), {'root.txt'});
    expect(calls, ['']);
    expect(result.excludedFiles, 0);
  });

  test('stops when cancelled between directories', () async {
    var cancelled = false;

    final failing = RemoteScanner(
      list: (path) async {
        calls.add(path);
        cancelled = true;
        return tree[path] ?? const [];
      },
      retry: RetryPolicy(sleep: (_) async {}),
    );

    await expectLater(
      failing.scan('', isCancelled: () => cancelled),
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
