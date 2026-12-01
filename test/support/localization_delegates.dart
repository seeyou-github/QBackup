import 'package:material_ui/material_ui.dart';

import 'package:qbackup/l10n/generated/app_localizations.dart';

/// 与 lib/app/app.dart 保持一致的 delegate 组合，可安全用于 zh 语言测试。
const appLocalizationsDelegates = <LocalizationsDelegate<dynamic>>[
  AppLocalizations.delegate,
  ...GlobalMaterialLocalizations.delegates,
];
