import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/models/remote.dart';
import 'remote_folder_dialog.dart';

/// 路径选择器。
///
/// 表单只关心「点一下，拿回一个字符串」，具体弹什么（系统对话框 / 远端目录树）
/// 由这里决定。抽成接口是为了测试能整体替换，不必真的拉起平台对话框。
abstract class PathPicker {
  /// 弹本机系统的目录选择框。
  Future<String?> pickLocalDirectory({
    String? initial,
    String? confirmButtonText,
  });

  /// 弹远端设备的文件夹列表。
  Future<String?> pickRemoteDirectory(
    BuildContext context, {
    required RemoteConfig remote,
    String? initial,
  });
}

/// 系统对话框不支持目录选择时抛出，UI 据此提示手动填写。
class PathPickerUnavailable implements Exception {
  const PathPickerUnavailable();
}

class SystemPathPicker implements PathPicker {
  const SystemPathPicker();

  @override
  Future<String?> pickLocalDirectory({
    String? initial,
    String? confirmButtonText,
  }) async {
    try {
      final path = await getDirectoryPath(
        initialDirectory: (initial ?? '').trim().isEmpty ? null : initial,
        confirmButtonText: confirmButtonText,
      );
      return path;
    } catch (_) {
      // 平台没有实现目录选择（或被测试桩拦住）时统一降级成提示。
      throw const PathPickerUnavailable();
    }
  }

  @override
  Future<String?> pickRemoteDirectory(
    BuildContext context, {
    required RemoteConfig remote,
    String? initial,
  }) => RemoteFolderDialog.show(
    context,
    remote: remote,
    initialPath: initial ?? '',
  );
}

/// 默认实现：本地走 `file_selector`，远端走 [RemoteFolderDialog]。
final pathPickerProvider = Provider<PathPicker>(
  (ref) => const SystemPathPicker(),
);
