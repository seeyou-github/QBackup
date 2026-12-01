import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/task_service.dart';

class FakeTaskService implements TaskService {
  FakeTaskService([List<Task> tasks = const []]) : tasks = List.of(tasks);

  List<Task> tasks;
  bool failList = false;
  final List<Task> created = [];
  final List<Task> updated = [];
  final List<String> deleted = [];
  final List<List<String>> reorderCalls = [];

  @override
  Future<List<Task>> list() async {
    if (failList) {
      throw const AppError(AppErrorCategory.internal, code: 'db.fail');
    }
    return List.of(tasks);
  }

  @override
  Future<Task> create(Task draft) async {
    created.add(draft);
    tasks.add(draft);
    return draft;
  }

  @override
  Future<Task> update(Task task) async {
    updated.add(task);
    tasks = [for (final item in tasks) item.id == task.id ? task : item];
    return task;
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    tasks.removeWhere((task) => task.id == id);
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    reorderCalls.add(List.of(idsInOrder));
    tasks = [
      for (final id in idsInOrder) tasks.firstWhere((task) => task.id == id),
    ];
  }
}
