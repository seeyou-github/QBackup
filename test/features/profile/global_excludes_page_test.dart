import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/exclude_repository.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/features/profile/global_excludes/presentation/global_excludes_page.dart';
import 'package:qbackup/features/profile/presentation/profile_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';

AppDatabase _database() => AppDatabase(executor: NativeDatabase.memory());

Future<void> _pumpPage(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const GlobalExcludesPage(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _seed(AppDatabase db, ExcludeRuleSet rules) =>
    ExcludeRepository(db).replaceAll(rules);

/// 新增一条规则：点分区右上角的「+」，输入后直接保存。
Future<void> _addRule(WidgetTester tester, String scope, String text) async {
  await tester.tap(find.byKey(Key('rule-add-$scope')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('rule-input')), text);
  await tester.tap(find.byKey(const Key('rule-save')));
  await tester.pumpAndSettle();
}

/// 长按规则条目打开编辑框。
Future<void> _longPress(WidgetTester tester, String scope, int index) async {
  await tester.longPress(find.byKey(Key('rule-$scope-$index')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows hint, both sections and empty placeholders', (
    tester,
  ) async {
    final db = _database();
    addTearDown(db.close);
    await _pumpPage(tester, db);

    expect(find.text('全局规则优先于任务级规则'), findsOneWidget);
    expect(find.text('文件夹规则'), findsOneWidget);
    expect(find.text('文件规则'), findsOneWidget);
    expect(find.text('暂无规则，点右上角 + 新增'), findsNWidgets(2));
  });

  testWidgets('adds a folder rule and persists it', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _pumpPage(tester, db);

    await _addRule(tester, 'dirs', 'cache');

    expect(find.text('cache'), findsOneWidget);
    final stored = await ExcludeRepository(db).load();
    expect(stored.dirs, ['cache']);
    expect(stored.files, isEmpty);
  });

  testWidgets('adds a file rule and persists it', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _pumpPage(tester, db);

    await _addRule(tester, 'files', '*.log');

    expect(find.text('*.log'), findsOneWidget);
    final stored = await ExcludeRepository(db).load();
    expect(stored.files, ['*.log']);
  });

  testWidgets('rejects invalid and duplicate rules', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _seed(db, const ExcludeRuleSet(dirs: ['cache']));
    await _pumpPage(tester, db);

    await tester.tap(find.byKey(const Key('rule-add-dirs')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('rule-input')), '..');
    await tester.tap(find.byKey(const Key('rule-save')));
    await tester.pumpAndSettle();
    expect(find.text('规则不能包含 ..'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('rule-input')), '/[/');
    await tester.tap(find.byKey(const Key('rule-save')));
    await tester.pumpAndSettle();
    expect(find.text('正则表达式无效'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('rule-input')), 'cache');
    await tester.tap(find.byKey(const Key('rule-save')));
    await tester.pumpAndSettle();
    expect(find.text('规则已存在'), findsOneWidget);

    final stored = await ExcludeRepository(db).load();
    expect(stored.dirs, ['cache']);
  });

  testWidgets('edits an existing rule after a long press', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _seed(db, const ExcludeRuleSet(dirs: ['cache']));
    await _pumpPage(tester, db);

    await _longPress(tester, 'dirs', 0);
    await tester.enterText(find.byKey(const Key('rule-input')), 'cache2');
    await tester.tap(find.byKey(const Key('rule-save')));
    await tester.pumpAndSettle();

    expect(find.text('cache2'), findsOneWidget);
    final stored = await ExcludeRepository(db).load();
    expect(stored.dirs, ['cache2']);
  });

  testWidgets('deletes a rule from the edit dialog', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _seed(db, const ExcludeRuleSet(files: ['*.log']));
    await _pumpPage(tester, db);

    await _longPress(tester, 'files', 0);
    await tester.tap(find.byKey(const Key('rule-delete')));
    await tester.pumpAndSettle();

    expect(find.text('*.log'), findsNothing);
    expect(find.text('暂无规则，点右上角 + 新增'), findsNWidgets(2));
    final stored = await ExcludeRepository(db).load();
    expect(stored.files, isEmpty);
  });

  testWidgets('opens from the profile settings tile', (tester) async {
    final db = _database();
    addTearDown(db.close);
    final router = GoRouter(
      initialLocation: '/profile',
      routes: [
        GoRoute(
          path: '/profile',
          builder: (_, _) => const Scaffold(body: ProfilePage()),
        ),
        GoRoute(
          path: '/profile/excludes',
          builder: (_, _) => const GlobalExcludesPage(),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('全局排除'));
    await tester.pumpAndSettle();

    expect(find.text('全局排除'), findsOneWidget);
    expect(find.text('全局规则优先于任务级规则'), findsOneWidget);
  });
}
