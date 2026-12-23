# 目标

## 一句话

**全部用 MoonBit 实现，先做到 MediaInfo 最新版的全部功能，再超越它。以 mooncakes 包发布。**

## 定位

- 一个 mooncakes 包：`MaoDingA/moodiainfo`，`moon add` 就能用。不依附任何具体产品。
- 面向需要读媒体技术元数据的 MoonBit 项目——影视后期的交付检查、素材管理、网页拖拽预检。

## 三条硬约束

1. **纯 MoonBit。** 不链 C 库，不 FFI 到 libmediainfo 或 FFmpeg，不调外部二进制（不 shell 出去调 mediainfo）。原生、wasm、JS 三个宿主同一份代码。
2. **对齐 MediaInfo 最新版是基线。** 基线版本钉 **MediaInfo 26.12**（2026-12-17 发布）。它报得出的每项信息，这里都要报得出；以它的输出为对照做差分，量覆盖率。
3. **自己的标准。** 公开 API 和输出格式（含 JSON）都自己设计，不照搬 MediaInfo 的字段名和结构。MediaInfo 的字段名只在差分测试的对照表里出现，不进公开 API。

## 基线：MediaInfo 26.12 的「全部功能」

七类。每类建一张对照表（M0.5 落成仓库里的清单文件，以官方文档和源码为准，下表是大类不是细目）：

| 类 | 范围 |
|---|---|
| 容器 | QuickTime/MP4/3GP、Matroska/WebM、AVI、Ogg 系、WAV/BWF、MXF、GXF、LXF、MPEG-TS/M2TS、MPEG-PS/VOB、ASF/WMV、FLV、RealMedia、AIFF、CAF、FLAC、MP3、AAC/ADTS、AC-3/E-AC-3/DTS/TrueHD 裸流、WebP、DPX、IVF、Y4M、Blu-ray 目录（BDMV）、DVD 目录（VIDEO_TS）、DVD-VR、WTV 等 |
| 视频编码 | MPEG-1/2/4、H.264、H.265、H.266、VP8/9/10、AV1、ProRes、DNxHD/HR、VC-3、CineForm、JPEG/MJPEG/PNG、Theora、Dirac、FFV1、VC-1、RealVideo、AVS 系、无压缩等——含码流头解析：profile/level、参考帧、位深、色度采样、VUI 色彩、HDR（HDR10 / HDR10+ / Dolby Vision / HLG）、x264/x265 SEI 里的编码参数 |
| 音频编码 | AAC、AC-3、E-AC-3、DTS 系、MLP/TrueHD、Opus、Vorbis、FLAC、MP1/2/3、PCM/LPCM、ALAC、WMA、RealAudio、AMR、WavPack、APE、DSD 等——含码流头解析：采样率、声道布局、位深、码率模式 |
| 字幕 | SRT、SSA/ASS、PGS、VobSub、DVB 字幕、Teletext、CC（EIA-608/708）、TTXT、WebVTT、QuickTime Text |
| 章节 | QuickTime、Matroska、Nero、DVD/BD 播放列表 |
| 标签 | ID3v1/v2、APE、Vorbis Comments、iTunes/QuickTime、ASF、RIFF INFO、BWF bext/iXML、MXF 元数据、IPTC、XMP |
| 输出与接口 | 文本、HTML、XML、JSON、CSV（字段名和结构自己定）；外部标准输出：PBCore、EBUCore、FIMS、NISO Z39.87、reVTMD、MPEG-7（按标准原文）；元素级追踪（MediaTrace 那种能力，结构自己定）；自定义模板；字段名多语言；库 API；CLI 主要选项对应的能力（`--Inform`、`--Output`、`--Language`、`--ParseSpeed`、`--Full`） |

此外还有**要读数据区才能得出的派生量**：总时长、总码率（TS/PS 等头部没有码率的容器要扫包）、包数、帧率模式（CFR/VFR）、末帧时长。这些是解析，不是解码。

## 怎么量「全部」

- **对照清单**：MediaInfo 26.12 的格式表、字段表、输出表各一张，进仓库，做完一项勾一项。
- **差分测试**：oracle 是 MediaInfo 26.12 CLI 的 JSON 输出。对照表（它的字段名 ↔ 我们的字段名）只放在测试工装里。同一语料两边跑，逐字段比：相等，或登记差异原因。语料 = FFmpeg FATE 公开样本 + Apple / Netflix 公开流 + 真实交付文件。
- **覆盖率是唯一进度数字**：相等的字段数 ÷ 总字段数。不说「差不多了」。

## 超越：MediaInfo 没有的

1. **零依赖的库。** MediaInfo 是 C++，别的语言要用只能 shell 出去调 CLI 或写绑定；这里是一个 mooncakes 包，原生、wasm、JS 直接加载。
2. **一份代码三个宿主**：原生 C、wasm（网页拖拽预检，不上传）、JS（Node / 脚本）。
3. **`probe(reader)`**：reader 是接口——文件、内存、HTTP range。moov 在文件尾、MKV 的 Tags / Cues / Attachments 在文件尾都能读，NAS 或云上的素材不下载整文件就能预检。
4. **交付规范检查**：一份可编辑的规范（ProRes 422 HQ、1920×1080、25fps、起始 TC 10:00:00:00、48kHz、立体声），逐文件给 pass / fail。
5. **结构化类型 + 自己的输出标准**：公开 API 是 MoonBit 类型，不是字符串 dump；JSON / XML 等输出按自己的 schema，稳定、带版本号。
6. **批量**：目录递归、并行、一条命令一份报告。

## 不做的

解码、转码、播放、要解码才能做的检查（黑场、静音、LUFS 响度、画质评分）。MediaInfo 也不做这些，不冲突。

## 里程碑

| | 内容 |
|---|---|
| M0 | 容器识别——**已完** |
| M0.5 | 对照清单 + 差分测试工装 |
| M1 | QuickTime/MP4 全量：盒子树、轨道、编码 profile、尺寸 / 帧率 / 帧数 / VFR、时间码、色彩 / HDR / DV、章节、标签 |
| M2 | Matroska/WebM 全量：轨道、章节、标签、附件、菜单 |
| M3 | 音频文件族全量：WAV/BWF、FLAC、MP3/ID3、AAC/ADTS、AC-3/E-AC-3/DTS/TrueHD、AIFF、CAF、WavPack、APE、DSD |
| M4 | 广播电视：MXF/GXF/LXF、MPEG-TS/M2TS（PSI/PMT、字幕、连续计数）、PS/VOB、BDMV / VIDEO_TS 目录 |
| M5 | 其余容器、其余编码、其余标签、全部输出格式 |
| M6 | 库 API 三宿主 + CLI |
| M7 | 超越项（可叠在 M3 之后开，只依赖已到 100% 的格式） |
| 1.0 | 发 mooncakes.io |

## 成功的样子

- 差分测试里，MediaInfo 26.12 的每个字段要么相等、要么有登记的差异原因，没有「没读到」。
- 发布到 mooncakes.io，`moon add MaoDingA/moodiainfo` 就能用；三个宿主各有一个能跑的最小示例。

## 两条提醒

- **「只读文件头」要改口。** moov 在文件尾、x264 的编码参数在 mdat 的 SEI 里、TS 的码率要扫包、MKV 的标签常在文件尾——都要求 seek 和扫数据区。还是不解码，但 README 的「读文件头」到时候要改成「读元数据，不解码媒体」。
- **「最新版」是移动靶。** 基线钉 26.12；MediaInfo 每出一个大版本，对照清单 diff 一次，新增项排进里程碑。
