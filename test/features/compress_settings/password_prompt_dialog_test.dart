import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/security/zip_password.dart';
import 'package:qbackup/features/compress_settings/presentation/password_prompt_dialog.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';

PasswordSpec _spec(String password, {String? hint}) => ZipPasswordService()
    .create(password, hint: hint, memoryKib: 64, iterations: 1);

Future<String?> _openDialog(WidgetTester tester, ZipPasswordGate gate) async {
  String? result;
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
                result = await PasswordPromptDialog.show(context, gate);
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
  testWidgets('显示口令提示与输入框', (tester) async {
    final gate = ZipPasswordGate(spec: _spec('right', hint: '常用短语'));
    await _openDialog(tester, gate);

    expect(find.text('输入压缩密码'), findsOneWidget);
    expect(find.text('常用短语'), findsOneWidget);
    expect(find.byKey(const Key('password-prompt-field')), findsOneWidget);
  });

  testWidgets('口令正确时返回明文并关闭', (tester) async {
    final gate = ZipPasswordGate(spec: _spec('right'));
    String? result;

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
                  result = await PasswordPromptDialog.show(context, gate);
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

    await tester.enterText(
      find.byKey(const Key('password-prompt-field')),
      'right',
    );
    await tester.tap(find.byKey(const Key('password-prompt-submit')));
    await tester.pumpAndSettle();

    expect(result, 'right');
    expect(find.text('输入压缩密码'), findsNothing);
  });

  testWidgets('口令错误提示，连续三次后锁定并禁用提交', (tester) async {
    final gate = ZipPasswordGate(spec: _spec('right'));
    await _openDialog(tester, gate);

    for (var i = 0; i < 2; i++) {
      await tester.enterText(
        find.byKey(const Key('password-prompt-field')),
        'wrong',
      );
      await tester.tap(find.byKey(const Key('password-prompt-submit')));
      await tester.pump();
      expect(find.text('密码错误'), findsOneWidget);
    }

    await tester.enterText(
      find.byKey(const Key('password-prompt-field')),
      'wrong',
    );
    await tester.tap(find.byKey(const Key('password-prompt-submit')));
    await tester.pump();

    expect(gate.isLocked, isTrue);
    expect(find.textContaining('错误次数过多'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('password-prompt-submit')),
    );
    expect(button.onPressed, isNull);
    final field = tester.widget<TextField>(
      find.byKey(const Key('password-prompt-field')),
    );
    expect(field.enabled, isFalse);

    // 收尾：清掉锁定计时器，避免测试结束时仍有挂起的 Timer。
    gate.lockout.recordSuccess();
    await tester.pumpAndSettle();
  });

  testWidgets('取消返回 null', (tester) async {
    final gate = ZipPasswordGate(spec: _spec('right'));
    String? result;
    var completed = false;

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
                  result = await PasswordPromptDialog.show(context, gate);
                  completed = true;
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

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    expect(result, isNull);
  });
}
