# MoodiaInfo

纯 MoonBit 写的媒体文件技术信息读取库。它读文件头，报告容器、轨道、编码和时间信息。它不解码，不转码，不依赖 FFmpeg。

它面向需要读媒体技术元数据的 MoonBit 项目：影视后期的交付检查、素材管理、网页拖拽预检——拿到一批素材或成片，先确认每个文件的封装、编码、分辨率、帧率和起始时间码。

## 目标

四条硬约束：

1. **全部用 MoonBit 实现**——不链 C 库、不 FFI 到 libmediainfo 或 FFmpeg、不调外部二进制；原生 / wasm / JS 三个宿主一份代码，作为 mooncakes 包发布。
2. **先做到 MediaInfo 最新版的全部功能**——基线钉 MediaInfo 26.12（2026-12-17），以它的输出为对照做差分测试，量覆盖率。
3. **剩下的就是超越**——零依赖库、wasm 网页预检、HTTP range 不下载整文件、交付规范检查、结构化类型、批量并行报告。
4. **只产出事实**——只读取、只产出数据，不建议、不评分、不下结论；规范检查的 pass / fail 是对着给定规范机械比对。

API 和输出格式（含 JSON）都是自己定的标准，不照搬 MediaInfo 的字段名；对照表只在差分测试的工装里。

1.0 的门槛是**识别全部容器 ＋ 核心格式 100% 对齐**，长尾格式进 1.x 持续追、覆盖率照算。终局是一个以**交付规范库**为核心的生态：库是真相，schema 是契约，规范库是大家共同维护的交付标准。

## 状态

项目在开发初期，还没有发布到 mooncakes.io。

| 能力 | 状态 |
|---|---|
| 识别容器类型：MP4、QuickTime、M4A、HEIC、AVIF、Matroska、WebM、AVI、WAV、MXF、MPEG-TS、M2TS、Ogg、FLAC、MP3、AIFF、CAF 等 | 已实现 |
| 读每条轨道的技术参数 | 未开始 |
| 读时间码轨和色彩信息 | 未开始 |
| 批量扫描，输出文本、JSON、CSV 报告 | 未开始 |

## 识别容器类型

把文件开头的字节交给 `sniff`，它返回一个 `Container`：

```moonbit
import "MaoDingA/moodiainfo"

// head 是文件开头的字节
let container = @moodiainfo.sniff(head)
println(container.label()) // 例如 "MP4"
```

`sniff` 只读文件开头，传 64 KiB 时结果最可靠。数据不够或认不出时，它返回 `Unknown`，不会越界。

## 从源码运行

需要 MoonBit 工具链。开发环境是 moon 0.1.20261218 和 moonc 1.0.0-rc3。

```bash
moon check --deny-warn
moon test --target all
moon run cmd/main --target native -- a.mp4 b.wav
```

命令行对每个文件打印容器名称：

```
a.mp4: MP4
b.wav: WAV
```

有文件读不了时，错误信息写到标准错误，退出码是 1。

## 目录

| 路径 | 内容 |
|---|---|
| `container.mbt` | `Container` 是容器类型，`label` 给出名称 |
| `sniff.mbt` | `sniff` 按文件头识别容器 |
| `sniff_test.mbt` | `sniff` 的测试 |
| `cmd/main` | 命令行入口 |

## 参与

规矩在 [AGENTS.md](AGENTS.md)：纯 MoonBit，提交前过官方 skill 校验。

## 参考说明

功能面对标 [MediaInfo](https://github.com/MediaArea/MediaInfo)（MediaInfoLib），基线版本 26.12。

- 原项目许可证：BSD-2-Clause，允许以 Apache-2.0 再许可。
- 参考范围：以它的输出为对照做差分测试、量覆盖率；不拷贝其源代码，全部代码为 MoonBit 原创实现，输出的字段名和结构自定。
- 本项目许可证：Apache-2.0。

## 许可证

Apache-2.0
