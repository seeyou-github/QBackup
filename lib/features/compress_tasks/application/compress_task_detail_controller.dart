import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../../core/logging/app_logger.dart';
import '../../../data/local/compress_archive_stats.dart';
import '../../../data/local/compress_task_snapshot_store.dart';
import '../../../data/services/local_compress_run_service.dart';
import '../../../data/verify/hash.dart';
import '../../../domain/models/compress_config.dart';
import '../../../domain/models/compress_task_snapshot.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/compress_task_planner.dart';
import '../../../domain/rules/rule_codec.dart';
import '../../../domain/scanning/local_scanner.dart';

/// 读取压缩包保存文件夹里的实际状态（大小，必要时校验值）。
typedef CompressArchiveStats =
    Future<Map<String, ArchiveStat>> Function(
      CompressConfig config,
      CompressTaskSnapshot? previous,
    );

/// 扫描源目录；默认丢到后台 isolate，避免大目录把界面卡住。
typedef CompressScan = Future<Map<String, FsEntry>> Function(String root);

Future<Map<String, FsEntry>> scanInIsolate(String root) => Isolate.run(() async {
  final result = await const LocalScanner().scan(root);
  return result.entries;
});

/// 压缩任务详情页的状态机。
///
/// 负责三件容易写错的事，所以干脆都收在这里、便于单测：
/// 1. 打开页面时「扫描 + 读快照 + 读压缩包实际大小/校验值」→ 生成表格；
/// 2. 执行时逐行调用 [LocalCompressRunService]，并把每行结果反馈给界面；
/// 3. 执行完重新比对一次，让表回到「真实状态」。
class CompressTaskDetailController extends ChangeNotifier {
  CompressTaskDetailController({
    required this.task,
    required this.snapshotStore,
    required this.runService,
    this.globalExcludes,
    this.planner = const CompressTaskPlanner(),
    CompressScan? scan,
    this.archiveStats,
    Future<String> Function(String path, ChecksumPolicy policy)? hasher,
  }) : _scan = scan ?? scanInIsolate,
       _hash = hasher ?? hashFile;

  final Task task;
  final CompressTaskSnapshotStore snapshotStore;
  final LocalCompressRunService runService;
  final ExcludeRuleSet? globalExcludes;
  final CompressTaskPlanner planner;
  final CompressScan _scan;
  /// 压缩包实际状态的读取器；为空时读磁盘。
  final CompressArchiveStats? archiveStats;
  final Future<String> Function(String path, ChecksumPolicy policy) _hash;

  bool _loading = false;
  bool _running = false;
  String? _errorCode;
  CompressTaskPlan? _plan;
  CompressTaskSnapshot? _snapshot;
  Map<String, FsEntry> _entries = const {};
  int _completed = 0;
  int _total = 0;
  String _currentLabel = '';
  String? _currentRoot;
  final Map<String, CompressItemResult> _results = {};
  bool _disposed = false;

  bool get loading => _loading;
  bool get running => _running;
  String? get errorCode => _errorCode;
  CompressTaskPlan? get plan => _plan;
  CompressTaskSnapshot? get snapshot => _snapshot;
  Map<String, FsEntry> get entries => _entries;
  Map<String, CompressItemResult> get results => Map.unmodifiable(_results);

  int get completed => _completed;
  int get total => _total;
  String get currentLabel => _currentLabel;

  /// 正在处理的一级子文件夹；界面只给这一行画「进行中」。
  String? get currentRoot => _currentRoot;

  double get progress => _total <= 0 ? 0 : (_completed / _total).clamp(0, 1);

  /// 首次压缩：没有任何历史快照，界面上要解释一句。
  bool get firstRun => (_snapshot?.isEmpty ?? true);

  CompressConfig? get config => task.compress;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 扫描源目录、读快照、比对压缩包，生成表格。
  Future<void> load() async {
    final config = task.compress;
    if (config == null) {
      _errorCode = 'compress.missing';
      _notify();
      return;
    }
    _loading = true;
    _errorCode = null;
    _notify();
    try {
      final snapshot = await snapshotStore.load(task.id);
      final entries = await _scan(task.local.path);
      final archives = await (archiveStats ?? _readArchiveStats)(
        config,
        snapshot,
      );
      final candidates = planner.hashCandidates(
        config: config,
        checksum: task.checksum,
        previous: snapshot,
        entries: entries,
        globalExcludes: globalExcludes,
      );
      final checksums = <String, String>{};
      final root = task.local.path.replaceAll(RegExp(r'[\\/]+$'), '');
      for (final path in candidates) {
        try {
          checksums[path] = await _hash('$root/$path', task.checksum);
        } on Object catch (error) {
          // 单个文件读不出来（权限、被别人独占）不该让整页失败：
          // 留空会退化成「按修改时间判断」，也就是多压一次。
          AppLogger.instance.warn('compress', 'hash.failed', {
            'taskId': task.id,
            'path': path,
            'message': '$error',
          });
        }
      }
      final plan = planner.plan(
        config: config,
        checksum: task.checksum,
        entries: entries,
        previous: snapshot,
        fileChecksums: checksums,
        archives: archives,
        globalExcludes: globalExcludes,
      );
      _snapshot = snapshot;
      _entries = entries;
      _plan = plan;
      AppLogger.instance.info('compress', 'task.inspect', {
        'taskId': task.id,
        'rows': plan.rows.length,
        'work': plan.workRows.length,
        'files': plan.scannedFiles,
        'changed': plan.changedFileCount,
        'hashed': checksums.length,
        'firstRun': snapshot == null,
      });
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'compress',
        'task.inspectFailed',
        error,
        stack,
        {'taskId': task.id},
      );
      _errorCode = '$error';
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// 按计划执行：需要压缩的重压、文件夹没了的删包。
  ///
  /// 传 [only] 时只处理这一行（表格里每行的「压缩 / 删除压缩包」按钮），
  /// 其余行保持原状。
  Future<CompressTaskRunResult?> run({String? password, CompressRow? only}) async {
    final plan = _plan;
    final config = task.compress;
    if (plan == null || config == null || _running) return null;
    if (!plan.hasWork) return null;
    final effective = only == null
        ? plan
        : CompressTaskPlan(
            rows: [only],
            excludedFiles: plan.excludedFiles,
            scannedFiles: plan.scannedFiles,
          );
    if (!effective.hasWork) return null;
    if (config.hasEncryption && (password == null || password.isEmpty)) {
      _errorCode = 'compress.password.required';
      _notify();
      return null;
    }

    _running = true;
    _errorCode = null;
    _completed = 0;
    _total = effective.workRows.length;
    _currentLabel = '';
    _currentRoot = null;
    _results.clear();
    _notify();
    AppLogger.instance.info('compress', 'task.run', {
      'taskId': task.id,
      'rows': _total,
      'compress': effective.compressCount,
      'delete': effective.deleteCount,
      'output': config.outputPath,
    });

    CompressTaskRunResult? outcome;
    try {
      outcome = await runService.run(
        task: task,
        plan: effective,
        entries: _entries,
        snapshot: _snapshot ?? CompressTaskSnapshot.empty,
        password: password,
        onItemStart: (index, root) {
          _currentRoot = root;
          _currentLabel = root;
          _notify();
        },
        onItem: (index, result) {
          _results[result.rootRelPath] = result;
          _completed = _results.length;
          _currentRoot = null;
          _currentLabel = result.rootRelPath;
          _notify();
        },
        onArchiveProgress: (index, progress, name) {
          _currentLabel = name;
          _notify();
        },
      );
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'compress',
        'task.runFailed',
        error,
        stack,
        {'taskId': task.id},
      );
      _errorCode = '$error';
    } finally {
      _running = false;
      _currentRoot = null;
      _notify();
    }

    // 执行完必须重新比对：删包/压包都会改变压缩包的实际状态，
    // 拿旧计划继续显示会出现「已经压好了还写着待压缩」。
    await load();
    return outcome;
  }

  /// 读取压缩包保存文件夹里每个包的实际大小；需要时再算校验值。
  Future<Map<String, ArchiveStat>> _readArchiveStats(
    CompressConfig config,
    CompressTaskSnapshot? snapshot,
  ) => readArchiveStats(
    config: config,
    previous: snapshot,
    checksum: task.checksum,
    planner: planner,
    hasher: _hash,
    logScope: 'compress.task',
  );
}
