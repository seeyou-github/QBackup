import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/services/target_resolver.dart';
import '../../../data/verify/matrix.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/compress_config.dart';
import '../../../domain/models/task.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../profile/application/verify_mode_controller.dart';
import '../../compress_settings/presentation/compress_settings_page.dart';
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

  late SyncDirection _direction;
  late TransferMode _mode;
  late ChecksumPolicy _checksum;
  late int _upload;
  late int _download;
  String? _remoteId;
  CompressConfig? _compress;
  bool _saving = false;

  Task? get _initial => widget.initial;

  @override
  void initState() {
    super.initState();
    final initial = _initial;
    _name = TextEditingController(text: initial?.name ?? '');
    _description = TextEditingController(text: initial?.description ?? '');
    _localPath = TextEditingController(text: initial?.local.path ?? '');
    _remotePath = TextEditingController(text: initial?.remote.path ?? '');
    _direction = initial?.direction ?? SyncDirection.localToRemoteSync;
    _mode = initial?.mode ?? TransferMode.direct;
    _checksum = initial?.checksum ?? ChecksumPolicy.size;
    // 新建任务的并发默认取 Concurrency 的出厂值；已保存任务用自身配置。
    const defaults = Concurrency();
    _upload = initial?.concurrency.upload ?? defaults.upload;
    _download = initial?.concurrency.download ?? defaults.download;
    _compress = initial?.compress;
    _remoteId = switch (initial?.remote) {
      WebDavTarget(:final remoteId) => remoteId,
      LanTarget(:final deviceId) => deviceId,
      LocalTarget() => localRemoteId,
      null => null,
    };
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _localPath.dispose();
    _remotePath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final remotesAsync = ref.watch(remotesProvider);
    final verifyMode = ref.watch(verifyModeProvider).value ?? VerifyMode.fast;

    return Scaffold(
      appBar: AppBar(
        title: Text(_initial == null ? l10n.newTask : l10n.editTask),
        actions: [
          TextButton(onPressed: _saving ? null : _save, child: Text(l10n.save)),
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
            DropdownButtonFormField<ChecksumPolicy>(
              initialValue: _checksum,
              decoration: InputDecoration(labelText: l10n.checksumLabel),
              items: [
                for (final policy in ChecksumPolicy.values)
                  DropdownMenuItem(
                    value: policy,
                    child: Text(checksumLabel(l10n, policy)),
                  ),
              ],
              onChanged: (value) => setState(() => _checksum = value!),
            ),
            if (_checksum == ChecksumPolicy.sha256)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.checksumSha256Hint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            // 校验与并发从「我的」迁到这里：跟着任务一起配，改完就能看到效果。
            SwitchListTile(
              key: const Key('task-verify-strict'),
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.verified_outlined),
              title: Text(l10n.verifyStrictTitle),
              subtitle: Text(l10n.verifyStrictHint),
              value: verifyMode == VerifyMode.strict,
              onChanged: (on) => ref
                  .read(verifyModeProvider.notifier)
                  .set(on ? VerifyMode.strict : VerifyMode.fast),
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
              onChanged: (value) => setState(() {
                _direction = value!;
                if (_direction.isRemoteToLocal) {
                  _mode = TransferMode.direct;
                }
              }),
            ),
            const SizedBox(height: 16),
            SegmentedButton<TransferMode>(
              segments: [
                ButtonSegment(
                  value: TransferMode.direct,
                  label: Text(l10n.modeDirect),
                ),
                ButtonSegment(
                  value: TransferMode.compress,
                  label: Text(l10n.modeCompress),
                  // 压缩只支持「本地→远端」方向，反向时置灰。
                  enabled: !_direction.isRemoteToLocal,
                ),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (selection) =>
                  setState(() => _mode = selection.first),
            ),
            if (_direction.isRemoteToLocal)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.modeCompressUnavailable,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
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
            // 压缩参数是新任务也能配的：切到压缩模式就露出入口，
            // 没配过时提示先去设置，而不是把模式整个禁掉。
            if (_mode == TransferMode.compress) ...[
              const SizedBox(height: 12),
              ListTile(
                key: const Key('open-compress-settings'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.archive_outlined),
                title: Text(l10n.compressSettings),
                subtitle: Text(
                  _compress == null
                      ? l10n.compressSettingsRequired
                      : l10n.compressSelectedRoots(
                          _compress!.roots
                              .where((root) => root.selected)
                              .length,
                        ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openCompressSettings,
              ),
            ],
            const SizedBox(height: 16),
            remotesAsync.when(
              loading: () => const LinearProgressIndicator(),
              error: (error, _) => Text(
                l10n.loadFailed,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              data: (remotes) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    key: const Key('task-device'),
                    initialValue:
                        _remoteId == localRemoteId ||
                            remotes.any((remote) => remote.id == _remoteId)
                        ? _remoteId
                        : null,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: l10n.remoteLabel,
                      helperText: remotes.isEmpty ? l10n.remoteEmptyHint : null,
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
                      _groupHeader(l10n.deviceGroupRemote),
                      for (final remote in remotes)
                        DropdownMenuItem(
                          value: remote.id,
                          child: Text(remote.name),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      final switchedKind =
                          (value == localRemoteId) != _isLocalTarget;
                      setState(() {
                        _remoteId = value;
                        // 相对路径与绝对路径不通用，换设备类型时清掉旧值。
                        if (switchedKind) _remotePath.clear();
                      });
                    },
                    validator: (value) =>
                        value == null ? l10n.remoteRequired : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('task-remote-path'),
                    controller: _remotePath,
                    readOnly: true,
                    onTap: _pickRemotePath,
                    decoration: InputDecoration(
                      labelText: _isLocalTarget
                          ? l10n.localTargetPathLabel
                          : l10n.remotePathLabel,
                      suffixIcon: const Icon(Icons.folder_open),
                    ),
                    validator: _validateRemotePath,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _upload,
                    decoration: InputDecoration(
                      labelText:
                          '${l10n.concurrencyLabel} · ${l10n.uploadConcurrencyLabel}',
                    ),
                    items: _concurrencyItems(),
                    onChanged: (value) => setState(() => _upload = value!),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _download,
                    decoration: InputDecoration(
                      labelText:
                          '${l10n.concurrencyLabel} · ${l10n.downloadConcurrencyLabel}',
                    ),
                    items: _concurrencyItems(),
                    onChanged: (value) => setState(() => _download = value!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(l10n.save),
            ),
          ],
        ),
      ),
    );
  }

  List<DropdownMenuItem<int>> _concurrencyItems() => [
    for (var value = Concurrency.min; value <= Concurrency.max; value++)
      DropdownMenuItem(value: value, child: Text('$value')),
  ];

  bool get _isLocalTarget => _remoteId == localRemoteId;

  /// 下拉里的分组标题：不可选中，只用来分区。
  DropdownMenuItem<String> _groupHeader(String text) => DropdownMenuItem(
    value: '__group_$text',
    enabled: false,
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  static bool _isAbsolutePath(String path) {
    final raw = path.trim().replaceAll('\\', '/');
    return raw.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(raw);
  }

  /// 本地目标要绝对目录；远端目标要相对路径（可以为空，表示设备根）。
  String? _validateRemotePath(String? value) {
    final l10n = AppLocalizations.of(context)!;
    final text = (value ?? '').trim();
    if (_isLocalTarget) {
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

  Future<void> _pickRemotePath() async {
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
    final remotes =
        ref.read(remotesProvider).asData?.value ?? const <RemoteConfig>[];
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

  void _notify(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openCompressSettings() async {
    final l10n = AppLocalizations.of(context)!;
    AppLogger.instance.debug('ui', 'task.compressSettings.open', {
      'local': _localPath.text,
      'configured': _compress != null,
    });
    final localPath = _localPath.text.trim();
    if (localPath.isEmpty) {
      _notify(l10n.localPathRequired);
      return;
    }
    final result = await context.push<CompressConfig>(
      '/tasks/compress-settings',
      extra: CompressSettingsArgs(localPath: localPath, initial: _compress),
    );
    if (result != null && mounted) {
      setState(() => _compress = result);
    }
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    AppLogger.instance.info('ui', 'task.save.tap', {
      'editing': _initial != null,
      'taskId': _initial?.id ?? '',
      'mode': _mode.name,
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
    if (_mode == TransferMode.compress && _compress == null) {
      _notify(l10n.compressSettingsRequired);
      return;
    }
    final path = _remotePath.text.trim();
    final RemoteTarget remote;
    if (_remoteId == localRemoteId) {
      // 本地设备没有设备行，目标目录就写在目标路径里。
      remote = LocalTarget(path: path);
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
    final localPath = _localPath.text.trim();
    final now = DateTime.now();
    final draft = Task(
      id: _initial?.id ?? '',
      name: _name.text.trim(),
      description: _description.text.trim(),
      direction: _direction,
      mode: _mode,
      checksum: _checksum,
      local: _initial?.local.kind == LocalRootKind.saf
          ? LocalRoot.saf(localPath)
          : LocalRoot.path(localPath),
      compress: _compress,
      remote: remote,
      concurrency: Concurrency(upload: _upload, download: _download),
      deleteGuardEnabled: _initial?.deleteGuardEnabled ?? true,
      maxDelete: _initial?.maxDelete ?? 500,
      modifyWindow: _initial?.modifyWindow ?? const Duration(seconds: 1),
      sortOrder: _initial?.sortOrder ?? 0,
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.saveFailed(error.code ?? ''))),
        );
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
