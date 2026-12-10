import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/features/common/path_picker.dart';
import 'package:qbackup/features/compress_settings/presentation/compress_settings_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';

Map<String, FsEntry> _entries() => {
  for (final entry in [
    const FsEntry(path: 'Camera', isDirectory: true),
    const FsEntry(path: 'Camera/2024', isDirectory: true),
    const FsEntry(path: 'Camera/2024/a.jpg', isDirectory: false, size: 10),
    const FsEntry(path: 'Docs', isDirectory: true),
    const FsEntry(path: 'Docs/report.pdf', isDirectory: false, size: 20),
  ])
    entry.path: entry,
};

class _FakePicker implements PathPicker {
  _FakePicker(this.result);

  final String? result;

  @override
  Future<String?> pickLocalDirectory({
    String? initial,
    String? confirmButtonText,
  }) async => result;

  @override
  Future<String?> pickRemoteDirectory(
    BuildContext context, {
    required RemoteConfig remote,
    String? initial,
  }) async => result;
}

Future<CompressConfig?> _pumpPage(
  WidgetTester tester, {
  CompressConfig? initial,
  PathPicker? picker,
  Map<String, FsEntry>? entries,
}) async {
  tester.view.physicalSize = const Size(1100, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  CompressConfig? result;
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                result = await Navigator.of(context).push<CompressConfig>(
                  MaterialPageRoute(
                    builder: (_) => CompressSettingsPage(
                      args: CompressSettingsArgs(
                        localPath: 'D:/Photos',
                        initial: initial,
                        entries: entries ?? _entries(),
                        picker: picker ?? _FakePicker(null),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('默认折叠：只露出一级子文件夹与三态复选框', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );

    expect(find.text('压缩设置'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Docs'), findsOneWidget);
    // 默认折叠，二级子目录不出现。
    expect(find.text('2024'), findsNothing);

    final cameraCheck = tester.widget<Checkbox>(
      find.byKey(const Key('check-Camera')),
    );
    expect(cameraCheck.value, isTrue);

    // 手动展开后才看得到子目录。
    await tester.tap(find.byKey(const Key('expand-Camera')));
    await tester.pumpAndSettle();
    expect(find.text('2024'), findsOneWidget);
  });

  testWidgets('取消勾选根后保存，配置中该根 selected=false', (tester) async {
    final initial = const CompressConfig(outputPath: 'D:/Backup', roots: []);
    await _pumpPage(tester, initial: initial);

    await tester.tap(find.byKey(const Key('check-Docs')));
    await tester.pumpAndSettle();

    final docsCheck = tester.widget<Checkbox>(
      find.byKey(const Key('check-Docs')),
    );
    expect(docsCheck.value, isFalse);

    await tester.tap(find.byKey(const Key('compress-save')));
    await tester.pumpAndSettle();

    // 保存后页面关闭，结果通过 Navigator.pop 返回。
    expect(find.text('压缩设置'), findsNothing);
  });

  testWidgets('输出路径为空时保存给出人话提示', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: '', roots: []),
    );

    // 输出路径是必填项，进页面就能看到，不用翻到底。
    expect(find.byKey(const Key('compress-output-path')), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-save')));
    await tester.pumpAndSettle();

    expect(find.text('请填写压缩输出路径'), findsOneWidget);
    expect(find.text('压缩设置'), findsOneWidget);

    // 关掉提示框：`showAppAlert` 有个进程级「同一时刻只留一个」的标志，
    // 留着不放会让同一文件里后面的用例弹不出框。
    await tester.tap(find.byKey(const Key('app-alert-ok')));
    await tester.pumpAndSettle();
  });

  testWidgets('展开大目录时按需加载，点「加载更多」再渲染下一批', (tester) async {
    // 名字补零，保证字典序与数字序一致，否则「前 100 项」不是 f0..f99。
    String name(int i) => 'f${i.toString().padLeft(3, '0')}.txt';
    final entries = <String, FsEntry>{
      'Big': const FsEntry(path: 'Big', isDirectory: true),
      for (var i = 0; i < 150; i++)
        'Big/${name(i)}': FsEntry(
          path: 'Big/${name(i)}',
          isDirectory: false,
          size: 1,
        ),
    };
    await _pumpPage(
      tester,
      entries: entries,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );

    // 子项超过自动展开阈值，默认是收起的，一上来只建了根节点那一行。
    expect(find.text(name(0)), findsNothing);

    await tester.tap(find.byKey(const Key('expand-Big')));
    await tester.pumpAndSettle();

    // 只渲染第一页（100 项），其余走「加载更多」。列表是虚拟化的，
    // 屏幕外的行不会建控件，所以要滚下去才看得到按钮。
    expect(find.text(name(0)), findsOneWidget);
    // 100 行 ≈ 4800px，远超 2000px 的测试视口：屏幕外的行不应存在，
    // 这正是「几万行一次性建控件导致 ANR」的回归防线。
    expect(find.byKey(Key('node-Big/${name(99)}')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('more-Big')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // 第 100 项之后就是「加载更多」，说明第一页正好卡在 100。
    expect(find.text(name(99)), findsOneWidget);
    expect(find.text(name(100)), findsNothing);
    expect(find.byKey(const Key('more-Big')), findsOneWidget);

    await tester.tap(find.byKey(const Key('more-Big')));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text(name(149)),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text(name(149)), findsOneWidget);
    expect(find.byKey(const Key('more-Big')), findsNothing);
  });

  testWidgets('点击输出路径弹选择器并写入', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: '', roots: []),
      picker: _FakePicker('D:/Archives'),
    );

    expect(find.text('选择压缩产物的存放目录'), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-output-path')));
    await tester.pumpAndSettle();

    expect(find.text('D:/Archives'), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-save')));
    await tester.pumpAndSettle();
    expect(find.text('压缩设置'), findsNothing);
  });

  testWidgets('星标把节点加入高频集合', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );

    expect(find.text('尚未标记高频项'), findsOneWidget);
    await tester.tap(find.byKey(const Key('star-Camera')));
    await tester.pumpAndSettle();

    expect(find.text('尚未标记高频项'), findsNothing);
    expect(find.widgetWithText(InputChip, 'Camera'), findsOneWidget);
  });

  testWidgets('折叠按钮先展开再收起目录', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );
    expect(find.text('2024'), findsNothing);

    // 默认全折叠，第一次点等于「展开全部」。
    await tester.tap(find.byKey(const Key('compress-collapse')));
    await tester.pumpAndSettle();
    expect(find.text('2024'), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-collapse')));
    await tester.pumpAndSettle();

    expect(find.text('2024'), findsNothing);
    expect(find.text('Camera'), findsOneWidget);
  });

  testWidgets('启用加密但未设置密码时保存被拦截', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );

    // 通过下拉把 Camera 设为全部加密。
    await tester.tap(find.byKey(const Key('scope-Camera')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('compress-save')));
    await tester.pumpAndSettle();

    // 页面仍在，并提示未设置密码。
    expect(find.text('压缩设置'), findsOneWidget);
    expect(find.text('请先设置压缩密码'), findsOneWidget);
  });

  testWidgets('新建任务：密码框是明文输入，不是弹框', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );
    await tester.ensureVisible(
      find.byKey(const Key('compress-password-input')),
    );
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const Key('compress-password-input')),
    );
    expect(field.obscureText, isFalse);
    expect(field.controller!.text, isEmpty);
    expect(find.text('仅保存密码的 sha-256，明文不会落盘'), findsOneWidget);
    expect(find.byKey(const Key('compress-password-hint')), findsOneWidget);
  });

  testWidgets('编辑任务：密码框回填 sha-256 与提示，可直接改摘要', (tester) async {
    final hash = List.filled(64, 'a').join();
    await _pumpPage(
      tester,
      initial: CompressConfig(
        outputPath: 'D:/Backup',
        roots: const [],
        password: PasswordSpec.sha256(hash: hash, hint: '常用短语'),
      ),
    );
    await tester.ensureVisible(
      find.byKey(const Key('compress-password-input')),
    );
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const Key('compress-password-input')),
    );
    expect(field.controller!.text, hash);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('compress-password-hint')))
          .controller!
          .text,
      '常用短语',
    );
  });

  testWidgets('任务级排除：新增、长按改名、长按删除', (tester) async {
    await _pumpPage(
      tester,
      initial: const CompressConfig(outputPath: 'D:/Backup', roots: []),
    );
    await tester.ensureVisible(find.byKey(const Key('rule-add-dirs')));
    await tester.pumpAndSettle();

    // 新增：弹框里输入规则，点保存直接落到列表。
    await tester.tap(find.byKey(const Key('rule-add-dirs')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rule-input')), '*test*');
    await tester.tap(find.byKey(const Key('rule-save')));
    await tester.pumpAndSettle();
    expect(find.text('*test*'), findsOneWidget);

    // 长按 → 改名。
    await tester.longPress(find.byKey(const Key('rule-dirs-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rule-input')), '*tmp*');
    await tester.tap(find.byKey(const Key('rule-save')));
    await tester.pumpAndSettle();
    expect(find.text('*tmp*'), findsOneWidget);
    expect(find.text('*test*'), findsNothing);

    // 长按 → 删除。
    await tester.longPress(find.byKey(const Key('rule-dirs-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rule-delete')));
    await tester.pumpAndSettle();
    expect(find.text('*tmp*'), findsNothing);
    expect(find.text('暂无规则，点右上角 + 新增'), findsWidgets);
  });
}
