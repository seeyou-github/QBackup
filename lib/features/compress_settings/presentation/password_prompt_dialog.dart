import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../domain/security/zip_password.dart';
import '../../../l10n/generated/app_localizations.dart';

/// 运行时口令输入框（设计文档 §9.5 / M4-T5）。
///
/// - 顶部显示口令提示（若有）。
/// - 连续错误 3 次锁定 1 分钟，锁定期间禁用输入并显示倒计时。
/// - 校验通过后返回明文口令，调用方用完即弃；取消返回 null。
class PasswordPromptDialog extends StatefulWidget {
  const PasswordPromptDialog({super.key, required this.gate});

  final ZipPasswordGate gate;

  /// 弹出对话框；返回校验通过的口令，取消时为 null。
  static Future<String?> show(BuildContext context, ZipPasswordGate gate) {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PasswordPromptDialog(gate: gate),
    );
  }

  @override
  State<PasswordPromptDialog> createState() => _PasswordPromptDialogState();
}

class _PasswordPromptDialogState extends State<PasswordPromptDialog> {
  final _controller = TextEditingController();
  Timer? _ticker;
  String? _error;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    if (widget.gate.isLocked) _startTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        if (!widget.gate.isLocked) {
          timer.cancel();
          _error = null;
        }
      });
    });
  }

  void _submit() {
    final l10n = AppLocalizations.of(context)!;
    final password = _controller.text;
    if (password.isEmpty) return;

    final result = widget.gate.submit(password);
    switch (result) {
      case PasswordCheck.accepted:
        Navigator.of(context).pop(password);
      case PasswordCheck.wrongPassword:
        setState(() => _error = l10n.compressPasswordWrong);
      case PasswordCheck.locked:
        _startTicker();
        setState(() {
          _error = l10n.compressPasswordLocked(
            widget.gate.lockRemaining.inSeconds.clamp(0, 60),
          );
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final locked = widget.gate.isLocked;
    final hint = widget.gate.hint;

    return AlertDialog(
      title: Text(l10n.compressPasswordPromptTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.compressPasswordPromptBody),
          if (hint != null && hint.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(hint, style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 16),
          TextField(
            key: const Key('password-prompt-field'),
            controller: _controller,
            autofocus: true,
            enabled: !locked,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: l10n.compressPasswordField,
              errorText: _error,
              suffixIcon: IconButton(
                tooltip: l10n.compressPasswordField,
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            onSubmitted: (_) {
              if (!locked) _submit();
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('password-prompt-submit'),
          onPressed: locked ? null : _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
