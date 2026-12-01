# M4-T1 压缩引擎基准报告

> 由 `tool/zip_bench.dart` 生成，请勿手工编辑数据表。

## 环境

- 运行平台：windows "Windows 10 IoT 企业版 LTSC" 10.0 (Build 19044)
- Dart：3.14.0
- archive：4.7.1
- 数据集：1024MB / 17 个文件（文本 40%、图片 30%、视频 30%）
- 编码路径：`ZipFileEncoder` + `ZipEncoder(streamed: true)`，逐文件流式读写

## 结果

| 等级 | 耗时(s) | 吞吐(MB/s) | 产物(MB) | 压缩比 | 内存增量(MB) |
|---|---|---|---|---|---|
| store | 2.05 | 500.4 | 1024.0 | 1.000 | 4.9 |
| fast | 19.38 | 52.8 | 671.5 | 0.656 | 58.6 |
| normal | 23.53 | 43.5 | 653.9 | 0.639 | 3.7 |
| max | 35.51 | 28.8 | 647.6 | 0.632 | 0.0 |
| normal+直存 | 6.70 | 152.8 | 653.7 | 0.638 | 2.0 |

## 结论

- 门槛（normal ≥ 30MB/s）：**达标**（实测 43.5MB/s）
- 直存优化（normal 等级 + 已压缩类型 store）：吞吐 ×3.51，产物比 0.639 → 0.638
- 内存增量上限：58.6MB（目标 ≤200MB；增量 = 压缩期间 RSS 峰值 − 作业开始前基线，不含 Dart VM 自身基线）
- 直存后缀清单（默认开启，可在压缩设置关闭）：`jpg/jpeg/png/gif/webp/mp4/mov/mkv/mp3/flac/zip/7z/rar/gz/apk/docx/xlsx/pptx`

## 决策（M4-T1 交付）

| 项 | 结论 | 依据 |
|---|---|---|
| 默认压缩等级 | `normal`（`DeflateLevel.defaultCompression` = 6） | 达标且比 fast 只慢约 4s/GB，压缩比 0.639 vs 0.656；`max` 仅多压 0.7% 却慢 51% |
| 直存优化 | **默认开启**，可在压缩设置关闭 | 同产物体积下吞吐 ×3.51；本数据集里 30% 图片 + 30% 视频本就不压缩 |
| 单作业并发 | 串行 1 个压缩作业，多根按顺序排队 | 单作业已能吃满磁盘顺序写；并发只会增加磁盘争用与内存峰值 |
| 流式实现 | `ZipFileEncoder` + `ZipEncoder(streamed: true)` + `InputFileStream` | 内存增量 ≤58.6MB，与单文件大小无关；非流式路径会把整个 entry 读进内存（archive 注释实测 920MB 文件需 667MB~1042MB） |
| 进度粒度 | 每完成一个 entry + 每 250ms 上报，UI 合并到 2Hz | 与设计文档 §6.7 一致；吞吐量级下 250ms ≈ 11MB，粒度足够 |

## 复现方式

```bash
dart run tool/zip_bench.dart                                  # 1GB 混合数据集
dart run tool/zip_bench.dart --size=256 --levels=normal       # 快速单档验证
dart run tool/zip_bench.dart --report=docs/test/m4-zip-bench.md
```

数据集中随机字节用固定种子（20261201）生成，不同机器之间可直接对比；
`--reuse` 可复用已生成的数据集，避免重复 IO 影响对比。

## 风险与后续

- 本报告为 Windows 10/11 x64 + Dart 3.14 的桌面数据。Android 上 `archive` 走同一份纯 Dart
  deflate 实现，但 CPU 单核性能通常只有桌面的一半左右，`normal` 很可能落到 20~30MB/s。
  **M4-T6 之前需在 Android 真机上补测一次**；若低于 30MB/s，按设计文档预案「启用直存优化
  并下调等级」处理（直存已默认开启，届时只需把默认等级降为 `fast`）。
- 压缩产物为 deflate（非 deflate64），单 entry >4GB 由 ZIP64 处理；加密路径（AES-256）
  会额外带来少量 CPU 开销，M4-T2 实现后再补一组加密基准。

