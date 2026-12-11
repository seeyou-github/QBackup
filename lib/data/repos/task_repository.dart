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

  /// 列表按任务名称排序（不区分大小写），同名再按创建时间。
  ///
  /// 早先是「手工置顶 + `sortOrder`」，置顶入口撤掉后顺序完全由名称决定：
  /// 用户找任务靠的是名字，位置稳定比手工排序更省事。中文按码点比较，不做
  /// 拼音转换——Flutter 不自带 ICU collation，为排序拖一个拼音表不划算。
  Future<List<Task>> list() async {
    final tasks =
        JsonFileStore.objectsOf(await _file.read(), 'tasks', Task.fromJson)
          ..sort((a, b) {
            final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
            if (byName != 0) return byName;
            final byExact = a.name.compareTo(b.name);
            return byExact != 0 ? byExact : a.createdAt.compareTo(b.createdAt);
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

  void _writeBack(Map<String, Object?> data, List<Task> tasks) {
    data['tasks'] = [for (final task in tasks) task.toJson()];
  }
}
