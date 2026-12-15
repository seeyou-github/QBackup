import 'dart:async';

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

/// 「设置 → 局域网」分区：总开关、本机名称、配对码、接收根目录与运行状态。
///
/// 成功操作保持静默（项目约定不使用底部浮层提示）；失败与校验走对话框。
class LanSettingsSection extends ConsumerStatefulWidget {
  const LanSettingsSection({super.key});

  @override
  ConsumerState<LanSettingsSection> createState() => _LanSettingsSectionState();
}

class _LanSettingsSectionState extends ConsumerState<LanSettingsSection> {
  final TextEditingController _pairingCode = TextEditingController();
  final FocusNode _pairingFocus = FocusNode();
  Timer? _pairingDebounce;
  String _savedPairingCode = '';
  bool _pairingSeeded = false;
  ProviderSubscription<AsyncValue<LanSettings>>? _pairingSub;

  @override
  void initState() {
    super.initState();
    _pairingFocus.addListener(_onPairingFocusChanged);
    _pairingSub = ref.listenManual<AsyncValue<LanSettings>>(
      lanSettingsProvider,
      (_, next) {
        final settings = next.asData?.value;
        if (settings != null) _syncPairingField(settings);
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _pairingSub?.close();
    _pairingDebounce?.cancel();
    _pairingFocus.removeListener(_onPairingFocusChanged);
    _pairingFocus.dispose();
    _pairingCode.dispose();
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

  /// 输入框与已保存值同步：首次加载填值；失焦时跟随外部更新，但绝不覆盖
  /// 用户正在编辑的文本。
  void _syncPairingField(LanSettings settings) {
    if (!_pairingSeeded) {
      _pairingSeeded = true;
      _savedPairingCode = settings.pairingCode;
      _pairingCode.text = settings.pairingCode;
      return;
    }
    if (!_pairingFocus.hasFocus && settings.pairingCode != _savedPairingCode) {
      _savedPairingCode = settings.pairingCode;
      _pairingCode.text = settings.pairingCode;
    }
  }

  String? _validPairingText() {
    final code = normalizePairingCode(_pairingCode.text);
    return isValidPairingCode(code) ? code : null;
  }

  void _onPairingChanged(String value) {
    _pairingDebounce?.cancel();
    final code = normalizePairingCode(value);
    if (!isValidPairingCode(code) || code == _savedPairingCode) return;
    _pairingDebounce = Timer(const Duration(milliseconds: 600), () {
      if (mounted) unawaited(_savePairingCode(code));
    });
  }

  void _onPairingFocusChanged() {
    if (_pairingFocus.hasFocus) return;
    _pairingDebounce?.cancel();
    final code = _validPairingText();
    if (code == null) {
      // 空码/超长不保存：失焦时恢复上一次有效值。
      _pairingCode.text = _savedPairingCode;
      return;
    }
    if (code != _savedPairingCode) {
      unawaited(_savePairingCode(code));
    } else if (_pairingCode.text != _savedPairingCode) {
      // 仅大小写/分隔符差异：失焦后展示归一化后的值。
      _pairingCode.text = _savedPairingCode;
    }
  }

  Future<void> _savePairingCode(String code) async {
    if (!mounted || code == _savedPairingCode) return;
    try {
      await ref.read(lanSettingsProvider.notifier).setPairingCode(code);
      _savedPairingCode = code;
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
    final runtime = ref.watch(lanRuntimeProvider);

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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: TextField(
            key: const Key('settings-lan-pairing-code-field'),
            controller: _pairingCode,
            focusNode: _pairingFocus,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            maxLength: lanPairingCodeMaxLength,
            onChanged: _onPairingChanged,
            decoration: InputDecoration(
              labelText: l10n.lanPairingCodeTitle,
              prefixIcon: const Icon(Icons.password_outlined),
              counterText: '',
            ),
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
