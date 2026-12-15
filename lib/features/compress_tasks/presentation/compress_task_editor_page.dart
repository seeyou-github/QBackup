import 'dart:async';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/button_spinner.dart';
import '../../../core/widgets/rule_list_section.dart';
import '../../../domain/models/compress_config.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../domain/planning/selection_tree.dart';
import '../../../domain/rules/rule_codec.dart';
import '../../../domain/scanning/local_scanner.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/path_picker.dart';
import '../application/compress_task_editor_controller.dart';

/// 在后台 isolate 扫描源目录：几万个文件的目录在主 isolate 上扫会假死。
///
/// 这里只画树，不需要文件大小与 mtime，所以走 [LocalScanner.scanTree]
/// （一次递归列举、不逐文件 stat）。4.3 万条目实测 5.3s → 0.7s。
Future<Map<String, FsEntry>> _scanInBackground(String root) =>
    Isolate.run(() => const LocalScanner().scanTree(root));

/// 新建 / 编辑压缩任务（只压缩，不同步）。
///
/// 与老「压缩设置」的区别：文件树没有勾选框，所有文件默认参与压缩，
/// 想排掉什么只能写排除规则；树的右侧是一级子文件夹的加密范围与高频星标。
class CompressTaskEditorPage extends ConsumerStatefulWidget {
  const CompressTaskEditorPage({
    super.key,
    this.initial,
    this.entries,
    this.globalExcludes,
  });

  final Task? initial;

  /// 已扫描的条目；测试注入，正常进入页面时自己扫。
  final Map<String, FsEntry>? entries;

  final ExcludeRuleSet? globalExcludes;

  @override
  ConsumerState<CompressTaskEditorPage> createState() =>
      _CompressTaskEditorPageState();
}

class _CompressTaskEditorPageState
    extends ConsumerState<CompressTaskEditorPage> {
  static const _pageSize = 100;

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _sourcePath;
  late final TextEditingController _outputPath;
  late final TextEditingController _passwordField;
  late final TextEditingController _passwordHintField;
  late final TextEditingController _hotSuffixField;
  late final TextEditingController _encryptedSuffixField;

  CompressTaskEditorController? _controller;
  final Set<String> _expanded = {};
  final Map<String, int> _revealed = {};
  late ChecksumPolicy _checksum;
  bool _scanning = false;
  bool _saving = false;
  String? _scanError;
  CompressConfig? _draft;

  /// 用户是否手改过「加密压缩包后缀」。
  ///
  /// 没手改过时它跟着密码提示实时变（提示 `123` → `_【123】`）；一旦手改就锁住，
  /// 再改提示也不覆盖——这条判断原来只在控制器里，但新建任务在选目录之前还没有
  /// 控制器，光靠控制器盖不住那段空窗期。
  bool _encryptedSuffixTouched = false;

  Task? get _initial => widget.initial;

  @override
  void initState() {
    super.initState();
    final initial = _initial;
    _name = TextEditingController(text: initial?.name ?? '');
    _description = TextEditingController(text: initial?.description ?? '');
    _sourcePath = TextEditingController(text: initial?.local.path ?? '');
    _outputPath = TextEditingController(
      text: initial?.compress?.outputPath ?? '',
    );
    _passwordField = TextEditingController();
    _passwordHintField = TextEditingController();
    _hotSuffixField = TextEditingController(
      text: initial?.compress?.highFreq.suffix ?? defaultHighFreqSuffix,
    );
    _encryptedSuffixField = TextEditingController(
      text:
          initial?.compress?.encryptedSuffix ??
          defaultEncryptedSuffixFor(initial?.compress?.password?.hint),
    );
    _draft = initial?.compress;
    _checksum = initial?.checksum ?? ChecksumPolicy.size;
    if (_sourcePath.text.trim().isNotEmpty) {
      _scanSource(_sourcePath.text.trim(), keepDraft: true);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _sourcePath.dispose();
    _outputPath.dispose();
    _passwordField.dispose();
    _passwordHintField.dispose();
    _hotSuffixField.dispose();
    _encryptedSuffixField.dispose();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _scanSource(String path, {bool keepDraft = false}) async {
    setState(() {
      _scanning = true;
      _scanError = null;
    });
    final watch = Stopwatch()..start();
    try {
      final entries = widget.entries ?? await _scanInBackground(path);
      final scanMs = watch.elapsedMilliseconds;
      // 全局排除规则只读引用：被它命中的节点在树上要置灰并标「排除」。
      final globalExcludes =
          widget.globalExcludes ??
          await ref.read(globalExcludesProvider.future);
      if (!mounted) return;
      final draft = keepDraft || _controller == null
          ? _draft
          : _controller!.build();
      final controller = CompressTaskEditorController(
        sourcePath: path,
        entries: entries,
        initial: draft,
        globalExcludes: globalExcludes,
        checksum: _checksum,
      );
      // 树的展开状态在页面里，星标/加密范围/排除规则的变化在控制器里；
      // 不订阅通知就会出现「点了星标但不显示高频」这种假死。
      controller.addListener(_rebuild);
      // 新建任务时控制器是从空 draft 建出来的，而密码/提示/后缀往往在选目录之前
      // 就已经填好了；不回灌的话，一次扫描会把它们全清空。
      if (draft == null) _replayInto(controller);
      _passwordField.text = controller.passwordText;
      _passwordHintField.text = controller.passwordHint;
      _hotSuffixField.text = controller.highFreqSuffix;
      _encryptedSuffixField.text = controller.encryptedSuffix;
      setState(() {
        _controller?.dispose();
        _controller = controller;
        _draft = draft;
        _expanded.clear();
        _revealed.clear();
        _scanning = false;
        _outputPath.text = controller.outputPath;
      });
      AppLogger.instance.info('ui', 'compressTask.scan', {
        'source': path,
        'entries': entries.length,
        'roots': controller.rootCount,
        // scanMs 是读目录结构的时间，ms - scanMs 是建树/建控制器的开销。
        'scanMs': scanMs,
        'ms': watch.elapsedMilliseconds,
      });
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'compressTask.scanFailed',
        error,
        stack,
        {'source': path},
      );
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _scanError = '$error';
      });
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// 把页面上已经填好的密码/提示/后缀回灌给刚建好的控制器。
  ///
  /// 只在「新建任务 + draft 为空」时调用：编辑任务时字段是由控制器填出来的，
  /// 反过来覆盖会把已经存下的密码哈希抹掉。
  void _replayInto(CompressTaskEditorController controller) {
    if (_passwordField.text.isNotEmpty) {
      controller.setPasswordText(_passwordField.text);
    }
    if (_passwordHintField.text.isNotEmpty) {
      controller.setPasswordHint(_passwordHintField.text);
    }
    if (_hotSuffixField.text.isNotEmpty) {
      controller.setHighFreqSuffix(_hotSuffixField.text);
    }
    if (_encryptedSuffixField.text.isNotEmpty) {
      controller.setEncryptedSuffix(_encryptedSuffixField.text);
    }
  }

  Future<void> _pickSource() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await ref
          .read(pathPickerProvider)
          .pickLocalDirectory(
            initial: _sourcePath.text.trim().isEmpty
                ? null
                : _sourcePath.text.trim(),
          );
      if (picked == null || !mounted) return;
      setState(() {
        // 换源目录后旧配置里的根都不再适用，只保留密码与排除规则。
        // 勾选清单同理要清空：旧的一级子项在新目录里可能根本不存在；
        // 「仅压缩选中的文件夹」这个开关状态是用户意图，留着。
        _draft = _draft == null
            ? null
            : CompressConfig(
                outputPath: _draft!.outputPath,
                roots: const [],
                highFreq: _draft!.highFreq,
                normalSuffix: _draft!.normalSuffix,
                encryptedSuffix: _draft!.encryptedSuffix,
                level: _draft!.level,
                password: _draft!.password,
                exclude: _draft!.exclude,
                directStore: _draft!.directStore,
                onlySelected: _draft!.onlySelected,
              );
        _sourcePath.text = picked;
      });
      await _scanSource(picked);
    } on PathPickerUnavailable {
      if (mounted) _notify(l10n.pathPickerUnavailable);
    }
  }

  Future<void> _pickOutput() async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await ref
          .read(pathPickerProvider)
          .pickLocalDirectory(
            initial: _outputPath.text.trim().isEmpty
                ? null
                : _outputPath.text.trim(),
          );
      if (picked == null || !mounted) return;
      setState(() {
        _outputPath.text = picked;
        _controller?.setOutputPath(picked);
      });
    } on PathPickerUnavailable {
      if (mounted) _notify(l10n.pathPickerUnavailable);
    }
  }

  /// 校验/前置条件类提示走对话框，默认按「提示」样式，失败传 [AppAlertKind.error]。
  void _notify(String message, {AppAlertKind kind = AppAlertKind.warning}) {
    showAppAlert(context, message, kind: kind);
  }

  String _errorText(AppLocalizations l10n, List<String> errors) {
    for (final code in errors) {
      final text = switch (code) {
        'compress.outputPath.empty' => l10n.compressOutputRequired,
        'compress.roots.empty' => l10n.compressRootsRequired,
        'compress.selection.empty' => l10n.compressSelectionRequired,
        'compress.selection.excluded' => l10n.compressSelectionExcluded,
        'compress.password.missing' => l10n.compressPasswordMissing,
        'compress.password.invalidHash' => l10n.compressPasswordInvalidHash,
        'task.local.empty' => l10n.localPathRequired,
        'task.compress.outputOverlapsLocal' => l10n.compressOutputOverlaps,
        _ => null,
      };
      if (text != null) return text;
    }
    return errors.first;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final controller = _controller;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_sourcePath.text.trim().isEmpty) {
      _notify(l10n.localPathRequired);
      return;
    }
    if (controller == null) {
      _notify(l10n.compressChooseSourceFirst);
      return;
    }
    controller.setOutputPath(_outputPath.text.trim());
    final errors = controller.validate();
    if (errors.isNotEmpty) {
      AppLogger.instance.warn('ui', 'compressTask.saveInvalid', {
        'errors': errors.join('; '),
      });
      _notify(_errorText(l10n, errors));
      return;
    }

    final config = controller.build();
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final task = Task(
        id: _initial?.id ?? '',
        name: _name.text.trim(),
        description: _description.text.trim(),
        direction: SyncDirection.localToRemoteCopy,
        mode: TransferMode.compress,
        checksum: controller.checksum,
        local: LocalRoot.path(_sourcePath.text.trim()),
        compress: config,
        // 压缩任务没有远端目标；这里只把产物目录记在 remote 里保持模型完整，
        // 运行链路完全走 CompressConfig.outputPath。
        remote: LocalTarget(path: config.outputPath),
        deleteGuardEnabled: _initial?.deleteGuardEnabled ?? true,
        maxDelete: _initial?.maxDelete ?? 500,
        modifyWindow: _initial?.modifyWindow ?? const Duration(seconds: 1),
        createdAt: _initial?.createdAt ?? now,
        updatedAt: now,
      );
      final service = ref.read(taskServiceProvider);
      if (_initial == null) {
        await service.create(task);
      } else {
        await service.update(task);
      }
      // 列表是从 tasksProvider 过滤出来的派生 provider：只失效派生的话，
      // 上游缓存还在，新建的任务要到重启才出现。
      ref.invalidate(tasksProvider);
      if (mounted) context.pop();
    } on AppError catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'compressTask.saveFailed',
        error,
        stack,
        {'code': error.code ?? '', 'name': _name.text},
      );
      if (mounted) {
        _notify(l10n.saveFailed(error.code ?? ''), kind: AppAlertKind.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = _controller;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _initial == null ? l10n.newCompressTask : l10n.editCompressTask,
        ),
        actions: [
          TextButton(
            key: const Key('compress-task-save'),
            onPressed: _saving ? null : _save,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_saving) ...[
                  const ButtonSpinner(size: 14),
                  const SizedBox(width: 6),
                ],
                Text(l10n.save),
              ],
            ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              key: const Key('compress-task-name'),
              controller: _name,
              decoration: InputDecoration(labelText: l10n.nameLabel),
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return l10n.nameRequired;
                if (text.runes.length > 40) return l10n.nameTooLong;
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('compress-task-description'),
              controller: _description,
              decoration: InputDecoration(labelText: l10n.descriptionLabel),
              maxLines: 2,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<ChecksumPolicy>(
              key: const Key('compress-task-checksum'),
              initialValue: _checksum,
              decoration: InputDecoration(labelText: l10n.checksumLabel),
              items: [
                for (final policy in _checksumOptions)
                  DropdownMenuItem(
                    value: policy,
                    child: Text(_checksumLabel(l10n, policy)),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _checksum = value);
                controller?.setChecksum(value);
              },
            ),
            if (_checksum == ChecksumPolicy.size)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.checksumSizeHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('compress-task-source'),
              controller: _sourcePath,
              readOnly: true,
              onTap: _pickSource,
              decoration: InputDecoration(
                labelText: l10n.compressSourceFolderLabel,
                suffixIcon: const Icon(Icons.folder_open),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('compress-task-output'),
              controller: _outputPath,
              readOnly: true,
              onTap: _pickOutput,
              decoration: InputDecoration(
                labelText: l10n.compressArchiveFolderLabel,
                suffixIcon: const Icon(Icons.folder_open),
              ),
            ),
            const SizedBox(height: 20),
            // 「仅压缩选中的文件夹」必须在「选择压缩内容」上方：它决定树上的
            // 一级行要不要带勾选框。
            SwitchListTile(
              key: const Key('compress-task-only-selected'),
              contentPadding: EdgeInsets.zero,
              value: controller?.onlySelected ?? false,
              onChanged: controller?.setOnlySelected,
              title: Text(l10n.compressOnlySelectedTitle),
              subtitle: Text(l10n.compressOnlySelectedHint),
            ),
            _treeHeader(l10n, controller),
            if (_scanning)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_scanError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  _scanError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              )
            else if (controller == null ||
                (controller.roots.isEmpty &&
                    (!controller.onlySelected ||
                        controller.selectionItems.isEmpty)))
              _emptySourceHint(l10n)
            else ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  // 勾选模式换了口径：不再「默认全压」，而是「勾了才压」。
                  controller.onlySelected
                      ? l10n.compressOnlySelectedListHint
                      : l10n.compressSelectContentHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              for (final row in _visibleRows(controller))
                _buildRow(context, l10n, controller, row),
            ],
            const SizedBox(height: 24),
            _passwordSection(l10n, controller),
            const SizedBox(height: 20),
            _excludeSection(l10n, controller),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  static const _checksumOptions = [
    ChecksumPolicy.size,
    ChecksumPolicy.md5,
    ChecksumPolicy.sha1,
    ChecksumPolicy.sha256,
  ];

  static String _checksumLabel(AppLocalizations l10n, ChecksumPolicy policy) =>
      switch (policy) {
        ChecksumPolicy.md5 => l10n.checksumMd5,
        ChecksumPolicy.sha1 => l10n.checksumSha1,
        ChecksumPolicy.sha256 => l10n.checksumSha256,
        ChecksumPolicy.size => l10n.checksumSize,
      };

  /// 标题行：左侧「选择压缩内容」，右侧折叠按钮（不再有全选）。
  Widget _treeHeader(
    AppLocalizations l10n,
    CompressTaskEditorController? controller,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.compressSelectContent,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        TextButton(
          key: const Key('compress-task-collapse'),
          onPressed: controller == null
              ? null
              : () => setState(() {
                  if (_expanded.isEmpty) {
                    for (final root in controller.roots) {
                      _expandAll(root);
                    }
                  } else {
                    _expanded.clear();
                    _revealed.clear();
                  }
                }),
          child: Text(l10n.compressCollapseAll),
        ),
      ],
    );
  }

  void _expandAll(SelectionNode node) {
    for (final child in node.children.values) {
      if (!child.isDirectory) continue;
      _expanded.add(child.relPath);
      _expandAll(child);
    }
  }

  /// 当前可见的树行：只把「已展开且已加载」的节点摊平，未展开的分支不产生行。
  ///
  /// 勾选模式改以「一级子项清单」为准：树只为有文件的目录建节点，空文件夹在
  /// 树里不存在，若仍按树遍历，空目录连一行都画不出来，也就勾不上。清单里
  /// 有、树里也有的目录仍按树渲染（可以展开子层、设加密与高频）；只有清单里
  /// 才有的（空目录）用同一个节点行渲染，保持勾选框与加密下拉一致。
  ///
  /// 根目录散文件挂在末尾，按一级行处理：它们不参与压缩，但可以被勾选后复制
  /// 过去，所以必须出现在同一张清单里。
  List<_TreeRow> _visibleRows(CompressTaskEditorController controller) {
    final rows = <_TreeRow>[];
    if (!controller.onlySelected) {
      for (final root in controller.roots) {
        _flatten(root, 0, true, rows);
      }
      // 根目录下的非文件夹条目也要摆出来：它们不压缩、执行时原样复制到
      // 保存文件夹，但用户需要在这里看到并排除它们——只列文件夹会让人
      // 以为这些文件被漏掉了。
      for (final item in controller.selectionItems) {
        if (!item.isDirectory) rows.add(_LooseFileRow(node: item));
      }
      return rows;
    }
    final byPath = {for (final root in controller.roots) root.relPath: root};
    for (final item in controller.selectionItems) {
      if (!item.isDirectory) continue;
      final node =
          byPath[item.relPath] ??
          SelectionNode(
            relPath: item.relPath,
            name: item.name,
            isDirectory: true,
            excludedReason: item.excludedReason,
          );
      _flatten(node, 0, true, rows);
    }
    for (final item in controller.selectionItems) {
      if (!item.isDirectory) rows.add(_LooseFileRow(node: item));
    }
    return rows;
  }

  void _flatten(
    SelectionNode node,
    int depth,
    bool isRoot,
    List<_TreeRow> out,
  ) {
    out.add(_NodeRow(node: node, depth: depth, isRoot: isRoot));
    if (!_expanded.contains(node.relPath)) return;
    final children = node.sortedChildren;
    if (children.isEmpty) return;
    final revealed = _revealed[node.relPath] ?? _pageSize;
    final count = children.length > revealed ? revealed : children.length;
    for (var i = 0; i < count; i++) {
      _flatten(children[i], depth + 1, false, out);
    }
    if (children.length > count) {
      out.add(
        _MoreRow(
          parentPath: node.relPath,
          depth: depth,
          remaining: children.length - count,
          visible: count,
        ),
      );
    }
  }

  Widget _buildMoreRow(AppLocalizations l10n, _MoreRow row) {
    return Padding(
      padding: EdgeInsets.only(left: row.depth * 16.0 + 40),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.expand_more, size: 18),
          label: Text(l10n.compressLoadMore(row.remaining)),
          onPressed: () => setState(() {
            _revealed[row.parentPath] = row.visible + _pageSize;
          }),
        ),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    AppLocalizations l10n,
    CompressTaskEditorController controller,
    _TreeRow row,
  ) => switch (row) {
    _MoreRow() => _buildMoreRow(l10n, row),
    _LooseFileRow() => _withExcludeMenu(
      controller,
      row.node,
      _buildLooseFileRow(context, l10n, controller, row),
    ),
    _NodeRow() => _withExcludeMenu(
      controller,
      row.node,
      _buildNodeRow(context, l10n, controller, row),
    ),
  };

  /// 给树行挂上「排除这条」的上下文菜单。
  ///
  /// 桌面端右键、移动端长按，都由 [ContextMenuRegion] 统一成一次菜单调用
  /// （桌面弹浮层、移动端弹底部面板）。已经加进对应规则集的项置灰，
  /// 免得同一份列表里出现两条一模一样的规则。
  Widget _withExcludeMenu(
    CompressTaskEditorController controller,
    SelectionNode node,
    Widget child,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final dirs = node.isDirectory;
    // 规则写「最小范围」：从任务源目录算起的相对路径，形如 `A/B/C`（文件夹）
    // 或 `A/B/c.txt`（文件），最后一段是文件夹全名 / 文件名+扩展名。
    //
    // 只写名字的话，引擎按 basename 匹配，其它层级里的同名项会一起被排掉；
    // 带上路径后引擎按整条相对路径精确匹配，只排这一个。一级项的相对路径
    // 就是名字本身，没有更小的范围可写。
    final rule = ExcludeRuleCodec.ruleForPath(node.relPath);
    bool hasRule(List<String> rules) => rules.any(
      (candidate) => ExcludeRuleCodec.ruleTargetsPath(candidate, node.relPath),
    );
    final inTask = hasRule(
      dirs ? controller.exclude.dirs : controller.exclude.files,
    );
    final global = ref.watch(globalExcludesProvider).asData?.value;
    final inGlobal =
        global != null && hasRule(dirs ? global.dirs : global.files);

    return ContextMenuRegion(
      behavior: HitTestBehavior.translucent,
      actions: [
        MenuAction(
          value: 'task',
          label: dirs
              ? l10n.compressExcludeFolderTask
              : l10n.compressExcludeFileTask,
          icon: dirs ? Icons.folder_off_outlined : Icons.file_present,
          enabled: !inTask,
        ),
        MenuAction(
          value: 'global',
          label: dirs
              ? l10n.compressExcludeFolderGlobal
              : l10n.compressExcludeFileGlobal,
          icon: Icons.public_off,
          enabled: !inGlobal,
        ),
      ],
      onSelected: (value) {
        if (value == 'task') {
          controller.addExcludeRule(dirs: dirs, rule: rule);
          return;
        }
        unawaited(_addGlobalExclude(controller, rule: rule, dirs: dirs));
      },
      child: child,
    );
  }

  /// 写一条全局排除规则：先落盘再让树生效，保存失败就保持原样。
  ///
  /// 全局规则影响所有任务，不能用「只改内存」糊过去——用户点了就得真的存下来。
  Future<void> _addGlobalExclude(
    CompressTaskEditorController controller, {
    required String rule,
    required bool dirs,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final ExcludeRuleSet current;
    try {
      current =
          ref.read(globalExcludesProvider).asData?.value ??
          await ref.read(globalExcludesProvider.future);
    } on Object {
      if (mounted) showAppAlert(context, l10n.saveFailed('excludes.load'));
      return;
    }
    final siblings = dirs ? current.dirs : current.files;
    if (siblings.any(
      (candidate) => ExcludeRuleCodec.ruleTargetsPath(candidate, rule),
    )) {
      return;
    }
    final next = dirs
        ? ExcludeRuleSet(dirs: [...current.dirs, rule], files: current.files)
        : ExcludeRuleSet(dirs: current.dirs, files: [...current.files, rule]);
    try {
      await ref.read(excludeRepositoryProvider).replaceAll(next);
    } on AppError catch (error) {
      AppLogger.instance.exception(
        'ui',
        'compressTask.globalExclude.failed',
        error,
        StackTrace.current,
        {'rule': rule, 'dirs': dirs},
      );
      if (mounted) showAppAlert(context, l10n.saveFailed(error.code ?? ''));
      return;
    }
    if (!mounted) return;
    ref.invalidate(globalExcludesProvider);
    controller.applyGlobalExcludes(next);
    AppLogger.instance.info('ui', 'compressTask.globalExclude', {
      'rule': rule,
      'dirs': dirs,
    });
  }

  /// 根目录下的非文件夹条目行：图标、名字、排除标签，勾选模式下再加勾选框。
  ///
  /// 两种模式都要显示：普通模式里它们不压缩、原样复制到保存文件夹，勾选模式
  /// 里则按勾选决定复不复制。散文件不压缩，所以既没有加密下拉也没有高频
  /// 星标——那两个都只对「打成一个包」的文件夹才有意义。
  Widget _buildLooseFileRow(
    BuildContext context,
    AppLocalizations l10n,
    CompressTaskEditorController controller,
    _LooseFileRow row,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final node = row.node;
    final excluded = !node.selectable;
    final dim = theme.disabledColor;

    return Container(
      key: Key('compress-node-${node.relPath}'),
      margin: const EdgeInsets.symmetric(vertical: 1),
      decoration: excluded
          ? BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(6),
              color: scheme.surfaceContainerHighest.withAlpha(40),
            )
          : null,
      child: Row(
        children: [
          const SizedBox(width: 40),
          Icon(
            Icons.description,
            size: 18,
            color: excluded ? dim : scheme.primary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              node.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: excluded ? dim : null),
            ),
          ),
          if (excluded)
            _Tag(label: l10n.compressExcludedTag, color: scheme.outline),
          // 勾选框只在「仅压缩选中的文件夹」模式下有意义：普通模式里这些
          // 文件总是会被复制过去，不需要单独挑；这里只负责让用户看到它们。
          if (controller.onlySelected)
            Checkbox(
              key: Key('compress-pick-check-${node.relPath}'),
              value: controller.isItemSelected(node.relPath),
              onChanged: excluded
                  ? null
                  : (_) => controller.toggleItem(node.relPath),
            ),
        ],
      ),
    );
  }

  Widget _buildNodeRow(
    BuildContext context,
    AppLocalizations l10n,
    CompressTaskEditorController controller,
    _NodeRow nodeRow,
  ) {
    final node = nodeRow.node;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final excluded = !node.selectable;
    final expanded = _expanded.contains(node.relPath);
    final hasChildren = node.children.isNotEmpty;
    final dim = theme.disabledColor;
    // 勾选模式只在一级行上给勾选框：白名单只认一级，子层的「选/不选」
    // 由所属的一级文件夹整体决定，给子层也放一个会让人以为能单独挑。
    final pickable = controller.onlySelected && nodeRow.isRoot;

    return Container(
      key: Key('compress-node-${node.relPath}'),
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: EdgeInsets.only(left: nodeRow.depth * 16.0),
      decoration: excluded
          ? BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(6),
              color: scheme.surfaceContainerHighest.withAlpha(40),
            )
          : null,
      child: Row(
        children: [
          if (hasChildren)
            IconButton(
              key: Key('compress-expand-${node.relPath}'),
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              icon: Icon(expanded ? Icons.expand_more : Icons.chevron_right),
              onPressed: () => setState(() {
                if (!_expanded.remove(node.relPath)) {
                  _expanded.add(node.relPath);
                }
                _revealed.remove(node.relPath);
              }),
            )
          else
            const SizedBox(width: 40),
          Icon(
            node.isDirectory ? Icons.folder : Icons.description,
            size: 18,
            color: excluded ? dim : scheme.primary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              node.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: excluded ? dim : null),
            ),
          ),
          if (nodeRow.isRoot && controller.rootHasHighFrequency(node.relPath))
            _Tag(label: l10n.compressHotTag, color: Colors.green.shade600),
          if (excluded)
            _Tag(label: l10n.compressExcludedTag, color: scheme.outline),
          if (nodeRow.isRoot)
            DropdownButton<ZipEncryptScope>(
              key: Key('compress-scope-${node.relPath}'),
              value: controller.scopeOf(node.relPath),
              underline: const SizedBox.shrink(),
              style: theme.textTheme.bodySmall,
              items: [
                for (final scope in ZipEncryptScope.values)
                  DropdownMenuItem(
                    value: scope,
                    child: Text(_scopeLabel(l10n, scope)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) controller.setScope(node.relPath, value);
              },
            )
          else
            IconButton(
              key: Key('compress-star-${node.relPath}'),
              visualDensity: VisualDensity.compact,
              tooltip: l10n.compressHotTag,
              icon: Icon(
                controller.isHighFrequency(node.relPath)
                    ? Icons.star
                    : Icons.star_border,
                size: 18,
                color: controller.isHighFrequency(node.relPath)
                    ? Colors.amber
                    : null,
              ),
              onPressed: () => controller.toggleHighFrequency(node.relPath),
            ),
          if (pickable)
            Checkbox(
              key: Key('compress-pick-check-${node.relPath}'),
              value: controller.isItemSelected(node.relPath),
              onChanged: excluded
                  ? null
                  : (_) => controller.toggleItem(node.relPath),
            ),
        ],
      ),
    );
  }

  /// 源目录里没有可压缩内容时的空态。
  Widget _emptySourceHint(AppLocalizations l10n) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.compressTaskNoRootsTitle,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            l10n.compressTaskNoRootsBody,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _passwordSection(
    AppLocalizations l10n,
    CompressTaskEditorController? controller,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.lock_outline,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Text(l10n.compressPasswordTitle, style: theme.textTheme.titleSmall),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('compress-task-password'),
          controller: _passwordField,
          style: controller?.passwordAsHash ?? false
              ? const TextStyle(fontFamily: 'monospace', fontSize: 12)
              : null,
          decoration: InputDecoration(
            labelText: l10n.compressPasswordField,
            helperText: controller?.passwordAsHash ?? false
                ? l10n.compressPasswordHashHint
                : l10n.compressPasswordPlainHint,
            helperMaxLines: 2,
          ),
          onChanged: (value) => controller?.setPasswordText(value),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('compress-task-password-hint'),
          controller: _passwordHintField,
          decoration: InputDecoration(
            labelText: l10n.compressPasswordHintLabel,
          ),
          onChanged: (value) {
            controller?.setPasswordHint(value);
            // 后缀实时跟着提示走；控制器还没建好（新建任务还没选目录、扫描中）
            // 时按同一套规则自己算，否则这一格会一直停在 _【加密】。
            // 用户手改过后缀就不再覆盖。
            if (_encryptedSuffixTouched) return;
            _encryptedSuffixField.text =
                controller?.encryptedSuffix ?? defaultEncryptedSuffixFor(value);
          },
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('compress-task-hot-suffix'),
          controller: _hotSuffixField,
          decoration: InputDecoration(
            labelText: l10n.compressHotSuffixLabel,
            hintText: l10n.compressHotSuffixHint(defaultHighFreqSuffix),
          ),
          onChanged: (value) => controller?.setHighFreqSuffix(value),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('compress-task-encrypted-suffix'),
          controller: _encryptedSuffixField,
          decoration: InputDecoration(
            labelText: l10n.compressEncryptedSuffixLabel,
            hintText: l10n.compressEncryptedSuffixHint(defaultEncryptedSuffix),
          ),
          onChanged: (value) {
            _encryptedSuffixTouched = true;
            controller?.setEncryptedSuffix(value);
          },
        ),
      ],
    );
  }

  Widget _excludeSection(
    AppLocalizations l10n,
    CompressTaskEditorController? controller,
  ) {
    final exclude = controller?.exclude ?? const ExcludeRuleSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.compressTaskExcludes,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 10),
        RuleListSection(
          title: l10n.excludesDirsTitle,
          icon: Icons.folder_off_outlined,
          rules: exclude.dirs,
          scope: 'compress-dirs',
          onAdd: () => _addRule(controller, dirs: true),
          onEdit: (index) => _editRule(
            controller,
            dirs: true,
            index: index,
            current: exclude.dirs[index],
          ),
        ),
        const SizedBox(height: 14),
        RuleListSection(
          title: l10n.excludesFilesTitle,
          icon: Icons.insert_drive_file_outlined,
          rules: exclude.files,
          scope: 'compress-files',
          onAdd: () => _addRule(controller, dirs: false),
          onEdit: (index) => _editRule(
            controller,
            dirs: false,
            index: index,
            current: exclude.files[index],
          ),
        ),
      ],
    );
  }

  Future<void> _addRule(
    CompressTaskEditorController? controller, {
    required bool dirs,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final result = await showDialog<RuleEdit>(
      context: context,
      builder: (_) => RuleEditDialog(
        title: dirs ? l10n.excludesDirsTitle : l10n.excludesFilesTitle,
      ),
    );
    final rule = result?.rule;
    if (rule == null || controller == null) return;
    controller.addExcludeRule(dirs: dirs, rule: rule);
  }

  Future<void> _editRule(
    CompressTaskEditorController? controller, {
    required bool dirs,
    required int index,
    required String current,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final result = await showDialog<RuleEdit>(
      context: context,
      builder: (_) => RuleEditDialog(
        title: dirs ? l10n.excludesDirsTitle : l10n.excludesFilesTitle,
        initial: current,
        allowDelete: true,
      ),
    );
    if (result == null || controller == null) return;
    controller.updateExcludeRule(
      dirs: dirs,
      index: index,
      rule: result.rule ?? '',
    );
  }

  static String _scopeLabel(AppLocalizations l10n, ZipEncryptScope scope) =>
      switch (scope) {
        ZipEncryptScope.none => l10n.compressScopeNone,
        ZipEncryptScope.highFreq => l10n.compressScopeHighFreq,
        ZipEncryptScope.normal => l10n.compressScopeNormal,
        ZipEncryptScope.all => l10n.compressScopeAll,
      };
}

sealed class _TreeRow {
  const _TreeRow(this.depth);

  final int depth;
}

class _NodeRow extends _TreeRow {
  const _NodeRow({required this.node, required int depth, required this.isRoot})
    : super(depth);

  final SelectionNode node;
  final bool isRoot;
}

class _MoreRow extends _TreeRow {
  const _MoreRow({
    required this.parentPath,
    required int depth,
    required this.remaining,
    required this.visible,
  }) : super(depth);

  final String parentPath;
  final int remaining;
  final int visible;
}

/// 勾选模式下挂在树末尾的根目录散文件：一级行，但不是压缩单元。
class _LooseFileRow extends _TreeRow {
  const _LooseFileRow({required this.node}) : super(0);

  final SelectionNode node;
}

/// 树里的小标签：高频 / 排除。
class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color.withAlpha(120)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}
