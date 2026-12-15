import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/security/local_field_codec.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/button_spinner.dart';
import '../../../data/lan/pairing.dart';
import '../../../data/lan/protocol.dart';
import '../../../data/services/target_resolver.dart';
import '../../../domain/models/lan_device.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/services/remote_service.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/path_picker.dart';
import 'task_labels.dart';

class TaskEditorPage extends ConsumerStatefulWidget {
  const TaskEditorPage({super.key, this.initial});

  final Task? initial;

  @override
  ConsumerState<TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends ConsumerState<TaskEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _localPath;
  late final TextEditingController _remotePath;
  late final TextEditingController _pairingCode;

  late SyncDirection _direction;
  String? _remoteId;
  bool _saving = false;
  bool _pairingObscure = true;

  /// 本次编辑中从在线发现列表选中的设备快照（设备随后离线时仍能显示在下拉里）。
  _LanOption? _selectedLanOption;

  /// 本次编辑里用当前配对码成功浏览过的设备指纹（用于 trusted 标记）。
  String? _lanVerifiedFingerprint;

  Task? get _initial => widget.initial;

  @override
  void initState() {
    super.initState();
    final initial = _initial;
    _name = TextEditingController(text: initial?.name ?? '');
    _description = TextEditingController(text: initial?.description ?? '');
    _localPath = TextEditingController(text: initial?.local.path ?? '');
    _remotePath = TextEditingController(text: initial?.remote.path ?? '');
    _pairingCode = TextEditingController();
    _direction = initial?.direction ?? SyncDirection.localToRemoteSync;
    _remoteId = switch (initial?.remote) {
      WebDavTarget(:final remoteId) => remoteId,
      LanTarget(:final deviceId) => deviceId,
      LocalTarget() => localRemoteId,
      null => null,
    };
    if (initial?.remote is LanTarget) {
      // 编辑局域网任务：设备档案里保存过配对码就回填（仍以圆点遮挡）。
      Future.microtask(() async {
        List<RemoteConfig> remotes;
        try {
          remotes = await ref.read(remotesProvider.future);
        } on Object {
          remotes = const <RemoteConfig>[];
        }
        if (!mounted) return;
        final saved = _findSavedLan(remotes, _remoteId);
        final code = saved?.lan?.pairingCode ?? '';
        if (code.isNotEmpty && _pairingCode.text.isEmpty) {
          _pairingCode.text = code;
          if (saved?.lan?.trusted == true) {
            _lanVerifiedFingerprint = saved?.lan?.fingerprint;
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _localPath.dispose();
    _remotePath.dispose();
    _pairingCode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final remotesAsync = ref.watch(remotesProvider);
    final liveDevices =
        ref.watch(lanDevicesProvider).asData?.value ?? const <LanDevice>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(_initial == null ? l10n.newSyncTask : l10n.editSyncTask),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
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
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: l10n.nameLabel),
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return l10n.nameRequired;
                if (text.runes.length > 40) return l10n.nameTooLong;
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _description,
              decoration: InputDecoration(labelText: l10n.descriptionLabel),
              maxLines: 2,
              validator: (value) => (value ?? '').runes.length > 200
                  ? l10n.descriptionTooLong
                  : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<SyncDirection>(
              initialValue: _direction,
              decoration: InputDecoration(labelText: l10n.directionLabel),
              items: [
                for (final direction in SyncDirection.values)
                  DropdownMenuItem(
                    value: direction,
                    child: Text(directionLabel(l10n, direction)),
                  ),
              ],
              onChanged: (value) => setState(() => _direction = value!),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('task-local-path'),
              controller: _localPath,
              readOnly: true,
              onTap: _pickLocalPath,
              decoration: InputDecoration(
                labelText: l10n.localPathLabel,
                suffixIcon: const Icon(Icons.folder_open),
              ),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? l10n.localPathRequired : null,
            ),
            const SizedBox(height: 16),
            remotesAsync.when(
              loading: () => const LinearProgressIndicator(),
              error: (error, _) => Text(
                l10n.loadFailed,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              data: (remotes) =>
                  _buildRemoteSection(context, l10n, remotes, liveDevices),
            ),
            const SizedBox(height: 16),
            // 并发/分段已按需求迁到「我的 → 设置 → 传输」，与任务解绑：
            // 同一个远端不该被十个任务用十种并发去压。
            FilledButton(
              onPressed: _saving ? null : _save,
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
          ],
        ),
      ),
    );
  }

  Widget _buildRemoteSection(
    BuildContext context,
    AppLocalizations l10n,
    List<RemoteConfig> remotes,
    List<LanDevice> liveDevices,
  ) {
    final options = _buildLanOptions(remotes, liveDevices);
    var selectedLan = _resolveSelectedLan(options, _remoteId);
    if (selectedLan == null &&
        _remoteId != null &&
        _selectedLanOption?.id == _remoteId) {
      // 选中的在线设备在编辑途中离线了：保留该项（显示为离线），不让下拉值失效。
      selectedLan = _selectedLanOption;
      options.add(selectedLan!);
    }
    final webdavRemotes = [
      for (final remote in remotes)
        if (remote.kind == RemoteKind.webdav) remote,
    ];
    final onlineOptions = [
      for (final option in options)
        if (option.online) option,
    ];
    final offlineOptions = [
      for (final option in options)
        if (!option.online) option,
    ];
    final validIds = <String>{
      localRemoteId,
      for (final remote in webdavRemotes) remote.id,
      for (final option in options) option.id,
    };
    final isLan = selectedLan != null && _remoteId != localRemoteId;
    final isLocal = _remoteId == localRemoteId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: const Key('task-device'),
          initialValue: _remoteId != null && validIds.contains(_remoteId)
              ? _remoteId
              : null,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: l10n.remoteLabel,
            helperText:
                (remotes.isEmpty &&
                    onlineOptions.isEmpty &&
                    offlineOptions.isEmpty)
                ? l10n.remoteEmptyHint
                : null,
          ),
          items: [
            DropdownMenuItem(
              value: localRemoteId,
              child: Row(
                children: [
                  const Icon(Icons.phone_android, size: 18),
                  const SizedBox(width: 8),
                  Text(l10n.deviceGroupLocal),
                ],
              ),
            ),
            if (webdavRemotes.isNotEmpty)
              _groupHeader('__group_webdav', l10n.deviceGroupRemote),
            for (final remote in webdavRemotes)
              DropdownMenuItem(value: remote.id, child: Text(remote.name)),
            if (onlineOptions.isNotEmpty)
              _groupHeader('__group_lan_online', l10n.deviceGroupLanOnline),
            for (final option in onlineOptions)
              DropdownMenuItem(
                value: option.id,
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        option.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            if (offlineOptions.isNotEmpty)
              _groupHeader('__group_lan_offline', l10n.deviceGroupLanSaved),
            for (final option in offlineOptions)
              DropdownMenuItem(
                value: option.id,
                child: Text(
                  '${option.label} · ${l10n.lanDeviceOffline}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            final previousId = _remoteId;
            final previous = _selectedRemoteKind(remotes, options, previousId);
            final nextLan = options.where((o) => o.id == value).firstOrNull;
            final RemoteKind nextKind;
            if (value == localRemoteId) {
              nextKind = RemoteKind.local;
            } else if (nextLan != null) {
              nextKind = RemoteKind.lan;
            } else {
              nextKind = RemoteKind.webdav;
            }
            setState(() {
              _remoteId = value;
              if (nextKind == RemoteKind.lan && nextLan != null) {
                _selectedLanOption = nextLan;
                _pairingCode.text = nextLan.saved?.lan?.pairingCode ?? '';
                _lanVerifiedFingerprint = nextLan.saved?.lan?.trusted == true
                    ? nextLan.fingerprint
                    : null;
              } else {
                _selectedLanOption = null;
                _pairingCode.clear();
                _lanVerifiedFingerprint = null;
              }
              // 相对路径与绝对路径不通用；换设备类型或换局域网设备时清掉旧值。
              final deviceChanged =
                  nextKind == RemoteKind.lan && value != previousId;
              if (nextKind != previous || deviceChanged) _remotePath.clear();
            });
          },
          validator: (value) => value == null ? l10n.remoteRequired : null,
        ),
        const SizedBox(height: 12),
        if (isLan) ...[
          TextFormField(
            key: const Key('task-lan-pairing-code'),
            controller: _pairingCode,
            obscureText: _pairingObscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.lanPairingCodeLabel,
              helperText: l10n.lanPairingCodeHelper,
              suffixIcon: IconButton(
                key: const Key('task-lan-pairing-toggle'),
                icon: Icon(
                  _pairingObscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                tooltip: _pairingObscure
                    ? l10n.lanShowPairingCode
                    : l10n.lanHidePairingCode,
                onPressed: () =>
                    setState(() => _pairingObscure = !_pairingObscure),
              ),
            ),
            validator: (value) {
              final text = (value ?? '').trim();
              if (text.isEmpty) return l10n.lanPairingCodeRequired;
              if (!isValidPairingCode(text)) {
                return l10n.lanPairingCodeInvalid;
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
        ],
        TextFormField(
          key: const Key('task-remote-path'),
          controller: _remotePath,
          readOnly: true,
          onTap: () => _pickRemotePath(remotes, options),
          decoration: InputDecoration(
            labelText: isLocal
                ? l10n.localTargetPathLabel
                : l10n.remotePathLabel,
            helperText: isLan ? l10n.lanTargetPathHelper : null,
            suffixIcon: const Icon(Icons.folder_open),
          ),
          validator: _validateRemotePath,
        ),
      ],
    );
  }

  /// 下拉里的分组标题：不可选中，只用来分区。
  DropdownMenuItem<String> _groupHeader(String value, String text) =>
      DropdownMenuItem(
        value: value,
        enabled: false,
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );

  RemoteKind? _selectedRemoteKind(
    List<RemoteConfig> remotes,
    List<_LanOption> options,
    String? id,
  ) {
    if (id == null) return null;
    if (id == localRemoteId) return RemoteKind.local;
    if (options.any((o) => o.id == id)) return RemoteKind.lan;
    for (final remote in remotes) {
      if (remote.id == id) return remote.kind;
    }
    return null;
  }

  static bool _isAbsolutePath(String path) {
    final raw = path.trim().replaceAll('\\', '/');
    return raw.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(raw);
  }

  /// 本地目标要绝对目录；远端目标要相对路径（可以为空，表示设备根）。
  String? _validateRemotePath(String? value) {
    final l10n = AppLocalizations.of(context)!;
    final text = (value ?? '').trim();
    if (_remoteId == localRemoteId) {
      if (text.isEmpty) return l10n.localTargetPathRequired;
      return _isAbsolutePath(text) ? null : l10n.invalidAbsolutePath;
    }
    if (text.isEmpty) return null;
    return PathUtils.validateRelative(text) == null
        ? null
        : l10n.invalidRelativePath;
  }

  Future<void> _pickLocalPath() {
    AppLogger.instance.debug('ui', 'task.pickLocal', {
      'current': _localPath.text,
    });
    return _pickFolderInto(_localPath);
  }

  Future<void> _pickRemotePath(
    List<RemoteConfig> remotes,
    List<_LanOption> options,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final id = _remoteId;
    if (id == null) {
      _notify(l10n.remoteRequired);
      return;
    }
    if (id == localRemoteId) {
      await _pickFolderInto(_remotePath);
      return;
    }
    final lanOption = _resolveSelectedLan(options, id);
    if (lanOption != null) {
      await _pickLanPath(lanOption, l10n);
      return;
    }
    RemoteConfig? remote;
    for (final candidate in remotes) {
      if (candidate.id == id) {
        remote = candidate;
        break;
      }
    }
    if (remote == null) return;
    final picked = await ref
        .read(pathPickerProvider)
        .pickRemoteDirectory(
          context,
          remote: remote,
          initial: _remotePath.text,
        );
    if (picked != null && mounted) {
      setState(() => _remotePath.text = picked);
    }
  }

  Future<void> _pickLanPath(_LanOption option, AppLocalizations l10n) async {
    // 保留用户输入原大小写；只有协议派生时才做大写/去分隔符归一化。
    final code = _pairingCode.text.trim();
    if (code.isEmpty) {
      _notify(l10n.lanPairingCodeRequired);
      return;
    }
    if (!isValidPairingCode(code)) {
      _notify(l10n.lanPairingCodeInvalid);
      return;
    }
    final remote = _lanRemoteConfig(option, code);
    final service = ref.read(remoteServiceProvider);
    final preflight = service is RemotePreflight
        ? service as RemotePreflight
        : null;
    try {
      // 先用刚填的配对码寻找+配对；期间弹出不可关闭的加载界面。
      if (preflight != null) {
        await _runWithPathLoading(
          l10n.remoteFolderLoading,
          () => preflight.prepare(remote),
        );
      }
      if (!mounted) return;
      final picked = await ref
          .read(pathPickerProvider)
          .pickRemoteDirectory(
            context,
            remote: remote,
            initial: _remotePath.text,
          );
      if (picked != null && mounted) {
        setState(() {
          _remotePath.text = picked;
          _selectedLanOption = option;
          _lanVerifiedFingerprint = option.fingerprint;
        });
      }
    } on AppError catch (error, stack) {
      AppLogger.instance.exception('ui', 'task.lanBrowseFailed', error, stack, {
        'code': error.code ?? '',
      });
      if (mounted) _showLanError(error, option, l10n);
    }
  }

  /// 连接/配对期间显示不可关闭的加载弹窗，结束后自动关闭。
  Future<T> _runWithPathLoading<T>(
    String message,
    Future<T> Function() action,
  ) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            key: const Key('task-lan-path-loading'),
            content: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(width: 16),
                Flexible(child: Text(message)),
              ],
            ),
          ),
        ),
      ),
    );
    try {
      return await action();
    } finally {
      if (navigator.mounted) navigator.pop();
    }
  }

  RemoteConfig _lanRemoteConfig(
    _LanOption option,
    String code, {
    bool forceReseal = false,
  }) {
    final saved = option.saved;
    final live = option.live;
    final sameCode =
        saved?.lan?.hasPairingCode == true &&
        normalizePairingCode(saved!.lan!.pairingCode) ==
            normalizePairingCode(code);
    final sealed = !forceReseal && sameCode
        ? saved.lan!.pairingCodeSealed
        : sealField(code);
    return RemoteConfig(
      id: option.id,
      name: option.stableName,
      kind: RemoteKind.lan,
      lan: LanRemoteConfig(
        fingerprint: option.fingerprint,
        alias: live?.alias ?? saved?.lan?.alias ?? option.label,
        host: live?.host ?? saved?.lan?.host,
        port: live?.port ?? saved?.lan?.port,
        trusted:
            (saved?.lan?.trusted ?? false) ||
            _lanVerifiedFingerprint == option.fingerprint,
        protocol: live?.protocol ?? saved?.lan?.protocol ?? 1,
        pairingCodeSealed: sealed,
      ),
    );
  }

  void _showLanError(AppError error, _LanOption option, AppLocalizations l10n) {
    final code = error.code ?? '';
    final name = option.label;
    final message = switch (code) {
      lanErrDeviceNotFound => l10n.lanDeviceNotFound(name),
      lanErrIdentityChanged => l10n.lanDeviceIdentityChanged(name),
      lanErrPairingInvalid || lanErrTokenInvalid => l10n.lanPairingFailed,
      lanErrPairingLocked => l10n.lanPairingLocked(
        error.retryAfter?.inSeconds ?? 60,
      ),
      lanErrTlsFingerprintMismatch => l10n.lanTlsMismatch,
      lanErrProtocolUnsupported => l10n.lanProtocolUnsupported,
      lanErrTargetBusy => l10n.lanTargetBusy,
      lanErrDiskFull => l10n.lanDiskFull,
      lanErrPathNotFound || lanErrPathOutsideRoot => l10n.lanPathNotFound,
      lanErrPairingCodeMissing => l10n.lanPairingCodeRequired,
      _ => error.message ?? l10n.remoteActionFailed(code),
    };
    _notify(message, kind: AppAlertKind.warning);
  }

  Future<void> _pickFolderInto(TextEditingController controller) async {
    final l10n = AppLocalizations.of(context)!;
    final initial = controller.text.trim();
    try {
      final picked = await ref
          .read(pathPickerProvider)
          .pickLocalDirectory(initial: initial.isEmpty ? null : initial);
      if (picked != null && mounted) {
        setState(() => controller.text = picked);
      }
    } on PathPickerUnavailable {
      if (mounted) _notify(l10n.pathPickerUnavailable);
    }
  }

  /// 校验/前置条件类提示走对话框，默认按「提示」样式，失败传 [AppAlertKind.error]。
  void _notify(String message, {AppAlertKind kind = AppAlertKind.warning}) {
    showAppAlert(context, message, kind: kind);
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    AppLogger.instance.info('ui', 'task.save.tap', {
      'editing': _initial != null,
      'taskId': _initial?.id ?? '',
      'direction': _direction.name,
    });
    if (!(_formKey.currentState?.validate() ?? false)) {
      AppLogger.instance.warn('ui', 'task.save.invalid', {
        'name': _name.text,
        'local': _localPath.text,
        'remote': _remotePath.text,
      });
      return;
    }
    final remotes =
        ref.read(remotesProvider).asData?.value ?? const <RemoteConfig>[];
    final liveDevices =
        ref.read(lanDevicesProvider).asData?.value ?? const <LanDevice>[];
    final options = _buildLanOptions(remotes, liveDevices);
    final fallback = _selectedLanOption;
    if (_remoteId != null &&
        fallback?.id == _remoteId &&
        _resolveSelectedLan(options, _remoteId) == null) {
      options.add(fallback!);
    }
    final path = _remotePath.text.trim();
    final RemoteTarget remote;
    var savedLanRow = false;
    if (_remoteId == localRemoteId) {
      // 本地设备没有设备行，目标目录就写在目标路径里。
      remote = LocalTarget(path: path);
    } else {
      final lanOption = _resolveSelectedLan(options, _remoteId);
      if (lanOption != null) {
        final code = _pairingCode.text.trim();
        if (code.isEmpty) {
          _notify(l10n.lanPairingCodeRequired);
          return;
        }
        if (!isValidPairingCode(code)) {
          _notify(l10n.lanPairingCodeInvalid);
          return;
        }
        final saved =
            lanOption.saved ??
            _findSavedLanByFingerprint(remotes, lanOption.fingerprint);
        final remoteId = saved?.id ?? 'lan:${lanOption.fingerprint}';
        final stableName = (saved?.name.trim().isNotEmpty ?? false)
            ? saved!.name.trim()
            : lanOption.stableName;
        final nextRow = _lanRemoteConfig(lanOption, code);
        final deviceRow = RemoteConfig(
          id: remoteId,
          name: stableName,
          kind: RemoteKind.lan,
          lan: nextRow.lan,
        );
        final errors = deviceRow.validate();
        if (errors.isNotEmpty) {
          throw AppError(
            AppErrorCategory.config,
            code: errors.first,
            message: errors.join(', '),
          );
        }
        try {
          if (saved == null ||
              jsonEncode(saved.toJson()) != jsonEncode(deviceRow.toJson())) {
            await ref.read(remoteRepositoryProvider).save(deviceRow);
            savedLanRow = true;
          }
        } on AppError catch (error, stack) {
          AppLogger.instance.exception(
            'ui',
            'task.lanDevice.saveFailed',
            error,
            stack,
            {'code': error.code ?? ''},
          );
          if (mounted) {
            _notify(
              l10n.saveFailed(error.code ?? ''),
              kind: AppAlertKind.error,
            );
          }
          return;
        }
        remote = LanTarget(deviceId: remoteId, path: path);
      } else {
        RemoteConfig? selected;
        for (final candidate in remotes) {
          if (candidate.id == _remoteId) {
            selected = candidate;
            break;
          }
        }
        if (selected == null) return;
        remote = selected.kind == RemoteKind.webdav
            ? WebDavTarget(remoteId: selected.id, path: path)
            : LanTarget(deviceId: selected.id, path: path);
      }
    }
    final localPath = _localPath.text.trim();
    final now = DateTime.now();
    final draft = Task(
      id: _initial?.id ?? '',
      name: _name.text.trim(),
      description: _description.text.trim(),
      direction: _direction,
      // 同步任务只做同步：压缩已经独立成「压缩」分类。
      mode: TransferMode.direct,
      // 同步任务固定按内容指纹（MD5）判定，不再提供校验方式选择。
      checksum: syncChecksumPolicy,
      local: _initial?.local.kind == LocalRootKind.saf
          ? LocalRoot.saf(localPath)
          : LocalRoot.path(localPath),
      remote: remote,
      deleteGuardEnabled: _initial?.deleteGuardEnabled ?? true,
      maxDelete: _initial?.maxDelete ?? 500,
      modifyWindow: _initial?.modifyWindow ?? const Duration(seconds: 1),
      createdAt: _initial?.createdAt ?? now,
      updatedAt: now,
    );

    setState(() => _saving = true);
    try {
      final service = ref.read(taskServiceProvider);
      if (_initial == null) {
        await service.create(draft);
      } else {
        await service.update(draft);
      }
      ref.invalidate(tasksProvider);
      if (savedLanRow) ref.invalidate(remotesProvider);
      if (mounted) {
        context.pop();
      }
    } on AppError catch (error, stack) {
      AppLogger.instance.exception('ui', 'task.save.failed', error, stack, {
        'code': error.code ?? '',
        'message': error.message ?? '',
        'name': draft.name,
        'local': draft.local.path,
        'remote': '${draft.remote.kind.name}:${draft.remote.path}',
      });
      if (mounted) {
        _notify(l10n.saveFailed(error.code ?? ''), kind: AppAlertKind.error);
      }
    } on Object catch (error, stack) {
      AppLogger.instance.exception('ui', 'task.save.crashed', error, stack);
      rethrow;
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }
}

/// 下拉里的一个局域网设备项：在线发现的、已保存离线的、或两者合并（同一指纹）。
class _LanOption {
  const _LanOption({
    required this.id,
    required this.label,
    required this.stableName,
    required this.fingerprint,
    this.live,
    this.saved,
  });

  final String id;

  /// 当前实时展示名（在线时取公告名，离线时取档案名）。
  final String label;

  /// 发送端保存的稳定名称（不跟接收端改名自动变，用于快照身份）。
  final String stableName;
  final String fingerprint;
  final LanDevice? live;
  final RemoteConfig? saved;

  bool get online => live != null;
}

List<_LanOption> _buildLanOptions(
  List<RemoteConfig> remotes,
  List<LanDevice> liveDevices,
) {
  final savedLan = [
    for (final remote in remotes)
      if (remote.kind == RemoteKind.lan &&
          (remote.lan?.fingerprint.trim().isNotEmpty ?? false))
        remote,
  ];
  final options = <_LanOption>[];
  final seen = <String>{};
  for (final device in liveDevices) {
    final fp = device.fingerprint.trim();
    if (fp.isEmpty || !seen.add(fp)) continue;
    RemoteConfig? saved;
    for (final row in savedLan) {
      if (row.lan?.fingerprint.trim() == fp) {
        saved = row;
        break;
      }
    }
    final stable = (saved?.name.trim().isNotEmpty ?? false)
        ? saved!.name.trim()
        : device.alias;
    options.add(
      _LanOption(
        id: saved?.id ?? 'lan:$fp',
        label: device.alias,
        stableName: stable,
        fingerprint: fp,
        live: device,
        saved: saved,
      ),
    );
  }
  for (final row in savedLan) {
    final fp = row.lan!.fingerprint.trim();
    if (!seen.add(fp)) continue;
    options.add(
      _LanOption(
        id: row.id,
        label: row.name,
        stableName: row.name,
        fingerprint: fp,
        saved: row,
      ),
    );
  }
  return options;
}

_LanOption? _resolveSelectedLan(List<_LanOption> options, String? id) {
  if (id == null) return null;
  for (final option in options) {
    if (option.id == id) return option;
  }
  return null;
}

RemoteConfig? _findSavedLan(List<RemoteConfig> remotes, String? id) {
  if (id == null) return null;
  for (final remote in remotes) {
    if (remote.kind == RemoteKind.lan && remote.id == id) return remote;
  }
  return null;
}

RemoteConfig? _findSavedLanByFingerprint(
  List<RemoteConfig> remotes,
  String fingerprint,
) {
  for (final remote in remotes) {
    if (remote.kind == RemoteKind.lan &&
        remote.lan?.fingerprint.trim() == fingerprint) {
      return remote;
    }
  }
  return null;
}
