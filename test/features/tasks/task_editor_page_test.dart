import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/task_service.dart';
import 'package:qbackup/features/common/path_picker.dart';
import 'package:qbackup/features/tasks/presentation/task_editor_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fakes.dart';
import '../../support/localization_delegates.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.local/dav'),
);

Task _initial() => Task(
  id: 't1',
  name: '照片备份',
  direction: SyncDirection.localToRemoteSync,
  local: const LocalRoot.path('/data/photos'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'photos'),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

/// 路径选择器在测试里不该真的拉起系统对话框，用一个固定返回值的假实现。
class _FakePathPicker implements PathPicker {
  _FakePathPicker({String? local, this.remote, List<String?>? localQueue})
    : localQueue = localQueue ?? <String?>[?local];

  /// 本机目录对话框按顺序返回，最后一次会重复使用。
  final List<String?> localQueue;
  String? remote;
  int _localCalls = 0;

  @override
  Future<String?> pickLocalDirectory({
    String? initial,
    String? confirmButtonText,
  }) async {
    if (localQueue.isEmpty) return null;
    final index = _localCalls < localQueue.length
        ? _localCalls
        : localQueue.length - 1;
    _localCalls++;
    return localQueue[index];
  }

  @override
  Future<String?> pickRemoteDirectory(
    BuildContext context, {
    required RemoteConfig remote,
    String? initial,
  }) async => this.remote;
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required TaskService service,
  Task? initial,
  List<RemoteConfig> remotes = const [_remote],
  PathPicker? picker,
}) async {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(body: Text('home')),
      ),
      GoRoute(
        path: '/tasks/edit',
        builder: (_, _) => TaskEditorPage(initial: initial),
      ),
    ],
  );
  // 表单比默认测试视口高（含校验/并发开关），给一块更高的画布避免惰性列表不构建
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // 编辑页会读「严格校验」开关（Settings 表），需要一份内存库
  final db = AppDatabase(executor: NativeDatabase.memory());
  addTearDown(db.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        taskServiceProvider.overrideWithValue(service),
        remotesProvider.overrideWith((ref) async => remotes),
        pathPickerProvider.overrideWithValue(picker ?? _FakePathPicker()),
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
  router.push('/tasks/edit');
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('保存').first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('validates required fields', (tester) async {
    final service = FakeTaskService();
    await _pumpEditor(tester, service: service);

    await _save(tester);

    expect(find.text('请输入任务名称'), findsOneWidget);
    expect(find.text('请选择或填写本地路径'), findsOneWidget);
    expect(find.text('请选择远端设备'), findsOneWidget);
    expect(service.created, isEmpty);
  });

  testWidgets('creates a task with entered values', (tester) async {
    final service = FakeTaskService();
    await _pumpEditor(
      tester,
      service: service,
      picker: _FakePathPicker(local: '/data/docs', remote: 'photos'),
    );

    await tester.enterText(find.byType(TextFormField).at(0), '文档备份');
    await tester.tap(find.byKey(const Key('task-local-path')));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NAS').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-remote-path')));
    await tester.pumpAndSettle();

    await _save(tester);

    expect(service.created, hasLength(1));
    final task = service.created.single;
    expect(task.name, '文档备份');
    expect(task.local.path, '/data/docs');
    expect(task.remote, isA<WebDavTarget>());
    expect((task.remote as WebDavTarget).remoteId, 'r1');
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('rejects invalid remote path', (tester) async {
    final service = FakeTaskService();
    await _pumpEditor(
      tester,
      service: service,
      initial: _initial(),
      picker: _FakePathPicker(remote: '../escape'),
    );

    await tester.tap(find.byKey(const Key('task-remote-path')));
    await tester.pumpAndSettle();
    await _save(tester);

    expect(find.text('路径不能是绝对路径，也不能包含 ..'), findsOneWidget);
    expect(service.created, isEmpty);
  });

  testWidgets('saves a local device target as LocalTarget', (tester) async {
    final service = FakeTaskService();
    await _pumpEditor(
      tester,
      service: service,
      picker: _FakePathPicker(localQueue: const ['/data/docs', '/data/target']),
    );

    await tester.enterText(find.byType(TextFormField).at(0), '本地互备');
    await tester.tap(find.byKey(const Key('task-local-path')));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本地设备').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-remote-path')));
    await tester.pumpAndSettle();
    await _save(tester);

    expect(service.created, hasLength(1));
    final task = service.created.single;
    expect(task.remote, isA<LocalTarget>());
    expect(task.remote.path, '/data/target');
  });

  testWidgets('rejects a relative local target path', (tester) async {
    final service = FakeTaskService();
    await _pumpEditor(
      tester,
      service: service,
      picker: _FakePathPicker(localQueue: const ['/data/docs', 'backup']),
    );

    await tester.enterText(find.byType(TextFormField).at(0), '本地互备');
    await tester.tap(find.byKey(const Key('task-local-path')));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本地设备').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-remote-path')));
    await tester.pumpAndSettle();
    await _save(tester);

    expect(find.textContaining('请填写绝对路径'), findsOneWidget);
    expect(service.created, isEmpty);
  });

  testWidgets('prefills values when editing', (tester) async {
    await _pumpEditor(tester, service: FakeTaskService(), initial: _initial());

    expect(find.text('照片备份'), findsOneWidget);
    expect(find.text('/data/photos'), findsOneWidget);
    expect(find.text('编辑任务'), findsOneWidget);
  });

  testWidgets('compress mode is selectable on a new task', (tester) async {
    final service = FakeTaskService();
    await _pumpEditor(
      tester,
      service: service,
      picker: _FakePathPicker(local: '/data/docs', remote: '/data/target'),
    );

    await tester.tap(find.text('压缩后同步'));
    await tester.pumpAndSettle();

    // 没配过压缩参数时露出入口并提示先去设置，而不是把模式整个禁掉。
    expect(find.byKey(const Key('open-compress-settings')), findsOneWidget);
    expect(find.text('请先设置压缩参数'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), '压缩任务');
    await tester.tap(find.byKey(const Key('task-local-path')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本地设备').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task-remote-path')));
    await tester.pumpAndSettle();
    await _save(tester);

    expect(service.created, isEmpty);
    expect(find.text('请先设置压缩参数'), findsWidgets);
  });

  testWidgets('compress hint shown for remote-to-local direction', (
    tester,
  ) async {
    await _pumpEditor(tester, service: FakeTaskService());

    await tester.tap(find.byType(DropdownButtonFormField<SyncDirection>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步 远端→本地').last);
    await tester.pumpAndSettle();

    expect(find.text('远端→本地方向不支持压缩模式'), findsOneWidget);
  });
}
