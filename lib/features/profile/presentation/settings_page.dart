import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/app_info.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/settings_section_card.dart';
import '../../../domain/models/transfer_settings.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/hide_compress_controller.dart';
import '../application/keep_deleted_controller.dart';
import '../application/log_settings_controller.dart';
import '../application/proxy_settings_controller.dart';
import '../application/transfer_settings_controller.dart';
import 'lan_settings_section.dart';

/// 设置页（「我的 → 设置」）：外观、传输、日志、关于。
///
/// 并发与分段参数在这里，与任务解绑：作用范围是所有任务、所有远端。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final themeController = ref.read(themeModeProvider.notifier);
    final logEnabled = ref.watch(logEnabledProvider).value ?? false;
    final logController = ref.read(logEnabledProvider.notifier);
    final transfer =
        ref.watch(transferSettingsProvider).value ?? const TransferSettings();
    final transferController = ref.read(transferSettingsProvider.notifier);
    final proxyEnabled = ref.watch(proxySettingsProvider).value ?? true;
    final proxyController = ref.read(proxySettingsProvider.notifier);
    final keepDeleted = ref.watch(keepDeletedEnabledProvider);
    // 同步读一次系统代理（注册表 + 1 秒缓存），用来在副标题里告诉用户
    // 现在到底有没有代理可用——开关开着但没代理，也是一种「直连」。
    final proxy = ref.watch(systemProxyReaderProvider).read();
    // 压缩页能不能藏，取决于平台（只有 Android 生效），所以开关本身也按
    // 平台出现：桌面上摆一个「改了没反应」的开关比不摆更糟。
    final canHideCompress = ref.watch(hideCompressAppliesProvider);
    final compressHidden = ref.watch(compressPageHiddenProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          SettingsSectionCard(
            title: l10n.themeTitle,
            children: [
              ListTile(
                key: const Key('settings-theme-mode'),
                leading: const Icon(Icons.palette_outlined),
                title: Text(l10n.themeModeTitle),
                trailing: DropdownButton<ThemeMode>(
                  value: themeMode,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    DropdownMenuItem(
                      value: ThemeMode.system,
                      child: Text(l10n.themeSystem),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.light,
                      child: Text(l10n.themeLight),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.dark,
                      child: Text(l10n.themeDark),
                    ),
                  ],
                  onChanged: (mode) {
                    if (mode == null || mode == themeMode) return;
                    AppLogger.instance.info('ui', 'settings.theme', {
                      'mode': mode.name,
                    });
                    themeController.set(mode);
                  },
                ),
              ),
              if (canHideCompress)
                SwitchListTile(
                  key: const Key('settings-hide-compress-toggle'),
                  secondary: const Icon(Icons.folder_off_outlined),
                  title: Text(l10n.hideCompressTitle),
                  subtitle: Text(l10n.hideCompressHint),
                  value: compressHidden,
                  onChanged: (value) {
                    AppLogger.instance.info('ui', 'settings.hideCompress', {
                      'hidden': value,
                    });
                    ref.read(hideCompressProvider.notifier).set(value);
                  },
                ),
            ],
          ),
          const LanSettingsSection(),
          SettingsSectionCard(
            title: l10n.transferSectionTitle,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  l10n.transferSettingsHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              _NumberTile(
                key: const Key('settings-upload-concurrency'),
                icon: Icons.upload_outlined,
                title: l10n.uploadConcurrencyTitle,
                subtitle: l10n.uploadConcurrencyHint,
                value: transfer.uploadConcurrency,
                values: _range(
                  TransferSettings.minConcurrency,
                  TransferSettings.maxConcurrency,
                ),
                onChanged: (value) => transferController.apply(
                  (current) => current.copyWith(uploadConcurrency: value),
                ),
              ),
              _NumberTile(
                key: const Key('settings-download-concurrency'),
                icon: Icons.download_outlined,
                title: l10n.downloadConcurrencyTitle,
                subtitle: l10n.downloadConcurrencyHint,
                value: transfer.downloadConcurrency,
                values: _range(
                  TransferSettings.minConcurrency,
                  TransferSettings.maxConcurrency,
                ),
                onChanged: (value) => transferController.apply(
                  (current) => current.copyWith(downloadConcurrency: value),
                ),
              ),
              _NumberTile(
                key: const Key('settings-segment-size'),
                icon: Icons.straighten,
                title: l10n.segmentSizeTitle,
                subtitle: l10n.segmentSizeHint,
                value: transfer.segmentSizeBytes,
                values: TransferSettings.segmentSizeChoices,
                format: (bytes) => bytes <= 0
                    ? l10n.segmentSizeOff
                    : TransferSettings.formatSegmentSize(bytes),
                onChanged: (value) => transferController.apply(
                  (current) => current.copyWith(segmentSizeBytes: value),
                ),
              ),
              _NumberTile(
                key: const Key('settings-segment-concurrency'),
                icon: Icons.multiline_chart,
                title: l10n.segmentConcurrencyTitle,
                // 不分段时这一项没有意义，灰掉并说清楚原因，别让人以为改了没生效。
                subtitle: transfer.segmentEnabled
                    ? l10n.segmentConcurrencyHint
                    : l10n.segmentConcurrencyDisabledHint,
                enabled: transfer.segmentEnabled,
                value: transfer.segmentConcurrency,
                values: _range(
                  TransferSettings.minSegmentConcurrency,
                  TransferSettings.maxSegmentConcurrency,
                ),
                onChanged: (value) => transferController.apply(
                  (current) => current.copyWith(segmentConcurrency: value),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  // 上传按文件并行（每文件一条连接），下载按段并行（单文件
                  // 最多 N 条）。两者不会同时占满，加起来就是峰值上界。
                  l10n.transferConnectionSummary(
                    transfer.uploadConcurrency +
                        (transfer.segmentEnabled
                            ? transfer.segmentConcurrency
                            : 0),
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          SettingsSectionCard(
            title: l10n.syncSectionTitle,
            children: [
              SwitchListTile(
                key: const Key('settings-keep-deleted-toggle'),
                secondary: const Icon(Icons.delete_sweep_outlined),
                title: Text(l10n.syncKeepDeletedTitle),
                subtitle: Text(l10n.syncKeepDeletedHint),
                value: keepDeleted,
                onChanged: (value) {
                  AppLogger.instance.info('ui', 'settings.keepDeleted', {
                    'enabled': value,
                  });
                  ref.read(keepDeletedProvider.notifier).set(value);
                },
              ),
            ],
          ),
          SettingsSectionCard(
            title: l10n.networkSectionTitle,
            children: [
              SwitchListTile(
                key: const Key('settings-proxy-toggle'),
                secondary: const Icon(Icons.lan_outlined),
                title: Text(l10n.proxySwitchTitle),
                subtitle: Text(
                  !proxyEnabled
                      ? l10n.proxySwitchOff
                      : proxy.active
                      ? l10n.proxySwitchOn(proxy.endpoint ?? '')
                      : proxy.autoConfigUrl != null
                      ? l10n.proxySwitchPac(proxy.autoConfigUrl!)
                      : Platform.isWindows
                      ? l10n.proxySwitchNone
                      : l10n.proxySwitchUnsupported,
                ),
                value: proxyEnabled,
                onChanged: (value) {
                  AppLogger.instance.info('ui', 'settings.systemProxy', {
                    'enabled': value,
                  });
                  proxyController.set(value);
                },
              ),
            ],
          ),
          SettingsSectionCard(
            title: l10n.logSectionTitle,
            children: [
              SwitchListTile(
                key: const Key('settings-log-toggle'),
                secondary: const Icon(Icons.receipt_long_outlined),
                title: Text(l10n.logSwitchTitle),
                subtitle: Text(
                  logEnabled
                      ? l10n.logSwitchOn(
                          AppLogger.instance.logFilePath ?? '(未初始化)',
                        )
                      : l10n.logSwitchOff,
                ),
                value: logEnabled,
                onChanged: (value) => logController.set(value),
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(l10n.exportLogs),
                enabled: logEnabled,
                onTap: () async {
                  AppLogger.instance.info('ui', 'settings.exportLogs', {
                    'file': AppLogger.instance.logFilePath ?? '',
                  });
                  final path = await AppLogger.instance.export();
                  if (!context.mounted) {
                    return;
                  }
                  // 导出结果带着落盘路径，用户得知道文件去哪了，所以走对话框。
                  showAppAlert(
                    context,
                    path == null
                        ? l10n.exportLogsEmpty
                        : l10n.logExported(path),
                    kind: path == null
                        ? AppAlertKind.warning
                        : AppAlertKind.info,
                  );
                },
              ),
            ],
          ),
          SettingsSectionCard(
            title: l10n.about,
            children: [
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.aboutVersion),
                subtitle: Text(AppInfo.displayVersion),
              ),
              ListTile(
                leading: const Icon(Icons.gavel_outlined),
                title: Text(l10n.openSourceLicenses),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: l10n.appTitle,
                  applicationVersion: AppInfo.displayVersion,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

List<int> _range(int min, int max) => [
  for (var value = min; value <= max; value++) value,
];

/// 数值型设置项：右侧一个下拉，改完立刻持久化。
class _NumberTile extends StatelessWidget {
  const _NumberTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.values,
    required this.onChanged,
    this.format,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final int value;
  final List<int> values;
  final String Function(int value)? format;
  final ValueChanged<int> onChanged;

  /// 置灰时只显示当前值，不给下拉——用于「这一项现在不生效」的场景。
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    // 当前值不在候选里（手改过数据库）时也要能显示出来，否则下拉会抛断言。
    final options = values.contains(value)
        ? values
        : ([...values, value]..sort());
    return ListTile(
      enabled: enabled,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: enabled
          ? DropdownButton<int>(
              value: value,
              underline: const SizedBox.shrink(),
              items: [
                for (final option in options)
                  DropdownMenuItem(
                    value: option,
                    child: Text(format?.call(option) ?? '$option'),
                  ),
              ],
              onChanged: (next) {
                if (next != null && next != value) onChanged(next);
              },
            )
          : Text(format?.call(value) ?? '$value'),
    );
  }
}
