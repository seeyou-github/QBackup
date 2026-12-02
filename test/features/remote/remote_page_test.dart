import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/presentation/remote_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/localization_delegates.dart';

AppDatabase _database() => AppDatabase(executor: NativeDatabase.memory());

Future<void> _saveRemote(AppDatabase db, String id, String name) =>
    RemoteRepository(db).save(
      RemoteConfig(
        id: id,
        name: name,
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(
          url: 'https://dav.example.com/dav/',
          username: 'alice',
          passwordRef: 'webdav:$id',
        ),
      ),
    );

void main() {
  late AppDatabase db;
  late FakeRemoteService service;

  setUp(() {
    db = _database();
    service = FakeRemoteService();
  });

  tearDown(() => db.close());

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const RemotePage()),
        GoRoute(
          path: '/remote/edit',
          builder: (_, _) => const Scaffold(body: Text('editor')),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          remoteServiceProvider.overrideWithValue(service),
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

  testWidgets('shows the empty state without remotes', (tester) async {
    await pumpPage(tester);

    expect(find.text('还没有远端设备'), findsOneWidget);

    await tester.tap(find.text('添加设备'));
    await tester.pumpAndSettle();
    expect(find.text('editor'), findsOneWidget);
  });

  testWidgets('lists entries with folders first and file metadata', (
    tester,
  ) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.seed('r1', '', [
      RemoteEntry(
        path: 'a.txt',
        isDirectory: false,
        size: 2048,
        modified: DateTime(2026, 12, 1, 9, 30),
      ),
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    await pumpPage(tester);

    expect(find.text('NAS'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    expect(find.textContaining('2026-12-01 09:30'), findsOneWidget);
    // 目录排在文件前面
    expect(
      tester.getTopLeft(find.text('Photos')).dy,
      lessThan(tester.getTopLeft(find.text('a.txt')).dy),
    );
  });

  testWidgets('long press opens the row menu below the entry', (tester) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
      const RemoteEntry(path: 'a.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    final rowBottom = tester.getBottomLeft(find.text('a.txt')).dy;
    await tester.longPress(find.text('a.txt'));
    await tester.pumpAndSettle();

    // 移动端菜单是贴在条目下方的浮层，不是底部面板。
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('复制到'), findsOneWidget);
    expect(find.text('移动到'), findsOneWidget);
    expect(find.text('多选'), findsOneWidget);
    expect(tester.getTopLeft(find.text('下载')).dy, greaterThan(rowBottom - 1));
  });

  testWidgets('switches device and resets the path', (tester) async {
    await _saveRemote(db, 'r1', 'NAS');
    await _saveRemote(db, 'r2', 'Backup');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', const []);
    service.seed('r2', '', [
      const RemoteEntry(path: 'b.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    // Remotes are ordered by name, so "Backup" is selected first.
    expect(find.text('b.txt'), findsOneWidget);

    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    dropdown.onChanged!('r1');
    await tester.pumpAndSettle();

    expect(service.listCalls.last, (remoteId: 'r1', path: ''));
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    expect(service.listCalls.last, (remoteId: 'r1', path: 'Photos'));

    tester
        .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
        .onChanged!('r2');
    await tester.pumpAndSettle();
    // The root listing of r2 was already cached.
    expect(service.listCalls, hasLength(3));
    expect(find.text('b.txt'), findsOneWidget);
  });

  testWidgets('breadcrumb navigates into folders and back to root', (
    tester,
  ) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', [
      const RemoteEntry(path: 'Photos/2026', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/2026', [
      const RemoteEntry(path: 'Photos/2026/x.jpg', isDirectory: false),
    ]);
    await pumpPage(tester);

    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026'));
    await tester.pumpAndSettle();

    expect(service.listCalls.last, (remoteId: 'r1', path: 'Photos/2026'));
    expect(find.text('x.jpg'), findsOneWidget);

    await tester.tap(find.text('Photos').first);
    await tester.pumpAndSettle();
    expect(find.text('2026'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.home_outlined));
    await tester.pumpAndSettle();
    // Root and Photos listings are still cached.
    expect(service.listCalls, hasLength(3));
    expect(find.text('Photos'), findsOneWidget);
  });

  testWidgets('shows a placeholder for an empty folder', (tester) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.seed('r1', '', const []);
    await pumpPage(tester);

    expect(find.text('此文件夹为空'), findsOneWidget);
  });

  testWidgets('surfaces listing errors and retries', (tester) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.listError = const AppError(
      AppErrorCategory.network,
      code: 'webdav.network',
    );
    await pumpPage(tester);

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('webdav.network'), findsOneWidget);

    service.listError = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('此文件夹为空'), findsOneWidget);
  });

  testWidgets('creates a folder and rejects invalid or duplicate names', (
    tester,
  ) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.seed('r1', '', const []);
    await pumpPage(tester);

    await tester.tap(find.byKey(const Key('remote-new-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '..');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('名称不能包含 / 或 ..'), findsOneWidget);
    expect(service.mkdirCalls, isEmpty);

    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(service.mkdirCalls.single, (remoteId: 'r1', path: 'New'));
    expect(find.text('文件夹已创建'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);

    await tester.tap(find.byKey(const Key('remote-new-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(find.text('同名文件夹已存在'), findsOneWidget);
    expect(service.mkdirCalls, hasLength(1));
  });

  testWidgets('serves cached listings and refresh invalidates them', (
    tester,
  ) async {
    await _saveRemote(db, 'r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', const []);
    await pumpPage(tester);
    expect(service.listCalls, hasLength(1));

    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    expect(service.listCalls, hasLength(2));

    await tester.tap(find.byIcon(Icons.home_outlined));
    await tester.pumpAndSettle();
    expect(service.listCalls, hasLength(2));

    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(service.listCalls, hasLength(3));
  });
}
