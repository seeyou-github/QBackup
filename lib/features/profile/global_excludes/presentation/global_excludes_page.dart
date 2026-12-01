import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../../domain/rules/rule_codec.dart';
import '../../../../l10n/generated/app_localizations.dart';

class GlobalExcludesPage extends ConsumerWidget {
  const GlobalExcludesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final rulesAsync = ref.watch(globalExcludesProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.globalExcludes)),
      body: rulesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => EmptyState(
          icon: Icons.error_outline,
          title: l10n.loadFailed,
          body: switch (error) {
            AppError(code: final code?) => code,
            _ => error.toString(),
          },
          actionLabel: l10n.retry,
          onAction: () => ref.invalidate(globalExcludesProvider),
        ),
        data: (rules) => _RulesView(rules: rules),
      ),
    );
  }
}

class _RulesView extends ConsumerWidget {
  const _RulesView({required this.rules});

  final ExcludeRuleSet rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.globalExcludesHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        _RuleSection(
          title: l10n.excludesDirsTitle,
          rules: rules.dirs,
          isDir: true,
          all: rules,
        ),
        const Divider(),
        _RuleSection(
          title: l10n.excludesFilesTitle,
          rules: rules.files,
          isDir: false,
          all: rules,
        ),
      ],
    );
  }
}

class _RuleSection extends ConsumerWidget {
  const _RuleSection({
    required this.title,
    required this.rules,
    required this.isDir,
    required this.all,
  });

  final String title;
  final List<String> rules;
  final bool isDir;
  final ExcludeRuleSet all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.labelLarge)),
              IconButton(
                tooltip: l10n.addExclude,
                icon: const Icon(Icons.add),
                onPressed: () => _openDialog(context, ref, index: null),
              ),
            ],
          ),
        ),
        if (rules.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              l10n.excludesEmpty,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (var index = 0; index < rules.length; index++)
            ListTile(
              title: Text(rules[index]),
              trailing: IconButton(
                tooltip: l10n.delete,
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(context, ref, index),
              ),
              onTap: () => _openDialog(context, ref, index: index),
            ),
      ],
    );
  }

  ExcludeRuleSet _withRules(List<String> updated) => isDir
      ? ExcludeRuleSet(dirs: updated, files: all.files)
      : ExcludeRuleSet(dirs: all.dirs, files: updated);

  Future<void> _openDialog(
    BuildContext context,
    WidgetRef ref, {
    required int? index,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final siblings = [
      for (var i = 0; i < rules.length; i++)
        if (i != index) rules[i],
    ];
    final result = await showDialog<String>(
      context: context,
      builder: (context) => _RuleDialog(
        title: index == null ? l10n.addExclude : l10n.editExclude,
        initial: index == null ? '' : rules[index],
        siblings: siblings,
        l10n: l10n,
      ),
    );
    if (result == null || !context.mounted) {
      return;
    }
    final updated = List<String>.of(rules);
    if (index == null) {
      updated.add(result);
    } else {
      updated[index] = result;
    }
    await _persist(context, ref, _withRules(updated));
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, int index) async {
    final updated = List<String>.of(rules)..removeAt(index);
    await _persist(context, ref, _withRules(updated));
  }

  Future<void> _persist(
    BuildContext context,
    WidgetRef ref,
    ExcludeRuleSet next,
  ) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = AppLocalizations.of(context)!;
    try {
      await ref.read(excludeRepositoryProvider).replaceAll(next);
    } on AppError catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.saveFailed(error.code ?? ''))),
      );
    }
    container.invalidate(globalExcludesProvider);
  }
}

class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.title,
    required this.initial,
    required this.siblings,
    required this.l10n,
  });

  final String title;
  final String initial;
  final List<String> siblings;
  final AppLocalizations l10n;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String rule) {
    final l10n = widget.l10n;
    final error = switch (ExcludeRuleCodec.validateRule(rule)) {
      'rule.empty' => l10n.ruleEmpty,
      'rule.regex' => l10n.ruleRegexInvalid,
      'rule.absolute' => l10n.ruleAbsolute,
      'rule.traversal' => l10n.ruleTraversal,
      _ => null,
    };
    if (error != null) return error;
    return widget.siblings.contains(rule) ? l10n.ruleDuplicate : null;
  }

  void _submit() {
    final rule = _controller.text.trim();
    final error = _validate(rule);
    setState(() => _error = error);
    if (error == null) {
      Navigator.of(context).pop(rule);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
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
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.save)),
      ],
    );
  }
}
