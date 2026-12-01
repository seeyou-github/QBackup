import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/remote_health.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/features/profile/webdav/presentation/webdav_editor_page.dart';
import 'package:qbackup/features/profile/webdav/presentation/webdav_settings_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_webdav_service.dart';
import '../../support/localization_delegates.dart';

AppDatabase _database() => AppDatabase(executor: NativeDatabase.memory());

void main() {
  late AppDatabase db;
  late InMemoryCredentialStore credentials;
  late FakeWebDavRemoteService service;

  setUp(() {
    db = _database();
    credentials = InMemoryCredentialStore();
    service = FakeWebDavRemoteService();
  });

  tearDown(() => db.close());

  Future<void> pumpList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/profile/remotes',
      routes: [
        GoRoute(
          path: '/profile/remotes',
          builder: (context, state) => const WebDavSettingsPage(),
        ),
        GoRoute(
          path: '/profile/remotes/edit',
          builder: (context, state) => WebDavEditorPage(
            initial: state.extra is RemoteConfig
                ? state.extra as RemoteConfig
                : null,
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          credentialStoreProvider.overrideWithValue(credentials),
          webdavRemoteServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> seedRemote({
    String id = 'r1',
    String name = 'NAS',
    String url = 'https://dav.example.com/dav/',
    String? secret = 'pass',
  }) async {
    await RemoteRepository(db).save(
      RemoteConfig(
        id: id,
        name: name,
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(
          url: url,
          username: 'alice',
          passwordRef: 'webdav:$id',
        ),
      ),
    );
    if (secret != null) {
      await credentials.write('webdav:$id', secret);
    }
  }

  Future<void> openEditor(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
  }

  Future<void> fillNewRemote(
    WidgetTester tester, {
    String name = 'NAS',
    String url = 'https://dav.example.com/dav/',
    String username = 'alice',
    String password = 'secret',
  }) async {
    await tester.enterText(find.byType(TextFormField).at(0), name);
    await tester.enterText(find.byType(TextFormField).at(1), url);
    await tester.enterText(find.byType(TextFormField).at(2), username);
    await tester.enterText(find.byType(TextFormField).at(3), password);
  }

  testWidgets('shows empty state and opens the editor', (tester) async {
    await pumpList(tester);

    expect(find.text('还没有远端设备'), findsOneWidget);
    expect(find.text('添加设备'), findsOneWidget);

    await tester.tap(find.text('添加设备'));
    await tester.pumpAndSettle();

    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
  });

  testWidgets('adds a device and stores the password outside the database', (
    tester,
  ) async {
    await pumpList(tester);
    await openEditor(tester);
    await fillNewRemote(tester);

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.text('NAS'), findsOneWidget);
    final remotes = await RemoteRepository(db).list();
    final remote = remotes.single;
    expect(remote.name, 'NAS');
    expect(remote.webdav?.username, 'alice');
    expect(credentials.secrets[remote.webdav!.passwordRef], 'secret');

    final rows = await db.select(db.remoteRows).get();
    expect(rows.single.configJson.contains('secret'), isFalse);
  });

  testWidgets('validates name and rejects plain HTTP URLs', (tester) async {
    await pumpList(tester);
    await openEditor(tester);

    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写设备名称'), findsOneWidget);
    expect(find.text('请输入有效的 https 地址'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'NAS');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'http://example.com/dav/',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    // 只支持 https，明文 http 直接被拒，页面也不再提供「允许 HTTP」开关
    expect(find.text('仅支持 https:// 地址，不支持 HTTP'), findsOneWidget);
    expect(await RemoteRepository(db).list(), isEmpty);

    await tester.enterText(
      find.byType(TextFormField).at(1),
      'https://example.com/dav/',
    );
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final remote = (await RemoteRepository(db).list()).single;
    expect(remote.webdav?.url, 'https://example.com/dav/');
    expect(remote.webdav?.allowInsecureHttp, isFalse);
    expect(remote.webdav?.vendor, isNull);
  });

  testWidgets('prefills and updates an existing device', (tester) async {
    await seedRemote();
    await pumpList(tester);

    await tester.tap(find.text('NAS'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(1))
          .controller
          ?.text,
      'https://dav.example.com/dav/',
    );

    await tester.enterText(find.byType(TextFormField).at(0), 'NAS 2');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.text('NAS 2'), findsOneWidget);
    expect((await RemoteRepository(db).list()).single.name, 'NAS 2');
    expect(credentials.secrets['webdav:r1'], 'pass');
  });

  testWidgets('deletes a device with its secret and health marker', (
    tester,
  ) async {
    await seedRemote();
    await RemoteHealth(SettingsRepository(db))
        .markAvailable('r1', DateTime.utc(2026, 12, 1));
    await pumpList(tester);
    expect(find.byTooltip('最近测试成功'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('删除设备'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(find.text('还没有远端设备'), findsOneWidget);
    expect(await RemoteRepository(db).list(), isEmpty);
    expect(credentials.secrets, isEmpty);
    expect(
      await SettingsRepository(db).getString(RemoteHealth.key('r1')),
      isNull,
    );
  });

  testWidgets('test connection records last-seen and shows capabilities', (
    tester,
  ) async {
    await pumpList(tester);
    await openEditor(tester);
    await fillNewRemote(tester);

    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();

    expect(find.text('连接成功'), findsOneWidget);
    expect(find.text('可写'), findsOneWidget);
    expect(service.lastProbed?.username, 'alice');

    final settings = await SettingsRepository(db).readAll();
    final keys = settings.keys.where(
      (key) => key.startsWith('remote.lastSeen.'),
    );
    expect(keys, hasLength(1));
  });

  testWidgets('test connection surfaces the error code', (tester) async {
    service.error = const AppError(
      AppErrorCategory.network,
      code: 'webdav.network',
    );
    await pumpList(tester);
    await openEditor(tester);
    await fillNewRemote(tester);

    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();

    expect(find.text('连接失败（webdav.network）'), findsOneWidget);
    final settings = await SettingsRepository(db).readAll();
    expect(
      settings.keys.where((key) => key.startsWith('remote.lastSeen.')),
      isEmpty,
    );
  });
}
