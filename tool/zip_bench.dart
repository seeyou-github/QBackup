// M4-T1 压缩引擎基准 spike（设计文档 §6.7 / §12.2）。
//
// 目的：在选定的 archive 版本与流式编码路径上，测出 store/fast/normal/max
// 四档等级的吞吐与峰值内存，判定「level=normal ≥ 30MB/s」门槛是否达标，
// 并量化「已压缩类型直存」优化带来的收益。
//
// 用法：
//   dart run tool/zip_bench.dart                     # 默认 1GB 混合数据集
//   dart run tool/zip_bench.dart --size=256          # 快速验证用 256MB
//   dart run tool/zip_bench.dart --dir=D:/bench --keep
//   dart run tool/zip_bench.dart --report=docs/test/m4-zip-bench.md
//
// 数据集构成（文本 40% / 图片 30% / 视频 30%）：
//   - 文本：可压缩的日志/文本内容，用于衡量 deflate 的真实吞吐；
//   - 图片/视频：不可压缩的随机字节，代表已压缩类型。
// 随机内容用固定种子生成，保证不同机器上的对比可复现。

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

/// 已压缩类型直存清单（设计文档 §6.7）。
const storedExtensions = <String>{
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'mp4',
  'mov',
  'mkv',
  'mp3',
  'flac',
  'zip',
  '7z',
  'rar',
  'gz',
  'apk',
  'docx',
  'xlsx',
  'pptx',
};

/// 等级 → archive 的 deflate 取值（设计文档 §6.7 等级映射）。
const levelMap = <String, int>{
  'store': ZipFileEncoder.store,
  'fast': DeflateLevel.bestSpeed,
  'normal': DeflateLevel.defaultCompression,
  'max': DeflateLevel.bestCompression,
};

const _mb = 1024 * 1024;

class _Entry {
  _Entry(this.file, this.archiveName, this.bytes, this.kind);

  final File file;
  final String archiveName;
  final int bytes;
  final String kind;
}

class _Result {
  _Result({
    required this.label,
    required this.seconds,
    required this.inputBytes,
    required this.outputBytes,
    required this.peakRss,
    required this.baselineRss,
    required this.storedEntries,
  });

  final String label;
  final double seconds;
  final int inputBytes;
  final int outputBytes;
  final int peakRss;
  final int baselineRss;
  final int storedEntries;

  double get inputMb => inputBytes / _mb;
  double get throughput => seconds <= 0 ? 0 : inputMb / seconds;
  double get ratio => inputBytes == 0 ? 0 : outputBytes / inputBytes;
  double get peakMb => peakRss / _mb;

  /// 压缩作业本身的内存增量（扣除 VM 基线），对应「峰值内存 ≤200MB」的判定口径。
  double get deltaMb => (peakRss - baselineRss) / _mb;
}

Future<void> main(List<String> argv) async {
  final args = _parseArgs(argv);
  final totalMb = args.sizeMb;
  final root = Directory(
    args.dir ?? p.join(Directory.systemTemp.path, 'qbackup_zip_bench'),
  );

  stdout.writeln('== QBackup 压缩引擎基准 (M4-T1) ==');
  stdout.writeln('archive: ${_archiveVersion()}');
  stdout.writeln('数据集: ${root.path}  目标 ${totalMb}MB');

  final entries = await _prepareDataset(root, totalMb, reuse: args.reuse);
  final inputBytes = entries.fold<int>(0, (sum, e) => sum + e.bytes);
  stdout.writeln(
    '文件数 ${entries.length}，输入 ${(inputBytes / _mb).toStringAsFixed(1)}MB'
    '（文本 ${_share(entries, 'text', inputBytes)}，'
    '图片 ${_share(entries, 'image', inputBytes)}，'
    '视频 ${_share(entries, 'video', inputBytes)}）\n',
  );

  final results = <_Result>[];
  for (final levelName in args.levels) {
    final level = levelMap[levelName]!;
    final result = await _runCase(
      label: levelName,
      outputPath: p.join(root.path, 'out_$levelName.zip'),
      entries: entries,
      level: level,
      storeCompressed: false,
    );
    results.add(result);
    _printRow(result);
  }

  // 直存优化：normal 等级下，已压缩类型走 store。
  if (args.levels.contains('normal')) {
    final optimized = await _runCase(
      label: 'normal+直存',
      outputPath: p.join(root.path, 'out_normal_stored.zip'),
      entries: entries,
      level: levelMap['normal']!,
      storeCompressed: true,
    );
    results.add(optimized);
    _printRow(optimized);
  }

  final normal = results.firstWhere((r) => r.label == 'normal');
  final pass = normal.throughput >= 30;
  stdout.writeln('\n-- 结论 --');
  stdout.writeln(
    'normal 吞吐 ${normal.throughput.toStringAsFixed(1)}MB/s '
    '→ 门槛 30MB/s ${pass ? '达标' : '未达标'}',
  );
  final optimized = results.where((r) => r.label == 'normal+直存');
  if (optimized.isNotEmpty) {
    final gain = optimized.first.throughput / normal.throughput;
    stdout.writeln(
      '直存优化：吞吐 ×${gain.toStringAsFixed(2)}，'
      '产物比 ${optimized.first.ratio.toStringAsFixed(3)} '
      '（未优化 ${normal.ratio.toStringAsFixed(3)}）',
    );
  }
  final peakDelta = results.map((r) => r.deltaMb).reduce(max);
  stdout.writeln(
    '压缩作业内存增量上限 ${peakDelta.toStringAsFixed(1)}MB（目标 ≤200MB，'
    '进程 RSS 峰值 ${results.map((r) => r.peakMb).reduce(max).toStringAsFixed(1)}MB）',
  );

  if (args.report != null) {
    final file = File(args.report!);
    await file.parent.create(recursive: true);
    await file.writeAsString(_markdown(args, entries, inputBytes, results));
    stdout.writeln('报告已写入 ${file.path}');
  }

  if (!args.keep) {
    await root.delete(recursive: true);
  }
}

/// 生成（或复用）混合数据集。
Future<List<_Entry>> _prepareDataset(
  Directory root,
  int totalMb, {
  required bool reuse,
}) async {
  final marker = File(p.join(root.path, '.ready'));
  if (reuse && await marker.exists()) {
    return _scanDataset(root);
  }
  if (await root.exists()) await root.delete(recursive: true);
  await root.create(recursive: true);

  final random = Random(20261201);
  final block = _randomBlock(random, _mb);

  final entries = <_Entry>[];
  final textBytes = (totalMb * 0.4).round();
  final imageBytes = (totalMb * 0.3).round();
  final videoBytes = totalMb - textBytes - imageBytes;

  // 文本：8 个分片，避免单个超大文件掩盖小文件开销。
  const textCount = 8;
  for (var i = 0; i < textCount; i++) {
    final size = (textBytes / textCount * _mb).round();
    final file = File(p.join(root.path, 'text', 'log_$i.txt'));
    await file.parent.create(recursive: true);
    await _writeText(file, size, i);
    entries.add(_Entry(file, 'text/log_$i.txt', await file.length(), 'text'));
  }

  // 图片：6 个分片，内容不可压缩。
  const imageCount = 6;
  for (var i = 0; i < imageCount; i++) {
    final size = (imageBytes / imageCount * _mb).round();
    final file = File(p.join(root.path, 'photo', 'img_$i.jpg'));
    await file.parent.create(recursive: true);
    await _writeRandom(file, size, block);
    entries.add(_Entry(file, 'photo/img_$i.jpg', await file.length(), 'image'));
  }

  // 视频：3 个分片，内容不可压缩。
  const videoCount = 3;
  for (var i = 0; i < videoCount; i++) {
    final size = (videoBytes / videoCount * _mb).round();
    final file = File(p.join(root.path, 'video', 'clip_$i.mp4'));
    await file.parent.create(recursive: true);
    await _writeRandom(file, size, block);
    entries.add(
      _Entry(file, 'video/clip_$i.mp4', await file.length(), 'video'),
    );
  }

  await marker.writeAsString(DateTime.now().toIso8601String());
  return entries;
}

Future<List<_Entry>> _scanDataset(Directory root) async {
  final entries = <_Entry>[];
  await for (final entity in root.list(recursive: true)) {
    if (entity is! File) continue;
    if (p.basename(entity.path).startsWith('out_')) continue;
    final rel = p.relative(entity.path, from: root.path).replaceAll('\\', '/');
    final kind = rel.split('/').first;
    entries.add(_Entry(entity, rel, await entity.length(), kind));
  }
  entries.sort((a, b) => a.archiveName.compareTo(b.archiveName));
  return entries;
}

Uint8List _randomBlock(Random random, int size) {
  final bytes = Uint8List(size);
  for (var i = 0; i < size; i++) {
    bytes[i] = random.nextInt(256);
  }
  return bytes;
}

Future<void> _writeRandom(File file, int size, Uint8List block) async {
  final sink = file.openWrite();
  try {
    var written = 0;
    while (written < size) {
      final take = min(block.length, size - written);
      sink.add(take == block.length ? block : block.sublist(0, take));
      written += take;
    }
  } finally {
    await sink.close();
  }
}

/// 写可压缩文本：重复的日志行结构，接近真实日志的压缩比。
Future<void> _writeText(File file, int size, int seed) async {
  final sink = file.openWrite();
  final words = [
    'backup',
    'upload',
    'verify',
    'manifest',
    'checkpoint',
    'retry',
    'webdav',
    'propfind',
    'mkcol',
    'checksum',
    'sha256',
    'throttle',
  ];
  var written = 0;
  var line = seed * 100000;
  final buffer = StringBuffer();
  try {
    while (written < size) {
      buffer.clear();
      for (var i = 0; i < 64; i++) {
        line++;
        final w = words[(line + i) % words.length];
        buffer.write(
          '2026-12-01T08:${(line % 60).toString().padLeft(2, '0')}:'
          '${(line % 60).toString().padLeft(2, '0')} INFO '
          'task=$w run=$line bytes=${line * 37 % 100000} '
          'phase=$w status=ok\n',
        );
      }
      final chunk = buffer.toString();
      sink.write(chunk);
      written += chunk.length;
    }
  } finally {
    await sink.close();
  }
}

Future<_Result> _runCase({
  required String label,
  required String outputPath,
  required List<_Entry> entries,
  required int level,
  required bool storeCompressed,
}) async {
  final out = File(outputPath);
  if (await out.exists()) await out.delete();

  final baseline = ProcessInfo.currentRss;
  final peak = <int>[baseline];
  final sampler = Timer.periodic(const Duration(milliseconds: 20), (_) {
    peak.add(ProcessInfo.currentRss);
  });

  var stored = 0;
  final stopwatch = Stopwatch()..start();
  final encoder = ZipFileEncoder();
  encoder.create(outputPath, level: level);
  try {
    for (final entry in entries) {
      final ext = p.extension(entry.file.path).replaceFirst('.', '');
      final store = storeCompressed && storedExtensions.contains(ext);
      if (store) stored++;
      await encoder.addFile(
        entry.file,
        entry.archiveName,
        store ? ZipFileEncoder.store : level,
      );
    }
  } finally {
    await encoder.close();
    stopwatch.stop();
    sampler.cancel();
  }
  peak.add(ProcessInfo.currentRss);

  final inputBytes = entries.fold<int>(0, (sum, e) => sum + e.bytes);
  return _Result(
    label: label,
    seconds: stopwatch.elapsedMicroseconds / 1e6,
    inputBytes: inputBytes,
    outputBytes: await out.length(),
    peakRss: peak.reduce(max),
    baselineRss: baseline,
    storedEntries: stored,
  );
}

void _printRow(_Result r) {
  stdout.writeln(
    '${r.label.padRight(12)} '
    '${r.seconds.toStringAsFixed(2).padLeft(7)}s  '
    '${r.throughput.toStringAsFixed(1).padLeft(7)}MB/s  '
    '产物 ${(r.outputBytes / _mb).toStringAsFixed(1).padLeft(8)}MB  '
    '比 ${r.ratio.toStringAsFixed(3)}  '
    '增量 ${r.deltaMb.toStringAsFixed(1).padLeft(7)}MB'
    '${r.storedEntries > 0 ? '  直存 ${r.storedEntries} 项' : ''}',
  );
}

String _markdown(
  _Args args,
  List<_Entry> entries,
  int inputBytes,
  List<_Result> results,
) {
  final normal = results.firstWhere((r) => r.label == 'normal');
  final buffer = StringBuffer()
    ..writeln('# M4-T1 压缩引擎基准报告')
    ..writeln()
    ..writeln('> 由 `tool/zip_bench.dart` 生成，请勿手工编辑数据表。')
    ..writeln()
    ..writeln('## 环境')
    ..writeln()
    ..writeln(
      '- 运行平台：${Platform.operatingSystem} '
      '${Platform.operatingSystemVersion}',
    )
    ..writeln('- Dart：${Platform.version.split(' ').first}')
    ..writeln('- archive：${_archiveVersion()}')
    ..writeln(
      '- 数据集：${(inputBytes / _mb).toStringAsFixed(0)}MB / '
      '${entries.length} 个文件（文本 40%、图片 30%、视频 30%）',
    )
    ..writeln(
      '- 编码路径：`ZipFileEncoder` + `ZipEncoder(streamed: true)`，'
      '逐文件流式读写',
    )
    ..writeln()
    ..writeln('## 结果')
    ..writeln()
    ..writeln('| 等级 | 耗时(s) | 吞吐(MB/s) | 产物(MB) | 压缩比 | 内存增量(MB) |')
    ..writeln('|---|---|---|---|---|---|');
  for (final r in results) {
    buffer.writeln(
      '| ${r.label} | ${r.seconds.toStringAsFixed(2)} | '
      '${r.throughput.toStringAsFixed(1)} | '
      '${(r.outputBytes / _mb).toStringAsFixed(1)} | '
      '${r.ratio.toStringAsFixed(3)} | '
      '${r.deltaMb.toStringAsFixed(1)} |',
    );
  }
  buffer
    ..writeln()
    ..writeln('## 结论')
    ..writeln()
    ..writeln(
      '- 门槛（normal ≥ 30MB/s）：'
      '${normal.throughput >= 30 ? '**达标**' : '**未达标**'}'
      '（实测 ${normal.throughput.toStringAsFixed(1)}MB/s）',
    );
  final optimized = results.where((r) => r.label == 'normal+直存');
  if (optimized.isNotEmpty) {
    buffer.writeln(
      '- 直存优化（normal 等级 + 已压缩类型 store）：吞吐 ×'
      '${(optimized.first.throughput / normal.throughput).toStringAsFixed(2)}，'
      '产物比 ${normal.ratio.toStringAsFixed(3)} → '
      '${optimized.first.ratio.toStringAsFixed(3)}',
    );
  }
  buffer
    ..writeln(
      '- 内存增量上限：'
      '${results.map((r) => r.deltaMb).reduce(max).toStringAsFixed(1)}MB'
      '（目标 ≤200MB；增量 = 压缩期间 RSS 峰值 − 作业开始前基线，'
      '不含 Dart VM 自身基线）',
    )
    ..writeln(
      '- 直存后缀清单（默认开启，可在压缩设置关闭）：'
      '`${storedExtensions.join('/')}`',
    )
    ..writeln();
  return buffer.toString();
}

String _share(List<_Entry> entries, String kind, int total) {
  final bytes = entries
      .where((e) => e.kind == kind)
      .fold<int>(0, (sum, e) => sum + e.bytes);
  return total == 0 ? '0%' : '${(bytes / total * 100).toStringAsFixed(0)}%';
}

String _archiveVersion() {
  // 不引入 package:pub_semver，直接从 lock 文件读取，缺失时返回 unknown。
  try {
    final lock = File('pubspec.lock').readAsStringSync();
    final match = RegExp(
      r'^  archive:\n(?:.*\n)*?    version: "([^"]+)"',
      multiLine: true,
    ).firstMatch(lock);
    return match?.group(1) ?? 'unknown';
  } on FileSystemException {
    return 'unknown';
  }
}

class _Args {
  _Args({
    required this.sizeMb,
    required this.levels,
    required this.keep,
    required this.reuse,
    this.dir,
    this.report,
  });

  final int sizeMb;
  final List<String> levels;
  final bool keep;
  final bool reuse;
  final String? dir;
  final String? report;
}

_Args _parseArgs(List<String> argv) {
  var sizeMb = 1024;
  var levels = ['store', 'fast', 'normal', 'max'];
  var keep = false;
  var reuse = false;
  String? dir;
  String? report;

  for (final arg in argv) {
    if (arg.startsWith('--size=')) {
      sizeMb = int.parse(arg.substring('--size='.length));
    } else if (arg.startsWith('--levels=')) {
      levels = arg.substring('--levels='.length).split(',');
      for (final level in levels) {
        if (!levelMap.containsKey(level)) {
          throw ArgumentError('未知等级 $level，可选 ${levelMap.keys.join('/')}');
        }
      }
    } else if (arg.startsWith('--dir=')) {
      dir = arg.substring('--dir='.length);
    } else if (arg.startsWith('--report=')) {
      report = arg.substring('--report='.length);
    } else if (arg == '--keep') {
      keep = true;
    } else if (arg == '--reuse') {
      reuse = true;
    } else if (arg == '--help' || arg == '-h') {
      stdout.writeln(
        '用法: dart run tool/zip_bench.dart [--size=MB] [--levels=a,b] '
        '[--dir=path] [--report=path] [--keep] [--reuse]',
      );
      exit(0);
    }
  }
  return _Args(
    sizeMb: sizeMb,
    levels: levels,
    keep: keep,
    reuse: reuse,
    dir: dir,
    report: report,
  );
}
