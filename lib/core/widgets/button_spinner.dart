import 'package:material_ui/material_ui.dart';

/// 按钮内的小尺寸进度圈：异步操作进行中替换图标或贴在文字旁。
///
/// 用 [CircularProgressIndicator] 而不是静态图标，让用户一眼看到「这次点击
/// 正在执行」，也避免把按钮误当成没反应再点一次。
class ButtonSpinner extends StatelessWidget {
  const ButtonSpinner({super.key, this.size = 14, this.color});

  final double size;

  /// 进度圈颜色；默认跟随主题主色，在实心主色按钮上需要传 onPrimary。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(strokeWidth: 2, color: color),
    );
  }
}
