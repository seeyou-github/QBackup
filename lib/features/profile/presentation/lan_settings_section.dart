import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/settings_section_card.dart';
import '../../../data/lan/lan_runtime.dart';
import '../../../data/lan/pairing.dart';
import '../../../domain/models/lan_settings.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/path_picker.dart';
import '../application/lan_settings_controller.dart';

/// 「设置 → 局域网」分区：本机名称、配对码、接收根目录、总开关与运行状态。
///
/// 成功操作保持静默（项目约定不使用底部浮层提示）；失败与校验走对话框。
class LanSettingsSection extends ConsumerStatefulWidget {
  const LanSettingsSection({super.key});

  @override
  ConsumerState<LanSettingsSection> createState() => _LanSettingsSectionState();
}

class _LanSettingsSectionState extends ConsumerState<LanSettingsSection> {
  bool _revealCode = false;
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _apply(Future<void> Function() action) async {
    try {
      await action();
      await ref.read(lanRuntimeProvider).reloadSettings();
    } on AppError catch (error) {
      if (!mounted) return;
      await showAppAlert(
        context,
        error.message ?? error.code ?? '',
        kind: AppAlertKind.warning,
      );
    } on Object catch (error) {
      if (!mounted) return;
      await showAppAlert(context, '$error', kind: AppAlertKind.error);
    }
  }

  Future<void> _editName(LanSettings settings) async {
    final l10n = AppLocalizations.of(context)!;
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _LanNameDialog(
        title: l10n.lanNameEditTitle,
        label: l10n.lanNameLabel,
        initial: settings.deviceName,
        hint: l10n.lanNameResetHint,
        invalidText: l10n.lanNameInvalid,
      ),
    );
    if (value == null || !mounted) return;
    await _apply(
      () => ref.read(lanSettingsProvider.notifier).setDeviceName(value),
    );
  }

  Future<void> _editPairingCode(LanSettings settings) async {
    final l10n = AppLocalizations.of(context)!;
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _LanPairingCodeDialog(
        title: l10n.lanPairingCodeEditTitle,
        label: l10n.lanPairingCodeTitle,
        initial: settings.pairingCode,
        hint: l10n.lanPairingCodeCustomHint,
        invalidText: l10n.lanPairingCodeInvalid,
        weakText: l10n.lanPairingCodeWeak,
      ),
    );
    if (value == null || !mounted) return;
    await _apply(
      () => ref.read(lanSettingsProvider.notifier).setPairingCode(value),
    );
  }

  Future<void> _regeneratePairingCode() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.lanRegeneratePairingCode),
        content: Text(l10n.lanRegenerateConfirm),
        actions: [
          TextButton(
            key: const Key('lan-regenerate-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('lan-regenerate-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.alertOk),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _apply(() async {
      await ref.read(lanSettingsProvider.notifier).regeneratePairingCode();
    });
    if (mounted) setState(() => _revealCode = false);
  }

  Future<void> _copyPairingCode(LanSettings settings) async {
    await Clipboard.setData(ClipboardData(text: settings.pairingCode));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<void> _pickReceiveRoot(LanSettings settings) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await ref
          .read(pathPickerProvider)
          .pickLocalDirectory(
            initial: settings.receiveRoot,
            confirmButtonText: l10n.lanReceiveRootPickTitle,
          );
      if (picked == null || picked.trim().isEmpty || !mounted) return;
      await _apply(
        () => ref.read(lanSettingsProvider.notifier).setReceiveRoot(picked),
      );
    } on PathPickerUnavailable {
      if (mounted) {
        await showAppAlert(
          context,
          l10n.pathPickerUnavailable,
          kind: AppAlertKind.warning,
        );
      }
    } on AppError catch (error) {
      if (mounted) {
        await showAppAlert(
          context,
          error.message ?? error.code ?? '',
          kind: AppAlertKind.warning,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 加载中/读取失败时不放转圈动画（设置页其它分区照常渲染，避免整页被拦住）。
    final settings = ref.watch(lanSettingsProvider).asData?.value;
    if (settings == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final runtime = ref.watch(lanRuntimeProvider);
    final code = settings.pairingCode;
    final formatted = _revealCode ? formatPairingCode(code) : '••••-••••';

    return SettingsSectionCard(
      title: l10n.lanSectionTitle,
      children: [
        SwitchListTile(
          key: const Key('settings-lan-enabled-toggle'),
          secondary: const Icon(Icons.lan_outlined),
          title: Text(l10n.lanEnableTitle),
          subtitle: Text(l10n.lanEnableHint),
          value: settings.enabled,
          onChanged: (value) => _apply(
            () => ref.read(lanSettingsProvider.notifier).setEnabled(value),
          ),
        ),
        ListTile(
          key: const Key('settings-lan-name'),
          leading: const Icon(Icons.badge_outlined),
          title: Text(l10n.lanNameTitle),
          subtitle: Text(settings.deviceName),
          trailing: IconButton(
            key: const Key('settings-lan-name-edit'),
            icon: const Icon(Icons.edit_outlined),
            tooltip: l10n.lanNameEditTitle,
            onPressed: () => _editName(settings),
          ),
          onTap: () => _editName(settings),
        ),
        ListTile(
          key: const Key('settings-lan-pairing-code'),
          leading: const Icon(Icons.password_outlined),
          title: Text(l10n.lanPairingCodeTitle),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                formatted,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _copied ? l10n.lanPairingCodeCopied : l10n.lanPairingCodeHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          trailing: IconButton(
            key: const Key('settings-lan-pairing-reveal'),
            icon: Icon(
              _revealCode
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
            tooltip: _revealCode
                ? l10n.lanHidePairingCode
                : l10n.lanShowPairingCode,
            onPressed: () => setState(() => _revealCode = !_revealCode),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Wrap(
            spacing: 4,
            runSpacing: 0,
            children: [
              TextButton.icon(
                key: const Key('settings-lan-pairing-copy'),
                onPressed: () => _copyPairingCode(settings),
                icon: const Icon(Icons.copy_outlined, size: 18),
                label: Text(l10n.lanCopyPairingCode),
              ),
              TextButton.icon(
                key: const Key('settings-lan-pairing-edit'),
                onPressed: () => _editPairingCode(settings),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(l10n.lanPairingCodeEditTitle),
              ),
              TextButton.icon(
                key: const Key('settings-lan-pairing-regenerate'),
                onPressed: _regeneratePairingCode,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(l10n.lanRegeneratePairingCode),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.lanPairingCodeSecurityHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        ListTile(
          key: const Key('settings-lan-receive-root'),
          leading: const Icon(Icons.folder_shared_outlined),
          title: Text(l10n.lanReceiveRootTitle),
          subtitle: Text(settings.receiveRoot),
          trailing: IconButton(
            key: const Key('settings-lan-receive-root-pick'),
            icon: const Icon(Icons.folder_open_outlined),
            tooltip: l10n.lanReceiveRootPickTitle,
            onPressed: () => _pickReceiveRoot(settings),
          ),
          onTap: () => _pickReceiveRoot(settings),
        ),
        StreamBuilder<LanRuntimeStatus>(
          stream: runtime.statusStream,
          initialData: runtime.status,
          builder: (context, snapshot) {
            final status = snapshot.data ?? const LanRuntimeStatus();
            final fp = status.fingerprint.length <= 8
                ? status.fingerprint
                : '${status.fingerprint.substring(0, 8)}…';
            final text = status.error != null
                ? l10n.lanStatusError(status.error!)
                : (status.listening && settings.enabled)
                ? l10n.lanStatusListening(status.port, fp)
                : l10n.lanStatusStopped;
            return ListTile(
              key: const Key('settings-lan-status'),
              leading: Icon(
                status.listening && settings.enabled
                    ? Icons.wifi_tethering_outlined
                    : Icons.wifi_tethering_off_outlined,
              ),
              title: Text(l10n.lanStatusTitle),
              subtitle: Text(text),
            );
          },
        ),
      ],
    );
  }
}

class _LanNameDialog extends StatefulWidget {
  const _LanNameDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.hint,
    required this.invalidText,
  });

  final String title;
  final String label;
  final String initial;
  final String hint;
  final String invalidText;

  @override
  State<_LanNameDialog> createState() => _LanNameDialogState();
}

class _LanNameDialogState extends State<_LanNameDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;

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

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: TextFormField(
          key: const Key('lan-name-dialog-field'),
          controller: _controller,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: widget.label,
            helperText: widget.hint,
          ),
          validator: (value) {
            final text = (value ?? '').trim();
            if (text.isEmpty) return null;
            if (text.runes.length > 40) return widget.invalidText;
            if (text.codeUnits.any((u) => u < 0x20 || u == 0x7f)) {
              return widget.invalidText;
            }
            return null;
          },
          onFieldSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('lan-name-dialog-save'),
          onPressed: _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _LanPairingCodeDialog extends StatefulWidget {
  const _LanPairingCodeDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.hint,
    required this.invalidText,
    required this.weakText,
  });

  final String title;
  final String label;
  final String initial;
  final String hint;
  final String invalidText;
  final String weakText;

  @override
  State<_LanPairingCodeDialog> createState() => _LanPairingCodeDialogState();
}

class _LanPairingCodeDialogState extends State<_LanPairingCodeDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;
  bool _weak = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
    _controller.addListener(_onChanged);
    _weak = isWeakPairingCode(_controller.text);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    final weak =
        isValidPairingCode(_controller.text) &&
        isWeakPairingCode(_controller.text);
    if (weak != _weak) setState(() => _weak = weak);
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(normalizePairingCode(_controller.text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              key: const Key('lan-code-dialog-field'),
              controller: _controller,
              autofocus: true,
              maxLength: 12,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: widget.label,
                helperText: widget.hint,
              ),
              validator: (value) =>
                  isValidPairingCode(value ?? '') ? null : widget.invalidText,
              onFieldSubmitted: (_) => _submit(),
            ),
            if (_weak)
              Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.weakText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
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
          key: const Key('lan-code-dialog-save'),
          onPressed: _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
