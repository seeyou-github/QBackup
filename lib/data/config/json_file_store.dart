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
///
/// 顶层 `window` 段由 Windows runner（`windows/runner/utils.cpp`）写入。为免两
/// 个进程基于旧快照互相覆盖，配置文件（`configStoreProvider`）打开
/// [crossProcessLock]：写之前锁住同目录的 `settings.json.lock`，runner 也锁同一
/// 个文件。普通测试/内存存储不需要跨进程语义，保持默认关闭。
class JsonFileStore {
  /// [onChanged] 在**每次写盘成功后**调用（一份文件一个回调，各 section 共用）。
  ///
  /// 自动备份靠它精确感知「配置真的变了」：设置、任务、远端、排除规则都写这份
  /// 文件，挂在这里就不必为每个仓储各接一根线，也不用轮询。
  ///
  /// [crossProcessLock] 为真时，每次 [update] 都先尝试独占锁住 `<路径>.lock`，
  /// 并在写前重新读盘：Windows runner 可能刚改过顶层 `window` 段。
  ///
  /// [onWriteFailed] 在落盘失败时调用，供界面层弹框告知用户；错误仍会继续
  /// 向上抛，调用方原有的错误处理不受影响。
  JsonFileStore(
    Future<String> Function() path, {
    void Function()? onChanged,
    void Function(Object error)? onWriteFailed,
    bool crossProcessLock = false,
  }) : _shared = _Shared(path, onChanged, onWriteFailed, crossProcessLock),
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
  ///
  /// 只拷顶层：**嵌套的集合仍是文件树里的引用，只能读**。要改请走 [update]
  /// （那里会先深拷贝这一段），不要在读到的东西上就地增删。
  Future<Map<String, Object?>> read() async =>
      Map<String, Object?>.of(_target(await _shared.load(), create: false));

  /// 在写锁内修改并落盘。
  ///
  /// [action] 里直接改传入的 map（只能整个键赋值/删除，别就地改嵌套集合）；
  /// 抛异常则不写盘，改动随深拷贝一起丢弃，内存缓存保持原样。
  Future<T> update<T>(FutureOr<T> Function(Map<String, Object?> data) action) {
    return _shared.serialize(() async {
      final lock = await _shared.acquireLock();
      try {
        // 先把这一段的路径与内容拷出来再改：写盘失败时缓存还是上一次落盘的
        // 状态，不会出现「内存里已经是新值、磁盘上还是旧值」。
        //
        // 开启了跨进程锁时总是重读：另一个进程（Windows runner）可能刚写过
        // 顶层 `window` 段，拿锁外的旧缓存写回就会把它盖掉。锁没拿到也重读——
        // 写盘本身是原子替换，读到的至少是一份完整文件。
        final root = _cloneWithSection(
          await _shared.load(reload: _shared.crossProcessLock),
        );
        final target = _target(root, create: true);
        final result = await action(target);
        root['version'] = 1;
        try {
          await _shared.write(root);
        } on Object {
          // 落盘失败：丢掉缓存，下次读盘拿磁盘上的真实内容。
          _shared.invalidate();
          rethrow;
        }
        return result;
      } finally {
        await _shared.releaseLock(lock);
      }
    });
  }

  /// 复制一份「顶层 + 本 section 路径 + 本 section 内容」，其余段沿用原引用。
  ///
  /// 只深拷自己这一段：既不用为一次设置保存复制整份任务列表，也不会让别人
  /// 那一段的内容被就地改动。
  Map<String, Object?> _cloneWithSection(Map<String, Object?> root) {
    // 整份文件视图（`RunRepository` 的 index.json）：全都可能被改，整份深拷。
    if (_section.isEmpty) return _deepCopy(root);
    final out = Map<String, Object?>.of(root);
    var source = root;
    var copy = out;
    for (var i = 0; i < _section.length; i++) {
      final key = _section[i];
      final raw = source[key];
      final child = raw is Map<String, Object?> ? raw : <String, Object?>{};
      final cloned = i == _section.length - 1
          ? _deepCopy(child)
          : Map<String, Object?>.of(child);
      copy[key] = cloned;
      source = child;
      copy = cloned;
    }
    return out;
  }

  static Map<String, Object?> _deepCopy(Map<String, Object?> source) => {
    for (final entry in source.entries) entry.key: _deepCopyValue(entry.value),
  };

  static Object? _deepCopyValue(Object? value) => switch (value) {
    Map<String, Object?>() => _deepCopy(value),
    List<Object?>() => [for (final item in value) _deepCopyValue(item)],
    _ => value,
  };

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
  _Shared(
    this._path, [
    this._onChanged,
    this._onWriteFailed,
    this._crossProcessLock = false,
  ]);

  final Future<String> Function() _path;

  /// 写盘成功后通知（一份文件一个，各 section 视图共用）。
  final void Function()? _onChanged;

  /// 写盘失败时通知界面层（一份文件一个，各 section 视图共用）。
  final void Function(Object error)? _onWriteFailed;

  /// 是否与外部进程（Windows runner）共用 `<路径>.lock`。
  final bool _crossProcessLock;

  /// 写前是否总是重新读盘（见 [crossProcessLock] 参数）。
  bool get crossProcessLock => _crossProcessLock;

  Map<String, Object?>? _cache;
  DateTime? _stamp;
  Future<void> _queue = Future<void>.value();

  /// 丢掉缓存：下次读盘拿磁盘上的真实内容（写盘失败时用）。
  void invalidate() {
    _cache = null;
    _stamp = null;
  }

  /// 独占锁住 `<路径>.lock`；未开启跨进程锁或锁不可用时返回 null。
  ///
  /// 锁文件单独一个：真实配置靠 tmp+rename 替换，锁在目标文件上会随 rename
  /// 一起失效。拿不到锁不拦保存，只是退回单进程串行。
  Future<RandomAccessFile?> acquireLock() async {
    if (!_crossProcessLock) return null;
    RandomAccessFile? handle;
    try {
      final path = await _path();
      final lock = File('$path.lock');
      await lock.parent.create(recursive: true);
      handle = await lock.open(mode: FileMode.append);
      await handle.lock(FileLock.blockingExclusive);
      return handle;
    } on Object {
      await handle?.close();
      return null;
    }
  }

  Future<void> releaseLock(RandomAccessFile? handle) async {
    if (handle == null) return;
    try {
      await handle.unlock();
    } on Object {
      // 进程退出时系统也会释放；解锁失败不该冒到保存调用上。
    } finally {
      await handle.close();
    }
  }

  Future<Map<String, Object?>> load({bool reload = false}) async {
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
    if (!reload && cached != null && stamp == _stamp) return cached;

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
    try {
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
    } on Object catch (error) {
      // 先通知界面层弹框，再把原始错误抛给调用方。
      try {
        _onWriteFailed?.call(error);
      } on Object {
        // 监听方自己的问题不该盖住真正的写盘错误。
      }
      rethrow;
    }
    // 落盘之后才通知：自动备份据此认为「配置真的变了」，写失败时不该吵它。
    try {
      _onChanged?.call();
    } on Object {
      // 监听方自己的问题不该冒到保存调用上。
    }
  }

  Future<T> serialize<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    // 队列只负责排序：前一个失败不该把后续写操作一起带停。
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}
