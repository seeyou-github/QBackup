import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/logging/app_logger.dart';

/// 一个 JSON 配置文件（`config/settings.json`）的读写。
///
/// 三个约束：
/// - **原子**：先写 `.tmp` 再 rename，写到一半崩溃不会留下半个文件；
/// - **串行**：同一个文件的所有写操作排队，避免两个页面同时保存互相覆盖；
/// - **懒加载**：第一次访问才读盘，之后走内存缓存。
///
/// 应用只有这一份配置文件，内容按用途分段：
///
/// ```json
/// {
///   "version": 1,
///   "window":   { "width": 1280, "height": 720 },
///   "settings": { ... },
///   "remotes":  [ ... ],
///   "tasks":    [ ... ],
///   "excludes": { "dirs": [], "files": [] }
/// }
/// ```
///
/// 各仓储通过 [section] 拿到只覆盖自己那一段的视图，**写入仍然落在同一个文件**
/// 上，队列与缓存也是共享的——所以彼此不会覆盖，也不会出现两份缓存。
///
/// 大块或高频的数据不走这里：压缩快照存 SQLite，运行记录写 `temp/` 下的追加文件。
class JsonFileStore {
  JsonFileStore(Future<String> Function() path)
    : _shared = _Shared(path),
      _section = const [];

  JsonFileStore._(this._shared, this._section);

  final _Shared _shared;

  /// 当前视图的键路径；空表示整份文件。
  final List<String> _section;

  /// 只读写文件里的一个子对象（如 `tasks`），其余键原样保留。
  JsonFileStore section(String key) =>
      JsonFileStore._(_shared, [..._section, key]);

  /// 读一份副本：调用方随便改都不会影响缓存。
  ///
  /// 这一段不存在时返回空 map（不是 null）：设置页、任务列表拿到空表就行。
  Future<Map<String, Object?>> read() async =>
      Map<String, Object?>.of(_target(await _shared.load(), create: false));

  /// 在写锁内修改并落盘。
  ///
  /// [action] 里直接改传入的 map；抛异常则不写盘，内存缓存也保持原样。
  Future<T> update<T>(FutureOr<T> Function(Map<String, Object?> data) action) {
    return _shared.serialize(() async {
      final root = await _shared.load();
      final target = _target(root, create: true);
      final draft = Map<String, Object?>.of(target);
      final result = await action(draft);
      // 原地替换：target 是 root 树上的节点，改它等于改整份文件的那一段。
      target
        ..clear()
        ..addAll(draft);
      root['version'] = 1;
      await _shared.write(root);
      return result;
    });
  }

  /// 沿 [_section] 找到目标对象；[create] 为真时缺失的层级就地补空对象。
  ///
  /// 返回的是文件树里的**引用**，不是副本——这是 [update] 能把改动写回的前提。
  Map<String, Object?> _target(
    Map<String, Object?> root, {
    required bool create,
  }) {
    var cursor = root;
    for (final key in _section) {
      final value = cursor[key];
      if (value is Map<String, Object?>) {
        cursor = value;
      } else if (create) {
        final child = <String, Object?>{};
        cursor[key] = child;
        cursor = child;
      } else {
        return <String, Object?>{};
      }
    }
    return cursor;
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

/// 一份文件的共享状态：路径、缓存、mtime、写队列。
///
/// 各 section 视图共用同一个实例，所以「按文件串行」和「一份缓存」都成立。
class _Shared {
  _Shared(this._path);

  final Future<String> Function() _path;

  Map<String, Object?>? _cache;
  DateTime? _stamp;
  Future<void> _queue = Future<void>.value();

  Future<Map<String, Object?>> load() async {
    final path = await _path();
    final file = File(path);
    // 文件被外部改过就重读：用户可以手工编辑配置，测试里也可能有另一个
    // 实例刚写过同一个文件；窗口尺寸是 runner 直接改这个文件的。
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

  Future<void> write(Map<String, Object?> data) async {
    final path = await _path();
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await tmp.rename(path);
    _stamp = (await File(path).stat()).modified;
    _cache = data;
  }

  Future<T> serialize<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    // 队列只负责排序：前一个失败不该把后续写操作一起带停。
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}
