import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/logging/app_logger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLogger.instance.init();
  final container = ProviderContainer();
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
