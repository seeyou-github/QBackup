// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Sync';

  @override
  String get navTasks => '同步';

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
  String get remoteEmptyBody => '在「我的 → 远端设备配置」中添加一个设备。';

  @override
  String get themeTitle => '主题';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeLight => '浅色';

  @override
  String get themeDark => '深色';

  @override
  String get themeModeTitle => '主题模式';

  @override
  String get hideCompressTitle => '隐藏压缩页面';

  @override
  String get hideCompressHint => '开启后不显示「压缩」分类与其页面；已有的压缩任务与产物不受影响';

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
  String get webdavConfig => '远端设备配置';

  @override
  String get backupRestore => '备份还原';

  @override
  String get exportLogs => '导出日志';

  @override
  String get logSwitchTitle => '启用日志';

  @override
  String logSwitchOn(String path) {
    return '已开启，写入 $path';
  }

  @override
  String get logSwitchOff => '已关闭：不输出日志、不写文件';

  @override
  String get logSectionTitle => '日志';

  @override
  String get transferSectionTitle => '传输';

  @override
  String get syncSectionTitle => '同步';

  @override
  String get syncKeepDeletedTitle => '同步不删除文件';

  @override
  String get syncKeepDeletedHint =>
      '开启后将文件移动到 .Delete 目录，手动删除（局域网同步任务始终直接删除，不受此开关影响）';

  @override
  String get transferSettingsHint => '对所有任务生效';

  @override
  String get uploadConcurrencyTitle => '上传并发';

  @override
  String get uploadConcurrencyHint => '同时上传的文件数';

  @override
  String get downloadConcurrencyTitle => '下载并发';

  @override
  String get downloadConcurrencyHint => '同时下载的文件数';

  @override
  String get segmentSizeTitle => '分段大小';

  @override
  String get segmentSizeHint => '单个文件按此大小切段下载';

  @override
  String get segmentSizeOff => '不分段';

  @override
  String get segmentConcurrencyTitle => '分段并发';

  @override
  String get segmentConcurrencyHint => '单个文件同时下载的段数';

  @override
  String get segmentConcurrencyDisabledHint => '分段大小选了「不分段」，这一项不生效';

  @override
  String transferConnectionSummary(int connections) {
    return '峰值约 $connections 条连接';
  }

  @override
  String get networkSectionTitle => '网络';

  @override
  String get proxySwitchTitle => '使用系统代理';

  @override
  String proxySwitchOn(String server) {
    return '已检测到系统代理 $server，备份与下载都走它';
  }

  @override
  String get proxySwitchNone => '没检测到系统代理，当前直连';

  @override
  String get proxySwitchOff => '已关闭，所有连接直连';

  @override
  String proxySwitchPac(String url) {
    return '系统使用 PAC 脚本（$url），暂不支持自动应用';
  }

  @override
  String get proxySwitchUnsupported => '只有 Windows 能读取系统代理，其它平台直连';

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
  String get checksumSize => '文件大小与修改时间';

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
  String get modeCompressUnavailable => '远端→本地方向不支持压缩模式';

  @override
  String get compressSettingsRequired => '请先设置压缩参数';

  @override
  String get deviceGroupLocal => '本地设备';

  @override
  String get deviceGroupRemote => '远端设备';

  @override
  String get localTargetPathLabel => '目标文件夹';

  @override
  String get localTargetPathRequired => '请选择目标文件夹';

  @override
  String get invalidAbsolutePath =>
      '请填写绝对路径，例如 /storage/emulated/0/Backup 或 D:/Backup';

  @override
  String get pickPath => '选择路径';

  @override
  String get remoteFolderPickerTitle => '选择远端文件夹';

  @override
  String get pickThisFolder => '选择此文件夹';

  @override
  String get remoteFolderEmpty => '此文件夹为空';

  @override
  String get pathPickerUnavailable => '当前平台不支持系统文件夹选择，请手动填写';

  @override
  String get localPathLabel => '本地路径';

  @override
  String get localPathRequired => '请选择或填写本地路径';

  @override
  String get compressOutputLabel => '压缩输出路径';

  @override
  String get compressOutputHint => '选择压缩产物的存放目录';

  @override
  String get compressScanning => '正在扫描本地目录…';

  @override
  String get compressScanningHint => '目录很大时需要一些时间，请稍候';

  @override
  String compressLoadMore(int count) {
    return '加载更多（还有 $count 项）';
  }

  @override
  String get compressOutputRequired => '请填写压缩输出路径';

  @override
  String get remoteLabel => '远端存储';

  @override
  String get remotePathLabel => '远端路径';

  @override
  String get remoteEmptyHint => '还没有远端设备，请先在「我的 → 远端设备配置」中添加';

  @override
  String get remoteRequired => '请选择远端设备';

  @override
  String get save => '保存';

  @override
  String get close => '关闭';

  @override
  String get cancel => '取消';

  @override
  String get alertOk => '确定';

  @override
  String get alertErrorTitle => '错误';

  @override
  String get alertNoticeTitle => '提示';

  @override
  String get detectChanges => '检测差异';

  @override
  String get runNow => '执行';

  @override
  String get taskResultSuccess => '执行成功';

  @override
  String get taskResultUpToDate => '执行成功 · 无变更';

  @override
  String taskResultFiles(int files) {
    return '$files 个文件';
  }

  @override
  String get taskResultFailed => '执行失败';

  @override
  String taskResultFailedWithCode(String code) {
    return '执行失败：$code';
  }

  @override
  String get taskResultCancelled => '已取消';

  @override
  String get taskResultPaused => '已暂停';

  @override
  String get taskAlreadyRunning => '已有任务正在运行，请等待完成或先取消';

  @override
  String get resumeRun => '继续';

  @override
  String get abandonRun => '放弃运行';

  @override
  String get abandonRunTitle => '放弃中断的运行？';

  @override
  String get abandonRunBody => '将把该运行标记为已取消，已完成的文件保留。';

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
  String get remoteUrlInvalid => '请输入有效的 https 地址';

  @override
  String get remoteUrlHttpsOnly => '仅支持 https:// 地址，不支持 HTTP';

  @override
  String get remoteUsernameLabel => '用户名';

  @override
  String get remotePasswordLabel => '密码';

  @override
  String get remotePasswordKeepHint => '留空则保留已保存的密码';

  @override
  String get remotePasswordStoreHint => '密码保存在系统安全存储中';

  @override
  String get testConnection => '测试连接';

  @override
  String testFailedDetail(String code) {
    return '连接失败（$code）';
  }

  @override
  String testFailedWithDetail(String code, String detail) {
    return '连接失败（$code）：$detail';
  }

  @override
  String get capCanWrite => '可写';

  @override
  String get capReadOnly => '只读';

  @override
  String get capChecksum => '支持校验和';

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

  @override
  String diffTitle(String name) {
    return '差异：$name';
  }

  @override
  String diffAdded(int count) {
    return '新增 $count';
  }

  @override
  String diffModified(int count) {
    return '修改 $count';
  }

  @override
  String diffDeleted(int count) {
    return '删除 $count';
  }

  @override
  String diffUnchanged(int count) {
    return '未变 $count';
  }

  @override
  String diffExtrasKept(int count) {
    return '保留 $count';
  }

  @override
  String diffExcluded(int count) {
    return '排除 $count';
  }

  @override
  String get diffStart => '开始执行';

  @override
  String get diffOpenLocal => '打开本地路径';

  @override
  String get diffOpenRemote => '打开远端路径';

  @override
  String get diffOpenFailed => '打不开这个路径';

  @override
  String get diffTagAdded => '新增';

  @override
  String get diffTagModified => '修改';

  @override
  String get diffTagDeleted => '删除';

  @override
  String get diffTagKept => '保留';

  @override
  String get diffTagTimestampOnly => '仅时间戳';

  @override
  String get snapshotMissing =>
      '目标端目录里已经有文件，但找不到上次同步时写下的内容快照。快照是判断「哪些文件不用再传」的记账；没有它就无法确认现有文件是否可信，直接继续可能把它们当成多余内容删掉。';

  @override
  String get snapshotMissingAction => '清空目标端并重新开始';

  @override
  String get snapshotMissingConfirm =>
      '将删除目标端目录下的全部文件（保留 .qbackup 快照目录），然后按首次同步重新开始。此操作不可撤销。';

  @override
  String get snapshotAdoptAction => '接管现有内容作为基准';

  @override
  String get snapshotAdoptConfirm =>
      '以本地文件列表为基准接管目标端现有内容：不传输、不删除，只按大小与修改时间记账。随后差异页会把目标端多出来的文件列为待删除，确认后再执行。';

  @override
  String get snapshotCreateLocalAction => '创建本地同步快照';

  @override
  String get snapshotCreateLocalConfirm => '需要确保远端和本地文件一致。';

  @override
  String get diffRemotePathTitle => '远端路径';

  @override
  String get diffRemotePathDevice => '设备';

  @override
  String get diffUpToDateTitle => '已是最新';

  @override
  String get diffUpToDateBody => '本地与远端没有差异。';

  @override
  String get diffDeleteHint => '同步将删除';

  @override
  String get diffExtraKeptHint => '复制模式保留';

  @override
  String get diffScanning => '正在扫描差异…';

  @override
  String compressDiffArtifactMeta(int count, String size) {
    return '$count 个文件 · $size';
  }

  @override
  String compressDiffRebuild(int count) {
    return '待重建 $count';
  }

  @override
  String compressDiffSkipped(int count) {
    return '跳过 $count';
  }

  @override
  String compressDiffStale(int count) {
    return '待清理 $count';
  }

  @override
  String get compressDiffEncrypted => '加密';

  @override
  String get compressDiffHot => '高频';

  @override
  String get compressDiffReasonFirstRun => '首次运行，全量压缩';

  @override
  String get compressDiffReasonFilesChanged => '文件有变化';

  @override
  String get compressDiffReasonHotChanged => '仅高频文件有变化';

  @override
  String get compressDiffReasonMissing => '产物缺失，需重建';

  @override
  String get compressDiffReasonHashMismatch => '产物哈希不符';

  @override
  String get compressDiffReasonFailure => '上次失败，重试';

  @override
  String get compressDiffUpToDateTitle => '无需压缩';

  @override
  String get compressDiffUpToDateBody => '本地内容与上次产物一致，本次不会产生新的 zip。';

  @override
  String get compressDiffFirstRunHint => '首次运行：全部选中根都会重新压缩。';

  @override
  String get compressDiffOrphanTitle => '不再产出的产物';

  @override
  String get compressDiffStaleHint => '同步模式将删除';

  @override
  String get compressDiffSkipHint => '内容未变，跳过';

  @override
  String get compressDiffOnlyRebuild => '仅显示待重建';

  @override
  String get runPhaseIdle => '空闲';

  @override
  String get runPhasePreflight => '准备';

  @override
  String get runPhaseScan => '扫描';

  @override
  String get runPhasePlan => '计划';

  @override
  String get runPhaseCompress => '压缩';

  @override
  String get runPhaseTransfer => '传输';

  @override
  String get runPhaseVerify => '校验';

  @override
  String get runPhaseFinalize => '收尾';

  @override
  String get runStatusPending => '等待';

  @override
  String get runStatusRunning => '运行中';

  @override
  String get runStatusSuccess => '成功';

  @override
  String get runStatusPartial => '部分完成';

  @override
  String get runStatusFailed => '失败';

  @override
  String get runStatusCancelled => '已取消';

  @override
  String get runStatusPaused => '已暂停';

  @override
  String get runStatusInterrupted => '已中断';

  @override
  String get progressCancel => '取消运行';

  @override
  String get progressPause => '暂停';

  @override
  String get progressResume => '继续';

  @override
  String get progressResumeRestarts => '继续时当前文件会从头上传（WebDAV 不支持断点续传）';

  @override
  String get progressPausing => '正在暂停…';

  @override
  String get progressCancelling => '正在取消…';

  @override
  String progressSpeed(String speed) {
    return '$speed/s';
  }

  @override
  String progressEta(String eta) {
    return '剩余：$eta';
  }

  @override
  String progressPercent(int percent) {
    return '$percent%';
  }

  @override
  String progressTransferSize(String done, String total) {
    return '$done / $total';
  }

  @override
  String progressSpeedNow(String speed) {
    return '网速：$speed';
  }

  @override
  String get progressEtaUnknown => '剩余：-:-';

  @override
  String progressFiles(int done, int total) {
    return '$done/$total 个文件';
  }

  @override
  String get progressCompressQueue => '压缩队列';

  @override
  String progressArchives(int done, int total) {
    return '$done/$total 个压缩包';
  }

  @override
  String progressCompressItems(int done, int total) {
    return '$done/$total 项';
  }

  @override
  String progressQueueFiles(int count) {
    return '$count 个文件';
  }

  @override
  String get progressQueueDone => '已上传';

  @override
  String get progressQueueFailed => '失败';

  @override
  String get progressQueueDeleted => '已清理';

  @override
  String get progressLog => '日志';

  @override
  String get progressClear => '清空';

  @override
  String get progressClearTitle => '清空记录';

  @override
  String get progressClearBody => '将删除全部运行历史与已结束的下载、上传记录。正在进行的任务不受影响。';

  @override
  String get downloadStatusRunning => '下载中';

  @override
  String get uploadStatusRunning => '上传中';

  @override
  String get progressListing => '正在列举文件…';

  @override
  String progressFailedFiles(int count) {
    return '$count 个文件失败';
  }

  @override
  String progressLogPhase(String phase) {
    return '阶段：$phase';
  }

  @override
  String progressLogFileDone(String path) {
    return '完成：$path';
  }

  @override
  String progressLogFileFailed(String path) {
    return '失败：$path';
  }

  @override
  String get progressRecent => '最近运行';

  @override
  String get progressRecentEmpty => '还没有运行记录';

  @override
  String progressRunningTitle(String name, String phase) {
    return '$name · $phase';
  }

  @override
  String progressError(String code) {
    return '错误：$code';
  }

  @override
  String get progressDownloadFailed => '部分文件下载失败，详见日志';

  @override
  String get runDetailTitle => '任务详情';

  @override
  String get runDetailFiles => '文件明细';

  @override
  String get runDetailEmpty => '本次运行没有文件变更';

  @override
  String get runDetailFailedReason => '失败原因';

  @override
  String get runDetailStartedAt => '开始';

  @override
  String get runDetailDuration => '耗时';

  @override
  String get runDetailTotalSize => '总大小';

  @override
  String get runDetailDoneSize => '已完成';

  @override
  String get runDetailAverageSpeed => '平均网速';

  @override
  String runDetailFilesCount(int count) {
    return '$count 个文件';
  }

  @override
  String get runDetailArchives => '压缩包变动';

  @override
  String runDetailArchivesCount(int count) {
    return '$count 个压缩包';
  }

  @override
  String get runDetailArchivesEmpty => '本次运行没有压缩包变动';

  @override
  String get runActionAdd => '新增';

  @override
  String get runActionModify => '修改';

  @override
  String get runActionDelete => '删除';

  @override
  String get runItemPending => '待处理';

  @override
  String get runItemOk => '成功';

  @override
  String get runItemFailed => '失败';

  @override
  String get runItemSkipped => '已跳过';

  @override
  String remoteActionFailed(String code) {
    return '操作失败：$code';
  }

  @override
  String get remoteBusyHint => '上一个远端操作还没结束，请稍候再试';

  @override
  String remoteRenamed(String name) {
    return '已重命名为 $name';
  }

  @override
  String get remoteUpload => '上传';

  @override
  String get remoteUploadFiles => '上传文件（可多选）';

  @override
  String get remoteUploadFolder => '上传文件夹';

  @override
  String remoteUploaded(int count) {
    return '已上传 $count 个文件';
  }

  @override
  String get remoteUploadEmpty => '没有选择文件';

  @override
  String transferFileCount(int count) {
    return '$count 个文件';
  }

  @override
  String get transferDetailTarget => '目标';

  @override
  String get transferDetailEmpty => '这条任务没有保留文件清单';

  @override
  String get transferFilePending => '未上传';

  @override
  String get transferFileUploaded => '已上传';

  @override
  String transferFileUploading(int percent) {
    return '上传中 $percent%';
  }

  @override
  String get transferFilePendingDownload => '未下载';

  @override
  String get transferFileDownloaded => '已下载';

  @override
  String transferFileDownloading(int percent) {
    return '下载中 $percent%';
  }

  @override
  String get remoteDownloadPickDir => '选择下载位置';

  @override
  String get taskStop => '停止';

  @override
  String get taskStopping => '正在停止…';

  @override
  String get taskRunning => '执行中…';

  @override
  String get taskQueued => '已在队列';

  @override
  String get queueTitle => '任务队列';

  @override
  String get queueWaiting => '等待执行';

  @override
  String get taskMore => '更多操作';

  @override
  String get remoteHome => '根目录';

  @override
  String get remoteDownload => '下载';

  @override
  String get remoteRename => '重命名';

  @override
  String get remoteDelete => '删除';

  @override
  String get remoteProperties => '属性';

  @override
  String remoteQuotaSummary(String total, String free, String percent) {
    return '总：$total，剩：$free，使用率：$percent%';
  }

  @override
  String get propertiesSize => '大小';

  @override
  String get propertiesContains => '包含';

  @override
  String get propertiesCreated => '创建时间';

  @override
  String get propertiesModified => '修改时间';

  @override
  String get propertiesCalculating => '正在统计…';

  @override
  String propertiesCalculatingProgress(int folders, int files) {
    return '正在统计…（已扫描 $folders 个文件夹，$files 个文件）';
  }

  @override
  String get propertiesStatsFailed => '文件夹统计失败';

  @override
  String propertiesContainsValue(int files, int folders) {
    return '$files 个文件，$folders 个文件夹';
  }

  @override
  String propertiesSizeValue(String size, String bytes) {
    return '$size ($bytes 字节)';
  }

  @override
  String get remoteMultiSelect => '多选';

  @override
  String get remoteCopy => '复制';

  @override
  String get remoteCut => '剪切';

  @override
  String get remotePaste => '粘贴';

  @override
  String get remoteCopyTo => '复制到';

  @override
  String get remoteMoveTo => '移动到';

  @override
  String get remoteSelectAll => '全选';

  @override
  String get remoteInvertSelection => '反选';

  @override
  String get remoteClearSelection => '取消全选';

  @override
  String get remoteDeleteSelected => '删除选中';

  @override
  String remoteSelectionCount(int count) {
    return '已选 $count 项';
  }

  @override
  String remoteCopied(int count) {
    return '已复制 $count 项';
  }

  @override
  String remoteMoved(int count) {
    return '已移动 $count 项';
  }

  @override
  String remoteDeleted(int count) {
    return '已删除 $count 项';
  }

  @override
  String get remoteDeleteProgressTitle => '正在删除…';

  @override
  String get remoteDeleteProgressDone => '删除完成';

  @override
  String get remoteDeleteProgressFailed => '删除未完成';

  @override
  String get remoteDeleteProgressCancelled => '删除已取消';

  @override
  String remoteDeleteProgressCount(int done, int total) {
    return '已完成 $done / $total';
  }

  @override
  String remoteDeleteProgressCurrent(String path) {
    return '正在删除：$path';
  }

  @override
  String get remoteDeleteCancelling => '正在取消…';

  @override
  String get remoteDeleteCancelledHint => '已停止，剩余文件没有删除。';

  @override
  String remoteDeleteFailedCount(int count) {
    return '失败 $count 项';
  }

  @override
  String remoteDownloaded(String path) {
    return '已下载到 $path';
  }

  @override
  String get remoteClipboardEmpty => '剪贴板为空';

  @override
  String get remoteRenameTitle => '重命名';

  @override
  String get remoteRenameLabel => '新名称';

  @override
  String get remoteRenameAction => '确定';

  @override
  String get remoteRenameRequired => '请输入名称';

  @override
  String get remoteNameInvalid => '名称不能包含 / 或 ..';

  @override
  String get remoteNameExists => '同名文件或文件夹已存在';

  @override
  String remoteDownloadFailed(String code) {
    return '下载失败：$code';
  }

  @override
  String remoteRenameFailed(String code) {
    return '重命名失败：$code';
  }

  @override
  String remoteDeleteFailed(String code) {
    return '删除失败：$code';
  }

  @override
  String remotePasteFailed(String code) {
    return '粘贴失败：$code';
  }

  @override
  String get remoteActionUnsupported => '当前设备不支持该操作';

  @override
  String get remoteDeleteSelectedTitle => '删除选中项';

  @override
  String remoteDeleteSelectedBody(int count) {
    return '将永久删除远端 $count 项，无法撤销。';
  }

  @override
  String get remoteDownloadDirUnavailable => '找不到可写入的下载目录';

  @override
  String get remoteOperationRunning => '正在处理…';

  @override
  String taskRunningBadge(int percent) {
    return '运行中 · $percent%';
  }

  @override
  String get compressSettings => '压缩设置';

  @override
  String get compressLevelLabel => '压缩等级';

  @override
  String get compressLevelStore => '存储';

  @override
  String get compressLevelFast => '快速';

  @override
  String get compressLevelNormal => '标准';

  @override
  String get compressLevelMax => '详细';

  @override
  String get compressSuffixNormalLabel => '普通后缀';

  @override
  String get compressSuffixHotLabel => '高频后缀';

  @override
  String get compressSuffixEncLabel => '加密后缀';

  @override
  String get compressSelectContent => '选择压缩内容';

  @override
  String get compressSelectAll => '全选';

  @override
  String get compressCollapseAll => '折叠';

  @override
  String get compressRootUnselected => '未选中：不备份';

  @override
  String get compressExcludedHint => '匹配排除规则';

  @override
  String get compressEncryptScope => '加密范围';

  @override
  String get compressEncryptNone => '无';

  @override
  String get compressEncryptNormal => '仅非高频';

  @override
  String get compressEncryptHighFreq => '仅高频';

  @override
  String get compressEncryptAll => '全部';

  @override
  String get compressHighFreqTitle => '高频变动文件';

  @override
  String get compressHighFreqEmpty => '尚未标记高频项';

  @override
  String get compressHighFreqHint => '标记的目录或文件会拆到独立 zip，频繁变化时只重建该包';

  @override
  String get compressHighFreqToggle => '标记为高频';

  @override
  String get compressPasswordTitle => '压缩密码';

  @override
  String get compressPasswordSet => '已设置';

  @override
  String compressPasswordSetWithHint(String hint) {
    return '已设置（提示：$hint）';
  }

  @override
  String get compressPasswordMissing => '请先设置压缩密码';

  @override
  String get compressRootsRequired => '请至少选择一个要压缩的文件夹';

  @override
  String get compressPasswordChange => '修改';

  @override
  String get compressPasswordSetupTitle => '设置压缩密码';

  @override
  String get compressPasswordField => '密码';

  @override
  String get compressPasswordConfirm => '确认密码';

  @override
  String get compressPasswordHintLabel => '提示（可选）';

  @override
  String get compressPasswordMismatch => '两次输入的密码不一致';

  @override
  String get compressPasswordTooShort => '密码至少 6 位';

  @override
  String get compressPasswordWrong => '密码错误';

  @override
  String compressPasswordLocked(int seconds) {
    return '错误次数过多，请 $seconds 秒后重试';
  }

  @override
  String get compressPasswordPromptTitle => '输入压缩密码';

  @override
  String get compressPasswordPromptBody => '该任务的压缩包已加密，请输入密码';

  @override
  String compressSelectedRoots(int count) {
    return '已选 $count 个根';
  }

  @override
  String get compressNoRoots => '本地路径下没有可压缩的子文件夹';

  @override
  String get compressDirectStore => '已压缩类型直存';

  @override
  String get compressTaskExcludes => '任务级排除';

  @override
  String get backupTargetTitle => '备份目标';

  @override
  String get backupTargetRemote => '设备';

  @override
  String get backupTargetPath => '目录';

  @override
  String get backupTargetKeep => '保留份数';

  @override
  String get backupTargetSave => '保存目标';

  @override
  String get backupTargetMissing => '请先选择备份设备';

  @override
  String get backupNow => '立即备份';

  @override
  String get backupRestoreFromRemote => '从 WebDAV 还原';

  @override
  String get backupExportLocal => '一键导出';

  @override
  String get backupImportLocal => '一键导入';

  @override
  String get backupAutoTitle => '自动备份';

  @override
  String get backupAutoHint => '配置变更后 30 秒自动备份，内容未变则跳过';

  @override
  String get backupHistoryTitle => 'WebDAV 历史版本';

  @override
  String get backupLocalTitle => '本地导出';

  @override
  String get backupEmpty => '还没有备份';

  @override
  String get backupRemoteListTitle => '远端备份文件';

  @override
  String get backupDone => '备份完成';

  @override
  String get backupRestoreDone => '还原完成';

  @override
  String get backupExportDone => '已导出到本地目录';

  @override
  String get backupFailed => '备份操作失败';

  @override
  String get backupDeleteTitle => '删除这份备份？';

  @override
  String get backupEntryAuto => '自动';

  @override
  String get restoreConfirmTitle => '从该备份还原？';

  @override
  String get restoreConfirmBody => '当前任务、远端与排除规则会被替换，且无法撤销。';

  @override
  String backupRestoredSummary(int tasks, int remotes, int rules) {
    return '任务 $tasks · 设备 $remotes · 规则 $rules';
  }

  @override
  String backupMissingCredentials(int count) {
    return '$count 个设备需要重新输入口令';
  }

  @override
  String backupSourcePlatform(String platform) {
    return '来自 $platform';
  }

  @override
  String get settingsTitle => '设置';

  @override
  String get settingsDataTitle => '数据';

  @override
  String get aboutVersion => '版本';

  @override
  String get openSourceLicenses => '开源许可';

  @override
  String get compressPasswordPlainHint => '仅保存密码的 sha-256，明文不会落盘';

  @override
  String get compressPasswordHashHint => '当前显示的是密码的 sha-256，可直接修改这串摘要';

  @override
  String get compressPasswordInvalidHash => 'sha-256 需要 64 位十六进制字符';

  @override
  String get ruleAdd => '新增规则';

  @override
  String get ruleListEmpty => '暂无规则，点右上角 + 新增';

  @override
  String get manifestRetryTitle => '文件已传输完成，校验清单未写入';

  @override
  String get manifestRetryBody =>
      '所有文件都已成功备份，只有用于下次增量比对的校验清单写入失败。重试只会补写清单，不会重新传输文件。';

  @override
  String get manifestRetryLater => '稍后处理';

  @override
  String get manifestRetryAction => '重试写入';

  @override
  String get manifestRetryOk => '校验清单已补写完成';

  @override
  String get manifestRetryFailed => '校验清单仍然写入失败，请稍后重试';

  @override
  String get navCompress => '压缩';

  @override
  String get checksumSha1 => 'SHA-1';

  @override
  String get compressTasksEmptyTitle => '还没有压缩任务';

  @override
  String get compressTasksEmptyBody => '每个一级子文件夹压成一个 zip，改动过的文件夹重新压缩。';

  @override
  String get newCompressTask => '新建压缩任务';

  @override
  String get editCompressTask => '编辑压缩任务';

  @override
  String get deleteCompressTaskTitle => '删除压缩任务';

  @override
  String get deleteCompressTaskBody => '只删除任务与快照，压缩包和源文件都不会动。';

  @override
  String get compressSourceFolderLabel => '需要压缩的文件夹';

  @override
  String get compressArchiveFolderLabel => '压缩包保存的文件夹';

  @override
  String get compressHotTag => '高频';

  @override
  String get compressExcludedTag => '排除';

  @override
  String get compressExcludeFolderTask => '排除此文件夹（任务级）';

  @override
  String get compressExcludeFolderGlobal => '排除此文件夹（全局）';

  @override
  String get compressExcludeFileTask => '排除此文件（任务级）';

  @override
  String get compressExcludeFileGlobal => '排除此文件（全局）';

  @override
  String get compressScopeNone => '不加密';

  @override
  String get compressScopeHighFreq => '高频加密';

  @override
  String get compressScopeNormal => '非高频加密';

  @override
  String get compressScopeAll => '加密';

  @override
  String get compressSelectContentHint => '所有文件默认参与压缩，只想排除个别内容时用下方规则。';

  @override
  String get compressOnlySelectedTitle => '仅压缩选中的文件夹';

  @override
  String get compressOnlySelectedHint => '开启后只处理勾选的一级文件夹和根目录文件，之后新增的一级内容不再自动纳入';

  @override
  String get compressOnlySelectedListHint =>
      '在树的一级行上勾选要压缩的文件夹、要复制的文件；没勾选的一律跳过，排除规则仍然生效。';

  @override
  String get compressSelectionRequired => '请至少勾选一个要压缩的文件夹或文件';

  @override
  String get compressSelectionExcluded => '勾选的内容都被排除规则过滤了，没有可处理的内容';

  @override
  String get compressTaskNoRootsTitle => '没有可压缩的内容';

  @override
  String get compressTaskNoRootsBody => '源文件夹下没有一级子文件夹，先把要压缩的文件夹放进去。';

  @override
  String get compressChooseSourceFirst => '请先选择需要压缩的文件夹';

  @override
  String get compressDetailOpenSource => '打开源文件夹';

  @override
  String get compressDetailOpenArchive => '打开压缩文件夹';

  @override
  String get compressDetailRedetect => '重新检测';

  @override
  String get compressDetailRun => '执行';

  @override
  String get compressColumnIndex => '序号';

  @override
  String get compressColumnRoot => '文件夹 / 文件';

  @override
  String get compressColumnArchive => '输出';

  @override
  String get compressColumnStatus => '状态';

  @override
  String get compressColumnAction => '操作';

  @override
  String get compressStatusAdded => '新增';

  @override
  String get compressStatusModified => '已变更';

  @override
  String get compressStatusArchiveMissing => '压缩包被删';

  @override
  String get compressStatusFolderDeleted => '文件夹删除';

  @override
  String get compressStatusCopyMissing => '副本被删';

  @override
  String get compressStatusFileDeleted => '文件删除';

  @override
  String get compressStatusUnchanged => '无变化';

  @override
  String get compressActionCompress => '压缩';

  @override
  String get compressActionRecompress => '重新压缩';

  @override
  String get compressActionDeleteArchive => '删除压缩包';

  @override
  String get compressActionCopy => '复制';

  @override
  String get compressActionDeleteCopy => '删除副本';

  @override
  String compressDetailChangedFiles(int count) {
    return '变动文件 $count 个';
  }

  @override
  String get compressDetailNoChanges => '没有需要处理的变动';

  @override
  String get compressDetailRunning => '正在压缩…';

  @override
  String get compressDetailRowScanning => '扫描中…';

  @override
  String get compressDetailRowPending => '待扫描';

  @override
  String compressDetailDone(int written, int deleted) {
    return '完成：压缩 $written 个，删除 $deleted 个';
  }

  @override
  String compressDetailFailed(int count) {
    return '$count 项处理失败';
  }

  @override
  String compressDetailSummary(int compress, int remove) {
    return '待压缩 $compress · 待删除 $remove';
  }

  @override
  String get compressDetailEmptyTitle => '这个任务还没有可压缩的文件夹';

  @override
  String get compressDetailEmptyBody => '点右上角「编辑」，选择要压缩的文件夹。';

  @override
  String get compressDetailFirstRun => '首次压缩：还没有历史快照，全部重新压缩。';

  @override
  String get compressDetailArchiveMissingHint => '压缩包不在保存文件夹里';

  @override
  String compressFailFile(String path) {
    return '文件：$path';
  }

  @override
  String compressFailReason(String reason) {
    return '原因：$reason';
  }

  @override
  String get compressFailReasonUnknown => '未知原因';

  @override
  String compressFailMore(int count) {
    return '还有 $count 项未列出';
  }

  @override
  String get compressRunCancelled => '已取消';

  @override
  String get compressOpenFailed => '打不开这个文件夹';

  @override
  String get remoteNewFolder => '新建文件夹';

  @override
  String get remoteNewFolderTitle => '新建文件夹';

  @override
  String get remoteNewFolderLabel => '文件夹名称';

  @override
  String get remoteNewFolderEmpty => '请填写文件夹名称';

  @override
  String get remoteNewFolderInvalid => '名称不能包含 / 或 \\';

  @override
  String get remoteNewFolderFailed => '新建文件夹失败';

  @override
  String compressDetailSyncCount(int count) {
    return '待同步 $count';
  }

  @override
  String get compressOutputOverlaps => '压缩包保存的文件夹不能与源文件夹重叠';

  @override
  String get newSyncTask => '新建同步任务';

  @override
  String get editSyncTask => '编辑同步任务';

  @override
  String get checksumSizeHint => '只比较文件大小与修改时间，不读取文件内容；内容变了但大小和时间都没变时检测不到。';

  @override
  String get compressArchiveNone => '无';

  @override
  String compressDetailCompared(String name) {
    return '已完成 $name';
  }

  @override
  String compressDetailComparing(int done, int total) {
    return '正在与快照对比 $done/$total';
  }

  @override
  String get compressHotSuffixLabel => '高频文件压缩包后缀';

  @override
  String compressHotSuffixHint(String suffix) {
    return '默认 $suffix';
  }

  @override
  String get compressEncryptedSuffixLabel => '加密压缩包后缀';

  @override
  String compressEncryptedSuffixHint(String plain) {
    return '填了密码提示就用「_【提示内容】」，否则用「$plain」';
  }

  @override
  String get lanSectionTitle => '局域网';

  @override
  String get lanEnableTitle => '允许局域网设备连接';

  @override
  String get lanEnableHint => '关闭后不广播、不接受连接；任务执行时会提示找不到设备';

  @override
  String get lanNameTitle => '本机名称';

  @override
  String get lanNameHint => '其他设备在局域网中看到的名字';

  @override
  String get lanNameEditTitle => '修改本机名称';

  @override
  String get lanNameLabel => '本机名称';

  @override
  String get lanNameInvalid => '名称不能为空，且不超过 40 个字符';

  @override
  String get lanNameResetHint => '留空保存将恢复默认名称';

  @override
  String get lanPairingCodeTitle => '配对码';

  @override
  String get lanPairingCodeHint => '对方连接本机时需要输入 8 位字母或数字';

  @override
  String get lanPairingCodeSecurityHint => '知道配对码的设备可在共享目录内读取、写入和删除文件';

  @override
  String get lanShowPairingCode => '显示配对码';

  @override
  String get lanHidePairingCode => '隐藏配对码';

  @override
  String get lanCopyPairingCode => '复制配对码';

  @override
  String get lanPairingCodeCopied => '配对码已复制';

  @override
  String get lanRegeneratePairingCode => '重新生成配对码';

  @override
  String get lanRegenerateConfirm => '重新生成后，所有使用旧配对码的任务都需要到任务编辑里更新配对码。确定继续？';

  @override
  String get lanPairingCodeEditTitle => '设置配对码';

  @override
  String get lanPairingCodeInvalid => '配对码不能为空，且不超过 64 个字符';

  @override
  String get lanPairingCodeWeak => '配对码较弱，建议使用随机生成';

  @override
  String get lanPairingCodeCustomHint => '8 位字母或数字，不区分大小写';

  @override
  String get lanReceiveRootTitle => '对外开放的接收目录';

  @override
  String get lanReceiveRootHint => '对方只能浏览和写入这个文件夹内的内容';

  @override
  String get lanReceiveRootPickTitle => '选择对外开放的接收目录';

  @override
  String get lanReceiveRootEmpty => '接收目录不能为空';

  @override
  String get lanStatusTitle => '本机状态';

  @override
  String lanStatusListening(int port, String fingerprint) {
    return '正在接收 · 端口 $port · 指纹 $fingerprint';
  }

  @override
  String get lanStatusStopped => '未开启接收';

  @override
  String lanStatusError(String error) {
    return '启动失败：$error';
  }

  @override
  String get deviceGroupLanOnline => '局域网设备（在线）';

  @override
  String get deviceGroupLanSaved => '局域网设备（已保存）';

  @override
  String get lanDeviceOffline => '离线';

  @override
  String get lanPairingCodeLabel => '接收端配对码';

  @override
  String get lanPairingCodeRequired => '请输入接收端配对码';

  @override
  String get lanPairingCodeHelper => '在接收端「设置 → 局域网」中查看';

  @override
  String get lanTargetPathHelper => '点击获取局域网设备的文件夹列表并选择';

  @override
  String lanDeviceNotFound(String name) {
    return '未找到局域网设备“$name”。请确认两台设备连接同一网络，并在接收端打开本应用（设置 → 局域网 → 允许局域网设备连接）。';
  }

  @override
  String lanDeviceIdentityChanged(String name) {
    return '发现同名设备“$name”，但设备身份已变化（可能重装或更换设备）。请到「远端设备配置」中重新添加该设备。';
  }

  @override
  String get lanPairingFailed => '接收端配对码不正确，或接收端已重新生成配对码。请到「远端设备配置」中更新该设备的接收码。';

  @override
  String lanPairingLocked(int seconds) {
    return '配对尝试次数过多，请 $seconds 秒后再试。';
  }

  @override
  String get lanTlsMismatch => '设备证书与记录不一致，已停止连接。若确认对方重装了应用，请重新选择设备。';

  @override
  String get lanProtocolUnsupported => '接收端版本与本机不兼容，请将两台设备都更新到最新版本。';

  @override
  String get lanTargetBusy => '接收端文件夹正在被其它任务写入，请稍后重试。';

  @override
  String get lanDiskFull => '接收端存储空间不足，文件未写入。';

  @override
  String get lanVerifyFailed => '文件 MD5 校验未通过，未写入同步快照。';

  @override
  String get lanPathNotFound => '目标文件夹不存在或路径不合法，请重新选择。';

  @override
  String get remoteFolderLoading => '正在读取远端路径';

  @override
  String get remoteKindLabel => '设备类型';

  @override
  String get remoteKindWebdav => 'WebDAV';

  @override
  String get remoteKindLan => '局域网设备';

  @override
  String get lanSelectDeviceLabel => '局域网设备';

  @override
  String get lanDeviceRequired => '请选择局域网设备';

  @override
  String get lanDeviceEmpty => '未发现局域网设备，请确认接收端已打开本应用并与本机在同一网络';

  @override
  String get remoteLanUnadded => '未添加';

  @override
  String get remoteSelectDevice => '选择远端设备';

  @override
  String get remoteSelectDeviceTitle => '选择远端设备';

  @override
  String get remoteSelectDeviceHint => '从顶部下拉选择已保存的远端设备；选择未添加的局域网设备会先打开添加设备页面。';

  @override
  String remoteLanSubtitle(String alias) {
    return '局域网设备 · $alias';
  }

  @override
  String get lanDeviceNotConfigured => '请先添加并保存该局域网设备，并配置接收端配对码';

  @override
  String get remoteReorderTooltip => '拖动调整顺序';

  @override
  String get remotePaneLocalDevice => '本地设备';

  @override
  String get remotePaneSyncToLocal => '同步到本地';

  @override
  String get remotePaneSyncToRemote => '同步到远端';

  @override
  String get remotePaneSyncConfirmTitle => '确认同步';

  @override
  String remotePaneSyncConfirmBody(String source, String target) {
    return '源：$source\n目标：$target\n\n目标端多余的文件将被删除，是否继续？';
  }

  @override
  String get remotePaneSyncBusy => '有任务正在执行或排队，请稍后再同步';

  @override
  String remotePaneSyncTaskName(String source, String target) {
    return '同步 $source → $target';
  }

  @override
  String remoteLocalDeleteBody(int count) {
    return '将永久删除本地 $count 项，无法撤销。';
  }

  @override
  String get remoteLocalPickFolder => '选择本地文件夹';

  @override
  String get remoteLocalUp => '上一级';

  @override
  String get remoteLocalLoading => '正在读取本地目录';

  @override
  String get remoteColumnName => '文件名称';

  @override
  String get remoteColumnSize => '大小';

  @override
  String remoteFolderFileSummary(int folders, int files) {
    return '$folders 个文件夹，$files 个文件';
  }

  @override
  String get remoteDragOutHint => '拖到资源管理器导出';

  @override
  String remotePreparingDrag(String name) {
    return '正在准备导出：$name';
  }
}
