import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../data/backup/webdav_backup.dart';
import '../../../../data/webdav/webdav_remote_service.dart';
import '../../../../domain/backup/auto_backup_config.dart';
import '../../../../domain/backup/scheduler.dart';
import '../application/backup_controller.dart';

/// 自动备份的宿主（设计文档 §6.10）：挂在应用根部，负责
/// 「监听配置变更 → 建调度器 → 监听 DB 写入 → 冷启动补备」。
///
/// 放在 UI 树根部而不是某个页面里，页面来回切换不会打断防抖窗口。
class AutoBackupHost extends ConsumerStatefulWidget {
  const AutoBackupHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AutoBackupHost> createState() => _AutoBackupHostState();
}

class _AutoBackupHostState extends ConsumerState<AutoBackupHost> {
  AutoBackupScheduler? _scheduler;
  StreamSubscription<Object?>? _changes;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    // 首帧后再启动：此时 Provider 已可安全读取，也不会拖慢启动。
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  @override
  void dispose() {
    _changes?.cancel();
    _scheduler?.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    if (!mounted) return;
    final AutoBackupConfig config;
    try {
      config = await ref.read(autoBackupConfigProvider.future);
    } on Object {
      return;
    }
    await _rebuild(config);
  }

  Future<void> _rebuild(AutoBackupConfig config) async {
    await _changes?.cancel();
    _changes = null;
    _scheduler?.dispose();
    _scheduler = null;
    if (!mounted || !config.canRun) return;

    final remote = await ref
        .read(remoteRepositoryProvider)
        .findById(config.remoteId);
    if (remote == null) return;
    final service = ref.read(remoteServiceProvider);
    final webdav = service is WebDavRemoteService ? service : null;
    final store = WebDavBackupStore(
      service: service,
      remote: remote,
      rootPath: config.path,
      move: webdav?.move,
      removeFile: webdav?.delete,
    );

    final scheduler = AutoBackupScheduler(
      stateStore: ref.read(autoBackupStateStoreProvider),
      snapshot: () => ref.read(backupServiceProvider).collect(),
      upload: (bundle) async {
        await store.upload(bundle, auto: true);
        await store.prune(keep: config.keep);
      },
    );
    _scheduler = scheduler;

    final db = ref.read(appDatabaseProvider);
    _changes = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            db.taskRows,
            db.remoteRows,
            db.globalExcludeRows,
            db.settingRows,
          ]),
        )
        .listen((_) => _scheduler?.markChanged());

    if (_paused) scheduler.pause();
    await scheduler.start();
  }

  @override
  Widget build(BuildContext context) {
    // 配置变化（开关/设备/目录）→ 重建调度器
    ref.listen(autoBackupConfigProvider, (previous, next) {
      final config = next.value;
      if (config != null) unawaited(_rebuild(config));
    });
    // 还原期间暂停，避免「还原一半又上传」
    ref.listen(restoreInProgressProvider, (previous, next) {
      _paused = next;
      if (next) {
        _scheduler?.pause();
      } else {
        _scheduler?.resume();
      }
    });
    return widget.child;
  }
}
