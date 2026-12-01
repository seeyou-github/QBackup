import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../data/webdav/webdav_client.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_capabilities.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../l10n/generated/app_localizations.dart';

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
  late String? _vendor;
  late bool _allowInsecureHttp;
  bool _obscurePassword = true;
  bool _busy = false;
  RemoteCapabilities? _caps;

  String get _passwordRef => 'webdav:$_id';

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
    _vendor = webdav?.vendor;
    _allowInsecureHttp = webdav?.allowInsecureHttp ?? false;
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
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return l10n.remoteUrlInvalid;
    }
    if (uri.scheme == 'http' && !_allowInsecureHttp) {
      return l10n.insecureHttpRequired;
    }
    return null;
  }

  RemoteConfig _buildRemote() => RemoteConfig(
    id: _id,
    name: _name.text.trim(),
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: _url.text.trim(),
      vendor: _vendor,
      username: _username.text.trim(),
      passwordRef: _passwordRef,
      allowInsecureHttp: _allowInsecureHttp,
    ),
  );

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      if (_password.text.isNotEmpty) {
        await ref
            .read(credentialStoreProvider)
            .write(_passwordRef, _password.text);
      }
      await ref.read(remoteRepositoryProvider).save(_buildRemote());
      ref.invalidate(remotesProvider);
      if (mounted) context.pop();
    } on AppError catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.saveFailed(error.code ?? ''))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testConnection() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _caps = null;
    });
    try {
      final stored = await ref.read(credentialStoreProvider).read(_passwordRef);
      final password = _password.text.isNotEmpty
          ? _password.text
          : stored ?? '';
      final caps = await ref
          .read(webdavRemoteServiceProvider)
          .probeDirect(
            WebDavConfig(
              baseUrl: _url.text.trim(),
              username: _username.text.trim(),
              password: password,
              allowInsecureHttp: _allowInsecureHttp,
            ),
          );
      await ref.read(remoteHealthProvider).markAvailable(_id, DateTime.now());
      ref.invalidate(remoteLastSeenProvider(_id));
      if (!mounted) return;
      setState(() => _caps = caps);
      messenger?.showSnackBar(SnackBar(content: Text(l10n.testSuccess)));
    } on AppError catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.testFailedDetail(error.code ?? ''))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _capsSummary(AppLocalizations l10n, RemoteCapabilities caps) {
    final parts = <String>[caps.canWrite ? l10n.capCanWrite : l10n.capReadOnly];
    if (caps.ocChecksum) parts.add(l10n.capChecksum);
    if (caps.nextcloudChunking) parts.add(l10n.capChunked);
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
          TextButton(onPressed: _busy ? null : _save, child: Text(l10n.save)),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: l10n.remoteNameLabel),
              textInputAction: TextInputAction.next,
              validator: (value) => _validateName(l10n, value),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _url,
              decoration: InputDecoration(
                labelText: l10n.remoteUrlLabel,
                helperText: l10n.remoteUrlHint,
                helperMaxLines: 2,
              ),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              validator: (value) => _validateUrl(l10n, value),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String?>(
              initialValue: _vendor,
              decoration: InputDecoration(labelText: l10n.remoteVendorLabel),
              items: [
                DropdownMenuItem(
                  value: 'nextcloud',
                  child: Text(l10n.vendorNextcloud),
                ),
                DropdownMenuItem(
                  value: 'owncloud',
                  child: Text(l10n.vendorOwncloud),
                ),
                DropdownMenuItem(
                  value: 'synology',
                  child: Text(l10n.vendorSynology),
                ),
                DropdownMenuItem(
                  value: 'jianguoyun',
                  child: Text(l10n.vendorJianguoyun),
                ),
                DropdownMenuItem(value: null, child: Text(l10n.vendorOther)),
              ],
              onChanged: (value) => setState(() => _vendor = value),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _username,
              decoration: InputDecoration(labelText: l10n.remoteUsernameLabel),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _password,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: l10n.remotePasswordLabel,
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
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.allowInsecureHttpLabel),
              subtitle: Text(l10n.allowInsecureHttpHint),
              value: _allowInsecureHttp,
              onChanged: (value) => setState(() => _allowInsecureHttp = value),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _testConnection,
              icon: const Icon(Icons.cloud_done_outlined),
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
          child: Text(l10n.save),
        ),
      ),
    );
  }
}
