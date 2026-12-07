import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../data/repos/task_repository.dart';
import '../models/task.dart';

/// 任务服务接口（设计文档 §8.1，冻结）。
abstract class TaskService {
  Future<List<Task>> list();

  Future<Task> create(Task draft);

  Future<Task> update(Task task);

  Future<void> delete(String id);

  Future<void> reorder(List<String> idsInOrder);
}

/// 基于 [TaskRepository] 的实现：字段校验、名称唯一、时间戳与置顶排序。
class TaskServiceImpl implements TaskService {
  TaskServiceImpl(
    this._repo, {
    this.onDeleted,
    DateTime Function()? clock,
    String Function()? idGenerator,
  }) : _clock = clock ?? (() => DateTime.now().toUtc()),
       _idGenerator =
           idGenerator ??
           (() => 'task_${DateTime.now().microsecondsSinceEpoch}');

  final TaskRepository _repo;

  /// 任务删除后的清理（压缩快照等）。
  ///
  /// 任务没了，挂在它上面的快照必须一起消失——否则下次同 id 任务出现时会
  /// 继承一份过期基准，或者干脆变成孤儿数据。清理失败只记日志：任务已经删了，
  /// 残留最多是垃圾，不该让删除操作报错。
  final Future<void> Function(String id)? onDeleted;

  final DateTime Function() _clock;
  final String Function() _idGenerator;

  @override
  Future<List<Task>> list() => _repo.list();

  @override
  Future<Task> create(Task draft) async {
    final now = _clock();
    final task = draft.copyWith(
      id: draft.id.trim().isEmpty ? _idGenerator() : draft.id,
      createdAt: now,
      updatedAt: now,
    );
    _ensureValid(task);
    if (await _repo.nameExists(task.name)) {
      throw _error('task.name.duplicate');
    }
    await _repo.insert(task);
    AppLogger.instance.info('task', 'create', _describe(task));
    return task;
  }

  @override
  Future<Task> update(Task task) async {
    final existing = await _repo.findById(task.id);
    if (existing == null) throw _error('task.notFound');

    final updated = task.copyWith(
      createdAt: existing.createdAt,
      updatedAt: _clock(),
    );
    _ensureValid(updated);
    if (await _repo.nameExists(updated.name, exceptId: updated.id)) {
      throw _error('task.name.duplicate');
    }
    await _repo.update(updated);
    AppLogger.instance.info('task', 'update', _describe(updated));
    return updated;
  }

  @override
  Future<void> delete(String id) async {
    final removed = await _repo.delete(id);
    if (removed == 0) throw _error('task.notFound');
    try {
      await onDeleted?.call(id);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'task',
        'delete.cleanupFailed',
        error,
        stack,
        {'taskId': id},
      );
    }
    AppLogger.instance.info('task', 'delete', {'taskId': id});
  }

  @override
  Future<void> reorder(List<String> idsInOrder) => _repo.reorder(idsInOrder);

  void _ensureValid(Task task) {
    final errors = task.validate();
    if (errors.isEmpty) return;
    throw AppError(
      AppErrorCategory.config,
      code: errors.first,
      message: errors.join('; '),
    );
  }

  AppError _error(String code) => AppError(AppErrorCategory.config, code: code);

  /// 任务的关键字段一次性记全：排查时不用再回数据库翻配置。
  Map<String, Object?> _describe(Task task) => {
    'taskId': task.id,
    'name': task.name,
    'direction': task.direction.name,
    'mode': task.mode.name,
    'checksum': task.checksum.name,
    'local': '${task.local.kind.name}:${task.local.path}',
    'remote': '${task.remote.kind.name}:${task.remote.path}',
  };
}
