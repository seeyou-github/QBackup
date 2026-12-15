import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/security/local_field_codec.dart';
import '../../../../core/widgets/app_alert.dart';
import '../../../../core/widgets/button_spinner.dart';
import '../../../../data/lan/pairing.dart';
import '../../../../data/webdav/webdav_client.dart';
import '../../../../domain/models/lan_device.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_capabilities.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../domain/services/remote_service.dart';
import '../../../../l10n/generated/app_localizations.dart';

/// 添加/编辑远端设备：支持通用 WebDAV 与局域网设备。
///
/// WebDAV 参考 Mint-Music 的配置：地址 / 用户名 / 密码三项 + 测试连接，
/// 只允许 https。局域网设备从发现到的设备里选择并配置接收端配对码；
/// 配对码与 WebDAV 口令一样只以密文形式保存。
class WebDavEditorPage extends ConsumerStatefulWidget {
  const WebDavEditorPage({
    super.key,
    this.initial,
    this.initialKind,
    this.initialLanDevice,
  });

  final RemoteConfig? initial;

  /// 新增时的默认类型（从远端页/任务编辑选择未添加的局域网设备时传 lan）。
  final RemoteKind? initialKind;

  /// 新增时默认选中的已发现局域网设备。
  final LanDevice? initialLanDevice;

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
  late final TextEditingController _pairingCode;
  late RemoteKind _kind;
  _LanChoice? _lanChoice;

  bool _obscurePassword = true;
  bool _busy = false;

  /// 当前在跑哪一个动作：按钮上各自的转圈互不串场。
  bool _testing = false;
  bool _saving = false;
  RemoteCapabilities? _caps;

  /// 本次编辑里配对成功过（或沿用已保存的 trusted 标记）。
  bool _trusted = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final lan = initial?.lan;
    final seedDevice = widget.initialLanDevice;
    _id = initial?.id ?? 'remote_${DateTime.now().microsecondsSinceEpoch}';
    _kind = initial?.kind ?? widget.initialKind ?? RemoteKind.webdav;
    _name = TextEditingController(
      text: initial?.name ?? seedDevice?.alias ?? '',
    );
    _url = TextEditingController(text: initial?.webdav?.url ?? '');
    _username = TextEditingController(text: initial?.webdav?.username ?? '');
    _password = TextEditingController();
    _pairingCode = TextEditingController(text: lan?.pairingCode ?? '');
    _trusted = lan?.trusted ?? false;
    if (lan != null && lan.fingerprint.trim().isNotEmpty) {
      _lanChoice = _LanChoice.fromConfig(lan, initial?.name ?? '');
    } else if (seedDevice != null) {
      _lanChoice = _LanChoice.fromDevice(seedDevice);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _pairingCode.dispose();
    super.dispose();
  }

  List<_LanChoice> _lanChoices(List<LanDevice> liveDevices) {
    final map = <String, _LanChoice>{};
    final lan = widget.initial?.lan;
    if (lan != null && lan.fingerprint.trim().isNotEmpty) {
      final choice = _LanChoice.fromConfig(lan, widget.initial?.name ?? '');
      map[choice.fingerprint] = choice;
    }
    final seed = widget.initialLanDevice;
    if (seed != null && seed.fingerprint.trim().isNotEmpty) {
      map[seed.fingerprint.trim()] = _LanChoice.fromDevice(seed);
    }
    for (final device in liveDevices) {
      final fp = device.fingerprint.trim();
      if (fp.isEmpty) continue;
      map[fp] = _LanChoice.fromDevice(device);
    }
    final selected = _lanChoice;
    if (selected != null && !map.containsKey(selected.fingerprint)) {
      map[selected.fingerprint] = selected;
    }
    final list = map.values.toList()
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return list;
  }

  _LanChoice? _resolvedLanChoice() {
    final liveDevices =
        ref.read(lanDevicesProvider).asData?.value ?? const <LanDevice>[];
    final choices = _lanChoices(liveDevices);
    final fp = _lanChoice?.fingerprint;
    if (fp != null) {
      for (final choice in choices) {
        if (choice.fingerprint == fp) return choice;
      }
    }
    return _lanChoice;
  }

  void _setKind(RemoteKind kind) {
    if (_busy || kind == _kind) return;
    setState(() {
      _kind = kind;
      _caps = null;
      _trusted = false;
      if (kind == RemoteKind.lan &&
          _name.text.trim().isEmpty &&
          _lanChoice != null) {
        _name.text = _lanChoice!.label;
      }
    });
  }

  void _selectLan(_LanChoice? choice) {
    if (choice == null) return;
    setState(() {
      _lanChoice = choice;
      _trusted = false;
      _caps = null;
      if (_name.text.trim().isEmpty) _name.text = choice.label;
    });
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

  RemoteConfig _buildRemote({String passwordSealed = ''}) {
    if (_kind == RemoteKind.lan) {
      final choice = _resolvedLanChoice();
      if (choice == null) {
        throw const AppError(
          AppErrorCategory.config,
          code: 'remote.lan.deviceRequired',
          message: '请选择局域网设备',
        );
      }
      final code = _pairingCode.text.trim();
      final initialLan = widget.initial?.lan;
      final sameTarget =
          initialLan != null &&
          initialLan.fingerprint.trim() == choice.fingerprint &&
          initialLan.pairingCode == code;
      return RemoteConfig(
        id: _id,
        name: _name.text.trim(),
        kind: RemoteKind.lan,
        lan: LanRemoteConfig(
          fingerprint: choice.fingerprint,
          alias: choice.label,
          host: choice.host,
          port: choice.port,
          trusted: _trusted || ((initialLan?.trusted ?? false) && sameTarget),
          protocol: choice.protocol,
          pairingCodeSealed: sealField(code),
        ),
      );
    }
    return RemoteConfig(
      id: _id,
      name: _name.text.trim(),
      kind: RemoteKind.webdav,
      webdav: WebDavRemoteConfig(
        url: _url.text.trim(),
        username: _username.text.trim(),
        passwordSealed: passwordSealed,
      ),
    );
  }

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
      'kind': _kind.name,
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
      final remote = _buildRemote(passwordSealed: _sealedPasswordOnSave());
      final errors = remote.validate();
      if (errors.isNotEmpty) {
        throw AppError(
          AppErrorCategory.config,
          code: errors.first,
          message: errors.join(', '),
        );
      }
      await ref.read(remoteRepositoryProvider).save(remote);
      ref.invalidate(remotesProvider);
      AppLogger.instance.info('ui', 'remote.saved', {
        'remoteId': _id,
        'kind': remote.kind.name,
      });
      if (mounted) context.pop(remote);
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
      final RemoteCapabilities caps;
      if (_kind == RemoteKind.lan) {
        // 局域网：按当前配对码走一次真实的寻找+配对，验证设备在线且配对码正确。
        final cfg = _buildRemote();
        final service = ref.read(remoteServiceProvider);
        final preflight = service is RemotePreflight
            ? service as RemotePreflight
            : null;
        if (preflight != null) {
          await preflight.prepare(cfg, forcePair: true);
        }
        caps = await service.capabilities(cfg);
        _trusted = true;
        AppLogger.instance.info('ui', 'remote.lan.test.ok', {
          'remoteId': _id,
          'canWrite': caps.canWrite,
        });
      } else {
        // 没填就用已保存的那份（密文解出来的），不再有别的凭据来源。
        final password = _password.text.isNotEmpty
            ? _password.text
            : (widget.initial?.webdav?.password ?? '');
        caps = await ref
            .read(webdavRemoteServiceProvider)
            .probeDirect(
              WebDavConfig(
                baseUrl: _url.text.trim(),
                username: _username.text.trim(),
                password: password,
              ),
            );
        AppLogger.instance.info('ui', 'remote.test.ok', {
          'url': _url.text.trim(),
          'canWrite': caps.canWrite,
          'ocChecksum': caps.ocChecksum,
        });
      }
      await ref.read(remoteHealthProvider).markAvailable(_id, DateTime.now());
      ref.invalidate(remoteLastSeenProvider(_id));
      if (!mounted) return;
      // 成功静默：下面的能力摘要卡片已经把探测结果摆出来了。
      setState(() => _caps = caps);
    } on AppError catch (error, stack) {
      final code = error.code ?? '';
      final detail = error.message?.trim() ?? '';
      AppLogger.instance.exception('ui', 'remote.test.failed', error, stack, {
        'kind': _kind.name,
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
    final liveDevices = _kind == RemoteKind.lan
        ? ref.watch(lanDevicesProvider).asData?.value ?? const <LanDevice>[]
        : const <LanDevice>[];
    final lanChoices = _kind == RemoteKind.lan
        ? _lanChoices(liveDevices)
        : const <_LanChoice>[];
    final selectedLanFp =
        _lanChoice != null &&
            lanChoices.any((c) => c.fingerprint == _lanChoice!.fingerprint)
        ? _lanChoice!.fingerprint
        : null;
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
              icon: Icons.tune,
              label: l10n.remoteKindLabel,
              child: SegmentedButton<RemoteKind>(
                key: const Key('remote-editor-kind'),
                segments: [
                  ButtonSegment(
                    value: RemoteKind.webdav,
                    icon: const Icon(Icons.cloud_outlined),
                    label: Text(l10n.remoteKindWebdav),
                  ),
                  ButtonSegment(
                    value: RemoteKind.lan,
                    icon: const Icon(Icons.lan_outlined),
                    label: Text(l10n.remoteKindLan),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: _busy
                    ? null
                    : (values) {
                        if (values.isNotEmpty) _setKind(values.first);
                      },
              ),
            ),
            const SizedBox(height: 20),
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
            if (_kind == RemoteKind.webdav) ...[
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
            ] else ...[
              const SizedBox(height: 20),
              _LabeledField(
                icon: Icons.lan_outlined,
                label: l10n.lanSelectDeviceLabel,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'remote-editor-lan-device-${selectedLanFp ?? ''}',
                  ),
                  initialValue: selectedLanFp,
                  isExpanded: true,
                  decoration: InputDecoration(
                    isDense: true,
                    helperText: lanChoices.isEmpty ? l10n.lanDeviceEmpty : null,
                  ),
                  items: [
                    for (final choice in lanChoices)
                      DropdownMenuItem(
                        value: choice.fingerprint,
                        child: Text(
                          choice.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (fp) {
                          if (fp == null) return;
                          _selectLan(
                            lanChoices
                                .where((c) => c.fingerprint == fp)
                                .firstOrNull,
                          );
                        },
                  validator: (value) => (value == null || value.isEmpty)
                      ? l10n.lanDeviceRequired
                      : null,
                ),
              ),
              const SizedBox(height: 20),
              _LabeledField(
                icon: Icons.key_outlined,
                label: l10n.lanPairingCodeLabel,
                child: TextFormField(
                  key: const Key('remote-editor-lan-code'),
                  controller: _pairingCode,
                  maxLength: lanPairingCodeMaxLength,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    isDense: true,
                    helperText: l10n.lanPairingCodeHelper,
                    counterText: '',
                  ),
                  validator: (value) {
                    final text = (value ?? '').trim();
                    if (text.isEmpty) return l10n.lanPairingCodeRequired;
                    if (!isValidPairingCode(text)) {
                      return l10n.lanPairingCodeInvalid;
                    }
                    return null;
                  },
                  onChanged: (_) {
                    if (_trusted || _caps != null) {
                      setState(() {
                        _trusted = false;
                        _caps = null;
                      });
                    }
                  },
                ),
              ),
            ],
            const SizedBox(height: 20),
            OutlinedButton.icon(
              key: const Key('remote-editor-test'),
              onPressed: _busy ? null : _testConnection,
              icon: _testing
                  ? const ButtonSpinner(size: 16)
                  : Icon(
                      _kind == RemoteKind.lan
                          ? Icons.lan_outlined
                          : Icons.cloud_done_outlined,
                    ),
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

class _LanChoice {
  const _LanChoice({
    required this.fingerprint,
    required this.label,
    this.host,
    this.port,
    this.protocol = 1,
  });

  factory _LanChoice.fromDevice(LanDevice device) => _LanChoice(
    fingerprint: device.fingerprint.trim(),
    label: device.alias.trim().isEmpty
        ? device.fingerprint.trim()
        : device.alias.trim(),
    host: device.host,
    port: device.port,
    protocol: device.protocol,
  );

  factory _LanChoice.fromConfig(LanRemoteConfig lan, String fallbackName) =>
      _LanChoice(
        fingerprint: lan.fingerprint.trim(),
        label: lan.alias.trim().isNotEmpty
            ? lan.alias.trim()
            : (fallbackName.trim().isNotEmpty
                  ? fallbackName.trim()
                  : lan.fingerprint.trim()),
        host: lan.host,
        port: lan.port,
        protocol: lan.protocol,
      );

  final String fingerprint;
  final String label;
  final String? host;
  final int? port;
  final int protocol;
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
