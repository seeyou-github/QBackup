import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'log_rotation.dart';

enum LogLevel { debug, info, warn, error }

/// 应用日志。
///
/// 两个硬约束（按需求）：
/// 1. **开关关闭时既不写文件也不打控制台**——任何输出都在 [_write] 里先判断；
/// 2. 文件落在 **exe 同级的 `logs/` 目录**（桌面端），装到只读目录时退回应用支持目录。
///
/// 格式刻意做成「时间 | 级别 | 模块 | 事件 key=value」，异常另起两行写
/// `error:` 与 `stack:`，方便直接把文件丢给人看。
class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const _fileName = 'qbackup.log';

  /// 堆栈只留这么多帧：够定位调用链，又不至于把一条日志刷成几十行。
  static const _maxStackFrames = 12;

  static const _policy = LogRotationPolicy();
  static const _sensitiveKeys = {
    'pass',
    'password',
    'token',
    'auth',
    'secret',
    'cookie',
  };

  bool _enabled = false;
  Directory? _directory;
  File? _file;
  int _bytes = 0;

  /// 开关是否打开。关闭时 [debug]/[info]/[warn]/[error] 全部变成空操作。
  bool get enabled => _enabled;

  bool get isInitialized => _file != null;

  /// 当前日志文件路径；未初始化时为 null。
  String? get logFilePath => _file?.path;

  /// 日志目录（导出/展示用）。
  String? get logDirectory => _directory?.path;

  /// 打开或关闭日志。关闭后立刻停止一切输出（文件与控制台）。
  void setEnabled(bool value) {
    if (_enabled == value) return;
    if (value) {
      _enabled = true;
      info('logger', 'enabled', {'file': _file?.path ?? '(uninitialized)'});
    } else {
      // 关之前先记一笔，否则日志突然断掉容易被误判成崩溃。
      _write(LogLevel.info, 'logger', 'disabled', const {}, null, null);
      _enabled = false;
    }
  }

  /// 初始化：确定目录、按需轮转，并设置初始开关状态。
  ///
  /// [enabled] 来自设置项；未初始化时即使后续打开开关也写不了文件，
  /// 所以启动阶段就要把它传进来。
  Future<void> init({Directory? directory, bool enabled = false}) async {
    final dir = directory ?? await defaultLogDirectory();
    await dir.create(recursive: true);
    _directory = dir;
    _file = File(p.join(dir.path, _fileName));
    if (await _file!.exists()) {
      if (_policy.shouldRotate(await _file!.length())) {
        await _rotate();
        await _file!.create(recursive: true);
        _bytes = 0;
      } else {
        _bytes = await _file!.length();
      }
    }
    _enabled = enabled;
    if (enabled) {
      info('logger', 'enabled', {'file': _file!.path});
    }
  }

  void debug(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.debug, module, event, fields, null, null);

  void info(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.info, module, event, fields, null, null);

  void warn(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.warn, module, event, fields, null, null);

  void error(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.error, module, event, fields, null, null);

  /// 异常专用：把类型、message、堆栈都摊开，附在事件行下面。
  ///
  /// 任何 `catch` 里都应该用它，而不是自己 `toString()`——栈信息才是定位的关键。
  void exception(
    String module,
    String event,
    Object error, [
    StackTrace? stack,
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.error, module, event, fields, error, stack);

  Future<String?> export() async {
    final dir = _directory;
    final file = _file;
    if (dir == null || file == null || !await file.exists()) {
      return null;
    }
    final exportDir = Directory(p.join(dir.path, 'exports'));
    await exportDir.create(recursive: true);
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '')
        .replaceAll('.', '');
    final target = await file.copy(
      p.join(exportDir.path, 'qbackup-$stamp.log'),
    );
    return target.path;
  }

  void _write(
    LogLevel level,
    String module,
    String event,
    Map<String, Object?> fields,
    Object? error,
    StackTrace? stack,
  ) {
    if (!_enabled) return;
    final buffer = StringBuffer()
      ..write(_timestamp())
      ..write(' | ')
      ..write(level.name.toUpperCase())
      ..write(' | ')
      ..write(module)
      ..write(' | ')
      ..write(event);
    for (final entry in fields.entries) {
      final key = entry.key;
      final value = _sensitiveKeys.any(key.toLowerCase().contains)
          ? '***'
          : _stringify(entry.value);
      buffer
        ..write(' ')
        ..write(key)
        ..write('=')
        ..write(value);
    }
    if (error != null) {
      buffer
        ..write('\n    error: ')
        ..write(_describeError(error));
    }
    if (stack != null) {
      buffer
        ..write('\n    stack:\n')
        ..write(_trimStack(stack));
    }
    final line = '$buffer\n';

    _writeConsole(line);
    _writeFile(line, flush: level.index >= LogLevel.warn.index);
  }

  void _writeConsole(String line) {
    try {
      stdout.write(line);
    } on Object {
      // 没有控制台（GUI 启动）时忽略。
    }
  }

  void _writeFile(String line, {required bool flush}) {
    final file = _file;
    if (file == null) return;
    try {
      file.writeAsStringSync(line, mode: FileMode.append, flush: flush);
      _bytes += line.length;
      if (_policy.shouldRotate(_bytes)) {
        _rotate().then((_) => _bytes = 0);
      }
    } on FileSystemException {
      // 日志失败不影响主流程。
    }
  }

  String _describeError(Object error) {
    final type = error.runtimeType.toString();
    return '$type: $error';
  }

  String _trimStack(StackTrace stack) {
    final lines = stack.toString().trimRight().split('\n');
    if (lines.length <= _maxStackFrames) {
      return lines.map((line) => '      $line').join('\n');
    }
    final head = lines.take(_maxStackFrames).map((line) => '      $line');
    return '${head.join('\n')}\n      ... (${lines.length - _maxStackFrames} more)';
  }

  String _stringify(Object? value) {
    if (value == null) return 'null';
    if (value is String) return value.contains(' ') ? '"$value"' : value;
    return '$value';
  }

  String _timestamp() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    String three(int value) => value.toString().padLeft(3, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}:${two(now.minute)}:${two(now.second)}.'
        '${three(now.millisecond)}';
  }

  Future<void> _rotate() async {
    final file = _file;
    if (file == null) {
      return;
    }
    for (var i = _policy.maxFiles - 1; i >= 1; i--) {
      final source = File('${file.path}.$i');
      final target = File('${file.path}.${i + 1}');
      if (i + 1 >= _policy.maxFiles) {
        if (await target.exists()) {
          await target.delete();
        }
      }
      if (await source.exists()) {
        await source.rename(target.path);
      }
    }
    if (await file.exists()) {
      await file.rename('${file.path}.1');
    }
  }
}

/// 日志目录：桌面端放 exe 同级 `logs/`，不可写时退回应用支持目录。
///
/// 需求是「输出到 exe 所在目录」——装到 `Program Files` 时那里不可写，
/// 所以先探一下，写不进去再退，避免日志整个失效。
Future<Directory> defaultLogDirectory() async {
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    try {
      final exe = File(Platform.resolvedExecutable);
      final dir = Directory(p.join(exe.parent.path, 'logs'));
      await dir.create(recursive: true);
      final probe = File(p.join(dir.path, '.write-probe'));
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return dir;
    } on FileSystemException {
      // 落到下面的应用支持目录。
    }
  }
  final support = await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'logs'));
  await dir.create(recursive: true);
  return dir;
}
