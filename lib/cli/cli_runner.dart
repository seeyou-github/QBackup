import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app/providers.dart';
import '../core/app_paths.dart';
import '../core/errors/auto_retry.dart';
import '../core/logging/app_logger.dart';
import '../data/db/app_database.dart';
import '../data/webdav/webdav_remote_service.dart';
import '../domain/models/remote_capabilities.dart';
import 'bench_context.dart';
import 'scenario.dart';

/// 命令行模式：`qbackup.exe --cli <command> [--key value ...]`。
///
/// 目的不是给最终用户用，而是给「自动化验收」用：同步/压缩的组合太多，
/// 手点既慢又容易漏，这里用脚本驱动真实业务代码跑一遍并逐步断言。
class CliRunner {
  CliRunner._();

  static Future<int> run(List<String> args) async {
    final options = _Options.parse(args);
    final command = options.command;
    switch (command) {
      case 'version':
        stdout.writeln('qbackup-cli ${_version()}');
        return 0;
      case 'selftest':
        return _selftest(options);
      case null:
      case 'help':
        _printUsage();
        return command == null ? 64 : 0;
      default:
        stderr.writeln('未知命令：$command');
        _printUsage();
        return 64;
    }
  }

  static String _version() => '0.1.0';

  /// 字节数参数；非法值直接按缺省处理，避免一个手误让整轮测试静默跑错阈值。
  static int? _intOption(_Options options, String key) {
    final raw = options.value(key);
    if (raw == null) return null;
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 0) {
      stderr.writeln('忽略非法 --$key：$raw');
      return null;
    }
    return parsed;
  }

  static void _printUsage() {
    stdout.writeln('''
用法：
  qbackup.exe --cli selftest --cases <场景文件或目录> [--out <报告.json>]
                                [--db <数据库路径>] [--only <名字子串>]
                                [--stop-on-failure]
                                [--remote <远端id>]
                                [--chunk-threshold <字节>]
                                [--chunk-size <字节>]
                                [--segment-size <字节>]

  --db               用哪份数据库。默认是独立的 cli 库，不碰用户真实任务；
                     测真实 WebDAV 时指向真实库的副本，才能复用已配置的远端。
  --remote           用例里 \${remote} 展开成它；远端 id 不该写死在用例里。
  --chunk-threshold  覆盖分块上传阈值（默认 256MiB），小值便于验证回退路径。
  --chunk-size       覆盖单块大小（默认 10MiB），小值才能让单个大文件切出多块。
  --segment-size     覆盖下载分段长度（默认 10MiB），小值便于验证分段并发。

场景文件是 JSON，按步骤驱动真实业务代码（见 tool/scenarios/）。
''');
  }

  // ------------------------------------------------------------------ 场景

  static Future<int> _selftest(_Options options) async {
    final casesPath = options.value('cases');
    if (casesPath == null) {
      stderr.writeln('selftest 需要 --cases <文件或目录>');
      return 64;
    }
    final files = _collectCases(casesPath);
    if (files.isEmpty) {
      stderr.writeln('没有找到场景文件：$casesPath');
      return 66;
    }

    final container = await _bootstrap(
      options.value('db'),
      chunkThreshold: _intOption(options, 'chunk-threshold'),
      chunkSize: _intOption(options, 'chunk-size'),
      segmentSize: _intOption(options, 'segment-size'),
    );
    final report = <String, Object?>{
      'startedAt': DateTime.now().toIso8601String(),
      'cases': <Object?>[],
    };
    var failed = 0;

    for (final file in files) {
      final only = options.value('only');
      if (only != null && !file.path.contains(only)) continue;
      final outcome = await _runCase(container, file, options);
      (report['cases']! as List).add(outcome);
      if (outcome['ok'] != true) failed++;
    }

    report['finishedAt'] = DateTime.now().toIso8601String();
    report['failed'] = failed;
    report['total'] = (report['cases']! as List).length;

    final out = options.value('out');
    if (out != null) {
      final file = File(out);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
        flush: true,
      );
      stdout.writeln('报告已写入 ${file.path}');
    }

    container.dispose();
    return failed == 0 ? 0 : 1;
  }

  static List<File> _collectCases(String path) {
    final file = File(path);
    if (file.existsSync()) return [file];
    final dir = Directory(path);
    if (!dir.existsSync()) return const [];
    final files = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.json'))
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  static Future<Map<String, Object?>> _runCase(
    ProviderContainer container,
    File file,
    _Options options,
  ) async {
    final raw = await file.readAsString();
    final Map<String, Object?> spec;
    try {
      spec = jsonDecode(raw) as Map<String, Object?>;
    } on Object catch (error) {
      stderr.writeln('✗ ${p.basename(file.path)} 解析失败：$error');
      return {
        'file': file.path,
        'name': p.basenameWithoutExtension(file.path),
        'ok': false,
        'error': 'JSON 解析失败：$error',
      };
    }

    final name =
        spec['name'] as String? ?? p.basenameWithoutExtension(file.path);
    final rootRaw = spec['root'] as String? ?? '';
    final root = p.normalize(
      p.isAbsolute(rootRaw)
          ? rootRaw
          : p.join(file.parent.path, rootRaw.isEmpty ? '.' : rootRaw),
    );
    final steps = spec['steps'];
    if (steps is! List) {
      return {
        'file': file.path,
        'name': name,
        'ok': false,
        'error': '缺少 steps 数组',
      };
    }

    final started = DateTime.now();
    stdout.writeln('');
    stdout.writeln('▶ $name  ($root)');
    final runner = ScenarioRunner(
      container: container,
      name: name,
      root: root,
      remoteId: options.value('remote') ?? '',
      stopOnFailure: options.flag('stop-on-failure'),
    );
    await runner.run(steps);

    for (final result in runner.results) {
      final mark = result.ok ? '  ✓' : '  ✗';
      stdout.writeln('$mark ${result.op}');
      for (final error in result.errors) {
        stdout.writeln('      $error');
      }
      if (result.error != null) stdout.writeln('      ${result.error}');
    }
    final elapsed = DateTime.now().difference(started).inMilliseconds;
    stdout.writeln(
      '${runner.ok ? '✔' : '✗'} $name  ${runner.results.length} 步 · '
      '${runner.failures.length} 处失败 · ${elapsed}ms',
    );

    return {
      'file': file.path,
      'name': name,
      'root': root,
      'ok': runner.ok,
      'elapsedMs': elapsed,
      'failures': runner.failures,
      'steps': [for (final result in runner.results) result.toJson()],
    };
  }

  // ------------------------------------------------------------------ 启动

  static Future<ProviderContainer> _bootstrap(
    String? dbPath, {
    int? chunkThreshold,
    int? chunkSize,
    int? segmentSize,
  }) async {
    final path = dbPath ?? await _defaultDbPath();
    final file = File(path);
    await file.parent.create(recursive: true);
    // 每次跑测试都用一份独立数据库：不能污染用户真实的「任务」列表。
    // 场景文件靠固定 task id 复用，所以不需要每次清库。
    final database = AppDatabase(executor: NativeDatabase(file));
    final container = ProviderContainer(
      retry: noAutoRetry,
      overrides: [
        appDatabaseProvider.overrideWith((ref) {
          ref.onDispose(database.close);
          return database;
        }),
        // 阈值默认 256MiB、块/段默认 10MiB，真实网络下拿默认值测不到分块/分段；
        // 这里按需调小。传输并发/段长走 [cliTransferOverride]，场景可在运行中改。
        webdavRemoteServiceProvider.overrideWith((ref) {
          final service = WebDavRemoteService(
            ref.watch(credentialStoreProvider),
            chunkThresholdBytes: chunkThreshold ?? defaultChunkThresholdBytes,
            chunkSizeBytes:
                chunkSize ?? RemoteCapabilities.defaultChunkSizeBytes,
            transferSettings: () =>
                cliTransferSettings.copyWith(segmentSizeBytes: segmentSize),
          );
          ref.onDispose(service.close);
          return service;
        }),
      ],
    );
    // 先读一次 provider，把 onDispose 注册上，容器销毁时才会关库。
    final db = container.read(appDatabaseProvider);
    // 触发一次建表，避免第一步就撞上「表不存在」。
    await db.customSelect('SELECT 1').get();
    AppLogger.instance.info('cli', 'bootstrap', {'db': path});
    return container;
  }

  /// CLI 自己的库放 `AppData/temp/cli`：它是脚本/验收用的，不属于用户数据，
  /// 既不进 config（不参与备份还原），也不跟真实任务库混在一起。
  static Future<String> _defaultDbPath() async {
    final temp = await AppPaths.temp();
    return p.join(temp.path, 'cli', 'qbackup-cli.sqlite');
  }
}

class _Options {
  _Options(this.command, this._values, this._flags);

  final String? command;
  final Map<String, String> _values;
  final Set<String> _flags;

  String? value(String key) => _values[key];

  bool flag(String key) => _flags.contains(key);

  static _Options parse(List<String> args) {
    final values = <String, String>{};
    final flags = <String>{};
    String? command;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--cli') continue;
      if (arg.startsWith('--')) {
        final key = arg.substring(2);
        final next = i + 1 < args.length ? args[i + 1] : null;
        if (next != null && !next.startsWith('--')) {
          values[key] = next;
          i++;
        } else {
          flags.add(key);
        }
        continue;
      }
      command ??= arg;
    }
    return _Options(command, values, flags);
  }
}
