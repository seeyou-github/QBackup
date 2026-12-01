// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'QBackup';

  @override
  String get navTasks => '任务';

  @override
  String get navProgress => '进度';

  @override
  String get navRemote => '远端';

  @override
  String get navProfile => '我的';

  @override
  String get tasksEmptyTitle => '还没有任务';

  @override
  String get tasksEmptyBody => '点击右下角按钮创建第一个备份任务。';

  @override
  String get newTask => '新建任务';

  @override
  String get progressEmptyTitle => '暂无运行记录';

  @override
  String get progressEmptyBody => '执行任务后，这里显示实时进度与历史记录。';

  @override
  String get remoteEmptyTitle => '还没有远端设备';

  @override
  String get remoteEmptyBody => '在「我的 → WebDAV 配置」中添加一个设备。';

  @override
  String get themeTitle => '主题';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeLight => '浅色';

  @override
  String get themeDark => '深色';

  @override
  String get globalExcludes => '全局排除';

  @override
  String get webdavConfig => 'WebDAV 配置';

  @override
  String get backupRestore => '备份还原';

  @override
  String get exportLogs => '导出日志';

  @override
  String get exportLogsEmpty => '暂无可导出的日志';

  @override
  String logExported(String path) {
    return '日志已导出到 $path';
  }

  @override
  String get about => '关于';

  @override
  String get comingSoon => '该功能将在后续里程碑提供';
}
