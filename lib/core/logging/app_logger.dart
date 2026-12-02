import 'dart:ffi';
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

  /// 控制台通道是否可用；null 表示还没探测过。
  ///
  /// Windows 上从资源管理器启动的 GUI 进程没有控制台，`stdout` 句柄无效，
  /// 写入会在 stream consumer 里**异步**抛 `句柄无效 (errno 6)`——同步的
  /// try/catch 根本拦不住，只会变成一条莫名其妙的 uncaught.async。所以先用
  /// `GetStdHandle` 探一次，无效就永久关掉控制台通道，只写文件。
  bool? _consoleOk;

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
    final ok = _consoleOk ??= _stdoutAvailable();
    if (!ok) return;
    try {
      stdout.write(line);
    } on Object {
      // 同步抛（句柄已关）就顺手关掉通道，别每条日志都试一次。
      _consoleOk = false;
    }
  }

  /// 关闭控制台通道，只保留文件输出。
  ///
  /// 给全局错误处理用：万一 [stdout] 的异步失败还是漏出来了，说明探测
  /// 判断错了，这里兜一次，避免后续每条日志都再炸一遍。
  void disableConsole() => _consoleOk = false;

  /// 这条异步异常是不是「控制台句柄无效」造成的。
  ///
  /// `stdout.write` 的失败发生在 dart:io 内部的 stream consumer 里，只能从
  /// 全局错误处理看到；这类失败与业务无关，不该当成应用异常记进日志。
  static bool isConsoleSinkFailure(Object error, StackTrace stack) {
    if (error is! FileSystemException) return false;
    if ((error.path ?? '').isNotEmpty) return false;
    if (!error.message.contains('writeFrom failed')) return false;
    // 栈里可能出现 _StdSink（同步写）或 _StdConsumer（异步消费）任一形态。
    final text = stack.toString();
    return text.contains('_StdSink') || text.contains('_StdConsumer');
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

/// 当前进程的标准输出句柄是否可用。
///
/// 只有 Windows 需要探测：从资源管理器启动的 GUI 进程没有控制台，
/// `stdout` 句柄是 `INVALID_HANDLE_VALUE`/NULL，往里写会异步失败。
/// 其他平台照常输出；探测本身出任何问题也按「可用」处理，宁可多写一行。
bool _stdoutAvailable() {
  if (!Platform.isWindows) return true;
  try {
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final getStdHandle = kernel32
        .lookupFunction<IntPtr Function(Uint32), int Function(int)>(
          'GetStdHandle',
        );
    // STD_OUTPUT_HANDLE = (DWORD)-11
    final handle = getStdHandle(0xFFFFFFF5);
    return handle != 0 && handle != -1;
  } on Object {
    return true;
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
