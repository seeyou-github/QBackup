import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/lan/path_guard.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/rules/path_utils.dart';
import 'pane_prefs_store.dart';

/// 本地路径统一成 `/` 分隔的绝对路径（`D:/Download`、`/home/a`、`//nas/share`）。
String normalizeLocalPath(String path) {
  final raw = path.trim().replaceAll('\\', '/');
  if (raw.isEmpty) return '';
  final hasDrive = RegExp(r'^[A-Za-z]:').hasMatch(raw);
  final isUnc = !hasDrive && raw.startsWith('//');
  final isRoot = !hasDrive && !isUnc && raw.startsWith('/');
  final prefix = hasDrive
      ? '${raw.substring(0, 2)}/'
      : isUnc
      ? '//'
      : isRoot
      ? '/'
      : '';
  var body = hasDrive
      ? raw.substring(2)
      : isUnc
      ? raw.substring(2)
      : isRoot
      ? raw.substring(1)
      : raw;
  final segments = <String>[];
  for (final segment in body.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (segments.isNotEmpty) segments.removeLast();
      continue;
    }
    segments.add(segment);
  }
  if (prefix == '/') return '/${segments.join('/')}';
  if (prefix == '//') {
    return segments.isEmpty ? '//' : '//${segments.join('/')}';
  }
  if (prefix.isEmpty) return segments.join('/');
  return '$prefix${segments.join('/')}';
}

/// 本地父路径 + 子项名。
String localJoin(String parent, String name) {
  final base = normalizeLocalPath(parent);
  final child = name.trim().replaceAll('\\', '/');
  if (base.isEmpty) return normalizeLocalPath(child);
  if (base.endsWith('/')) return normalizeLocalPath('$base$child');
  return normalizeLocalPath('$base/$child');
}

/// 上一级目录；已经在卷根（`D:/`、`/`）时返回 null。
String? localParent(String path) {
  final normalized = normalizeLocalPath(path);
  if (normalized.isEmpty || normalized == '/' || normalized == '//') {
    return null;
  }
  if (RegExp(r'^[A-Za-z]:/$').hasMatch(normalized)) return null;
  final slash = normalized.lastIndexOf('/');
  if (slash < 0) return null;
  if (slash == 2 && RegExp(r'^[A-Za-z]:/').hasMatch(normalized)) {
    return '${normalized.substring(0, 2)}/';
  }
  if (slash == 0) return '/';
  final parent = normalized.substring(0, slash);
  if (parent == '/') return '/';
  if (parent.startsWith('//') &&
      parent.split('/').where((s) => s.isNotEmpty).length < 2) {
    return '//';
  }
  return parent;
}

String localBasename(String path) {
  final normalized = normalizeLocalPath(path);
  if (normalized.isEmpty) return '';
  final parts = normalized.split('/').where((segment) => segment.isNotEmpty);
  return parts.isEmpty ? normalized : parts.last;
}

/// 面包屑：从卷根到当前目录的每一段。
List<({String label, String path})> localCrumbs(String path) {
  final normalized = normalizeLocalPath(path);
  if (normalized.isEmpty) return const [];
  final crumbs = <({String label, String path})>[];
  if (normalized == '/') return const [(label: '/', path: '/')];
  final drive = RegExp(r'^([A-Za-z]:)/').firstMatch(normalized);
  if (drive != null) {
    final root = '${drive.group(1)}/';
    crumbs.add((label: drive.group(1)!, path: root));
    var acc = root;
    for (final segment
        in normalized
            .substring(root.length)
            .split('/')
            .where((value) => value.isNotEmpty)) {
      acc = '$acc$segment';
      crumbs.add((label: segment, path: acc));
      acc = '$acc/';
    }
    return crumbs;
  }
  if (normalized.startsWith('//')) {
    final parts = normalized
        .substring(2)
        .split('/')
        .where((value) => value.isNotEmpty)
        .toList();
    if (parts.isEmpty) return const [(label: '//', path: '//')];
    crumbs.add((label: '//${parts.first}', path: '//${parts.first}'));
    var acc = '//${parts.first}';
    for (final segment in parts.skip(1)) {
      acc = '$acc/$segment';
      crumbs.add((label: segment, path: acc));
    }
    return crumbs;
  }
  crumbs.add((label: '/', path: '/'));
  var acc = '/';
  for (final segment in normalized.split('/').where((v) => v.isNotEmpty)) {
    acc = '$acc$segment';
    crumbs.add((label: segment, path: acc));
    acc = '$acc/';
  }
  return crumbs;
}

/// 默认本地路径：系统下载目录 → 用户主目录 → 当前目录。
Future<String> defaultLocalPanePath() async {
  try {
    final dir = await getDownloadsDirectory();
    if (dir != null) {
      final path = normalizeLocalPath(dir.path);
      if (path.isNotEmpty && await Directory(path).exists()) return path;
    }
  } on Object {
    // 某些平台拿不到下载目录，继续退到主目录。
  }
  final home =
      Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
  if (home.trim().isNotEmpty) {
    final path = normalizeLocalPath(home);
    if (await Directory(path).exists()) return path;
  }
  return normalizeLocalPath(Directory.current.path);
}

/// 列出本地目录（文件夹在前，名称不区分大小写排序；隐藏受保护系统条目）。
Future<List<RemoteEntry>> listLocalDirectory(String path) async {
  final dirPath = normalizeLocalPath(path);
  final dir = Directory(dirPath);
  if (!await dir.exists()) {
    throw AppError(
      AppErrorCategory.disk,
      code: 'local.notFound',
      message: dirPath,
    );
  }
  final atVolumeRoot = LanPathGuard.isVolumeRoot(dirPath);
  final entries = <RemoteEntry>[];
  try {
    await for (final entity in dir.list(followLinks: false)) {
      final name = localBasename(entity.path);
      if (name.isEmpty) continue;
      if (LanPathGuard.isProtectedSystemEntry(
        name,
        atVolumeRoot: atVolumeRoot,
      )) {
        continue;
      }
      final stat = await entity.stat();
      final isDirectory = stat.type == FileSystemEntityType.directory;
      entries.add(
        RemoteEntry(
          path: localJoin(dirPath, name),
          isDirectory: isDirectory,
          size: isDirectory ? 0 : stat.size,
          modified: stat.modified,
          created: stat.changed,
        ),
      );
    }
  } on FileSystemException catch (error) {
    throw AppError(
      AppErrorCategory.disk,
      code: 'local.listFailed',
      message: error.message,
    );
  }
  entries.sort((a, b) {
    if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return entries;
}

/// 本地复制（目录递归；同名文件覆盖、同名目录合并）。
Future<void> copyLocalEntry(String source, String target) async {
  final from = normalizeLocalPath(source);
  final to = normalizeLocalPath(target);
  if (from.isEmpty || to.isEmpty) {
    throw const AppError(AppErrorCategory.config, code: 'local.path.empty');
  }
  if (PathUtils.samePath(from, to) || PathUtils.isWithin(to, from)) {
    throw AppError(
      AppErrorCategory.conflict,
      code: 'local.copyIntoSelf',
      message: to,
    );
  }
  final type = await FileSystemEntity.type(from, followLinks: false);
  if (type == FileSystemEntityType.file) {
    final destination = File(to);
    await destination.parent.create(recursive: true);
    await File(from).copy(destination.path);
    return;
  }
  if (type == FileSystemEntityType.directory) {
    final destination = Directory(to);
    await destination.create(recursive: true);
    await for (final entity in Directory(from).list(followLinks: false)) {
      final name = localBasename(entity.path);
      if (name.isEmpty) continue;
      await copyLocalEntry(entity.path, localJoin(to, name));
    }
    return;
  }
  throw AppError(
    AppErrorCategory.config,
    code: 'local.notFound',
    message: from,
  );
}

/// 本地移动/改名。目标已存在时返回冲突，避免静默覆盖用户文件。
Future<void> moveLocalEntry(String source, String target) async {
  final from = normalizeLocalPath(source);
  final to = normalizeLocalPath(target);
  if (from.isEmpty || to.isEmpty) {
    throw const AppError(AppErrorCategory.config, code: 'local.path.empty');
  }
  if (PathUtils.samePath(from, to)) return;
  if (PathUtils.isWithin(to, from)) {
    throw AppError(
      AppErrorCategory.conflict,
      code: 'local.moveIntoSelf',
      message: to,
    );
  }
  final type = await FileSystemEntity.type(from, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    throw AppError(
      AppErrorCategory.disk,
      code: 'local.notFound',
      message: from,
    );
  }
  final targetType = await FileSystemEntity.type(to, followLinks: false);
  if (targetType != FileSystemEntityType.notFound) {
    throw AppError(
      AppErrorCategory.conflict,
      code: 'local.targetExists',
      message: to,
    );
  }
  await Directory(localParent(to) ?? '').create(recursive: true);
  if (type == FileSystemEntityType.directory) {
    await Directory(from).rename(to);
  } else {
    await File(from).rename(to);
  }
}

Future<void> deleteLocalEntry(String path) async {
  final normalized = normalizeLocalPath(path);
  final type = await FileSystemEntity.type(normalized, followLinks: false);
  if (type == FileSystemEntityType.notFound) return;
  if (type == FileSystemEntityType.directory) {
    await Directory(normalized).delete(recursive: true);
  } else {
    await File(normalized).delete();
  }
}

/// 侧栏本地设备当前路径。
class LocalPaneState {
  const LocalPaneState(this.path);

  final String path;
}

class LocalPaneController extends AsyncNotifier<LocalPaneState> {
  @override
  Future<LocalPaneState> build() async {
    final prefs = ref.watch(remotePanePrefsProvider);
    final saved = await prefs.loadLocalPath();
    if (saved != null) {
      final normalized = normalizeLocalPath(saved);
      try {
        if (normalized.isNotEmpty && await Directory(normalized).exists()) {
          return LocalPaneState(normalized);
        }
      } on Object {
        // 上次的路径已不可访问（移动盘/权限变化）：退回默认位置。
      }
    }
    return LocalPaneState(await defaultLocalPanePath());
  }

  Future<void> enter(String path) async {
    final normalized = normalizeLocalPath(path);
    if (normalized.isEmpty) return;
    state = AsyncData(LocalPaneState(normalized));
    await ref.read(remotePanePrefsProvider).saveLocalPath(normalized);
  }

  Future<void> refreshDefault() async {
    final saved = await ref.read(remotePanePrefsProvider).loadLocalPath();
    if (saved != null) {
      final normalized = normalizeLocalPath(saved);
      try {
        if (normalized.isNotEmpty && await Directory(normalized).exists()) {
          state = AsyncData(LocalPaneState(normalized));
          return;
        }
      } on Object {
        // 落回默认值。
      }
    }
    state = AsyncData(LocalPaneState(await defaultLocalPanePath()));
  }
}

final localPaneProvider =
    AsyncNotifierProvider<LocalPaneController, LocalPaneState>(
      LocalPaneController.new,
    );

/// 本地目录列举实现（测试可替换成内存假数据）。
typedef LocalDirectoryLister = Future<List<RemoteEntry>> Function(String path);

final localDirectoryListerProvider = Provider<LocalDirectoryLister>(
  (ref) => listLocalDirectory,
);

final localListingProvider = FutureProvider.autoDispose
    .family<List<RemoteEntry>, String>((ref, path) async {
      AppLogger.instance.debug('local', 'list', {'path': path});
      return ref.watch(localDirectoryListerProvider)(path);
    });
