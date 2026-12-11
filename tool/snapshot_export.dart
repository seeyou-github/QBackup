// 导出「远端同步快照」文件（`sync.snapshot.json.gz`），供用户自己上传到远端。
//
// 用途：一个目录早就被别的同步软件传到了远端，现在改用 QBackup，不想为了
// 建立内容基准把几十 GB 再传一遍。把本脚本产出的快照手动放到
// `<远端同步根>/.qbackup/sync.snapshot.json.gz`，应用下一轮就会按
// 「size + mtime 命中即跳过」直接接管远端已有文件。
//
// 快照格式不在这里重新实现：扫描用 `LocalScanner`、摘要用 `DigestBatch`、
// 编码用 `SyncSnapshot.encode()`，全部走应用自己的代码，保证和真正跑一次
// 任务时写出来的文件字节级同构（排除规则、mtime 取 UTC、md5 小写十六进制）。
//
// 用法：
//   dart run tool/snapshot_export.dart \
//     --root "D:\1_Sync\1_Doc" \
//     --out  "D:\Download\sync.snapshot.json.gz" \
//     --settings "D:\Download\QBackup-windows-x64\AppData\config\settings.json"
//
// 参数：
//   --root        本地同步根目录（必填）。
//   --out         快照输出路径（必填）。文件名必须是 sync.snapshot.json.gz，
//                 上传到远端时放在 `.qbackup/` 下。
//   --settings    应用的 settings.json。给了就读里面的全局排除规则，
//                 保证快照里的文件集合与真实扫描一致（漏排除 = 多记条目）。
//   --exclude-dir 追加一条目录排除规则（可重复），与设置页里的规则同语义。
//   --exclude-file 追加一条文件排除规则（可重复）。
//   --no-trash    不排除 `.Delete` 垃圾箱目录（默认排除，与运行逻辑一致）。
//
// 注意：快照只记录「文件」，空目录不会出现在里面（远端空目录由扫描阶段
// 按需创建）。算不出 md5 的文件会被跳过并在 stderr 报告——它们在下一轮会
// 被当成「没有内容基准」重传一次，属于安全侧降级。

import 'dart:convert';
import 'dart:io';

import 'package:qbackup/data/verify/hash.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/domain/models/sync_trash.dart';
import 'package:qbackup/domain/rules/exclude_rule_engine.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';

Future<void> main(List<String> argv) async {
  final args = _Args.parse(argv);
  final root = args.root;
  final out = args.out;
  if (root == null || out == null) {
    stderr.writeln(_usage);
    exitCode = 2;
    return;
  }
  if (!Directory(root).existsSync()) {
    stderr.writeln('本地目录不存在：$root');
    exitCode = 1;
    return;
  }
  // 应用只认这个文件名：写错了传到远端也不会被读取，而脚本这边照样报「完成」，
  // 排查起来要绕一大圈，不如在写盘前就拦住。
  final outName = out.replaceAll('\\', '/').split('/').last;
  if (outName != SyncSnapshot.fileName) {
    stderr
      ..writeln('输出文件名必须是 ${SyncSnapshot.fileName}，当前是：$outName')
      ..writeln('（放到远端 ${SyncSnapshot.relativePath} 才会被应用读取）');
    exitCode = 2;
    return;
  }

  final rules = _rulesFrom(args);
  final excludes = ExcludeRuleEngine(
    global: rules,
    // 与 DirectRunService 完全一致：垃圾箱目录恒定排除。
    builtinDirs: args.excludeTrash ? const [SyncTrash.dirName] : const [],
  );

  stdout.writeln('扫描 $root ...');
  final scan = await const LocalScanner().scan(root, excludes: excludes);
  final files = {
    for (final entry in scan.entries.entries)
      if (!entry.value.isDirectory) entry.key: entry.value,
  };
  stdout.writeln(
    '  条目 ${scan.entries.length}（文件 ${files.length}，'
    '被排除 ${scan.excludedFiles}）',
  );

  stdout.writeln('计算 md5（${files.length} 个文件）...');
  var lastReport = 0;
  final digests = await DigestBatch().run(
    [
      for (final entry in files.entries)
        DigestJob(
          id: entry.key,
          path: _join(root, entry.key),
          size: entry.value.size,
        ),
    ],
    onProgress: (done, total) {
      if (done - lastReport >= 200 || done == total) {
        lastReport = done;
        stdout.writeln('  $done / $total');
      }
    },
  );

  final entries = <String, SyncEntry>{};
  final skipped = <String>[];
  final sorted = files.keys.toList()..sort();
  var totalBytes = 0;
  for (final path in sorted) {
    final file = files[path]!;
    final digest = digests[path];
    if (digest == null || digest.isEmpty) {
      skipped.add(path);
      continue;
    }
    entries[path] = SyncEntry(
      size: file.size,
      mtime: file.modified?.toUtc().toIso8601String(),
      md5: digest,
    );
    totalBytes += file.size;
  }

  final snapshot = SyncSnapshot(
    generatedAt: DateTime.now().toUtc(),
    files: entries,
  );
  final bytes = snapshot.encode();
  final target = File(out);
  await target.parent.create(recursive: true);
  await target.writeAsBytes(bytes, flush: true);

  // 回读一遍：宁可现在发现写坏了，也不要等用户传到远端才被应用报
  // 「快照损坏」。解码失败会直接抛 FormatException。
  final reloaded = SyncSnapshot.decode(await target.readAsBytes());

  stdout
    ..writeln()
    ..writeln('== 完成 ==')
    ..writeln('  快照   ${target.path}')
    ..writeln('  大小   ${bytes.length} 字节')
    ..writeln('  版本   v${reloaded.version}  kind=${SyncSnapshot.kind}')
    ..writeln('  条目   ${reloaded.length} 个文件，${_human(totalBytes)}')
    ..writeln('  生成   ${reloaded.generatedAt.toIso8601String()}');
  if (skipped.isNotEmpty) {
    stderr
      ..writeln()
      ..writeln(
        '!! ${skipped.length} 个文件算不出 md5，未写入快照'
        '（下一轮会被当成新内容重传一次）：',
      );
    for (final path in skipped) {
      stderr.writeln('   - $path');
    }
  }

  final tops = <String, ({int files, int bytes})>{};
  for (final path in sorted) {
    final entry = entries[path];
    if (entry == null) continue;
    final slash = path.indexOf('/');
    final top = slash < 0 ? '（根目录散文件）' : path.substring(0, slash);
    final current = tops[top] ?? (files: 0, bytes: 0);
    tops[top] = (files: current.files + 1, bytes: current.bytes + entry.size);
  }
  final names = tops.keys.toList()..sort();
  stdout.writeln('  分布：');
  for (final name in names) {
    final item = tops[name]!;
    stdout.writeln(
      '    ${name.padRight(24)} ${item.files.toString().padLeft(5)} 个  '
      '${_human(item.bytes)}',
    );
  }

  stdout
    ..writeln()
    ..writeln('上传到远端：<远端同步根>/${SyncSnapshot.relativePath}');
}

/// 从 settings.json 的 `excludes` 段 + 命令行追加规则拼出排除规则集。
///
/// 设置页存的是 `{"dirs": [...], "files": [...]}`（`ExcludeRepository`），
/// 这里只读不改；读不到就当没有全局规则，不要因为一个可选参数把导出打断。
ExcludeRuleSet _rulesFrom(_Args args) {
  final dirs = <String>[];
  final files = <String>[];
  final settingsPath = args.settings;
  if (settingsPath != null) {
    try {
      final raw = File(settingsPath).readAsStringSync();
      final json = jsonDecode(raw);
      if (json is Map) {
        final section = json['excludes'];
        if (section is Map) {
          final parsed = ExcludeRuleSet.fromJson(
            section.cast<String, dynamic>(),
          );
          dirs.addAll(parsed.dirs);
          files.addAll(parsed.files);
        }
      }
    } on Object catch (error) {
      stderr.writeln('读不到 $settingsPath 的排除规则（$error），按无规则继续');
    }
  }
  dirs.addAll(args.extraDirs);
  files.addAll(args.extraFiles);
  return ExcludeRuleSet(dirs: dirs, files: files);
}

String _join(String root, String relPath) =>
    '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';

String _human(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = unit == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(2);
  return '$text ${units[unit]}';
}

const _usage = '''
用法：
  dart run tool/snapshot_export.dart --root <本地目录> --out <快照路径> [选项]

选项：
  --settings <settings.json>  读取全局排除规则（推荐）
  --exclude-dir <规则>        追加目录排除，可重复
  --exclude-file <规则>       追加文件排除，可重复
  --no-trash                  不排除 .Delete 垃圾箱
''';

class _Args {
  const _Args({
    this.root,
    this.out,
    this.settings,
    this.extraDirs = const [],
    this.extraFiles = const [],
    this.excludeTrash = true,
  });

  final String? root;
  final String? out;
  final String? settings;
  final List<String> extraDirs;
  final List<String> extraFiles;
  final bool excludeTrash;

  static _Args parse(List<String> argv) {
    String? root;
    String? out;
    String? settings;
    final dirs = <String>[];
    final files = <String>[];
    var trash = true;
    for (var index = 0; index < argv.length; index++) {
      final arg = argv[index];
      String? valueOf() => index + 1 < argv.length ? argv[++index] : null;
      switch (arg) {
        case '--root':
          root = valueOf();
        case '--out':
          out = valueOf();
        case '--settings':
          settings = valueOf();
        case '--exclude-dir':
          final value = valueOf();
          if (value != null) dirs.add(value);
        case '--exclude-file':
          final value = valueOf();
          if (value != null) files.add(value);
        case '--no-trash':
          trash = false;
        default:
          stderr.writeln('忽略未知参数：$arg');
      }
    }
    return _Args(
      root: root,
      out: out,
      settings: settings,
      extraDirs: dirs,
      extraFiles: files,
      excludeTrash: trash,
    );
  }
}
