import 'dart:io';

import 'package:intl/intl.dart';

import '../../core/errors/app_error.dart';
import '../../domain/backup/bundle.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/rules/path_utils.dart';
import '../../domain/services/remote_service.dart';
import 'bundle_zip.dart';

/// 远端备份目录里的一份备份（设计文档 §7.4）。
class BackupEntry {
  const BackupEntry({
    required this.name,
    required this.path,
    this.size = 0,
    this.modified,
    this.platform,
    this.exportedAt,
    this.isAuto = false,
  });

  final String name;

  /// 远端全路径。
  final String path;
  final int size;
  final DateTime? modified;

  /// 产出平台（`android` / `windows`）；自动备份固定名无法从名字判断。
  final String? platform;

  /// 文件名里的导出时间。
  final DateTime? exportedAt;

  /// 是否为固定名的自动备份。
  final bool isAuto;

  /// 列表排序用：优先文件名时间，其次服务端 mtime。
  DateTime get sortKey => exportedAt ?? modified ?? DateTime(1970);
}

/// WebDAV 上的备份包存储：命名、上传、列表、下载、删除、保留 N 份。
///
/// 目录由调用方指定（用户在「我的 → 备份还原」里选的设备 + 路径），本类
/// 只负责该目录下的 `QBackup_*.zip`。
class WebDavBackupStore {
  WebDavBackupStore({
    required this.service,
    required this.remote,
    required this.rootPath,
    this.move,
    this.removeFile,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final RemoteService service;
  final RemoteConfig remote;
  final String rootPath;

  /// 原子替换用的 MOVE；为空时直接写正式文件。
  final Future<void> Function(RemoteConfig cfg, String from, String to)? move;

  /// 删除单文件的回调（`RemoteService` 接口未含 DELETE，由 WebDAV 实现提供）。
  final Future<void> Function(RemoteConfig cfg, String path)? removeFile;

  final DateTime Function() _clock;

  /// 自动备份固定名（覆盖写，不参与「保留 N 份」计数）。
  static const autoFileName = 'QBackup_Auto.zip';

  static const prefix = 'QBackup_';

  static final _timestampPattern = RegExp(
    r'^QBackup_([A-Za-z]+)_(\d{4})\.(\d{2})\.(\d{2})-(\d{2})\.(\d{2})\.(\d{2})\.zip$',
  );

  /// `QBackup_<平台>_<yyyy.MM.dd-HH.mm.ss>.zip`
  /// `QBackup_<平台>_<yyyy.MM.dd-HH.mm.ss>.zip`（时间按 UTC 书写）。
  static String fileNameFor({required String platform, required DateTime at}) =>
      'QBackup_${platform}_'
      '${DateFormat('yyyy.MM.dd-HH.mm.ss').format(at.toUtc())}.zip';

  /// 解析远端条目；不是本应用的备份包返回 null。
  static BackupEntry? parse(RemoteEntry entry) => parseName(
    name: entry.name,
    path: entry.path,
    size: entry.size,
    modified: entry.modified,
  );

  /// 按文件名解析（本地导出目录同样复用这套命名规则）。
  static BackupEntry? parseName({
    required String name,
    required String path,
    int size = 0,
    DateTime? modified,
  }) {
    if (name == autoFileName) {
      return BackupEntry(
        name: name,
        path: path,
        size: size,
        modified: modified,
        isAuto: true,
      );
    }
    final match = _timestampPattern.firstMatch(name);
    if (match == null) return null;
    // 文件名里的时间戳按 UTC 书写（与 manifest.exportedAt 同源），
    // 这里补上 Z 才能和包内时间对得上。
    final at = DateTime.tryParse(
      '${match[2]}-${match[3]}-${match[4]} '
      '${match[5]}:${match[6]}:${match[7]}Z',
    );
    return BackupEntry(
      name: name,
      path: path,
      size: size,
      modified: modified,
      platform: match[1]!.toLowerCase(),
      exportedAt: at,
    );
  }

  String pathFor(String name) => PathUtils.join(rootPath, name);

  /// 打包并上传。返回写入的条目（大小来自本地字节数）。
  Future<BackupEntry> upload(
    BackupBundle bundle, {
    String? password,
    bool auto = false,
  }) async {
    final bytes = BundleZip.encode(bundle.encodeFiles(), password: password);
    final name = auto
        ? autoFileName
        : fileNameFor(
            platform: bundle.manifest.platform,
            at: bundle.manifest.exportedAt,
          );
    final target = pathFor(name);
    final dir = await Directory.systemTemp.createTemp('qbackup_bundle');
    try {
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      final moveFn = move;
      if (moveFn == null) {
        await (await service.upload(remote, file.path, target)).done;
      } else {
        final tmp = '$target.tmp';
        await (await service.upload(remote, file.path, tmp)).done;
        await moveFn(remote, tmp, target);
      }
    } finally {
      await dir.delete(recursive: true);
    }
    return BackupEntry(
      name: name,
      path: target,
      size: bytes.length,
      modified: _clock().toUtc(),
      platform: auto ? null : bundle.manifest.platform,
      exportedAt: auto ? null : bundle.manifest.exportedAt,
      isAuto: auto,
    );
  }

  /// 列出目录下全部备份，按时间倒序（最新在前）。
  Future<List<BackupEntry>> list() async {
    final entries = await service.list(remote, rootPath);
    final result = <BackupEntry>[];
    for (final entry in entries) {
      if (entry.isDirectory) continue;
      final parsed = parse(entry);
      if (parsed != null) result.add(parsed);
    }
    result.sort((a, b) => b.sortKey.compareTo(a.sortKey));
    return result;
  }

  /// 下载并解码。口令错误 → `auth`；包结构非法 → `config`。
  Future<BackupBundle> download(BackupEntry entry, {String? password}) async {
    final dir = await Directory.systemTemp.createTemp('qbackup_bundle');
    try {
      final file = File('${dir.path}${Platform.pathSeparator}${entry.name}');
      await (await service.download(remote, entry.path, file.path)).done;
      final bytes = await file.readAsBytes();
      return BackupBundle.decode(BundleZip.decode(bytes, password: password));
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<void> delete(BackupEntry entry) async {
    final remove = removeFile;
    if (remove == null) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'backup.delete.unsupported',
      );
    }
    await remove(remote, entry.path);
  }

  /// 只保留最近 [keep] 份手动备份；固定名自动备份不计入也不删除。
  Future<List<BackupEntry>> prune({int keep = 10}) async {
    if (keep < 0) return const [];
    final manual = [
      for (final entry in await list())
        if (!entry.isAuto) entry,
    ];
    if (manual.length <= keep) return const [];
    final removed = <BackupEntry>[];
    for (final entry in manual.skip(keep)) {
      await delete(entry);
      removed.add(entry);
    }
    return removed;
  }
}
