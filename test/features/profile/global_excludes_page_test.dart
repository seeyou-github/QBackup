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

Future<void> _addRule(WidgetTester tester, int section, String text) async {
  await tester.tap(find.byIcon(Icons.add).at(section));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), text);
  await tester.tap(find.text('保存'));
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
    expect(find.text('暂无规则'), findsNWidgets(2));
  });

  testWidgets('adds a folder rule and persists it', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _pumpPage(tester, db);

    await _addRule(tester, 0, 'cache');

    expect(find.text('cache'), findsOneWidget);
    final stored = await ExcludeRepository(db).load();
    expect(stored.dirs, ['cache']);
    expect(stored.files, isEmpty);
  });

  testWidgets('adds a file rule and persists it', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _pumpPage(tester, db);

    await _addRule(tester, 1, '*.log');

    expect(find.text('*.log'), findsOneWidget);
    final stored = await ExcludeRepository(db).load();
    expect(stored.files, ['*.log']);
  });

  testWidgets('rejects invalid and duplicate rules', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _seed(db, const ExcludeRuleSet(dirs: ['cache']));
    await _pumpPage(tester, db);

    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '..');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('规则不能包含 ..'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '/[/');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('正则表达式无效'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'cache');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('规则已存在'), findsOneWidget);

    final stored = await ExcludeRepository(db).load();
    expect(stored.dirs, ['cache']);
  });

  testWidgets('edits an existing rule', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _seed(db, const ExcludeRuleSet(dirs: ['cache']));
    await _pumpPage(tester, db);

    await tester.tap(find.text('cache'));
    await tester.pumpAndSettle();
    expect(find.text('编辑规则'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'cache2');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('cache2'), findsOneWidget);
    final stored = await ExcludeRepository(db).load();
    expect(stored.dirs, ['cache2']);
  });

  testWidgets('deletes a rule', (tester) async {
    final db = _database();
    addTearDown(db.close);
    await _seed(db, const ExcludeRuleSet(files: ['*.log']));
    await _pumpPage(tester, db);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();

    expect(find.text('*.log'), findsNothing);
    expect(find.text('暂无规则'), findsNWidgets(2));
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
