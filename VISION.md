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

## 1.0 的门槛（2026-12-23 定）

「全部功能」是终点，不是 1.0 的门槛。版本这样切：

- **1.0 ＝ 识别全部容器 ＋ 核心格式 100% 对齐。** 核心格式是影视后期和交付真会碰到的：QuickTime/MP4/MOV（ProRes、H.264/AVC、H.265/HEVC、DNxHD、无压缩、时间码轨、章节、色彩 / HDR）、Matroska/WebM（VP9、AV1、Opus、Vorbis）、MXF（OP1a / XDCAM）、MPEG-TS/M2TS/PS、AVI、WAV/BWF（bext / iXML）、FLAC、MP3/ID3、AAC/ADTS、AC-3/E-AC-3、AIFF、CAF。输出是文本 / JSON / CSV / HTML / XML 自家 schema，库 API 三宿主，CLI。
- **1.x ＝ 长尾持续追。** RealMedia、ASF/WMV、FLV、Ogg 系、GXF/LXF、DPX/IVF/Y4M/WebP、BDMV/VIDEO_TS/DVD-VR/WTV，其余编码，其余标签，外部标准输出（PBCore / EBUCore / FIMS / NISO Z39.87 / reVTMD / MPEG-7），元素级追踪，自定义模板，多语言字段名。覆盖率照算、每版公布，直到全表 100%。

写下来免得忘：切法的好处是早有人用、早有反馈；代价是 1.0 一发 schema 就得稳，改 API 得走版本号。

## 基线：MediaInfo 26.12 的「全部功能」

七类。每类一张对照表，分「核心」和「长尾」两张（M0.5 落成仓库里的清单文件，以官方文档和源码为准，下表是大类不是细目）：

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

## API 的形状（2026-12-23 定；1.0 前可改，1.0 冻结）

- **入口一个：`probe(reader) → Report`。** reader 是接口——`length()` 加 `read(at, len)`；文件、内存、HTTP range 三个实现。moov 在文件尾、MKV 的标签在尾巴，全靠它。
- **解析器是纯函数**：字节进、类型出，不碰 I/O；每个容器一个解析器，单测不依赖文件系统。
- **reader 接口 async，解析器同步**（MoonBit 的 fs、wasm 的 fetch 都是 async）。
- **单位显式**：帧率、时长、timescale 用有理数（30000/1001 不糊成 29.97），偏移用 Int64；不做浮点近似，不四舍五入。
- **轨道是类型不是字典**：VideoTrack / AudioTrack / SubtitleTrack / DataTrack / TimecodeTrack / ChapterTrack；读不到的字段是 Option，不是空串。
- **输出是格式不是结构**：JSON / CSV / HTML / XML 按自家 schema，带 `schema_version`；MediaInfo 字段名只在 `tests/` 的对照表里。
- **版本**：mooncakes 语义化版本；0.x 不稳，1.0 冻结 schema，之后改 API 走大版本。

## 怎么量「全部」

- **对照清单**：核心、长尾各一张，进仓库，做完一项勾一项。
- **差分测试**：oracle 是 MediaInfo 26.12 CLI 的 JSON 输出。对照表（它的字段名 ↔ 我们的字段名）只放在测试工装里。同一语料两边跑，逐字段比：相等，或登记差异原因。语料 = FFmpeg FATE 公开样本 + Apple / Netflix 公开流 + 公司真实交付文件。
- **覆盖率是唯一进度数字**：相等的字段数 ÷ 总字段数。1.0 的门槛是核心表 100%，之后每版公布全表覆盖率。不说「差不多了」。

## 超越：MediaInfo 没有的

按优先级：

1. **交付规范检查**（1.0 后第一个大项）：规范是一份 JSON 文件（ProRes 422 HQ、1920×1080、25fps、起始 TC 10:00:00:00、48kHz、立体声），对一个目录逐文件给 pass / fail。规范文件攒起来就是规范库。用 JSON 不用 YAML：core 库有 JSON，YAML 要拖依赖。
2. **reader 接口**：HTTP range 不下载整文件就能预检，NAS 或云上的素材直接看。接口 M1 就有，这里是它的场景。
3. **网页拖拽预检**：wasm 一份代码，文件不上传。
4. **批量**：目录递归、并行、一条命令一份报告。

底下两条是属性不是功能：零依赖的库（原生 / wasm / JS 直接加载），一份代码三个宿主。

## 不做的

解码、转码、播放、要解码才能做的检查（黑场、静音、LUFS 响度、画质评分）。MediaInfo 也不做这些，不冲突。

## 里程碑

| | 内容 |
|---|---|
| M0 | 容器识别——**已完** |
| M0.5 | oracle：装 MediaInfo 26.12、建语料、核心 / 长尾两张对照表、差分工装跑通 |
| M1 | QuickTime/MP4 全量 ＋ reader 接口（文件 / 内存实现） |
| M2 | Matroska/WebM 全量 |
| M3 | 音频文件族全量 |
| M4 | 广播电视：MXF、MPEG-TS/M2TS、PS/VOB |
| M5 | 识别补齐到全表、自家输出格式、HTTP range reader、库 API 三宿主、CLI |
| **1.0** | 核心表 100%，发 mooncakes，schema 冻结 |
| M6 | 交付规范检查（规范 JSON、pass/fail、规范库） |
| M7 | 网页拖拽预检、批量报告 |
| 1.x | 长尾持续追，每版公布全表覆盖率，直到 100% |

## 成功的样子

- 1.0：语料上核心格式每个字段要么相等、要么有登记的差异原因；`moon add MaoDingA/moodiainfo` 就能用，三个宿主各有一个能跑的最小示例。
- 1.x：全表覆盖率 100%，MediaInfo 26.12 的每个字段都对得上。
- 超越：一份规范 JSON 对一个目录出 pass / fail；网页拖一个文件，不出浏览器就看到技术底细。

## 三条提醒

- **「只读文件头」要改口。** moov 在文件尾、x264 的编码参数在 mdat 的 SEI 里、TS 的码率要扫包、MKV 的标签常在文件尾——都要求 seek 和扫数据区。还是不解码，但 README 的「读文件头」到时候要改成「读元数据，不解码媒体」。
- **「最新版」是移动靶。** 基线钉 26.12；MediaInfo 每出一个大版本，对照清单 diff 一次，新增项排进里程碑。
- **工具链跟 latest。** 本机和 CI 都装官方 latest（官方只托管 latest 和 dev，旧版钉不了）。新版会改生成物（rc3 就把 `.mbti` 首行换了）——CI 红先 `moon info && moon fmt` 看是不是工具链变的，再怀疑代码。
