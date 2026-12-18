import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/errors/app_error.dart';
import 'protocol.dart';

/// 接收端共享根目录的路径守卫。
///
/// 所有来自对端的相对路径都必须先过这里：
/// - 只接受 `/` 分隔的相对路径，拒绝绝对路径、盘符、UNC、`..`；
/// - 拒绝控制字符、Windows 非法字符与保留设备名；
/// - 拒绝内部临时目录 `.qbackup-tmp`；
/// - 逐段检查符号链接，不跟随指向根目录外的链接；
/// - 会新建父目录的写操作也是在逐段校验后才创建。
class LanPathGuard {
  LanPathGuard._();

  static const Set<String> _reservedNames = {
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
  };

  static final RegExp _invalidChars = RegExp(r'[<>:"|?*\\]');

  /// 纯函数：规范化相对路径；非法返回 null。
  ///
  /// [allowEmpty] 为 true 时允许空串（表示共享根目录本身）。
  static String? tryNormalize(String raw, {bool allowEmpty = true}) {
    if (raw.isEmpty) return allowEmpty ? '' : null;
    if (raw.length > 1024) return null;
    if (raw.startsWith('/') || raw.contains('\\')) return null;
    final segments = raw.split('/');
    final out = <String>[];
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..') return null;
      if (segment.length > 255) return null;
      if (!_validSegment(segment)) return null;
      out.add(segment);
    }
    return out.join('/');
  }

  /// 上传临时目录（`.qbackup-tmp`）应放在哪个相对目录下。
  ///
  /// 优先使用任务目标根 [taskRoot]（远端路径，空串表示共享根），但仅当目标
  /// 文件 [rel] 确实在它下面时；否则退回目标文件的父目录。这样 `.qbackup-tmp`
  /// 始终落在目标远端路径文件夹内部，不会出现在对外开放的共享根目录里
  /// （任务目标本身就是共享根时除外）。
  static String tempBaseRel(String rel, {String? taskRoot}) {
    if (taskRoot != null) {
      final root = taskRoot.trim();
      if (root.isEmpty) return '';
      if (rel == root || rel.startsWith('$root/')) return root;
    }
    final slash = rel.lastIndexOf('/');
    return slash <= 0 ? '' : rel.substring(0, slash);
  }

  static bool _validSegment(String segment) {
    for (final unit in segment.codeUnits) {
      if (unit < 0x20 || unit == 0x7f) return false;
    }
    if (segment.endsWith('.') || segment.endsWith(' ')) return false;
    if (_invalidChars.hasMatch(segment)) return false;
    if (segment.toLowerCase() == lanTempDirName) return false;
    final base = segment.split('.').first.toUpperCase();
    if (_reservedNames.contains(base)) return false;
    return true;
  }

  /// Windows / macOS 上受保护的操作系统条目（按小写名称匹配）。
  ///
  /// Dart 的 FileStat 拿不到 Windows 的隐藏/系统属性，这里用 Explorer
  /// 「隐藏受保护的操作系统文件」会隐藏的常见系统文件名兜底；共享根目录
  /// 可能是 `D://` 这类卷根，列目录时不能把这些暴露给局域网对端。
  static const Set<String> _protectedSystemNames = {
    'system volume information',
    r'$recycle.bin',
    'recycler',
    r'$winreagent',
    r'$sysreset',
    r'$getcurrent',
    r'$windows.~bt',
    r'$windows.~ws',
    r'$extend',
    'pagefile.sys',
    'hiberfil.sys',
    'swapfile.sys',
    'dumpstack.log.tmp',
    'bootmgr',
    'bootnxt',
    'bootsect.bak',
    'bootstat.dat',
    'desktop.ini',
    'thumbs.db',
    'ehthumbs.db',
    'ehthumbs_vista.db',
    'iconcache.db',
    'ntuser.dat',
    'ntuser.ini',
    'usrclass.dat',
    'config.msi',
    'msocache',
    'documents and settings',
    'onedrivetemp',
    '.ds_store',
    '.trashes',
    '.spotlight-v100',
    '.fseventsd',
  };

  /// 只在卷根目录（如 `D://`）隐藏的系统目录，避免误伤普通子目录里的同名
  /// 用户文件夹。
  static const Set<String> _protectedRootDirNames = {'recovery', 'boot', 'efi'};

  /// 是否是局域网目录列表里应隐藏的受保护操作系统条目。
  static bool isProtectedSystemEntry(String name, {bool atVolumeRoot = false}) {
    final lower = name.toLowerCase();
    if (_protectedSystemNames.contains(lower)) return true;
    return atVolumeRoot && _protectedRootDirNames.contains(lower);
  }

  /// [dirPath] 是否卷根目录（`D://` 或 `/`）；兼容跨平台单测。
  static bool isVolumeRoot(String dirPath) {
    final raw = dirPath.trim();
    if (RegExp(r'^[A-Za-z]:[\\/]?$').hasMatch(raw)) return true;
    final normalized = p.normalize(raw);
    return p.dirname(normalized) == normalized;
  }

  /// 规范化并抛出可映射给调用方的错误（越界/非法）。
  static String normalize(String raw, {bool allowEmpty = true}) {
    final normalized = tryNormalize(raw, allowEmpty: allowEmpty);
    if (normalized == null) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPathOutsideRoot,
        message: lanDefaultErrorMessage(lanErrPathOutsideRoot),
      );
    }
    return normalized;
  }

  static Future<Directory> _ensureRoot(String rootPath) async {
    final root = Directory(rootPath).absolute;
    await root.create(recursive: true);
    return root;
  }

  static AppError _outsideRoot() => AppError(
    AppErrorCategory.config,
    code: lanErrPathOutsideRoot,
    message: lanDefaultErrorMessage(lanErrPathOutsideRoot),
  );

  static AppError _notFound(String rel) =>
      AppError(AppErrorCategory.config, code: lanErrPathNotFound, message: rel);

  static AppError _conflict(String rel) =>
      AppError(AppErrorCategory.config, code: lanErrPathConflict, message: rel);

  /// 已存在路径的解析（列目录、下载、删除、移动源）：不能有缺失段。
  static Future<String> existingUnderRoot(
    String rootPath,
    String rel, {
    bool allowRoot = true,
  }) async {
    final normalized = normalize(rel, allowEmpty: allowRoot);
    final root = await _ensureRoot(rootPath);
    if (normalized.isEmpty) return root.path;
    var current = root.path;
    for (final segment in normalized.split('/')) {
      current = p.join(current, segment);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link) throw _outsideRoot();
      if (type == FileSystemEntityType.notFound) throw _notFound(normalized);
    }
    return current;
  }

  /// 目标目录（mkdir）：逐段创建缺失目录，遇到文件/链接冲突则拒绝。
  static Future<String> mkdirUnderRoot(String rootPath, String rel) async {
    final normalized = normalize(rel, allowEmpty: false);
    final root = await _ensureRoot(rootPath);
    var current = root.path;
    for (final segment in normalized.split('/')) {
      current = p.join(current, segment);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link) throw _outsideRoot();
      if (type == FileSystemEntityType.notFound) {
        await Directory(current).create();
        continue;
      }
      if (type == FileSystemEntityType.directory) continue;
      throw _conflict(normalized);
    }
    return current;
  }

  /// 目标文件（上传落盘、移动目标）：创建缺失的父目录，最终项可以是
  /// 不存在的文件或已存在的文件（覆盖语义），但不能是目录或链接。
  static Future<String> targetFileUnderRoot(String rootPath, String rel) async {
    final normalized = normalize(rel, allowEmpty: false);
    final root = await _ensureRoot(rootPath);
    final segments = normalized.split('/');
    var current = root.path;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      current = p.join(current, segment);
      final last = i == segments.length - 1;
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link) throw _outsideRoot();
      if (last) {
        if (type == FileSystemEntityType.directory) throw _conflict(normalized);
        return current;
      }
      if (type == FileSystemEntityType.notFound) {
        await Directory(current).create();
        continue;
      }
      if (type == FileSystemEntityType.directory) continue;
      throw _conflict(normalized);
    }
    return current;
  }

  /// 目标可以是文件或目录（移动的目标名）：同样逐段校验并创建父目录。
  static Future<String> targetEntryUnderRoot(
    String rootPath,
    String rel,
  ) async {
    final normalized = normalize(rel, allowEmpty: false);
    final root = await _ensureRoot(rootPath);
    final segments = normalized.split('/');
    var current = root.path;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      current = p.join(current, segment);
      final last = i == segments.length - 1;
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link) throw _outsideRoot();
      if (last) return current;
      if (type == FileSystemEntityType.notFound) {
        await Directory(current).create();
        continue;
      }
      if (type == FileSystemEntityType.directory) continue;
      throw _conflict(normalized);
    }
    return current;
  }
}
