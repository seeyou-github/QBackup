import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/common/remote_folder_dialog.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/localization_delegates.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.local/dav'),
);

void main() {
  testWidgets('WebDAV 远端路径弹框可以新建文件夹并进入', (tester) async {
    final service = FakeRemoteService()
      ..seed('r1', '', const [
        RemoteEntry(path: 'backup', isDirectory: true),
      ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [remoteServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: RemoteFolderDialog(remote: _remote),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('backup'), findsOneWidget);
    expect(find.byKey(const Key('remote-new-folder')), findsOneWidget);

    await tester.tap(find.byKey(const Key('remote-new-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('remote-new-folder-name')),
      'photos',
    );
    await tester.tap(find.byKey(const Key('remote-new-folder-confirm')));
    await tester.pumpAndSettle();

    expect(service.mkdirCalls.single.path, 'photos');
    // 建完直接进到新目录（此时为空）。
    expect(find.text('/photos'), findsOneWidget);
    expect(find.text('此文件夹为空'), findsOneWidget);
  });

  testWidgets('名称里有斜杠时拒绝创建', (tester) async {
    final service = FakeRemoteService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [remoteServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: RemoteFolderDialog(remote: _remote),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('remote-new-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('remote-new-folder-name')),
      'a/b',
    );
    await tester.tap(find.byKey(const Key('remote-new-folder-confirm')));
    await tester.pumpAndSettle();

    expect(service.mkdirCalls, isEmpty);
    expect(find.text('名称不能包含 / 或 \\'), findsOneWidget);
  });
}
