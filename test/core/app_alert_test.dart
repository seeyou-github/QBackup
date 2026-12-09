import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/core/widgets/app_alert.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../support/localization_delegates.dart';

void main() {
  testWidgets('已有提示框时再弹会明确返回 false，不叠加第二层', (tester) async {
    final results = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              key: const Key('trigger-alerts'),
              onPressed: () async {
                // 同一次失败的两处 catch 会几乎同时调用：第二次必须被明确拒绝。
                results.addAll(
                  await Future.wait([
                    showAppAlert(context, '第一条'),
                    showAppAlert(context, '第二条'),
                  ]),
                );
              },
              child: const Text('弹提示'),
            ),
          ),
        ),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );

    await tester.tap(find.byKey(const Key('trigger-alerts')));
    await tester.pumpAndSettle();

    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsNothing);

    await tester.tap(find.byKey(const Key('app-alert-ok')));
    await tester.pumpAndSettle();

    // true = 真的弹了；false = 被去重丢掉，调用方据此保留待提示状态。
    expect(results, [true, false]);
  });

  testWidgets('提示框关掉之后，下一条提示还能正常弹出', (tester) async {
    final results = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              key: const Key('trigger-alert'),
              onPressed: () async {
                results.add(await showAppAlert(context, '写盘失败'));
              },
              child: const Text('弹提示'),
            ),
          ),
        ),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );

    await tester.tap(find.byKey(const Key('trigger-alert')));
    await tester.pumpAndSettle();
    expect(find.text('写盘失败'), findsOneWidget);
    await tester.tap(find.byKey(const Key('app-alert-ok')));
    await tester.pumpAndSettle();

    // 上一次的 finally 必须把「只留一个」的标志复位。
    await tester.tap(find.byKey(const Key('trigger-alert')));
    await tester.pumpAndSettle();
    expect(find.text('写盘失败'), findsOneWidget);

    await tester.tap(find.byKey(const Key('app-alert-ok')));
    await tester.pumpAndSettle();
    expect(results, [true, true]);
  });
}
