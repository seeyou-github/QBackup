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
typedef CompressArchiveStats = Future<Map<String, ArchiveStat>> Function(
  CompressConfig config,
  CompressTaskSnapshot? previous,
);

/// 扫描源目录；默认丢到后台 isolate，避免大目录把界面卡住。
typedef CompressScan = Future<Map<String, FsEntry>> Function(String root);

Future<Map<String, FsEntry>> scanInIsolate(String root) =>
    Isolate.run(() async {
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
  final Map<String, CompressRow> _rows = {};
  List<String> _order = const [];
  int _loadingDone = 0;
  int _loadingTotal = 0;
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

  /// 逐根比对进度：页面据此显示「正在与快照对比 x/y」。
  int get loadingDone => _loadingDone;
  int get loadingTotal => _loadingTotal;
  String get currentLabel => _currentLabel;

  /// 还在扫描源目录（比对总数未知），界面用不确定进度条。
  bool get scanning => _loading && _loadingTotal <= 0;

  /// 比对进度 0~1；总数未知时为 null（表示不确定）。
  double? get loadingProgress => _loadingTotal <= 0
      ? null
      : (_loadingDone / _loadingTotal).clamp(0.0, 1.0).toDouble();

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

  /// 扫描源目录、读快照，再**按一级子文件夹逐个比对**。
  ///
  /// 页面不等全部算完才显示：先立起表头，每算完一个根就追加一行，
  /// 这样大目录也不会停在「加载中」。
  Future<void> load() async {
    final config = task.compress;
    if (config == null) {
      _errorCode = 'compress.missing';
      _notify();
      return;
    }
    _loading = true;
    _errorCode = null;
    // 重新检测时先清掉上一轮的 x/y，否则界面会拿着旧总数显示「扫描中 8/8」。
    _loadingDone = 0;
    _loadingTotal = 0;
    _currentRoot = null;
    _currentLabel = '';
    _notify();
    try {
      final snapshot = await snapshotStore.load(task.id);
      final entries = await _scan(task.local.path);
      _snapshot = snapshot;
      _entries = entries;
      final archives = await (archiveStats ?? _readArchiveStats)(
        config,
        snapshot,
      );
      final session = CompressTaskSession(
        planner: planner,
        config: config,
        checksum: task.checksum,
        entries: entries,
        previous: snapshot,
        archives: archives,
        globalExcludes: globalExcludes,
      );
      _order = session.roots;
      _rows.removeWhere((root, _) => !session.roots.contains(root));
      _loadingTotal = session.roots.length;
      _loadingDone = 0;
      // 先把已知的行放出来，页面不用等第一轮哈希。
      _publishPlan(session.scannedFiles);
      _notify();

      final root = task.local.path.replaceAll(RegExp(r'[\\/]+$'), '');
      for (final rootRelPath in session.roots) {
        final checksums = <String, String>{};
        for (final path in session.hashTargetsFor(rootRelPath)) {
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
        final row = session.rowFor(rootRelPath, checksums);
        if (row == null) {
          _rows.remove(rootRelPath);
        } else {
          _rows[rootRelPath] = row;
        }
        _loadingDone++;
        _currentRoot = rootRelPath;
        _publishPlan(session.scannedFiles);
        _notify();
      }

      final plan = _plan!;
      AppLogger.instance.info('compress', 'task.inspect', {
        'taskId': task.id,
        'rows': plan.rows.length,
        'work': plan.workRows.length,
        'files': plan.scannedFiles,
        'changed': plan.changedFileCount,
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
      _currentRoot = null;
      _notify();
    }
  }

  /// 把 `_rows` 组装成页面用的计划快照。
  void _publishPlan(int scannedFiles) {
    _plan = CompressTaskPlan(
      rows: [for (final root in _order) ?_rows[root]],
      scannedFiles: scannedFiles,
    );
  }

  /// 按计划执行：需要压缩的重压、文件夹没了的删包。
  ///
  /// 传 [only] 时只处理这一行（表格里每行的「压缩 / 删除压缩包」按钮），
  /// 其余行保持原状。
  Future<CompressTaskRunResult?> run({
    String? password,
    CompressRow? only,
  }) async {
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
          // 已完成的行先就地更新，别让用户盯着「待压缩」等整轮重检。
          if (result.ok) {
            if (result.action == CompressRowAction.deleteArchive) {
              _rows.remove(result.rootRelPath);
              _order = [
                for (final root in _order)
                  if (root != result.rootRelPath) root,
              ];
            } else {
              final row = _rows[result.rootRelPath];
              // 刚压出来的包直接用执行结果里的真实大小填进去：收尾的全量重检
              // 要重扫源目录、可能还要重算摘要，慢的时候能拖上好几秒，期间
              // 「输出压缩包」列一直空着会让人以为没压成功。
              final produced = [
                for (final archive in result.archives)
                  CompressRowArchive(
                    name: archive.name,
                    size: archive.size,
                    exists: true,
                    changed: false,
                    hot: archive.hot,
                    encrypted: archive.encrypted,
                  ),
              ];
              _rows[result.rootRelPath] = CompressRow(
                rootRelPath: result.rootRelPath,
                status: CompressRowStatus.unchanged,
                action: CompressRowAction.none,
                artifacts: row?.artifacts ?? const [],
                // 本次产出的包就是这一根的全部包（其余包执行时已被清掉）。
                archives: produced,
                changes: const [],
              );
            }
            _publishPlan(_plan?.scannedFiles ?? 0);
          }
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
      AppLogger.instance.exception('compress', 'task.runFailed', error, stack, {
        'taskId': task.id,
      });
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
