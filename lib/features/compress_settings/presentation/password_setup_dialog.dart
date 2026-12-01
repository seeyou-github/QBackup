import 'package:material_ui/material_ui.dart';

import '../../../domain/models/compress_config.dart';
import '../../../domain/security/zip_password.dart';
import '../../../l10n/generated/app_localizations.dart';

/// 设置压缩密码（设计文档 §9.5）：密码 + 确认 + 提示。
///
/// 只在内存里计算 Argon2id 摘要，返回的 [PasswordSpec] 不含明文。
class PasswordSetupDialog extends StatefulWidget {
  const PasswordSetupDialog({super.key, this.initial, this.service});

  /// 已有密码时展示提示语（不回填明文）。
  final PasswordSpec? initial;

  static Future<PasswordSpec?> show(
    BuildContext context, {
    PasswordSpec? initial,
    ZipPasswordService? service,
  }) {
    return showDialog<PasswordSpec>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PasswordSetupDialog(initial: initial, service: service),
    );
  }

  final ZipPasswordService? service;

  @override
  State<PasswordSetupDialog> createState() => _PasswordSetupDialogState();
}

class _PasswordSetupDialogState extends State<PasswordSetupDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _password;
  late final TextEditingController _confirm;
  late final TextEditingController _hint;
  bool _busy = false;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _password = TextEditingController();
    _confirm = TextEditingController();
    _hint = TextEditingController(text: widget.initial?.hint ?? '');
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    _hint.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _busy = true);
    final service = widget.service ?? ZipPasswordService();
    final hint = _hint.text.trim();
    final spec = service.create(
      _password.text,
      hint: hint.isEmpty ? null : hint,
    );
    if (!mounted) return;
    Navigator.of(context).pop(spec);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return AlertDialog(
      title: Text(l10n.compressPasswordSetupTitle),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const Key('password-setup-field'),
              controller: _password,
              autofocus: true,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: l10n.compressPasswordField,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
              validator: (value) {
                if ((value ?? '').length < 6) {
                  return l10n.compressPasswordTooShort;
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('password-setup-confirm'),
              controller: _confirm,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: l10n.compressPasswordConfirm,
              ),
              validator: (value) {
                if (value != _password.text) {
                  return l10n.compressPasswordMismatch;
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('password-setup-hint'),
              controller: _hint,
              decoration: InputDecoration(
                labelText: l10n.compressPasswordHintLabel,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('password-setup-save'),
          onPressed: _busy ? null : _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
