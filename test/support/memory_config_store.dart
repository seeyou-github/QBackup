import 'dart:async';

import 'package:qbackup/data/config/json_file_store.dart';

/// 内存版配置存储：**只给 widget 测试用**。
///
/// `testWidgets` 体（含页面里发起的 provider 请求）跑在 fake-async 区，真实
/// 文件 IO 的 future 在里面不会完成——页面会一直停在 loading，`pumpAndSettle`
/// 也永远等不到稳定帧。配置以前存在 drift 的内存库里，天然没有这个问题；
/// 改成 `settings.json` 之后，widget 测试需要这个等价替身。
///
/// 语义与 `JsonFileStore` 一致：section 视图共享同一棵树、`read` 给深拷贝、
/// `update` 在副本上改完整体替换（失败不落盘）。
class MemoryJsonStore extends JsonFileStore {
  factory MemoryJsonStore() => MemoryJsonStore._({}, const []);

  MemoryJsonStore._(this._root, this._path)
    : super(() async => 'memory://settings.json');

  /// 整份文件的内容（各 section 视图共享）。
  final Map<String, Object?> _root;

  /// 当前视图的键路径；空表示整份文件。
  final List<String> _path;

  @override
  JsonFileStore section(String key) =>
      MemoryJsonStore._(_root, [..._path, key]);

  @override
  Future<Map<String, Object?>> read() async =>
      _deepCopy(_target(_root, create: false));

  @override
  Future<T> update<T>(
    FutureOr<T> Function(Map<String, Object?> data) action,
  ) async {
    // 与真实实现一致：在副本上改，成功才替换回树里。
    final root = _deepCopy(_root);
    final target = _target(root, create: true);
    final result = await action(target);
    root['version'] = 1;
    _root
      ..clear()
      ..addAll(root);
    return result;
  }

  Map<String, Object?> _target(
    Map<String, Object?> root, {
    required bool create,
  }) {
    var cursor = root;
    for (final key in _path) {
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

  static Map<String, Object?> _deepCopy(Map<String, Object?> source) => {
    for (final entry in source.entries) entry.key: _copyValue(entry.value),
  };

  static Object? _copyValue(Object? value) => switch (value) {
    Map<String, Object?>() => _deepCopy(value),
    List<Object?>() => [for (final item in value) _copyValue(item)],
    _ => value,
  };
}
