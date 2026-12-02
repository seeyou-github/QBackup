import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import '../../../core/logging/app_logger.dart';
import '../../../domain/models/compress_config.dart';
import '../../../domain/models/fs_entry.dart';
import '../../../domain/planning/selection_tree.dart';
import '../../../domain/rules/rule_codec.dart';
import '../../../domain/scanning/local_scanner.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/path_picker.dart';
import '../application/compress_settings_controller.dart';
import 'password_setup_dialog.dart';

/// 进入压缩设置页所需的参数。
class CompressSettingsArgs {
  const CompressSettingsArgs({
    required this.localPath,
    this.initial,
    this.entries,
    this.globalExcludes,
    this.picker = const SystemPathPicker(),
  });

  final String localPath;
  final CompressConfig? initial;

  /// 已扫描的条目；为空时页面自行扫描（测试可直接注入）。
  final Map<String, FsEntry>? entries;

  final ExcludeRuleSet? globalExcludes;

  /// 路径选择器；测试注入假实现，避免拉起系统对话框。
  final PathPicker picker;
}

/// 在后台 isolate 里扫描本地目录。
///
/// 目录一大（几万个文件、层级又深），扫描就会把主 isolate 占满，
/// Windows 直接给窗口打上「未响应」。扫描是纯 CPU + IO、结果又是普通对象，
/// 丢到独立 isolate 里最省事。
Future<Map<String, FsEntry>> _scanInBackground(String root) =>
    Isolate.run(() async {
      final result = await const LocalScanner().scan(root);
      return result.entries;
    });

/// 压缩设置页（设计文档 §9.5）。
class CompressSettingsPage extends StatefulWidget {
  const CompressSettingsPage({super.key, required this.args});

  final CompressSettingsArgs args;

  @override
  State<CompressSettingsPage> createState() => _CompressSettingsPageState();
}

class _CompressSettingsPageState extends State<CompressSettingsPage> {
  /// 一级目录子项不超过这个数才默认展开。
  static const _autoExpandLimit = 25;

  /// 展开一个目录时先渲染这么多子项，剩下的点「加载更多」再建。
  static const _pageSize = 100;

  CompressSettingsController? _controller;
  final Set<String> _expanded = {};

  /// 每个已展开目录当前渲染了多少个子项（按需加载，避免一次建几万个控件）。
  final Map<String, int> _revealed = {};
  final TextEditingController _outputPath = TextEditingController();
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _controller?.dispose();
    _outputPath.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    final args = widget.args;
    var entries = args.entries;
    if (entries == null) {
      try {
        entries = await _scanInBackground(args.localPath);
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = '$error';
        });
        return;
      }
    }
    if (!mounted) return;

    final controller = CompressSettingsController(
      localPath: args.localPath,
      entries: entries,
      initial: args.initial,
      globalExcludes: args.globalExcludes,
    );
    // 只默认展开「子项不多」的一级目录：给一个几万文件的目录默认全展开，
    // 光建控件就能把界面卡死。
    for (final root in controller.roots) {
      if (root.children.length <= _autoExpandLimit) {
        _expanded.add(root.relPath);
      }
    }
    _outputPath.text = controller.outputPath;
    setState(() {
      _controller = controller;
      _loading = false;
    });
  }

  void _save() {
    final controller = _controller;
    if (controller == null) return;
    final l10n = AppLocalizations.of(context)!;
    final errors = controller.validate();
    if (errors.isNotEmpty) {
      AppLogger.instance.warn('ui', 'compress.save.invalid', {
        'errors': errors.join('; '),
        'output': controller.outputPath,
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_errorText(l10n, errors))));
      return;
    }
    final config = controller.build();
    AppLogger.instance.info('ui', 'compress.save', {
      'output': config.outputPath,
      'roots': config.roots.where((root) => root.selected).length,
      'level': config.level.name,
      'encrypted': config.hasEncryption,
    });
    Navigator.of(context).pop(config);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = _controller;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.compressSettings),
        actions: [
          TextButton(
            key: const Key('compress-save'),
            onPressed: controller == null ? null : _save,
            child: Text(l10n.save),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 12),
                  Text(l10n.compressScanning),
                  const SizedBox(height: 4),
                  Text(
                    l10n.compressScanningHint,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            )
          : _error != null
          ? Center(child: Text(_error!))
          : _buildBody(context, l10n, controller!),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            // 输出路径是必填项，放最前面，免得用户翻到页面底部才发现没填。
            _outputSection(context, l10n, controller),
            const SizedBox(height: 20),
            _levelSection(context, l10n, controller),
            const SizedBox(height: 20),
            _suffixSection(context, l10n, controller),
            const SizedBox(height: 12),
            SwitchListTile(
              key: const Key('compress-direct-store'),
              contentPadding: EdgeInsets.zero,
              value: controller.directStore,
              onChanged: controller.setDirectStore,
              title: Text(l10n.compressDirectStore),
              subtitle: Text(l10n.compressHighFreqHint),
            ),
            const Divider(height: 32),
            _treeHeader(context, l10n, controller),
            _treeView(context, l10n, controller),
            const Divider(height: 32),
            _highFreqSection(context, l10n, controller),
            const Divider(height: 32),
            _passwordSection(context, l10n, controller),
            const Divider(height: 32),
            _excludeSection(context, l10n, controller),
          ],
        );
      },
    );
  }

  Widget _levelSection(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.compressLevelLabel,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        SegmentedButton<CompressionLevel>(
          segments: [
            ButtonSegment(
              value: CompressionLevel.store,
              label: Text(l10n.compressLevelStore),
            ),
            ButtonSegment(
              value: CompressionLevel.fast,
              label: Text(l10n.compressLevelFast),
            ),
            ButtonSegment(
              value: CompressionLevel.normal,
              label: Text(l10n.compressLevelNormal),
            ),
            ButtonSegment(
              value: CompressionLevel.max,
              label: Text(l10n.compressLevelMax),
            ),
          ],
          selected: {controller.level},
          showSelectedIcon: false,
          onSelectionChanged: (selection) =>
              controller.setLevel(selection.first),
        ),
      ],
    );
  }

  /// 把校验错误码翻成人话；没映射过的原样显示，方便排查。
  String _errorText(AppLocalizations l10n, List<String> errors) {
    for (final code in errors) {
      final text = switch (code) {
        'compress.outputPath.empty' => l10n.compressOutputRequired,
        'compress.password.missing' => l10n.compressPasswordMissing,
        'compress.roots.empty' ||
        'compress.roots.noneSelected' => l10n.compressRootsRequired,
        _ => null,
      };
      if (text != null) return text;
    }
    return errors.first;
  }

  Widget _outputSection(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.compressOutputLabel,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        TextFormField(
          key: const Key('compress-output-path'),
          // 输出目录由选择器写入，用独立 controller 才能立刻反映到界面上。
          controller: _outputPath,
          readOnly: true,
          onTap: () => _pickOutputPath(controller),
          decoration: InputDecoration(
            hintText: l10n.compressOutputHint,
            suffixIcon: const Icon(Icons.folder_open),
            isDense: true,
          ),
        ),
      ],
    );
  }

  Future<void> _pickOutputPath(CompressSettingsController controller) async {
    final l10n = AppLocalizations.of(context)!;
    final initial = controller.outputPath.trim();
    try {
      final picked = await widget.args.picker.pickLocalDirectory(
        initial: initial.isEmpty ? null : initial,
      );
      if (picked != null && mounted) {
        controller.setOutputPath(picked);
        setState(() => _outputPath.text = picked);
      }
    } on PathPickerUnavailable {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.pathPickerUnavailable)));
    }
  }

  Widget _suffixSection(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    return Row(
      children: [
        Expanded(
          child: _suffixField(
            key: 'suffix-normal',
            label: l10n.compressSuffixNormalLabel,
            value: controller.normalSuffix,
            onChanged: controller.setNormalSuffix,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _suffixField(
            key: 'suffix-hot',
            label: l10n.compressSuffixHotLabel,
            value: controller.hotSuffix,
            onChanged: controller.setHotSuffix,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _suffixField(
            key: 'suffix-enc',
            label: l10n.compressSuffixEncLabel,
            value: controller.encryptedSuffix,
            onChanged: controller.setEncryptedSuffix,
          ),
        ),
      ],
    );
  }

  Widget _suffixField({
    required String key,
    required String label,
    required String value,
    required ValueChanged<String> onChanged,
  }) {
    return TextFormField(
      key: Key(key),
      // 后缀会随编辑变化，用 key 绑定 controller 值避免光标跳动。
      initialValue: value,
      decoration: InputDecoration(labelText: label, isDense: true),
      onChanged: onChanged,
    );
  }

  Widget _treeHeader(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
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
          onPressed: controller.selectAll,
          child: Text(l10n.compressSelectAll),
        ),
        TextButton(
          key: const Key('compress-collapse'),
          onPressed: () => setState(() {
            if (_expanded.isEmpty) {
              _expandAll(controller);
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

  void _expandAll(CompressSettingsController controller) {
    void walk(SelectionNode node) {
      for (final child in node.children.values) {
        if (child.isDirectory) {
          _expanded.add(child.relPath);
          walk(child);
        }
      }
    }

    for (final root in controller.roots) {
      _expanded.add(root.relPath);
      walk(root);
    }
  }

  Widget _treeView(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    final roots = controller.roots;
    if (roots.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(l10n.compressNoRoots),
      );
    }
    final rows = <Widget>[];
    for (final root in roots) {
      _appendNode(context, l10n, controller, root, 0, rows);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  void _appendNode(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
    SelectionNode node,
    int depth,
    List<Widget> rows,
  ) {
    final state = controller.tree.stateOf(node.relPath);
    final excluded = !node.selectable;
    final isRoot = depth == 0;
    final expanded = _expanded.contains(node.relPath);
    final hasChildren = node.children.isNotEmpty;

    rows.add(
      InkWell(
        key: Key('node-${node.relPath}'),
        onTap: excluded ? null : () => controller.toggle(node.relPath),
        child: Padding(
          padding: EdgeInsets.only(left: depth * 16.0, top: 2, bottom: 2),
          child: Row(
            children: [
              if (hasChildren)
                IconButton(
                  key: Key('expand-${node.relPath}'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: Icon(
                    expanded ? Icons.expand_more : Icons.chevron_right,
                  ),
                  onPressed: () => setState(() {
                    if (_expanded.remove(node.relPath)) {
                      _revealed.remove(node.relPath);
                    } else {
                      _expanded.add(node.relPath);
                    }
                  }),
                )
              else
                const SizedBox(width: 40),
              Checkbox(
                key: Key('check-${node.relPath}'),
                tristate: true,
                value: switch (state) {
                  SelectionState.all => true,
                  SelectionState.partial => null,
                  SelectionState.none => false,
                },
                onChanged: excluded
                    ? null
                    : (_) => controller.toggle(node.relPath),
              ),
              Icon(
                node.isDirectory ? Icons.folder : Icons.description,
                size: 18,
                color: excluded
                    ? Theme.of(context).disabledColor
                    : Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  node.name,
                  overflow: TextOverflow.ellipsis,
                  style: excluded
                      ? TextStyle(color: Theme.of(context).disabledColor)
                      : null,
                ),
              ),
              if (excluded)
                Tooltip(
                  message: l10n.compressExcludedHint,
                  child: Icon(
                    Icons.block,
                    size: 16,
                    color: Theme.of(context).disabledColor,
                  ),
                ),
              if (isRoot)
                DropdownButton<ZipEncryptScope>(
                  key: Key('scope-${node.relPath}'),
                  value: controller.scopeOf(node.relPath),
                  underline: const SizedBox.shrink(),
                  style: Theme.of(context).textTheme.bodySmall,
                  items: [
                    for (final scope in ZipEncryptScope.values)
                      DropdownMenuItem(
                        value: scope,
                        child: Text(_scopeLabel(l10n, scope)),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      controller.setScope(node.relPath, value);
                    }
                  },
                ),
              IconButton(
                key: Key('star-${node.relPath}'),
                visualDensity: VisualDensity.compact,
                tooltip: l10n.compressHighFreqToggle,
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
            ],
          ),
        ),
      ),
    );

    if (!expanded) return;
    final children = node.sortedChildren;
    final revealed = _revealed[node.relPath] ?? _pageSize;
    final visible = children.length > revealed
        ? children.sublist(0, revealed)
        : children;
    for (final child in visible) {
      _appendNode(context, l10n, controller, child, depth + 1, rows);
    }
    // 目录太大时不一次全建出来，剩下的点「加载更多」再展开下一批。
    if (children.length > visible.length) {
      rows.add(
        Padding(
          padding: EdgeInsets.only(left: depth * 16.0 + 40),
          child: TextButton.icon(
            key: Key('more-${node.relPath}'),
            icon: const Icon(Icons.expand_more, size: 18),
            label: Text(
              l10n.compressLoadMore(children.length - visible.length),
            ),
            onPressed: () => setState(() {
              _revealed[node.relPath] = visible.length + _pageSize;
            }),
          ),
        ),
      );
    }
  }

  Widget _highFreqSection(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    final paths = controller.highFreqPaths;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.compressHighFreqTitle,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        if (paths.isEmpty)
          Text(
            l10n.compressHighFreqEmpty,
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final path in paths)
                InputChip(
                  label: Text(path),
                  onDeleted: () => controller.removeHighFrequency(path),
                ),
            ],
          ),
      ],
    );
  }

  Widget _passwordSection(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    final password = controller.password;
    final subtitle = password == null
        ? l10n.compressPasswordMissing
        : (password.hint == null || password.hint!.isEmpty)
        ? l10n.compressPasswordSet
        : l10n.compressPasswordSetWithHint(password.hint!);

    return ListTile(
      key: const Key('compress-password'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.lock_outline),
      title: Text(l10n.compressPasswordTitle),
      subtitle: Text(subtitle),
      trailing: TextButton(
        onPressed: () async {
          final spec = await PasswordSetupDialog.show(
            context,
            initial: controller.password,
          );
          if (spec != null) controller.setPassword(spec);
        },
        child: Text(l10n.compressPasswordChange),
      ),
    );
  }

  Widget _excludeSection(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.compressTaskExcludes,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.folder_off_outlined),
          title: Text(l10n.excludesDirsTitle),
          subtitle: Text('${controller.exclude.dirs.length}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _editRules(context, l10n, controller, dirs: true),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.insert_drive_file_outlined),
          title: Text(l10n.excludesFilesTitle),
          subtitle: Text('${controller.exclude.files.length}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _editRules(context, l10n, controller, dirs: false),
        ),
      ],
    );
  }

  Future<void> _editRules(
    BuildContext context,
    AppLocalizations l10n,
    CompressSettingsController controller, {
    required bool dirs,
  }) async {
    final current = dirs ? controller.exclude.dirs : controller.exclude.files;
    final updated = await showDialog<List<String>>(
      context: context,
      builder: (_) => _RuleListDialog(
        title: dirs ? l10n.excludesDirsTitle : l10n.excludesFilesTitle,
        rules: current,
      ),
    );
    if (updated == null) return;
    controller.setTaskExcludes(
      dirs
          ? ExcludeRuleSet(dirs: updated, files: controller.exclude.files)
          : ExcludeRuleSet(dirs: controller.exclude.dirs, files: updated),
    );
  }

  static String _scopeLabel(AppLocalizations l10n, ZipEncryptScope scope) =>
      switch (scope) {
        ZipEncryptScope.none => l10n.compressEncryptNone,
        ZipEncryptScope.normal => l10n.compressEncryptNormal,
        ZipEncryptScope.highFreq => l10n.compressEncryptHighFreq,
        ZipEncryptScope.all => l10n.compressEncryptAll,
      };
}

/// 任务级排除规则的简易列表编辑器。
class _RuleListDialog extends StatefulWidget {
  const _RuleListDialog({required this.title, required this.rules});

  final String title;
  final List<String> rules;

  @override
  State<_RuleListDialog> createState() => _RuleListDialogState();
}

class _RuleListDialogState extends State<_RuleListDialog> {
  late final List<String> _rules = List<String>.of(widget.rules);
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _add() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    if (_rules.contains(value)) return;
    setState(() {
      _rules.add(value);
      _controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('rule-input'),
                    controller: _controller,
                    decoration: InputDecoration(
                      labelText: l10n.ruleLabel,
                      helperText: l10n.ruleSyntaxHint,
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                IconButton(
                  key: const Key('rule-add'),
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final rule in _rules)
                    ListTile(
                      dense: true,
                      title: Text(rule),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(() => _rules.remove(rule)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_rules),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
