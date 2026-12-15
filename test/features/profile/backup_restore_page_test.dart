import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/backup/local_bundle_store.dart';
import 'package:qbackup/data/local/compress_snapshot_database.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/backup/webdav_backup.dart';
import 'package:qbackup/domain/backup/bundle.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/backup/auto_backup_config.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/common/local_file_picker.dart';
import 'package:qbackup/features/profile/backup_restore/application/backup_local_dir_store.dart';
import 'package:qbackup/features/profile/backup_restore/presentation/backup_restore_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'lszh1111',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

/// 不碰磁盘的本地包存储：页面不再列目录，只留导出桩。
class _FakeLocalStore extends LocalBundleStore {
  const _FakeLocalStore();

  @override
  Future<BackupEntry> export(
    BackupBundle bundle, {
    required String path,
    String? password,
  }) async => BackupEntry(name: 'local.zip', path: path);
}

/// 记录对话框调用次数；返回 null 表示用户取消，不触发真实读写。
class _FakeFilePicker implements LocalFilePicker {
  int saveCalls = 0;
  int openCalls = 0;
  final List<String?> saveInitials = [];
  final List<String?> openInitials = [];

  @override
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? suggestedName,
  }) async {
    saveCalls++;
    saveInitials.add(initialDirectory);
    return null;
  }

  @override
  Future<String?> pickOpenFile({String? initialDirectory}) async {
    openCalls++;
    openInitials.add(initialDirectory);
    return null;
  }
}

/// 带目录的假远端：既能列目录，也能删文件。
class _FakeStore extends FakeRemoteService implements RemoteFileRemover {
  final Map<String, List<int>> files = {};
  final List<String> deletes = [];

  void seedDir(String path) {
    final segments = path.split('/');
    segments.removeLast();
    final parent = segments.join('/');
    (trees[_remote.id] ??= {})
        .putIfAbsent(parent, () => <RemoteEntry>[])
        .add(RemoteEntry(path: path, isDirectory: true));
  }

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    deletes.add(path);
    files.remove(path);
    final segments = path.split('/');
    segments.removeLast();
    final parent = segments.join('/');
    trees[cfg.id]?[parent]?.removeWhere((entry) => entry.path == path);
  }

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    files[remotePath] = await File(localPath).readAsBytes();
    return super.upload(cfg, localPath, remotePath);
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final bytes = files[remotePath] ?? const <int>[];
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
    return super.download(cfg, remotePath, localPath);
  }

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    final seeded = await super.list(cfg, path);
    final prefix = path.isEmpty ? '' : '$path/';
    return [
      ...seeded,
      for (final entry in files.entries)
        if (entry.key.startsWith(prefix) &&
            !entry.key.substring(prefix.length).contains('/'))
          RemoteEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
          ),
    ];
  }
}

void main() {
  late _FakeStore remote;
  late _FakeFilePicker picker;
  late ProviderContainer container;

  setUp(() async {
    await resetTmpConfig();
    // widget 测试跑在 fake-async 区：配置改走内存树，页面才不会卡在 loading。
    useMemoryConfig();
    remote = _FakeStore();
    picker = _FakeFilePicker();
    await RemoteRepository(tmpRemotes()).save(_remote);
    remote.seedDir('QBackup');
    remote.seedDir('QBackup/2026');
    container = ProviderContainer(
      overrides: [
        configStoreProvider.overrideWithValue(tmpConfigStore()),
        remoteServiceProvider.overrideWithValue(remote),
        localBundleStoreProvider.overrideWithValue(const _FakeLocalStore()),
        // 快照库走内存：widget 测试里别去开真实 sqlite 文件。
        compressTaskSnapshotStoreProvider.overrideWith((ref) async {
          final store = CompressTaskSnapshotStore(
            CompressSnapshotDatabase.inMemory(),
          );
          ref.onDispose(store.close);
          return store;
        }),
        localFilePickerProvider.overrideWithValue(picker),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const BackupRestorePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<AutoBackupConfig> stored() async => AutoBackupConfig.fromSettings(
    await SettingsRepository(tmpSettings()).readAll(),
  );

  testWidgets('版面按设计稿：无重试/保存目标按钮，也无历史与本地导出列表', (tester) async {
    await pump(tester);

    expect(find.byIcon(Icons.refresh), findsNothing);
    expect(find.text('保存目标'), findsNothing);
    expect(find.text('WebDAV 历史版本'), findsNothing);
    expect(find.text('本地导出'), findsNothing);

    expect(find.text('备份目标'), findsOneWidget);
    expect(find.text('设备'), findsOneWidget);
    expect(find.text('目录'), findsOneWidget);
    expect(find.text('保留份数'), findsOneWidget);
    expect(find.byKey(const Key('backup-now')), findsOneWidget);
    expect(find.byKey(const Key('backup-restore')), findsOneWidget);
    expect(find.text('自动备份'), findsOneWidget);
    expect(find.byKey(const Key('backup-export')), findsOneWidget);
    expect(find.byKey(const Key('backup-import')), findsOneWidget);
  });

  testWidgets('点目录输入框弹出远端目录选择器，选完立即保存', (tester) async {
    await container
        .read(autoBackupConfigProvider.notifier)
        .save(const AutoBackupConfig(remoteId: 'r1', path: 'other'));
    await pump(tester);

    await tester.tap(find.byKey(const Key('backup-target-path')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('remote-folder-confirm')), findsOneWidget);

    // 当前在 other，先回根目录才能看到 QBackup。
    await tester.tap(find.byKey(const Key('remote-folder-up')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('remote-folder-QBackup')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('remote-folder-confirm')));
    await tester.pumpAndSettle();

    expect((await stored()).path, 'QBackup');
  });

  testWidgets('点立即备份前把改过的保留份数一并保存', (tester) async {
    // 不选设备：备份会在「没有目标」这一步立刻失败，不会真的去打包上传，
    // 这样这条用例只验证「点按钮前先落库」这一件事。
    await pump(tester);

    await tester.enterText(find.byKey(const Key('backup-target-keep')), '3');
    // 不等防抖，直接点按钮：按钮内部会先落库。
    await tester.tap(find.byKey(const Key('backup-now')));
    await tester.pumpAndSettle();

    expect((await stored()).keep, 3);
    expect(find.text('请先选择备份设备'), findsOneWidget);
  });

  testWidgets('从 WebDAV 还原：底部弹出文件列表，右侧可删除', (tester) async {
    await container
        .read(autoBackupConfigProvider.notifier)
        .save(const AutoBackupConfig(remoteId: 'r1', path: 'QBackup'));
    final name = WebDavBackupStore.fileNameFor(
      platform: Platform.operatingSystem,
      at: DateTime.utc(2026, 12, 3, 7, 0, 0),
    );
    remote.files['QBackup/$name'] = List<int>.filled(16, 0);
    await pump(tester);

    await tester.tap(find.byKey(const Key('backup-restore')));
    await tester.pumpAndSettle();

    expect(find.text('远端备份文件'), findsOneWidget);
    expect(find.byKey(Key('backup-entry-$name')), findsOneWidget);

    await tester.tap(find.byKey(Key('backup-delete-$name')));
    await tester.pumpAndSettle();

    expect(find.byKey(Key('backup-entry-$name')), findsNothing);
    expect(remote.deletes, contains('QBackup/$name'));
  });

  testWidgets('从 WebDAV 还原只列出当前平台的备份', (tester) async {
    await container
        .read(autoBackupConfigProvider.notifier)
        .save(const AutoBackupConfig(remoteId: 'r1', path: 'QBackup'));
    final current = Platform.operatingSystem;
    final other = current == 'android' ? 'windows' : 'android';
    final mine = WebDavBackupStore.fileNameFor(
      platform: current,
      at: DateTime.utc(2026, 12, 3, 7, 0, 0),
    );
    final otherName = WebDavBackupStore.fileNameFor(
      platform: other,
      at: DateTime.utc(2026, 12, 3, 8, 0, 0),
    );
    remote.files['QBackup/$mine'] = List<int>.filled(16, 0);
    remote.files['QBackup/$otherName'] = List<int>.filled(16, 0);
    await pump(tester);

    await tester.tap(find.byKey(const Key('backup-restore')));
    await tester.pumpAndSettle();

    expect(find.text('远端备份文件'), findsOneWidget);
    expect(find.byKey(Key('backup-entry-$mine')), findsOneWidget);
    expect(find.byKey(Key('backup-entry-$otherName')), findsNothing);
  });

  testWidgets('Windows 端导入导出会带上上次记住的目录', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await SettingsRepository(tmpSettings())
        .setString(BackupLocalDirStore.settingKey, r'D:\BackupDir');
    await pump(tester);

    await tester.tap(find.byKey(const Key('backup-export')));
    await tester.pumpAndSettle();
    expect(picker.saveInitials.last, r'D:\BackupDir');

    await tester.tap(find.byKey(const Key('backup-import')));
    await tester.pumpAndSettle();
    expect(picker.openInitials.last, r'D:\BackupDir');
  });

  testWidgets('一键导出与一键导入都先弹系统文件对话框', (tester) async {
    await pump(tester);

    await tester.tap(find.byKey(const Key('backup-export')));
    await tester.pumpAndSettle();
    // 取消保存：不该产生任何写入，但对话框确实弹过。
    expect(picker.saveCalls, 1);

    await tester.tap(find.byKey(const Key('backup-import')));
    await tester.pumpAndSettle();
    expect(picker.openCalls, 1);
    // 没选文件就不该走到还原确认。
    expect(find.text('还原覆盖当前配置？'), findsNothing);
  });
}
