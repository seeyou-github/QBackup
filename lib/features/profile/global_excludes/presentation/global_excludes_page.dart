import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../core/widgets/empty_state.dart';
import '../../../../core/widgets/rule_list_section.dart';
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
            AppError(:final summary) => summary,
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
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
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
        RuleListSection(
          title: l10n.excludesDirsTitle,
          icon: Icons.folder_off_outlined,
          rules: rules.dirs,
          scope: 'dirs',
          onAdd: () => _add(context, ref, dirs: true),
          onEdit: (index) => _edit(context, ref, dirs: true, index: index),
        ),
        const SizedBox(height: 14),
        RuleListSection(
          title: l10n.excludesFilesTitle,
          icon: Icons.insert_drive_file_outlined,
          rules: rules.files,
          scope: 'files',
          onAdd: () => _add(context, ref, dirs: false),
          onEdit: (index) => _edit(context, ref, dirs: false, index: index),
        ),
      ],
    );
  }

  /// 全局规则比任务级更「危险」（影响所有任务），所以这里额外校验语法与重名。
  String? _validate(AppLocalizations l10n, String rule, List<String> siblings) {
    final error = switch (ExcludeRuleCodec.validateRule(rule)) {
      'rule.empty' => l10n.ruleEmpty,
      'rule.regex' => l10n.ruleRegexInvalid,
      'rule.absolute' => l10n.ruleAbsolute,
      'rule.traversal' => l10n.ruleTraversal,
      _ => null,
    };
    if (error != null) return error;
    return siblings.contains(rule) ? l10n.ruleDuplicate : null;
  }

  Future<void> _add(
    BuildContext context,
    WidgetRef ref, {
    required bool dirs,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final current = dirs ? rules.dirs : rules.files;
    final result = await showDialog<RuleEdit>(
      context: context,
      builder: (_) => RuleEditDialog(
        title: dirs ? l10n.excludesDirsTitle : l10n.excludesFilesTitle,
        validator: (rule) => _validate(l10n, rule, current),
      ),
    );
    final rule = result?.rule;
    if (rule == null || !context.mounted) return;
    await _persist(context, ref, _withRules(dirs, [...current, rule]));
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref, {
    required bool dirs,
    required int index,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final current = dirs ? rules.dirs : rules.files;
    final siblings = [
      for (var i = 0; i < current.length; i++)
        if (i != index) current[i],
    ];
    final result = await showDialog<RuleEdit>(
      context: context,
      builder: (_) => RuleEditDialog(
        title: dirs ? l10n.excludesDirsTitle : l10n.excludesFilesTitle,
        initial: current[index],
        allowDelete: true,
        validator: (rule) => _validate(l10n, rule, siblings),
      ),
    );
    if (result == null || !context.mounted) return;
    final updated = List<String>.of(current);
    final next = result.rule;
    if (next == null) {
      updated.removeAt(index);
    } else {
      updated[index] = next;
    }
    await _persist(context, ref, _withRules(dirs, updated));
  }

  ExcludeRuleSet _withRules(bool dirs, List<String> updated) => dirs
      ? ExcludeRuleSet(dirs: updated, files: rules.files)
      : ExcludeRuleSet(dirs: rules.dirs, files: updated);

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
