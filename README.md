# QBackup

跨平台备份软件（Android 7.1+ / Windows 10+ x64）：WebDAV 同步/复制、压缩备份（`archive` 4.7.1）、局域网传输、加密与校验。

## 文档

- [详细设计文档](docs/跨平台备份软件详细设计文档.md)
- [分阶段开发计划](docs/分阶段开发计划.md)

## 开发方式（仅 CI）

本项目不在本地构建、不跑单元测试、不做项目分析。每次变更：

```bash
git add -A && git commit -m "模块: 变更摘要" && git push
gh workflow run "项目分析"
gh workflow run "单元测试"
gh workflow run "构建 Windows x64 ZIP"
gh workflow run "构建 Android arm64-v8a APK"
gh workflow run "构建 Android armeabi-v7a APK"
```

`gh run watch <runId> --exit-status` 跟踪进度；成功后 `gh run download <runId> -D D:/Download/<name>`，失败用 `gh run view <runId> --log-failed` 定位。产物仅保留 1 天。详见设计文档 §13.5。

## 目录

```
lib/            Flutter 应用（分层：app/core/domain/data/features）
android/        Android 壳（rclone 可执行放在 jniLibs，legacy packaging）
windows/        Windows 壳（rclone.exe 放在 windows/runtime）
lib_rclone-1.76.0/  嵌入的 rclone 源码（由 CI 构建，不入库产物）
tool/           CI 构建脚本
.github/workflows/  5 个手动触发工作流
docs/           设计文档与开发计划
```
