import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'log_rotation.dart';

enum LogLevel { debug, info, warn, error }

class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const _fileName = 'qbackup.log';
  static const _policy = LogRotationPolicy();
  static const _sensitiveKeys = {
    'pass',
    'password',
    'token',
    'auth',
    'secret',
    'cookie',
  };

  Directory? _directory;
  File? _file;
  int _bytes = 0;

  bool get isInitialized => _file != null;

  Future<void> init({Directory? directory}) async {
    final dir =
        directory ??
        Directory(
          p.join((await getApplicationSupportDirectory()).path, 'logs'),
        );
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
  }

  void debug(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.debug, module, event, fields);

  void info(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.info, module, event, fields);

  void warn(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.warn, module, event, fields);

  void error(
    String module,
    String event, [
    Map<String, Object?> fields = const {},
  ]) => _write(LogLevel.error, module, event, fields);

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
  ) {
    final file = _file;
    if (file == null) {
      return;
    }
    final buffer = StringBuffer()
      ..write(DateTime.now().toIso8601String())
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
          : entry.value;
      buffer
        ..write(' ')
        ..write(key)
        ..write('=')
        ..write(value);
    }
    final line = '${buffer.toString()}\n';
    try {
      file.writeAsStringSync(line, mode: FileMode.append, flush: false);
      _bytes += line.length;
      if (_policy.shouldRotate(_bytes)) {
        _rotate().then((_) => _bytes = 0);
      }
    } on FileSystemException {
      // 日志失败不影响主流程。
    }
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
