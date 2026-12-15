import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../platform/android_document.dart';

/// 本机文件对话框：备份包导出/导入用。
///
/// 与 [PathPicker] 分开是有意的：那条接口只选目录，且被多个表单实现着；
/// 备份包是「单个 zip 文件」，需要保存/打开文件的语义。
abstract class LocalFilePicker {
  /// 弹系统的「另存为」，返回目标文件路径。
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? suggestedName,
  });

  /// 弹系统的「打开文件」，返回选中的文件路径。
  Future<String?> pickOpenFile({String? initialDirectory});
}

class SystemLocalFilePicker implements LocalFilePicker {
  const SystemLocalFilePicker();

  static const _zip = XTypeGroup(label: 'Backup', extensions: ['zip']);

  @override
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? suggestedName,
  }) async {
    // file_selector 的 Android 实现没有 getSaveLocation，改走 SAF 另存为。
    if (supportsAndroidDocuments) {
      return pickAndroidSaveDocument(
        suggestedName: suggestedName ?? 'backup.zip',
      );
    }
    final location = await getSaveLocation(
      initialDirectory: await _initial(initialDirectory),
      suggestedName: suggestedName,
      acceptedTypeGroups: const [_zip],
      confirmButtonText: '保存',
    );
    return location?.path;
  }

  @override
  Future<String?> pickOpenFile({String? initialDirectory}) async {
    final file = await openFile(
      initialDirectory: await _initial(initialDirectory),
      acceptedTypeGroups: const [_zip],
      confirmButtonText: '打开',
    );
    return file?.path;
  }

  /// 起始目录：没指定就用系统「下载」目录。
  ///
  /// 只读路径，**不创建目录**——应用不往用户目录里写任何东西。
  Future<String?> _initial(String? path) async {
    final trimmed = (path ?? '').trim();
    if (trimmed.isNotEmpty) return trimmed;
    try {
      return (await getDownloadsDirectory())?.path;
    } on Object {
      // 拿不到下载目录就交给系统默认位置。
      return null;
    }
  }
}

final localFilePickerProvider = Provider<LocalFilePicker>(
  (ref) => const SystemLocalFilePicker(),
);
