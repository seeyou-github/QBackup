import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_planner.dart';
import 'package:qbackup/domain/run/compress_run.dart';
import 'package:qbackup/features/diff/presentation/diff_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
  ),
);

void main() {
  late FakeRemoteService service;
  late MemoryCompressSnapshotStore store;
  late Directory dir;

  setUp(() async {
    await resetTmpConfig();
    service = FakeRemoteService();
    store = MemoryCompressSnapshotStore();
    await RemoteRepository(tmpRemotes()).save(_remote);
    dir = await Directory.systemTemp.createTemp('compress_diff_page');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Task task({List<RootSelection>? roots}) => Task(
    id: 't1',
    name: '照片备份',
    direction: SyncDirection.localToRemoteSync,
    mode: TransferMode.compress,
    local: LocalRoot.path(dir.path),
    remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
    compress: CompressConfig(
      outputPath: '${dir.path}/out',
      roots: roots ?? const [RootSelection(relPath: 'Camera')],
    ),
    createdAt: DateTime.utc(2026, 12, 2),
    updatedAt: DateTime.utc(2026, 12, 2),
  );

  /// `testWidgets` 体内是 fake-async 区，真实文件 IO 必须放进 `runAsync`。
  Future<void> write(WidgetTester tester, String name, String content) async {
    await tester.runAsync(() async {
      final file = File('${dir.path}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    });
  }

  /// 差异扫描含真实 IO，用 `until` 谓词等目标状态（刷新时 Riverpod 会保留旧数据）。
  Future<void> settleScan(
    WidgetTester tester, {
    bool Function()? until,
    String? reason,
  }) async {
    await tester.pump();
    var done = false;
    for (var i = 0; i < 400; i++) {
      if (until != null
          ? until()
          : find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        done = true;
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done, isTrue, reason: reason ?? '压缩差异扫描未在 4 秒内完成');
    await tester.pumpAndSettle();
  }

  Future<void> pumpPage(WidgetTester tester, Task value) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          remoteServiceProvider.overrideWithValue(service),
          compressSnapshotStoreProvider.overrideWith((ref) async => store),
        ],
        child: MaterialApp(
          home: DiffPage(task: value),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settleScan(tester);
  }

  testWidgets('产物内变动过多时先放一页，点加载更多再放', (tester) async {
    // 变动行按路径字典序排，文件名要补零才能保证 f119 排在最后一页。
    String name(int i) => 'Camera/f${i.toString().padLeft(3, '0')}.jpg';
    for (var i = 0; i < 120; i++) {
      await write(tester, name(i), 'x');
    }

    await pumpPage(tester, task());

    expect(find.text('新增 120'), findsOneWidget);
    // 一页 100 行：第 101 行往后不建，只剩一个「加载更多」。
    expect(
      find.byKey(const Key('compress-row-Camera/f000.jpg')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('compress-row-Camera/f119.jpg')), findsNothing);
    final more = find.byKey(const Key('compress-diff-more-Camera.zip'));
    expect(more, findsOneWidget);
    expect(find.textContaining('还有 20 项'), findsOneWidget);

    // 整行都在 Column 里已经建出来了，但点击坐标会落在 Scaffold body 的
    // 裁剪区外；直接调按钮回调验证分页状态。
    final button = find.descendant(of: more, matching: find.byType(TextButton));
    tester.widget<TextButton>(button).onPressed!();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('compress-row-Camera/f119.jpg')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('compress-diff-more-Camera.zip')),
      findsNothing,
    );
  });

  testWidgets('首次运行：产物分组、首次提示与新增计数', (tester) async {
    await write(tester, 'Camera/a.jpg', 'aaaa');
    await write(tester, 'Camera/sub/b.txt', 'bb');

    await pumpPage(tester, task());

    expect(find.text('差异：照片备份'), findsOneWidget);
    expect(find.text('Camera.zip'), findsOneWidget);
    expect(find.textContaining('首次运行，全量压缩'), findsOneWidget);
    expect(find.text('首次运行：全部选中根都会重新压缩。'), findsOneWidget);
    expect(find.text('新增 2'), findsOneWidget);
    expect(find.text('待重建 1'), findsOneWidget);
    expect(find.text('开始执行'), findsOneWidget);
    // 每个变化行都挂在对应产物下。
    expect(find.byKey(const Key('compress-row-Camera/a.jpg')), findsOneWidget);
    expect(
      find.byKey(const Key('compress-row-Camera/sub/b.txt')),
      findsOneWidget,
    );
  });

  testWidgets('内容未变：显示无需压缩，不出现开始按钮', (tester) async {
    await write(tester, 'Camera/a.jpg', 'aaaa');
    await store.save(
      't1',
      CompressSnapshot(
        artifacts: {
          'Camera.zip': ArtifactState(
            name: 'Camera.zip',
            files: {
              'Camera/a.jpg': FsEntry(
                path: 'Camera/a.jpg',
                isDirectory: false,
                size: 4,
              ),
            },
          ),
        },
      ),
    );
    service.seed('r1', 'backup', [
      const RemoteEntry(
        path: 'backup/Camera.zip',
        isDirectory: false,
        size: 40,
      ),
    ]);

    await pumpPage(tester, task());

    expect(find.text('无需压缩'), findsOneWidget);
    expect(find.text('跳过 1'), findsOneWidget);
    expect(find.text('开始执行'), findsNothing);
  });

  testWidgets('改一个文件：仅该根产物待重建，并标出原因', (tester) async {
    await write(tester, 'Camera/a.jpg', 'aaaa');
    await write(tester, 'Music/x.mp3', 'xxxx');
    await store.save(
      't1',
      CompressSnapshot(
        artifacts: {
          'Camera.zip': ArtifactState(
            name: 'Camera.zip',
            files: {
              'Camera/a.jpg': FsEntry(
                path: 'Camera/a.jpg',
                isDirectory: false,
                size: 1,
              ),
            },
          ),
          'Music.zip': ArtifactState(
            name: 'Music.zip',
            files: {
              'Music/x.mp3': FsEntry(
                path: 'Music/x.mp3',
                isDirectory: false,
                size: 4,
              ),
            },
          ),
        },
      ),
    );
    service.seed('r1', 'backup', [
      const RemoteEntry(
        path: 'backup/Camera.zip',
        isDirectory: false,
        size: 40,
      ),
      const RemoteEntry(path: 'backup/Music.zip', isDirectory: false, size: 40),
    ]);

    await pumpPage(
      tester,
      task(
        roots: const [
          RootSelection(relPath: 'Camera'),
          RootSelection(relPath: 'Music'),
        ],
      ),
    );

    expect(find.text('Camera.zip'), findsOneWidget);
    expect(find.textContaining('文件有变化'), findsOneWidget);
    expect(find.text('修改 1'), findsOneWidget);
    // 未变化的 Music.zip 默认被「仅显示待重建」过滤掉。
    expect(find.text('Music.zip'), findsNothing);
    expect(find.text('跳过 1'), findsOneWidget);

    await tester.tap(find.text('仅显示待重建'));
    await tester.pumpAndSettle();
    expect(find.text('Music.zip'), findsOneWidget);
    expect(find.textContaining('内容未变，跳过'), findsOneWidget);
  });

  testWidgets('删掉一个根：旧产物进入待清理并列出其文件', (tester) async {
    await write(tester, 'Camera/a.jpg', 'aaaa');
    await store.save(
      't1',
      CompressSnapshot(
        artifacts: {
          'Camera.zip': ArtifactState(
            name: 'Camera.zip',
            files: {
              'Camera/a.jpg': FsEntry(
                path: 'Camera/a.jpg',
                isDirectory: false,
                size: 4,
              ),
            },
          ),
          'Old.zip': ArtifactState(
            name: 'Old.zip',
            files: {
              'Old/gone.jpg': FsEntry(
                path: 'Old/gone.jpg',
                isDirectory: false,
                size: 9,
              ),
            },
          ),
        },
      ),
    );
    service.seed('r1', 'backup', [
      const RemoteEntry(
        path: 'backup/Camera.zip',
        isDirectory: false,
        size: 40,
      ),
      const RemoteEntry(path: 'backup/Old.zip', isDirectory: false, size: 40),
    ]);

    await pumpPage(tester, task());

    expect(find.text('不再产出的产物'), findsOneWidget);
    expect(find.byKey(const Key('compress-stale-Old.zip')), findsOneWidget);
    expect(find.text('Old/gone.jpg'.split('/').last), findsOneWidget);
    expect(find.textContaining('同步将删除'), findsWidgets);
    expect(find.text('待清理 1'), findsOneWidget);
  });

  testWidgets('压缩任务配置不合法时展示错误态', (tester) async {
    await write(tester, 'Camera/a.jpg', 'aaaa');

    final broken = Task(
      id: 't2',
      name: '坏任务',
      direction: SyncDirection.localToRemoteSync,
      mode: TransferMode.compress,
      local: LocalRoot.path(dir.path),
      remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
      compress: const CompressConfig(outputPath: '', roots: []),
      createdAt: DateTime.utc(2026, 12, 2),
      updatedAt: DateTime.utc(2026, 12, 2),
    );

    await pumpPage(tester, broken);

    // 错误态展示 AppError.summary，即 `code · message`，所以用包含匹配。
    expect(find.textContaining('compress.invalid'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
