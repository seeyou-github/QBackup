# M0 验收记录（CI）

日期：2026-12-01
仓库：https://github.com/seeyou-github/QBackup
Flutter：3.50.1 stable / Dart 3.14.0（`material_ui` 导入）

## 结果

| 工作流 | Runner 提交 | 运行 ID | 结果 | 产物 |
|---|---|---|---|---|
| 项目分析 | `c0a71d8` | 46599348659 | ✓ | — |
| 单元测试 | `c0a71d8` | 46599355356 | ✓ | `D:\Download\unit-test\coverage-lcov\lcov.info` |
| 构建 Windows x64 ZIP | `1de7c1e` | 46598955258 | ✓ | `D:\Download\windows-x64\...\QBackup-windows-x64.zip` |
| 构建 Android arm64-v8a APK | `1de7c1e` | 46598963379 | ✓ | `D:\Download\android-arm64\...\QBackup-android-arm64-v8a.apk` |
| 构建 Android armeabi-v7a APK | `1de7c1e` | 46598970585 | ✓ | `D:\Download\android-v7a\...\QBackup-android-armeabi-v7a.apk` |

- 单元测试行覆盖率：66.96%（227/339），满足整体 ≥ 65% 的 v1 目标。
- 首次 PR 分析失败为 Flutter 3.50 的 `material.dart` 弃用信息（14 条 info），已在 `c0a71d8` 迁移为 `material_ui` 并排除 `lib/l10n/generated/**`，复跑通过。

## 产物抽查

- Windows ZIP 内含 `rclone.exe`（CI 由 `tool/build_rclone_windows.ps1` 构建）。
- APK 内含 `lib/arm64-v8a/librclone.so`（90.5MB）、`libflutter.so`、`libapp.so`；`useLegacyPackaging=true` 保证安装时解压为可执行文件。
- Android v7a 构建同样成功（产物结构一致）。

## 说明

- 三个构建运行于 `1de7c1e`（M0 首个提交）；`c0a71d8` 仅调整 import 与静态分析排除项，分析/测试已在该提交上验证。
- 后续每次变更按 §0.5 流程：push → `gh workflow run` → `gh run watch` → 成功 `gh run download` 到 `D:\Download\<name>` → 失败 `--log-failed` 修复。
