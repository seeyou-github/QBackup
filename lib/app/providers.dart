import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors/auto_retry.dart';
import '../data/db/app_database.dart';
import '../data/repos/exclude_repository.dart';
import '../data/repos/remote_health.dart';
import '../data/repos/remote_repository.dart';
import '../data/repos/run_repository.dart';
import '../data/repos/settings_repository.dart';
import '../data/repos/task_repository.dart';
import '../data/secure/credential_store.dart';
import '../data/webdav/webdav_remote_service.dart';
import '../domain/models/remote.dart';
import '../domain/models/run_record.dart';
import '../domain/models/task.dart';
import '../domain/rules/rule_codec.dart';
import '../domain/services/remote_service.dart';
import '../domain/services/task_service.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final taskRepositoryProvider = Provider<TaskRepository>(
  (ref) => TaskRepository(ref.watch(appDatabaseProvider)),
);

final runRepositoryProvider = Provider<RunRepository>(
  (ref) => RunRepository(ref.watch(appDatabaseProvider)),
);

final latestRunProvider = FutureProvider.autoDispose.family<RunRecord?, String>(
  (ref, taskId) => ref.watch(runRepositoryProvider).latestForTask(taskId),
  retry: noAutoRetry,
);

final runHistoryProvider = FutureProvider.autoDispose<List<RunRecord>>(
  (ref) => ref.watch(runRepositoryProvider).listRecent(),
  retry: noAutoRetry,
);

final remoteRepositoryProvider = Provider<RemoteRepository>(
  (ref) => RemoteRepository(ref.watch(appDatabaseProvider)),
);

final excludeRepositoryProvider = Provider<ExcludeRepository>(
  (ref) => ExcludeRepository(ref.watch(appDatabaseProvider)),
);

final taskServiceProvider = Provider<TaskService>(
  (ref) => TaskServiceImpl(ref.watch(taskRepositoryProvider)),
);

final tasksProvider = FutureProvider<List<Task>>(
  (ref) => ref.watch(taskServiceProvider).list(),
  retry: noAutoRetry,
);

final remotesProvider = FutureProvider<List<RemoteConfig>>(
  (ref) => ref.watch(remoteRepositoryProvider).list(),
  retry: noAutoRetry,
);

final globalExcludesProvider = FutureProvider<ExcludeRuleSet>(
  (ref) => ref.watch(excludeRepositoryProvider).load(),
  retry: noAutoRetry,
);

final credentialStoreProvider = Provider<CredentialStore>(
  (ref) => SecureCredentialStore(),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(appDatabaseProvider)),
);

final remoteHealthProvider = Provider<RemoteHealth>(
  (ref) => RemoteHealth(ref.watch(settingsRepositoryProvider)),
);

final remoteLastSeenProvider = FutureProvider.family<DateTime?, String>(
  (ref, remoteId) => ref.watch(remoteHealthProvider).lastSeen(remoteId),
  retry: noAutoRetry,
);

final webdavRemoteServiceProvider = Provider<WebDavRemoteService>((ref) {
  final service = WebDavRemoteService(ref.watch(credentialStoreProvider));
  ref.onDispose(service.close);
  return service;
});

final remoteServiceProvider = Provider<RemoteService>(
  (ref) => ref.watch(webdavRemoteServiceProvider),
);
