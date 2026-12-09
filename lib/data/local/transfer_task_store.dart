import 'dart:convert';
import 'dart:io';

import '../../domain/models/transfer_task.dart';

/// 远端传输（下载 / 上传）记录的读写：一个 JSON 文件装整张列表。
///
/// 传输任务数量少（一次一条）、字段简单，没必要为它开一张表；整表覆盖写
/// 也只在「开始」和「结束」两次发生，不会因为进度跳动频繁写盘。
class TransferTaskStore {
  TransferTaskStore(this.filePath);

  final String filePath;

  /// 最多留多少条：传输记录只是给用户回看，不设上限会无限长下去。
  static const int maxTasks = 100;

  File get file => File(filePath);

  Future<List<TransferTask>> load() async {
    if (filePath.isEmpty) return const [];
    if (!await file.exists()) return const [];
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! List) return const [];
      return [
        for (final item in json)
          if (item is Map)
            TransferTask.fromJson(Map<String, dynamic>.from(item)),
      ];
    } on FormatException {
      // 记录损坏不影响传输本身：当作没有历史，别让进度页开天窗。
      return const [];
    }
  }

  Future<void> save(List<TransferTask> tasks) async {
    if (filePath.isEmpty) return;
    final capped = tasks.length > maxTasks ? tasks.sublist(0, maxTasks) : tasks;
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode([for (final task in capped) task.toJson()]),
      flush: true,
    );
  }
}
