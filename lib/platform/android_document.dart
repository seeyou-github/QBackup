import 'dart:io';

import 'package:flutter/services.dart';

/// Android 系统文档读写桥（SAF）。
///
/// `file_selector` 在 Android 上只实现了打开文件，没有「另存为」；备份导出
/// 需要走 `ACTION_CREATE_DOCUMENT` 选目标位置，再按返回的 `content://` URI
/// 写入字节。其它平台不走这里。
const _documentChannel = MethodChannel('app.qbackup/document');

bool get supportsAndroidDocuments => Platform.isAndroid;

/// 弹出系统「另存为」对话框，返回目标文档的 `content://` URI；取消返回 null。
Future<String?> pickAndroidSaveDocument({
  required String suggestedName,
  String mimeType = 'application/zip',
}) async {
  if (!supportsAndroidDocuments) return null;
  return _documentChannel.invokeMethod<String>('pickSaveFile', {
    'suggestedName': suggestedName,
    'mimeType': mimeType,
  });
}

/// 把备份包字节写入用户选定的 `content://` 文档。
Future<void> writeAndroidDocument(String uri, List<int> bytes) async {
  await _documentChannel.invokeMethod<void>('writeFile', {
    'uri': uri,
    'bytes': Uint8List.fromList(bytes),
  });
}
