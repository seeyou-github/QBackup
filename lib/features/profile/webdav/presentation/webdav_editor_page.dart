import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/security/local_field_codec.dart';
import '../../../../core/widgets/app_alert.dart';
import '../../../../core/widgets/button_spinner.dart';
import '../../../../data/webdav/webdav_client.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_capabilities.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../l10n/generated/app_localizations.dart';

/// 添加/编辑设备：只支持通用 WebDAV 协议，且只允许 https。
///
/// 参考 Mint-Music 的 WebDAV 配置：地址 / 用户名 / 密码三项 + 测试连接，
/// 不选服务商（各家 WebDAV 的差异靠能力探测处理），也不给「允许 HTTP」开关。
class WebDavEditorPage extends ConsumerStatefulWidget {
  const WebDavEditorPage({super.key, this.initial});

  final RemoteConfig? initial;

  @override
  ConsumerState<WebDavEditorPage> createState() => _WebDavEditorPageState();
}

class _WebDavEditorPageState extends ConsumerState<WebDavEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final String _id;
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _username;
  late final TextEditingController _password;
  bool _obscurePassword = true;
  bool _busy = false;

  /// 当前在跑哪一个动作：按钮上各自的转圈互不串场。
  bool _testing = false;
  bool _saving = false;
  RemoteCapabilities? _caps;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final webdav = initial?.webdav;
    _id = initial?.id ?? 'remote_${DateTime.now().microsecondsSinceEpoch}';
    _name = TextEditingController(text: initial?.name ?? '');
    _url = TextEditingController(text: webdav?.url ?? '');
    _username = TextEditingController(text: webdav?.username ?? '');
    _password = TextEditingController();
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _validateName(AppLocalizations l10n, String? value) {
    final name = value?.trim() ?? '';
    if (name.isEmpty) return l10n.remoteNameRequired;
    if (name.runes.length > 40) return l10n.nameTooLong;
    return null;
  }

  String? _validateUrl(AppLocalizations l10n, String? value) {
    final uri = Uri.tryParse(value?.trim() ?? '');
    if (uri == null || uri.host.isEmpty) return l10n.remoteUrlInvalid;
    // 只支持 https：明文 http 会暴露账号口令与文件内容，直接不允许。
    if (uri.scheme != 'https') return l10n.remoteUrlHttpsOnly;
    return null;
  }

  RemoteConfig _buildRemote({String passwordSealed = ''}) => RemoteConfig(
    id: _id,
    name: _name.text.trim(),
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: _url.text.trim(),
      username: _username.text.trim(),
      passwordSealed: passwordSealed,
    ),
  );

  /// 保存时用哪份密文：输入框填了就重新密封；没填就沿用原来的。
  ///
  /// 没填表示「不改口令」——不能悄悄把它清空，否则用户只是改个名字，口令就没了。
  String _sealedPasswordOnSave() {
    if (_password.text.isNotEmpty) return sealField(_password.text);
    return widget.initial?.webdav?.passwordSealed ?? '';
  }

  Future<void> _save() async {
    AppLogger.instance.info('ui', 'remote.save.tap', {
      'remoteId': _id,
      'url': _url.text.trim(),
      'username': _username.text.trim(),
      'editing': widget.initial != null,
    });
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _busy = true;
      _saving = true;
    });
    try {
      await ref
          .read(remoteRepositoryProvider)
          .save(_buildRemote(passwordSealed: _sealedPasswordOnSave()));
      ref.invalidate(remotesProvider);
      AppLogger.instance.info('ui', 'remote.saved', {'remoteId': _id});
      if (mounted) context.pop();
    } on AppError catch (error, stack) {
      AppLogger.instance.exception('ui', 'remote.save.failed', error, stack, {
        'code': error.code ?? '',
        'url': _url.text.trim(),
      });
      if (mounted) showAppAlert(context, l10n.saveFailed(error.code ?? ''));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _saving = false;
        });
      }
    }
  }

  Future<void> _testConnection() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _busy = true;
      _testing = true;
      _caps = null;
    });
    try {
      // 没填就用已保存的那份（密文解出来的），不再有别的凭据来源。
      final password = _password.text.isNotEmpty
          ? _password.text
          : (widget.initial?.webdav?.password ?? '');
      final caps = await ref
          .read(webdavRemoteServiceProvider)
          .probeDirect(
            WebDavConfig(
              baseUrl: _url.text.trim(),
              username: _username.text.trim(),
              password: password,
            ),
          );
      await ref.read(remoteHealthProvider).markAvailable(_id, DateTime.now());
      ref.invalidate(remoteLastSeenProvider(_id));
      AppLogger.instance.info('ui', 'remote.test.ok', {
        'url': _url.text.trim(),
        'canWrite': caps.canWrite,
        'ocChecksum': caps.ocChecksum,
      });
      if (!mounted) return;
      // 成功静默：下面的能力摘要卡片已经把探测结果摆出来了。
      setState(() => _caps = caps);
    } on AppError catch (error, stack) {
      final code = error.code ?? '';
      final detail = error.message?.trim() ?? '';
      AppLogger.instance.exception('ui', 'remote.test.failed', error, stack, {
        'url': _url.text.trim(),
        'username': _username.text.trim(),
        'code': code,
      });
      if (mounted) {
        showAppAlert(
          context,
          detail.isEmpty
              ? l10n.testFailedDetail(code)
              : l10n.testFailedWithDetail(code, detail),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _testing = false;
        });
      }
    }
  }

  String _capsSummary(AppLocalizations l10n, RemoteCapabilities caps) {
    final parts = <String>[caps.canWrite ? l10n.capCanWrite : l10n.capReadOnly];
    if (caps.ocChecksum) parts.add(l10n.capChecksum);
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final caps = _caps;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.initial == null ? l10n.addRemote : l10n.editRemote),
        actions: [
          TextButton(
            onPressed: _busy ? null : _save,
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
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            _LabeledField(
              icon: Icons.devices_outlined,
              label: l10n.remoteNameLabel,
              child: TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  hintText: 'NAS',
                  isDense: true,
                ),
                textInputAction: TextInputAction.next,
                validator: (value) => _validateName(l10n, value),
              ),
            ),
            const SizedBox(height: 20),
            _LabeledField(
              icon: Icons.cloud_outlined,
              label: l10n.remoteUrlLabel,
              child: TextFormField(
                controller: _url,
                decoration: const InputDecoration(
                  hintText: 'https://dav.example.com/dav/',
                  isDense: true,
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                validator: (value) => _validateUrl(l10n, value),
              ),
            ),
            const SizedBox(height: 20),
            _LabeledField(
              icon: Icons.person_outline,
              label: l10n.remoteUsernameLabel,
              child: TextFormField(
                controller: _username,
                decoration: const InputDecoration(isDense: true),
                textInputAction: TextInputAction.next,
              ),
            ),
            const SizedBox(height: 20),
            _LabeledField(
              icon: Icons.key_outlined,
              label: l10n.remotePasswordLabel,
              child: TextFormField(
                controller: _password,
                obscureText: _obscurePassword,
                decoration: InputDecoration(
                  isDense: true,
                  helperText: widget.initial == null
                      ? l10n.remotePasswordStoreHint
                      : l10n.remotePasswordKeepHint,
                  suffixIcon: IconButton(
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: _busy ? null : _testConnection,
              icon: _testing
                  ? const ButtonSpinner(size: 16)
                  : const Icon(Icons.cloud_done_outlined),
              label: Text(l10n.testConnection),
            ),
            if (caps != null) ...[
              const SizedBox(height: 8),
              Text(
                _capsSummary(l10n, caps),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton(
          onPressed: _busy ? null : _save,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_saving) ...[
                ButtonSpinner(
                  size: 16,
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
                const SizedBox(width: 8),
              ],
              Text(l10n.save),
            ],
          ),
        ),
      ),
    );
  }
}

/// 图标 + 标题在上一行、输入框整行铺开的字段（参考 Mint-Music 的配置样式）。
class _LabeledField extends StatelessWidget {
  const _LabeledField({
    required this.icon,
    required this.label,
    required this.child,
  });

  final IconData icon;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(label, style: theme.textTheme.labelLarge),
          ],
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }
}
