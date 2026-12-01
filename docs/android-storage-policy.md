# Android 存储权限与 Google Play 政策说明（M2-T8）

> 关联：[详细设计文档 §2.2 SAF 桥接](./跨平台备份软件详细设计文档.md)、[分阶段开发计划 M2-T8](./分阶段开发计划.md)。
> 适用版本：v1.x，Android 7.1（API 25）及以上。

## 1. 结论

Android 端的本地存储接入采用**双通道**（ADR-A2）：

| 通道 | 实现 | 适用模式 | 所需权限 |
|---|---|---|---|
| 通道 1：All files access | `dart:io` 直接读写文件系统绝对路径 | `direct` + `compress`（压缩必须） | `MANAGE_EXTERNAL_STORAGE`（API 30+，需用户在系统设置中授予） |
| 通道 2：SAF 桥 | Kotlin `SafDavServer` 将 `content://` 授权树包装为仅监听 `127.0.0.1` 的 WebDAV 服务，Dart 侧用自研 `WebDavClient` 访问 | 仅 `direct` | 目录授权（`ACTION_OPEN_DOCUMENT_TREE`），无需 All files access |

压缩模式需要文件系统绝对路径（`archive` 需按路径读取），因此**压缩模式必须使用通道 1**；用户拒绝 All files access 时，应用降级为仅支持直连模式的 SAF 通道。

## 2. Manifest 声明

`android/app/src/main/AndroidManifest.xml` 中的相关声明：

```xml
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE"
    android:maxSdkVersion="32"/>
<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE"
    android:maxSdkVersion="29"/>
<uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/>
```

- API 29 及以下：沿用 `READ/WRITE_EXTERNAL_STORAGE`（`requestLegacyExternalStorage="true"` 仅对 API 29 生效）。
- API 30 及以上：`MANAGE_EXTERNAL_STORAGE` 需运行时引导用户在系统设置中开启，声明无法直接弹窗授权。

## 3. 运行时授权流程

1. 创建/编辑任务选择"文件系统路径"时，先检查 `Environment.isExternalStorageManager()`（迁移到原生 handler 前，Dart 侧以写入探测判定）。
2. 未授权时展示说明页，提供按钮跳转系统设置：
   `Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:<appId>"))`。
3. 用户拒绝或返回后仍未授权：
   - 直连模式：提示改用 SAF 目录授权（通道 2），任务保存 SAF `treeUri`。
   - 压缩模式：任务不可保存压缩根，界面给出"压缩模式需要 All files access"说明。
4. 运行期间权限被回收：本地访问失败统一映射为 `AppError(permission)`，运行以检查点终止，UI 提供"重新授权后继续"。

## 4. Google Play 政策说明

`MANAGE_EXTERNAL_STORAGE`（All files access）属于敏感权限，Google Play 仅允许"文件管理"或"备份/恢复"等核心用途的应用申请。本应用的声明口径：

- **核心功能**：本应用是本地→WebDAV 的备份/同步工具，需要按任意用户选择的目录进行批量读取与写入，SAF 无法覆盖压缩模式的路径语义。
- **数据使用**：仅访问用户显式选择的任务根目录及其子项；不扫描、不上传与任务无关的文件；无遥测上传文件内容。
- **降级路径**：直连模式完整支持 SAF 通道，即使用户拒绝 All files access 仍可使用核心备份功能；压缩功能为可选增强。
- **上架材料**：提交时需附视频演示 All files access 的使用场景与必要性，并在商店描述中说明备份用途。

如 Play 审核拒绝 All files access 申诉，可通过功能开关隐藏压缩模式与文件系统路径入口，仅保留 SAF 通道（预留 `AppConfig.supportsAllFilesAccess` 开关位）。

## 5. 测试要点

- API 25/29（旧存储模型）与 API 30+（分区存储）各覆盖一次：授权、拒绝、授权后回收三种状态。
- SAF 授权失效（目录被删除/权限撤销）映射为 `permission` 错误并可重新选择目录。
- 权限拒绝路径下压缩任务保存被模型层校验拦截，提示语与 §3 一致。
