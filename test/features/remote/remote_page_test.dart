import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/remote_storage_quota.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/data/local/transfer_task_store.dart';
import 'package:qbackup/domain/models/transfer_task.dart';
import 'package:qbackup/features/common/path_picker.dart';
import 'package:qbackup/features/progress/application/transfer_tasks_controller.dart';
import 'package:qbackup/features/remote/application/download_dir_store.dart';
import 'package:qbackup/features/remote/application/remote_browser.dart';
import 'package:qbackup/features/remote/presentation/remote_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

/// 内存版目录记忆：widget 测试里不碰数据库，只验证「选完记住、下次带上」。
class _MemoryDownloadDirStore extends DownloadDirStore {
  _MemoryDownloadDirStore(super.settings);

  String? value;

  @override
  Future<String?> last() async => value;

  @override
  Future<void> remember(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;
    value = trimmed;
  }
}

/// 内存版下载记录：widget 测试里不做文件读写。
class _MemoryTransferTaskStore extends TransferTaskStore {
  _MemoryTransferTaskStore() : super('');

  List<TransferTask> saved = [];

  @override
  Future<List<TransferTask>> load() async => saved;

  @override
  Future<void> save(List<TransferTask> tasks) async => saved = [...tasks];
}

/// 记录「初始目录」的假目录选择器，用来验证记住上次路径这件事。
class _FakeLocalPicker implements PathPicker {
  _FakeLocalPicker(this.result);

  final String? result;
  final List<String?> initials = [];

  @override
  Future<String?> pickLocalDirectory({
    String? initial,
    String? confirmButtonText,
  }) async {
    initials.add(initial);
    return result;
  }

  @override
  Future<String?> pickRemoteDirectory(
    BuildContext context, {
    required RemoteConfig remote,
    String? initial,
  }) async => null;
}

/// 带删除能力的假远端：多选用例要验证「行动画 → 刷新 → 自动收工具栏」。
class _DeletingFakeService extends FakeRemoteService
    implements RemoteFileRemover {
  final List<String> deleted = [];
  AppError? deleteError;

  /// 让删除请求停在半路：测试可以先断言「正在删」的中间态，再放行看失败复原。
  /// 依赖「立即抛错」会让请求和复原挤在同一轮 microtask 里，动画根本来不及构建。
  Completer<void>? deleteGate;

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    final gate = deleteGate;
    if (gate != null) await gate.future;
    if (deleteError != null) throw deleteError!;
    deleted.add(path);
    // 真的从假目录里摘掉，才能验证「删完刷新后当前目录不再有这一行」。
    final slash = path.lastIndexOf('/');
    final parent = slash < 0 ? '' : path.substring(0, slash);
    final tree = trees[cfg.id];
    if (tree == null) return;
    final entries = tree[parent];
    if (entries == null) return;
    tree[parent] = entries.where((entry) => entry.path != path).toList();
  }
}

/// 带容量接口的假远端：用于验证根目录底部的容量信息显示与刷新重取。
class _QuotaFakeService extends FakeRemoteService implements RemoteQuotaReader {
  _QuotaFakeService(this.quota);

  RemoteStorageQuota? quota;
  int quotaCalls = 0;

  @override
  Future<RemoteStorageQuota?> readQuota(RemoteConfig cfg) async {
    quotaCalls++;
    return quota;
  }
}

/// 列表请求可被闸门卡住的容量假远端：观察刷新按钮在刷新期间的转圈动画。
class _GatedListService extends _QuotaFakeService {
  _GatedListService(super.quota);

  Completer<void>? listGate;

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    final gate = listGate;
    if (gate != null) await gate.future;
    return super.list(cfg, path);
  }
}

Future<void> _saveRemote(String id, String name) =>
    RemoteRepository(tmpRemotes()).save(
      RemoteConfig(
        id: id,
        name: name,
        kind: RemoteKind.webdav,
        webdav: WebDavRemoteConfig(
          url: 'https://dav.example.com/dav/',
          username: 'alice',
        ),
      ),
    );

void main() {
  late FakeRemoteService service;
  late Directory downloadDir;

  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
    service = FakeRemoteService();
    // 真实 I/O 必须在 setUp 里做：testWidgets 的假异步环境下 await 文件系统会挂住。
    downloadDir = await Directory.systemTemp.createTemp('remote_dl');
  });

  tearDown(() async {
    if (await downloadDir.exists()) await downloadDir.delete(recursive: true);
  });

  /// [overrides] 用于按用例替换 provider。`Override` 类型 flutter_riverpod 没有
  /// 导出，这里用 dynamic 承接，交给 ProviderScope 自己去匹配。
  Future<void> pumpPage(
    WidgetTester tester, {
    List<dynamic> overrides = const [],
  }) async {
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
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          remoteServiceProvider.overrideWithValue(service),
          ...overrides,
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

  testWidgets('鼠标后退键回到上一层目录', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', 'Photos', [
      const RemoteEntry(path: 'Photos/Sub', isDirectory: true),
    ]);
    await pumpPage(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(RemotePage)),
    );
    final browser = container.read(remoteBrowserProvider.notifier);
    browser.selectRemote('r1');
    browser.enter('Photos/Sub');
    await tester.pumpAndSettle();
    expect(container.read(remoteBrowserProvider).path, 'Photos/Sub');

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(RemotePage)),
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await gesture.up();
    await tester.pumpAndSettle();

    expect(container.read(remoteBrowserProvider).path, 'Photos');
  });

  testWidgets('系统返回键在子目录逐级返回上一层，根目录才退出应用', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', [
      const RemoteEntry(path: 'Photos/2026', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/2026', const []);
    await pumpPage(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(RemotePage)),
    );
    final browser = container.read(remoteBrowserProvider.notifier);
    browser.selectRemote('r1');
    browser.enter('Photos/2026');
    await tester.pumpAndSettle();

    // 记录发往系统的「退出应用」请求（SystemNavigator.pop）。
    final exitCalls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exitCalls.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    Future<void> pressBack() async {
      await messenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(
          const MethodCall('popRoute'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    // 子目录：返回键只退回上一层目录，不退出应用。
    await pressBack();
    expect(container.read(remoteBrowserProvider).path, 'Photos');
    expect(exitCalls, isEmpty);

    await pressBack();
    expect(container.read(remoteBrowserProvider).path, '');
    expect(exitCalls, isEmpty);

    // 根目录：不再拦截，交给系统退出应用。
    await pressBack();
    expect(container.read(remoteBrowserProvider).path, '');
    expect(exitCalls, hasLength(1));
  });

  testWidgets('lists entries with folders first and file metadata', (
    tester,
  ) async {
    await _saveRemote('r1', 'NAS');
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

  testWidgets('根目录底部显示总容量、剩余空间与使用率', (tester) async {
    await _saveRemote('r1', 'NAS');
    const gib = 1024 * 1024 * 1024;
    final quota = _QuotaFakeService(
      const RemoteStorageQuota(totalBytes: 100 * gib, usedBytes: 40 * gib),
    );
    service = quota..seed('r1', '', const []);
    await pumpPage(tester);

    expect(find.byKey(const Key('remote-quota')), findsOneWidget);
    expect(find.text('总：100.00 GB，剩：60.00 GB，使用率：40.00%'), findsOneWidget);
    expect(quota.quotaCalls, 1);
    // 必须在根目录底部区域，而不是地址栏里。
    expect(
      tester.getTopLeft(find.byKey(const Key('remote-quota'))).dy,
      greaterThan(tester.getCenter(find.byType(RemotePage)).dy),
    );
  });

  testWidgets('只在根目录显示容量信息，进入子目录隐藏', (tester) async {
    await _saveRemote('r1', 'NAS');
    const gib = 1024 * 1024 * 1024;
    final quota = _QuotaFakeService(
      const RemoteStorageQuota(totalBytes: 100 * gib, usedBytes: 40 * gib),
    );
    service = quota
      ..seed('r1', '', const [RemoteEntry(path: 'Photos', isDirectory: true)])
      ..seed('r1', 'Photos', const []);
    await pumpPage(tester);
    expect(find.byKey(const Key('remote-quota')), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(RemotePage)),
    );
    final browser = container.read(remoteBrowserProvider.notifier);
    browser.selectRemote('r1');
    browser.enter('Photos');
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('remote-quota')), findsNothing);
  });

  testWidgets('拿不到容量信息时隐藏', (tester) async {
    await _saveRemote('r1', 'NAS');
    final quota = _QuotaFakeService(null);
    service = quota..seed('r1', '', const []);
    await pumpPage(tester);

    expect(find.byKey(const Key('remote-quota')), findsNothing);
  });

  testWidgets('服务端不报配额时不显示空间信息', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', const []);
    await pumpPage(tester);

    expect(find.byKey(const Key('remote-quota')), findsNothing);
  });

  testWidgets('点刷新按钮重新获取容量信息', (tester) async {
    await _saveRemote('r1', 'NAS');
    const gib = 1024 * 1024 * 1024;
    final quota = _QuotaFakeService(
      const RemoteStorageQuota(totalBytes: 100 * gib, usedBytes: 40 * gib),
    );
    service = quota..seed('r1', '', const []);
    await pumpPage(tester);
    expect(quota.quotaCalls, 1);
    expect(find.text('总：100.00 GB，剩：60.00 GB，使用率：40.00%'), findsOneWidget);

    quota.quota = const RemoteStorageQuota(
      totalBytes: 100 * gib,
      usedBytes: 20 * gib,
    );
    await tester.tap(find.byKey(const Key('remote-refresh')));
    await tester.pumpAndSettle();

    expect(quota.quotaCalls, 2);
    expect(find.text('总：100.00 GB，剩：80.00 GB，使用率：20.00%'), findsOneWidget);
  });

  testWidgets('点刷新按钮：刷新期间转圈，刷新成功后停止', (tester) async {
    await _saveRemote('r1', 'NAS');
    const gib = 1024 * 1024 * 1024;
    final quota = _GatedListService(
      const RemoteStorageQuota(totalBytes: 100 * gib, usedBytes: 40 * gib),
    );
    service = quota..seed('r1', '', const []);
    await pumpPage(tester);

    Finder spinner() => find.descendant(
      of: find.byKey(const Key('remote-refresh')),
      matching: find.byType(CircularProgressIndicator),
    );
    expect(spinner(), findsNothing);
    expect(quota.listCalls, hasLength(1));

    final gate = Completer<void>();
    quota.listGate = gate;
    await tester.tap(find.byKey(const Key('remote-refresh')));
    await tester.pump();
    expect(spinner(), findsOneWidget);

    // 容量和列表并行刷新：列表还卡着时容量已经好了。
    expect(quota.quotaCalls, 2);

    // 转圈期间再点不会重复发请求。
    await tester.tap(find.byKey(const Key('remote-refresh')));
    await tester.pump();
    expect(quota.listCalls, hasLength(1));
    expect(quota.quotaCalls, 2);

    gate.complete();
    quota.listGate = null;
    await tester.pumpAndSettle();

    expect(spinner(), findsNothing);
    expect(quota.listCalls, hasLength(2));
    expect(quota.quotaCalls, 2);
  });

  testWidgets('点击文件不弹任何提示框', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'a.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();

    // 远端文件没有「打开」动作，下载/重命名/删除都在行尾菜单里。
    // 单击只当点空气：不弹对话框、不进目录、不触发列表刷新。
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('提示'), findsNothing);
    expect(find.text('确定'), findsNothing);
    expect(service.listCalls, hasLength(1));
  });

  testWidgets('long press opens the row menu below the entry', (tester) async {
    await _saveRemote('r1', 'NAS');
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
    // 剪贴板那套已经从菜单里撤掉：跨目录搬运统一走「复制到 / 移动到」。
    expect(find.text('复制'), findsNothing);
    expect(find.text('剪切'), findsNothing);
    expect(find.text('粘贴'), findsNothing);
    expect(tester.getTopLeft(find.text('下载')).dy, greaterThan(rowBottom - 1));
  });

  testWidgets('菜单最后一项是「属性」，在删除下方', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'a.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    await tester.longPress(find.text('a.txt'));
    await tester.pumpAndSettle();

    expect(find.text('属性'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('属性')).dy,
      greaterThan(tester.getTopLeft(find.text('删除')).dy),
    );
  });

  testWidgets('属性弹框显示文件大小与创建/修改时间', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      RemoteEntry(
        path: 'a.txt',
        isDirectory: false,
        size: 2048,
        created: DateTime(2026, 1, 2, 3, 4, 5),
        modified: DateTime(2026, 12, 1, 9, 30),
      ),
    ]);
    await pumpPage(tester);

    await tester.longPress(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('属性'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('大小')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('2.0 KB')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('2026-01-02 03:04:05')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('2026-12-01 09:30:00')),
      findsOneWidget,
    );
    // 文件没有「包含」这一行。
    expect(
      find.descendant(of: dialog, matching: find.text('包含')),
      findsNothing,
    );
  });

  testWidgets('属性弹框统计文件夹的递归大小与包含数量', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', [
      const RemoteEntry(path: 'Photos/a.txt', isDirectory: false, size: 1024),
      const RemoteEntry(path: 'Photos/sub', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/sub', [
      const RemoteEntry(
        path: 'Photos/sub/b.bin',
        isDirectory: false,
        size: 2048,
      ),
    ]);
    await pumpPage(tester);

    await tester.longPress(find.text('Photos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('属性'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    // 1024 + 2048 = 3072 字节；统计要递归到 sub 里。
    expect(
      find.descendant(of: dialog, matching: find.textContaining('3.0 KB')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('2 个文件，1 个文件夹')),
      findsOneWidget,
    );
  });

  testWidgets('多选删除弹出进度框，删完自动关闭并收起工具栏', (tester) async {
    await _saveRemote('r1', 'NAS');
    final gate = Completer<void>();
    final remover = _DeletingFakeService()..deleteGate = gate;
    // 复用 pumpPage 里的 service 覆盖，避免同一个 provider 覆盖两次。
    service = remover;
    remover.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
      const RemoteEntry(path: 'a.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    // 长按条目 → 菜单里的「多选」，底部工具栏出现且该条已选中。
    await tester.longPress(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    expect(find.text('删除选中'), findsOneWidget);

    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    // 请求还挂在 gate 上：进度框留在屏幕上，列表里的行不动。
    expect(find.text('正在删除…'), findsOneWidget);
    expect(find.text('已完成 0 / 1'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget, reason: '删除过程中列表不提前挪走行');

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('正在删除…'), findsNothing, reason: '全部成功应自动关闭进度框');
    expect(remover.deleted, ['a.txt']);
    expect(find.text('删除选中'), findsNothing, reason: '删除成功后应退出多选、收起底部工具栏');
    // 删除结束后刷新的是当前目录，条目也就从列表里消失。
    expect(service.listCalls.last, (remoteId: 'r1', path: ''));
    expect(find.text('a.txt'), findsNothing);
  });

  testWidgets('多选删除失败时进度框列出失败项与原因', (tester) async {
    await _saveRemote('r1', 'NAS');
    final gate = Completer<void>();
    final remover = _DeletingFakeService()
      ..deleteGate = gate
      ..deleteError = const AppError(
        AppErrorCategory.network,
        code: 'webdav.deleteFailed',
        message: '503 Service Unavailable',
      );
    service = remover;
    remover.seed('r1', '', [
      const RemoteEntry(path: 'a.txt', isDirectory: false),
      const RemoteEntry(path: 'b.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    await tester.longPress(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    gate.complete();
    await tester.pumpAndSettle();

    // 失败后停在结果态：哪一项、什么原因都列出来，不会自己消失。
    expect(find.text('删除未完成'), findsOneWidget);
    expect(find.text('失败 2 项'), findsOneWidget);
    expect(
      find.text('webdav.deleteFailed · 503 Service Unavailable'),
      findsNWidgets(2),
      reason: '每个失败项都要带原因',
    );

    await tester.tap(find.byKey(const Key('remote-delete-close')));
    await tester.pumpAndSettle();
    expect(find.text('删除选中'), findsNothing, reason: '关框后退出多选');
    expect(service.listCalls.last, (
      remoteId: 'r1',
      path: '',
    ), reason: '关框后刷新列表，别让行停在旧状态');
  });

  testWidgets('删除进度框可取消：停止后续删除并说明已删项', (tester) async {
    await _saveRemote('r1', 'NAS');
    final gate = Completer<void>();
    final remover = _DeletingFakeService()..deleteGate = gate;
    service = remover;
    remover.seed('r1', '', [
      const RemoteEntry(path: 'a.txt', isDirectory: false),
      const RemoteEntry(path: 'b.txt', isDirectory: false),
      const RemoteEntry(path: 'c.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    await tester.longPress(find.text('a.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('remote-delete-cancel')));
    await tester.pump();
    expect(find.text('正在取消…'), findsOneWidget);

    // 放行当前这一项：请求已经发出，撤不回来；后面两项不再发。
    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('删除已取消'), findsOneWidget);
    expect(find.text('已停止，剩余文件没有删除。'), findsOneWidget);
    expect(find.text('已删除 1 项'), findsOneWidget, reason: '取消时要说明哪些文件已经删掉了');
    expect(remover.deleted, ['a.txt']);

    await tester.tap(find.byKey(const Key('remote-delete-close')));
    await tester.pumpAndSettle();
    expect(find.text('删除选中'), findsNothing, reason: '取消后也退出多选');
    expect(service.listCalls.last, (remoteId: 'r1', path: ''));
    expect(find.text('a.txt'), findsNothing, reason: '刷新后已删的项从列表消失');
    expect(find.text('b.txt'), findsOneWidget, reason: '没删到的项还在');
  });

  testWidgets('switches device and resets the path', (tester) async {
    // 设备按保存顺序展示：先保存 Backup，启动时默认选中它。
    await _saveRemote('r2', 'Backup');
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'Photos', isDirectory: true),
    ]);
    service.seed('r1', 'Photos', const []);
    service.seed('r2', '', [
      const RemoteEntry(path: 'b.txt', isDirectory: false),
    ]);
    await pumpPage(tester);

    // Remotes keep their saved order, so "Backup" (saved first) is selected.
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
    await _saveRemote('r1', 'NAS');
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
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', const []);
    await pumpPage(tester);

    expect(find.text('此文件夹为空'), findsOneWidget);
  });

  testWidgets('surfaces listing errors and retries', (tester) async {
    await _saveRemote('r1', 'NAS');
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
    await _saveRemote('r1', 'NAS');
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
    // 成功不弹底部提示，列表里出现新目录即可。
    expect(find.text('文件夹已创建'), findsNothing);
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
    await _saveRemote('r1', 'NAS');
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

  testWidgets('下载：选目录 → 记住路径 → 作为下载任务留着（多条不覆盖）', (tester) async {
    await _saveRemote('r1', 'NAS');
    service.seed('r1', '', [
      const RemoteEntry(path: 'a.txt', isDirectory: false, size: 12),
    ]);
    final picker = _FakeLocalPicker(downloadDir.path);
    // 预置一个「上次选的目录」，避开测试环境里拿不到系统下载目录的兜底分支。
    final dirStore = _MemoryDownloadDirStore(SettingsRepository(tmpSettings()))
      ..value = '/previous/place';

    await pumpPage(
      tester,
      overrides: [
        pathPickerProvider.overrideWithValue(picker),
        downloadDirStoreProvider.overrideWithValue(dirStore),
        transferTaskStoreProvider.overrideWith(
          (ref) async => _MemoryTransferTaskStore(),
        ),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(RemotePage)),
    );

    Future<void> download() async {
      final before = container.read(transferTasksProvider).tasks.length;
      await tester.longPress(find.text('a.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载'));
      await tester.pump();
      // 下载链路里有真实文件 I/O：fake-async 下单次让出未必够，反复
      // runAsync + pump 直到这一条新任务收尾。
      for (var i = 0; i < 200; i++) {
        final tasks = container.read(transferTasksProvider).tasks;
        if (tasks.length > before && !tasks.first.active) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await download();

    // 选择框定位到上次的目录。
    expect(picker.initials, ['/previous/place']);
    // 选完立刻记住新目录。
    expect(dirStore.value, downloadDir.path);
    // 下载交给下载任务链：进度页里能看到这一条，而且它落了记录。
    final tasks = container.read(transferTasksProvider).tasks;
    expect(tasks.single.label, 'a.txt');
    expect(tasks.single.status, TransferTaskStatus.success);
    expect(tasks.single.doneFiles, 1);

    await download();

    // 第二次选择框的初始目录就是上次选的那个。
    expect(picker.initials, ['/previous/place', downloadDir.path]);
    // 第二条下载追加进列表，第一条不会被覆盖。
    final after = container.read(transferTasksProvider).tasks;
    expect(after, hasLength(2));
    expect(after.last.label, 'a.txt');
  });
}
