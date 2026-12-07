import 'package:material_ui/material_ui.dart';

import '../../domain/models/task.dart';
import '../../domain/security/zip_password.dart';
import '../compress_settings/presentation/password_prompt_dialog.dart';

/// 运行时口令门禁的结果。
///
/// [granted] 为 false 表示用户关掉了口令框：这次执行不该继续。
/// [password] 为空表示这个任务根本不需要口令（没开加密），执行器不校验它。
typedef ZipPasswordGrant = ({bool granted, String? password});

/// 压缩任务执行前的口令门禁：加密任务弹框校验，其余直接放行。
///
/// 详情页顶部「执行」、压缩列表卡片「执行」、差异预览的执行都走这里，
/// 免得三处各写一遍之后再走偏（例如某处忘了校验口令直接开跑）。
Future<ZipPasswordGrant> requestZipPassword(
  BuildContext context,
  Task task,
) async {
  final config = task.compress;
  if (config == null || !config.hasEncryption) {
    return (granted: true, password: null);
  }
  final spec = config.password;
  // 口令规格缺失/损坏时交给执行器报 compress.password.required，
  // 这里不该假装校验通过、也不该卡住用户。
  if (spec == null || !spec.isValid) {
    return (granted: true, password: null);
  }
  final password = await PasswordPromptDialog.show(
    context,
    ZipPasswordGate(spec: spec),
  );
  // 口令明文只在这次调用栈里活着：取消就当没点过。
  return (granted: password != null, password: password);
}
