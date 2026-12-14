import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/features/common/path_picker.dart';
import 'package:qbackup/features/compress_tasks/presentation/compress_task_editor_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fakes.dart';
import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

class _FakePicker implements PathPicker {
  _FakePicker(this.results);

  final List<String?> results;
  int _calls = 0;

  @override
  Future<String?> pickLocalDirectory({
    String? initial,
    String? confirmButtonText,
  }) async {
    final index = _calls < results.length ? _calls : results.length - 1;
    _calls++;
    return results[index];
  }

  @override
  Future<String?> pickRemoteDirectory(
    BuildContext context, {
    required dynamic remote,
    String? initial,
  }) async => null;
}

Map<String, FsEntry> _entries() {
  final when = DateTime.utc(2026, 1, 1);
  FsEntry file(String path, int size) =>
      FsEntry(path: path, isDirectory: false, size: size, modified: when);
  return {
    // Empty 是空文件夹：文件树里没有它的节点（树只按文件建目录），
    // 但勾选清单必须能列出它，否则空文件夹永远选不上。
    for (final dir in ['Docs', 'Docs/Hot', 'Pics', 'cache', 'Empty'])
      dir: FsEntry(path: dir, isDirectory: true),
    'Docs/a.txt': file('Docs/a.txt', 3),
    'Docs/Hot/h.txt': file('Docs/Hot/h.txt', 3),
    'Pics/p.txt': file('Pics/p.txt', 3),
    'cache/x.bin': file('cache/x.bin', 9),
    // 根目录散文件：「仅压缩选中的文件夹」清单里要和文件夹一起列出来。
    'a.txt': file('a.txt', 3),
    'b.txt': file('b.txt', 3),
  };
}

Future<FakeTaskService> _pump(
  WidgetTester tester, {
  Task? initial,
  PathPicker? picker,
  ExcludeRuleSet global = const ExcludeRuleSet(),
  Size size = const Size(1000, 2400),
  List<dynamic> overrides = const [],
}) async {
  final service = FakeTaskService();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const Scaffold(body: Text('home')),
      ),
      GoRoute(
        path: '/edit',
        builder: (_, _) => CompressTaskEditorPage(
          initial: initial,
          entries: _entries(),
          globalExcludes: global,
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        taskServiceProvider.overrideWithValue(service),
        pathPickerProvider.overrideWithValue(
          picker ?? _FakePicker(const ['/data/src', '/data/out']),
        ),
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
  router.push('/edit');
  await tester.pumpAndSettle();
  return service;
}

/// 在树行的指定节点上点右键：桌面端弹排除菜单的入口。
Future<void> _secondaryTap(WidgetTester tester, String nodeKey) async {
  await tester.tap(
    find.byKey(Key(nodeKey)),
    buttons: kSecondaryButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('树默认全选、没有全选框，一级目录直接给加密下拉', (tester) async {
    final initial = Task(
      id: 't1',
      name: '压缩',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.md5,
      local: const LocalRoot.path('/data/src'),
      compress: const CompressConfig(outputPath: '/data/out', roots: []),
      remote: const LocalTarget(path: '/data/out'),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await _pump(tester, initial: initial);

    expect(find.text('选择压缩内容'), findsOneWidget);
    // 3.2：不再有「全选」。
    expect(find.text('全选'), findsNothing);
    // 3.3：没有多选框。
    expect(find.byType(Checkbox), findsNothing);
    // 一级子文件夹右侧是加密下拉。
    expect(find.byKey(const Key('compress-scope-Docs')), findsOneWidget);
    expect(find.text('不加密'), findsWidgets);
    expect(find.byKey(const Key('compress-expand-Docs')), findsOneWidget);
  });

  testWidgets('根目录下的非文件夹文件也进树：只显示、不带勾选框', (tester) async {
    await _pump(tester);
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();

    // 一级子文件夹和根目录散文件一起摆出来：只列文件夹会让用户以为这些
    // 文件被漏掉了（它们不压缩，执行时原样复制到保存文件夹）。
    expect(find.byKey(const Key('compress-node-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-node-a.txt')), findsOneWidget);
    expect(find.byKey(const Key('compress-node-b.txt')), findsOneWidget);
    // 散文件用文件图标，与文件夹一眼分得开。
    expect(find.byIcon(Icons.description), findsNWidgets(2));
    // 普通模式没有勾选框：这些文件总是会被复制，不需要单独挑。
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byKey(const Key('compress-pick-check-a.txt')), findsNothing);
  });

  testWidgets('星标标记高频后一级目录出现「高频」标签', (tester) async {
    final initial = Task(
      id: 't1',
      name: '压缩',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.md5,
      local: const LocalRoot.path('/data/src'),
      compress: const CompressConfig(outputPath: '/data/out', roots: []),
      remote: const LocalTarget(path: '/data/out'),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await _pump(tester, initial: initial);
    expect(find.text('高频'), findsNothing);

    await tester.tap(find.byKey(const Key('compress-expand-Docs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-star-Docs/Hot')));
    await tester.pumpAndSettle();

    expect(find.text('高频'), findsOneWidget);
  });

  testWidgets('命中最外层排除规则的目录变灰并带「排除」标签', (tester) async {
    final initial = Task(
      id: 't1',
      name: '压缩',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.md5,
      local: const LocalRoot.path('/data/src'),
      compress: const CompressConfig(
        outputPath: '/data/out',
        roots: [],
        exclude: ExcludeRuleSet(dirs: ['cache']),
      ),
      remote: const LocalTarget(path: '/data/out'),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await _pump(tester, initial: initial);

    expect(find.text('排除'), findsOneWidget);
  });

  testWidgets('右键文件夹弹出排除菜单：任务级规则写进任务', (tester) async {
    final service = await _pump(tester);
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();

    await _secondaryTap(tester, 'compress-node-Docs');
    // 文件夹的菜单只有「文件夹」两档；文案里带作用范围，避免点错。
    expect(find.text('排除此文件夹（任务级）'), findsOneWidget);
    expect(find.text('排除此文件夹（全局）'), findsOneWidget);
    expect(find.text('排除此文件（任务级）'), findsNothing);

    await tester.tap(find.text('排除此文件夹（任务级）'));
    await tester.pumpAndSettle();
    expect(find.text('排除'), findsWidgets, reason: '加规则后树里要立刻标出排除');

    await tester.enterText(find.byKey(const Key('compress-task-name')), '压缩');
    await tester.tap(find.byKey(const Key('compress-task-output')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-task-save')));
    await tester.pumpAndSettle();

    final task = service.created.single;
    // 一级文件夹的相对路径就是名字本身：没有更小的范围可写。
    expect(task.compress!.exclude.dirs, ['Docs']);
  });

  testWidgets('右键嵌套文件夹：规则写相对路径，只排这一个', (tester) async {
    final service = await _pump(tester);
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-expand-Docs')));
    await tester.pumpAndSettle();

    await _secondaryTap(tester, 'compress-node-Docs/Hot');
    await tester.tap(find.text('排除此文件夹（任务级）'));
    await tester.pumpAndSettle();

    // 只有 Hot 被标排除，同级的 a.txt 还得留着——规则是路径不是名字，
    // 引擎按整条相对路径匹配，不会波及其它层级里的同名文件夹。
    expect(find.text('排除'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('compress-task-name')), '压缩');
    await tester.tap(find.byKey(const Key('compress-task-output')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-task-save')));
    await tester.pumpAndSettle();

    final task = service.created.single;
    expect(task.compress!.exclude.dirs, ['Docs/Hot']);
  });

  testWidgets('右键文件可加全局排除规则，落盘并立刻置灰', (tester) async {
    // 全局规则要真的写盘：widget 测试里换内存版配置存储，否则 IO 会挂住。
    useMemoryConfig();
    final service = await _pump(
      tester,
      overrides: [configStoreProvider.overrideWithValue(tmpConfigStore())],
    );
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-expand-Docs')));
    await tester.pumpAndSettle();

    await _secondaryTap(tester, 'compress-node-Docs/a.txt');
    expect(find.text('排除此文件（任务级）'), findsOneWidget);
    expect(find.text('排除此文件（全局）'), findsOneWidget);
    expect(find.text('排除此文件夹（任务级）'), findsNothing);

    await tester.tap(find.text('排除此文件（全局）'));
    await tester.pumpAndSettle();

    expect(find.text('排除'), findsOneWidget, reason: '全局规则要立刻作用在树上');
    // 文件规则是「相对路径」，最后一段才是文件名+扩展名。
    final stored = await tmpExcludes().read();
    expect((stored['files'] as List?)?.cast<String>(), contains('Docs/a.txt'));
    expect(service.created, isEmpty, reason: '全局规则独立落盘，不该顺手建任务');
  });

  testWidgets('移动端长按树行也能弹出排除菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _pump(tester);
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const Key('compress-node-Docs')));
    await tester.pumpAndSettle();

    expect(find.text('排除此文件夹（任务级）'), findsOneWidget);
    expect(find.text('排除此文件夹（全局）'), findsOneWidget);
  });

  testWidgets('保存后得到压缩任务：mode=compress、默认 MD5、根目录来自文件树', (tester) async {
    final service = await _pump(tester);

    // 默认档是「文件大小与修改时间」，并在下方说明漏检边界。
    expect(find.text('文件大小与修改时间'), findsOneWidget);
    expect(find.textContaining('只比较文件大小与修改时间'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('compress-task-name')), '目录压缩');
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-task-output')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-task-save')));
    await tester.pumpAndSettle();

    expect(service.created, hasLength(1));
    final task = service.created.single;
    expect(task.name, '目录压缩');
    expect(task.mode, TransferMode.compress);
    expect(task.checksum, ChecksumPolicy.size);
    expect(task.local.path, '/data/src');
    expect(task.compress!.outputPath, '/data/out');
    expect(task.compress!.roots.map((root) => root.relPath), [
      'Docs',
      'Pics',
      'cache',
    ]);
    expect(task.compress!.roots.every((root) => root.selected), isTrue);
  });

  testWidgets('选中的校验方式会写进任务', (tester) async {
    final service = await _pump(tester);

    await tester.enterText(find.byKey(const Key('compress-task-name')), 'SHA1');
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-task-output')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('compress-task-checksum')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SHA-1').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('compress-task-save')));
    await tester.pumpAndSettle();

    expect(service.created.single.checksum, ChecksumPolicy.sha1);
  });

  testWidgets('窄屏下文件树不溢出', (tester) async {
    final initial = Task(
      id: 't1',
      name: '压缩',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.md5,
      local: const LocalRoot.path('/data/src'),
      compress: const CompressConfig(outputPath: '/data/out', roots: []),
      remote: const LocalTarget(path: '/data/out'),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await _pump(tester, initial: initial, size: const Size(380, 1600));

    expect(find.byKey(const Key('compress-node-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-scope-Docs')), findsOneWidget);
  });

  testWidgets('后缀默认值随密码提示切换，并写进任务配置', (tester) async {
    final service = await _pump(tester);

    String textOf(String key) =>
        tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

    await tester.enterText(find.byKey(const Key('compress-task-name')), '后缀');
    // 先选源目录，页面才会建出控制器；之后改提示才会联动后缀。
    await tester.tap(find.byKey(const Key('compress-task-source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('compress-task-output')));
    await tester.pumpAndSettle();

    // 新任务：高频 _Data、加密 _【加密】。
    expect(textOf('compress-task-hot-suffix'), '_Data');
    expect(textOf('compress-task-encrypted-suffix'), '_【加密】');

    await tester.enterText(
      find.byKey(const Key('compress-task-password-hint')),
      '家里的 NAS',
    );
    await tester.pumpAndSettle();
    // 填了提示，加密后缀把提示内容包进「_【】」。
    expect(textOf('compress-task-encrypted-suffix'), '_【家里的 NAS】');

    await tester.enterText(
      find.byKey(const Key('compress-task-hot-suffix')),
      '_Hot',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('compress-task-save')));
    await tester.pumpAndSettle();

    final config = service.created.single.compress!;
    expect(config.highFreq.suffix, '_Hot');
    expect(config.encryptedSuffix, '_【家里的 NAS】');
  });

  testWidgets('还没选源目录时，加密后缀也实时跟着密码提示走', (tester) async {
    await _pump(tester);

    String textOf(String key) =>
        tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

    // 这时候控制器还没建出来（没选源目录），后缀照样得跟着提示实时变。
    await tester.enterText(
      find.byKey(const Key('compress-task-password-hint')),
      '123',
    );
    await tester.pumpAndSettle();
    expect(textOf('compress-task-encrypted-suffix'), '_【123】');

    // 手改过后缀就锁住，再改提示不再覆盖。
    await tester.enterText(
      find.byKey(const Key('compress-task-encrypted-suffix')),
      '_Locked',
    );
    await tester.enterText(
      find.byKey(const Key('compress-task-password-hint')),
      '456',
    );
    await tester.pumpAndSettle();
    expect(textOf('compress-task-encrypted-suffix'), '_Locked');
  });

  group('仅压缩选中的文件夹', () {
    Task task() => Task(
      id: 't1',
      name: '压缩',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.md5,
      local: const LocalRoot.path('/data/src'),
      compress: const CompressConfig(outputPath: '/data/out', roots: []),
      remote: const LocalTarget(path: '/data/out'),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

    testWidgets('开关默认关闭；开启后树还在，只有一级行多出勾选框', (tester) async {
      await _pump(tester, initial: task());

      // 关着：树照旧，没有复选框；根目录散文件照样进树（它们不压缩，
      // 执行时原样复制，只列文件夹会让人以为这些文件被漏掉了）。
      expect(
        find.byKey(const Key('compress-task-only-selected')),
        findsOneWidget,
      );
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byKey(const Key('compress-node-Docs')), findsOneWidget);
      expect(find.byKey(const Key('compress-node-a.txt')), findsOneWidget);
      expect(find.byKey(const Key('compress-node-b.txt')), findsOneWidget);

      await tester.tap(find.byKey(const Key('compress-task-only-selected')));
      await tester.pumpAndSettle();

      // 开着：树保留（一级行仍是加密下拉，子层仍是高频星标），一级行末尾
      // 多一个勾选框。
      expect(find.byKey(const Key('compress-node-Docs')), findsOneWidget);
      expect(find.byKey(const Key('compress-scope-Docs')), findsOneWidget);

      // 一级子文件夹 + 根目录散文件都有勾选框，且默认全不勾。
      for (final name in ['Docs', 'Pics', 'cache', 'a.txt', 'b.txt']) {
        expect(
          find.byKey(Key('compress-pick-check-$name')),
          findsOneWidget,
          reason: '清单里应该有 $name',
        );
        final box = tester.widget<Checkbox>(
          find.byKey(Key('compress-pick-check-$name')),
        );
        expect(box.value, isFalse, reason: '$name 默认不该被勾选');
      }

      // 子层不给勾选框：白名单只认一级，给了会让人以为能单独挑子目录。
      // 但子层的高频星标照旧可用——勾选模式不影响高频标记。
      await tester.tap(find.byKey(const Key('compress-expand-Docs')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('compress-node-Docs/Hot')), findsOneWidget);
      expect(find.byKey(const Key('compress-star-Docs/Hot')), findsOneWidget);
      expect(
        find.byKey(const Key('compress-pick-check-Docs/Hot')),
        findsNothing,
      );
    });

    testWidgets('只勾一个文件夹与一个散文件：保存后配置里只有这两项', (tester) async {
      final service = await _pump(tester);

      await tester.enterText(
        find.byKey(const Key('compress-task-name')),
        '挑着压',
      );
      await tester.tap(find.byKey(const Key('compress-task-source')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compress-task-output')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('compress-task-only-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compress-pick-check-Docs')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compress-pick-check-b.txt')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('compress-task-save')));
      await tester.pumpAndSettle();

      final config = service.created.single.compress!;
      expect(config.onlySelected, isTrue);
      expect(config.selectedItems, {'Docs', 'b.txt'});
      // 散文件不产包；未勾选的文件夹留着但标记为未选中，只有 Docs 参与压缩。
      expect(
        config.roots.where((root) => root.selected).map((root) => root.relPath),
        ['Docs'],
      );
    });

    testWidgets('勾选模式下空文件夹也在清单里，勾上就能保存', (tester) async {
      final service = await _pump(tester);

      await tester.enterText(
        find.byKey(const Key('compress-task-name')),
        '空目录也要压',
      );
      await tester.tap(find.byKey(const Key('compress-task-source')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compress-task-output')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('compress-task-only-selected')));
      await tester.pumpAndSettle();

      // 空目录在文件树里没有节点，勾选清单必须给它补一行。
      expect(find.byKey(const Key('compress-node-Empty')), findsOneWidget);
      await tester.tap(find.byKey(const Key('compress-pick-check-Empty')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('compress-task-save')));
      await tester.pumpAndSettle();

      final config = service.created.single.compress!;
      expect(config.selectedItems, {'Empty'});
      expect(
        config.roots.where((root) => root.selected).map((root) => root.relPath),
        ['Empty'],
      );
    });

    testWidgets('一个都没勾就保存：弹提示、不建任务', (tester) async {
      final service = await _pump(tester);

      await tester.enterText(find.byKey(const Key('compress-task-name')), '空选');
      await tester.tap(find.byKey(const Key('compress-task-source')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compress-task-output')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('compress-task-only-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compress-task-save')));
      await tester.pumpAndSettle();

      expect(find.text('请至少勾选一个要压缩的文件夹或文件'), findsOneWidget);
      expect(service.created, isEmpty);
    });
  });
}
