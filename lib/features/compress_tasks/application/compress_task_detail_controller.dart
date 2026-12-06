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

/// 扫描源目录；默认走多 isolate 并行扫描，避免大目录把界面卡住。
typedef CompressScan = Future<Map<String, FsEntry>> Function(String root);

/// 只列一级子项（不递归、不 stat）：进页面时先摆占位行，别等整棵树扫完。
typedef CompressTopLevels = Future<List<String>> Function(String root);

/// 详情页的默认扫描：一级子目录摊到多个 isolate 上并行 stat。
///
/// 以前是「一个 isolate 里顺序 stat」，3.4 万文件约 5.2s；并行后约 0.9s。
Future<Map<String, FsEntry>> scanInParallel(String root) async =>
    (await const LocalScanner().scanParallel(root)).entries;

/// 详情页的默认一级列举：只 list 一次目录，毫秒级。
Future<List<String>> listTopLevels(String root) async =>
    const LocalScanner().listTopLevels(root);

/// 压缩任务详情页的状态机。
///
/// 负责三件容易写错的事，所以干脆都收在这里、便于单测：
/// 1. 打开页面时「扫描 + 读快照 + 读压缩包实际大小/校验值」→ 生成表格；
/// 2. 执行时逐行调用 [LocalCompressRunService]，并把每行结果**就地**写回表格；
/// 3. 执行完只把快照读回内存，不重扫源目录——表格状态已经由执行结果确定。
class CompressTaskDetailController extends ChangeNotifier {
  CompressTaskDetailController({
    required this.task,
    required this.snapshotStore,
    required this.runService,
    this.globalExcludes,
    this.planner = const CompressTaskPlanner(),
    CompressScan? scan,
    CompressTopLevels? topLevels,
    this.archiveStats,
    Future<String> Function(String path, ChecksumPolicy policy)? hasher,
    Future<Map<String, String>> Function(
      List<String> paths,
      ChecksumPolicy policy,
    )?
    batchHasher,
  }) : _scan = scan ?? scanInParallel,
       _topLevels = topLevels ?? listTopLevels,
       _hash = hasher ?? hashFileInIsolate,
       _batchHash = batchHasher ?? (hasher == null ? hashFilesInIsolate : null);

  final Task task;
  final CompressTaskSnapshotStore snapshotStore;
  final LocalCompressRunService runService;
  final ExcludeRuleSet? globalExcludes;
  final CompressTaskPlanner planner;
  final CompressScan _scan;
  final CompressTopLevels _topLevels;

  /// 压缩包实际状态的读取器；为空时读磁盘。
  final CompressArchiveStats? archiveStats;
  final Future<String> Function(String path, ChecksumPolicy policy) _hash;

  /// 批量摘要；注入了单文件哈希器（单测）时为空，退回逐个算。
  final Future<Map<String, String>> Function(
    List<String> paths,
    ChecksumPolicy policy,
  )?
  _batchHash;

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

  /// 表格要显示的行序（含还没比对完的占位行），按名称排序。
  List<String> get order => _order;

  /// 某一行的比对结果；为空表示这一根还在扫描/比对中，界面显示「扫描中…」。
  CompressRow? rowOf(String rootRelPath) => _rows[rootRelPath];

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
  /// 页面不等全部算完才显示：先只 list 一次目录，把一级子项当「扫描中」的
  /// 占位行立起来；整棵树扫完后按根逐个比对，每算完一个根就**就地**替换那
  /// 一行（列表本身不重建、也不重进页面），大目录也不会停在空表上。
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
      final total = Stopwatch()..start();
      final snapshotWatch = Stopwatch()..start();
      final snapshot = await snapshotStore.load(task.id);
      snapshotWatch.stop();
      _snapshot = snapshot;

      // 扫描源目录、读取压缩包状态、列一级子项互不依赖：同时开跑，别串成三段等。
      final scanWatch = Stopwatch()..start();
      final statsWatch = Stopwatch()..start();
      final entriesFuture = _scan(task.local.path).whenComplete(scanWatch.stop);
      final archivesFuture = (archiveStats ?? _readArchiveStats)(
        config,
        snapshot,
      ).whenComplete(statsWatch.stop);
      // 先等「列目录」这一下（毫秒级）：占位行立刻出现，用户不用盯着空表。
      _publishPendingRoots(await _safeTopLevels(task.local.path), snapshot);
      final settled = await Future.wait<Object>([
        entriesFuture,
        archivesFuture,
      ]);
      final entries = settled[0] as Map<String, FsEntry>;
      final archives = settled[1] as Map<String, ArchiveStat>;

      _entries = entries;
      final session = CompressTaskSession(
        planner: planner,
        config: config,
        checksum: task.checksum,
        entries: entries,
        previous: snapshot,
        archives: archives,
        globalExcludes: globalExcludes,
      );
      // 扫完了才知道哪些根真的会进表：清掉多余的占位行，行序也以这里为准。
      _order = session.roots;
      _rows.removeWhere((root, _) => !session.roots.contains(root));
      _loadingTotal = session.roots.length;
      _loadingDone = 0;
      // 先把已知的行放出来，页面不用等第一轮哈希。
      _publishPlan(session.scannedFiles);
      _notify();

      final root = task.local.path.replaceAll(RegExp(r'[\\/]+$'), '');
      final hashWatch = Stopwatch()..start();
      for (final rootRelPath in session.roots) {
        final checksums = await _hashRoot(
          root,
          session.hashTargetsFor(rootRelPath),
        );
        final row = session.rowFor(rootRelPath, checksums);
        if (row == null) {
          _rows.remove(rootRelPath);
        } else {
          _rows[rootRelPath] = row;
        }
        _loadingDone++;
        _currentRoot = rootRelPath;
        // 只替换这一行并刷新一次通知：界面按 key 就地重建该行。
        _publishPlan(session.scannedFiles);
        _notify();
      }
      hashWatch.stop();
      total.stop();

      final plan = _plan!;
      AppLogger.instance.info('compress', 'task.inspect', {
        'taskId': task.id,
        'rows': plan.rows.length,
        'work': plan.workRows.length,
        'files': plan.scannedFiles,
        'changed': plan.changedFileCount,
        'firstRun': snapshot == null,
        // 耗时拆开记：慢的时候一眼能看出卡在扫描、压缩包还是哈希。
        'snapshotMs': snapshotWatch.elapsedMilliseconds,
        'scanMs': scanWatch.elapsedMilliseconds,
        'archiveMs': statsWatch.elapsedMilliseconds,
        'hashMs': hashWatch.elapsedMilliseconds,
        'totalMs': total.elapsedMilliseconds,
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
      // 出了错就别把「扫描中」的占位行留在表里：它们再也等不到结果。
      _order = [
        for (final root in _order)
          if (_rows.containsKey(root)) root,
      ];
      _publishPlan(_plan?.scannedFiles ?? 0);
      if (_plan!.rows.isEmpty) _plan = null;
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

  /// 列一级子项失败不升级成页面错误：扫描本身会抛真正的错。
  Future<List<String>> _safeTopLevels(String root) async {
    try {
      return await _topLevels(root);
    } on Object catch (error) {
      AppLogger.instance.warn('compress', 'task.listTopLevelsFailed', {
        'taskId': task.id,
        'message': '$error',
      });
      return const [];
    }
  }

  /// 先用一级子项把行序立起来（还没有比对结果 → 界面显示「扫描中…」）。
  ///
  /// 磁盘上的根 + 上一轮已有的行 + 快照里还有包的根（目录被删的那种）都算；
  /// 扫完后 [load] 会用 session 的根重建这张表，多余的自然消失。
  void _publishPendingRoots(List<String> tops, CompressTaskSnapshot? snapshot) {
    final all = <String>{...tops, ..._rows.keys};
    for (final archive
        in snapshot?.archives.values ?? const <SnapshotArchive>[]) {
      if (archive.rootRelPath.isNotEmpty) all.add(archive.rootRelPath);
    }
    if (all.isEmpty) return;
    _order = all.toList()..sort();
    _publishPlan(_plan?.scannedFiles ?? 0);
    _notify();
  }

  /// 按计划执行：需要压缩的重压、文件夹没了的删包。
  ///
  /// 传 [only] 时只处理这一行（表格里每行的「压缩 / 删除压缩包」按钮），
  /// 其余行保持原状。每行的结果直接写回表格，**不触发整树重扫**；执行器
  /// 逐行落盘的快照会读回内存，供下一次比对/执行使用。
  Future<CompressTaskRunResult?> run({
    String? password,
    CompressRow? only,
  }) async {
    final plan = _plan;
    final config = task.compress;
    // 比对还没跑完时计划是残缺的（只有已算完的行），不能拿它去压缩。
    if (plan == null || config == null || _running || _loading) return null;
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
          // 结果直接写回这一行：不再整树重扫，表里立刻就是「压好了」。
          if (result.ok) {
            if (result.action == CompressRowAction.deleteArchive) {
              _dropDeletedRow(result);
            } else {
              final row = _rows[result.rootRelPath];
              // 刚压出来的包直接用执行结果里的真实大小填进去，「输出压缩包」
              // 列在这一行压完的瞬间就对上了，不用等任何后续扫描。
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

    // 收尾只把执行器逐行落盘的快照读回来（一次 JSON 读，不扫源目录）：
    // 表格里的状态已经由 onItem 就地写好了，重扫整棵树只会让界面白等几秒；
    // 但快照必须跟上，否则下一次比对会拿着旧快照把刚压好的行重压一遍。
    await _reloadSnapshot();
    return outcome;
  }

  /// 删包成功的那一行从表里去掉；有包没删掉（被占用等）时保留原状。
  ///
  /// 以前收尾会整树重扫，删不掉的行自然又会出现；现在不重扫了，只能靠执行
  /// 结果自己核对：该删的都删了才敢让这行消失，否则用户会以为文件夹已经
  /// 清干净、实际包还躺在保存文件夹里。
  void _dropDeletedRow(CompressItemResult result) {
    final row = _rows[result.rootRelPath];
    final expected = <String>{
      for (final archive in row?.archives ?? const <CompressRowArchive>[])
        if (archive.exists) archive.name,
      ...?row?.staleArchives,
    };
    if (expected.difference(result.deleted.toSet()).isNotEmpty) return;
    _rows.remove(result.rootRelPath);
    _order = [
      for (final root in _order)
        if (root != result.rootRelPath) root,
    ];
    _publishPlan(_plan?.scannedFiles ?? 0);
  }

  /// 执行后同步快照到内存：只读快照文件，不碰源目录。
  Future<void> _reloadSnapshot() async {
    try {
      final saved = await snapshotStore.load(task.id);
      if (saved != null) _snapshot = saved;
    } on Object catch (error) {
      AppLogger.instance.warn('compress', 'task.snapshotReloadFailed', {
        'taskId': task.id,
        'message': '$error',
      });
    }
  }

  /// 算一个根下需要摘要的文件，键是相对路径。
  ///
  /// 默认整批丢进一个后台 isolate：上千个小文件逐个起 isolate 时，spawn 的
  /// 固定开销比摘要本身还贵。读不出来的文件不返回，计划器会退化成按时间判断。
  Future<Map<String, String>> _hashRoot(
    String root,
    Set<String> targets,
  ) async {
    if (targets.isEmpty) return const {};
    final batch = _batchHash;
    if (batch == null) {
      final result = <String, String>{};
      for (final path in targets) {
        try {
          result[path] = await _hash('$root/$path', task.checksum);
        } on Object catch (error) {
          AppLogger.instance.warn('compress', 'hash.failed', {
            'taskId': task.id,
            'path': path,
            'message': '$error',
          });
        }
      }
      return result;
    }

    final values = await batch([
      for (final path in targets) '$root/$path',
    ], task.checksum);
    if (values.length != targets.length) {
      AppLogger.instance.warn('compress', 'hash.partial', {
        'taskId': task.id,
        'root': root,
        'expected': targets.length,
        'got': values.length,
      });
    }
    return {for (final path in targets) path: ?values['$root/$path']};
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
