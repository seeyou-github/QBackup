import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/button_spinner.dart';
import '../../../core/widgets/file_tree.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../data/services/local_compress_run_service.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/compress_task_planner.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/reveal_folder.dart';
import '../../common/zip_password_gate.dart';
import '../../tasks/application/task_run_result.dart';
import '../application/compress_task_detail_controller.dart';

/// 压缩任务详情：先比对，再决定压什么。
///
/// 表格一行 = 一个一级子文件夹。行里能展开看到「只变动的文件」；
/// 状态与操作直接来自 [CompressRowStatus]/[CompressRowAction]，
/// 界面不重新判断任何东西。
class CompressTaskDetailPage extends ConsumerStatefulWidget {
  const CompressTaskDetailPage({
    super.key,
    required this.task,
    this.controller,
  });

  final Task task;

  /// 已加载好的控制器；测试注入用，正常进入页面时为 null（页面自己建）。
  final CompressTaskDetailController? controller;

  @override
  ConsumerState<CompressTaskDetailPage> createState() =>
      _CompressTaskDetailPageState();
}

class _CompressTaskDetailPageState
    extends ConsumerState<CompressTaskDetailPage> {
  CompressTaskDetailController? _controller;

  /// 只有页面自己建的控制器才由页面销毁；外部注入的归调用方管。
  bool _ownsController = false;
  final Set<String> _expanded = {};

  /// 变动文件树里收起的目录；路径带一级子文件夹前缀，不同行之间不会撞。
  final Set<String> _collapsedChanges = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  Future<void> _init() async {
    if (!mounted) return;
    // 进入详情页就清掉卡片执行按钮下方的结论文字：回到列表时不再挂着旧提示。
    ref.read(taskRunResultsProvider.notifier).clear(widget.task.id);
    final injected = widget.controller;
    if (injected != null) {
      injected.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _controller = injected);
      return;
    }
    final store = await ref.read(compressTaskSnapshotStoreProvider.future);
    final runService = await ref.read(localCompressRunServiceProvider.future);
    final globalExcludes = await ref.read(globalExcludesProvider.future);
    if (!mounted) return;
    final controller = CompressTaskDetailController(
      task: widget.task,
      snapshotStore: store,
      runService: runService,
      globalExcludes: globalExcludes,
      // 每次执行都要在进度页的历史里留一条（含「动了哪些压缩包」）。
      history: ref.read(runRepositoryProvider),
      scan: ref.read(compressScanProvider),
      batchHasher: ref.read(compressBatchHasherProvider),
    );
    controller.addListener(() {
      if (mounted) setState(() {});
    });
    setState(() {
      _controller = controller;
      _ownsController = true;
    });
    await controller.load();
  }

  @override
  void dispose() {
    if (_ownsController) _controller?.dispose();
    super.dispose();
  }

  Future<void> _openFolder(String path) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      await openFolder(path);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'compress.openFolderFailed',
        error,
        stack,
        {'path': path},
      );
      if (mounted) showAppAlert(context, l10n.compressOpenFailed);
    }
  }

  Future<void> _run({CompressRow? only}) async {
    final controller = _controller;
    if (controller == null) return;
    String? password;
    // 和卡片上的「执行」一样：只有这次真要重建加密产物才问口令。
    // 表格里只跑一行时，只看那一行的产物（别的行要不要加密与本次无关）。
    final needsPassword = only == null
        ? controller.plan?.needsZipPassword ?? false
        : only.needsZipPassword;
    if (needsPassword) {
      final grant = await requestZipPassword(context, widget.task);
      if (!grant.granted || !mounted) return;
      password = grant.password;
    }
    final l10n = AppLocalizations.of(context)!;
    final outcome = await controller.run(password: password, only: only);
    // 页面已经退掉就别再碰 ref 了（历史照样已经落库，进度页下次进会读到）。
    if (!mounted) return;
    // 历史记录是这次执行写进去的：不失效的话进度页还拿着旧列表。
    ref.invalidate(runHistoryProvider);
    ref.invalidate(latestRunProvider(widget.task.id));
    // 成功静默（状态已经直接落在表格里）；失败必须让人看见。
    if (outcome == null || outcome.ok) return;
    showAppAlert(context, _failureDetail(l10n, outcome));
  }

  /// 失败弹框正文：先说几个失败了，再逐条给出「哪个文件夹 / 哪个文件 / 为什么」。
  ///
  /// 只说「1 项处理失败」等于什么都没说——用户没法知道该关掉哪个程序。
  /// 失败项多时只列前几条，其余折算成一句，避免弹框变成一屏日志。
  String _failureDetail(AppLocalizations l10n, CompressTaskRunResult outcome) {
    final failed = outcome.failed;
    final lines = <String>[l10n.compressDetailFailed(failed.length)];
    for (final item in failed.take(_failedItemsShown)) {
      lines.add('');
      // 一行 = 一个一级子文件夹（或根目录散文件），名字就是用户看到的那个。
      lines.add(item.rootRelPath);
      final path = item.errorPath;
      if (path != null && path.isNotEmpty) {
        lines.add(l10n.compressFailFile(path));
      }
      final reason = item.errorMessage;
      lines.add(
        l10n.compressFailReason(
          (reason != null && reason.trim().isNotEmpty)
              ? reason.trim()
              : l10n.compressFailReasonUnknown,
        ),
      );
    }
    if (failed.length > _failedItemsShown) {
      lines.add('');
      lines.add(l10n.compressFailMore(failed.length - _failedItemsShown));
    }
    return lines.join('\n');
  }

  /// 弹框里最多逐条列几项失败（再多就该去看日志了）。
  static const _failedItemsShown = 3;

  /// 窄屏（手机）的紧凑布局：表格隐藏序号列，状态/操作列收窄。
  bool get _compact => MediaQuery.sizeOf(context).width < 720;

  /// 顶栏次要动作：始终只显示图标，含义由 tooltip 说明。
  Widget _topAction({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool loading = false,
  }) {
    return IconButton(
      key: key,
      tooltip: label,
      icon: loading ? const ButtonSpinner(size: 18) : Icon(icon, size: 20),
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = _controller;
    final plan = controller?.plan;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.task.name, overflow: TextOverflow.ellipsis),
        actions: [
          _topAction(
            key: const Key('compress-detail-open-source'),
            // 打开的源目录：用「打开的文件夹」表示原始位置。
            icon: Icons.folder_open_outlined,
            label: l10n.compressDetailOpenSource,
            onPressed: () => _openFolder(widget.task.local.path),
          ),
          _topAction(
            key: const Key('compress-detail-open-archive'),
            // 输出目录里放的是压缩包：用归档箱和源文件夹区分开。
            icon: Icons.archive_outlined,
            label: l10n.compressDetailOpenArchive,
            onPressed: () =>
                _openFolder(widget.task.compress?.outputPath ?? ''),
          ),
          _topAction(
            key: const Key('compress-detail-redetect'),
            icon: Icons.refresh,
            label: l10n.compressDetailRedetect,
            loading: controller == null || controller.loading,
            onPressed:
                controller == null || controller.loading || controller.running
                ? null
                : controller.load,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FilledButton(
              key: const Key('compress-detail-run'),
              onPressed:
                  controller == null ||
                      controller.loading ||
                      controller.running ||
                      plan == null ||
                      !plan.hasWork
                  ? null
                  : () => _run(),
              child: Text(
                controller?.running ?? false
                    ? l10n.compressDetailRunning
                    : l10n.compressDetailRun,
              ),
            ),
          ),
        ],
      ),
      body: _buildBody(l10n, controller),
    );
  }

  Widget _buildBody(
    AppLocalizations l10n,
    CompressTaskDetailController? controller,
  ) {
    // 不再显示整页加载动画：进页面就有表头，行随比对逐条追加；进度则用底部
    // 悬浮条实时显示，不占表格空间、也不会因为滚动被顶走。
    //
    // 摘要条一进页面就固定显示：第一行还没比完时按 0 摆着，每算完一个根再
    // 更新数字，不会等扫描完成才突然出现、把表格往下顶。
    if (controller == null) {
      return Column(
        children: [
          _SummaryBar(plan: null, firstRun: false),
          const Divider(height: 1),
        ],
      );
    }
    if (controller.errorCode != null && controller.plan == null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: l10n.loadFailed,
        body: controller.errorCode!,
        actionLabel: l10n.retry,
        onAction: controller.load,
      );
    }
    final plan = controller.plan;
    final empty = plan != null && plan.rows.isEmpty && !controller.loading;
    // 表格内容摊成一维条目：一级行 + 展开后的变动文件行，交给下面的
    // ListView.builder 逐行懒建（见 [_tableLines]）。
    final lines = _tableLines(controller);

    return Stack(
      children: [
        Positioned.fill(
          child: empty
              ? Column(
                  children: [
                    // 没有可压缩的文件夹：不再解释「首次压缩」，省得和空态打架。
                    _SummaryBar(plan: plan, firstRun: false),
                    const Divider(height: 1),
                    Expanded(
                      child: EmptyState(
                        icon: Icons.folder_off_outlined,
                        title: l10n.compressDetailEmptyTitle,
                        body: l10n.compressDetailEmptyBody,
                        actionLabel: l10n.compressDetailRedetect,
                        onAction: controller.load,
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    _SummaryBar(
                      plan: plan,
                      // 快照还没读回来时先不摆「首次压缩」：那是读完之后才知道的。
                      firstRun: plan != null && controller.firstRun,
                    ),
                    const Divider(height: 1),
                    _TableHeader(l10n: l10n, compact: _compact),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView.builder(
                        // 底部留出悬浮进度条的高度，最后一行不会被挡住。
                        padding: const EdgeInsets.only(bottom: 96),
                        // 行序来自控制器：还没比对完的根也在里面，先占位显示
                        // 「扫描中…」，等它自己的结果出来再就地替换这一行。
                        itemCount: lines.length,
                        itemBuilder: (context, index) =>
                            _buildLine(l10n, controller, lines, index),
                      ),
                    ),
                  ],
                ),
        ),
        if (controller.loading || controller.running)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _FloatingProgress(controller: controller, l10n: l10n),
          ),
      ],
    );
  }

  /// 还没比对完的那一行：只占位显示名字，操作列写「扫描中…」。
  ///
  /// 布局与 [_buildRow] 完全一致（同样的列宽、padding、分隔线），所以这一行
  /// 拿到结果时只是内容变了，不会跳高跳低、也不会把下面的行顶动。
  Widget _pendingRow(
    AppLocalizations l10n,
    String root,
    int index, {
    required bool scanning,
    required bool isFile,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = _compact;
    final statusWidth = compact ? 92.0 : 116.0;
    final actionWidth = compact ? 88.0 : 112.0;

    return KeyedSubtree(
      key: Key('compress-row-$root'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: compact ? 28 : 44,
              child: Row(
                children: [
                  // 散文件行的文件图标挪到文件名前面（紧贴名称）：序号列只留
                  // 序号，才能和文件夹行的序号对齐；文件行也就不摆箭头。
                  if (!isFile)
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: scheme.onSurfaceVariant.withAlpha(90),
                    ),
                  if (!compact) ...[
                    if (!isFile) const SizedBox(width: 2),
                    Text(
                      '${index + 1}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: _nameCell(
                theme,
                root,
                isFile: isFile,
                style: theme.textTheme.bodyMedium,
                iconColor: scheme.onSurfaceVariant.withAlpha(90),
              ),
            ),
            const Expanded(flex: 3, child: SizedBox.shrink()),
            SizedBox(width: statusWidth, child: const SizedBox.shrink()),
            SizedBox(
              width: actionWidth,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  // 只有正在扫的那一行写「扫描中…」，排在后面的写「待扫描」：
                  // 否则一整列「扫描中…」会让人以为同时在扫 6 个文件夹。
                  scanning
                      ? l10n.compressDetailRowScanning
                      : l10n.compressDetailRowPending,
                  key: Key(
                    scanning
                        ? 'compress-row-scanning-$root'
                        : 'compress-row-pending-$root',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 名称单元格：散文件在名字前紧贴一个文件图标，文件夹只有名字。
  ///
  /// 图标放在这里而不是序号列：序号列只剩序号，才能和文件夹行的序号对齐；
  /// 图标与文件名紧靠，序号↔图标之间就自然留出和文件夹行「序号↔名称」一样
  /// 的间隔。
  Widget _nameCell(
    ThemeData theme,
    String name, {
    required bool isFile,
    TextStyle? style,
    Color? iconColor,
  }) {
    final text = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!isFile) return text;
    return Row(
      children: [
        Icon(
          Icons.insert_drive_file_outlined,
          size: 16,
          color: iconColor ?? theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 4),
        Expanded(child: text),
      ],
    );
  }

  /// 表格内容摊成一维条目：一级行 + 展开区里的变动文件行。
  ///
  /// 以前展开是「在这一行里塞一个 Column」，3740 个变动文件会在同一帧里全部
  /// 建出来，界面直接卡住（用户看到的 ANR）；滚动条也因为「有一个条目高得
  /// 离谱」只能按估算高度定位，一拖就跳到底。摊平后每一行都是独立条目，
  /// ListView.builder 只建可见的那十几个，两个问题一起解决。
  List<_TableLine> _tableLines(CompressTaskDetailController controller) {
    final lines = <_TableLine>[];
    final order = controller.order;
    for (var index = 0; index < order.length; index++) {
      final root = order[index];
      final row = controller.rowOf(root);
      lines.add(_RowLine(index: index, root: root, row: row));
      if (row == null || !_hasExpandableContent(row)) continue;
      if (!_expanded.contains(root)) continue;

      lines.add(_ChangesHeaderLine(count: row.changes.length));
      // 空变动时表头已经写了「没有需要处理的变动」，别再加一行同样的字。
      if (row.changes.isNotEmpty) {
        final changes = _changeLinesFor(row);
        // 变动文件可能上万条：先给一页，剩下的点「加载更多」再放。
        // 与编辑页的树同一套手感（一页 100 行）。
        final revealed = _revealedChanges[root] ?? _changesPageSize;
        final shown = changes.length > revealed ? revealed : changes.length;
        for (var i = 0; i < shown; i++) {
          final line = changes[i];
          lines.add(
            _ChangeLine(
              node: line.node,
              depth: line.depth,
              // 只有真的到最后一行才留块底空白；后面还有「加载更多」时不留。
              last: i == shown - 1 && shown == changes.length,
            ),
          );
        }
        if (changes.length > shown) {
          lines.add(
            _MoreChangesLine(
              root: root,
              visible: shown,
              remaining: changes.length - shown,
            ),
          );
        }
      }
      if (row.status == CompressRowStatus.archiveMissing &&
          row.changes.isEmpty) {
        lines.add(const _NoteLine(_NoteKind.archiveMissing));
      }
    }
    return lines;
  }

  /// 变动文件树的摊平结果缓存。
  ///
  /// 一次执行里控制器会不停 notify（每个包、每 250ms 一次进度），3740 个文件
  /// 的树每次都重新摊平并不便宜。缓存按「行对象 + 折叠版本号」失效：行对象
  /// 一变（重新比对过）或用户折叠过，就重算。
  final Map<
    String,
    ({
      CompressRow row,
      int version,
      List<FileTreeLine<CompressFileChange>> lines,
    })
  >
  _changesCache = {};
  int _collapseVersion = 0;

  /// 每个一级文件夹的变动文件已经放出多少行（分页用）。
  ///
  /// 不记的话「加载更多」点完立刻被下一次 build 忘掉；收起再展开时清空，
  /// 回到第一页——和编辑页的树一致。
  final Map<String, int> _revealedChanges = {};

  /// 变动文件树一页放多少行。
  static const _changesPageSize = 100;

  List<FileTreeLine<CompressFileChange>> _changeLinesFor(CompressRow row) {
    final cached = _changesCache[row.rootRelPath];
    if (cached != null &&
        identical(cached.row, row) &&
        cached.version == _collapseVersion) {
      return cached.lines;
    }
    final lines = flattenFileTree(
      buildFileTree<CompressFileChange>({
        for (final change in row.changes) change.path: change,
      }),
      _collapsedChanges,
    );
    _changesCache[row.rootRelPath] = (
      row: row,
      version: _collapseVersion,
      lines: lines,
    );
    return lines;
  }

  /// 画一个条目。块的最后一行才带分隔线：展开区里几十上百个变动文件不该
  /// 每个都画一条。
  Widget _buildLine(
    AppLocalizations l10n,
    CompressTaskDetailController controller,
    List<_TableLine> lines,
    int index,
  ) {
    final line = lines[index];
    final endsBlock = index == lines.length - 1 || lines[index + 1] is _RowLine;
    final content = switch (line) {
      _RowLine() =>
        line.row == null
            ? _pendingRow(
                l10n,
                line.root,
                line.index,
                scanning: controller.scanningRoot == line.root,
                isFile: controller.isFileItem(line.root),
              )
            : _rowHeader(l10n, controller, line.row!, line.index),
      _ChangesHeaderLine() => _changesHeader(l10n, line.count),
      _ChangeLine() => _changeRow(l10n, line.node, line.depth, last: line.last),
      _MoreChangesLine() => _moreChangesRow(line),
      _NoteLine() => _noteLine(l10n, line.kind),
    };
    if (!endsBlock) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [content, const Divider(height: 1)],
    );
  }

  /// 一级行本身（不含展开区，展开区是它后面的独立条目）。
  Widget _rowHeader(
    AppLocalizations l10n,
    CompressTaskDetailController controller,
    CompressRow row,
    int index,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final compact = _compact;
    final statusWidth = compact ? 92.0 : 116.0;
    final actionWidth = compact ? 88.0 : 112.0;
    // 没有可看的内容就不让点：否则点开只有一句「没有需要处理的变动」，
    // 白白占一整行，还让人以为漏看了什么。
    final expandable = _hasExpandableContent(row);
    final expanded = expandable && _expanded.contains(row.rootRelPath);
    // 只有正在处理的那一行显示「进行中」，其余待办行保持原状态。
    final running =
        controller.running && controller.currentRoot == row.rootRelPath;

    return KeyedSubtree(
      key: Key('compress-row-${row.rootRelPath}'),
      child: InkWell(
        key: Key('compress-row-toggle-${row.rootRelPath}'),
        onTap: expandable
            ? () => setState(() {
                if (!_expanded.remove(row.rootRelPath)) {
                  _expanded.add(row.rootRelPath);
                }
                // 收起再展开从第一页开始，和编辑页的树一致。
                _revealedChanges.remove(row.rootRelPath);
              })
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: compact ? 28 : 44,
                child: Row(
                  children: [
                    // 散文件的图标在文件名前面（见 _nameCell）；序号列只给可
                    // 展开的文件夹摆箭头，不可展开的文件夹同样不摆（免得看
                    // 着像能点）。
                    if (!row.isFile && expandable)
                      Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    if (!compact) ...[
                      if (!row.isFile && expandable) const SizedBox(width: 2),
                      Text(
                        '${index + 1}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: _nameCell(
                  theme,
                  row.rootRelPath,
                  isFile: row.isFile,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    decoration: row.status == CompressRowStatus.folderDeleted
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
              Expanded(flex: 3, child: _archivesCell(theme, l10n, row)),
              SizedBox(
                width: statusWidth,
                child: _statusChip(theme, l10n, controller, row, running),
              ),
              SizedBox(
                width: actionWidth,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _actionButton(l10n, controller, row),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _archivesCell(
    ThemeData theme,
    AppLocalizations l10n,
    CompressRow row,
  ) {
    // 只列**真实存在**的包。规划里那些还没产出的包（新增/待压缩）写成
    // `Xxx.zip [0 B]` 会让人以为已经有包了，0 B 还像是个空包；这种行直接
    // 显示「无」，包名在「一级子文件夹」列已经能看出来。
    final present = [
      for (final archive in row.archives)
        if (archive.exists) archive,
    ];
    if (present.isEmpty) {
      return Text(
        l10n.compressArchiveNone,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final archive in present)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  // 散文件行的输出就是「它自己」：只报大小，别再重复一遍文件名。
                  row.isFile
                      ? formatBytes(archive.size)
                      : '${archive.name} [${formatBytes(archive.size)}]',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: archive.changed || !archive.exists
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              ),
              if (archive.hot)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.local_fire_department_outlined,
                    size: 12,
                    color: theme.colorScheme.tertiary,
                  ),
                ),
              if (archive.encrypted)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.lock_outline,
                    size: 12,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _statusChip(
    ThemeData theme,
    AppLocalizations l10n,
    CompressTaskDetailController controller,
    CompressRow row,
    bool running,
  ) {
    if (running) {
      return Row(
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 6),
          Text(l10n.compressDetailRunning, style: theme.textTheme.bodySmall),
        ],
      );
    }
    // 这一行上一轮执行失败了：明确标出来，别只靠一个关掉就消失的弹框。
    // 悬停能看到具体是哪个文件、什么原因；动作按钮还在，可以直接重试。
    final failure = controller.resultOf(row.rootRelPath);
    if (failure != null && !failure.ok) {
      final path = failure.errorPath;
      final reason = failure.errorMessage?.trim();
      final detail = [
        if (path != null && path.isNotEmpty) l10n.compressFailFile(path),
        l10n.compressFailReason(
          (reason != null && reason.isNotEmpty)
              ? reason
              : l10n.compressFailReasonUnknown,
        ),
      ].join('\n');
      return Tooltip(
        message: detail,
        child: Text(
          l10n.taskResultFailed,
          key: Key('compress-row-failed-${row.rootRelPath}'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }
    // 散文件行没有压缩包：同一套状态换个说法（副本 / 文件而不是压缩包 / 文件夹）。
    final isFile = row.isFile;
    final (label, color) = switch (row.status) {
      CompressRowStatus.unchanged => (
        l10n.compressStatusUnchanged,
        theme.colorScheme.onSurfaceVariant,
      ),
      CompressRowStatus.added => (
        l10n.compressStatusAdded,
        theme.colorScheme.error,
      ),
      CompressRowStatus.modified => (
        l10n.compressStatusModified,
        theme.colorScheme.error,
      ),
      CompressRowStatus.archiveMissing => (
        isFile
            ? l10n.compressStatusCopyMissing
            : l10n.compressStatusArchiveMissing,
        theme.colorScheme.error,
      ),
      CompressRowStatus.folderDeleted => (
        isFile
            ? l10n.compressStatusFileDeleted
            : l10n.compressStatusFolderDeleted,
        theme.colorScheme.error,
      ),
    };
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _actionButton(
    AppLocalizations l10n,
    CompressTaskDetailController controller,
    CompressRow row,
  ) {
    if (row.action == CompressRowAction.none) return const SizedBox.shrink();
    final label = switch (row.action) {
      CompressRowAction.compress => l10n.compressActionCompress,
      CompressRowAction.recompress => l10n.compressActionRecompress,
      // 散文件不压缩：动作是「复制」；源文件没了则是「删除副本」。
      CompressRowAction.copyFile => l10n.compressActionCopy,
      CompressRowAction.deleteArchive =>
        row.isFile
            ? l10n.compressActionDeleteCopy
            : l10n.compressActionDeleteArchive,
      CompressRowAction.none => '',
    };
    return TextButton(
      key: Key('compress-row-action-${row.rootRelPath}'),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: controller.running || controller.loading
          ? null
          : () => _run(only: row),
      child: Text(label),
    );
  }

  /// 展开区的第一行：「变动文件 N 个」。
  ///
  /// 展开区现在是独立条目（见 [_tableLines]），所以底色、左右缩进都摊到每
  /// 一行自己身上，看起来仍是一整块。
  Widget _changesHeader(AppLocalizations l10n, int count) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest.withAlpha(40),
      padding: const EdgeInsets.fromLTRB(56, 8, 16, 4),
      child: Text(
        count == 0
            ? l10n.compressDetailNoChanges
            : l10n.compressDetailChangedFiles(count),
        style: theme.textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// 「加载更多（还有 N 项）」：变动文件树按页放行。
  ///
  /// 一次摊出上万个变动文件既没人看得完，也会让展开后第一次滚动的距离长得
  /// 没边；点一次再放一页，手感和编辑页的树一致。
  Widget _moreChangesRow(_MoreChangesLine line) {
    final scheme = Theme.of(context).colorScheme;
    return FileTreeLoadMoreRow(
      key: Key('compress-change-more-${line.root}'),
      remaining: line.remaining,
      onPressed: () => setState(() {
        _revealedChanges[line.root] = line.visible + _changesPageSize;
      }),
      // 与展开区一致：左缩进 56，跟着那一块的底色走。
      indent: 56,
      background: scheme.surfaceContainerHighest.withAlpha(40),
    );
  }

  Widget _noteLine(AppLocalizations l10n, _NoteKind kind) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest.withAlpha(40),
      padding: const EdgeInsets.fromLTRB(56, 2, 16, 10),
      child: Text(
        switch (kind) {
          _NoteKind.noChanges => l10n.compressDetailNoChanges,
          _NoteKind.archiveMissing => l10n.compressDetailArchiveMissingHint,
        },
        style: theme.textTheme.bodySmall?.copyWith(
          color: kind == _NoteKind.archiveMissing
              ? scheme.error
              : scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _changeRow(
    AppLocalizations l10n,
    FileTreeNode<CompressFileChange> node,
    int depth, {
    required bool last,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final key = Key('compress-change-${node.path}');
    final row = !node.isFile
        ? FileTreeRow(
            key: key,
            name: node.name,
            depth: depth,
            isDirectory: true,
            collapsed: _collapsedChanges.contains(node.path),
            onTap: () => setState(() {
              if (!_collapsedChanges.remove(node.path)) {
                _collapsedChanges.add(node.path);
              }
              // 折叠状态变了，缓存的摊平结果作废。
              _collapseVersion++;
            }),
          )
        : _fileChangeRow(l10n, theme, key, node, depth);

    return Container(
      color: scheme.surfaceContainerHighest.withAlpha(40),
      // 块底留 10：最后一行与下面的分隔线之间不要贴死。
      padding: EdgeInsets.only(left: 56, right: 16, bottom: last ? 10 : 0),
      child: row,
    );
  }

  Widget _fileChangeRow(
    AppLocalizations l10n,
    ThemeData theme,
    Key key,
    FileTreeNode<CompressFileChange> node,
    int depth,
  ) {
    final scheme = theme.colorScheme;
    // 与差异页同款：新增绿 / 修改红 / 删除灰 + 删除线。
    final (icon, color, tag) = switch (node.data!.status) {
      CompressFileChangeStatus.added => (
        Icons.add_circle_outline,
        fileTreeAddedColor(theme),
        l10n.diffTagAdded,
      ),
      CompressFileChangeStatus.modified => (
        Icons.edit_outlined,
        scheme.error,
        l10n.diffTagModified,
      ),
      CompressFileChangeStatus.deleted => (
        Icons.remove_circle_outline,
        scheme.onSurfaceVariant,
        l10n.diffTagDeleted,
      ),
    };
    return FileTreeRow(
      key: key,
      name: node.name,
      depth: depth,
      isDirectory: false,
      icon: icon,
      color: color,
      tag: tag,
      strikethrough: node.data!.status == CompressFileChangeStatus.deleted,
    );
  }
}

/// 表格里的一维条目：一级行 / 展开区表头 / 变动文件行 / 说明行。
///
/// 展开区不再塞在「一级行」内部，而是紧跟其后的一批独立条目——这样
/// ListView.builder 才能逐行懒建，几千个变动文件也不会一次性建出来。
sealed class _TableLine {
  const _TableLine();
}

/// 一级行；[row] 为空表示这一行还没比对完（占位显示「扫描中…」）。
class _RowLine extends _TableLine {
  const _RowLine({required this.index, required this.root, this.row});

  final int index;
  final String root;
  final CompressRow? row;
}

/// 展开区表头：「变动文件 N 个」。
class _ChangesHeaderLine extends _TableLine {
  const _ChangesHeaderLine({required this.count});

  final int count;
}

/// 变动文件树的一行；[last] 为真表示它是这一块的最后一行（底部留白）。
class _ChangeLine extends _TableLine {
  const _ChangeLine({
    required this.node,
    required this.depth,
    required this.last,
  });

  final FileTreeNode<CompressFileChange> node;
  final int depth;
  final bool last;
}

/// 展开区里「加载更多」那一行。
class _MoreChangesLine extends _TableLine {
  const _MoreChangesLine({
    required this.root,
    required this.visible,
    required this.remaining,
  });

  final String root;
  final int visible;
  final int remaining;
}

/// 展开区里的一句说明（没有变动 / 压缩包不在保存文件夹里）。
class _NoteLine extends _TableLine {
  const _NoteLine(this.kind);

  final _NoteKind kind;
}

enum _NoteKind { noChanges, archiveMissing }

/// 这一行有没有可展开的内容。
///
/// 变动文件为空时展开只有一句「没有需要处理的变动」，不如不让点；
/// 但「压缩包被删」虽然没有文件变动，也需要展开看到那句说明。
/// 散文件行整行就是一个文件，没有更细的东西可看，永远不展开。
bool _hasExpandableContent(CompressRow row) =>
    !row.isFile &&
    (row.changes.isNotEmpty || row.status == CompressRowStatus.archiveMissing);

class _SummaryBar extends StatelessWidget {
  const _SummaryBar({required this.plan, required this.firstRun});

  /// 为空表示还没有任何一行比完：数字先按 0 显示，扫描完成后再更新。
  final CompressTaskPlan? plan;
  final bool firstRun;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final copyCount = plan?.copyCount ?? 0;
    // 散文件是「复制」不是「压缩」：单独报一句，别混进待压缩里。
    final summary = [
      l10n.compressDetailSummary(
        plan?.compressCount ?? 0,
        plan?.deleteCount ?? 0,
      ),
      if (copyCount > 0) l10n.compressDetailSyncCount(copyCount),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              summary,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: (plan?.hasWork ?? false)
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (firstRun)
            Flexible(
              child: Text(
                l10n.compressDetailFirstRun,
                textAlign: TextAlign.right,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.l10n, this.compact = false});

  final AppLocalizations l10n;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Container(
      color: theme.colorScheme.surfaceContainerHighest.withAlpha(60),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Row(
        children: [
          SizedBox(
            width: compact ? 28 : 44,
            child: Text(compact ? '' : l10n.compressColumnIndex, style: style),
          ),
          Expanded(flex: 3, child: Text(l10n.compressColumnRoot, style: style)),
          Expanded(
            flex: 3,
            child: Text(l10n.compressColumnArchive, style: style),
          ),
          SizedBox(
            width: compact ? 92 : 116,
            child: Text(l10n.compressColumnStatus, style: style),
          ),
          SizedBox(
            width: compact ? 88 : 112,
            child: Text(l10n.compressColumnAction, style: style),
          ),
        ],
      ),
    );
  }
}

/// 底部悬浮进度条：扫描源目录 / 逐根比对 / 压缩执行都走这里。
///
/// 每算完一个一级子文件夹控制器就 notify 一次，所以「x/y」和当前文件夹名是
/// 实时跳的；表格里那一行也是算完立刻出现，不用等整轮比对结束。
class _FloatingProgress extends StatelessWidget {
  const _FloatingProgress({required this.controller, required this.l10n});

  final CompressTaskDetailController controller;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final running = controller.running;
    // 不再有「整树扫描」阶段：逐根扫、逐根出结果，底部只报比对进度。
    final label = running
        ? [
            l10n.compressDetailRunning,
            if (controller.currentLabel.isNotEmpty) controller.currentLabel,
          ].join(' · ')
        : [
            l10n.compressDetailComparing(
              controller.loadingDone,
              controller.loadingTotal,
            ),
            // currentRoot 是「刚比完的那个」，不是「正在比的那个」，
            // 所以写「已完成 xxx」而不是把它当当前项。
            if ((controller.currentRoot ?? '').isNotEmpty)
              l10n.compressDetailCompared(controller.currentRoot!),
          ].join(' · ');
    final value = running ? controller.progress : controller.loadingProgress;
    final percent = value == null ? null : (value * 100).round();

    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      color: scheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  running ? Icons.archive_outlined : Icons.compare_arrows,
                  size: 16,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    key: const Key('compress-detail-progress-label'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (percent != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$percent%',
                    key: const Key('compress-detail-progress-percent'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(value: value, minHeight: 4),
            ),
          ],
        ),
      ),
    );
  }
}
