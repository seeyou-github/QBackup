import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/app/app.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/domain/models/remote_config.dart';

import 'support/fakes.dart';

void main() {
  testWidgets('外壳默认进入任务页并可切换到我的页', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          taskServiceProvider.overrideWithValue(FakeTaskService()),
          remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
        ],
        child: const QBackupApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No tasks yet'), findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Export logs'), findsOneWidget);
  });
}
