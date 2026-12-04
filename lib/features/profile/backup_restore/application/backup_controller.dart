import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/errors/app_error.dart';
import '../../../../data/backup/backup_service.dart';
import '../../../../data/backup/webdav_backup.dart';
import '../../../../domain/backup/auto_backup_config.dart';
import '../../../../domain/backup/bundle.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/services/remote_service.dart';
import '../../../profile/application/verify_mode_controller.dart';

/// 页面状态：远端历史 + 本地导出列表 + 忙碌标记 + 最近一次提示。
class BackupPageState {
  const BackupPageState({
    this.remoteEntries = const [],
    this.localEntries = const [],
    this.busy = false,
    this.errorCode,
    this.notice,
    this.lastRestore,
  });

  final List<BackupEntry> remoteEntries;
  final List<BackupEntry> localEntries;
  final bool busy;

  /// 失败时的 `AppError.code`，页面据此选文案。
  final String? errorCode;

  /// 成功提示的语义键（`backup.done` / `restore.done` / `export.done`）。
  final String? notice;
  final RestoreResult? lastRestore;

  BackupPageState copyWith({
    List<BackupEntry>? remoteEntries,
    List<BackupEntry>? localEntries,
    bool? busy,
    String? errorCode,
    bool clearError = false,
    String? notice,
    bool clearNotice = false,
    RestoreResult? lastRestore,
  }) => BackupPageState(
    remoteEntries: remoteEntries ?? this.remoteEntries,
    localEntries: localEntries ?? this.localEntries,
    busy: busy ?? this.busy,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
    notice: clearNotice ? null : (notice ?? this.notice),
    lastRestore: lastRestore ?? this.lastRestore,
  );
}

/// 还原进行中标记：自动备份据此暂停，避免「还原一半又上传」。
class RestoreInProgress extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final restoreInProgressProvider = NotifierProvider<RestoreInProgress, bool>(
  RestoreInProgress.new,
);

final backupControllerProvider =
    AsyncNotifierProvider<BackupController, BackupPageState>(
      BackupController.new,
    );

/// 备份/还原页的编排：汇总 → 打包 → 上传；下载 → 校验 → 预快照 → 事务写入。
class BackupController extends AsyncNotifier<BackupPageState> {
  @override
  Future<BackupPageState> build() async => _load();

  Future<BackupPageState> _load() async {
    final state = const BackupPageState();
    return state.copyWith(
      remoteEntries: await _remoteEntries(),
      localEntries: await _localEntries(),
    );
  }

  Future<List<BackupEntry>> _remoteEntries() async {
    final store = await _remoteStore();
    if (store == null) return const [];
    try {
      return await store.list();
    } on AppError {
      return const [];
    }
  }

  Future<List<BackupEntry>> _localEntries() async {
    try {
      return await (await ref.read(localBundleStoreProvider.future)).list();
    } on Object {
      return const [];
    }
  }

  Future<WebDavBackupStore?> _remoteStore() async {
    final config = await ref.read(autoBackupConfigProvider.future);
    if (!config.isReady) return null;
    final RemoteConfig? found;
    try {
      found = await ref
          .read(remoteRepositoryProvider)
          .findById(config.remoteId);
    } on Object {
      return null;
    }
    if (found == null) return null;
    final remote = found;
    final service = ref.read(remoteServiceProvider);
    // MOVE / DELETE 属于可选能力：实现方没有就退化为「直接写 + 不支持删除」。
    // 接口与 RemoteService 无继承关系，Dart 不会自动提升类型，需显式转换。
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    return WebDavBackupStore(
      service: service,
      remote: remote,
      rootPath: config.path,
      move: mover?.move,
      removeFile: remover?.delete,
    );
  }

  Future<AutoBackupConfig> get _config =>
      ref.read(autoBackupConfigProvider.future);

  void _publish(BackupPageState next) => state = AsyncData(next);

  /// 备份到 WebDAV（手动，固定名以外的时间戳命名）。
  Future<void> backupNow({String? password}) => _guard(() async {
    final store = await _remoteStore();
    if (store == null) {
      return const BackupPageState(errorCode: 'backup.target.missing');
    }
    final bundle = await ref.read(backupServiceProvider).collect();
    await store.upload(bundle, password: password);
    await store.prune(keep: (await _config).keep);
    return BackupPageState(
      remoteEntries: await store.list(),
      localEntries: await _localEntries(),
      notice: 'backup.done',
    );
  });

  /// 从远端包还原。
  Future<void> restore(BackupEntry entry, {String? password}) =>
      _guard(() async {
        final store = await _remoteStore();
        if (store == null) {
          return const BackupPageState(errorCode: 'backup.target.missing');
        }
        return _restoreFrom(() => store.download(entry, password: password));
      });

  /// 从本地导出的包还原。
  Future<void> importLocal(BackupEntry entry, {String? password}) =>
      _guard(() async {
        final local = await ref.read(localBundleStoreProvider.future);
        return _restoreFrom(() => local.read(entry, password: password));
      });

  /// 从用户选定的文件还原（系统「打开文件」）。
  Future<void> importLocalPath(String path, {String? password}) =>
      _guard(() async {
        final local = await ref.read(localBundleStoreProvider.future);
        return _restoreFrom(() => local.readPath(path, password: password));
      });

  Future<BackupPageState> _restoreFrom(
    Future<BackupBundle> Function() load,
  ) async {
    ref.read(restoreInProgressProvider.notifier).set(true);
    try {
      final bundle = await load();
      // 预快照先于写入：写入失败时这份快照就是回滚依据（用户可再导入）。
      final snapshot = await ref.read(backupServiceProvider).preSnapshot();
      final result = await ref.read(backupServiceProvider).restore(bundle);
      await _refreshDerived();
      return BackupPageState(
        remoteEntries: await _remoteEntries(),
        localEntries: await _localEntries(),
        notice: 'restore.done',
        lastRestore: result,
        errorCode: snapshot.isEmpty && result.tasks == 0
            ? 'restore.empty'
            : null,
      );
    } finally {
      ref.read(restoreInProgressProvider.notifier).set(false);
    }
  }

  /// 还原后让所有依赖配置的 Provider 重新取数（热刷新，无需重启）。
  Future<void> _refreshDerived() async {
    ref.invalidate(tasksProvider);
    ref.invalidate(remotesProvider);
    ref.invalidate(globalExcludesProvider);
    ref.invalidate(autoBackupConfigProvider);
    ref.invalidate(verifyModeProvider);
    ref.invalidate(remoteLastSeenProvider);
  }

  Future<void> deleteRemote(BackupEntry entry) => _guard(() async {
    final store = await _remoteStore();
    if (store == null) {
      return const BackupPageState(errorCode: 'backup.target.missing');
    }
    await store.delete(entry);
    return BackupPageState(
      remoteEntries: await store.list(),
      localEntries: await _localEntries(),
    );
  });

  Future<void> deleteLocal(BackupEntry entry) => _guard(() async {
    final local = await ref.read(localBundleStoreProvider.future);
    await local.delete(entry);
    return BackupPageState(
      remoteEntries: await _remoteEntries(),
      localEntries: await local.list(),
    );
  });

  /// 一键导出到用户选定的本地文件（系统「另存为」）。
  Future<void> exportLocal({String? password, String? path}) =>
      _guard(() async {
        final local = await ref.read(localBundleStoreProvider.future);
        final bundle = await ref.read(backupServiceProvider).collect();
        await local.export(bundle, password: password, path: path);
        return BackupPageState(
          remoteEntries: await _remoteEntries(),
          localEntries: await local.list(),
          notice: 'export.done',
        );
      });

  Future<void> refresh() => _guard(
    () async => BackupPageState(
      remoteEntries: await _remoteEntries(),
      localEntries: await _localEntries(),
    ),
  );

  /// 统一包一层：置忙 → 执行 → 落状态；[AppError] 转成页面可读的错误码。
  Future<void> _guard(Future<BackupPageState> Function() action) async {
    final current = state.value ?? const BackupPageState();
    _publish(current.copyWith(busy: true, clearError: true, clearNotice: true));
    try {
      _publish(await action());
    } on AppError catch (error) {
      _publish(
        current.copyWith(busy: false, errorCode: error.code ?? 'backup.failed'),
      );
    } on Object {
      _publish(current.copyWith(busy: false, errorCode: 'backup.failed'));
    }
  }
}
