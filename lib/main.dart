import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/errors/auto_retry.dart';
import 'core/logging/app_logger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLogger.instance.init();
  // 关闭 Riverpod 的自动重试：重试语义由 RetryPolicy 负责，
  // 失败要立即反映到界面，而不是静默重试十次。
  final container = ProviderContainer(retry: noAutoRetry);
  try {
    final count = await container
        .read(runRepositoryProvider)
        .interruptRunning();
    if (count > 0) {
      AppLogger.instance.info('app', 'run.interrupted', {'count': count});
    }
  } on Object catch (error) {
    AppLogger.instance.warn('app', 'run.interruptFailed', {
      'error': error.toString(),
    });
  }
  runApp(
    UncontrolledProviderScope(container: container, child: const QBackupApp()),
  );
}
