import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/models/remote.dart';
import '../domain/models/task.dart';
import '../features/compress_settings/presentation/compress_settings_page.dart';
import '../features/compress_tasks/presentation/compress_task_detail_page.dart';
import '../features/compress_tasks/presentation/compress_task_editor_page.dart';
import '../features/compress_tasks/presentation/compress_tasks_page.dart';
import '../features/diff/presentation/diff_page.dart';
import '../features/profile/application/hide_compress_controller.dart';
import '../features/profile/backup_restore/presentation/backup_restore_page.dart';
import '../features/profile/global_excludes/presentation/global_excludes_page.dart';
import '../features/profile/presentation/profile_page.dart';
import '../features/profile/presentation/settings_page.dart';
import '../features/profile/webdav/presentation/webdav_editor_page.dart';
import '../features/profile/webdav/presentation/webdav_settings_page.dart';
import '../features/progress/presentation/progress_page.dart';
import '../features/remote/presentation/remote_page.dart';
import '../features/tasks/presentation/task_editor_page.dart';
import '../features/tasks/presentation/tasks_page.dart';
import '../core/navigation/root_navigator.dart';
import 'log_navigator_observer.dart';
import 'shell/app_shell.dart';

/// 路由表。
///
/// 二级页面一律挂在所属分支的 [GoRoute.routes] 里（相对路径），而不是放在顶层：
/// 只有这样它们才会渲染在外壳的右侧面板内，左侧导航栏保持可见；放在顶层会被
/// 根 Navigator 整屏覆盖，桌面端看起来就是「二级页面挡住了左侧栏」。
final GoRouter appRouter = GoRouter(
  // 根导航器挂全局 key：口令框、提示框可以从页面之外按需弹出。
  navigatorKey: rootNavigatorKey,
  // 启动直接进「压缩」分类：压缩是主流程，同步是它的补充。
  // Android 上「隐藏压缩页面」默认开启时，下面的 redirect 会立刻改道到「同步」。
  initialLocation: '/compress',
  observers: [LogNavigatorObserver()],
  // 用户在设置里切换「隐藏压缩页面」后立刻重新判定：当前若停在压缩页，
  // 不能等到下次点击导航才生效。
  refreshListenable: compressRouteHidden,
  redirect: (context, state) {
    if (!compressRouteHidden.value) return null;
    final path = state.uri.path;
    // 压缩分类的整棵子树（列表 / 编辑 / 详情）一起挡掉：藏了入口还留着
    // 深链或系统恢复的路径能进去，等于没藏。
    if (path == '/compress' || path.startsWith('/compress/')) return '/tasks';
    return null;
  },
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) =>
          AppShell(navigationShell: navigationShell),
      branches: [
        // 「压缩」排在「同步」前面（移动端显示在右侧，见 AppShell 的导航顺序）。
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/compress',
              builder: (context, state) => const CompressTasksPage(),
              routes: [
                GoRoute(
                  path: 'edit',
                  builder: (context, state) => CompressTaskEditorPage(
                    initial: state.extra is Task ? state.extra as Task : null,
                  ),
                ),
                GoRoute(
                  path: 'detail',
                  builder: (context, state) {
                    final task = state.extra;
                    if (task is! Task) return const CompressTasksPage();
                    return CompressTaskDetailPage(task: task);
                  },
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/tasks',
              builder: (context, state) => const TasksPage(),
              routes: [
                GoRoute(
                  path: 'edit',
                  builder: (context, state) => TaskEditorPage(
                    initial: state.extra is Task ? state.extra as Task : null,
                  ),
                ),
                GoRoute(
                  path: 'compress-settings',
                  builder: (context, state) {
                    final args = state.extra;
                    if (args is! CompressSettingsArgs) {
                      return const SizedBox.shrink();
                    }
                    return CompressSettingsPage(args: args);
                  },
                ),
                GoRoute(
                  path: 'diff',
                  builder: (context, state) {
                    final task = state.extra;
                    if (task is! Task) return const TasksPage();
                    return DiffPage(task: task);
                  },
                ),
              ],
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
              routes: [
                // 「远端」页里新增设备要留在本分支：跨分支 push 会把页面推进另一个
                // 分支的 Navigator，而那个分支此刻并未显示，用户会看到「点了没反应」。
                GoRoute(
                  path: 'edit',
                  builder: (context, state) => WebDavEditorPage(
                    initial: state.extra is RemoteConfig
                        ? state.extra as RemoteConfig
                        : null,
                  ),
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/profile',
              builder: (context, state) => const ProfilePage(),
              routes: [
                GoRoute(
                  path: 'settings',
                  builder: (context, state) => const SettingsPage(),
                ),
                GoRoute(
                  path: 'excludes',
                  builder: (context, state) => const GlobalExcludesPage(),
                ),
                GoRoute(
                  path: 'backup',
                  builder: (context, state) => const BackupRestorePage(),
                ),
                GoRoute(
                  path: 'remotes',
                  builder: (context, state) => const WebDavSettingsPage(),
                  routes: [
                    GoRoute(
                      path: 'edit',
                      builder: (context, state) => WebDavEditorPage(
                        initial: state.extra is RemoteConfig
                            ? state.extra as RemoteConfig
                            : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  ],
);
