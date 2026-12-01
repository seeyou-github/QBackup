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
  String get globalExcludesHint => '全局规则优先于任务级规则';

  @override
  String get excludesDirsTitle => '文件夹规则';

  @override
  String get excludesFilesTitle => '文件规则';

  @override
  String get excludesEmpty => '暂无规则';

  @override
  String get addExclude => '添加规则';

  @override
  String get editExclude => '编辑规则';

  @override
  String get ruleLabel => '规则';

  @override
  String get ruleEmpty => '请填写规则';

  @override
  String get ruleAbsolute => '请使用相对路径';

  @override
  String get ruleTraversal => '规则不能包含 ..';

  @override
  String get ruleRegexInvalid => '正则表达式无效';

  @override
  String get ruleDuplicate => '规则已存在';

  @override
  String get ruleSyntaxHint => '支持通配符 *、**、? 与花括号逗号组合；以 /.../ 表示正则';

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

  @override
  String get editTask => '编辑任务';

  @override
  String get nameLabel => '名称';

  @override
  String get nameRequired => '请输入任务名称';

  @override
  String get nameTooLong => '名称不能超过 40 个字符';

  @override
  String get descriptionLabel => '描述';

  @override
  String get descriptionTooLong => '描述不能超过 200 个字符';

  @override
  String get checksumLabel => '校验方式';

  @override
  String get checksumSize => '大小';

  @override
  String get checksumMd5 => 'MD5';

  @override
  String get checksumSha256 => 'SHA-256';

  @override
  String get checksumSha256Hint => '首次运行需计算本地哈希';

  @override
  String get directionLabel => '方向';

  @override
  String get directionLocalToRemoteSync => '同步 本地→远端';

  @override
  String get directionRemoteToLocalSync => '同步 远端→本地';

  @override
  String get directionLocalToRemoteCopy => '复制 本地→远端';

  @override
  String get directionRemoteToLocalCopy => '复制 远端→本地';

  @override
  String get modeLabel => '模式';

  @override
  String get modeDirect => '直接同步';

  @override
  String get modeCompress => '压缩后同步';

  @override
  String get modeCompressUnavailable => '压缩设置将在后续里程碑提供';

  @override
  String get localPathLabel => '本地路径';

  @override
  String get localPathRequired => '请选择或填写本地路径';

  @override
  String get compressOutputLabel => '压缩输出路径';

  @override
  String get compressOutputRequired => '请填写压缩输出路径';

  @override
  String get remoteLabel => '远端存储';

  @override
  String get remotePathLabel => '远端路径';

  @override
  String get remoteEmptyHint => '还没有远端设备，请先在「我的 → WebDAV 配置」中添加';

  @override
  String get remoteRequired => '请选择远端设备';

  @override
  String get concurrencyLabel => '并发';

  @override
  String get uploadConcurrencyLabel => '上传并发';

  @override
  String get downloadConcurrencyLabel => '下载并发';

  @override
  String get save => '保存';

  @override
  String get cancel => '取消';

  @override
  String get detectChanges => '检测差异';

  @override
  String get runNow => '执行';

  @override
  String get pinTask => '置顶';

  @override
  String get deleteTask => '删除任务';

  @override
  String get deleteTaskTitle => '删除任务';

  @override
  String get deleteTaskBody => '将删除本地任务配置，不会删除远端数据。';

  @override
  String get delete => '删除';

  @override
  String get loadFailed => '加载失败';

  @override
  String get retry => '重试';

  @override
  String saveFailed(String code) {
    return '保存失败（$code）';
  }

  @override
  String get invalidRelativePath => '路径不能是绝对路径，也不能包含 ..';

  @override
  String get addRemote => '添加设备';

  @override
  String get editRemote => '编辑设备';

  @override
  String get remoteNameLabel => '名称';

  @override
  String get remoteNameRequired => '请填写设备名称';

  @override
  String get remoteUrlLabel => '服务器地址';

  @override
  String get remoteUrlHint =>
      '例如 https://dav.example.com/remote.php/dav/files/user/';

  @override
  String get remoteUrlInvalid => '请输入有效的 http(s) 地址';

  @override
  String get remoteUsernameLabel => '用户名';

  @override
  String get remotePasswordLabel => '密码';

  @override
  String get remotePasswordKeepHint => '留空则保留已保存的密码';

  @override
  String get remotePasswordStoreHint => '密码保存在系统安全存储中';

  @override
  String get remoteVendorLabel => '服务商';

  @override
  String get vendorNextcloud => 'Nextcloud';

  @override
  String get vendorOwncloud => 'ownCloud';

  @override
  String get vendorSynology => '群晖 NAS';

  @override
  String get vendorJianguoyun => '坚果云';

  @override
  String get vendorOther => '其他';

  @override
  String get allowInsecureHttpLabel => '允许 HTTP（不安全）';

  @override
  String get allowInsecureHttpHint => '仅建议在可信局域网内使用';

  @override
  String get insecureHttpRequired => '使用 HTTP 需先勾选「允许 HTTP（不安全）」';

  @override
  String get testConnection => '测试连接';

  @override
  String get testSuccess => '连接成功';

  @override
  String testFailedDetail(String code) {
    return '连接失败（$code）';
  }

  @override
  String get capCanWrite => '可写';

  @override
  String get capReadOnly => '只读';

  @override
  String get capChecksum => '支持校验和';

  @override
  String get capChunked => '分块上传';

  @override
  String get remoteNeverTested => '尚未测试连接';

  @override
  String get remoteLastSeenTooltip => '最近测试成功';

  @override
  String get deleteRemoteTitle => '删除设备';

  @override
  String get deleteRemoteBody => '将删除设备配置与其保存的密码，使用该设备的任务将无法执行。';

  @override
  String get refresh => '刷新';

  @override
  String get newFolder => '新建文件夹';

  @override
  String get folderNameLabel => '文件夹名称';

  @override
  String get folderNameRequired => '请输入文件夹名称';

  @override
  String get folderNameInvalid => '名称不能包含 / 或 ..';

  @override
  String get folderExists => '同名文件夹已存在';

  @override
  String get folderCreated => '文件夹已创建';

  @override
  String folderCreateFailed(String code) {
    return '创建失败（$code）';
  }

  @override
  String get folderCreateAction => '创建';

  @override
  String get remoteDirEmpty => '此文件夹为空';
}
