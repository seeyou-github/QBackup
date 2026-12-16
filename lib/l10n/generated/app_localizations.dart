import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In zh, this message translates to:
  /// **'Sync'**
  String get appTitle;

  /// No description provided for @navTasks.
  ///
  /// In zh, this message translates to:
  /// **'同步'**
  String get navTasks;

  /// No description provided for @navProgress.
  ///
  /// In zh, this message translates to:
  /// **'进度'**
  String get navProgress;

  /// No description provided for @navRemote.
  ///
  /// In zh, this message translates to:
  /// **'远端'**
  String get navRemote;

  /// No description provided for @navProfile.
  ///
  /// In zh, this message translates to:
  /// **'我的'**
  String get navProfile;

  /// No description provided for @tasksEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'还没有任务'**
  String get tasksEmptyTitle;

  /// No description provided for @tasksEmptyBody.
  ///
  /// In zh, this message translates to:
  /// **'点击右下角按钮创建第一个备份任务。'**
  String get tasksEmptyBody;

  /// No description provided for @newTask.
  ///
  /// In zh, this message translates to:
  /// **'新建任务'**
  String get newTask;

  /// No description provided for @progressEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'暂无运行记录'**
  String get progressEmptyTitle;

  /// No description provided for @progressEmptyBody.
  ///
  /// In zh, this message translates to:
  /// **'执行任务后，这里显示实时进度与历史记录。'**
  String get progressEmptyBody;

  /// No description provided for @remoteEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'还没有远端设备'**
  String get remoteEmptyTitle;

  /// No description provided for @remoteEmptyBody.
  ///
  /// In zh, this message translates to:
  /// **'在「我的 → 远端设备配置」中添加一个设备。'**
  String get remoteEmptyBody;

  /// No description provided for @themeTitle.
  ///
  /// In zh, this message translates to:
  /// **'主题'**
  String get themeTitle;

  /// No description provided for @themeSystem.
  ///
  /// In zh, this message translates to:
  /// **'跟随系统'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In zh, this message translates to:
  /// **'浅色'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In zh, this message translates to:
  /// **'深色'**
  String get themeDark;

  /// No description provided for @themeModeTitle.
  ///
  /// In zh, this message translates to:
  /// **'主题模式'**
  String get themeModeTitle;

  /// No description provided for @hideCompressTitle.
  ///
  /// In zh, this message translates to:
  /// **'隐藏压缩页面'**
  String get hideCompressTitle;

  /// No description provided for @hideCompressHint.
  ///
  /// In zh, this message translates to:
  /// **'开启后不显示「压缩」分类与其页面；已有的压缩任务与产物不受影响'**
  String get hideCompressHint;

  /// No description provided for @globalExcludes.
  ///
  /// In zh, this message translates to:
  /// **'全局排除'**
  String get globalExcludes;

  /// No description provided for @globalExcludesHint.
  ///
  /// In zh, this message translates to:
  /// **'全局规则优先于任务级规则'**
  String get globalExcludesHint;

  /// No description provided for @excludesDirsTitle.
  ///
  /// In zh, this message translates to:
  /// **'文件夹规则'**
  String get excludesDirsTitle;

  /// No description provided for @excludesFilesTitle.
  ///
  /// In zh, this message translates to:
  /// **'文件规则'**
  String get excludesFilesTitle;

  /// No description provided for @excludesEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无规则'**
  String get excludesEmpty;

  /// No description provided for @addExclude.
  ///
  /// In zh, this message translates to:
  /// **'添加规则'**
  String get addExclude;

  /// No description provided for @editExclude.
  ///
  /// In zh, this message translates to:
  /// **'编辑规则'**
  String get editExclude;

  /// No description provided for @ruleLabel.
  ///
  /// In zh, this message translates to:
  /// **'规则'**
  String get ruleLabel;

  /// No description provided for @ruleEmpty.
  ///
  /// In zh, this message translates to:
  /// **'请填写规则'**
  String get ruleEmpty;

  /// No description provided for @ruleAbsolute.
  ///
  /// In zh, this message translates to:
  /// **'请使用相对路径'**
  String get ruleAbsolute;

  /// No description provided for @ruleTraversal.
  ///
  /// In zh, this message translates to:
  /// **'规则不能包含 ..'**
  String get ruleTraversal;

  /// No description provided for @ruleRegexInvalid.
  ///
  /// In zh, this message translates to:
  /// **'正则表达式无效'**
  String get ruleRegexInvalid;

  /// No description provided for @ruleDuplicate.
  ///
  /// In zh, this message translates to:
  /// **'规则已存在'**
  String get ruleDuplicate;

  /// No description provided for @ruleSyntaxHint.
  ///
  /// In zh, this message translates to:
  /// **'支持通配符 *、**、? 与花括号逗号组合；以 /.../ 表示正则'**
  String get ruleSyntaxHint;

  /// No description provided for @webdavConfig.
  ///
  /// In zh, this message translates to:
  /// **'远端设备配置'**
  String get webdavConfig;

  /// No description provided for @backupRestore.
  ///
  /// In zh, this message translates to:
  /// **'备份还原'**
  String get backupRestore;

  /// No description provided for @exportLogs.
  ///
  /// In zh, this message translates to:
  /// **'导出日志'**
  String get exportLogs;

  /// No description provided for @logSwitchTitle.
  ///
  /// In zh, this message translates to:
  /// **'启用日志'**
  String get logSwitchTitle;

  /// No description provided for @logSwitchOn.
  ///
  /// In zh, this message translates to:
  /// **'已开启，写入 {path}'**
  String logSwitchOn(String path);

  /// No description provided for @logSwitchOff.
  ///
  /// In zh, this message translates to:
  /// **'已关闭：不输出日志、不写文件'**
  String get logSwitchOff;

  /// No description provided for @logSectionTitle.
  ///
  /// In zh, this message translates to:
  /// **'日志'**
  String get logSectionTitle;

  /// No description provided for @transferSectionTitle.
  ///
  /// In zh, this message translates to:
  /// **'传输'**
  String get transferSectionTitle;

  /// No description provided for @syncSectionTitle.
  ///
  /// In zh, this message translates to:
  /// **'同步'**
  String get syncSectionTitle;

  /// No description provided for @syncKeepDeletedTitle.
  ///
  /// In zh, this message translates to:
  /// **'同步不删除文件'**
  String get syncKeepDeletedTitle;

  /// No description provided for @syncKeepDeletedHint.
  ///
  /// In zh, this message translates to:
  /// **'开启后将文件移动到 .Delete 目录，手动删除（局域网同步任务始终直接删除，不受此开关影响）'**
  String get syncKeepDeletedHint;

  /// No description provided for @transferSettingsHint.
  ///
  /// In zh, this message translates to:
  /// **'对所有任务生效'**
  String get transferSettingsHint;

  /// No description provided for @uploadConcurrencyTitle.
  ///
  /// In zh, this message translates to:
  /// **'上传并发'**
  String get uploadConcurrencyTitle;

  /// No description provided for @uploadConcurrencyHint.
  ///
  /// In zh, this message translates to:
  /// **'同时上传的文件数'**
  String get uploadConcurrencyHint;

  /// No description provided for @downloadConcurrencyTitle.
  ///
  /// In zh, this message translates to:
  /// **'下载并发'**
  String get downloadConcurrencyTitle;

  /// No description provided for @downloadConcurrencyHint.
  ///
  /// In zh, this message translates to:
  /// **'同时下载的文件数'**
  String get downloadConcurrencyHint;

  /// No description provided for @segmentSizeTitle.
  ///
  /// In zh, this message translates to:
  /// **'分段大小'**
  String get segmentSizeTitle;

  /// No description provided for @segmentSizeHint.
  ///
  /// In zh, this message translates to:
  /// **'单个文件按此大小切段下载'**
  String get segmentSizeHint;

  /// No description provided for @segmentSizeOff.
  ///
  /// In zh, this message translates to:
  /// **'不分段'**
  String get segmentSizeOff;

  /// No description provided for @segmentConcurrencyTitle.
  ///
  /// In zh, this message translates to:
  /// **'分段并发'**
  String get segmentConcurrencyTitle;

  /// No description provided for @segmentConcurrencyHint.
  ///
  /// In zh, this message translates to:
  /// **'单个文件同时下载的段数'**
  String get segmentConcurrencyHint;

  /// No description provided for @segmentConcurrencyDisabledHint.
  ///
  /// In zh, this message translates to:
  /// **'分段大小选了「不分段」，这一项不生效'**
  String get segmentConcurrencyDisabledHint;

  /// No description provided for @transferConnectionSummary.
  ///
  /// In zh, this message translates to:
  /// **'峰值约 {connections} 条连接'**
  String transferConnectionSummary(int connections);

  /// No description provided for @networkSectionTitle.
  ///
  /// In zh, this message translates to:
  /// **'网络'**
  String get networkSectionTitle;

  /// No description provided for @proxySwitchTitle.
  ///
  /// In zh, this message translates to:
  /// **'使用系统代理'**
  String get proxySwitchTitle;

  /// No description provided for @proxySwitchOn.
  ///
  /// In zh, this message translates to:
  /// **'已检测到系统代理 {server}，备份与下载都走它'**
  String proxySwitchOn(String server);

  /// No description provided for @proxySwitchNone.
  ///
  /// In zh, this message translates to:
  /// **'没检测到系统代理，当前直连'**
  String get proxySwitchNone;

  /// No description provided for @proxySwitchOff.
  ///
  /// In zh, this message translates to:
  /// **'已关闭，所有连接直连'**
  String get proxySwitchOff;

  /// No description provided for @proxySwitchPac.
  ///
  /// In zh, this message translates to:
  /// **'系统使用 PAC 脚本（{url}），暂不支持自动应用'**
  String proxySwitchPac(String url);

  /// No description provided for @proxySwitchUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'只有 Windows 能读取系统代理，其它平台直连'**
  String get proxySwitchUnsupported;

  /// No description provided for @exportLogsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无可导出的日志'**
  String get exportLogsEmpty;

  /// No description provided for @logExported.
  ///
  /// In zh, this message translates to:
  /// **'日志已导出到 {path}'**
  String logExported(String path);

  /// No description provided for @about.
  ///
  /// In zh, this message translates to:
  /// **'关于'**
  String get about;

  /// No description provided for @comingSoon.
  ///
  /// In zh, this message translates to:
  /// **'该功能将在后续里程碑提供'**
  String get comingSoon;

  /// No description provided for @editTask.
  ///
  /// In zh, this message translates to:
  /// **'编辑任务'**
  String get editTask;

  /// No description provided for @nameLabel.
  ///
  /// In zh, this message translates to:
  /// **'名称'**
  String get nameLabel;

  /// No description provided for @nameRequired.
  ///
  /// In zh, this message translates to:
  /// **'请输入任务名称'**
  String get nameRequired;

  /// No description provided for @nameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'名称不能超过 40 个字符'**
  String get nameTooLong;

  /// No description provided for @descriptionLabel.
  ///
  /// In zh, this message translates to:
  /// **'描述'**
  String get descriptionLabel;

  /// No description provided for @descriptionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'描述不能超过 200 个字符'**
  String get descriptionTooLong;

  /// No description provided for @checksumLabel.
  ///
  /// In zh, this message translates to:
  /// **'校验方式'**
  String get checksumLabel;

  /// No description provided for @checksumSize.
  ///
  /// In zh, this message translates to:
  /// **'文件大小与修改时间'**
  String get checksumSize;

  /// No description provided for @checksumMd5.
  ///
  /// In zh, this message translates to:
  /// **'MD5'**
  String get checksumMd5;

  /// No description provided for @checksumSha256.
  ///
  /// In zh, this message translates to:
  /// **'SHA-256'**
  String get checksumSha256;

  /// No description provided for @checksumSha256Hint.
  ///
  /// In zh, this message translates to:
  /// **'首次运行需计算本地哈希'**
  String get checksumSha256Hint;

  /// No description provided for @directionLabel.
  ///
  /// In zh, this message translates to:
  /// **'方向'**
  String get directionLabel;

  /// No description provided for @directionLocalToRemoteSync.
  ///
  /// In zh, this message translates to:
  /// **'同步 本地→远端'**
  String get directionLocalToRemoteSync;

  /// No description provided for @directionRemoteToLocalSync.
  ///
  /// In zh, this message translates to:
  /// **'同步 远端→本地'**
  String get directionRemoteToLocalSync;

  /// No description provided for @directionLocalToRemoteCopy.
  ///
  /// In zh, this message translates to:
  /// **'复制 本地→远端'**
  String get directionLocalToRemoteCopy;

  /// No description provided for @directionRemoteToLocalCopy.
  ///
  /// In zh, this message translates to:
  /// **'复制 远端→本地'**
  String get directionRemoteToLocalCopy;

  /// No description provided for @modeLabel.
  ///
  /// In zh, this message translates to:
  /// **'模式'**
  String get modeLabel;

  /// No description provided for @modeDirect.
  ///
  /// In zh, this message translates to:
  /// **'直接同步'**
  String get modeDirect;

  /// No description provided for @modeCompress.
  ///
  /// In zh, this message translates to:
  /// **'压缩后同步'**
  String get modeCompress;

  /// No description provided for @modeCompressUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'远端→本地方向不支持压缩模式'**
  String get modeCompressUnavailable;

  /// No description provided for @compressSettingsRequired.
  ///
  /// In zh, this message translates to:
  /// **'请先设置压缩参数'**
  String get compressSettingsRequired;

  /// No description provided for @deviceGroupLocal.
  ///
  /// In zh, this message translates to:
  /// **'本地设备'**
  String get deviceGroupLocal;

  /// No description provided for @deviceGroupRemote.
  ///
  /// In zh, this message translates to:
  /// **'远端设备'**
  String get deviceGroupRemote;

  /// No description provided for @localTargetPathLabel.
  ///
  /// In zh, this message translates to:
  /// **'目标文件夹'**
  String get localTargetPathLabel;

  /// No description provided for @localTargetPathRequired.
  ///
  /// In zh, this message translates to:
  /// **'请选择目标文件夹'**
  String get localTargetPathRequired;

  /// No description provided for @invalidAbsolutePath.
  ///
  /// In zh, this message translates to:
  /// **'请填写绝对路径，例如 /storage/emulated/0/Backup 或 D:/Backup'**
  String get invalidAbsolutePath;

  /// No description provided for @pickPath.
  ///
  /// In zh, this message translates to:
  /// **'选择路径'**
  String get pickPath;

  /// No description provided for @remoteFolderPickerTitle.
  ///
  /// In zh, this message translates to:
  /// **'选择远端文件夹'**
  String get remoteFolderPickerTitle;

  /// No description provided for @pickThisFolder.
  ///
  /// In zh, this message translates to:
  /// **'选择此文件夹'**
  String get pickThisFolder;

  /// No description provided for @remoteFolderEmpty.
  ///
  /// In zh, this message translates to:
  /// **'此文件夹为空'**
  String get remoteFolderEmpty;

  /// No description provided for @pathPickerUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'当前平台不支持系统文件夹选择，请手动填写'**
  String get pathPickerUnavailable;

  /// No description provided for @localPathLabel.
  ///
  /// In zh, this message translates to:
  /// **'本地路径'**
  String get localPathLabel;

  /// No description provided for @localPathRequired.
  ///
  /// In zh, this message translates to:
  /// **'请选择或填写本地路径'**
  String get localPathRequired;

  /// No description provided for @compressOutputLabel.
  ///
  /// In zh, this message translates to:
  /// **'压缩输出路径'**
  String get compressOutputLabel;

  /// No description provided for @compressOutputHint.
  ///
  /// In zh, this message translates to:
  /// **'选择压缩产物的存放目录'**
  String get compressOutputHint;

  /// No description provided for @compressScanning.
  ///
  /// In zh, this message translates to:
  /// **'正在扫描本地目录…'**
  String get compressScanning;

  /// No description provided for @compressScanningHint.
  ///
  /// In zh, this message translates to:
  /// **'目录很大时需要一些时间，请稍候'**
  String get compressScanningHint;

  /// No description provided for @compressLoadMore.
  ///
  /// In zh, this message translates to:
  /// **'加载更多（还有 {count} 项）'**
  String compressLoadMore(int count);

  /// No description provided for @compressOutputRequired.
  ///
  /// In zh, this message translates to:
  /// **'请填写压缩输出路径'**
  String get compressOutputRequired;

  /// No description provided for @remoteLabel.
  ///
  /// In zh, this message translates to:
  /// **'远端存储'**
  String get remoteLabel;

  /// No description provided for @remotePathLabel.
  ///
  /// In zh, this message translates to:
  /// **'远端路径'**
  String get remotePathLabel;

  /// No description provided for @remoteEmptyHint.
  ///
  /// In zh, this message translates to:
  /// **'还没有远端设备，请先在「我的 → 远端设备配置」中添加'**
  String get remoteEmptyHint;

  /// No description provided for @remoteRequired.
  ///
  /// In zh, this message translates to:
  /// **'请选择远端设备'**
  String get remoteRequired;

  /// No description provided for @save.
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get save;

  /// No description provided for @close.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get close;

  /// No description provided for @cancel.
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get cancel;

  /// No description provided for @alertOk.
  ///
  /// In zh, this message translates to:
  /// **'确定'**
  String get alertOk;

  /// No description provided for @alertErrorTitle.
  ///
  /// In zh, this message translates to:
  /// **'错误'**
  String get alertErrorTitle;

  /// No description provided for @alertNoticeTitle.
  ///
  /// In zh, this message translates to:
  /// **'提示'**
  String get alertNoticeTitle;

  /// No description provided for @detectChanges.
  ///
  /// In zh, this message translates to:
  /// **'检测差异'**
  String get detectChanges;

  /// No description provided for @runNow.
  ///
  /// In zh, this message translates to:
  /// **'执行'**
  String get runNow;

  /// No description provided for @taskResultSuccess.
  ///
  /// In zh, this message translates to:
  /// **'执行成功'**
  String get taskResultSuccess;

  /// No description provided for @taskResultUpToDate.
  ///
  /// In zh, this message translates to:
  /// **'执行成功 · 无变更'**
  String get taskResultUpToDate;

  /// No description provided for @taskResultFiles.
  ///
  /// In zh, this message translates to:
  /// **'{files} 个文件'**
  String taskResultFiles(int files);

  /// No description provided for @taskResultFailed.
  ///
  /// In zh, this message translates to:
  /// **'执行失败'**
  String get taskResultFailed;

  /// No description provided for @taskResultFailedWithCode.
  ///
  /// In zh, this message translates to:
  /// **'执行失败：{code}'**
  String taskResultFailedWithCode(String code);

  /// No description provided for @taskResultCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消'**
  String get taskResultCancelled;

  /// No description provided for @taskResultPaused.
  ///
  /// In zh, this message translates to:
  /// **'已暂停'**
  String get taskResultPaused;

  /// No description provided for @taskAlreadyRunning.
  ///
  /// In zh, this message translates to:
  /// **'已有任务正在运行，请等待完成或先取消'**
  String get taskAlreadyRunning;

  /// No description provided for @resumeRun.
  ///
  /// In zh, this message translates to:
  /// **'继续'**
  String get resumeRun;

  /// No description provided for @abandonRun.
  ///
  /// In zh, this message translates to:
  /// **'放弃运行'**
  String get abandonRun;

  /// No description provided for @abandonRunTitle.
  ///
  /// In zh, this message translates to:
  /// **'放弃中断的运行？'**
  String get abandonRunTitle;

  /// No description provided for @abandonRunBody.
  ///
  /// In zh, this message translates to:
  /// **'将把该运行标记为已取消，已完成的文件保留。'**
  String get abandonRunBody;

  /// No description provided for @deleteTask.
  ///
  /// In zh, this message translates to:
  /// **'删除任务'**
  String get deleteTask;

  /// No description provided for @deleteTaskTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除任务'**
  String get deleteTaskTitle;

  /// No description provided for @deleteTaskBody.
  ///
  /// In zh, this message translates to:
  /// **'将删除本地任务配置，不会删除远端数据。'**
  String get deleteTaskBody;

  /// No description provided for @delete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get delete;

  /// No description provided for @loadFailed.
  ///
  /// In zh, this message translates to:
  /// **'加载失败'**
  String get loadFailed;

  /// No description provided for @retry.
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get retry;

  /// No description provided for @saveFailed.
  ///
  /// In zh, this message translates to:
  /// **'保存失败（{code}）'**
  String saveFailed(String code);

  /// No description provided for @invalidRelativePath.
  ///
  /// In zh, this message translates to:
  /// **'路径不能是绝对路径，也不能包含 ..'**
  String get invalidRelativePath;

  /// No description provided for @addRemote.
  ///
  /// In zh, this message translates to:
  /// **'添加设备'**
  String get addRemote;

  /// No description provided for @editRemote.
  ///
  /// In zh, this message translates to:
  /// **'编辑设备'**
  String get editRemote;

  /// No description provided for @remoteNameLabel.
  ///
  /// In zh, this message translates to:
  /// **'名称'**
  String get remoteNameLabel;

  /// No description provided for @remoteNameRequired.
  ///
  /// In zh, this message translates to:
  /// **'请填写设备名称'**
  String get remoteNameRequired;

  /// No description provided for @remoteUrlLabel.
  ///
  /// In zh, this message translates to:
  /// **'服务器地址'**
  String get remoteUrlLabel;

  /// No description provided for @remoteUrlHint.
  ///
  /// In zh, this message translates to:
  /// **'例如 https://dav.example.com/remote.php/dav/files/user/'**
  String get remoteUrlHint;

  /// No description provided for @remoteUrlInvalid.
  ///
  /// In zh, this message translates to:
  /// **'请输入有效的 https 地址'**
  String get remoteUrlInvalid;

  /// No description provided for @remoteUrlHttpsOnly.
  ///
  /// In zh, this message translates to:
  /// **'仅支持 https:// 地址，不支持 HTTP'**
  String get remoteUrlHttpsOnly;

  /// No description provided for @remoteUsernameLabel.
  ///
  /// In zh, this message translates to:
  /// **'用户名'**
  String get remoteUsernameLabel;

  /// No description provided for @remotePasswordLabel.
  ///
  /// In zh, this message translates to:
  /// **'密码'**
  String get remotePasswordLabel;

  /// No description provided for @remotePasswordKeepHint.
  ///
  /// In zh, this message translates to:
  /// **'留空则保留已保存的密码'**
  String get remotePasswordKeepHint;

  /// No description provided for @remotePasswordStoreHint.
  ///
  /// In zh, this message translates to:
  /// **'密码保存在系统安全存储中'**
  String get remotePasswordStoreHint;

  /// No description provided for @testConnection.
  ///
  /// In zh, this message translates to:
  /// **'测试连接'**
  String get testConnection;

  /// No description provided for @testFailedDetail.
  ///
  /// In zh, this message translates to:
  /// **'连接失败（{code}）'**
  String testFailedDetail(String code);

  /// No description provided for @testFailedWithDetail.
  ///
  /// In zh, this message translates to:
  /// **'连接失败（{code}）：{detail}'**
  String testFailedWithDetail(String code, String detail);

  /// No description provided for @capCanWrite.
  ///
  /// In zh, this message translates to:
  /// **'可写'**
  String get capCanWrite;

  /// No description provided for @capReadOnly.
  ///
  /// In zh, this message translates to:
  /// **'只读'**
  String get capReadOnly;

  /// No description provided for @capChecksum.
  ///
  /// In zh, this message translates to:
  /// **'支持校验和'**
  String get capChecksum;

  /// No description provided for @remoteNeverTested.
  ///
  /// In zh, this message translates to:
  /// **'尚未测试连接'**
  String get remoteNeverTested;

  /// No description provided for @remoteLastSeenTooltip.
  ///
  /// In zh, this message translates to:
  /// **'最近测试成功'**
  String get remoteLastSeenTooltip;

  /// No description provided for @deleteRemoteTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除设备'**
  String get deleteRemoteTitle;

  /// No description provided for @deleteRemoteBody.
  ///
  /// In zh, this message translates to:
  /// **'将删除设备配置与其保存的密码，使用该设备的任务将无法执行。'**
  String get deleteRemoteBody;

  /// No description provided for @refresh.
  ///
  /// In zh, this message translates to:
  /// **'刷新'**
  String get refresh;

  /// No description provided for @newFolder.
  ///
  /// In zh, this message translates to:
  /// **'新建文件夹'**
  String get newFolder;

  /// No description provided for @folderNameLabel.
  ///
  /// In zh, this message translates to:
  /// **'文件夹名称'**
  String get folderNameLabel;

  /// No description provided for @folderNameRequired.
  ///
  /// In zh, this message translates to:
  /// **'请输入文件夹名称'**
  String get folderNameRequired;

  /// No description provided for @folderNameInvalid.
  ///
  /// In zh, this message translates to:
  /// **'名称不能包含 / 或 ..'**
  String get folderNameInvalid;

  /// No description provided for @folderExists.
  ///
  /// In zh, this message translates to:
  /// **'同名文件夹已存在'**
  String get folderExists;

  /// No description provided for @folderCreated.
  ///
  /// In zh, this message translates to:
  /// **'文件夹已创建'**
  String get folderCreated;

  /// No description provided for @folderCreateFailed.
  ///
  /// In zh, this message translates to:
  /// **'创建失败（{code}）'**
  String folderCreateFailed(String code);

  /// No description provided for @folderCreateAction.
  ///
  /// In zh, this message translates to:
  /// **'创建'**
  String get folderCreateAction;

  /// No description provided for @remoteDirEmpty.
  ///
  /// In zh, this message translates to:
  /// **'此文件夹为空'**
  String get remoteDirEmpty;

  /// No description provided for @diffTitle.
  ///
  /// In zh, this message translates to:
  /// **'差异：{name}'**
  String diffTitle(String name);

  /// No description provided for @diffAdded.
  ///
  /// In zh, this message translates to:
  /// **'新增 {count}'**
  String diffAdded(int count);

  /// No description provided for @diffModified.
  ///
  /// In zh, this message translates to:
  /// **'修改 {count}'**
  String diffModified(int count);

  /// No description provided for @diffDeleted.
  ///
  /// In zh, this message translates to:
  /// **'删除 {count}'**
  String diffDeleted(int count);

  /// No description provided for @diffUnchanged.
  ///
  /// In zh, this message translates to:
  /// **'未变 {count}'**
  String diffUnchanged(int count);

  /// No description provided for @diffExtrasKept.
  ///
  /// In zh, this message translates to:
  /// **'保留 {count}'**
  String diffExtrasKept(int count);

  /// No description provided for @diffExcluded.
  ///
  /// In zh, this message translates to:
  /// **'排除 {count}'**
  String diffExcluded(int count);

  /// No description provided for @diffStart.
  ///
  /// In zh, this message translates to:
  /// **'开始执行'**
  String get diffStart;

  /// No description provided for @diffOpenLocal.
  ///
  /// In zh, this message translates to:
  /// **'打开本地路径'**
  String get diffOpenLocal;

  /// No description provided for @diffOpenRemote.
  ///
  /// In zh, this message translates to:
  /// **'打开远端路径'**
  String get diffOpenRemote;

  /// No description provided for @diffOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'打不开这个路径'**
  String get diffOpenFailed;

  /// No description provided for @diffTagAdded.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get diffTagAdded;

  /// No description provided for @diffTagModified.
  ///
  /// In zh, this message translates to:
  /// **'修改'**
  String get diffTagModified;

  /// No description provided for @diffTagDeleted.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get diffTagDeleted;

  /// No description provided for @diffTagKept.
  ///
  /// In zh, this message translates to:
  /// **'保留'**
  String get diffTagKept;

  /// No description provided for @diffTagTimestampOnly.
  ///
  /// In zh, this message translates to:
  /// **'仅时间戳'**
  String get diffTagTimestampOnly;

  /// No description provided for @snapshotMissing.
  ///
  /// In zh, this message translates to:
  /// **'目标端目录里已经有文件，但找不到上次同步时写下的内容快照。快照是判断「哪些文件不用再传」的记账；没有它就无法确认现有文件是否可信，直接继续可能把它们当成多余内容删掉。'**
  String get snapshotMissing;

  /// No description provided for @snapshotMissingAction.
  ///
  /// In zh, this message translates to:
  /// **'清空目标端并重新开始'**
  String get snapshotMissingAction;

  /// No description provided for @snapshotMissingConfirm.
  ///
  /// In zh, this message translates to:
  /// **'将删除目标端目录下的全部文件（保留 .qbackup 快照目录），然后按首次同步重新开始。此操作不可撤销。'**
  String get snapshotMissingConfirm;

  /// No description provided for @snapshotAdoptAction.
  ///
  /// In zh, this message translates to:
  /// **'接管现有内容作为基准'**
  String get snapshotAdoptAction;

  /// No description provided for @snapshotAdoptConfirm.
  ///
  /// In zh, this message translates to:
  /// **'以本地文件列表为基准接管目标端现有内容：不传输、不删除，只按大小与修改时间记账。随后差异页会把目标端多出来的文件列为待删除，确认后再执行。'**
  String get snapshotAdoptConfirm;

  /// No description provided for @snapshotCreateLocalAction.
  ///
  /// In zh, this message translates to:
  /// **'创建本地同步快照'**
  String get snapshotCreateLocalAction;

  /// No description provided for @snapshotCreateLocalConfirm.
  ///
  /// In zh, this message translates to:
  /// **'需要确保远端和本地文件一致。'**
  String get snapshotCreateLocalConfirm;

  /// No description provided for @diffRemotePathTitle.
  ///
  /// In zh, this message translates to:
  /// **'远端路径'**
  String get diffRemotePathTitle;

  /// No description provided for @diffRemotePathDevice.
  ///
  /// In zh, this message translates to:
  /// **'设备'**
  String get diffRemotePathDevice;

  /// No description provided for @diffUpToDateTitle.
  ///
  /// In zh, this message translates to:
  /// **'已是最新'**
  String get diffUpToDateTitle;

  /// No description provided for @diffUpToDateBody.
  ///
  /// In zh, this message translates to:
  /// **'本地与远端没有差异。'**
  String get diffUpToDateBody;

  /// No description provided for @diffDeleteHint.
  ///
  /// In zh, this message translates to:
  /// **'同步将删除'**
  String get diffDeleteHint;

  /// No description provided for @diffExtraKeptHint.
  ///
  /// In zh, this message translates to:
  /// **'复制模式保留'**
  String get diffExtraKeptHint;

  /// No description provided for @diffScanning.
  ///
  /// In zh, this message translates to:
  /// **'正在扫描差异…'**
  String get diffScanning;

  /// No description provided for @compressDiffArtifactMeta.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个文件 · {size}'**
  String compressDiffArtifactMeta(int count, String size);

  /// No description provided for @compressDiffRebuild.
  ///
  /// In zh, this message translates to:
  /// **'待重建 {count}'**
  String compressDiffRebuild(int count);

  /// No description provided for @compressDiffSkipped.
  ///
  /// In zh, this message translates to:
  /// **'跳过 {count}'**
  String compressDiffSkipped(int count);

  /// No description provided for @compressDiffStale.
  ///
  /// In zh, this message translates to:
  /// **'待清理 {count}'**
  String compressDiffStale(int count);

  /// No description provided for @compressDiffEncrypted.
  ///
  /// In zh, this message translates to:
  /// **'加密'**
  String get compressDiffEncrypted;

  /// No description provided for @compressDiffHot.
  ///
  /// In zh, this message translates to:
  /// **'高频'**
  String get compressDiffHot;

  /// No description provided for @compressDiffReasonFirstRun.
  ///
  /// In zh, this message translates to:
  /// **'首次运行，全量压缩'**
  String get compressDiffReasonFirstRun;

  /// No description provided for @compressDiffReasonFilesChanged.
  ///
  /// In zh, this message translates to:
  /// **'文件有变化'**
  String get compressDiffReasonFilesChanged;

  /// No description provided for @compressDiffReasonHotChanged.
  ///
  /// In zh, this message translates to:
  /// **'仅高频文件有变化'**
  String get compressDiffReasonHotChanged;

  /// No description provided for @compressDiffReasonMissing.
  ///
  /// In zh, this message translates to:
  /// **'产物缺失，需重建'**
  String get compressDiffReasonMissing;

  /// No description provided for @compressDiffReasonHashMismatch.
  ///
  /// In zh, this message translates to:
  /// **'产物哈希不符'**
  String get compressDiffReasonHashMismatch;

  /// No description provided for @compressDiffReasonFailure.
  ///
  /// In zh, this message translates to:
  /// **'上次失败，重试'**
  String get compressDiffReasonFailure;

  /// No description provided for @compressDiffUpToDateTitle.
  ///
  /// In zh, this message translates to:
  /// **'无需压缩'**
  String get compressDiffUpToDateTitle;

  /// No description provided for @compressDiffUpToDateBody.
  ///
  /// In zh, this message translates to:
  /// **'本地内容与上次产物一致，本次不会产生新的 zip。'**
  String get compressDiffUpToDateBody;

  /// No description provided for @compressDiffFirstRunHint.
  ///
  /// In zh, this message translates to:
  /// **'首次运行：全部选中根都会重新压缩。'**
  String get compressDiffFirstRunHint;

  /// No description provided for @compressDiffOrphanTitle.
  ///
  /// In zh, this message translates to:
  /// **'不再产出的产物'**
  String get compressDiffOrphanTitle;

  /// No description provided for @compressDiffStaleHint.
  ///
  /// In zh, this message translates to:
  /// **'同步模式将删除'**
  String get compressDiffStaleHint;

  /// No description provided for @compressDiffSkipHint.
  ///
  /// In zh, this message translates to:
  /// **'内容未变，跳过'**
  String get compressDiffSkipHint;

  /// No description provided for @compressDiffOnlyRebuild.
  ///
  /// In zh, this message translates to:
  /// **'仅显示待重建'**
  String get compressDiffOnlyRebuild;

  /// No description provided for @runPhaseIdle.
  ///
  /// In zh, this message translates to:
  /// **'空闲'**
  String get runPhaseIdle;

  /// No description provided for @runPhasePreflight.
  ///
  /// In zh, this message translates to:
  /// **'准备'**
  String get runPhasePreflight;

  /// No description provided for @runPhaseScan.
  ///
  /// In zh, this message translates to:
  /// **'扫描'**
  String get runPhaseScan;

  /// No description provided for @runPhasePlan.
  ///
  /// In zh, this message translates to:
  /// **'计划'**
  String get runPhasePlan;

  /// No description provided for @runPhaseCompress.
  ///
  /// In zh, this message translates to:
  /// **'压缩'**
  String get runPhaseCompress;

  /// No description provided for @runPhaseTransfer.
  ///
  /// In zh, this message translates to:
  /// **'传输'**
  String get runPhaseTransfer;

  /// No description provided for @runPhaseVerify.
  ///
  /// In zh, this message translates to:
  /// **'校验'**
  String get runPhaseVerify;

  /// No description provided for @runPhaseFinalize.
  ///
  /// In zh, this message translates to:
  /// **'收尾'**
  String get runPhaseFinalize;

  /// No description provided for @runStatusPending.
  ///
  /// In zh, this message translates to:
  /// **'等待'**
  String get runStatusPending;

  /// No description provided for @runStatusRunning.
  ///
  /// In zh, this message translates to:
  /// **'运行中'**
  String get runStatusRunning;

  /// No description provided for @runStatusSuccess.
  ///
  /// In zh, this message translates to:
  /// **'成功'**
  String get runStatusSuccess;

  /// No description provided for @runStatusPartial.
  ///
  /// In zh, this message translates to:
  /// **'部分完成'**
  String get runStatusPartial;

  /// No description provided for @runStatusFailed.
  ///
  /// In zh, this message translates to:
  /// **'失败'**
  String get runStatusFailed;

  /// No description provided for @runStatusCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消'**
  String get runStatusCancelled;

  /// No description provided for @runStatusPaused.
  ///
  /// In zh, this message translates to:
  /// **'已暂停'**
  String get runStatusPaused;

  /// No description provided for @runStatusInterrupted.
  ///
  /// In zh, this message translates to:
  /// **'已中断'**
  String get runStatusInterrupted;

  /// No description provided for @progressCancel.
  ///
  /// In zh, this message translates to:
  /// **'取消运行'**
  String get progressCancel;

  /// No description provided for @progressPause.
  ///
  /// In zh, this message translates to:
  /// **'暂停'**
  String get progressPause;

  /// No description provided for @progressResume.
  ///
  /// In zh, this message translates to:
  /// **'继续'**
  String get progressResume;

  /// No description provided for @progressResumeRestarts.
  ///
  /// In zh, this message translates to:
  /// **'继续时当前文件会从头上传（WebDAV 不支持断点续传）'**
  String get progressResumeRestarts;

  /// No description provided for @progressPausing.
  ///
  /// In zh, this message translates to:
  /// **'正在暂停…'**
  String get progressPausing;

  /// No description provided for @progressCancelling.
  ///
  /// In zh, this message translates to:
  /// **'正在取消…'**
  String get progressCancelling;

  /// No description provided for @progressSpeed.
  ///
  /// In zh, this message translates to:
  /// **'{speed}/s'**
  String progressSpeed(String speed);

  /// No description provided for @progressEta.
  ///
  /// In zh, this message translates to:
  /// **'剩余：{eta}'**
  String progressEta(String eta);

  /// No description provided for @progressPercent.
  ///
  /// In zh, this message translates to:
  /// **'{percent}%'**
  String progressPercent(int percent);

  /// No description provided for @progressTransferSize.
  ///
  /// In zh, this message translates to:
  /// **'{done} / {total}'**
  String progressTransferSize(String done, String total);

  /// No description provided for @progressSpeedNow.
  ///
  /// In zh, this message translates to:
  /// **'网速：{speed}'**
  String progressSpeedNow(String speed);

  /// No description provided for @progressEtaUnknown.
  ///
  /// In zh, this message translates to:
  /// **'剩余：-:-'**
  String get progressEtaUnknown;

  /// No description provided for @progressFiles.
  ///
  /// In zh, this message translates to:
  /// **'{done}/{total} 个文件'**
  String progressFiles(int done, int total);

  /// No description provided for @progressCompressQueue.
  ///
  /// In zh, this message translates to:
  /// **'压缩队列'**
  String get progressCompressQueue;

  /// No description provided for @progressArchives.
  ///
  /// In zh, this message translates to:
  /// **'{done}/{total} 个压缩包'**
  String progressArchives(int done, int total);

  /// No description provided for @progressCompressItems.
  ///
  /// In zh, this message translates to:
  /// **'{done}/{total} 项'**
  String progressCompressItems(int done, int total);

  /// No description provided for @progressQueueFiles.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个文件'**
  String progressQueueFiles(int count);

  /// No description provided for @progressQueueDone.
  ///
  /// In zh, this message translates to:
  /// **'已上传'**
  String get progressQueueDone;

  /// No description provided for @progressQueueFailed.
  ///
  /// In zh, this message translates to:
  /// **'失败'**
  String get progressQueueFailed;

  /// No description provided for @progressQueueDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已清理'**
  String get progressQueueDeleted;

  /// No description provided for @progressLog.
  ///
  /// In zh, this message translates to:
  /// **'日志'**
  String get progressLog;

  /// No description provided for @progressClear.
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get progressClear;

  /// No description provided for @progressClearTitle.
  ///
  /// In zh, this message translates to:
  /// **'清空记录'**
  String get progressClearTitle;

  /// No description provided for @progressClearBody.
  ///
  /// In zh, this message translates to:
  /// **'将删除全部运行历史与已结束的下载、上传记录。正在进行的任务不受影响。'**
  String get progressClearBody;

  /// No description provided for @downloadStatusRunning.
  ///
  /// In zh, this message translates to:
  /// **'下载中'**
  String get downloadStatusRunning;

  /// No description provided for @uploadStatusRunning.
  ///
  /// In zh, this message translates to:
  /// **'上传中'**
  String get uploadStatusRunning;

  /// No description provided for @progressListing.
  ///
  /// In zh, this message translates to:
  /// **'正在列举文件…'**
  String get progressListing;

  /// No description provided for @progressFailedFiles.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个文件失败'**
  String progressFailedFiles(int count);

  /// No description provided for @progressLogPhase.
  ///
  /// In zh, this message translates to:
  /// **'阶段：{phase}'**
  String progressLogPhase(String phase);

  /// No description provided for @progressLogFileDone.
  ///
  /// In zh, this message translates to:
  /// **'完成：{path}'**
  String progressLogFileDone(String path);

  /// No description provided for @progressLogFileFailed.
  ///
  /// In zh, this message translates to:
  /// **'失败：{path}'**
  String progressLogFileFailed(String path);

  /// No description provided for @progressRecent.
  ///
  /// In zh, this message translates to:
  /// **'最近运行'**
  String get progressRecent;

  /// No description provided for @progressRecentEmpty.
  ///
  /// In zh, this message translates to:
  /// **'还没有运行记录'**
  String get progressRecentEmpty;

  /// No description provided for @progressRunningTitle.
  ///
  /// In zh, this message translates to:
  /// **'{name} · {phase}'**
  String progressRunningTitle(String name, String phase);

  /// No description provided for @progressError.
  ///
  /// In zh, this message translates to:
  /// **'错误：{code}'**
  String progressError(String code);

  /// No description provided for @progressDownloadFailed.
  ///
  /// In zh, this message translates to:
  /// **'部分文件下载失败，详见日志'**
  String get progressDownloadFailed;

  /// No description provided for @runDetailTitle.
  ///
  /// In zh, this message translates to:
  /// **'任务详情'**
  String get runDetailTitle;

  /// No description provided for @runDetailFiles.
  ///
  /// In zh, this message translates to:
  /// **'文件明细'**
  String get runDetailFiles;

  /// No description provided for @runDetailEmpty.
  ///
  /// In zh, this message translates to:
  /// **'本次运行没有文件变更'**
  String get runDetailEmpty;

  /// No description provided for @runDetailFailedReason.
  ///
  /// In zh, this message translates to:
  /// **'失败原因'**
  String get runDetailFailedReason;

  /// No description provided for @runDetailStartedAt.
  ///
  /// In zh, this message translates to:
  /// **'开始'**
  String get runDetailStartedAt;

  /// No description provided for @runDetailDuration.
  ///
  /// In zh, this message translates to:
  /// **'耗时'**
  String get runDetailDuration;

  /// No description provided for @runDetailTotalSize.
  ///
  /// In zh, this message translates to:
  /// **'总大小'**
  String get runDetailTotalSize;

  /// No description provided for @runDetailDoneSize.
  ///
  /// In zh, this message translates to:
  /// **'已完成'**
  String get runDetailDoneSize;

  /// No description provided for @runDetailAverageSpeed.
  ///
  /// In zh, this message translates to:
  /// **'平均网速'**
  String get runDetailAverageSpeed;

  /// No description provided for @runDetailFilesCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个文件'**
  String runDetailFilesCount(int count);

  /// No description provided for @runDetailArchives.
  ///
  /// In zh, this message translates to:
  /// **'压缩包变动'**
  String get runDetailArchives;

  /// No description provided for @runDetailArchivesCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个压缩包'**
  String runDetailArchivesCount(int count);

  /// No description provided for @runDetailArchivesEmpty.
  ///
  /// In zh, this message translates to:
  /// **'本次运行没有压缩包变动'**
  String get runDetailArchivesEmpty;

  /// No description provided for @runActionAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get runActionAdd;

  /// No description provided for @runActionModify.
  ///
  /// In zh, this message translates to:
  /// **'修改'**
  String get runActionModify;

  /// No description provided for @runActionDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get runActionDelete;

  /// No description provided for @runItemPending.
  ///
  /// In zh, this message translates to:
  /// **'待处理'**
  String get runItemPending;

  /// No description provided for @runItemOk.
  ///
  /// In zh, this message translates to:
  /// **'成功'**
  String get runItemOk;

  /// No description provided for @runItemFailed.
  ///
  /// In zh, this message translates to:
  /// **'失败'**
  String get runItemFailed;

  /// No description provided for @runItemSkipped.
  ///
  /// In zh, this message translates to:
  /// **'已跳过'**
  String get runItemSkipped;

  /// No description provided for @remoteActionFailed.
  ///
  /// In zh, this message translates to:
  /// **'操作失败：{code}'**
  String remoteActionFailed(String code);

  /// No description provided for @remoteBusyHint.
  ///
  /// In zh, this message translates to:
  /// **'上一个远端操作还没结束，请稍候再试'**
  String get remoteBusyHint;

  /// No description provided for @remoteRenamed.
  ///
  /// In zh, this message translates to:
  /// **'已重命名为 {name}'**
  String remoteRenamed(String name);

  /// No description provided for @remoteUpload.
  ///
  /// In zh, this message translates to:
  /// **'上传'**
  String get remoteUpload;

  /// No description provided for @remoteUploadFiles.
  ///
  /// In zh, this message translates to:
  /// **'上传文件（可多选）'**
  String get remoteUploadFiles;

  /// No description provided for @remoteUploadFolder.
  ///
  /// In zh, this message translates to:
  /// **'上传文件夹'**
  String get remoteUploadFolder;

  /// No description provided for @remoteUploaded.
  ///
  /// In zh, this message translates to:
  /// **'已上传 {count} 个文件'**
  String remoteUploaded(int count);

  /// No description provided for @remoteUploadEmpty.
  ///
  /// In zh, this message translates to:
  /// **'没有选择文件'**
  String get remoteUploadEmpty;

  /// No description provided for @transferFileCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个文件'**
  String transferFileCount(int count);

  /// No description provided for @transferDetailTarget.
  ///
  /// In zh, this message translates to:
  /// **'目标'**
  String get transferDetailTarget;

  /// No description provided for @transferDetailEmpty.
  ///
  /// In zh, this message translates to:
  /// **'这条任务没有保留文件清单'**
  String get transferDetailEmpty;

  /// No description provided for @transferFilePending.
  ///
  /// In zh, this message translates to:
  /// **'未上传'**
  String get transferFilePending;

  /// No description provided for @transferFileUploaded.
  ///
  /// In zh, this message translates to:
  /// **'已上传'**
  String get transferFileUploaded;

  /// No description provided for @transferFileUploading.
  ///
  /// In zh, this message translates to:
  /// **'上传中 {percent}%'**
  String transferFileUploading(int percent);

  /// No description provided for @transferFilePendingDownload.
  ///
  /// In zh, this message translates to:
  /// **'未下载'**
  String get transferFilePendingDownload;

  /// No description provided for @transferFileDownloaded.
  ///
  /// In zh, this message translates to:
  /// **'已下载'**
  String get transferFileDownloaded;

  /// No description provided for @transferFileDownloading.
  ///
  /// In zh, this message translates to:
  /// **'下载中 {percent}%'**
  String transferFileDownloading(int percent);

  /// No description provided for @remoteDownloadPickDir.
  ///
  /// In zh, this message translates to:
  /// **'选择下载位置'**
  String get remoteDownloadPickDir;

  /// No description provided for @taskStop.
  ///
  /// In zh, this message translates to:
  /// **'停止'**
  String get taskStop;

  /// No description provided for @taskStopping.
  ///
  /// In zh, this message translates to:
  /// **'正在停止…'**
  String get taskStopping;

  /// No description provided for @taskRunning.
  ///
  /// In zh, this message translates to:
  /// **'执行中…'**
  String get taskRunning;

  /// 任务已经加入执行队列（等待前面的任务跑完），执行按钮改成这个名字并置灰。
  ///
  /// In zh, this message translates to:
  /// **'已在队列'**
  String get taskQueued;

  /// No description provided for @queueTitle.
  ///
  /// In zh, this message translates to:
  /// **'任务队列'**
  String get queueTitle;

  /// No description provided for @queueWaiting.
  ///
  /// In zh, this message translates to:
  /// **'等待执行'**
  String get queueWaiting;

  /// No description provided for @taskMore.
  ///
  /// In zh, this message translates to:
  /// **'更多操作'**
  String get taskMore;

  /// No description provided for @remoteHome.
  ///
  /// In zh, this message translates to:
  /// **'根目录'**
  String get remoteHome;

  /// No description provided for @remoteDownload.
  ///
  /// In zh, this message translates to:
  /// **'下载'**
  String get remoteDownload;

  /// No description provided for @remoteRename.
  ///
  /// In zh, this message translates to:
  /// **'重命名'**
  String get remoteRename;

  /// No description provided for @remoteDelete.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get remoteDelete;

  /// No description provided for @remoteProperties.
  ///
  /// In zh, this message translates to:
  /// **'属性'**
  String get remoteProperties;

  /// No description provided for @remoteQuotaSummary.
  ///
  /// In zh, this message translates to:
  /// **'总：{total}，剩：{free}，使用率：{percent}%'**
  String remoteQuotaSummary(String total, String free, String percent);

  /// No description provided for @propertiesSize.
  ///
  /// In zh, this message translates to:
  /// **'大小'**
  String get propertiesSize;

  /// No description provided for @propertiesContains.
  ///
  /// In zh, this message translates to:
  /// **'包含'**
  String get propertiesContains;

  /// No description provided for @propertiesCreated.
  ///
  /// In zh, this message translates to:
  /// **'创建时间'**
  String get propertiesCreated;

  /// No description provided for @propertiesModified.
  ///
  /// In zh, this message translates to:
  /// **'修改时间'**
  String get propertiesModified;

  /// No description provided for @propertiesCalculating.
  ///
  /// In zh, this message translates to:
  /// **'正在统计…'**
  String get propertiesCalculating;

  /// No description provided for @propertiesCalculatingProgress.
  ///
  /// In zh, this message translates to:
  /// **'正在统计…（已扫描 {folders} 个文件夹，{files} 个文件）'**
  String propertiesCalculatingProgress(int folders, int files);

  /// No description provided for @propertiesStatsFailed.
  ///
  /// In zh, this message translates to:
  /// **'文件夹统计失败'**
  String get propertiesStatsFailed;

  /// No description provided for @propertiesContainsValue.
  ///
  /// In zh, this message translates to:
  /// **'{files} 个文件，{folders} 个文件夹'**
  String propertiesContainsValue(int files, int folders);

  /// No description provided for @propertiesSizeValue.
  ///
  /// In zh, this message translates to:
  /// **'{size} ({bytes} 字节)'**
  String propertiesSizeValue(String size, String bytes);

  /// No description provided for @remoteMultiSelect.
  ///
  /// In zh, this message translates to:
  /// **'多选'**
  String get remoteMultiSelect;

  /// No description provided for @remoteCopy.
  ///
  /// In zh, this message translates to:
  /// **'复制'**
  String get remoteCopy;

  /// No description provided for @remoteCut.
  ///
  /// In zh, this message translates to:
  /// **'剪切'**
  String get remoteCut;

  /// No description provided for @remotePaste.
  ///
  /// In zh, this message translates to:
  /// **'粘贴'**
  String get remotePaste;

  /// No description provided for @remoteCopyTo.
  ///
  /// In zh, this message translates to:
  /// **'复制到'**
  String get remoteCopyTo;

  /// No description provided for @remoteMoveTo.
  ///
  /// In zh, this message translates to:
  /// **'移动到'**
  String get remoteMoveTo;

  /// No description provided for @remoteSelectAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get remoteSelectAll;

  /// No description provided for @remoteInvertSelection.
  ///
  /// In zh, this message translates to:
  /// **'反选'**
  String get remoteInvertSelection;

  /// No description provided for @remoteClearSelection.
  ///
  /// In zh, this message translates to:
  /// **'取消全选'**
  String get remoteClearSelection;

  /// No description provided for @remoteDeleteSelected.
  ///
  /// In zh, this message translates to:
  /// **'删除选中'**
  String get remoteDeleteSelected;

  /// No description provided for @remoteSelectionCount.
  ///
  /// In zh, this message translates to:
  /// **'已选 {count} 项'**
  String remoteSelectionCount(int count);

  /// No description provided for @remoteCopied.
  ///
  /// In zh, this message translates to:
  /// **'已复制 {count} 项'**
  String remoteCopied(int count);

  /// No description provided for @remoteMoved.
  ///
  /// In zh, this message translates to:
  /// **'已移动 {count} 项'**
  String remoteMoved(int count);

  /// No description provided for @remoteDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已删除 {count} 项'**
  String remoteDeleted(int count);

  /// No description provided for @remoteDeleteProgressTitle.
  ///
  /// In zh, this message translates to:
  /// **'正在删除…'**
  String get remoteDeleteProgressTitle;

  /// No description provided for @remoteDeleteProgressDone.
  ///
  /// In zh, this message translates to:
  /// **'删除完成'**
  String get remoteDeleteProgressDone;

  /// No description provided for @remoteDeleteProgressFailed.
  ///
  /// In zh, this message translates to:
  /// **'删除未完成'**
  String get remoteDeleteProgressFailed;

  /// No description provided for @remoteDeleteProgressCancelled.
  ///
  /// In zh, this message translates to:
  /// **'删除已取消'**
  String get remoteDeleteProgressCancelled;

  /// No description provided for @remoteDeleteProgressCount.
  ///
  /// In zh, this message translates to:
  /// **'已完成 {done} / {total}'**
  String remoteDeleteProgressCount(int done, int total);

  /// No description provided for @remoteDeleteProgressCurrent.
  ///
  /// In zh, this message translates to:
  /// **'正在删除：{path}'**
  String remoteDeleteProgressCurrent(String path);

  /// No description provided for @remoteDeleteCancelling.
  ///
  /// In zh, this message translates to:
  /// **'正在取消…'**
  String get remoteDeleteCancelling;

  /// No description provided for @remoteDeleteCancelledHint.
  ///
  /// In zh, this message translates to:
  /// **'已停止，剩余文件没有删除。'**
  String get remoteDeleteCancelledHint;

  /// No description provided for @remoteDeleteFailedCount.
  ///
  /// In zh, this message translates to:
  /// **'失败 {count} 项'**
  String remoteDeleteFailedCount(int count);

  /// No description provided for @remoteDownloaded.
  ///
  /// In zh, this message translates to:
  /// **'已下载到 {path}'**
  String remoteDownloaded(String path);

  /// No description provided for @remoteClipboardEmpty.
  ///
  /// In zh, this message translates to:
  /// **'剪贴板为空'**
  String get remoteClipboardEmpty;

  /// No description provided for @remoteRenameTitle.
  ///
  /// In zh, this message translates to:
  /// **'重命名'**
  String get remoteRenameTitle;

  /// No description provided for @remoteRenameLabel.
  ///
  /// In zh, this message translates to:
  /// **'新名称'**
  String get remoteRenameLabel;

  /// No description provided for @remoteRenameAction.
  ///
  /// In zh, this message translates to:
  /// **'确定'**
  String get remoteRenameAction;

  /// No description provided for @remoteRenameRequired.
  ///
  /// In zh, this message translates to:
  /// **'请输入名称'**
  String get remoteRenameRequired;

  /// No description provided for @remoteNameInvalid.
  ///
  /// In zh, this message translates to:
  /// **'名称不能包含 / 或 ..'**
  String get remoteNameInvalid;

  /// No description provided for @remoteNameExists.
  ///
  /// In zh, this message translates to:
  /// **'同名文件或文件夹已存在'**
  String get remoteNameExists;

  /// No description provided for @remoteDownloadFailed.
  ///
  /// In zh, this message translates to:
  /// **'下载失败：{code}'**
  String remoteDownloadFailed(String code);

  /// No description provided for @remoteRenameFailed.
  ///
  /// In zh, this message translates to:
  /// **'重命名失败：{code}'**
  String remoteRenameFailed(String code);

  /// No description provided for @remoteDeleteFailed.
  ///
  /// In zh, this message translates to:
  /// **'删除失败：{code}'**
  String remoteDeleteFailed(String code);

  /// No description provided for @remotePasteFailed.
  ///
  /// In zh, this message translates to:
  /// **'粘贴失败：{code}'**
  String remotePasteFailed(String code);

  /// No description provided for @remoteActionUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'当前设备不支持该操作'**
  String get remoteActionUnsupported;

  /// No description provided for @remoteDeleteSelectedTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除选中项'**
  String get remoteDeleteSelectedTitle;

  /// No description provided for @remoteDeleteSelectedBody.
  ///
  /// In zh, this message translates to:
  /// **'将永久删除远端 {count} 项，无法撤销。'**
  String remoteDeleteSelectedBody(int count);

  /// No description provided for @remoteDownloadDirUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'找不到可写入的下载目录'**
  String get remoteDownloadDirUnavailable;

  /// No description provided for @remoteOperationRunning.
  ///
  /// In zh, this message translates to:
  /// **'正在处理…'**
  String get remoteOperationRunning;

  /// No description provided for @taskRunningBadge.
  ///
  /// In zh, this message translates to:
  /// **'运行中 · {percent}%'**
  String taskRunningBadge(int percent);

  /// No description provided for @compressSettings.
  ///
  /// In zh, this message translates to:
  /// **'压缩设置'**
  String get compressSettings;

  /// No description provided for @compressLevelLabel.
  ///
  /// In zh, this message translates to:
  /// **'压缩等级'**
  String get compressLevelLabel;

  /// No description provided for @compressLevelStore.
  ///
  /// In zh, this message translates to:
  /// **'存储'**
  String get compressLevelStore;

  /// No description provided for @compressLevelFast.
  ///
  /// In zh, this message translates to:
  /// **'快速'**
  String get compressLevelFast;

  /// No description provided for @compressLevelNormal.
  ///
  /// In zh, this message translates to:
  /// **'标准'**
  String get compressLevelNormal;

  /// No description provided for @compressLevelMax.
  ///
  /// In zh, this message translates to:
  /// **'详细'**
  String get compressLevelMax;

  /// No description provided for @compressSuffixNormalLabel.
  ///
  /// In zh, this message translates to:
  /// **'普通后缀'**
  String get compressSuffixNormalLabel;

  /// No description provided for @compressSuffixHotLabel.
  ///
  /// In zh, this message translates to:
  /// **'高频后缀'**
  String get compressSuffixHotLabel;

  /// No description provided for @compressSuffixEncLabel.
  ///
  /// In zh, this message translates to:
  /// **'加密后缀'**
  String get compressSuffixEncLabel;

  /// No description provided for @compressSelectContent.
  ///
  /// In zh, this message translates to:
  /// **'选择压缩内容'**
  String get compressSelectContent;

  /// No description provided for @compressSelectAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get compressSelectAll;

  /// No description provided for @compressCollapseAll.
  ///
  /// In zh, this message translates to:
  /// **'折叠'**
  String get compressCollapseAll;

  /// No description provided for @compressRootUnselected.
  ///
  /// In zh, this message translates to:
  /// **'未选中：不备份'**
  String get compressRootUnselected;

  /// No description provided for @compressExcludedHint.
  ///
  /// In zh, this message translates to:
  /// **'匹配排除规则'**
  String get compressExcludedHint;

  /// No description provided for @compressEncryptScope.
  ///
  /// In zh, this message translates to:
  /// **'加密范围'**
  String get compressEncryptScope;

  /// No description provided for @compressEncryptNone.
  ///
  /// In zh, this message translates to:
  /// **'无'**
  String get compressEncryptNone;

  /// No description provided for @compressEncryptNormal.
  ///
  /// In zh, this message translates to:
  /// **'仅非高频'**
  String get compressEncryptNormal;

  /// No description provided for @compressEncryptHighFreq.
  ///
  /// In zh, this message translates to:
  /// **'仅高频'**
  String get compressEncryptHighFreq;

  /// No description provided for @compressEncryptAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get compressEncryptAll;

  /// No description provided for @compressHighFreqTitle.
  ///
  /// In zh, this message translates to:
  /// **'高频变动文件'**
  String get compressHighFreqTitle;

  /// No description provided for @compressHighFreqEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚未标记高频项'**
  String get compressHighFreqEmpty;

  /// No description provided for @compressHighFreqHint.
  ///
  /// In zh, this message translates to:
  /// **'标记的目录或文件会拆到独立 zip，频繁变化时只重建该包'**
  String get compressHighFreqHint;

  /// No description provided for @compressHighFreqToggle.
  ///
  /// In zh, this message translates to:
  /// **'标记为高频'**
  String get compressHighFreqToggle;

  /// No description provided for @compressPasswordTitle.
  ///
  /// In zh, this message translates to:
  /// **'压缩密码'**
  String get compressPasswordTitle;

  /// No description provided for @compressPasswordSet.
  ///
  /// In zh, this message translates to:
  /// **'已设置'**
  String get compressPasswordSet;

  /// No description provided for @compressPasswordSetWithHint.
  ///
  /// In zh, this message translates to:
  /// **'已设置（提示：{hint}）'**
  String compressPasswordSetWithHint(String hint);

  /// No description provided for @compressPasswordMissing.
  ///
  /// In zh, this message translates to:
  /// **'请先设置压缩密码'**
  String get compressPasswordMissing;

  /// No description provided for @compressRootsRequired.
  ///
  /// In zh, this message translates to:
  /// **'请至少选择一个要压缩的文件夹'**
  String get compressRootsRequired;

  /// No description provided for @compressPasswordChange.
  ///
  /// In zh, this message translates to:
  /// **'修改'**
  String get compressPasswordChange;

  /// No description provided for @compressPasswordSetupTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置压缩密码'**
  String get compressPasswordSetupTitle;

  /// No description provided for @compressPasswordField.
  ///
  /// In zh, this message translates to:
  /// **'密码'**
  String get compressPasswordField;

  /// No description provided for @compressPasswordConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认密码'**
  String get compressPasswordConfirm;

  /// No description provided for @compressPasswordHintLabel.
  ///
  /// In zh, this message translates to:
  /// **'提示（可选）'**
  String get compressPasswordHintLabel;

  /// No description provided for @compressPasswordMismatch.
  ///
  /// In zh, this message translates to:
  /// **'两次输入的密码不一致'**
  String get compressPasswordMismatch;

  /// No description provided for @compressPasswordTooShort.
  ///
  /// In zh, this message translates to:
  /// **'密码至少 6 位'**
  String get compressPasswordTooShort;

  /// No description provided for @compressPasswordWrong.
  ///
  /// In zh, this message translates to:
  /// **'密码错误'**
  String get compressPasswordWrong;

  /// No description provided for @compressPasswordLocked.
  ///
  /// In zh, this message translates to:
  /// **'错误次数过多，请 {seconds} 秒后重试'**
  String compressPasswordLocked(int seconds);

  /// No description provided for @compressPasswordPromptTitle.
  ///
  /// In zh, this message translates to:
  /// **'输入压缩密码'**
  String get compressPasswordPromptTitle;

  /// No description provided for @compressPasswordPromptBody.
  ///
  /// In zh, this message translates to:
  /// **'该任务的压缩包已加密，请输入密码'**
  String get compressPasswordPromptBody;

  /// No description provided for @compressSelectedRoots.
  ///
  /// In zh, this message translates to:
  /// **'已选 {count} 个根'**
  String compressSelectedRoots(int count);

  /// No description provided for @compressNoRoots.
  ///
  /// In zh, this message translates to:
  /// **'本地路径下没有可压缩的子文件夹'**
  String get compressNoRoots;

  /// No description provided for @compressDirectStore.
  ///
  /// In zh, this message translates to:
  /// **'已压缩类型直存'**
  String get compressDirectStore;

  /// No description provided for @compressTaskExcludes.
  ///
  /// In zh, this message translates to:
  /// **'任务级排除'**
  String get compressTaskExcludes;

  /// No description provided for @backupTargetTitle.
  ///
  /// In zh, this message translates to:
  /// **'备份目标'**
  String get backupTargetTitle;

  /// No description provided for @backupTargetRemote.
  ///
  /// In zh, this message translates to:
  /// **'设备'**
  String get backupTargetRemote;

  /// No description provided for @backupTargetPath.
  ///
  /// In zh, this message translates to:
  /// **'目录'**
  String get backupTargetPath;

  /// No description provided for @backupTargetKeep.
  ///
  /// In zh, this message translates to:
  /// **'保留份数'**
  String get backupTargetKeep;

  /// No description provided for @backupTargetSave.
  ///
  /// In zh, this message translates to:
  /// **'保存目标'**
  String get backupTargetSave;

  /// No description provided for @backupTargetMissing.
  ///
  /// In zh, this message translates to:
  /// **'请先选择备份设备'**
  String get backupTargetMissing;

  /// No description provided for @backupNow.
  ///
  /// In zh, this message translates to:
  /// **'立即备份'**
  String get backupNow;

  /// No description provided for @backupRestoreFromRemote.
  ///
  /// In zh, this message translates to:
  /// **'从 WebDAV 还原'**
  String get backupRestoreFromRemote;

  /// No description provided for @backupExportLocal.
  ///
  /// In zh, this message translates to:
  /// **'一键导出'**
  String get backupExportLocal;

  /// No description provided for @backupImportLocal.
  ///
  /// In zh, this message translates to:
  /// **'一键导入'**
  String get backupImportLocal;

  /// No description provided for @backupAutoTitle.
  ///
  /// In zh, this message translates to:
  /// **'自动备份'**
  String get backupAutoTitle;

  /// No description provided for @backupAutoHint.
  ///
  /// In zh, this message translates to:
  /// **'配置变更后 30 秒自动备份，内容未变则跳过'**
  String get backupAutoHint;

  /// No description provided for @backupHistoryTitle.
  ///
  /// In zh, this message translates to:
  /// **'WebDAV 历史版本'**
  String get backupHistoryTitle;

  /// No description provided for @backupLocalTitle.
  ///
  /// In zh, this message translates to:
  /// **'本地导出'**
  String get backupLocalTitle;

  /// No description provided for @backupEmpty.
  ///
  /// In zh, this message translates to:
  /// **'还没有备份'**
  String get backupEmpty;

  /// No description provided for @backupRemoteListTitle.
  ///
  /// In zh, this message translates to:
  /// **'远端备份文件'**
  String get backupRemoteListTitle;

  /// No description provided for @backupDone.
  ///
  /// In zh, this message translates to:
  /// **'备份完成'**
  String get backupDone;

  /// No description provided for @backupRestoreDone.
  ///
  /// In zh, this message translates to:
  /// **'还原完成'**
  String get backupRestoreDone;

  /// No description provided for @backupExportDone.
  ///
  /// In zh, this message translates to:
  /// **'已导出到本地目录'**
  String get backupExportDone;

  /// No description provided for @backupFailed.
  ///
  /// In zh, this message translates to:
  /// **'备份操作失败'**
  String get backupFailed;

  /// No description provided for @backupDeleteTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除这份备份？'**
  String get backupDeleteTitle;

  /// No description provided for @backupEntryAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动'**
  String get backupEntryAuto;

  /// No description provided for @restoreConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'从该备份还原？'**
  String get restoreConfirmTitle;

  /// No description provided for @restoreConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'当前任务、远端与排除规则会被替换，且无法撤销。'**
  String get restoreConfirmBody;

  /// No description provided for @backupRestoredSummary.
  ///
  /// In zh, this message translates to:
  /// **'任务 {tasks} · 设备 {remotes} · 规则 {rules}'**
  String backupRestoredSummary(int tasks, int remotes, int rules);

  /// No description provided for @backupMissingCredentials.
  ///
  /// In zh, this message translates to:
  /// **'{count} 个设备需要重新输入口令'**
  String backupMissingCredentials(int count);

  /// No description provided for @backupSourcePlatform.
  ///
  /// In zh, this message translates to:
  /// **'来自 {platform}'**
  String backupSourcePlatform(String platform);

  /// No description provided for @settingsTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置'**
  String get settingsTitle;

  /// No description provided for @settingsDataTitle.
  ///
  /// In zh, this message translates to:
  /// **'数据'**
  String get settingsDataTitle;

  /// No description provided for @aboutVersion.
  ///
  /// In zh, this message translates to:
  /// **'版本'**
  String get aboutVersion;

  /// No description provided for @openSourceLicenses.
  ///
  /// In zh, this message translates to:
  /// **'开源许可'**
  String get openSourceLicenses;

  /// No description provided for @compressPasswordPlainHint.
  ///
  /// In zh, this message translates to:
  /// **'仅保存密码的 sha-256，明文不会落盘'**
  String get compressPasswordPlainHint;

  /// No description provided for @compressPasswordHashHint.
  ///
  /// In zh, this message translates to:
  /// **'当前显示的是密码的 sha-256，可直接修改这串摘要'**
  String get compressPasswordHashHint;

  /// No description provided for @compressPasswordInvalidHash.
  ///
  /// In zh, this message translates to:
  /// **'sha-256 需要 64 位十六进制字符'**
  String get compressPasswordInvalidHash;

  /// No description provided for @ruleAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增规则'**
  String get ruleAdd;

  /// No description provided for @ruleListEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无规则，点右上角 + 新增'**
  String get ruleListEmpty;

  /// No description provided for @manifestRetryTitle.
  ///
  /// In zh, this message translates to:
  /// **'文件已传输完成，校验清单未写入'**
  String get manifestRetryTitle;

  /// No description provided for @manifestRetryBody.
  ///
  /// In zh, this message translates to:
  /// **'所有文件都已成功备份，只有用于下次增量比对的校验清单写入失败。重试只会补写清单，不会重新传输文件。'**
  String get manifestRetryBody;

  /// No description provided for @manifestRetryLater.
  ///
  /// In zh, this message translates to:
  /// **'稍后处理'**
  String get manifestRetryLater;

  /// No description provided for @manifestRetryAction.
  ///
  /// In zh, this message translates to:
  /// **'重试写入'**
  String get manifestRetryAction;

  /// No description provided for @manifestRetryOk.
  ///
  /// In zh, this message translates to:
  /// **'校验清单已补写完成'**
  String get manifestRetryOk;

  /// No description provided for @manifestRetryFailed.
  ///
  /// In zh, this message translates to:
  /// **'校验清单仍然写入失败，请稍后重试'**
  String get manifestRetryFailed;

  /// No description provided for @navCompress.
  ///
  /// In zh, this message translates to:
  /// **'压缩'**
  String get navCompress;

  /// No description provided for @checksumSha1.
  ///
  /// In zh, this message translates to:
  /// **'SHA-1'**
  String get checksumSha1;

  /// No description provided for @compressTasksEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'还没有压缩任务'**
  String get compressTasksEmptyTitle;

  /// No description provided for @compressTasksEmptyBody.
  ///
  /// In zh, this message translates to:
  /// **'每个一级子文件夹压成一个 zip，改动过的文件夹重新压缩。'**
  String get compressTasksEmptyBody;

  /// No description provided for @newCompressTask.
  ///
  /// In zh, this message translates to:
  /// **'新建压缩任务'**
  String get newCompressTask;

  /// No description provided for @editCompressTask.
  ///
  /// In zh, this message translates to:
  /// **'编辑压缩任务'**
  String get editCompressTask;

  /// No description provided for @deleteCompressTaskTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除压缩任务'**
  String get deleteCompressTaskTitle;

  /// No description provided for @deleteCompressTaskBody.
  ///
  /// In zh, this message translates to:
  /// **'只删除任务与快照，压缩包和源文件都不会动。'**
  String get deleteCompressTaskBody;

  /// No description provided for @compressSourceFolderLabel.
  ///
  /// In zh, this message translates to:
  /// **'需要压缩的文件夹'**
  String get compressSourceFolderLabel;

  /// No description provided for @compressArchiveFolderLabel.
  ///
  /// In zh, this message translates to:
  /// **'压缩包保存的文件夹'**
  String get compressArchiveFolderLabel;

  /// No description provided for @compressHotTag.
  ///
  /// In zh, this message translates to:
  /// **'高频'**
  String get compressHotTag;

  /// No description provided for @compressExcludedTag.
  ///
  /// In zh, this message translates to:
  /// **'排除'**
  String get compressExcludedTag;

  /// No description provided for @compressExcludeFolderTask.
  ///
  /// In zh, this message translates to:
  /// **'排除此文件夹（任务级）'**
  String get compressExcludeFolderTask;

  /// No description provided for @compressExcludeFolderGlobal.
  ///
  /// In zh, this message translates to:
  /// **'排除此文件夹（全局）'**
  String get compressExcludeFolderGlobal;

  /// No description provided for @compressExcludeFileTask.
  ///
  /// In zh, this message translates to:
  /// **'排除此文件（任务级）'**
  String get compressExcludeFileTask;

  /// No description provided for @compressExcludeFileGlobal.
  ///
  /// In zh, this message translates to:
  /// **'排除此文件（全局）'**
  String get compressExcludeFileGlobal;

  /// No description provided for @compressScopeNone.
  ///
  /// In zh, this message translates to:
  /// **'不加密'**
  String get compressScopeNone;

  /// No description provided for @compressScopeHighFreq.
  ///
  /// In zh, this message translates to:
  /// **'高频加密'**
  String get compressScopeHighFreq;

  /// No description provided for @compressScopeNormal.
  ///
  /// In zh, this message translates to:
  /// **'非高频加密'**
  String get compressScopeNormal;

  /// No description provided for @compressScopeAll.
  ///
  /// In zh, this message translates to:
  /// **'加密'**
  String get compressScopeAll;

  /// No description provided for @compressSelectContentHint.
  ///
  /// In zh, this message translates to:
  /// **'所有文件默认参与压缩，只想排除个别内容时用下方规则。'**
  String get compressSelectContentHint;

  /// No description provided for @compressOnlySelectedTitle.
  ///
  /// In zh, this message translates to:
  /// **'仅压缩选中的文件夹'**
  String get compressOnlySelectedTitle;

  /// No description provided for @compressOnlySelectedHint.
  ///
  /// In zh, this message translates to:
  /// **'开启后只处理勾选的一级文件夹和根目录文件，之后新增的一级内容不再自动纳入'**
  String get compressOnlySelectedHint;

  /// No description provided for @compressOnlySelectedListHint.
  ///
  /// In zh, this message translates to:
  /// **'在树的一级行上勾选要压缩的文件夹、要复制的文件；没勾选的一律跳过，排除规则仍然生效。'**
  String get compressOnlySelectedListHint;

  /// No description provided for @compressSelectionRequired.
  ///
  /// In zh, this message translates to:
  /// **'请至少勾选一个要压缩的文件夹或文件'**
  String get compressSelectionRequired;

  /// No description provided for @compressSelectionExcluded.
  ///
  /// In zh, this message translates to:
  /// **'勾选的内容都被排除规则过滤了，没有可处理的内容'**
  String get compressSelectionExcluded;

  /// No description provided for @compressTaskNoRootsTitle.
  ///
  /// In zh, this message translates to:
  /// **'没有可压缩的内容'**
  String get compressTaskNoRootsTitle;

  /// No description provided for @compressTaskNoRootsBody.
  ///
  /// In zh, this message translates to:
  /// **'源文件夹下没有一级子文件夹，先把要压缩的文件夹放进去。'**
  String get compressTaskNoRootsBody;

  /// No description provided for @compressChooseSourceFirst.
  ///
  /// In zh, this message translates to:
  /// **'请先选择需要压缩的文件夹'**
  String get compressChooseSourceFirst;

  /// No description provided for @compressDetailOpenSource.
  ///
  /// In zh, this message translates to:
  /// **'打开源文件夹'**
  String get compressDetailOpenSource;

  /// No description provided for @compressDetailOpenArchive.
  ///
  /// In zh, this message translates to:
  /// **'打开压缩文件夹'**
  String get compressDetailOpenArchive;

  /// No description provided for @compressDetailRedetect.
  ///
  /// In zh, this message translates to:
  /// **'重新检测'**
  String get compressDetailRedetect;

  /// No description provided for @compressDetailRun.
  ///
  /// In zh, this message translates to:
  /// **'执行'**
  String get compressDetailRun;

  /// No description provided for @compressColumnIndex.
  ///
  /// In zh, this message translates to:
  /// **'序号'**
  String get compressColumnIndex;

  /// No description provided for @compressColumnRoot.
  ///
  /// In zh, this message translates to:
  /// **'文件夹 / 文件'**
  String get compressColumnRoot;

  /// No description provided for @compressColumnArchive.
  ///
  /// In zh, this message translates to:
  /// **'输出'**
  String get compressColumnArchive;

  /// No description provided for @compressColumnStatus.
  ///
  /// In zh, this message translates to:
  /// **'状态'**
  String get compressColumnStatus;

  /// No description provided for @compressColumnAction.
  ///
  /// In zh, this message translates to:
  /// **'操作'**
  String get compressColumnAction;

  /// No description provided for @compressStatusAdded.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get compressStatusAdded;

  /// No description provided for @compressStatusModified.
  ///
  /// In zh, this message translates to:
  /// **'已变更'**
  String get compressStatusModified;

  /// No description provided for @compressStatusArchiveMissing.
  ///
  /// In zh, this message translates to:
  /// **'压缩包被删'**
  String get compressStatusArchiveMissing;

  /// No description provided for @compressStatusFolderDeleted.
  ///
  /// In zh, this message translates to:
  /// **'文件夹删除'**
  String get compressStatusFolderDeleted;

  /// No description provided for @compressStatusCopyMissing.
  ///
  /// In zh, this message translates to:
  /// **'副本被删'**
  String get compressStatusCopyMissing;

  /// No description provided for @compressStatusFileDeleted.
  ///
  /// In zh, this message translates to:
  /// **'文件删除'**
  String get compressStatusFileDeleted;

  /// No description provided for @compressStatusUnchanged.
  ///
  /// In zh, this message translates to:
  /// **'无变化'**
  String get compressStatusUnchanged;

  /// No description provided for @compressActionCompress.
  ///
  /// In zh, this message translates to:
  /// **'压缩'**
  String get compressActionCompress;

  /// No description provided for @compressActionRecompress.
  ///
  /// In zh, this message translates to:
  /// **'重新压缩'**
  String get compressActionRecompress;

  /// No description provided for @compressActionDeleteArchive.
  ///
  /// In zh, this message translates to:
  /// **'删除压缩包'**
  String get compressActionDeleteArchive;

  /// No description provided for @compressActionCopy.
  ///
  /// In zh, this message translates to:
  /// **'复制'**
  String get compressActionCopy;

  /// No description provided for @compressActionDeleteCopy.
  ///
  /// In zh, this message translates to:
  /// **'删除副本'**
  String get compressActionDeleteCopy;

  /// No description provided for @compressDetailChangedFiles.
  ///
  /// In zh, this message translates to:
  /// **'变动文件 {count} 个'**
  String compressDetailChangedFiles(int count);

  /// No description provided for @compressDetailNoChanges.
  ///
  /// In zh, this message translates to:
  /// **'没有需要处理的变动'**
  String get compressDetailNoChanges;

  /// No description provided for @compressDetailRunning.
  ///
  /// In zh, this message translates to:
  /// **'正在压缩…'**
  String get compressDetailRunning;

  /// No description provided for @compressDetailRowScanning.
  ///
  /// In zh, this message translates to:
  /// **'扫描中…'**
  String get compressDetailRowScanning;

  /// No description provided for @compressDetailRowPending.
  ///
  /// In zh, this message translates to:
  /// **'待扫描'**
  String get compressDetailRowPending;

  /// No description provided for @compressDetailDone.
  ///
  /// In zh, this message translates to:
  /// **'完成：压缩 {written} 个，删除 {deleted} 个'**
  String compressDetailDone(int written, int deleted);

  /// No description provided for @compressDetailFailed.
  ///
  /// In zh, this message translates to:
  /// **'{count} 项处理失败'**
  String compressDetailFailed(int count);

  /// No description provided for @compressDetailSummary.
  ///
  /// In zh, this message translates to:
  /// **'待压缩 {compress} · 待删除 {remove}'**
  String compressDetailSummary(int compress, int remove);

  /// No description provided for @compressDetailEmptyTitle.
  ///
  /// In zh, this message translates to:
  /// **'这个任务还没有可压缩的文件夹'**
  String get compressDetailEmptyTitle;

  /// No description provided for @compressDetailEmptyBody.
  ///
  /// In zh, this message translates to:
  /// **'点右上角「编辑」，选择要压缩的文件夹。'**
  String get compressDetailEmptyBody;

  /// No description provided for @compressDetailFirstRun.
  ///
  /// In zh, this message translates to:
  /// **'首次压缩：还没有历史快照，全部重新压缩。'**
  String get compressDetailFirstRun;

  /// No description provided for @compressDetailArchiveMissingHint.
  ///
  /// In zh, this message translates to:
  /// **'压缩包不在保存文件夹里'**
  String get compressDetailArchiveMissingHint;

  /// No description provided for @compressFailFile.
  ///
  /// In zh, this message translates to:
  /// **'文件：{path}'**
  String compressFailFile(String path);

  /// No description provided for @compressFailReason.
  ///
  /// In zh, this message translates to:
  /// **'原因：{reason}'**
  String compressFailReason(String reason);

  /// No description provided for @compressFailReasonUnknown.
  ///
  /// In zh, this message translates to:
  /// **'未知原因'**
  String get compressFailReasonUnknown;

  /// No description provided for @compressFailMore.
  ///
  /// In zh, this message translates to:
  /// **'还有 {count} 项未列出'**
  String compressFailMore(int count);

  /// No description provided for @compressRunCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消'**
  String get compressRunCancelled;

  /// No description provided for @compressOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'打不开这个文件夹'**
  String get compressOpenFailed;

  /// No description provided for @remoteNewFolder.
  ///
  /// In zh, this message translates to:
  /// **'新建文件夹'**
  String get remoteNewFolder;

  /// No description provided for @remoteNewFolderTitle.
  ///
  /// In zh, this message translates to:
  /// **'新建文件夹'**
  String get remoteNewFolderTitle;

  /// No description provided for @remoteNewFolderLabel.
  ///
  /// In zh, this message translates to:
  /// **'文件夹名称'**
  String get remoteNewFolderLabel;

  /// No description provided for @remoteNewFolderEmpty.
  ///
  /// In zh, this message translates to:
  /// **'请填写文件夹名称'**
  String get remoteNewFolderEmpty;

  /// No description provided for @remoteNewFolderInvalid.
  ///
  /// In zh, this message translates to:
  /// **'名称不能包含 / 或 \\'**
  String get remoteNewFolderInvalid;

  /// No description provided for @remoteNewFolderFailed.
  ///
  /// In zh, this message translates to:
  /// **'新建文件夹失败'**
  String get remoteNewFolderFailed;

  /// No description provided for @compressDetailSyncCount.
  ///
  /// In zh, this message translates to:
  /// **'待同步 {count}'**
  String compressDetailSyncCount(int count);

  /// No description provided for @compressOutputOverlaps.
  ///
  /// In zh, this message translates to:
  /// **'压缩包保存的文件夹不能与源文件夹重叠'**
  String get compressOutputOverlaps;

  /// No description provided for @newSyncTask.
  ///
  /// In zh, this message translates to:
  /// **'新建同步任务'**
  String get newSyncTask;

  /// No description provided for @editSyncTask.
  ///
  /// In zh, this message translates to:
  /// **'编辑同步任务'**
  String get editSyncTask;

  /// No description provided for @checksumSizeHint.
  ///
  /// In zh, this message translates to:
  /// **'只比较文件大小与修改时间，不读取文件内容；内容变了但大小和时间都没变时检测不到。'**
  String get checksumSizeHint;

  /// No description provided for @compressArchiveNone.
  ///
  /// In zh, this message translates to:
  /// **'无'**
  String get compressArchiveNone;

  /// No description provided for @compressDetailCompared.
  ///
  /// In zh, this message translates to:
  /// **'已完成 {name}'**
  String compressDetailCompared(String name);

  /// No description provided for @compressDetailComparing.
  ///
  /// In zh, this message translates to:
  /// **'正在与快照对比 {done}/{total}'**
  String compressDetailComparing(int done, int total);

  /// No description provided for @compressHotSuffixLabel.
  ///
  /// In zh, this message translates to:
  /// **'高频文件压缩包后缀'**
  String get compressHotSuffixLabel;

  /// No description provided for @compressHotSuffixHint.
  ///
  /// In zh, this message translates to:
  /// **'默认 {suffix}'**
  String compressHotSuffixHint(String suffix);

  /// No description provided for @compressEncryptedSuffixLabel.
  ///
  /// In zh, this message translates to:
  /// **'加密压缩包后缀'**
  String get compressEncryptedSuffixLabel;

  /// No description provided for @compressEncryptedSuffixHint.
  ///
  /// In zh, this message translates to:
  /// **'填了密码提示就用「_【提示内容】」，否则用「{plain}」'**
  String compressEncryptedSuffixHint(String plain);

  /// No description provided for @lanSectionTitle.
  ///
  /// In zh, this message translates to:
  /// **'局域网'**
  String get lanSectionTitle;

  /// No description provided for @lanEnableTitle.
  ///
  /// In zh, this message translates to:
  /// **'允许局域网设备连接'**
  String get lanEnableTitle;

  /// No description provided for @lanEnableHint.
  ///
  /// In zh, this message translates to:
  /// **'关闭后不广播、不接受连接；任务执行时会提示找不到设备'**
  String get lanEnableHint;

  /// No description provided for @lanNameTitle.
  ///
  /// In zh, this message translates to:
  /// **'本机名称'**
  String get lanNameTitle;

  /// No description provided for @lanNameHint.
  ///
  /// In zh, this message translates to:
  /// **'其他设备在局域网中看到的名字'**
  String get lanNameHint;

  /// No description provided for @lanNameEditTitle.
  ///
  /// In zh, this message translates to:
  /// **'修改本机名称'**
  String get lanNameEditTitle;

  /// No description provided for @lanNameLabel.
  ///
  /// In zh, this message translates to:
  /// **'本机名称'**
  String get lanNameLabel;

  /// No description provided for @lanNameInvalid.
  ///
  /// In zh, this message translates to:
  /// **'名称不能为空，且不超过 40 个字符'**
  String get lanNameInvalid;

  /// No description provided for @lanNameResetHint.
  ///
  /// In zh, this message translates to:
  /// **'留空保存将恢复默认名称'**
  String get lanNameResetHint;

  /// No description provided for @lanPairingCodeTitle.
  ///
  /// In zh, this message translates to:
  /// **'配对码'**
  String get lanPairingCodeTitle;

  /// No description provided for @lanPairingCodeHint.
  ///
  /// In zh, this message translates to:
  /// **'对方连接本机时需要输入 8 位字母或数字'**
  String get lanPairingCodeHint;

  /// No description provided for @lanPairingCodeSecurityHint.
  ///
  /// In zh, this message translates to:
  /// **'知道配对码的设备可在共享目录内读取、写入和删除文件'**
  String get lanPairingCodeSecurityHint;

  /// No description provided for @lanShowPairingCode.
  ///
  /// In zh, this message translates to:
  /// **'显示配对码'**
  String get lanShowPairingCode;

  /// No description provided for @lanHidePairingCode.
  ///
  /// In zh, this message translates to:
  /// **'隐藏配对码'**
  String get lanHidePairingCode;

  /// No description provided for @lanCopyPairingCode.
  ///
  /// In zh, this message translates to:
  /// **'复制配对码'**
  String get lanCopyPairingCode;

  /// No description provided for @lanPairingCodeCopied.
  ///
  /// In zh, this message translates to:
  /// **'配对码已复制'**
  String get lanPairingCodeCopied;

  /// No description provided for @lanRegeneratePairingCode.
  ///
  /// In zh, this message translates to:
  /// **'重新生成配对码'**
  String get lanRegeneratePairingCode;

  /// No description provided for @lanRegenerateConfirm.
  ///
  /// In zh, this message translates to:
  /// **'重新生成后，所有使用旧配对码的任务都需要到任务编辑里更新配对码。确定继续？'**
  String get lanRegenerateConfirm;

  /// No description provided for @lanPairingCodeEditTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置配对码'**
  String get lanPairingCodeEditTitle;

  /// No description provided for @lanPairingCodeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'配对码不能为空，且不超过 64 个字符'**
  String get lanPairingCodeInvalid;

  /// No description provided for @lanPairingCodeWeak.
  ///
  /// In zh, this message translates to:
  /// **'配对码较弱，建议使用随机生成'**
  String get lanPairingCodeWeak;

  /// No description provided for @lanPairingCodeCustomHint.
  ///
  /// In zh, this message translates to:
  /// **'8 位字母或数字，不区分大小写'**
  String get lanPairingCodeCustomHint;

  /// No description provided for @lanReceiveRootTitle.
  ///
  /// In zh, this message translates to:
  /// **'对外开放的接收目录'**
  String get lanReceiveRootTitle;

  /// No description provided for @lanReceiveRootHint.
  ///
  /// In zh, this message translates to:
  /// **'对方只能浏览和写入这个文件夹内的内容'**
  String get lanReceiveRootHint;

  /// No description provided for @lanReceiveRootPickTitle.
  ///
  /// In zh, this message translates to:
  /// **'选择对外开放的接收目录'**
  String get lanReceiveRootPickTitle;

  /// No description provided for @lanReceiveRootEmpty.
  ///
  /// In zh, this message translates to:
  /// **'接收目录不能为空'**
  String get lanReceiveRootEmpty;

  /// No description provided for @lanStatusTitle.
  ///
  /// In zh, this message translates to:
  /// **'本机状态'**
  String get lanStatusTitle;

  /// No description provided for @lanStatusListening.
  ///
  /// In zh, this message translates to:
  /// **'正在接收 · 端口 {port} · 指纹 {fingerprint}'**
  String lanStatusListening(int port, String fingerprint);

  /// No description provided for @lanStatusStopped.
  ///
  /// In zh, this message translates to:
  /// **'未开启接收'**
  String get lanStatusStopped;

  /// No description provided for @lanStatusError.
  ///
  /// In zh, this message translates to:
  /// **'启动失败：{error}'**
  String lanStatusError(String error);

  /// No description provided for @deviceGroupLanOnline.
  ///
  /// In zh, this message translates to:
  /// **'局域网设备（在线）'**
  String get deviceGroupLanOnline;

  /// No description provided for @deviceGroupLanSaved.
  ///
  /// In zh, this message translates to:
  /// **'局域网设备（已保存）'**
  String get deviceGroupLanSaved;

  /// No description provided for @lanDeviceOffline.
  ///
  /// In zh, this message translates to:
  /// **'离线'**
  String get lanDeviceOffline;

  /// No description provided for @lanPairingCodeLabel.
  ///
  /// In zh, this message translates to:
  /// **'接收端配对码'**
  String get lanPairingCodeLabel;

  /// No description provided for @lanPairingCodeRequired.
  ///
  /// In zh, this message translates to:
  /// **'请输入接收端配对码'**
  String get lanPairingCodeRequired;

  /// No description provided for @lanPairingCodeHelper.
  ///
  /// In zh, this message translates to:
  /// **'在接收端「设置 → 局域网」中查看'**
  String get lanPairingCodeHelper;

  /// No description provided for @lanTargetPathHelper.
  ///
  /// In zh, this message translates to:
  /// **'点击获取局域网设备的文件夹列表并选择'**
  String get lanTargetPathHelper;

  /// No description provided for @lanDeviceNotFound.
  ///
  /// In zh, this message translates to:
  /// **'未找到局域网设备“{name}”。请确认两台设备连接同一网络，并在接收端打开本应用（设置 → 局域网 → 允许局域网设备连接）。'**
  String lanDeviceNotFound(String name);

  /// No description provided for @lanDeviceIdentityChanged.
  ///
  /// In zh, this message translates to:
  /// **'发现同名设备“{name}”，但设备身份已变化（可能重装或更换设备）。请到「远端设备配置」中重新添加该设备。'**
  String lanDeviceIdentityChanged(String name);

  /// No description provided for @lanPairingFailed.
  ///
  /// In zh, this message translates to:
  /// **'接收端配对码不正确，或接收端已重新生成配对码。请到「远端设备配置」中更新该设备的接收码。'**
  String get lanPairingFailed;

  /// No description provided for @lanPairingLocked.
  ///
  /// In zh, this message translates to:
  /// **'配对尝试次数过多，请 {seconds} 秒后再试。'**
  String lanPairingLocked(int seconds);

  /// No description provided for @lanTlsMismatch.
  ///
  /// In zh, this message translates to:
  /// **'设备证书与记录不一致，已停止连接。若确认对方重装了应用，请重新选择设备。'**
  String get lanTlsMismatch;

  /// No description provided for @lanProtocolUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'接收端版本与本机不兼容，请将两台设备都更新到最新版本。'**
  String get lanProtocolUnsupported;

  /// No description provided for @lanTargetBusy.
  ///
  /// In zh, this message translates to:
  /// **'接收端文件夹正在被其它任务写入，请稍后重试。'**
  String get lanTargetBusy;

  /// No description provided for @lanDiskFull.
  ///
  /// In zh, this message translates to:
  /// **'接收端存储空间不足，文件未写入。'**
  String get lanDiskFull;

  /// No description provided for @lanVerifyFailed.
  ///
  /// In zh, this message translates to:
  /// **'文件 MD5 校验未通过，未写入同步快照。'**
  String get lanVerifyFailed;

  /// No description provided for @lanPathNotFound.
  ///
  /// In zh, this message translates to:
  /// **'目标文件夹不存在或路径不合法，请重新选择。'**
  String get lanPathNotFound;

  /// No description provided for @remoteFolderLoading.
  ///
  /// In zh, this message translates to:
  /// **'正在读取远端路径'**
  String get remoteFolderLoading;

  /// No description provided for @remoteKindLabel.
  ///
  /// In zh, this message translates to:
  /// **'设备类型'**
  String get remoteKindLabel;

  /// No description provided for @remoteKindWebdav.
  ///
  /// In zh, this message translates to:
  /// **'WebDAV'**
  String get remoteKindWebdav;

  /// No description provided for @remoteKindLan.
  ///
  /// In zh, this message translates to:
  /// **'局域网设备'**
  String get remoteKindLan;

  /// No description provided for @lanSelectDeviceLabel.
  ///
  /// In zh, this message translates to:
  /// **'局域网设备'**
  String get lanSelectDeviceLabel;

  /// No description provided for @lanDeviceRequired.
  ///
  /// In zh, this message translates to:
  /// **'请选择局域网设备'**
  String get lanDeviceRequired;

  /// No description provided for @lanDeviceEmpty.
  ///
  /// In zh, this message translates to:
  /// **'未发现局域网设备，请确认接收端已打开本应用并与本机在同一网络'**
  String get lanDeviceEmpty;

  /// No description provided for @remoteLanUnadded.
  ///
  /// In zh, this message translates to:
  /// **'未添加'**
  String get remoteLanUnadded;

  /// No description provided for @remoteSelectDevice.
  ///
  /// In zh, this message translates to:
  /// **'选择远端设备'**
  String get remoteSelectDevice;

  /// No description provided for @remoteSelectDeviceTitle.
  ///
  /// In zh, this message translates to:
  /// **'选择远端设备'**
  String get remoteSelectDeviceTitle;

  /// No description provided for @remoteSelectDeviceHint.
  ///
  /// In zh, this message translates to:
  /// **'从顶部下拉选择已保存的远端设备；选择未添加的局域网设备会先打开添加设备页面。'**
  String get remoteSelectDeviceHint;

  /// No description provided for @remoteLanSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'局域网设备 · {alias}'**
  String remoteLanSubtitle(String alias);

  /// No description provided for @lanDeviceNotConfigured.
  ///
  /// In zh, this message translates to:
  /// **'请先添加并保存该局域网设备，并配置接收端配对码'**
  String get lanDeviceNotConfigured;

  /// No description provided for @remoteReorderTooltip.
  ///
  /// In zh, this message translates to:
  /// **'拖动调整顺序'**
  String get remoteReorderTooltip;

  /// No description provided for @remotePaneLocalDevice.
  ///
  /// In zh, this message translates to:
  /// **'本地设备'**
  String get remotePaneLocalDevice;

  /// No description provided for @remotePaneSyncToLocal.
  ///
  /// In zh, this message translates to:
  /// **'同步到本地'**
  String get remotePaneSyncToLocal;

  /// No description provided for @remotePaneSyncToRemote.
  ///
  /// In zh, this message translates to:
  /// **'同步到远端'**
  String get remotePaneSyncToRemote;

  /// No description provided for @remotePaneSyncConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认同步'**
  String get remotePaneSyncConfirmTitle;

  /// No description provided for @remotePaneSyncConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'源：{source}\n目标：{target}\n\n目标端多余的文件将被删除，是否继续？'**
  String remotePaneSyncConfirmBody(String source, String target);

  /// No description provided for @remotePaneSyncBusy.
  ///
  /// In zh, this message translates to:
  /// **'有任务正在执行或排队，请稍后再同步'**
  String get remotePaneSyncBusy;

  /// No description provided for @remotePaneSyncTaskName.
  ///
  /// In zh, this message translates to:
  /// **'同步 {source} → {target}'**
  String remotePaneSyncTaskName(String source, String target);

  /// No description provided for @remoteLocalDeleteBody.
  ///
  /// In zh, this message translates to:
  /// **'将永久删除本地 {count} 项，无法撤销。'**
  String remoteLocalDeleteBody(int count);

  /// No description provided for @remoteLocalPickFolder.
  ///
  /// In zh, this message translates to:
  /// **'选择本地文件夹'**
  String get remoteLocalPickFolder;

  /// No description provided for @remoteLocalUp.
  ///
  /// In zh, this message translates to:
  /// **'上一级'**
  String get remoteLocalUp;

  /// No description provided for @remoteLocalLoading.
  ///
  /// In zh, this message translates to:
  /// **'正在读取本地目录'**
  String get remoteLocalLoading;

  /// No description provided for @remoteColumnName.
  ///
  /// In zh, this message translates to:
  /// **'文件名称'**
  String get remoteColumnName;

  /// No description provided for @remoteColumnSize.
  ///
  /// In zh, this message translates to:
  /// **'大小'**
  String get remoteColumnSize;

  /// No description provided for @remoteFolderFileSummary.
  ///
  /// In zh, this message translates to:
  /// **'{folders} 个文件夹，{files} 个文件'**
  String remoteFolderFileSummary(int folders, int files);

  /// No description provided for @remoteDragOutHint.
  ///
  /// In zh, this message translates to:
  /// **'拖到资源管理器导出'**
  String get remoteDragOutHint;

  /// No description provided for @remotePreparingDrag.
  ///
  /// In zh, this message translates to:
  /// **'正在准备导出：{name}'**
  String remotePreparingDrag(String name);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
