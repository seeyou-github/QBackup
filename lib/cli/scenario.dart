import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app/providers.dart';
import '../core/app_info.dart';
import '../core/errors/app_error.dart';
import '../data/archive/archive_engine.dart';
import '../data/archive/archive_verify.dart';
import '../data/services/compress_run_coordinator.dart';
import '../data/services/direct_run_service.dart';
import '../data/services/target_resolver.dart';
import '../data/verify/manifest.dart';
import '../data/verify/manifest_store.dart';
import '../data/webdav/remote_scanner.dart';
import '../domain/models/run_record.dart';
import '../domain/models/task.dart';
import '../domain/planning/compress_planner.dart';
import '../domain/planning/diff_planner.dart';
import '../domain/rules/exclude_rule_engine.dart';
import '../domain/rules/path_utils.dart';
import '../domain/run/compress_run.dart';
import '../domain/scanning/local_scanner.dart';
import '../domain/services/remote_service.dart';
import '../domain/services/task_service.dart';
import '../features/profile/application/verify_mode_controller.dart';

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
    this.stopOnFailure = false,
  });

  final ProviderContainer container;
  final String name;
  final String root;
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
      case 'fs.expect':
        return _fsExpect(step);
      case 'dir.expect':
        return _dirExpect(step);
      case 'zip.expect':
        return _zipExpect(step);
      case 'task.save':
        return _taskSave(step);
      case 'task.delete':
        return _taskDelete(step);
      case 'task.expect':
        return _taskExpect(step);
      case 'settings.set':
        return _settingsSet(step);
      case 'diff':
        return _diff(step);
      case 'run':
        return _run(step);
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
    // `.qbackup/` 是应用自己写的清单目录，不属于用户数据，默认不参与比对。
    final ignore = step.containsKey('ignore')
        ? (step['ignore'] as List).cast<String>()
        : const ['.qbackup'];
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
    return {'path': dir.path, 'files': files, 'dirs': dirs};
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

  // ---------------------------------------------------------------- 差异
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
    final excludes = ExcludeRuleEngine(
      global: rules,
      task: task.compress?.exclude,
    );
    final local = await const LocalScanner().scan(
      task.local.path,
      excludes: excludes,
    );
    final remote = await RemoteScanner(list: (path) => service.list(cfg, path))
        .scan(task.remote.path);

    final plan = const DiffPlanner().plan(
      local: local.entries,
      remote: remote.entries,
      direction: task.direction,
      modifyWindow: task.modifyWindow,
      maxDelete: task.maxDelete,
      lastUploaded: manifestBaseline(
        await ManifestStore(
          service: service,
          remote: cfg,
          remoteRoot: task.remote.path,
        ).load(task.id),
      ),
    );
    final detail = <String, Object?>{
      'added': plan.added,
      'modified': plan.modified,
      'unchanged': plan.unchanged,
      'extras': plan.extras,
      'deletes': plan.deleteCount,
      'operations': plan.operations.length,
      'paths': [for (final op in plan.operations) op.path],
    };
    _assertExpected(step['expect'], detail);
    return detail;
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
    final rangeReader = service is RemoteRangeReader
        ? service as RemoteRangeReader
        : null;

    final raw = await container
        .read(settingsRepositoryProvider)
        .getString(verifyModeSettingKey);
    final verifyMode = parseVerifyMode(raw);

    RunRecord record;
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
          readRange: rangeReader?.readRange,
          deviceId: AppInfo.deviceLabel,
          verifyMode: verifyMode,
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
      final same = expected is num && value is num
          ? expected == value
          : '$expected' == '$value';
      _check(index, same, '$key 期望 $expected，实际 $value');
    }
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

  Future<dynamic> _resolve(Task task) async {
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
      return value.replaceAll(r'${root}', root).replaceAll(r'${case}', name);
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
