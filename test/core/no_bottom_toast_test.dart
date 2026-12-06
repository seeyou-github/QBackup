import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 项目硬约定：**不使用任何底部浮层提示**（`SnackBar` / Toast）。
///
/// - 成功一律静默，结果由页面内容（列表、状态、进度）体现；
/// - 异常、错误、输入校验、功能未实现一律走 `showAppAlert` 对话框。
///
/// 这个用例把约定钉在 CI 上：以后谁再写一条底部提示，单元测试会直接红。
void main() {
  test('lib 里不允许出现底部浮层提示', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      if (entity.path.replaceAll(r'\', '/').contains('l10n/generated')) {
        continue;
      }
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trimLeft();
        // 注释里提到 SnackBar 是为了说明「别用」，不算违规。
        if (line.startsWith('//')) {
          continue;
        }
        if (line.contains('showSnackBar') || line.contains('SnackBar(')) {
          offenders.add('${entity.path}:${i + 1}');
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: '底部提示已全面禁用：成功静默，失败/校验用 showAppAlert 对话框。',
    );
  });
}
