// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Sync';

  @override
  String get navTasks => 'Sync';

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
  String get remoteEmptyBody => 'Add a device in Profile → Remote devices.';

  @override
  String get themeTitle => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeModeTitle => 'Theme mode';

  @override
  String get hideCompressTitle => 'Hide compress page';

  @override
  String get hideCompressHint =>
      'Hides the Compress category and its pages; existing compress tasks and archives are kept';

  @override
  String get globalExcludes => 'Global excludes';

  @override
  String get globalExcludesHint =>
      'Global rules take precedence over task rules';

  @override
  String get excludesDirsTitle => 'Folder rules';

  @override
  String get excludesFilesTitle => 'File rules';

  @override
  String get excludesEmpty => 'No rules yet';

  @override
  String get addExclude => 'Add rule';

  @override
  String get editExclude => 'Edit rule';

  @override
  String get ruleLabel => 'Rule';

  @override
  String get ruleEmpty => 'Enter a rule';

  @override
  String get ruleAbsolute => 'Use a relative path';

  @override
  String get ruleTraversal => 'Rule must not contain ..';

  @override
  String get ruleRegexInvalid => 'Invalid regular expression';

  @override
  String get ruleDuplicate => 'Rule already exists';

  @override
  String get ruleSyntaxHint =>
      'Supports wildcards *, **, ? and brace alternatives; /.../ denotes a regex';

  @override
  String get webdavConfig => 'Remote devices';

  @override
  String get backupRestore => 'Backup & restore';

  @override
  String get exportLogs => 'Export logs';

  @override
  String get logSwitchTitle => 'Enable logging';

  @override
  String logSwitchOn(String path) {
    return 'On — writing to $path';
  }

  @override
  String get logSwitchOff => 'Off — no console output, no file';

  @override
  String get logSectionTitle => 'Logging';

  @override
  String get transferSectionTitle => 'Transfer';

  @override
  String get syncSectionTitle => 'Sync';

  @override
  String get syncKeepDeletedTitle => 'Keep deleted files';

  @override
  String get syncKeepDeletedHint =>
      'When on, removed files are moved to the .Delete folder instead of being erased (LAN sync tasks always delete directly and ignore this switch)';

  @override
  String get transferSettingsHint => 'Applies to all tasks';

  @override
  String get uploadConcurrencyTitle => 'Upload concurrency';

  @override
  String get uploadConcurrencyHint => 'Files uploaded at once';

  @override
  String get downloadConcurrencyTitle => 'Download concurrency';

  @override
  String get downloadConcurrencyHint => 'Files downloaded at once';

  @override
  String get segmentSizeTitle => 'Segment size';

  @override
  String get segmentSizeHint => 'Files are downloaded in segments of this size';

  @override
  String get segmentSizeOff => 'No segmentation';

  @override
  String get segmentConcurrencyTitle => 'Segment concurrency';

  @override
  String get segmentConcurrencyHint => 'Segments downloaded at once per file';

  @override
  String get segmentConcurrencyDisabledHint =>
      'Ignored while segment size is \"No segmentation\"';

  @override
  String transferConnectionSummary(int connections) {
    return 'Up to about $connections connections';
  }

  @override
  String get networkSectionTitle => 'Network';

  @override
  String get proxySwitchTitle => 'Use system proxy';

  @override
  String proxySwitchOn(String server) {
    return 'System proxy $server detected; backups and downloads use it';
  }

  @override
  String get proxySwitchNone => 'No system proxy detected; connecting directly';

  @override
  String get proxySwitchOff => 'Off — all connections go direct';

  @override
  String proxySwitchPac(String url) {
    return 'The system uses a PAC script ($url); it is not applied automatically';
  }

  @override
  String get proxySwitchUnsupported =>
      'Only Windows can read the system proxy; other platforms connect directly';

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

  @override
  String get editTask => 'Edit task';

  @override
  String get nameLabel => 'Name';

  @override
  String get nameRequired => 'Enter a task name';

  @override
  String get nameTooLong => 'Name must be 40 characters or fewer';

  @override
  String get descriptionLabel => 'Description';

  @override
  String get descriptionTooLong =>
      'Description must be 200 characters or fewer';

  @override
  String get checksumLabel => 'Checksum';

  @override
  String get checksumSize => 'Size & modified time';

  @override
  String get checksumMd5 => 'MD5';

  @override
  String get checksumSha256 => 'SHA-256';

  @override
  String get checksumSha256Hint => 'The first run computes local hashes';

  @override
  String get directionLabel => 'Direction';

  @override
  String get directionLocalToRemoteSync => 'Sync local → remote';

  @override
  String get directionRemoteToLocalSync => 'Sync remote → local';

  @override
  String get directionLocalToRemoteCopy => 'Copy local → remote';

  @override
  String get directionRemoteToLocalCopy => 'Copy remote → local';

  @override
  String get modeLabel => 'Mode';

  @override
  String get modeDirect => 'Direct';

  @override
  String get modeCompress => 'Compress then transfer';

  @override
  String get modeCompressUnavailable =>
      'Compression is not available for remote → local';

  @override
  String get compressSettingsRequired => 'Configure compression first';

  @override
  String get deviceGroupLocal => 'Local device';

  @override
  String get deviceGroupRemote => 'Remote device';

  @override
  String get localTargetPathLabel => 'Target folder';

  @override
  String get localTargetPathRequired => 'Choose a target folder';

  @override
  String get invalidAbsolutePath =>
      'Enter an absolute path, e.g. /storage/emulated/0/Backup or D:/Backup';

  @override
  String get pickPath => 'Choose path';

  @override
  String get remoteFolderPickerTitle => 'Choose remote folder';

  @override
  String get pickThisFolder => 'Use this folder';

  @override
  String get remoteFolderEmpty => 'This folder is empty';

  @override
  String get pathPickerUnavailable =>
      'Folder picking is unavailable on this platform; type the path instead';

  @override
  String get localPathLabel => 'Local path';

  @override
  String get localPathRequired => 'Choose or enter a local path';

  @override
  String get compressOutputLabel => 'Compress output path';

  @override
  String get compressOutputHint => 'Pick where the archives are written';

  @override
  String get compressScanning => 'Scanning the local folder…';

  @override
  String get compressScanningHint => 'Large folders take a while — hang tight';

  @override
  String compressLoadMore(int count) {
    return 'Load more ($count left)';
  }

  @override
  String get compressOutputRequired => 'Enter the compress output path';

  @override
  String get remoteLabel => 'Remote storage';

  @override
  String get remotePathLabel => 'Remote path';

  @override
  String get remoteEmptyHint =>
      'No remote devices yet. Add one under Profile → Remote devices.';

  @override
  String get remoteRequired => 'Choose a remote device';

  @override
  String get save => 'Save';

  @override
  String get close => 'Close';

  @override
  String get cancel => 'Cancel';

  @override
  String get alertOk => 'OK';

  @override
  String get alertErrorTitle => 'Error';

  @override
  String get alertNoticeTitle => 'Notice';

  @override
  String get detectChanges => 'Compare';

  @override
  String get runNow => 'Run';

  @override
  String get taskResultSuccess => 'Run succeeded';

  @override
  String get taskResultUpToDate => 'Run succeeded · nothing changed';

  @override
  String taskResultFiles(int files) {
    return '$files files';
  }

  @override
  String get taskResultFailed => 'Run failed';

  @override
  String taskResultFailedWithCode(String code) {
    return 'Run failed: $code';
  }

  @override
  String get taskResultCancelled => 'Cancelled';

  @override
  String get taskResultPaused => 'Paused';

  @override
  String get taskAlreadyRunning =>
      'A task is already running. Wait for it to finish or cancel it first.';

  @override
  String get resumeRun => 'Resume';

  @override
  String get abandonRun => 'Abandon run';

  @override
  String get abandonRunTitle => 'Abandon interrupted run?';

  @override
  String get abandonRunBody =>
      'Marks the run as cancelled. Files already transferred are kept.';

  @override
  String get deleteTask => 'Delete task';

  @override
  String get deleteTaskTitle => 'Delete task';

  @override
  String get deleteTaskBody =>
      'Deletes the local task configuration only; remote data is untouched.';

  @override
  String get delete => 'Delete';

  @override
  String get loadFailed => 'Failed to load';

  @override
  String get retry => 'Retry';

  @override
  String saveFailed(String code) {
    return 'Save failed ($code)';
  }

  @override
  String get invalidRelativePath =>
      'Path must be relative and must not contain ..';

  @override
  String get addRemote => 'Add device';

  @override
  String get editRemote => 'Edit device';

  @override
  String get remoteNameLabel => 'Name';

  @override
  String get remoteNameRequired => 'Enter a device name';

  @override
  String get remoteUrlLabel => 'Server URL';

  @override
  String get remoteUrlHint =>
      'e.g. https://dav.example.com/remote.php/dav/files/user/';

  @override
  String get remoteUrlInvalid => 'Enter a valid https URL';

  @override
  String get remoteUrlHttpsOnly => 'Only https:// URLs are supported';

  @override
  String get remoteUsernameLabel => 'Username';

  @override
  String get remotePasswordLabel => 'Password';

  @override
  String get remotePasswordKeepHint =>
      'Leave blank to keep the stored password';

  @override
  String get remotePasswordStoreHint => 'Stored in system secure storage';

  @override
  String get testConnection => 'Test connection';

  @override
  String testFailedDetail(String code) {
    return 'Connection failed ($code)';
  }

  @override
  String testFailedWithDetail(String code, String detail) {
    return 'Connection failed ($code): $detail';
  }

  @override
  String get capCanWrite => 'Writable';

  @override
  String get capReadOnly => 'Read-only';

  @override
  String get capChecksum => 'Checksums';

  @override
  String get remoteNeverTested => 'Not tested yet';

  @override
  String get remoteLastSeenTooltip => 'Last tested successfully';

  @override
  String get deleteRemoteTitle => 'Delete device';

  @override
  String get deleteRemoteBody =>
      'Removes the device configuration and its stored password; tasks using it will stop working.';

  @override
  String get refresh => 'Refresh';

  @override
  String get newFolder => 'New folder';

  @override
  String get folderNameLabel => 'Folder name';

  @override
  String get folderNameRequired => 'Enter a folder name';

  @override
  String get folderNameInvalid => 'Name must not contain / or ..';

  @override
  String get folderExists => 'A folder with this name already exists';

  @override
  String get folderCreated => 'Folder created';

  @override
  String folderCreateFailed(String code) {
    return 'Create failed ($code)';
  }

  @override
  String get folderCreateAction => 'Create';

  @override
  String get remoteDirEmpty => 'This folder is empty';

  @override
  String diffTitle(String name) {
    return 'Diff: $name';
  }

  @override
  String diffAdded(int count) {
    return '$count added';
  }

  @override
  String diffModified(int count) {
    return '$count modified';
  }

  @override
  String diffDeleted(int count) {
    return '$count deleted';
  }

  @override
  String diffUnchanged(int count) {
    return '$count unchanged';
  }

  @override
  String diffExtrasKept(int count) {
    return '$count kept';
  }

  @override
  String diffExcluded(int count) {
    return '$count excluded';
  }

  @override
  String get diffStart => 'Start run';

  @override
  String get diffOpenLocal => 'Open local folder';

  @override
  String get diffOpenRemote => 'Open remote folder';

  @override
  String get diffOpenFailed => 'Can\'t open this path';

  @override
  String get diffTagAdded => 'Added';

  @override
  String get diffTagModified => 'Modified';

  @override
  String get diffTagDeleted => 'Deleted';

  @override
  String get diffTagKept => 'Kept';

  @override
  String get diffTagTimestampOnly => 'Timestamp only';

  @override
  String get snapshotMissing =>
      'The target folder already contains files, but the content snapshot written by the last sync is missing. The snapshot is the record used to decide which files can be skipped; without it the app cannot tell whether the existing files are trustworthy, and continuing may delete them as extras.';

  @override
  String get snapshotMissingAction => 'Clear the target and start over';

  @override
  String get snapshotMissingConfirm =>
      'All files under the target folder will be deleted (the .qbackup snapshot folder is kept), then the sync restarts as if it were the first run. This cannot be undone.';

  @override
  String get snapshotAdoptAction => 'Adopt existing content as baseline';

  @override
  String get snapshotAdoptConfirm =>
      'Treat the files already on the target as the baseline: nothing is transferred or deleted, only size and modified time are recorded. The diff page will then list extra target files for deletion; review it before running.';

  @override
  String get snapshotCreateLocalAction => 'Create local sync snapshot';

  @override
  String get snapshotCreateLocalConfirm =>
      'Make sure the remote and local files are consistent.';

  @override
  String get diffRemotePathTitle => 'Remote path';

  @override
  String get diffRemotePathDevice => 'Device';

  @override
  String get diffUpToDateTitle => 'Up to date';

  @override
  String get diffUpToDateBody => 'No differences between local and remote.';

  @override
  String get diffDeleteHint => 'Will be deleted (sync)';

  @override
  String get diffExtraKeptHint => 'Kept in copy mode';

  @override
  String get diffScanning => 'Scanning for changes…';

  @override
  String compressDiffArtifactMeta(int count, String size) {
    return '$count files · $size';
  }

  @override
  String compressDiffRebuild(int count) {
    return '$count to rebuild';
  }

  @override
  String compressDiffSkipped(int count) {
    return '$count skipped';
  }

  @override
  String compressDiffStale(int count) {
    return '$count to clean';
  }

  @override
  String get compressDiffEncrypted => 'Encrypted';

  @override
  String get compressDiffHot => 'High-freq';

  @override
  String get compressDiffReasonFirstRun => 'First run, full compression';

  @override
  String get compressDiffReasonFilesChanged => 'Files changed';

  @override
  String get compressDiffReasonHotChanged => 'Only high-freq files changed';

  @override
  String get compressDiffReasonMissing => 'Artifact missing';

  @override
  String get compressDiffReasonHashMismatch => 'Artifact hash mismatch';

  @override
  String get compressDiffReasonFailure => 'Last run failed, retrying';

  @override
  String get compressDiffUpToDateTitle => 'Nothing to compress';

  @override
  String get compressDiffUpToDateBody =>
      'Local content matches the last artifacts; no new zip will be produced.';

  @override
  String get compressDiffFirstRunHint =>
      'First run: every selected root will be compressed.';

  @override
  String get compressDiffOrphanTitle => 'Artifacts no longer produced';

  @override
  String get compressDiffStaleHint => 'Deleted in sync mode';

  @override
  String get compressDiffSkipHint => 'Unchanged, skipped';

  @override
  String get compressDiffOnlyRebuild => 'Only rebuilds';

  @override
  String get runPhaseIdle => 'Idle';

  @override
  String get runPhasePreflight => 'Preparing';

  @override
  String get runPhaseScan => 'Scanning';

  @override
  String get runPhasePlan => 'Planning';

  @override
  String get runPhaseCompress => 'Compressing';

  @override
  String get runPhaseTransfer => 'Transferring';

  @override
  String get runPhaseVerify => 'Verifying';

  @override
  String get runPhaseFinalize => 'Finishing';

  @override
  String get runStatusPending => 'Pending';

  @override
  String get runStatusRunning => 'Running';

  @override
  String get runStatusSuccess => 'Success';

  @override
  String get runStatusPartial => 'Partial';

  @override
  String get runStatusFailed => 'Failed';

  @override
  String get runStatusCancelled => 'Cancelled';

  @override
  String get runStatusPaused => 'Paused';

  @override
  String get runStatusInterrupted => 'Interrupted';

  @override
  String get progressCancel => 'Cancel run';

  @override
  String get progressPause => 'Pause';

  @override
  String get progressResume => 'Resume';

  @override
  String get progressResumeRestarts =>
      'Resume will re-upload this file from the start (WebDAV has no resumable upload)';

  @override
  String get progressPausing => 'Pausing…';

  @override
  String get progressCancelling => 'Cancelling…';

  @override
  String progressSpeed(String speed) {
    return '$speed/s';
  }

  @override
  String progressEta(String eta) {
    return 'Time left: $eta';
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
    return 'Speed: $speed';
  }

  @override
  String get progressEtaUnknown => 'Time left: -:-';

  @override
  String progressFiles(int done, int total) {
    return '$done/$total files';
  }

  @override
  String get progressCompressQueue => 'Compress queue';

  @override
  String progressArchives(int done, int total) {
    return '$done/$total archives';
  }

  @override
  String progressCompressItems(int done, int total) {
    return '$done/$total items';
  }

  @override
  String progressQueueFiles(int count) {
    return '$count files';
  }

  @override
  String get progressQueueDone => 'Uploaded';

  @override
  String get progressQueueFailed => 'Failed';

  @override
  String get progressQueueDeleted => 'Cleaned';

  @override
  String get progressLog => 'Log';

  @override
  String get progressClear => 'Clear';

  @override
  String get progressClearTitle => 'Clear records';

  @override
  String get progressClearBody =>
      'All run history and finished downloads and uploads will be deleted. Running tasks are not affected.';

  @override
  String get downloadStatusRunning => 'Downloading';

  @override
  String get uploadStatusRunning => 'Uploading';

  @override
  String get progressListing => 'Listing files…';

  @override
  String progressFailedFiles(int count) {
    return '$count files failed';
  }

  @override
  String progressLogPhase(String phase) {
    return 'Phase: $phase';
  }

  @override
  String progressLogFileDone(String path) {
    return 'Done: $path';
  }

  @override
  String progressLogFileFailed(String path) {
    return 'Failed: $path';
  }

  @override
  String get progressRecent => 'Recent runs';

  @override
  String get progressRecentEmpty => 'No runs yet';

  @override
  String progressRunningTitle(String name, String phase) {
    return '$name · $phase';
  }

  @override
  String progressError(String code) {
    return 'Error: $code';
  }

  @override
  String get progressDownloadFailed =>
      'Some files failed to download, see the log';

  @override
  String get runDetailTitle => 'Run details';

  @override
  String get runDetailFiles => 'Files';

  @override
  String get runDetailEmpty => 'This run changed no files';

  @override
  String get runDetailFailedReason => 'Failure reason';

  @override
  String get runDetailStartedAt => 'Started';

  @override
  String get runDetailDuration => 'Duration';

  @override
  String get runDetailTotalSize => 'Total size';

  @override
  String get runDetailDoneSize => 'Done';

  @override
  String get runDetailAverageSpeed => 'Average speed';

  @override
  String runDetailFilesCount(int count) {
    return '$count files';
  }

  @override
  String get runDetailArchives => 'Archives';

  @override
  String runDetailArchivesCount(int count) {
    return '$count archives';
  }

  @override
  String get runDetailArchivesEmpty => 'This run changed no archives';

  @override
  String get runActionAdd => 'Added';

  @override
  String get runActionModify => 'Modified';

  @override
  String get runActionDelete => 'Deleted';

  @override
  String get runItemPending => 'Pending';

  @override
  String get runItemOk => 'Done';

  @override
  String get runItemFailed => 'Failed';

  @override
  String get runItemSkipped => 'Skipped';

  @override
  String remoteActionFailed(String code) {
    return 'Action failed: $code';
  }

  @override
  String get remoteBusyHint =>
      'Another remote operation is still running, please try again in a moment';

  @override
  String remoteRenamed(String name) {
    return 'Renamed to $name';
  }

  @override
  String get remoteUpload => 'Upload';

  @override
  String get remoteUploadFiles => 'Upload files';

  @override
  String get remoteUploadFolder => 'Upload folder';

  @override
  String remoteUploaded(int count) {
    return 'Uploaded $count file(s)';
  }

  @override
  String get remoteUploadEmpty => 'No files selected';

  @override
  String transferFileCount(int count) {
    return '$count files';
  }

  @override
  String get transferDetailTarget => 'Target';

  @override
  String get transferDetailEmpty => 'No file list was kept for this task';

  @override
  String get transferFilePending => 'Not uploaded';

  @override
  String get transferFileUploaded => 'Uploaded';

  @override
  String transferFileUploading(int percent) {
    return 'Uploading $percent%';
  }

  @override
  String get transferFilePendingDownload => 'Not downloaded';

  @override
  String get transferFileDownloaded => 'Downloaded';

  @override
  String transferFileDownloading(int percent) {
    return 'Downloading $percent%';
  }

  @override
  String get remoteDownloadPickDir => 'Choose download folder';

  @override
  String get taskStop => 'Stop';

  @override
  String get taskStopping => 'Stopping…';

  @override
  String get taskRunning => 'Running…';

  @override
  String get taskQueued => 'Queued';

  @override
  String get queueTitle => 'Task queue';

  @override
  String get queueWaiting => 'Waiting';

  @override
  String get taskMore => 'More actions';

  @override
  String get remoteHome => 'Root';

  @override
  String get remoteDownload => 'Download';

  @override
  String get remoteRename => 'Rename';

  @override
  String get remoteDelete => 'Delete';

  @override
  String get remoteProperties => 'Properties';

  @override
  String remoteQuotaSummary(String total, String free, String percent) {
    return 'Total: $total, Free: $free, Used: $percent%';
  }

  @override
  String get propertiesSize => 'Size';

  @override
  String get propertiesContains => 'Contains';

  @override
  String get propertiesCreated => 'Created';

  @override
  String get propertiesModified => 'Modified';

  @override
  String get propertiesCalculating => 'Calculating…';

  @override
  String propertiesCalculatingProgress(int folders, int files) {
    return 'Calculating… ($folders folders, $files files scanned)';
  }

  @override
  String get propertiesStatsFailed => 'Failed to calculate folder size';

  @override
  String propertiesContainsValue(int files, int folders) {
    return '$files files, $folders folders';
  }

  @override
  String propertiesSizeValue(String size, String bytes) {
    return '$size ($bytes bytes)';
  }

  @override
  String get remoteMultiSelect => 'Select';

  @override
  String get remoteCopy => 'Copy';

  @override
  String get remoteCut => 'Cut';

  @override
  String get remotePaste => 'Paste';

  @override
  String get remoteCopyTo => 'Copy to';

  @override
  String get remoteMoveTo => 'Move to';

  @override
  String get remoteSelectAll => 'Select all';

  @override
  String get remoteInvertSelection => 'Invert';

  @override
  String get remoteClearSelection => 'Clear';

  @override
  String get remoteDeleteSelected => 'Delete selected';

  @override
  String remoteSelectionCount(int count) {
    return '$count selected';
  }

  @override
  String remoteCopied(int count) {
    return 'Copied $count item(s)';
  }

  @override
  String remoteMoved(int count) {
    return 'Moved $count item(s)';
  }

  @override
  String remoteDeleted(int count) {
    return 'Deleted $count item(s)';
  }

  @override
  String get remoteDeleteProgressTitle => 'Deleting…';

  @override
  String get remoteDeleteProgressDone => 'Deletion complete';

  @override
  String get remoteDeleteProgressFailed => 'Deletion incomplete';

  @override
  String get remoteDeleteProgressCancelled => 'Deletion cancelled';

  @override
  String remoteDeleteProgressCount(int done, int total) {
    return '$done of $total done';
  }

  @override
  String remoteDeleteProgressCurrent(String path) {
    return 'Deleting $path';
  }

  @override
  String get remoteDeleteCancelling => 'Cancelling…';

  @override
  String get remoteDeleteCancelledHint =>
      'Stopped; the remaining files were left untouched.';

  @override
  String remoteDeleteFailedCount(int count) {
    return '$count failed';
  }

  @override
  String remoteDownloaded(String path) {
    return 'Downloaded to $path';
  }

  @override
  String get remoteClipboardEmpty => 'Clipboard is empty';

  @override
  String get remoteRenameTitle => 'Rename';

  @override
  String get remoteRenameLabel => 'New name';

  @override
  String get remoteRenameAction => 'OK';

  @override
  String get remoteRenameRequired => 'Enter a name';

  @override
  String get remoteNameInvalid => 'Name cannot contain / or ..';

  @override
  String get remoteNameExists =>
      'A file or folder with that name already exists';

  @override
  String remoteDownloadFailed(String code) {
    return 'Download failed: $code';
  }

  @override
  String remoteRenameFailed(String code) {
    return 'Rename failed: $code';
  }

  @override
  String remoteDeleteFailed(String code) {
    return 'Delete failed: $code';
  }

  @override
  String remotePasteFailed(String code) {
    return 'Paste failed: $code';
  }

  @override
  String get remoteActionUnsupported =>
      'This device does not support the action';

  @override
  String get remoteDeleteSelectedTitle => 'Delete selected';

  @override
  String remoteDeleteSelectedBody(int count) {
    return 'This permanently deletes $count remote item(s).';
  }

  @override
  String get remoteDownloadDirUnavailable => 'No writable download directory';

  @override
  String get remoteOperationRunning => 'Working…';

  @override
  String taskRunningBadge(int percent) {
    return 'Running · $percent%';
  }

  @override
  String get compressSettings => 'Compress settings';

  @override
  String get compressLevelLabel => 'Compression level';

  @override
  String get compressLevelStore => 'Store';

  @override
  String get compressLevelFast => 'Fast';

  @override
  String get compressLevelNormal => 'Normal';

  @override
  String get compressLevelMax => 'Max';

  @override
  String get compressSuffixNormalLabel => 'Normal suffix';

  @override
  String get compressSuffixHotLabel => 'High-frequency suffix';

  @override
  String get compressSuffixEncLabel => 'Encrypted suffix';

  @override
  String get compressSelectContent => 'Content to compress';

  @override
  String get compressSelectAll => 'Select all';

  @override
  String get compressCollapseAll => 'Collapse';

  @override
  String get compressRootUnselected => 'Not selected: not backed up';

  @override
  String get compressExcludedHint => 'Matched an exclude rule';

  @override
  String get compressEncryptScope => 'Encryption';

  @override
  String get compressEncryptNone => 'None';

  @override
  String get compressEncryptNormal => 'Normal only';

  @override
  String get compressEncryptHighFreq => 'High-frequency only';

  @override
  String get compressEncryptAll => 'All';

  @override
  String get compressHighFreqTitle => 'High-frequency items';

  @override
  String get compressHighFreqEmpty => 'Nothing marked yet';

  @override
  String get compressHighFreqHint =>
      'Marked folders or files go into a separate zip, so only that zip is rebuilt when they change';

  @override
  String get compressHighFreqToggle => 'Mark as high-frequency';

  @override
  String get compressPasswordTitle => 'Compression password';

  @override
  String get compressPasswordSet => 'Set';

  @override
  String compressPasswordSetWithHint(String hint) {
    return 'Set (hint: $hint)';
  }

  @override
  String get compressPasswordMissing => 'Set a compress password first';

  @override
  String get compressRootsRequired => 'Select at least one folder to compress';

  @override
  String get compressPasswordChange => 'Change';

  @override
  String get compressPasswordSetupTitle => 'Set compression password';

  @override
  String get compressPasswordField => 'Password';

  @override
  String get compressPasswordConfirm => 'Confirm password';

  @override
  String get compressPasswordHintLabel => 'Hint (optional)';

  @override
  String get compressPasswordMismatch => 'Passwords do not match';

  @override
  String get compressPasswordTooShort => 'Use at least 6 characters';

  @override
  String get compressPasswordWrong => 'Wrong password';

  @override
  String compressPasswordLocked(int seconds) {
    return 'Too many attempts, retry in ${seconds}s';
  }

  @override
  String get compressPasswordPromptTitle => 'Enter compression password';

  @override
  String get compressPasswordPromptBody =>
      'This task\'s archives are encrypted. Enter the password.';

  @override
  String compressSelectedRoots(int count) {
    return '$count roots selected';
  }

  @override
  String get compressNoRoots => 'No subfolders under the local path';

  @override
  String get compressDirectStore => 'Store already-compressed files';

  @override
  String get compressTaskExcludes => 'Task-level excludes';

  @override
  String get backupTargetTitle => 'Backup target';

  @override
  String get backupTargetRemote => 'Device';

  @override
  String get backupTargetPath => 'Folder';

  @override
  String get backupTargetKeep => 'Keep';

  @override
  String get backupTargetSave => 'Save target';

  @override
  String get backupTargetMissing => 'Choose a backup device first';

  @override
  String get backupNow => 'Back up now';

  @override
  String get backupRestoreFromRemote => 'Restore from WebDAV';

  @override
  String get backupExportLocal => 'Export locally';

  @override
  String get backupImportLocal => 'Import locally';

  @override
  String get backupAutoTitle => 'Automatic backup';

  @override
  String get backupAutoHint =>
      'Runs 30s after changes; skipped when nothing changed';

  @override
  String get backupHistoryTitle => 'WebDAV history';

  @override
  String get backupLocalTitle => 'Local exports';

  @override
  String get backupEmpty => 'No backups yet';

  @override
  String get backupRemoteListTitle => 'Remote backups';

  @override
  String get backupDone => 'Backup complete';

  @override
  String get backupRestoreDone => 'Restore complete';

  @override
  String get backupExportDone => 'Exported to the local folder';

  @override
  String get backupFailed => 'Backup operation failed';

  @override
  String get backupDeleteTitle => 'Delete this backup?';

  @override
  String get backupEntryAuto => 'Auto';

  @override
  String get restoreConfirmTitle => 'Restore this backup?';

  @override
  String get restoreConfirmBody =>
      'Current tasks, remotes and exclude rules will be replaced. This cannot be undone.';

  @override
  String backupRestoredSummary(int tasks, int remotes, int rules) {
    return 'Tasks $tasks · Devices $remotes · Rules $rules';
  }

  @override
  String backupMissingCredentials(int count) {
    return '$count device(s) need credentials again';
  }

  @override
  String backupSourcePlatform(String platform) {
    return 'From $platform';
  }

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsDataTitle => 'Data';

  @override
  String get aboutVersion => 'Version';

  @override
  String get openSourceLicenses => 'Open source licenses';

  @override
  String get compressPasswordPlainHint =>
      'Only the password\'s SHA-256 is stored; the plaintext never touches disk';

  @override
  String get compressPasswordHashHint =>
      'This is the password\'s SHA-256 — you can edit the digest directly';

  @override
  String get compressPasswordInvalidHash => 'SHA-256 must be 64 hex characters';

  @override
  String get ruleAdd => 'Add rule';

  @override
  String get ruleListEmpty => 'No rules yet — use + in the top right';

  @override
  String get manifestRetryTitle => 'Files copied, manifest not written';

  @override
  String get manifestRetryBody =>
      'All files were backed up successfully; only the verification manifest used for the next incremental comparison failed to write. Retrying rewrites the manifest only and will not transfer files again.';

  @override
  String get manifestRetryLater => 'Later';

  @override
  String get manifestRetryAction => 'Retry write';

  @override
  String get manifestRetryOk => 'Manifest written';

  @override
  String get manifestRetryFailed =>
      'Manifest still failed to write, try again later';

  @override
  String get navCompress => 'Compress';

  @override
  String get checksumSha1 => 'SHA-1';

  @override
  String get compressTasksEmptyTitle => 'No compress tasks yet';

  @override
  String get compressTasksEmptyBody =>
      'Each top-level folder becomes a zip; changed folders are compressed again.';

  @override
  String get newCompressTask => 'New compress task';

  @override
  String get editCompressTask => 'Edit compress task';

  @override
  String get deleteCompressTaskTitle => 'Delete compress task';

  @override
  String get deleteCompressTaskBody =>
      'Only the task and its snapshot are removed; archives and source files stay.';

  @override
  String get compressSourceFolderLabel => 'Folder to compress';

  @override
  String get compressArchiveFolderLabel => 'Folder for archives';

  @override
  String get compressHotTag => 'Hot';

  @override
  String get compressExcludedTag => 'Excluded';

  @override
  String get compressExcludeFolderTask => 'Exclude this folder (task)';

  @override
  String get compressExcludeFolderGlobal => 'Exclude this folder (global)';

  @override
  String get compressExcludeFileTask => 'Exclude this file (task)';

  @override
  String get compressExcludeFileGlobal => 'Exclude this file (global)';

  @override
  String get compressScopeNone => 'No encryption';

  @override
  String get compressScopeHighFreq => 'Encrypt hot';

  @override
  String get compressScopeNormal => 'Encrypt normal';

  @override
  String get compressScopeAll => 'Encrypt all';

  @override
  String get compressSelectContentHint =>
      'Every file is included by default; use the rules below to exclude some.';

  @override
  String get compressOnlySelectedTitle => 'Only compress selected folders';

  @override
  String get compressOnlySelectedHint =>
      'Process only the checked top-level folders and root files; anything added later is not picked up automatically.';

  @override
  String get compressOnlySelectedListHint =>
      'Tick the top-level rows you want compressed or copied; anything unchecked is skipped. Exclude rules still apply.';

  @override
  String get compressSelectionRequired =>
      'Select at least one folder or file to compress';

  @override
  String get compressSelectionExcluded =>
      'Everything you selected is filtered out by exclude rules, so there is nothing to process';

  @override
  String get compressTaskNoRootsTitle => 'Nothing to compress';

  @override
  String get compressTaskNoRootsBody =>
      'The source folder has no top-level folders yet.';

  @override
  String get compressChooseSourceFirst => 'Choose the folder to compress first';

  @override
  String get compressDetailOpenSource => 'Open source folder';

  @override
  String get compressDetailOpenArchive => 'Open archive folder';

  @override
  String get compressDetailRedetect => 'Rescan';

  @override
  String get compressDetailRun => 'Run';

  @override
  String get compressColumnIndex => '#';

  @override
  String get compressColumnRoot => 'Folder / file';

  @override
  String get compressColumnArchive => 'Output';

  @override
  String get compressColumnStatus => 'Status';

  @override
  String get compressColumnAction => 'Action';

  @override
  String get compressStatusAdded => 'New';

  @override
  String get compressStatusModified => 'Changed';

  @override
  String get compressStatusArchiveMissing => 'Archive missing';

  @override
  String get compressStatusFolderDeleted => 'Folder deleted';

  @override
  String get compressStatusCopyMissing => 'Copy removed';

  @override
  String get compressStatusFileDeleted => 'File removed';

  @override
  String get compressStatusUnchanged => 'Unchanged';

  @override
  String get compressActionCompress => 'Compress';

  @override
  String get compressActionRecompress => 'Re-compress';

  @override
  String get compressActionDeleteArchive => 'Delete archive';

  @override
  String get compressActionCopy => 'Copy';

  @override
  String get compressActionDeleteCopy => 'Remove copy';

  @override
  String compressDetailChangedFiles(int count) {
    return '$count changed files';
  }

  @override
  String get compressDetailNoChanges => 'Nothing to do';

  @override
  String get compressDetailRunning => 'Compressing…';

  @override
  String get compressDetailRowScanning => 'Scanning…';

  @override
  String get compressDetailRowPending => 'Queued';

  @override
  String compressDetailDone(int written, int deleted) {
    return 'Done: $written compressed, $deleted deleted';
  }

  @override
  String compressDetailFailed(int count) {
    return '$count items failed';
  }

  @override
  String compressDetailSummary(int compress, int remove) {
    return '$compress to compress · $remove to delete';
  }

  @override
  String get compressDetailEmptyTitle => 'This task has no folders to compress';

  @override
  String get compressDetailEmptyBody =>
      'Tap Edit and choose the folders to compress.';

  @override
  String get compressDetailFirstRun =>
      'First run: no snapshot yet, everything is compressed.';

  @override
  String get compressDetailArchiveMissingHint =>
      'The archive is missing from the output folder';

  @override
  String compressFailFile(String path) {
    return 'File: $path';
  }

  @override
  String compressFailReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get compressFailReasonUnknown => 'Unknown reason';

  @override
  String compressFailMore(int count) {
    return '$count more not listed';
  }

  @override
  String get compressRunCancelled => 'Cancelled';

  @override
  String get compressOpenFailed => 'Could not open this folder';

  @override
  String get remoteNewFolder => 'New folder';

  @override
  String get remoteNewFolderTitle => 'New folder';

  @override
  String get remoteNewFolderLabel => 'Folder name';

  @override
  String get remoteNewFolderEmpty => 'Enter a folder name';

  @override
  String get remoteNewFolderInvalid => 'The name cannot contain / or \\';

  @override
  String get remoteNewFolderFailed => 'Could not create the folder';

  @override
  String compressDetailSyncCount(int count) {
    return '$count to copy';
  }

  @override
  String get compressOutputOverlaps =>
      'The archive folder must not overlap the source folder';

  @override
  String get newSyncTask => 'New sync task';

  @override
  String get editSyncTask => 'Edit sync task';

  @override
  String get checksumSizeHint =>
      'Compares size and modified time only; changes that keep both unchanged are not detected.';

  @override
  String get compressArchiveNone => 'None';

  @override
  String compressDetailCompared(String name) {
    return 'Done: $name';
  }

  @override
  String compressDetailComparing(int done, int total) {
    return 'Comparing with the snapshot $done/$total';
  }

  @override
  String get compressHotSuffixLabel => 'Hot archive suffix';

  @override
  String compressHotSuffixHint(String suffix) {
    return 'Default $suffix';
  }

  @override
  String get compressEncryptedSuffixLabel => 'Encrypted archive suffix';

  @override
  String compressEncryptedSuffixHint(String plain) {
    return 'Uses \"_【<hint>】\" when a hint is set, otherwise \"$plain\"';
  }

  @override
  String get lanSectionTitle => 'LAN';

  @override
  String get lanEnableTitle => 'Allow LAN device connections';

  @override
  String get lanEnableHint =>
      'When off, this device neither advertises nor accepts connections; tasks will report that the device cannot be found.';

  @override
  String get lanNameTitle => 'Device name';

  @override
  String get lanNameHint => 'The name other devices see on the LAN';

  @override
  String get lanNameEditTitle => 'Edit device name';

  @override
  String get lanNameLabel => 'Device name';

  @override
  String get lanNameInvalid =>
      'Name is required and must be at most 40 characters';

  @override
  String get lanNameResetHint => 'Leave empty to restore the default name';

  @override
  String get lanPairingCodeTitle => 'Pairing code';

  @override
  String get lanPairingCodeHint =>
      'Peers must enter this 8-character letter/digit code to connect';

  @override
  String get lanPairingCodeSecurityHint =>
      'Any device that knows this code can read, write and delete files inside the shared folder';

  @override
  String get lanShowPairingCode => 'Show pairing code';

  @override
  String get lanHidePairingCode => 'Hide pairing code';

  @override
  String get lanCopyPairingCode => 'Copy pairing code';

  @override
  String get lanPairingCodeCopied => 'Pairing code copied';

  @override
  String get lanRegeneratePairingCode => 'Regenerate pairing code';

  @override
  String get lanRegenerateConfirm =>
      'After regenerating, every task using the old code must be updated in the task editor. Continue?';

  @override
  String get lanPairingCodeEditTitle => 'Set pairing code';

  @override
  String get lanPairingCodeInvalid =>
      'Pairing code is required and at most 64 characters';

  @override
  String get lanPairingCodeWeak =>
      'This code is weak; consider using a random one';

  @override
  String get lanPairingCodeCustomHint =>
      '8 letters or digits, case-insensitive';

  @override
  String get lanReceiveRootTitle => 'Shared receive folder';

  @override
  String get lanReceiveRootHint =>
      'Peers can only browse and write inside this folder';

  @override
  String get lanReceiveRootPickTitle => 'Select shared receive folder';

  @override
  String get lanReceiveRootEmpty => 'Receive folder is required';

  @override
  String get lanStatusTitle => 'Status';

  @override
  String lanStatusListening(int port, String fingerprint) {
    return 'Receiving · port $port · fingerprint $fingerprint';
  }

  @override
  String get lanStatusStopped => 'Not receiving';

  @override
  String lanStatusError(String error) {
    return 'Failed to start: $error';
  }

  @override
  String get deviceGroupLanOnline => 'LAN devices (online)';

  @override
  String get deviceGroupLanSaved => 'LAN devices (saved)';

  @override
  String get lanDeviceOffline => 'Offline';

  @override
  String get lanPairingCodeLabel => 'Receiver pairing code';

  @override
  String get lanPairingCodeRequired => 'Enter the receiver pairing code';

  @override
  String get lanPairingCodeHelper =>
      'Find it in Settings → LAN on the receiver';

  @override
  String get lanTargetPathHelper =>
      'Tap to load folders from the LAN device and pick one';

  @override
  String lanDeviceNotFound(String name) {
    return 'LAN device “$name” was not found. Make sure both devices are on the same network and this app is open on the receiver (Settings → LAN → Allow LAN device connections).';
  }

  @override
  String lanDeviceIdentityChanged(String name) {
    return 'A device named “$name” was found, but its identity changed (possibly reinstalled or replaced). Add the device again in Profile → Remote devices.';
  }

  @override
  String get lanPairingFailed =>
      'The receiver pairing code is incorrect or was regenerated. Update it for this device in Profile → Remote devices.';

  @override
  String lanPairingLocked(int seconds) {
    return 'Too many pairing attempts. Try again in $seconds seconds.';
  }

  @override
  String get lanTlsMismatch =>
      'The device certificate no longer matches the saved record. If the receiver was reinstalled, pick the device again.';

  @override
  String get lanProtocolUnsupported =>
      'The receiver version is incompatible. Update both devices to the latest version.';

  @override
  String get lanTargetBusy =>
      'The folder on the receiver is being written by another task. Try again later.';

  @override
  String get lanDiskFull =>
      'The receiver is out of storage; the file was not written.';

  @override
  String get lanVerifyFailed =>
      'File MD5 verification failed; the sync snapshot was not updated.';

  @override
  String get lanPathNotFound =>
      'The target folder does not exist or the path is invalid. Pick it again.';

  @override
  String get remoteFolderLoading => 'Loading remote folders…';

  @override
  String get remoteKindLabel => 'Device type';

  @override
  String get remoteKindWebdav => 'WebDAV';

  @override
  String get remoteKindLan => 'LAN device';

  @override
  String get lanSelectDeviceLabel => 'LAN device';

  @override
  String get lanDeviceRequired => 'Select a LAN device';

  @override
  String get lanDeviceEmpty =>
      'No LAN devices found. Make sure the receiver app is open on the same network.';

  @override
  String get remoteLanUnadded => 'Not added';

  @override
  String get remoteSelectDevice => 'Select a remote device';

  @override
  String get remoteSelectDeviceTitle => 'Select a remote device';

  @override
  String get remoteSelectDeviceHint =>
      'Pick a saved remote device above; choosing an unadded LAN device opens the add-device page first.';

  @override
  String remoteLanSubtitle(String alias) {
    return 'LAN device · $alias';
  }

  @override
  String get lanDeviceNotConfigured =>
      'Add and save this LAN device with its receiver pairing code first';

  @override
  String get remoteReorderTooltip => 'Drag to reorder';

  @override
  String get remotePaneLocalDevice => 'Local device';

  @override
  String get remotePaneSyncToLocal => 'Sync to local';

  @override
  String get remotePaneSyncToRemote => 'Sync to remote';

  @override
  String get remotePaneSyncConfirmTitle => 'Confirm sync';

  @override
  String remotePaneSyncConfirmBody(String source, String target) {
    return 'Source: $source\nTarget: $target\n\nExtra files on the destination will be deleted. Continue?';
  }

  @override
  String get remotePaneSyncBusy =>
      'A task is running or queued. Try syncing again later.';

  @override
  String remotePaneSyncTaskName(String source, String target) {
    return 'Sync $source → $target';
  }

  @override
  String remoteLocalDeleteBody(int count) {
    return 'Permanently delete $count local item(s)? This cannot be undone.';
  }

  @override
  String get remoteLocalPickFolder => 'Choose local folder';

  @override
  String get remoteLocalUp => 'Parent folder';

  @override
  String get remoteLocalLoading => 'Loading local folder';

  @override
  String get remoteColumnName => 'Name';

  @override
  String get remoteColumnSize => 'Size';

  @override
  String remoteFolderFileSummary(int folders, int files) {
    return '$folders folders, $files files';
  }

  @override
  String get remoteDragOutHint => 'Drag to File Explorer to export';

  @override
  String remotePreparingDrag(String name) {
    return 'Preparing export: $name';
  }
}
