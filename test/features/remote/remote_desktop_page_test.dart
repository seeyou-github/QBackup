import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/application/local_browser.dart';
import 'package:qbackup/features/remote/application/pane_prefs_store.dart';
import 'package:qbackup/features/remote/presentation/remote_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

class _FakeLocalPaneController extends LocalPaneController {
  @override
  Future<LocalPaneState> build() async => const LocalPaneState('/local/root');
}

const _localRoot = '/local/root';

RemoteConfig _remote(String id, String name) => RemoteConfig(
  id: id,
  name: name,
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://$id.example.com/dav/'),
);

void main() {
  late FakeRemoteService service;

  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
    service = FakeRemoteService();
    await RemoteRepository(tmpRemotes()).save(_remote('r1', 'NAS'));
    await RemoteRepository(tmpRemotes()).save(_remote('r2', 'Backup'));
  });

  Future<void> pumpDesktop(
    WidgetTester tester, {
    Map<String, List<RemoteEntry>> localTrees = const {},
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          remoteServiceProvider.overrideWithValue(service),
          localPaneProvider.overrideWith(_FakeLocalPaneController.new),
          localDirectoryListerProvider.overrideWithValue(
            (path) async => localTrees[path] ?? const [],
          ),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const RemotePage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('桌面端显示左右双栏，恢复上次远端设备与路径，并记住本地路径', (tester) async {
    await SettingsRepository(tmpSettings())
        .setString(RemotePanePrefs.remoteIdKey, 'r1');
    await SettingsRepository(tmpSettings())
        .setString(RemotePanePrefs.remotePathKey, 'Photos');
    service.seed('r1', '', const [
      RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', const [
      RemoteEntry(path: 'Photos/remote.txt', isDirectory: false, size: 12),
      RemoteEntry(path: 'Photos/Sub', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/Sub', const [
      RemoteEntry(path: 'Photos/Sub/x.bin', isDirectory: false, size: 3),
    ]);

    await pumpDesktop(
      tester,
      localTrees: const {
        _localRoot: [
          RemoteEntry(
            path: '/local/root/local.txt',
            isDirectory: false,
            size: 8,
          ),
          RemoteEntry(path: '/local/root/LocalDir', isDirectory: true),
        ],
      },
    );

    expect(find.byKey(const Key('remote-top-bar')), findsOneWidget);
    expect(find.byKey(const Key('remote-sync-to-local')), findsOneWidget);
    expect(find.byKey(const Key('remote-sync-to-remote')), findsOneWidget);
    expect(find.byKey(const Key('remote-local-device')), findsOneWidget);
    // 跨栏操作按钮（新建/刷新）两边各自都在。
    expect(find.byKey(const Key('remote-new-folder')), findsOneWidget);
    expect(find.byKey(const Key('local-new-folder')), findsOneWidget);
    // 左栏打开上次的设备与路径。
    expect(service.listCalls.last, (remoteId: 'r1', path: 'Photos'));
    expect(find.text('remote.txt'), findsOneWidget);
    expect(find.text('Sub'), findsOneWidget);
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      'r1',
    );
    // 右栏默认本地设备。
    expect(find.text('本地设备'), findsOneWidget);
    expect(find.text('local.txt'), findsOneWidget);
    expect(find.text('LocalDir'), findsOneWidget);

    // 进入远端子目录后，最后路径跟着更新。
    await tester.tap(find.text('Sub'));
    await tester.pumpAndSettle();
    expect(service.listCalls.last, (remoteId: 'r1', path: 'Photos/Sub'));
    expect(find.text('x.bin'), findsOneWidget);
    expect(
      await SettingsRepository(tmpSettings())
          .getString(RemotePanePrefs.remotePathKey),
      'Photos/Sub',
    );
  });

  testWidgets('同步按钮按方向弹出确认框，取消不启动运行', (tester) async {
    await SettingsRepository(tmpSettings())
        .setString(RemotePanePrefs.remoteIdKey, 'r1');
    await SettingsRepository(tmpSettings())
        .setString(RemotePanePrefs.remotePathKey, '');
    service.seed('r1', '', const []);
    await pumpDesktop(tester);

    await tester.tap(find.byKey(const Key('remote-sync-to-local')));
    await tester.pumpAndSettle();
    expect(find.text('确认同步'), findsOneWidget);
    expect(find.textContaining('NAS'), findsWidgets, reason: '确认框里要说明源/目标');
    expect(find.textContaining('/local/root'), findsOneWidget);

    await tester.tap(find.byKey(const Key('remote-sync-confirm-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('确认同步'), findsNothing);
    expect(find.byKey(const Key('remote-pane-sync-progress')), findsNothing);

    await tester.tap(find.byKey(const Key('remote-sync-to-remote')));
    await tester.pumpAndSettle();
    expect(find.text('确认同步'), findsOneWidget);
    await tester.tap(find.byKey(const Key('remote-sync-confirm-cancel')));
    await tester.pumpAndSettle();
  });
}
