import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/models/remote.dart';
import '../domain/models/task.dart';
import '../features/compress_settings/presentation/compress_settings_page.dart';
import '../features/diff/presentation/diff_page.dart';
import '../features/profile/backup_restore/presentation/backup_restore_page.dart';
import '../features/profile/global_excludes/presentation/global_excludes_page.dart';
import '../features/profile/presentation/profile_page.dart';
import '../features/profile/webdav/presentation/webdav_editor_page.dart';
import '../features/profile/webdav/presentation/webdav_settings_page.dart';
import '../features/progress/presentation/progress_page.dart';
import '../features/remote/presentation/remote_page.dart';
import '../features/tasks/presentation/task_editor_page.dart';
import '../features/tasks/presentation/tasks_page.dart';
import 'shell/app_shell.dart';

final GoRouter appRouter = GoRouter(
  initialLocation: '/tasks',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) =>
          AppShell(navigationShell: navigationShell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tasks',
              builder: (context, state) => const TasksPage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/progress',
              builder: (context, state) => const ProgressPage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/remote',
              builder: (context, state) => const RemotePage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/profile',
              builder: (context, state) => const ProfilePage(),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/tasks/edit',
      builder: (context, state) => TaskEditorPage(
        initial: state.extra is Task ? state.extra as Task : null,
      ),
    ),
    GoRoute(
      path: '/tasks/compress-settings',
      builder: (context, state) {
        final args = state.extra;
        if (args is! CompressSettingsArgs) {
          return const SizedBox.shrink();
        }
        return CompressSettingsPage(args: args);
      },
    ),
    GoRoute(
      path: '/tasks/diff',
      builder: (context, state) {
        final task = state.extra;
        if (task is! Task) return const TasksPage();
        return DiffPage(task: task);
      },
    ),
    GoRoute(
      path: '/profile/excludes',
      builder: (context, state) => const GlobalExcludesPage(),
    ),
    GoRoute(
      path: '/profile/backup',
      builder: (context, state) => const BackupRestorePage(),
    ),
    GoRoute(
      path: '/profile/remotes',
      builder: (context, state) => const WebDavSettingsPage(),
    ),
    GoRoute(
      path: '/profile/remotes/edit',
      builder: (context, state) => WebDavEditorPage(
        initial: state.extra is RemoteConfig
            ? state.extra as RemoteConfig
            : null,
      ),
    ),
  ],
);
