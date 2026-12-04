import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

  static const _zip = XTypeGroup(
    label: 'QBackup',
    extensions: ['zip'],
  );

  @override
  Future<String?> pickSaveFile({
    String? initialDirectory,
    String? suggestedName,
  }) async {
    final location = await getSaveLocation(
      initialDirectory: _dir(initialDirectory),
      suggestedName: suggestedName,
      acceptedTypeGroups: const [_zip],
      confirmButtonText: '保存',
    );
    return location?.path;
  }

  @override
  Future<String?> pickOpenFile({String? initialDirectory}) async {
    final file = await openFile(
      initialDirectory: _dir(initialDirectory),
      acceptedTypeGroups: const [_zip],
      confirmButtonText: '打开',
    );
    return file?.path;
  }

  String? _dir(String? path) {
    final trimmed = (path ?? '').trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

final localFilePickerProvider = Provider<LocalFilePicker>(
  (ref) => const SystemLocalFilePicker(),
);
