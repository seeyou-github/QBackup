import '../../domain/models/task.dart';
import '../config/json_file_store.dart';

/// 同步任务与压缩任务：`AppData/config/settings.json` 的顶层 `tasks` 列表。
///
/// 结构 `"tasks": [ ... ]`，每条就是 `Task.toJson()`——任务配置本身就是一份
/// 完整快照（含压缩配置、目标、守卫阈值），「拷走 config 目录」就是完整列表。
///
/// 传入的是**整份文件视图**（`configStoreProvider`），不是 `section('tasks')`：
/// 段视图只适用于对象形态的段，套在列表上会多出一层 `tasks.tasks`。
class TaskRepository {
  TaskRepository(this._file);

  final JsonFileStore _file;

  Future<List<Task>> list() async {
    final tasks =
        JsonFileStore.objectsOf(await _file.read(), 'tasks', Task.fromJson)
          ..sort((a, b) {
            final byOrder = a.sortOrder.compareTo(b.sortOrder);
            return byOrder != 0 ? byOrder : a.createdAt.compareTo(b.createdAt);
          });
    return tasks;
  }

  Future<Task?> findById(String id) async {
    for (final task in await list()) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<bool> nameExists(String name, {String? exceptId}) async {
    for (final task in await list()) {
      if (task.name == name && task.id != exceptId) return true;
    }
    return false;
  }

  Future<void> insert(Task task) => _file.update((data) {
    final tasks = JsonFileStore.objectsOf(data, 'tasks', Task.fromJson);
    tasks.removeWhere((item) => item.id == task.id);
    tasks.add(task);
    _writeBack(data, tasks);
  });

  Future<void> update(Task task) => insert(task);

  Future<int> delete(String id) => _file.update((data) {
    final tasks = JsonFileStore.objectsOf(data, 'tasks', Task.fromJson);
    final before = tasks.length;
    tasks.removeWhere((item) => item.id == id);
    _writeBack(data, tasks);
    return before - tasks.length;
  });

  /// 按传入顺序写回 [Task.sortOrder]（0 为列表顶部）。
  Future<void> reorder(List<String> idsInOrder) => _file.update((data) {
    final tasks = JsonFileStore.objectsOf(data, 'tasks', Task.fromJson);
    final order = {
      for (var index = 0; index < idsInOrder.length; index++)
        idsInOrder[index]: index.toDouble(),
    };
    final updated = [
      for (final task in tasks)
        order.containsKey(task.id)
            ? task.copyWith(sortOrder: order[task.id])
            : task,
    ];
    _writeBack(data, updated);
  });

  void _writeBack(Map<String, Object?> data, List<Task> tasks) {
    data['tasks'] = [for (final task in tasks) task.toJson()];
  }
}
