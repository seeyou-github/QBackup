import 'package:material_ui/material_ui.dart';

import '../../domain/models/task.dart';
import '../../domain/security/zip_password.dart';
import '../compress_settings/presentation/password_prompt_dialog.dart';

/// 运行时口令门禁的结果。
///
/// [granted] 为 false 表示用户关掉了口令框：这次执行不该继续。
/// [password] 为空表示这个任务根本不需要口令（没开加密），执行器不校验它。
typedef ZipPasswordGrant = ({bool granted, String? password});

/// 口令框的统一入口：确认本次真需要口令后调用它做校验。
///
/// 调用方先用 `CompressTaskPlan.needsZipPassword` 判断「要不要问」，
/// 这里只管「怎么问」。
/// 详情页顶部「执行」与压缩列表卡片「执行」共用这两个函数，免得两处各写
/// 一遍之后走偏（例如某处在扫描前就把框弹出来）。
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
