import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/app.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/app/router.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/features/common/go_to_progress.dart';
import 'package:qbackup/features/diff/presentation/diff_page.dart';

import 'support/fakes.dart';
import 'support/tmp_config.dart';

/// 详情页点「执行」后跳进度页的时序。
///
/// 回归的是一个真机上报的问题：详情页点执行 → 进度页 → 取消 → 回到「同步」，
/// 结果又停在详情页上，而且返回按钮怎么点都退不出去。
///
/// 根因是 pop 与 go 落在同一帧：分支切换用的还是 pop 之前的栈，详情页被留在了
/// 「同步」分支自己保存的栈里，切回去就复原了。
void main() {
  Task task() => Task(
    id: 't1',
    name: '照片备份',
    direction: SyncDirection.localToRemoteSync,
    mode: TransferMode.direct,
    checksum: ChecksumPolicy.size,
    local: const LocalRoot.path('/data/src'),
    remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
    createdAt: DateTime.utc(2026, 12, 9),
    updatedAt: DateTime.utc(2026, 12, 9),
  );

  ProviderContainer container() => ProviderContainer(
    overrides: [
      // 差异页要读远端仓库；用内存配置，否则真实文件 IO 在 fake-async 里
      // 永远不完成，页面会一直停在「扫描中」的转圈上。
      configStoreProvider.overrideWithValue(tmpConfigStore()),
      taskServiceProvider.overrideWithValue(FakeTaskService([task()])),
      remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
    ],
  );

  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
    // appRouter 是全局单例，用例之间会残留上一次的位置。
    appRouter.go('/compress');
  });

  testWidgets('执行后跳到进度页，切回同步分类时详情页不再残留', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final scope = container();
    addTearDown(scope.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: scope, child: const QBackupApp()),
    );
    await tester.pumpAndSettle();

    appRouter.go('/tasks');
    await tester.pumpAndSettle();
    appRouter.push('/tasks/diff', extra: task());
    await tester.pumpAndSettle();
    expect(find.byType(DiffPage), findsOneWidget);

    // 详情页上点「执行」走的就是这段：先把详情页弹掉，再切到进度页。
    unawaited(goToProgress(tester.element(find.byType(DiffPage))));
    await tester.pumpAndSettle();
    expect(appRouter.state.uri.path, '/progress');

    // 切回「同步」：应该落在任务列表，而不是那张详情页。
    await tester.tap(find.text('Sync').last);
    await tester.pumpAndSettle();

    expect(appRouter.state.uri.path, '/tasks');
    expect(find.byType(DiffPage), findsNothing);
  });
}
