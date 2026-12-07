import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/logging/app_logger.dart';

/// 一个 JSON 配置文件（`config/*.json`）的读写。
///
/// 三个约束：
/// - **原子**：先写 `.tmp` 再 rename，写到一半崩溃不会留下半个文件；
/// - **串行**：同一个文件的所有写操作排队，避免两个页面同时保存互相覆盖；
/// - **懒加载**：第一次访问才读盘，之后走内存缓存。
///
/// 配置文件只放「人工可读、可手工编辑」的少量数据（设置、任务、远端、规则）。
/// 大块或高频的数据（压缩快照）走 SQLite，运行记录走 temp 下的追加文件。
class JsonFileStore {
  JsonFileStore(this._path);

  /// 文件路径（延迟解析：打开时 `AppPaths` 还没就绪也不影响）。
  final Future<String> Function() _path;

  Map<String, Object?>? _cache;
  DateTime? _stamp;
  Future<void> _queue = Future<void>.value();

  /// 读一份副本：调用方随便改都不会影响缓存。
  Future<Map<String, Object?>> read() async {
    final data = await _load();
    return Map<String, Object?>.of(data);
  }

  /// 在写锁内修改并落盘。
  ///
  /// [action] 里直接改传入的 map；抛异常则不写盘，内存缓存也保持原样
  /// （改动只发生在副本上——[_load] 返回前已经复制过）。
  Future<T> update<T>(FutureOr<T> Function(Map<String, Object?> data) action) {
    return _serialize(() async {
      final current = await _load();
      final draft = Map<String, Object?>.of(current);
      final result = await action(draft);
      await _write(draft);
      _cache = draft;
      return result;
    });
  }

  Future<Map<String, Object?>> _load() async {
    final path = await _path();
    final file = File(path);
    // 文件被外部改过就重读：用户可以手工编辑配置，测试里也可能有另一个
    // 实例刚写过同一个文件。
    DateTime? stamp;
    try {
      if (await file.exists()) stamp = (await file.stat()).modified;
    } on FileSystemException {
      stamp = null;
    }
    final cached = _cache;
    if (cached != null && stamp == _stamp) return cached;

    final data = <String, Object?>{};
    try {
      if (stamp != null) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map) data.addAll(raw.cast<String, Object?>());
      }
    } on Object catch (error, stack) {
      // 文件损坏当空配置：宁可让用户重填，也别让设置页打不开。
      AppLogger.instance.exception('config', 'json.readFailed', error, stack, {
        'path': path,
      });
    }
    _cache = data;
    _stamp = stamp;
    return data;
  }

  Future<void> _write(Map<String, Object?> data) async {
    final path = await _path();
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await tmp.rename(path);
    _stamp = (await File(path).stat()).modified;
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    // 队列只负责排序：前一个失败不该把后续写操作一起带停。
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// 配置文件里常见的「取列表」：键不存在或类型不对时给空列表。
  static List<Object?> listOf(Map<String, Object?> data, String key) {
    final value = data[key];
    return value is List ? value : const [];
  }

  /// 取对象列表并逐条转成模型。
  static List<T> objectsOf<T>(
    Map<String, Object?> data,
    String key,
    T Function(Map<String, Object?>) build,
  ) => [
    for (final item in listOf(data, key))
      if (item is Map) build(item.cast<String, Object?>()),
  ];
}
