import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app/providers.dart';
import '../core/app_info.dart';
import '../core/errors/app_error.dart';
import '../core/logging/app_logger.dart';
import '../data/archive/archive_engine.dart';
import '../data/archive/archive_verify.dart';
import '../data/local/compress_archive_stats.dart';
import '../data/local/compress_task_snapshot_store.dart';
import '../data/services/local_compress_run_service.dart';
import '../data/services/compress_run_coordinator.dart';
import '../data/services/direct_run_service.dart';
import '../data/services/target_resolver.dart';
import '../data/verify/hash.dart';
import '../data/verify/local_sync_snapshot_store.dart';
import '../data/verify/sync_snapshot.dart';
import '../data/webdav/remote_scanner.dart';
import '../domain/models/remote.dart';
import '../domain/models/remote_config.dart';
import '../domain/models/remote_entry.dart';
import '../domain/models/run_record.dart';
import '../domain/models/sync_trash.dart';
import '../domain/models/task.dart';
import '../domain/models/transfer_settings.dart';
import '../domain/models/compress_task_snapshot.dart';
import '../domain/models/fs_entry.dart';
import '../domain/planning/compress_planner.dart';
import '../domain/planning/compress_task_planner.dart';
import '../domain/planning/diff_planner.dart';
import '../domain/rules/exclude_rule_engine.dart';
import '../domain/rules/path_utils.dart';
import '../domain/run/compress_run.dart';
import '../domain/scanning/local_scanner.dart';
import '../domain/services/remote_service.dart';
import '../domain/services/task_service.dart';
import '../features/remote/application/remote_browser.dart';
import 'bench_context.dart';

/// 单步执行结果。
class StepResult {
  StepResult({
    required this.index,
    required this.op,
    required this.ok,
    this.detail = const {},
    this.errors = const [],
    this.error,
  });

  final int index;
  final String op;
  final bool ok;
  final Map<String, Object?> detail;
  final List<String> errors;

  /// 抛出异常时的类型与消息（断言失败时为 null）。
  final String? error;

  Map<String, Object?> toJson() => {
    'index': index,
    'op': op,
    'ok': ok,
    if (detail.isNotEmpty) 'detail': detail,
    if (errors.isNotEmpty) 'errors': errors,
    if (error != null) 'error': error,
  };
}

/// 场景执行器：按 JSON 里的步骤驱动真实业务代码，逐步断言。
///
/// 存在的意义：同步/压缩这类功能靠手点很难覆盖全组合（4 种方向 × 2 种模式 ×
/// 各种配置项 × 增删改），而每一步的期望又非常确定——正适合写成数据驱动脚本。
class ScenarioRunner {
  ScenarioRunner({
    required this.container,
    required this.name,
    required this.root,
    this.remoteId = '',
    this.stopOnFailure = false,
  });

  final ProviderContainer container;
  final String name;
  final String root;

  /// 用例里 `${remote}` 展开成它：真实 WebDAV 的远端 id 是用户在界面里建的，
  /// 不该写死在用例文件里。
  final String remoteId;
  final bool stopOnFailure;

  final List<StepResult> _results = [];
  final List<String> _failures = [];

  List<StepResult> get results => List.unmodifiable(_results);

  bool get ok => _failures.isEmpty;

  List<String> get failures => List.unmodifiable(_failures);

  TaskService get _tasks => container.read(taskServiceProvider);

  /// 执行整份场景。
  Future<void> run(List<Object?> steps) async {
    for (var i = 0; i < steps.length; i++) {
      final raw = steps[i];
      if (raw is! Map) {
        _record(
          StepResult(
            index: i,
            op: '(invalid)',
            ok: false,
            error: 'step 必须是对象：$raw',
          ),
        );
        continue;
      }
      final step = _subst(raw.cast<String, Object?>()) as Map<String, Object?>;
      final op = step['op'] as String? ?? '';
      final label = step['label'] as String?;
      final before = _failures.length;
      Map<String, Object?> detail = const {};
      String? thrown;
      try {
        detail = await _dispatch(op, step);
      } on Object catch (error, stack) {
        thrown = '$error';
        _failures.add(
          '#$i $op${label == null ? '' : ' ($label)'} 抛出异常：$error'
          '\n${_trimStack(stack)}',
        );
      }
      final failed = _failures.length > before;
      _record(
        StepResult(
          index: i,
          op: label == null ? op : '$op · $label',
          ok: !failed,
          detail: detail,
          errors: _failures.sublist(before),
          error: thrown,
        ),
      );
      if (failed && stopOnFailure) break;
    }
  }

  void _record(StepResult result) {
    _results.add(result);
    if (!result.ok && result.errors.isEmpty && result.error != null) {
      _failures.add('#${result.index} ${result.op} 抛出异常：${result.error}');
    }
  }

  // ---------------------------------------------------------------- 断言

  void _check(int index, bool condition, String message) {
    if (!condition) _failures.add('#$index $message');
  }

  // ---------------------------------------------------------------- 分发

  Future<Map<String, Object?>> _dispatch(
    String op,
    Map<String, Object?> step,
  ) async {
    switch (op) {
      case 'log':
        return {'message': step['message'] ?? ''};
      case 'fs.reset':
        return _fsReset(step);
      case 'fs.write':
        return _fsWrite(step);
      case 'fs.mkdir':
        return _fsMkdir(step);
      case 'fs.delete':
        return _fsDelete(step);
      case 'fs.touch':
        return _fsTouch(step);
      case 'fs.expect':
        return _fsExpect(step);
      case 'dir.expect':
        return _dirExpect(step);
      case 'zip.expect':
        return _zipExpect(step);
      case 'remote.probe':
        return _remoteProbe(step);
      case 'remote.expect':
        return _remoteExpect(step);
      case 'remote.rm':
        return _remoteRemove(step);
      case 'remote.mkdir':
        return _remoteMkdir(step);
      case 'remote.move':
        return _remoteMove(step);
      case 'remote.copy':
        return _remoteCopy(step);
      case 'remote.delete':
        return _remoteDelete(step);
      case 'remote.upload':
        return _remoteUpload(step);
      case 'remote.download':
        return _remoteDownload(step);
      case 'remote.selection':
        return _remoteSelection(step);
      case 'log.mark':
        return _logMark(step);
      case 'log.expect':
        return _logExpect(step);
      case 'wait':
        // 真实文件系统的时间戳粒度、服务端 mtime 精度都可能是秒级，
        // 「改完立刻再跑」会撞在同一个窗口里，需要显式等一等。
        final ms = step['ms'] as int? ?? 1000;
        await Future<void>.delayed(Duration(milliseconds: ms));
        return {'ms': ms};
      case 'task.save':
        return _taskSave(step);
      case 'task.delete':
        return _taskDelete(step);
      case 'task.expect':
        return _taskExpect(step);
      case 'settings.set':
        return _settingsSet(step);
      case 'transfer.set':
        return _transferSet(step);
      case 'bench.transfer':
        return _benchTransfer(step);
      case 'diff':
        return _diff(step);
      case 'snapshot.expect':
        return _snapshotExpect(step);
      case 'snapshot.seed':
        return _snapshotSeed(step);
      case 'snapshot.rm':
        return _snapshotRemove(step);
      case 'run':
        return _run(step);
      case 'compress.inspect':
        return _compressInspect(step);
      case 'compress.run':
        return _compressRun(step);
      default:
        throw AppError(
          AppErrorCategory.internal,
          code: 'cli.unknownOp',
          message: '未知步骤类型：$op',
        );
    }
  }

  // ---------------------------------------------------------------- 文件系统

  String _path(Object? value) {
    final raw = (value as String? ?? '').trim();
    if (raw.isEmpty) {
      throw AppError(
        AppErrorCategory.internal,
        code: 'cli.path.empty',
        message: '步骤缺少 path',
      );
    }
    return p.normalize(p.isAbsolute(raw) ? raw : p.join(root, raw));
  }

  Future<Map<String, Object?>> _fsReset(Map<String, Object?> step) async {
    final dir = Directory(_path(step['path']));
    // 快照库可能就开在这个目录下（`.compress-state`）：不先关连接，
    // Windows 上有打开句柄的目录删不掉。
    if (_store != null) {
      _store!.close();
      _store = null;
    }
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    return {'path': dir.path};
  }

  Future<Map<String, Object?>> _fsWrite(Map<String, Object?> step) async {
    final file = File(_path(step['path']));
    await file.parent.create(recursive: true);
    final bytes = step['bytes'];
    if (bytes is int) {
      // 造大文件时不想把几 MB 字符串塞进 JSON，用填充字节现场生成。
      final fill = (step['fill'] as String? ?? 'x');
      final unit = utf8.encode(fill.isEmpty ? 'x' : fill);
      final buffer = List<int>.filled(bytes, unit[0]);
      if (unit.length > 1) {
        for (var i = 0; i < bytes; i++) {
          buffer[i] = unit[i % unit.length];
        }
      }
      await file.writeAsBytes(buffer, flush: true);
      return {'path': file.path, 'bytes': bytes};
    }
    final content = step['content'] as String? ?? '';
    await file.writeAsString(content, flush: true);
    return {'path': file.path, 'bytes': content.length};
  }

  Future<Map<String, Object?>> _fsMkdir(Map<String, Object?> step) async {
    final dir = Directory(_path(step['path']));
    await dir.create(recursive: true);
    return {'path': dir.path};
  }

  Future<Map<String, Object?>> _fsDelete(Map<String, Object?> step) async {
    final path = _path(step['path']);
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
      return {'deleted': 'file', 'path': path};
    }
    final dir = Directory(path);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
      return {'deleted': 'dir', 'path': path};
    }
    return {'deleted': 'none', 'path': path};
  }

  /// 只把 mtime 往后推，内容与大小都不动。
  ///
  /// 「文件大小与修改时间」档正是靠这一条判定修改，用 [fs.write] 验证不了
  /// （写内容会顺带变大小），所以单独给一个步骤。
  Future<Map<String, Object?>> _fsTouch(Map<String, Object?> step) async {
    final path = _path(step['path']);
    final file = File(path);
    if (!await file.exists()) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'cli.fs.notFound',
        message: '文件不存在：$path',
      );
    }
    final seconds = (step['seconds'] as num?)?.toInt() ?? 60;
    final stat = await file.stat();
    final modified = stat.modified.add(Duration(seconds: seconds));
    await file.setLastModified(modified);
    return {'path': path, 'modified': modified.toIso8601String()};
  }

  Future<Map<String, Object?>> _fsExpect(Map<String, Object?> step) async {
    final path = _path(step['path']);
    final expectExists = step['exists'] as bool? ?? true;
    final file = File(path);
    final exists = await file.exists();
    final index = _results.length;
    _check(
      index,
      exists == expectExists,
      '$path 存在性期望 $expectExists，实际 $exists',
    );
    final detail = <String, Object?>{'path': path, 'exists': exists};
    if (!exists) return detail;

    if (step.containsKey('content')) {
      final actual = await file.readAsString();
      final expected = step['content'] as String;
      _check(
        index,
        actual == expected,
        '$path 内容不符：期望 "$expected"，实际 "$actual"',
      );
      detail['content'] = actual;
    }
    if (step['size'] is int) {
      final actual = await file.length();
      _check(
        index,
        actual == step['size'],
        '$path 大小期望 ${step['size']}，实际 $actual',
      );
      detail['size'] = actual;
    }
    // 真实网络下「内容对不对」只能靠哈希：大小一样、字节不同的情况太常见
    // （续传偏移算错、写入被截断都会保持大小不变）。
    if (step['sha256'] is String) {
      final actual = await hashFile(path, ChecksumPolicy.sha256);
      final expected = (step['sha256'] as String).toLowerCase();
      _check(
        index,
        actual == expected,
        '$path sha256 不符：期望 $expected，实际 $actual',
      );
      detail['sha256'] = actual;
    }
    // 不写死哈希：拿另一份文件（通常是源文件）当基准，字节一致才算通过。
    if (step['sameAs'] is String) {
      final other = _path(step['sameAs']);
      final mine = await hashFile(path, ChecksumPolicy.sha256);
      final theirs = await hashFile(other, ChecksumPolicy.sha256);
      _check(index, mine == theirs, '$path 与 $other 内容不一致：$mine vs $theirs');
      detail['sha256'] = mine;
    }
    // 压缩级别这类「只能比大小」的断言：store 与 max 的产物体积差一个量级。
    if (step['minSize'] is int || step['maxSize'] is int) {
      final actual = detail['size'] as int? ?? await file.length();
      detail['size'] = actual;
      if (step['minSize'] is int) {
        final min = step['minSize'] as int;
        _check(index, actual >= min, '$path 大小期望 ≥ $min，实际 $actual');
      }
      if (step['maxSize'] is int) {
        final max = step['maxSize'] as int;
        _check(index, actual <= max, '$path 大小期望 ≤ $max，实际 $actual');
      }
    }
    return detail;
  }

  /// 精确比对目录内容（默认只看直接子项）。
  Future<Map<String, Object?>> _dirExpect(Map<String, Object?> step) async {
    final dir = Directory(_path(step['path']));
    final index = _results.length;
    final recursive = step['recursive'] as bool? ?? false;
    if (!await dir.exists()) {
      _check(index, false, '${dir.path} 不存在，无法比对目录内容');
      return {'path': dir.path, 'exists': false};
    }
    final files = <String>[];
    final dirs = <String>[];
    // `.qbackup/` 是应用自己写的清单目录，`.Delete/` 是同步垃圾箱，都不属于
    // 用户数据，默认不参与比对。
    final ignore = step.containsKey('ignore')
        ? (step['ignore'] as List).cast<String>()
        : const ['.qbackup', SyncTrash.dirName];
    bool ignored(String rel) =>
        ignore.any((prefix) => rel == prefix || rel.startsWith('$prefix/'));
    await for (final entity in dir.list(
      recursive: recursive,
      followLinks: false,
    )) {
      final rel = PathUtils.normalize(p.relative(entity.path, from: dir.path));
      if (rel.isEmpty || ignored(rel)) continue;
      if (entity is Directory) {
        dirs.add(rel);
      } else {
        files.add(rel);
      }
    }
    files.sort();
    dirs.sort();
    final detail = <String, Object?>{};

    if (step['files'] is List) {
      final expected = (step['files'] as List).cast<String>().toList()..sort();
      _check(
        index,
        _sameList(expected, files),
        '${dir.path} 文件列表不符：期望 $expected，实际 $files',
      );
    }
    if (step['dirs'] is List) {
      final expected = (step['dirs'] as List).cast<String>().toList()..sort();
      _check(
        index,
        _sameList(expected, dirs),
        '${dir.path} 子目录列表不符：期望 $expected，实际 $dirs',
      );
    }
    // 整棵树比对：文件名集合 + 每个文件的内容哈希。同步的最终验收就是这个。
    if (step['sameAs'] is String) {
      final other = Directory(_path(step['sameAs']));
      if (!await other.exists()) {
        _check(index, false, '${other.path} 不存在，无法比对目录树');
      } else {
        final mine = await _treeHashes(dir);
        final theirs = await _treeHashes(other);
        final missing = theirs.keys.where((k) => !mine.containsKey(k)).toList()
          ..sort();
        final extra = mine.keys.where((k) => !theirs.containsKey(k)).toList()
          ..sort();
        final differing = [
          for (final key in theirs.keys)
            if (mine[key] != null && mine[key] != theirs[key]) key,
        ]..sort();
        _check(
          index,
          missing.isEmpty && extra.isEmpty && differing.isEmpty,
          '${dir.path} 与 ${other.path} 不一致：'
          '缺少 $missing，多出 $extra，内容不同 $differing',
        );
        detail['sameAs'] = other.path;
      }
    }
    return {'path': dir.path, 'files': files, 'dirs': dirs, ...detail};
  }

  /// 相对路径 → sha256。跳过应用自己的 `.qbackup/`、同步垃圾箱 `.Delete/`
  /// 与传输中间产物。
  Future<Map<String, String>> _treeHashes(Directory dir) async {
    final result = <String, String>{};
    final trash = '${SyncTrash.dirName}/';
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = PathUtils.normalize(p.relative(entity.path, from: dir.path));
      if (rel.startsWith('.qbackup/') ||
          rel.startsWith(trash) ||
          rel.endsWith('.partial')) {
        continue;
      }
      result[rel] = await hashFile(entity.path, ChecksumPolicy.sha256);
    }
    return result;
  }

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 只解析中央目录，断言压缩包里的条目清单。
  Future<Map<String, Object?>> _zipExpect(Map<String, Object?> step) async {
    final path = _path(step['path']);
    final index = _results.length;
    final entries = await listZip(path, password: step['password'] as String?);
    final files = [
      for (final entry in entries)
        if (!entry.isDirectory) entry.name,
    ]..sort();
    final dirs = [
      for (final entry in entries)
        if (entry.isDirectory) entry.name,
    ]..sort();
    if (step['files'] is List) {
      final expected = (step['files'] as List).cast<String>().toList()..sort();
      _check(
        index,
        _sameList(expected, files),
        '$path 条目不符：期望 $expected，实际 $files',
      );
    }
    if (step['dirs'] is List) {
      final expected = (step['dirs'] as List).cast<String>().toList()..sort();
      _check(
        index,
        _sameList(expected, dirs),
        '$path 目录条目不符：期望 $expected，实际 $dirs',
      );
    }
    return {'path': path, 'files': files, 'dirs': dirs};
  }

  // ---------------------------------------------------------------- 远端

  /// 目标端能力探测：真实 WebDAV 的「能不能写、有没有服务端哈希」只能问服务端。
  Future<Map<String, Object?>> _remoteProbe(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final caps = await container.read(remoteServiceProvider).capabilities(cfg);
    final detail = <String, Object?>{
      'kind': cfg.kind.name,
      'server': caps.server,
      'canWrite': caps.canWrite,
      'ocChecksum': caps.ocChecksum,
      'davClasses': caps.davClasses.join(','),
      'quotaAvailableBytes': caps.quotaAvailableBytes ?? -1,
    };
    _assertExpected(step['expect'], detail);
    return detail;
  }

  /// 比对远端目录内容。路径相对任务的远端根，避免用例里写死完整地址。
  Future<Map<String, Object?>> _remoteExpect(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final index = _results.length;

    final rel = (step['path'] as String? ?? '').trim();
    final root = PathUtils.normalize(task.remote.path);
    final target = rel.isEmpty
        ? root
        : PathUtils.normalize(p.posix.join(root, rel));

    final files = <String>[];
    final dirs = <String>[];
    final sizes = <String, int>{};
    // 应用自己写的目录不算用户数据：`.qbackup` 是同步快照，`.Delete` 是
    // 「同步不删除文件」的垃圾箱。用例断言的是**被同步的那棵树**，这两者
    // 都不在里面。要断言垃圾箱内容就显式 `path: ".Delete"`，或者 `ignore: []`。
    final ignore = step.containsKey('ignore')
        ? (step['ignore'] as List).cast<String>()
        : const ['.qbackup', SyncTrash.dirName];
    bool ignored(String rel) =>
        ignore.any((prefix) => rel == prefix || rel.startsWith('$prefix/'));
    try {
      final scan = await RemoteScanner(
        list: (path) => service.list(cfg, path),
        concurrency: 2,
      ).scan(target);
      // key 才是相对路径；RemoteEntry.path 是服务端给的完整路径。
      for (final entry in scan.entries.entries) {
        if (ignored(entry.key)) continue;
        if (entry.value.isDirectory) {
          dirs.add(entry.key);
        } else {
          files.add(entry.key);
          sizes[entry.key] = entry.value.size;
        }
      }
    } on AppError catch (error) {
      // 远端目录不存在等价于「空的」：首次运行就是这个状态。
      if (error.code != 'webdav.notFound' && error.code != 'local.notFound') {
        rethrow;
      }
    }
    files.sort();
    dirs.sort();

    if (step['files'] is List) {
      final expected = (step['files'] as List).cast<String>().toList()..sort();
      _check(
        index,
        _sameList(expected, files),
        '$target 远端文件列表不符：期望 $expected，实际 $files',
      );
    }
    if (step['dirs'] is List) {
      final expected = (step['dirs'] as List).cast<String>().toList()..sort();
      _check(
        index,
        _sameList(expected, dirs),
        '$target 远端目录列表不符：期望 $expected，实际 $dirs',
      );
    }
    if (step['sizes'] is Map) {
      final expected = (step['sizes'] as Map).cast<String, Object?>();
      for (final entry in expected.entries) {
        final actual = sizes[entry.key];
        _check(
          index,
          '$actual' == '${entry.value}',
          '${entry.key} 远端大小期望 ${entry.value}，实际 $actual',
        );
      }
    }
    return {'path': target, 'files': files, 'dirs': dirs, 'sizes': sizes};
  }

  /// 删远端文件或目录，用于测试前清场。
  ///
  /// 优先一次 DELETE（RFC 4918 要求对集合递归删除）；个别服务端对不带尾斜杠
  /// 的集合路径会挑食，所以失败后退化成「先列子项、逐个删、再删目录」。
  Future<Map<String, Object?>> _remoteRemove(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final rel = (step['path'] as String? ?? '').trim();
    final root = PathUtils.normalize(task.remote.path);
    final target = rel.isEmpty
        ? root
        : PathUtils.normalize(p.posix.join(root, rel));
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    if (remover == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.remote.notRemovable',
        message: '当前目标端不支持删除',
      );
    }
    final mode = await _removeTree(service, remover, cfg, target);
    return {'path': target, 'mode': mode};
  }

  Future<String> _removeTree(
    RemoteService service,
    RemoteFileRemover remover,
    RemoteConfig cfg,
    String path,
  ) async {
    try {
      await remover.delete(cfg, path);
      return 'direct';
    } on AppError catch (error) {
      if (error.category == AppErrorCategory.auth) rethrow;
    }
    final List<RemoteEntry> children;
    try {
      children = await service.list(cfg, path);
    } on AppError catch (error) {
      if (error.code == 'webdav.notFound' || error.code == 'local.notFound') {
        return 'missing';
      }
      rethrow;
    }
    for (final child in children) {
      final childPath = PathUtils.normalize(child.path);
      if (childPath == path) continue;
      if (child.isDirectory) {
        await _removeTree(service, remover, cfg, childPath);
      } else {
        await remover.delete(cfg, childPath);
      }
    }
    await remover.delete(cfg, path);
    return 'recursive';
  }

  /// 远端相对路径 → 绝对路径（相对任务的远端根）。
  String _remoteTarget(Task task, Object? value) {
    final root = PathUtils.normalize(task.remote.path);
    final rel = PathUtils.normalize(value as String? ?? '');
    if (rel.isEmpty) return root;
    return PathUtils.normalize(p.posix.join(root, rel));
  }

  /// 新建远端目录（远端页的「新建文件夹」）。
  Future<Map<String, Object?>> _remoteMkdir(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final path = _remoteTarget(task, step['path']);
    await container.read(remoteServiceProvider).mkdir(cfg, path);
    return {'path': path};
  }

  /// 重命名 / 剪切粘贴：两者在协议层都是 MOVE。
  Future<Map<String, Object?>> _remoteMove(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    if (mover == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.remote.notMovable',
        message: '当前目标端不支持移动',
      );
    }
    final from = _remoteTarget(task, step['from']);
    final to = _remoteTarget(task, step['to']);
    await mover.move(cfg, from, to);
    return {'from': from, 'to': to};
  }

  /// 复制 / 复制粘贴：服务端 COPY，集合整棵复制。
  Future<Map<String, Object?>> _remoteCopy(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final copier = service is RemoteFileCopier
        ? service as RemoteFileCopier
        : null;
    if (copier == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.remote.notCopyable',
        message: '当前目标端不支持复制',
      );
    }
    final from = _remoteTarget(task, step['from']);
    final to = _remoteTarget(task, step['to']);
    await copier.copy(cfg, from, to);
    return {'from': from, 'to': to};
  }

  /// 批量删除（远端页的「删除」与「删除选中」）。`path` 与 `paths` 等价。
  Future<Map<String, Object?>> _remoteDelete(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    if (remover == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.remote.notRemovable',
        message: '当前目标端不支持删除',
      );
    }
    final raws = <Object?>[
      if (step['path'] != null) step['path'],
      ...?step['paths'] as List?,
    ];
    if (raws.isEmpty) {
      throw AppError(
        AppErrorCategory.internal,
        code: 'cli.remote.empty',
        message: 'remote.delete 需要 path 或 paths',
      );
    }
    final deleted = <String>[];
    for (final raw in raws) {
      final path = _remoteTarget(task, raw);
      // 集合删除各家服务端脾气不同（有的对不带尾斜杠的集合挑食），
      // 复用 _removeTree 的「先直删、失败再递归」策略。
      await _removeTree(service, remover, cfg, path);
      deleted.add(path);
    }
    return {'deleted': deleted};
  }

  /// 上传本地文件到远端（远端页的「上传文件 / 上传文件夹」最终都走这里）。
  Future<Map<String, Object?>> _remoteUpload(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final local = _path(step['local']);
    final remotePath = _remoteTarget(task, step['remote']);
    final handle = await container
        .read(remoteServiceProvider)
        .upload(cfg, local, remotePath);
    await handle.done;
    return {'local': local, 'remote': remotePath};
  }

  /// 从远端下载到本地（远端页的「下载」，目标目录由用户选）。
  Future<Map<String, Object?>> _remoteDownload(
    Map<String, Object?> step,
  ) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final remotePath = _remoteTarget(task, step['remote']);
    final local = _path(step['local']);
    await File(local).parent.create(recursive: true);
    final handle = await container
        .read(remoteServiceProvider)
        .download(cfg, remotePath, local);
    await handle.done;
    return {'remote': remotePath, 'local': local};
  }

  /// 多选状态机：全选 / 反选 / 取消全选 / 单选切换 / 进出多选。
  ///
  /// 这些是纯 UI 状态，不碰网络；但「全选之后反选应该是空集」这类语义最容易
  /// 写错，所以照样用真实控制器跑一遍。`actions` 支持一串连续动作，
  /// 每条都可以带自己的 entries，最后统一断言选中集。
  Future<Map<String, Object?>> _remoteSelection(
    Map<String, Object?> step,
  ) async {
    final index = _results.length;
    final controller = container.read(remoteBrowserProvider.notifier);
    if (step['reset'] != false) {
      controller.selectRemote(step['remote'] as String? ?? remoteId);
      controller.enter(step['path'] as String? ?? '');
    }

    final sharedEntries = [
      for (final value in (step['entries'] as List? ?? const [])) '$value',
    ];
    final actions = <Map<String, Object?>>[
      if (step['action'] != null) step,
      for (final value in (step['actions'] as List? ?? const []))
        (value as Map).cast<String, Object?>(),
    ];
    for (final action in actions) {
      final entries = action['entries'] is List
          ? [for (final value in action['entries'] as List) '$value']
          : sharedEntries;
      switch (action['action']) {
        case 'selectAll':
          controller.selectAll(entries);
        case 'invert':
          controller.invertSelection(entries);
        case 'clear':
          controller.clearSelection();
        case 'toggle':
          controller.toggle(action['toggle'] as String? ?? '');
        case 'selecting':
          controller.setSelecting(action['value'] as bool? ?? true);
        case 'enter':
          controller.enter(action['path'] as String? ?? '');
        default:
          throw AppError(
            AppErrorCategory.internal,
            code: 'cli.remote.unknownSelection',
            message: '未知的选择动作：${action['action']}',
          );
      }
    }

    final state = container.read(remoteBrowserProvider);
    final selected = state.selection.toList()..sort();
    final detail = <String, Object?>{
      'selection': selected,
      'selecting': state.selecting,
      'path': state.path,
    };
    if (step['expect'] is List) {
      final expected = [for (final value in step['expect'] as List) '$value']
        ..sort();
      _check(
        index,
        _sameList(expected, selected),
        '选中集不符：期望 $expected，实际 $selected',
      );
    }
    if (step['expectSelecting'] is bool) {
      _check(
        index,
        state.selecting == step['expectSelecting'],
        '多选模式期望 ${step['expectSelecting']}，实际 ${state.selecting}',
      );
    }
    if (step['expectPath'] is String) {
      _check(
        index,
        state.path == step['expectPath'],
        '当前路径期望 ${step['expectPath']}，实际 ${state.path}',
      );
    }
    return detail;
  }

  // ---------------------------------------------------------------- 日志

  final Map<String, int> _logMarks = {};

  /// 记一个字节偏移，之后 [log.expect] 只看这个点之后写入的内容。
  Future<Map<String, Object?>> _logMark(Map<String, Object?> step) async {
    final name = step['name'] as String? ?? 'default';
    final path = AppLogger.instance.logFilePath;
    final offset = path == null
        ? 0
        : File(path).existsSync()
        ? await File(path).length()
        : 0;
    _logMarks[name] = offset;
    return {'name': name, 'offset': offset};
  }

  /// 断言日志里出现（或不出现）某些片段。
  ///
  /// 真实网络下「断点续传到底续上没有」没法从文件内容反推——续传和全量重下
  /// 的最终字节完全一样。日志里的 `resumedFrom=` 是唯一能直接观察到的证据。
  Future<Map<String, Object?>> _logExpect(Map<String, Object?> step) async {
    final index = _results.length;
    final path = AppLogger.instance.logFilePath;
    if (path == null || !File(path).existsSync()) {
      _check(index, false, '日志文件不可用（未初始化？）');
      return {'available': false};
    }
    final from = _logMarks[step['from'] as String? ?? ''] ?? 0;
    final file = File(path);
    final bytes = await file.readAsBytes();
    // 标记是字节偏移，必须按字节切——日志里有中文，按字符下标切会错位。
    final text = utf8.decode(
      from >= bytes.length ? const <int>[] : bytes.sublist(from),
      allowMalformed: true,
    );
    final detail = <String, Object?>{'bytes': text.length};
    final matched = <String, String>{};

    for (final needle in (step['contains'] as List? ?? const [])) {
      final value = '$needle';
      final hit = text.contains(value);
      _check(index, hit, '日志缺少片段：$value');
      if (hit) matched[value] = _lineWith(text, value);
    }
    for (final needle in (step['notContains'] as List? ?? const [])) {
      final value = '$needle';
      _check(index, !text.contains(value), '日志不应出现片段：$value');
    }
    if (matched.isNotEmpty) detail['matched'] = matched;
    return detail;
  }

  /// 取出包含 [needle] 的第一行，写进报告——「续传到底从多少字节开始」这类
  /// 信息只能从日志原文里看到，报告里直接带出来省得再翻日志。
  static String _lineWith(String text, String needle) {
    final at = text.indexOf(needle);
    if (at < 0) return '';
    final start = text.lastIndexOf('\n', at) + 1;
    final end = text.indexOf('\n', at);
    return text.substring(start, end < 0 ? text.length : end).trim();
  }

  // ------------------------------------------------------------ 压缩任务

  /// 压缩任务快照库固定落在用例根目录下，`fs.reset` 一并清掉，
  /// 用例重复跑的结果才一致（不会因为上次的快照把「新增」当成「无变化」）。
  CompressTaskSnapshotStore? _store;

  Future<CompressTaskSnapshotStore> get _compressStore async =>
      _store ??= await CompressTaskSnapshotStore.open(
        p.join(root, '.compress-state', 'compress.sqlite'),
      );

  Future<Task> _taskById(Object? value) async {
    final id = (value as String? ?? '').trim();
    if (id.isEmpty) {
      throw AppError(
        AppErrorCategory.internal,
        code: 'cli.task.id.missing',
        message: '步骤缺少 id',
      );
    }
    final task = await container.read(taskRepositoryProvider).findById(id);
    if (task == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.task.notFound',
        message: '任务不存在：$id',
      );
    }
    return task;
  }

  /// 重新扫一遍、重新比对，返回「当前该做什么」。
  Future<_CompressInspection> _inspectCompress(Task task) async {
    final config = task.compress;
    if (config == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.compress.notCompressTask',
        message: '任务 ${task.id} 没有压缩配置',
      );
    }
    final store = await _compressStore;
    final snapshot = await store.load(task.id);
    final entries = (await const LocalScanner().scan(task.local.path)).entries;
    const planner = CompressTaskPlanner();
    final candidates = planner.hashCandidates(
      config: config,
      checksum: task.checksum,
      previous: snapshot,
      entries: entries,
    );
    final checksums = <String, String>{};
    for (final path in candidates) {
      checksums[path] = await hashFile(
        '${task.local.path}/$path',
        task.checksum,
      );
    }
    final archives = await readArchiveStats(
      config: config,
      previous: snapshot,
      checksum: task.checksum,
      logScope: 'cli.compress',
    );
    final plan = planner.plan(
      config: config,
      checksum: task.checksum,
      entries: entries,
      previous: snapshot,
      fileChecksums: checksums,
      archives: archives,
    );
    return _CompressInspection(
      plan: plan,
      snapshot: snapshot ?? CompressTaskSnapshot.empty,
      entries: entries,
    );
  }

  Future<Map<String, Object?>> _compressInspect(
    Map<String, Object?> step,
  ) async {
    final task = await _taskById(step['id']);
    final inspection = await _inspectCompress(task);
    final plan = inspection.plan;
    final index = _results.length;

    final expect = step['expect'];
    if (expect is Map) {
      final rows = expect['rows'];
      if (rows is List) {
        for (final raw in rows) {
          if (raw is! Map) continue;
          final entry = raw.cast<String, Object?>();
          final root = entry['root'] as String? ?? '';
          final row = plan.rows
              .where((candidate) => candidate.rootRelPath == root)
              .toList();
          if (row.isEmpty) {
            _check(index, false, '缺少一级子文件夹 $root 的行');
            continue;
          }
          final status = entry['status'] as String?;
          if (status != null) {
            _check(
              index,
              row.single.status.name == status,
              '$root 状态期望 $status，实际 ${row.single.status.name}',
            );
          }
          final action = entry['action'] as String?;
          if (action != null) {
            _check(
              index,
              row.single.action.name == action,
              '$root 操作期望 $action，实际 ${row.single.action.name}',
            );
          }
          final changes = entry['changes'];
          if (changes is int) {
            _check(
              index,
              row.single.changes.length == changes,
              '$root 变动文件数期望 $changes，实际 ${row.single.changes.length}',
            );
          }
        }
      }
      if (expect['compress'] is int) {
        _check(
          index,
          plan.compressCount == expect['compress'],
          '待压缩数期望 ${expect['compress']}，实际 ${plan.compressCount}',
        );
      }
      if (expect['delete'] is int) {
        _check(
          index,
          plan.deleteCount == expect['delete'],
          '待删除数期望 ${expect['delete']}，实际 ${plan.deleteCount}',
        );
      }
      if (expect['checksum'] is String) {
        _check(
          index,
          task.checksum.name == expect['checksum'],
          '校验方式期望 ${expect['checksum']}，实际 ${task.checksum.name}',
        );
      }
      if (expect['hasWork'] is bool) {
        _check(
          index,
          plan.hasWork == expect['hasWork'],
          'hasWork 期望 ${expect['hasWork']}，实际 ${plan.hasWork}',
        );
      }
    }

    return {
      'checksum': task.checksum.name,
      'rows': [
        for (final row in plan.rows)
          {
            'root': row.rootRelPath,
            'status': row.status.name,
            'action': row.action.name,
            'changes': row.changes.length,
            'archives': [for (final archive in row.archives) archive.name],
          },
      ],
      'compress': plan.compressCount,
      'delete': plan.deleteCount,
      'hasWork': plan.hasWork,
    };
  }

  Future<Map<String, Object?>> _compressRun(Map<String, Object?> step) async {
    final task = await _taskById(step['id']);
    final inspection = await _inspectCompress(task);
    final service = LocalCompressRunService(
      engine: DartArchiveEngine(),
      store: await _compressStore,
    );
    final result = await service.run(
      task: task,
      plan: inspection.plan,
      entries: inspection.entries,
      snapshot: inspection.snapshot,
      password: step['password'] as String?,
    );

    final index = _results.length;
    final expect = step['expect'];
    if (expect is Map) {
      if (expect['ok'] is bool) {
        _check(
          index,
          result.ok == expect['ok'],
          '执行结果期望 ${expect['ok']}，实际 ${result.ok}',
        );
      }
      if (expect['written'] is int) {
        _check(
          index,
          result.writtenCount == expect['written'],
          '生成压缩包数期望 ${expect['written']}，实际 ${result.writtenCount}',
        );
      }
      if (expect['deleted'] is int) {
        _check(
          index,
          result.deletedCount == expect['deleted'],
          '删除压缩包数期望 ${expect['deleted']}，实际 ${result.deletedCount}',
        );
      }
      if (expect['failed'] is int) {
        _check(
          index,
          result.failed.length == expect['failed'],
          '失败数期望 ${expect['failed']}，实际 ${result.failed.length}',
        );
      }
    }

    return {
      'ok': result.ok,
      'written': result.writtenCount,
      'deleted': result.deletedCount,
      'failed': result.failed.length,
      'items': [
        for (final item in result.items)
          {
            'root': item.rootRelPath,
            'action': item.action.name,
            'written': item.written,
            'deleted': item.deleted,
            'ok': item.ok,
          },
      ],
    };
  }

  // ---------------------------------------------------------------- 任务

  Future<Map<String, Object?>> _taskSave(Map<String, Object?> step) async {
    final raw = step['task'];
    if (raw is! Map) {
      throw AppError(
        AppErrorCategory.internal,
        code: 'cli.task.missing',
        message: 'task.save 需要 task 字段',
      );
    }
    final task = Task.fromJson(raw.cast<String, Object?>());
    final existing = task.id.isEmpty
        ? null
        : await container.read(taskRepositoryProvider).findById(task.id);
    final saved = existing == null
        ? await _tasks.create(task)
        : await _tasks.update(task);
    return {
      'id': saved.id,
      'name': saved.name,
      'created': existing == null,
      'json': saved.toJson(),
    };
  }

  Future<Map<String, Object?>> _taskDelete(Map<String, Object?> step) async {
    final id = step['id'] as String? ?? '';
    await _tasks.delete(id);
    return {'id': id};
  }

  Future<Map<String, Object?>> _taskExpect(Map<String, Object?> step) async {
    final id = step['id'] as String? ?? '';
    final found = await container.read(taskRepositoryProvider).findById(id);
    final expectExists = step['exists'] as bool? ?? true;
    _check(
      _results.length,
      (found != null) == expectExists,
      '任务 $id 存在性期望 $expectExists，实际 ${found != null}',
    );
    return {'id': id, 'exists': found != null};
  }

  Future<Map<String, Object?>> _settingsSet(Map<String, Object?> step) async {
    final key = step['key'] as String? ?? '';
    final value = '${step['value'] ?? ''}';
    await container.read(settingsRepositoryProvider).setString(key, value);
    return {'key': key, 'value': value};
  }

  /// 「同步不删除文件」开关：读设置表，读不到按默认（开）。
  Future<bool> _keepDeleted() async {
    try {
      final raw = await container
          .read(settingsRepositoryProvider)
          .getString(SyncTrash.settingKey);
      return SyncTrash.parse(raw);
    } on Object {
      return SyncTrash.defaultEnabled;
    }
  }

  // ------------------------------------------------------------ 传输基准

  /// 改本轮生效的传输参数（并发/段长）。
  ///
  /// 走 [setCliTransferOverride] 而不是写设置表：设置表是用户的真实配置，
  /// 基准测试不该留下痕迹；而且 `WebDavRemoteService` 每次传输现读，改了
  /// 立刻生效，不用重建服务。
  Future<Map<String, Object?>> _transferSet(Map<String, Object?> step) async {
    if (step['reset'] == true) {
      setCliTransferOverride(null);
      return {'reset': true};
    }
    final next = cliTransferSettings.copyWith(
      uploadConcurrency: step['upload'] as int?,
      downloadConcurrency: step['download'] as int?,
      segmentSizeBytes: step['segmentSize'] as int?,
      segmentConcurrency: step['segment'] as int?,
    );
    setCliTransferOverride(next);
    return {
      'upload': next.uploadConcurrency,
      'download': next.downloadConcurrency,
      'segment': next.segmentConcurrency,
      'segmentSize': next.segmentSizeBytes,
    };
  }

  /// 传输基准：同一份数据按不同并发各跑一遍，**只统计 transfer 阶段的墙钟
  /// 时间**。
  ///
  /// 为什么要单独计时：扫描（本地 stat + 远端 PROPFIND）和校验的耗时与并发
  /// 无关，混进总时长会把并发收益摊薄，几 MB 的用例根本看不出差异。阶段切换
  /// 时间点由 `onPhase` 回调给出，transfer 结束于它之后第一个阶段。
  ///
  /// 每档跑 [rounds] 轮取中位数：真实网络抖动大，单次采样经常出现「并发反而
  /// 更慢」的假象。
  Future<Map<String, Object?>> _benchTransfer(Map<String, Object?> step) async {
    final task = await _task(step);
    final rawCases = step['cases'];
    if (rawCases is! List || rawCases.isEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.bench.cases',
        message: 'bench.transfer 需要非空 cases',
      );
    }
    final rounds = step['rounds'] as int? ?? 1;
    final upload = !task.direction.isRemoteToLocal;
    final baseSegment = cliTransferSettings.segmentSizeBytes;

    final cases = <Map<String, Object?>>[];
    for (final raw in rawCases) {
      if (raw is! Map) continue;
      final spec = raw.cast<String, Object?>();
      final settings = TransferSettings(
        uploadConcurrency: spec['upload'] as int? ?? 2,
        downloadConcurrency: spec['download'] as int? ?? 2,
        segmentConcurrency: spec['segment'] as int? ?? 4,
        segmentSizeBytes: spec['segmentSize'] as int? ?? baseSegment,
      );
      final samples = <int>[];
      var bytes = 0;
      var files = 0;
      for (var round = 0; round < rounds; round++) {
        await _benchPrepare(task, upload: upload);
        setCliTransferOverride(settings);
        final outcome = await _benchRunOnce(task);
        samples.add(outcome.ms);
        bytes = outcome.bytes;
        files = outcome.files;
      }
      samples.sort();
      final median = samples[samples.length ~/ 2];
      cases.add({
        'name': spec['name'] as String? ?? 'case',
        'upload': settings.uploadConcurrency,
        'download': settings.downloadConcurrency,
        'segment': settings.segmentConcurrency,
        'segmentSize': settings.segmentSizeBytes,
        'rounds': samples.length,
        'ms': median,
        'samplesMs': samples,
        'files': files,
        'bytes': bytes,
        'mbPerSec': _mbPerSec(bytes, median),
      });
    }
    // 别把基准参数漏给后面的步骤：一个场景里的下一段用例通常想用默认值。
    setCliTransferOverride(null);

    final base = cases.first;
    final baseMs = (base['ms'] as int?) ?? 0;
    for (final item in cases) {
      final ms = (item['ms'] as int?) ?? 0;
      item['speedup'] = ms <= 0 || baseMs <= 0 ? 0.0 : _round2(baseMs / ms);
    }

    _printBench(upload: upload, cases: cases);
    return {
      'direction': upload ? 'upload' : 'download',
      'bytes': base['bytes'],
      'files': base['files'],
      'cases': cases,
    };
  }

  /// 每档跑之前把目标端清空：不清就是「无变化」，根本不会进传输阶段。
  Future<void> _benchPrepare(Task task, {required bool upload}) async {
    if (!upload) {
      // 下载方向清本地；远端内容保持不变，两次采样比的是同一批文件。
      await _fsReset({'path': task.local.path});
      return;
    }
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    if (remover == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'cli.remote.notRemovable',
        message: '当前目标端不支持删除，无法做上传基准',
      );
    }
    final root = PathUtils.normalize(task.remote.path);
    // 删掉目录本身，再逐级建回来：客户端有「已确保存在的目录」缓存，删完不
    // 重建会让下一次 PUT 撞上 409。
    await _removeTree(service, remover, cfg, root);
    await _ensureRemoteDir(cfg, service, root);
  }

  Future<({int ms, int bytes, int files})> _benchRunOnce(Task task) async {
    final service = container.read(remoteServiceProvider);
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    final direct = DirectRunService(
      service: service,
      remotes: container.read(remoteRepositoryProvider),
      tasks: container.read(taskRepositoryProvider),
      runs: container.read(runRepositoryProvider),
      delete: remover?.delete,
      move: mover?.move,
      deviceId: AppInfo.deviceLabel,
      transferSettings: cliTransferSettings,
    );

    final phaseAt = <RunPhase, DateTime>{};
    final runId =
        'bench-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final record = await direct.run(
      task,
      runId: runId,
      onPhase: (phase) => phaseAt.putIfAbsent(phase, DateTime.now),
    );
    final endedAt = DateTime.now();

    final startedAt = phaseAt[RunPhase.transfer];
    if (startedAt == null) {
      throw AppError(
        AppErrorCategory.internal,
        code: 'cli.bench.noTransfer',
        message: '本次运行没进传输阶段（计划为空？doneFiles=${record.doneFiles}）',
      );
    }
    DateTime? nextAt;
    for (final phase
        in RunPhase.values
            .skipWhile((value) => value != RunPhase.transfer)
            .skip(1)) {
      final at = phaseAt[phase];
      if (at != null) {
        nextAt = at;
        break;
      }
    }
    return (
      ms: (nextAt ?? endedAt).difference(startedAt).inMilliseconds,
      bytes: record.doneBytes,
      files: record.doneFiles,
    );
  }

  /// 逐级 MKCOL；已存在/父目录冲突一律忽略，真正的错误留给后面的 PUT 报。
  Future<void> _ensureRemoteDir(
    RemoteConfig cfg,
    RemoteService service,
    String path,
  ) async {
    var current = '';
    for (final segment in path.split('/')) {
      if (segment.isEmpty) continue;
      current = current.isEmpty ? segment : '$current/$segment';
      try {
        await service.mkdir(cfg, current);
      } on AppError catch (error) {
        if (error.category == AppErrorCategory.auth) rethrow;
      }
    }
  }

  double _mbPerSec(int bytes, int ms) =>
      ms <= 0 ? 0 : _round2(bytes / (1024 * 1024) / (ms / 1000));

  double _round2(double value) => (value * 100).roundToDouble() / 100;

  void _printBench({
    required bool upload,
    required List<Map<String, Object?>> cases,
  }) {
    final first = cases.first;
    final bytes = (first['bytes'] as int?) ?? 0;
    final files = (first['files'] as int?) ?? 0;
    stdout.writeln(
      '  ⚙ ${upload ? '上传' : '下载'}基准 · '
      '${_round2(bytes / (1024 * 1024))} MB / $files 个文件',
    );
    stdout.writeln('    名称              文件并发  段并发  段长       耗时        吞吐');
    for (final item in cases) {
      final size = TransferSettings.formatSegmentSize(
        item['segmentSize'] as int,
      );
      stdout.writeln(
        '    ${'${item['name']}'.padRight(16)}'
        '${'${item['upload']}/${item['download']}'.padRight(9)}'
        '${'${item['segment']}'.padRight(7)}'
        '${size.padRight(9)}'
        '${'${item['ms']}ms'.padRight(11)}'
        '${item['mbPerSec']} MB/s',
      );
    }
    final last = cases.last;
    stdout.writeln('    相对基准：${last['speedup']}x');
  }

  // ---------------------------------------------------------------- 差异
  /// 断言远端快照的内容。`exists: false` 断言「没有快照」。
  ///
  /// 快照是本方案唯一的增量基准，用例必须能直接看到它写了什么——只断言
  /// 「这次没传文件」不足以证明下次还能不传。
  Future<Map<String, Object?>> _snapshotExpect(
    Map<String, Object?> step,
  ) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final store = await LocalSyncSnapshotStore.forTarget(
      config: cfg,
      targetPath: task.remote.path,
      service: service,
    );
    SyncSnapshot snapshot;
    try {
      snapshot = await store.load();
    } on AppError catch (error) {
      if (error.code == 'snapshot.notFound') {
        final detail = <String, Object?>{'exists': false};
        _assertExpected(step['expect'], detail);
        return detail;
      }
      rethrow;
    }
    final files = snapshot.files.keys.toList()..sort();
    final detail = <String, Object?>{
      'exists': true,
      'path': store.describe(),
      'version': snapshot.version,
      'count': files.length,
      'files': files,
      'sizes': {
        for (final entry in snapshot.files.entries) entry.key: entry.value.size,
      },
      // 摘要齐全的条目：缺 md5 的条目下次会被当成「无基准」重传，
      // 用这一项防住「快照写了但哈希没写进去」。
      'digested': [
        for (final entry in snapshot.files.entries)
          if (entry.value.hasDigest) entry.key,
      ]..sort(),
    };
    _assertExpected(step['expect'], detail);
    return detail;
  }

  /// 预置一份远端快照，模拟「上一轮同步过、现在有内容基准」。
  ///
  /// 目标端已经有文件但没有快照时，运行会按三态判定直接报 `snapshot.missing`
  /// （宁可停下，也不把目标端文件全判成多余）。用例想验证「首次运行就删掉
  /// 多余文件」，就必须先摆好这份记账——`files` 缺省为空，即「上一轮同步过
  /// 一次、什么都没留下」。
  ///
  /// `files` 的写法：
  /// ```
  /// { "a.txt": { "size": 3, "md5": "...", "mtime": "2026-12-01T00:00:00Z" } }
  /// ```
  /// `size` 必填，`md5` / `mtime` 可省略（缺 md5 的条目按「无基准」处理）。
  Future<Map<String, Object?>> _snapshotSeed(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final files = <String, SyncEntry>{};
    final raw = step['files'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final path = '${entry.key}';
        final spec = entry.value;
        if (spec is! Map) {
          throw AppError(
            AppErrorCategory.internal,
            code: 'cli.snapshot.badSpec',
            message: '快照条目 $path 必须是对象：{"size": 3, "md5": "..."}',
          );
        }
        files[path] = SyncEntry(
          size: (spec['size'] as num?)?.toInt() ?? 0,
          mtime: spec['mtime'] as String?,
          md5: spec['md5'] as String?,
        );
      }
    }
    final store = await LocalSyncSnapshotStore.forTarget(
      config: cfg,
      targetPath: task.remote.path,
      service: service,
    );
    await store.save(
      SyncSnapshot(generatedAt: DateTime.now().toUtc(), files: files),
    );
    return {'path': store.describe(), 'count': files.length};
  }

  /// 删掉本地同步快照，模拟「记账丢了」。
  Future<Map<String, Object?>> _snapshotRemove(
    Map<String, Object?> step,
  ) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final store = await LocalSyncSnapshotStore.forTarget(
      config: cfg,
      targetPath: task.remote.path,
      service: service,
    );
    final file = await store.resolveFile();
    if (await file.exists()) await file.delete();
    final journal = store.journalFile(file);
    if (await journal.exists()) await journal.delete();
    return {'removed': file.path};
  }

  Future<Map<String, Object?>> _diff(Map<String, Object?> step) async {
    final task = await _task(step);
    final errors = task.validate();
    if (errors.isNotEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'task.invalid',
        message: errors.join(', '),
      );
    }
    if (task.mode != TransferMode.direct) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.compressUnsupported',
        message: '差异预览只支持直连模式',
      );
    }
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final rules = await container.read(globalExcludesProvider.future);
    // 与真正跑任务、以及界面上的差异页保持一致：`.Delete` 恒定排除，
    // 否则预览会把垃圾箱里的东西列成「将被删除」。
    final excludes = ExcludeRuleEngine(
      global: rules,
      task: task.compress?.exclude,
      builtinDirs: const [SyncTrash.dirName],
    );
    final local = await const LocalScanner().scan(
      task.local.path,
      excludes: excludes,
    );
    final store = await LocalSyncSnapshotStore.forTarget(
      config: cfg,
      targetPath: task.remote.path,
      service: service,
    );
    SyncSnapshot? loaded;
    try {
      loaded = await store.load();
    } on AppError catch (error) {
      if (error.code != 'snapshot.notFound') rethrow;
    }
    const planner = SyncPlanner();
    final localFiles = local.entries.values
        .where((entry) => !entry.isDirectory)
        .length;
    // 与 App 的差异页保持一致：本地没有变化就不拉远端列表（局域网目标除外，
    // 接收端文件可能被删除/改动，必须每次拉列表核对）。
    final fastPath =
        loaded != null &&
        !task.direction.isRemoteToLocal &&
        cfg.kind != RemoteKind.lan &&
        localMatchesSnapshot(local: local.entries, snapshot: loaded.files);

    final remote = fastPath
        ? const RemoteScanResult(entries: {})
        : await RemoteScanner(
            list: (path) => service.list(cfg, path),
            excludes: excludes,
          ).scan(task.remote.path);
    final SyncSnapshot snapshot;
    final SyncClassification classification;
    if (fastPath) {
      snapshot = loaded;
      classification = SyncClassification(
        decided: const [],
        pending: const [],
        unchanged: localFiles,
        extras: 0,
        statuses: const {},
      );
    } else {
      final targetEntries = task.direction.isRemoteToLocal
          ? local.entries
          : remote.entries;
      snapshot =
          loaded ??
          await store.loadOrColdStart(
            targetHasPayload: targetEntries.values.any(
              (entry) => !entry.isDirectory,
            ),
            remotePath: task.remote.path,
          );
      classification = planner.classify(
        local: local.entries,
        remote: remote.entries,
        snapshot: snapshot.files,
        direction: task.direction,
      );
    }
    var digests = const <String, String>{};
    if (classification.pending.isNotEmpty) {
      digests = await DigestBatch().run([
        for (final candidate in classification.pending)
          DigestJob(
            id: candidate.path,
            path: _localPathFor(task.local.path, candidate.path),
            size: candidate.size,
          ),
      ]);
    }
    final plan = planner.plan(
      classification: classification,
      digests: digests,
      local: local.entries,
      remote: remote.entries,
      direction: task.direction,
      maxDelete: task.maxDelete,
    );
    final detail = <String, Object?>{
      'snapshot': snapshot.length,
      'added': plan.added,
      'modified': plan.modified,
      'unchanged': plan.unchanged,
      'extras': plan.extras,
      'deletes': plan.deleteCount,
      // 内容未变、只刷新时间戳的文件数：0 传输。
      'refreshed': plan.refreshed,
      'digested': classification.pending.length,
      'operations': plan.operations.length,
      'paths': [for (final op in plan.operations) op.path],
    };
    _assertExpected(step['expect'], detail);
    return detail;
  }

  /// 本地相对路径 → 本机绝对路径。
  String _localPathFor(String root, String relPath) {
    if (root.trim().isEmpty) return relPath;
    return '${root.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
  }

  // ---------------------------------------------------------------- 运行

  Future<Map<String, Object?>> _run(Map<String, Object?> step) async {
    final task = await _task(step);
    final cfg = await _resolve(task);
    final service = container.read(remoteServiceProvider);
    final remotes = container.read(remoteRepositoryProvider);
    final runs = container.read(runRepositoryProvider);
    final repo = container.read(taskRepositoryProvider);
    final runId =
        'cli-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    RunRecord record;
    var finished = false;
    Future<void>? watcher;
    try {
      if (task.mode == TransferMode.compress) {
        final store = await container.read(
          compressSnapshotStoreProvider.future,
        );
        final coordinator = CompressRunCoordinator(
          compress: CompressRunService(
            engine: DartArchiveEngine(),
            store: store,
            scanner: const LocalScanner(),
            planner: const CompressPlanner(),
          ),
          service: service,
          remotes: remotes,
          runs: runs,
          delete: remover?.delete,
        );
        watcher = _watchPartial(
          step,
          task,
          () => coordinator.cancel(runId),
          () => finished,
        );
        record = await coordinator.run(
          task,
          password: step['password'] as String?,
          runId: runId,
        );
      } else {
        final direct = DirectRunService(
          service: service,
          remotes: remotes,
          tasks: repo,
          runs: runs,
          delete: remover?.delete,
          move: mover?.move,
          deviceId: AppInfo.deviceLabel,
          // 场景可以用 transfer.set 临时改并发（基准用例靠它对比串行/并发）。
          transferSettings: cliTransferSettings,
          // 「同步不删除文件」读真实设置表：场景用 settings.set 改它，
          // 才能同时覆盖「移进 .Delete」和「真删」两条路径。
          keepDeleted: await _keepDeleted(),
        );
        watcher = _watchPartial(
          step,
          task,
          () => direct.cancel(runId),
          () => finished,
        );
        record = await direct.run(task, runId: runId);
      }
    } on Object catch (error) {
      final code = error is AppError
          ? (error.code ?? 'run.failed')
          : 'run.failed';
      final expectError = step['expectError'] as String?;
      if (expectError != null) {
        _check(
          _results.length,
          code == expectError,
          '期望失败码 $expectError，实际 $code（${error is AppError ? error.message : error}）',
        );
        return {'expectedError': expectError, 'actualError': code};
      }
      rethrow;
    } finally {
      finished = true;
      await watcher;
    }

    final expectError = step['expectError'] as String?;
    if (expectError != null) {
      _check(
        _results.length,
        false,
        '期望失败码 $expectError，但运行成功了（status=${record.status.name}）',
      );
    }

    final detail = <String, Object?>{
      'runId': record.id,
      'status': record.status.name,
      'phase': record.phase.name,
      'plannedFiles': record.plannedFiles,
      'doneFiles': record.doneFiles,
      'doneBytes': record.doneBytes,
      'deletedFiles': record.deletedFiles,
      'skippedFiles': record.skippedFiles,
      'error': record.error?.code,
      'target': cfg.local?.rootPath ?? '',
    };
    _assertExpected(step['expect'], detail);
    return detail;
  }

  /// 对 `expect` 里的每个键逐一比对，失败时把期望值与实际值都写进报告。
  void _assertExpected(Object? expect, Map<String, Object?> actual) {
    if (expect is! Map) return;
    final index = _results.length;
    for (final entry in expect.entries) {
      final key = '${entry.key}';
      final expected = entry.value;
      final value = actual[key];
      _check(index, _sameValue(expected, value), '$key 期望 $expected，实际 $value');
    }
  }

  /// 深比较：Map/List 逐项比，不看顺序。
  ///
  /// 两边都拼成字符串比会踩 Map 的插入顺序——快照里的 `sizes` 是按 entries
  /// 顺序拼的，服务端 PROPFIND 返回顺序一变就假失败（wd13 就栽在这上面）。
  bool _sameValue(Object? expected, Object? actual) {
    if (expected is num && actual is num) return expected == actual;
    if (expected is Map && actual is Map) {
      if (expected.length != actual.length) return false;
      for (final entry in expected.entries) {
        final key = '${entry.key}';
        final match = actual.entries.where((e) => '${e.key}' == key);
        if (match.isEmpty) return false;
        if (!_sameValue(entry.value, match.first.value)) return false;
      }
      return true;
    }
    if (expected is List && actual is List) {
      if (expected.length != actual.length) return false;
      for (var i = 0; i < expected.length; i++) {
        if (!_sameValue(expected[i], actual[i])) return false;
      }
      return true;
    }
    return '$expected' == '$actual';
  }

  /// 按「已经落了这么多字节」触发取消，而不是按时间。
  ///
  /// 真实网络速度不可控：写死 1 秒可能在快网下文件已经下完、在慢网下还没开始，
  /// 两头都会让「中断」这个前提失效。盯着 `.partial` 的实际字节数，无论网速
  /// 多少都能稳定停在传输中途。
  Future<void>? _watchPartial(
    Map<String, Object?> step,
    Task task,
    void Function() cancel,
    bool Function() finished,
  ) {
    final threshold = step['cancelWhenPartialBytes'];
    if (threshold is! int || threshold <= 0) return null;
    final root = Directory(task.local.path);
    final deadline = DateTime.now().add(const Duration(minutes: 15));
    return () async {
      while (!finished() && DateTime.now().isBefore(deadline)) {
        // 20ms：万兆/光纤下 10MB 的落盘窗口只有几十毫秒，100ms 一次根本抓不住，
        // 会一直等到传输完成才「取消」——那就不是中断了。
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (finished()) return;
        var total = 0;
        try {
          if (await root.exists()) {
            await for (final entity in root.list(
              recursive: true,
              followLinks: false,
            )) {
              if (entity is File && entity.path.endsWith('.partial')) {
                total += await entity.length();
              }
            }
          }
        } on FileSystemException {
          // 传输中文件可能刚被改名/删除，扫不到就当还没写够。
          continue;
        }
        if (total >= threshold) {
          AppLogger.instance.info('cli', 'cancel.partial', {
            'bytes': total,
            'threshold': threshold,
          });
          cancel();
          return;
        }
      }
    }();
  }

  Future<Task> _task(Map<String, Object?> step) async {
    final id = step['id'] as String? ?? '';
    final task = await container.read(taskRepositoryProvider).findById(id);
    if (task == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'task.notFound',
        message: '任务 $id 不存在',
      );
    }
    return task;
  }

  Future<RemoteConfig> _resolve(Task task) async {
    final resolved = await resolveTargetConfig(
      container.read(remoteRepositoryProvider),
      task.remote,
    );
    if (resolved == null || !isUsableTargetConfig(resolved)) {
      throw AppError(
        AppErrorCategory.config,
        code: 'remote.notFound',
        message: '目标 ${task.remote.path} 未配置',
      );
    }
    return resolved;
  }

  // ---------------------------------------------------------------- 工具

  /// 递归替换字符串里的 `${root}` / `${case}`，避免 JSON 里重复写绝对路径。
  Object? _subst(Object? value) {
    if (value is String) {
      return value
          .replaceAll(r'${root}', root)
          .replaceAll(r'${case}', name)
          .replaceAll(r'${remote}', remoteId);
    }
    if (value is List) return value.map(_subst).toList();
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': _subst(entry.value),
      };
    }
    return value;
  }

  static String _trimStack(StackTrace stack) {
    final lines = stack.toString().trimRight().split('\n');
    return lines.take(6).map((line) => '    $line').join('\n');
  }
}

/// 一次压缩任务比对的结果，供 inspect/run 共用。
class _CompressInspection {
  const _CompressInspection({
    required this.plan,
    required this.snapshot,
    required this.entries,
  });

  final CompressTaskPlan plan;
  final CompressTaskSnapshot snapshot;
  final Map<String, FsEntry> entries;
}
