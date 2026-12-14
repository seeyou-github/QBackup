import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/local/compress_archive_stats.dart';
import '../../../data/local/compress_task_snapshot_store.dart';
import '../../../data/services/local_compress_run_service.dart';
import '../../../data/verify/hash.dart';
import '../../../domain/models/compress_config.dart';
import '../../../domain/models/compress_task_snapshot.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/models/run_item.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/compress_task_planner.dart';
import '../../../domain/rules/exclude_rule_engine.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/rules/rule_codec.dart';
import '../../../domain/run/cancellation.dart';
import '../../../domain/run/run_store.dart';
import '../../../domain/scanning/local_scanner.dart';

/// 读取压缩包保存文件夹里的实际状态（大小，必要时校验值）。
typedef CompressArchiveStats = Future<Map<String, ArchiveStat>> Function(
  CompressConfig config,
  CompressTaskSnapshot? previous,
);

/// 扫描源目录；默认走多 isolate 并行扫描，避免大目录把界面卡住。
typedef CompressScan = Future<Map<String, FsEntry>> Function(String root);

/// 只列一级子项（不递归）：进页面时先摆占位行，别等整棵树扫完。
///
/// 返回的既有目录也有文件：目录压成 zip，文件不压缩、直接同步到保存文件夹，
/// 两者都要成行，所以类型必须一起带回来。
typedef CompressTopLevels = Future<List<FsEntry>> Function(String root);

/// 详情页的默认扫描：一级子目录摊到多个 isolate 上并行 stat。
///
/// 以前是「一个 isolate 里顺序 stat」，3.4 万文件约 5.2s；并行后约 0.9s。
Future<Map<String, FsEntry>> scanInParallel(String root) async =>
    (await const LocalScanner().scanParallel(root)).entries;

/// 详情页的默认一级列举：只 list 一次目录（毫秒级），目录与散文件一起。
Future<List<FsEntry>> listTopLevelItems(String root) async =>
    const LocalScanner().listTopLevelItems(root);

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
    this.history,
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
       _topLevels = topLevels ?? listTopLevelItems,
       _hash = hasher ?? hashFileInIsolate,
       _batchHash = batchHasher ?? (hasher == null ? hashFilesInIsolate : null);

  final Task task;
  final CompressTaskSnapshotStore snapshotStore;
  final LocalCompressRunService runService;
  final ExcludeRuleSet? globalExcludes;

  /// 运行历史写入端：整条任务执行一次就往进度页的历史里记一条，明细是「动了
  /// 哪些压缩包」。为空表示这次执行不落历史（单测里的临时实例）。
  ///
  /// 表格里单行的「压缩 / 删除压缩包」不算一次任务执行，不记历史：那是局部
  /// 修补，记进去只会让历史列表被一串短记录刷屏。
  final RunHistoryWriter? history;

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

  /// 根目录下的散文件（不压缩、直接复制）。界面据此决定图标与是否可展开。
  final Set<String> _fileItems = {};
  int _loadingDone = 0;
  int _loadingTotal = 0;

  /// 已经扫过的文件数；逐根累加，避免每次都去数一遍全部 entries。
  int _scannedFiles = 0;
  int _completed = 0;
  int _total = 0;
  String _currentLabel = '';
  String? _currentRoot;

  /// 正在扫描的那个根；为空表示此刻没有根在扫（排队中的行显示「待扫描」）。
  String? _scanningRoot;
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

  /// 某一行的执行结果（成功/失败都有）；为空表示这一轮还没处理到它。
  ///
  /// 失败的那一行界面据此标出「执行失败」，悬停能看到文件与原因。
  CompressItemResult? resultOf(String rootRelPath) => _results[rootRelPath];

  /// 这个条目是不是根目录下的散文件（不压缩、直接复制到保存文件夹）。
  bool isFileItem(String name) => _fileItems.contains(name);

  int get completed => _completed;
  int get total => _total;

  /// 逐根比对进度：页面据此显示「正在与快照对比 x/y」。
  int get loadingDone => _loadingDone;
  int get loadingTotal => _loadingTotal;
  String get currentLabel => _currentLabel;

  /// 此刻正在扫的根；界面据此只给这一行写「扫描中…」，其余排队行写「待扫描」。
  String? get scanningRoot => _scanningRoot;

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
  /// 扫描源目录、读快照，再**按一级子文件夹逐个扫描、逐个比对**。
  ///
  /// 页面不等任何一个文件夹：先只 list 一次目录，套上排除规则后把占位行立
  /// 起来（操作列「扫描中…」）；随后按顺序扫，第 1 个文件夹算完就替换它那一
  /// 行，不等第 2 个。大目录也不会停在空表上，更不会「全部扫完才一起变色」。
  ///
  /// [cancel] 用来中途放弃比对：卡片上点「停止」时不必等整棵树扫完。
  Future<void> load({CancellationToken? cancel}) async {
    final config = task.compress;
    if (config == null) {
      _errorCode = 'compress.missing';
      _notify();
      return;
    }
    _loading = true;
    _errorCode = null;
    // 重新检测时先清掉上一轮的 x/y，否则界面会拿着旧总数显示「对比 8/8」。
    _loadingDone = 0;
    _loadingTotal = 0;
    _currentRoot = null;
    _scanningRoot = null;
    _currentLabel = '';
    // 重新检测等于从头再来：上一轮的失败标记不该继续挂在表上。
    _results.clear();
    _notify();
    try {
      final total = Stopwatch()..start();
      final snapshotWatch = Stopwatch()..start();
      final snapshot = await snapshotStore.load(task.id);
      snapshotWatch.stop();
      _snapshot = snapshot;

      final source = task.local.path;
      // 压缩包状态只读一次：它是整个保存文件夹的 stat，逐根重复读没意义，
      // 让它在后台跑，等第一个根扫完时大概率已经就绪。
      final statsWatch = Stopwatch()..start();
      final archivesFuture = (archiveStats ?? _readArchiveStats)(
        config,
        snapshot,
      ).whenComplete(statsWatch.stop);

      // 先只列一级子项（毫秒级），套排除规则后立刻立起占位行。
      final listed = await _safeTopLevels(source);
      // 列不出来时沿用上一轮的行：类型从已经算好的行里取，别把散文件当目录
      // 去扫（那样会扫出「目录不存在」，误判成文件夹已删、反手把副本删掉）。
      final items = listed.isEmpty && _rows.isNotEmpty
          ? [
              for (final root in _rows.keys)
                FsEntry(
                  path: root,
                  isDirectory: _rows[root]?.kind == CompressRowKind.folder,
                ),
            ]
          : listed;
      final roots = _pendingRoots(items, config, snapshot);
      final files = _pendingFiles(items, config, snapshot);
      // 文件夹在上、散文件在下，两组各自按名称排序：混在一起排会让
      // `a-note.txt` 插到 `Docs` 前面，看上去像是个文件夹。
      _order = [...roots..sort(), ...files..sort()];
      _fileItems
        ..clear()
        ..addAll(files);
      final orderSet = _order.toSet();
      final filesByName = {
        for (final item in items)
          if (!item.isDirectory) item.path: item,
      };
      _rows.removeWhere((root, _) => !orderSet.contains(root));
      _loadingTotal = _order.length;
      _loadingDone = 0;
      _entries = const {};
      _scannedFiles = 0;
      // 行还没算出来，先不建计划：摘要条固定按 0 摆着，每算完一个根再由
      // _publishPlan 更新数字。
      _plan = null;
      _notify();
      // 没有可压缩的文件夹：给一张空计划，页面据此显示空态，也别再等归档状态。
      if (_order.isEmpty) {
        _publishPlan(0);
        return;
      }

      final archives = await archivesFuture;
      final hashWatch = Stopwatch()..start();
      for (final item in _order) {
        // 用户点了停止：剩下的根不再比对，也不必再扫。
        if (cancel?.isCancelled ?? false) return;
        // 只有当前这一项是「扫描中…」，排在后面的都是「待扫描」。
        _scanningRoot = item;
        _currentRoot = null;
        _notify();

        final isFile = _fileItems.contains(item);
        if (isFile) {
          final current = filesByName[item];
          if (current != null) {
            _entries = {..._entries, item: current};
            _scannedFiles += 1;
          }
          // 散文件不压缩：只比大小/时间，必要时读一次摘要，算出一行「复制」。
          // 目录列表读不出来时的兜底条目没有大小/时间（size 0 且无 mtime），
          // 那种情况算不出差异，沿用上一轮的行，别凭空判成「已变更」再复制一遍。
          if (current == null || current.size > 0 || current.modified != null) {
            final row = await _fileRow(
              item,
              current,
              snapshot: snapshot,
              archives: archives,
            );
            if (row == null) {
              _rows.remove(item);
            } else {
              _rows[item] = row;
            }
          }
        } else {
          // 逐根扫描：第 1 个根扫完就出第 1 行，第 2 个根不用等第 1 个的摘要。
          Map<String, FsEntry> rootEntries = const {};
          // 扫描结果要区分三种情况：目录还在（可能一个文件都没有）、目录已经
          // 没了、这一次没读成功（权限/文件被占用）。前两种要靠这个标记把空
          // 文件夹从「已删除」里摘出来；第三种两条路都不能走——判成删除会
          // 引导用户删掉远端的包，判成空文件夹又会拿空包顶掉正常产物。
          var rootExists = true;
          var readable = true;
          try {
            rootEntries = await _scanRoot(item);
          } on AppError catch (error) {
            // 目录已经被删、但快照里还留着包：不是错误，这一行会算成
            // 「文件夹删除」并给出清包动作。
            if (error.code == 'local.notFound') {
              rootExists = false;
              AppLogger.instance.info('compress', 'task.rootMissing', {
                'taskId': task.id,
                'root': item,
              });
            } else {
              readable = false;
              _logScanFailure(item, error, StackTrace.current);
            }
          } on Object catch (error, stack) {
            // 单个根扫不动（权限/文件被占用）不该让整页失败：记一笔、这一行
            // 就不出结果，其余行照常。
            readable = false;
            _logScanFailure(item, error, stack);
          }
          _entries = {..._entries, ...rootEntries};
          _scannedFiles += rootEntries.values
              .where((entry) => !entry.isDirectory)
              .length;

          final session = CompressTaskSession(
            planner: planner,
            config: config,
            checksum: task.checksum,
            entries: rootEntries,
            previous: snapshot,
            archives: archives,
            existingRoots: {if (rootExists && readable) item},
            unreadableRoots: {if (!readable) item},
            globalExcludes: globalExcludes,
          );
          final checksums = await _hashRoot(
            source,
            session.hashTargetsFor(item),
          );
          final row = session.rowFor(item, checksums);
          if (row == null) {
            _rows.remove(item);
          } else {
            _rows[item] = row;
          }
        }
        _loadingDone++;
        _scanningRoot = null;
        _currentRoot = item;
        // 只把这一行换掉并通知一次：列表不重建、页面不重进。
        _publishPlan(_scannedFiles);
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
      if (_plan?.rows.isEmpty ?? true) _plan = null;
    } finally {
      _loading = false;
      _currentRoot = null;
      _scanningRoot = null;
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
  Future<List<FsEntry>> _safeTopLevels(String root) async {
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

  /// 进页面时要显示的文件夹行：磁盘一级子目录（套排除规则后）∪ 快照里还有包的根。
  ///
  /// 排除规则必须在这里就生效：被排除的文件夹连「扫描中…」都不该出现，
  /// 否则用户会以为它会产出压缩包。「仅压缩选中的文件夹」同理——没勾的
  /// 文件夹连行都不该有（判定口径与 [CompressTaskSession] 保持一致）。
  List<String> _pendingRoots(
    List<FsEntry> items,
    CompressConfig config,
    CompressTaskSnapshot? snapshot,
  ) {
    final engine = ExcludeRuleEngine(
      global: globalExcludes,
      task: config.exclude,
    );
    final selected = <String>{
      for (final root in config.roots)
        if (root.selected) PathUtils.normalize(root.relPath),
    };
    // 只有存在被取消勾选的根时才按勾选过滤磁盘上新出现的目录，否则它们会
    // 被误判成「已移出范围」。快照里已有的旧包不受这个过滤影响，见下方循环。
    final respectsSelection = config.roots.any((root) => !root.selected);
    bool keep(String root) {
      if (config.onlySelected && !config.selectedItems.contains(root)) {
        return false;
      }
      if (respectsSelection && !selected.contains(root)) return false;
      return !engine.evaluate(root, isDir: true).excluded;
    }

    final result = <String>{
      for (final item in items)
        if (item.isDirectory && !item.path.contains('/') && keep(item.path))
          item.path,
    };
    // 快照里有包就进表：目录被删了、或用户取消勾选了它，都要显示「待删除」
    // 并在执行时清掉。勾选状态只决定「这次压不压」，不决定「旧包留不留」。
    for (final archive
        in snapshot?.archives.values ?? const <SnapshotArchive>[]) {
      final root = archive.rootRelPath;
      if (root.isEmpty || root.contains('/')) continue;
      if (!engine.evaluate(root, isDir: true).excluded) result.add(root);
    }
    return result.toList()..sort();
  }

  /// 进页面时要显示的散文件行：源目录根部现有的非文件夹条目 ∪ 快照里还记着
  /// 的散文件（源文件可能已经被删，副本还在保存文件夹里，需要一行去清掉）。
  ///
  /// 这些条目**不压缩**，执行时原样复制到保存文件夹，所以它们既不是压缩任务
  /// 的「根」，也不受根的勾选状态影响，只认排除规则与「仅压缩选中的文件夹」
  /// 的白名单。
  List<String> _pendingFiles(
    List<FsEntry> items,
    CompressConfig config,
    CompressTaskSnapshot? snapshot,
  ) {
    final engine = ExcludeRuleEngine(
      global: globalExcludes,
      task: config.exclude,
    );
    // 只认一级相对路径：带 `/` 的是压缩文件夹**内部**的文件，归 zip 管。
    bool keep(String name) =>
        !name.contains('/') &&
        (!config.onlySelected || config.selectedItems.contains(name)) &&
        !engine.evaluate(name, isDir: false).excluded;

    return <String>{
      for (final item in items)
        if (!item.isDirectory && keep(item.path)) item.path,
      for (final name in snapshot?.copies.keys ?? const <String>[])
        if (keep(name)) name,
      for (final path in snapshot?.files.keys ?? const <String>[])
        if (keep(path)) path,
    }.toList()..sort();
  }

  /// 算一个散文件的行：只比大小/时间，必要（摘要档且时间变了）时才读一次摘要。
  ///
  /// [current] 为空表示源文件已经被删，这一行会变成「删除副本」。
  Future<CompressRow?> _fileRow(
    String name,
    FsEntry? current, {
    required CompressTaskSnapshot? snapshot,
    required Map<String, ArchiveStat> archives,
  }) async {
    final needHash =
        current != null &&
        planner.needsFileHash(
          checksum: task.checksum,
          previous: snapshot,
          file: current,
        );
    final checksums = needHash
        ? await _hashRoot(task.local.path, {name})
        : const <String, String>{};
    return planner.planTopLevelFile(
      name: name,
      current: current,
      previous: snapshot,
      copy: archives[name],
      checksum: task.checksum,
      fileChecksum: checksums[name],
    );
  }

  void _logScanFailure(String root, Object error, StackTrace stack) {
    AppLogger.instance.exception(
      'compress',
      'task.scanRootFailed',
      error,
      stack,
      {'taskId': task.id, 'root': root},
    );
  }

  /// 扫描一个一级子文件夹，并把路径补回一级前缀。
  ///
  /// [_scan] 拿到的是子目录，返回的键相对该子目录；统一成「相对源目录」，
  /// 后面的计划器、执行器、摘要读取都只认这一种口径。
  Future<Map<String, FsEntry>> _scanRoot(String root) async {
    final entries = await _scan(p.join(task.local.path, root));
    return {
      // 用 map 的键（相对该子目录的路径）而不是 FsEntry.path：两者约定一致，
      // 以键为准时注入的扫描器只要把键命名对就行。
      for (final entry in entries.entries)
        '$root/${entry.key}': FsEntry(
          path: '$root/${entry.key}',
          isDirectory: entry.value.isDirectory,
          size: entry.value.size,
          modified: entry.value.modified,
        ),
    };
  }

  /// 按计划执行：需要压缩的重压、文件夹没了的删包。
  ///
  /// 传 [only] 时只处理这一行（表格里每行的「压缩 / 删除压缩包」按钮），
  /// 其余行保持原状，**也不写运行历史**（只有整条任务执行才算一次运行）。
  /// 每行的结果直接写回表格，**不触发整树重扫**；执行器逐行落盘的快照会读回
  /// 内存，供下一次比对/执行使用。
  ///
  /// [cancel] 让调用方（压缩列表卡片上的「停止」）能中断这一轮：执行器每
  /// 处理一个包之前都会检查一次令牌，已经落盘的行不会在下次被重做。
  Future<CompressTaskRunResult?> run({
    String? password,
    CompressRow? only,
    CancellationToken? cancel,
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
    // 只有这次真要重建加密产物才要口令。任务开了加密但加密文件没变时，
    // 调用方不必弹框，这里也不拦。
    if (effective.needsZipPassword && (password == null || password.isEmpty)) {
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

    // 进历史：进度页那条记录与点开后的「压缩包增删改」都来自这里。
    // 只有整条任务执行才记；表格里单行的压缩是局部修补，不进历史。
    // 历史写不进去不该挡住压缩本身，所以整段失败就退化成「不记录」。
    _CompressRunJournal? journal;
    if (history != null && only == null) {
      final pending = _CompressRunJournal(history: history!, task: task);
      try {
        await pending.begin(_plannedArchives(effective));
        journal = pending;
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'compress',
          'task.historyBeginFailed',
          error,
          stack,
          {'taskId': task.id},
        );
      }
    }

    CompressTaskRunResult? outcome;
    String? runErrorCode;
    try {
      outcome = await runService.run(
        task: task,
        plan: effective,
        entries: _entries,
        snapshot: _snapshot ?? CompressTaskSnapshot.empty,
        password: password,
        cancel: cancel,
        onItemStart: (index, root) {
          _currentRoot = root;
          _currentLabel = root;
          _notify();
        },
        onItem: (index, result) {
          // 先留一份「执行前的行」：下面会把它就地覆盖掉，而历史要按它判断
          // 这个包原本在不在（在 = 修改，不在 = 新增）。
          final previous = _rows[result.rootRelPath];
          _results[result.rootRelPath] = result;
          journal?.record(result, previous);
          // 结果直接写回这一行：不再整树重扫，表里立刻就是「压好了」。
          if (result.ok) {
            if (result.action == CompressRowAction.deleteArchive) {
              _dropDeletedRow(result);
            } else {
              final row = previous;
              // 刚压出来的包直接用执行结果里的真实大小填进去，「输出压缩包」
              // 列在这一行压完的瞬间就对上了，不用等任何后续扫描。
              // 只把这次重打的包换成新大小；没变的那一组原样留在「输出压缩包」
              // 列里（高频变动不应该让普通包从表里消失）。
              final shown = <String, CompressRowArchive>{
                for (final archive
                    in row?.archives ?? const <CompressRowArchive>[])
                  archive.name: archive,
              };
              for (final archive in result.archives) {
                shown[archive.name] = CompressRowArchive(
                  name: archive.name,
                  size: archive.size,
                  exists: true,
                  changed: false,
                  hot: archive.hot,
                  encrypted: archive.encrypted,
                );
              }
              for (final name in result.deleted) {
                shown.remove(name);
              }
              _rows[result.rootRelPath] = CompressRow(
                rootRelPath: result.rootRelPath,
                // 散文件行执行完还是散文件行：别在这里退化成文件夹行。
                kind: row?.kind ?? CompressRowKind.folder,
                status: CompressRowStatus.unchanged,
                action: CompressRowAction.none,
                // 这一轮已经跑完，所有包都不再标「待重建」。
                artifacts: [
                  for (final artifact
                      in row?.artifacts ?? const <CompressArtifactInfo>[])
                    artifact.copyWith(rebuild: false),
                ],
                archives: shown.values.toList(),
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
      runErrorCode = error is AppError ? error.code : 'compress.runFailed';
    } finally {
      _running = false;
      _currentRoot = null;
      _notify();
    }

    // 收尾只把执行器逐行落盘的快照读回来（一次 JSON 读，不扫源目录）：
    // 表格里的状态已经由 onItem 就地写好了，重扫整棵树只会让界面白等几秒；
    // 但快照必须跟上，否则下一次比对会拿着旧快照把刚压好的行重压一遍。
    await _reloadSnapshot();

    if (journal != null) {
      final verdict = _verdictOf(
        outcome,
        runErrorCode,
        paused: cancel?.isPaused ?? false,
      );
      try {
        await journal.finish(status: verdict.status, error: verdict.error);
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'compress',
          'task.historyFinishFailed',
          error,
          stack,
          {'taskId': task.id},
        );
      }
    }
    return outcome;
  }

  /// 计划里一共要动多少个包（产出的 + 要删的）：历史记录拿它当分母。
  int _plannedArchives(CompressTaskPlan plan) {
    var total = 0;
    for (final row in plan.workRows) {
      switch (row.action) {
        case CompressRowAction.deleteArchive:
          // 目录已删除的行，archives 与 staleArchives 可能记着同一个包，
          // 按名字去重：执行时那个文件也只删一次。
          total += <String>{
            for (final archive in row.archives)
              if (archive.exists) archive.name,
            ...row.staleArchives,
          }.length;
        case CompressRowAction.compress:
        case CompressRowAction.recompress:
          total += <String>{
            for (final artifact in row.artifacts) artifact.name,
            ...row.staleArchives,
          }.length;
        case CompressRowAction.copyFile:
          // 散文件一个一行动作：同步一个副本算一个。
          total += 1;
        case CompressRowAction.none:
          break;
      }
    }
    return total;
  }

  /// 一次执行收敛成历史记录里的状态与失败原因。
  ({RunStatus status, AppErrorSummary? error}) _verdictOf(
    CompressTaskRunResult? outcome,
    String? errorCode, {
    bool paused = false,
  }) {
    if (errorCode != null) {
      return (
        status: RunStatus.failed,
        error: AppErrorSummary(code: errorCode),
      );
    }
    if (outcome == null) {
      return (
        status: RunStatus.failed,
        error: const AppErrorSummary(code: 'compress.runFailed'),
      );
    }
    if (outcome.cancelled) {
      // 暂停不是取消：历史里写「已暂停」，进度页与任务卡片据此给「继续」。
      return (
        status: paused ? RunStatus.paused : RunStatus.cancelled,
        error: null,
      );
    }
    final failed = outcome.failed;
    if (failed.isEmpty) {
      return (status: RunStatus.success, error: null);
    }
    // 有包压成了、也有包没压成 = 部分完成；一个都没成就是失败。
    final anyOk = outcome.items.any((item) => item.ok);
    return (
      status: anyOk ? RunStatus.partial : RunStatus.failed,
      error: AppErrorSummary(
        code: failed.first.errorCode ?? 'compress.itemFailed',
        message: '${failed.length} 个压缩包处理失败',
      ),
    );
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

/// 一次压缩运行的历史记录。
///
/// 进度页「历史」里的一条就是它；点开后的「任务详情」看到的一个个压缩包
/// （新增 / 修改 / 删除）是它逐条写进 run_items 的 [RunItem]。
///
/// 写库不阻塞压缩：明细排队串行写（压缩包动辄几百 MB，逐条 await 落库会把
/// 压缩节奏拖散），收尾时统一等待队列清空再落记录本身。
class _CompressRunJournal {
  _CompressRunJournal({required this.history, required this.task})
    : startedAt = DateTime.now();

  final RunHistoryWriter history;
  final Task task;
  final DateTime startedAt;
  final String runId =
      'run-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  late RunRecord _record;
  Future<void> _queue = Future<void>.value();
  int _planned = 0;
  int _ok = 0;
  int _failed = 0;
  int _deleted = 0;
  int _bytes = 0;

  /// 开跑：先落一条 running 记录，中途崩了也会在下次启动时被标成「已中断」。
  Future<void> begin(int planned) async {
    _planned = planned;
    _record = RunRecord(
      id: runId,
      taskId: task.id,
      status: RunStatus.running,
      phase: RunPhase.compress,
      startedAt: startedAt,
      plannedFiles: planned,
    );
    await history.save(_record);
  }

  /// 一行执行完：把这一行动过的包记成新增 / 修改 / 删除。
  ///
  /// [previous] 是这一行执行前的状态，用它判断包原本在不在（在 = 修改）。
  void record(CompressItemResult result, CompressRow? previous) {
    if (result.ok) {
      for (final archive in result.archives) {
        _add(
          name: archive.name,
          action: _existed(previous, archive.name)
              ? RunItemAction.modify
              : RunItemAction.add,
          status: RunItemStatus.ok,
          size: archive.size,
          modified: archive.modified,
        );
      }
      for (final name in result.deleted) {
        _add(
          name: name,
          action: RunItemAction.delete,
          status: RunItemStatus.ok,
          size: _sizeOf(previous, name),
        );
      }
      return;
    }
    // 失败：这一行**本次要重建**的包都记成失败，用户在历史里能看到哪个包没压成。
    // 只记要重建的：同一根下没变的那一半（比如高频变了、普通包没变）本次根本
    // 没碰，记成失败会把失败数算高。
    for (final artifact
        in previous?.rebuildArtifacts ?? const <CompressArtifactInfo>[]) {
      _add(
        name: artifact.name,
        action: _existed(previous, artifact.name)
            ? RunItemAction.modify
            : RunItemAction.add,
        status: RunItemStatus.failed,
        errorCode: result.errorCode,
      );
    }
  }

  /// 收尾：把状态、耗时与计数写回记录。
  Future<void> finish({
    required RunStatus status,
    AppErrorSummary? error,
  }) async {
    final handled = _ok + _failed;
    _record = _record.copyWith(
      status: status,
      phase: RunPhase.finalize,
      finishedAt: DateTime.now(),
      // 计划数只是预估（命名规则变化等会让实际包的个数不同），不能让分母
      // 小于分子，否则界面上会出现「4/3 个压缩包」。
      plannedFiles: _planned < handled ? handled : _planned,
      doneFiles: _ok,
      doneBytes: _bytes,
      deletedFiles: _deleted,
      error: error,
      clearError: error == null,
    );
    await _queue;
    await history.update(_record);
  }

  void _add({
    required String name,
    required RunItemAction action,
    required RunItemStatus status,
    int size = 0,
    DateTime? modified,
    String? errorCode,
  }) {
    switch (status) {
      case RunItemStatus.ok:
        _ok++;
        if (action == RunItemAction.delete) {
          _deleted++;
        } else {
          _bytes += size;
        }
      case RunItemStatus.failed:
        _failed++;
      case RunItemStatus.pending:
      case RunItemStatus.skipped:
        break;
    }
    final item = RunItem(
      relPath: name,
      action: action,
      status: status,
      size: size,
      modified: modified,
      errorCode: errorCode,
    );
    _queue = _queue.then(
      (_) => history.recordItem(runId, item),
      onError: (Object _) {},
    );
  }

  static bool _existed(CompressRow? row, String name) =>
      row?.archives.any((archive) => archive.name == name && archive.exists) ??
      false;

  static int _sizeOf(CompressRow? row, String name) {
    for (final archive in row?.archives ?? const <CompressRowArchive>[]) {
      if (archive.name == name) return archive.size;
    }
    return 0;
  }
}
