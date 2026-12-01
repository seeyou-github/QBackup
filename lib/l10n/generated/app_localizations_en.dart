// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'QBackup';

  @override
  String get navTasks => 'Tasks';

  @override
  String get navProgress => 'Progress';

  @override
  String get navRemote => 'Remote';

  @override
  String get navProfile => 'Profile';

  @override
  String get tasksEmptyTitle => 'No tasks yet';

  @override
  String get tasksEmptyBody =>
      'Tap the button at the bottom right to create your first backup task.';

  @override
  String get newTask => 'New task';

  @override
  String get progressEmptyTitle => 'No runs yet';

  @override
  String get progressEmptyBody =>
      'Live progress and history will appear here after a task runs.';

  @override
  String get remoteEmptyTitle => 'No remotes yet';

  @override
  String get remoteEmptyBody =>
      'Add a device in Profile → WebDAV configuration.';

  @override
  String get themeTitle => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get globalExcludes => 'Global excludes';

  @override
  String get webdavConfig => 'WebDAV configuration';

  @override
  String get backupRestore => 'Backup & restore';

  @override
  String get exportLogs => 'Export logs';

  @override
  String get exportLogsEmpty => 'No logs to export';

  @override
  String logExported(String path) {
    return 'Logs exported to $path';
  }

  @override
  String get about => 'About';

  @override
  String get comingSoon => 'This feature arrives in a later milestone';
}
