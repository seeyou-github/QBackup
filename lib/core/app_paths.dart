import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'errors/app_error.dart';

/// 应用数据的唯一落脚点。
///
/// 全部收在 exe 同级的 `AppData` 下，按用途分三层：
///
/// ```
/// <exe 所在目录>/AppData/
///   config/            settings.json（设置 / 窗口尺寸 / 远端 / 任务 / 排除规则）
///                      ——整份参与备份还原；顶层 `window` 段由 Windows runner
///                      与 Dart 共用，写入时通过 settings.json.lock 串行化。
///   config/db/         压缩任务快照库（compress.sqlite），备份时按任务导出成 JSON
///   config/Sync/       同步任务快照（一个目标目录一份 JSON，旁挂运行期 .journal）
///   temp/              日志、运行记录、下载记录等不参与备份还原的中间产物
/// ```
///
/// 除了用户自己在对话框里选的路径，应用**不往别处写任何文件**。
/// 桌面端只能是 exe 同级 `AppData`，建不出来或不可写时直接抛错并弹框，
/// **不回落**到系统应用支持目录；Android 没有 exe 同级目录，使用系统分配的
/// 应用私有目录（与之前一致）。
class AppPaths {
  AppPaths._();

  /// 数据根目录名，与 exe 同级。
  static const rootFolderName = 'AppData';

  /// 压缩任务快照库文件名（`config/db/` 下唯一的数据文件）。
  static const snapshotFileName = 'compress.sqlite';

  /// 同步任务快照目录名（`config/Sync/`）：一个目标目录一份 JSON。
  static const syncSnapshotDirName = 'Sync';

  static const _configName = 'config';
  static const _tempName = 'temp';
  static const _dbName = 'db';

  static Future<Directory>? _rootFuture;

  /// 测试用：把根目录钉到临时目录，避免碰真实 exe 目录。
  static void overrideRoot(Directory? directory) {
    _rootFuture = directory == null ? null : Future.value(directory);
  }

  /// 数据根目录。同一进程内只解析一次。
  static Future<Directory> root() => _rootFuture ??= _pickRoot();

  /// `config/`：唯一的配置文件 `settings.json` 与快照库子目录。
  static Future<Directory> config() => _sub(_configName);

  /// `config/db/`：快照库单独一层。
  ///
  /// 备份**不是**整目录带走：包里存的是按任务导出的快照 JSON（`compress_snapshot.json`），
  /// SQLite 文件只在本机用。
  static Future<Directory> database() async =>
      _ensure(p.join((await root()).path, _configName, _dbName));

  /// `temp/`：日志、下载记录等不参与备份还原的内容。
  static Future<Directory> temp() => _sub(_tempName);

  /// `config/Sync/`：同步任务快照（一个目标目录一份 JSON）。
  ///
  /// 快照与任务解耦：删任务不删文件，换本地路径/新建同目标任务仍能复用。
  /// 目录里的 `.journal` 是运行期崩溃恢复用的便签，备份时只带 `*.json`。
  static Future<Directory> syncSnapshots() async =>
      _ensure(p.join((await root()).path, _configName, syncSnapshotDirName));

  /// 日志目录（`temp/logs`）。日志是被反复写入的，单独一层便于用户清理。
  static Future<Directory> logs() async =>
      _ensure(p.join((await temp()).path, 'logs'));

  /// config 下的一个文件路径（父目录会先建好）。
  static Future<String> configFile(String name) async =>
      p.join((await config()).path, name);

  /// temp 下的一个文件路径（父目录会先建好）。
  ///
  /// 传入的名字可以带子目录（如 `downloads/tasks.json`）；这里做一次
  /// normalize，Windows 上才不会出现 `\` 与 `/` 混用的路径。
  static Future<String> tempFile(String name) async =>
      p.normalize(p.join((await temp()).path, name));

  /// 在 `temp/tmp/` 下开一个用完即删的临时目录。
  ///
  /// 清单上传、备份包打包都要先落一份临时文件再传；这些不该去系统临时目录，
  /// 统一收在应用自己的 temp 里，异常退出时也便于一并清理。
  static Future<Directory> createTemp(String prefix) async {
    final dir = await _ensure(p.join((await temp()).path, 'tmp'));
    return dir.createTemp(prefix);
  }

  static Future<Directory> _sub(String name) async =>
      _ensure(p.join((await root()).path, name));

  static Future<Directory> _ensure(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 根目录：桌面端只能是 exe 同级 `AppData`，不可写直接抛错，不回落；
  /// Android 使用系统分配的应用私有目录。
  static Future<Directory> _pickRoot() async {
    // 单测环境没有「exe 目录」，也不该往 Flutter SDK 里写东西。
    // 这是测试进程专用分支，桌面应用不会走到。
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      final dir = Directory(
        p.join(Directory.systemTemp.path, 'qbackup-test-data'),
      );
      await dir.create(recursive: true);
      return dir;
    }
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final exe = File(Platform.resolvedExecutable);
      final dir = Directory(p.join(exe.parent.path, rootFolderName));
      if (!await _writable(dir)) {
        throw AppError(
          AppErrorCategory.permission,
          code: 'appdata.notWritable',
          message: dir.path,
        );
      }
      return dir;
    }
    // Android/iOS 没有「exe 所在目录」：使用系统分配的应用私有目录。
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    return support;
  }

  /// 建目录并真写一个探针文件：只看 `create` 成功不算数，
  /// 有些位置能建目录却写不进文件。
  ///
  /// 探针删不掉**不算**写不进去：两个实例同时启动时，另一个进程可能刚把同名
  /// 探针删掉，这里再删就会抛「文件不存在」——那种情况下目录本身是可写的。
  static Future<bool> _writable(Directory dir) async {
    try {
      await dir.create(recursive: true);
      final probe = File(p.join(dir.path, '.write-probe'));
      await probe.writeAsString('ok', flush: true);
      try {
        await probe.delete();
      } on FileSystemException {
        // 已被别的实例删掉：目录照样可写。
      }
      return true;
    } on Object {
      return false;
    }
  }
}
