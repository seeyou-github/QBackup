import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import 'hover_box_button.dart';

/// 规则列表的分区：标题行（图标 + 标题 + 新增按钮）+ 定高可滚动列表。
///
/// 「我的 → 全局排除」与「压缩设置 → 任务级排除」共用同一份布局：
/// 之前两处各写一套，一边是 ListTile + 右侧删除图标，另一边是描边小方框，
/// 同一个概念在两个页面长得完全不一样。样式只留这里一份。
class RuleListSection extends StatelessWidget {
  const RuleListSection({
    super.key,
    required this.title,
    required this.icon,
    required this.rules,
    required this.scope,
    required this.onAdd,
    required this.onEdit,
  });

  final String title;
  final IconData icon;
  final List<String> rules;

  /// 生成测试 key 用：`rule-add-<scope>` / `rule-<scope>-<index>`。
  final String scope;
  final VoidCallback onAdd;

  /// 长按某条规则（编辑/删除都在弹框里）。
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
            HoverBoxButton(
              key: Key('rule-add-$scope'),
              icon: Icons.add,
              tooltip: l10n.ruleAdd,
              size: 26,
              iconSize: 16,
              radius: 6,
              onPressed: onAdd,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: 118,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withAlpha(60),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: rules.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Text(
                    l10n.ruleListEmpty,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: rules.length,
                  itemBuilder: (context, index) => Tooltip(
                    // 规则现在常是 `A/B/C` 这种路径，一行放不下时尾部被截掉
                    // 正好截掉最关键的文件名，所以补一个悬停看全文。
                    //
                    // Tooltip 必须包在 InkWell 外面：它自己也吃长按手势，
                    // 放在里面会把「长按编辑规则」抢走（弹框根本出不来）。
                    message: rules[index],
                    waitDuration: const Duration(milliseconds: 500),
                    child: InkWell(
                      key: Key('rule-$scope-$index'),
                      onLongPress: () => onEdit(index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        child: Text(
                          rules[index],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// 规则弹框的返回值：[rule] 为 null 表示删除这条规则。
class RuleEdit {
  const RuleEdit(this.rule);

  final String? rule;
}

/// 单条规则的编辑框：新增与「长按修改」共用。
///
/// 新增时点「保存」直接写回列表（不再走「列表 + 二次确认」那一套），
/// 修改时额外提供「删除」。
class RuleEditDialog extends StatefulWidget {
  const RuleEditDialog({
    super.key,
    required this.title,
    this.initial,
    this.allowDelete = false,
    this.validator,
  });

  final String title;
  final String? initial;
  final bool allowDelete;

  /// 额外校验（语法、重名等）；返回错误文案，null 表示通过。
  final String? Function(String rule)? validator;

  @override
  State<RuleEditDialog> createState() => _RuleEditDialogState();
}

class _RuleEditDialogState extends State<RuleEditDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    final error = widget.validator?.call(value);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(RuleEdit(value));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: TextField(
          key: const Key('rule-input'),
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            labelText: l10n.ruleLabel,
            helperText: l10n.ruleSyntaxHint,
            helperMaxLines: 2,
            errorText: _error,
            errorMaxLines: 2,
          ),
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
      ),
      actions: [
        if (widget.allowDelete)
          TextButton(
            key: const Key('rule-delete'),
            onPressed: () => Navigator.of(context).pop(const RuleEdit(null)),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(l10n.delete),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('rule-save'),
          onPressed: _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
