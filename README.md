# MoodiaInfo

MoodiaInfo 是一个用纯 MoonBit 写的媒体文件信息读取库。它只读元数据，不解码媒体，也不依赖 FFmpeg。

可从 Mooncakes 安装 [MaoDingA/moodiainfo](https://mooncakes.io/docs/MaoDingA/moodiainfo)。

## 能读什么

MP4、MOV、M4A、M4V、3GP 这一族可以读出时长、码率、容器品牌，以及每条轨道的编码、分辨率、帧率、色彩描述（H.273 整数码；规范简称由 `standards` / `i18n` / `template` 子包在输出层给出）、旋转、采样率、声道数、位深、采样数，还有时间码轨、章节和标签。

Matroska、WebM、AVI、WAV、BWF、FLAC、MP3、ADTS、AC-3、E-AC-3、AIFF、CAF、Ogg、MPEG-PS、MPEG-TS、M2TS、MXF、ASF（WMA、WMV）、RealMedia、FLV、DPX、IVF、Y4M、GXF、**LXF**、**WTV**、DTS、TrueHD、AU，以及 MPEG-1/2 视频和 MPEG-4 Visual 裸流，也都能读出轨道与基本参数。载荷级事实（帧数、时长、码率、采样数）按容器走有界扫描取得，取不到的留空、不猜。章节和标签按各容器自己的写法读取（iTunes、ID3、Vorbis 注释等）。

视频编码能认出 H.264、H.265、AV1、VP8、VP9、MPEG-1/2/4、ProRes、DNxHD / VC-3、Theora、FFV1、VC-1、VVC、DV 等，音频编码能认出 AAC、MP1/2/3、AC-3、E-AC-3、DTS、TrueHD、FLAC、Opus、Vorbis、ALAC、WMA、PCM（`pcm_s16le` / `pcm_s24le` / `pcm_s32le` / `pcm_f32le` / `pcm_f64le`）等。

HEIF（含 HEIC）、AVIF 和 JPEG 2000 目前只按文件头识别容器。
JPEG 2000 同时认 JP2 签名盒（`00 00 00 0C 6A 50 20 20 0D 0A 87 0A`）与原始码流（`FF 4F FF 51`）。独立的 SubRip（`.srt`）/ ASS（`.ass`）/ WebVTT（`.vtt`）字幕文件也只识别为容器（不出轨）；字幕内容经 `captions` 子包读取。
裸 TrueHD（`.thd`）的采样率与声道数取 major sync（ratebits；主呈现 5 位声道图按组求和）；Matroska 内的 TrueHD 走容器元数据。
IVF 的视频轨码率按文件大小（含 32 字节文件头与各帧的 12 字节帧头）折算，对照工具按去帧头的流字节数报，两者相差帧头开销；ASF 的音频轨码率取 WAVEFORMATEX 声明的平均字节率（WAV / BWF 的轨码率仍按实际数据载荷算）。

报告结构是 Schema 1.7（`schema/report.schema.json`，`schema_version = "1.7"`；1.0 冻结，1.1–1.7 **只新增可选键**（`T?`、缺证省略键、进 `properties` 不进 `required`），消费方按「未知键忽略」即兼容；**值变化**：GXF 时间码轨 `kind` 自 1.4 起为 `timecode`，此前 `data`）：含 `is_streamable`（moov 在 mdat 前）、文件与各轨的 `created` / `modified`（Unix 秒）、容器 `profile`、视频轨的 `profile` / `level` / `tier`，以及视频轨 `color`（H.273 四元组：primaries / transfer / matrix / range）；取不到的键缺省 null。1.1–1.4 新增的可选键按版次：1.1 的 `ref_frames` / `matrix_default` / `stream_size` 等；1.2 的 ISO BMFF 容器层（轨 `default` / `alternate_group` / `stream_size`，Report 的 `header_size` / `data_size` / `footer_size` / `stream_size`）；1.3 的码流层与 Matroska（`aac_object_type` / `sbr` / `bitrate_mode` / `encoder` / `cabac` / `forced` / `container_version`）；1.4 的 MPEG-2 首 GOP（`mpeg2_gop_timecode` / `mpeg2_first_gop_closed`）；1.5 的 MPEG-1/2 `vbv_buffer_size`（VBV 缓冲区字节数）与 AC-3 `ac3_service_kind`（bsmod 服务类型）；1.6 的 MPEG-2 `mpeg2_gop_length` / `mpeg2_b_frames`（图像头扫描的 GOP 长度与 B 帧标志）；1.7 的 AVC/HEVC `stored_width` / `stored_height`（编码尺寸，仅裁剪时）、MXF `mxf_wrapping`、MPEG-PS `first_packet_order`。变更日志见 `CHANGELOG.md`。

## 子包

媒体文件之外的能力按子包拆分，每个子包都有自己的 README 与 `.mbti` 接口清单：

| 子包 | 做什么 | 目标 |
|---|---|---|
| `MaoDingA/moodiainfo/file` | 本地文件读取器：按需定位读，不把整个文件读进内存 | 原生 |
| `MaoDingA/moodiainfo/http` | HTTP Range 读取器（RFC 9110 §14）：宿主注入传输层，纯 MoonBit 零 FFI | 全部 |
| `MaoDingA/moodiainfo/dir` | 目录类格式识别与元数据摘要：BDMV / DVD-Video / Panasonic P2 / Sony XDCAM | 全部 |
| `MaoDingA/moodiainfo/tags` | 长尾标签块只读解析：ID3v1 / ID3v2.2–2.4 / APEv2 / Lyrics3 / VorbisComment | 全部 |
| `MaoDingA/moodiainfo/standards` | 把 `Report` 映射成六种外部标准的 XML：PBCore / EBUCore / FIMS / NISO-MIX / reVTMD / MPEG-7 | 全部 |
| `MaoDingA/moodiainfo/i18n` | 中英文文本报告（`--lang`） | 全部 |
| `MaoDingA/moodiainfo/template` | 自定义输出模板（`--template` / `--template-file`） | 全部 |
| `MaoDingA/moodiainfo/trace` | 元素级结构追踪：ISO BMFF / RIFF / EBML / FLAC / MPEG-TS / M2TS / MXF / Ogg / ASF / FLV / RealMedia 的偏移与大小树 | 全部 |
| `MaoDingA/moodiainfo/spec` | 交付规范核对、两文件报告对比、目录批量清点 | 全部 |
| `MaoDingA/moodiainfo/camera` | 统一各家相机的拍摄参数 | 全部 |
| `MaoDingA/moodiainfo/captions` | 读取字幕与章节内容 | 全部 |
| `MaoDingA/moodiainfo/timeline` | 读取剪辑工程文件（FCPXML / FCP7 XML / OTIO） | 全部 |
| `MaoDingA/moodiainfo/mhl` | 核对交付包的哈希清单（纯 MoonBit 哈希引擎） | 全部 |
| `MaoDingA/moodiainfo/web_wasm` | 浏览器端桥接核心（页缓存按需取字节，文件不上传） | wasm |
| `MaoDingA/moodiainfo/codecs` | 长尾音频编码与字幕流的独立只读解析：WavPack / Monkey's Audio / DSF / DSDIFF / AMR / PGS .sup / VobSub .idx（同步纯函数，四目标含 wasm-gc；未接入主报告 `Report` 与 CLI） | 全部 |

`trace` 与 `standards` 只到元素级 / 映射级：`trace` 不解码 Essence、不解析 TS 的 PSI 表与 MXF 的 Header Metadata 内部，MPEG-PS / AIFF / CAF / DPX（容器层读定长头出 1 条 `dpx` 视频轨，trace 层按元素级）/ GXF / LXF / WTV / 裸流 / 光盘镜像按 `unknown` 返回；`standards` 中 MPEG-7 没有色彩元素、用注释节点如实记，EBUCore / FIMS / reVTMD 的 schema 站点不可达时走通用技术属性扩展点，README 逐项标明把握。

## 怎么用

库的入口是 `probe(reader)`：传入一个随机读取器，得到一份 `Report`。读取器有本地文件、内存字节和 HTTP Range 三种。

- [原生示例：读取视频分辨率](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/resolution)
- [Wasm 宿主示例](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/wasm_host)
- [JS 宿主示例](https://github.com/MaoDingA/moodiainfo/tree/main/src/examples/js_host)

### 命令行

`moon run src/cmd/main --target native -- <选项> <文件>...`（仅原生目标）。`--help` / `-h` 打印完整中文帮助，退出码 0、不读文件；`--` 之后的 `--help` 仍是文件路径。

| 选项 | 做什么 |
|---|---|
| `<文件>...` | 逐个打印中文媒体报告 |
| `--json <文件>` | 只输出 JSON 报告（Schema 1.7） |
| `--Output=JSON\|CSV\|HTML\|XML` | 对应格式的报告 |
| `--Inform=<字段清单>` / `--Full` | 字段清单 / 全字段 |
| `--Language=<en\|zh>` / `--ParseSpeed` | 显示语言 / 解析速度档（兼容常见工具的开关名） |
| `--disc <目录>` | 识别 Blu-ray / DVD-Video 盘目录（文本；加 `--json` 为 JSON） |
| `--standard=<pbcore\|ebucore\|fims\|niso-mix\|revtmd\|mpeg7>` | 外部标准 XML（`standards` 子包） |
| `--lang=<en\|zh>` | 多语言文本报告（`i18n` 子包；与 `--Language` 的区别是标签与节标题都翻译） |
| `--template=<节;模板>` / `--template-file=<路径>` | 自定义模板（`template` 子包；语法错退出码 2） |
| `--trace [--trace-format=text\|json] [--trace-depth=1..64] [--trace-max-nodes=1..1000000] [--trace-max-bytes=1..1099511627776]` | 元素级结构追踪（`trace` 子包） |
| `--spec=<规范 JSON> <文件>...` | 按交付规范逐条核对（全部通过退出码 0，任一未通过 1；`specs/` 内置 5 份，格式见 `schema/delivery-spec.schema.json`） |
| `--compare a.mp4 b.mp4` | 对比两份报告的字段差异 |
| `--batch dir/` | 盘点一个目录里各文件的容器与编码 |

四组输出模式（`--standard` / `--lang` / `--template` / `--trace`）两两互斥，也不与 `--Output` / `--Inform` / `--Language` / `--ParseSpeed` / `--Full` / `--spec` / `--compare` / `--batch` / `--json` / `--disc` 共用；冲突、缺值、取值非法都是退出码 2，文件读不了是 1。选项名与取值大小写不敏感，`--opt=v` 与 `--opt v` 等价。

### 网页预检工作台

本地还有一套网页拖拽预检工作台：`bash web/build_wasm.sh && node web/serve.mjs` 后在浏览器里拖入文件即可查看参数、核对规范、比对与盘点，文件不上传。

## 对照与边界

`tests/oracle/` 下有一套逐字段对照工装（基线版本 26.12，字段名只出现在该目录、不进公开 API，说明见 `tests/oracle/README.md`）。默认 14 份语料核心表 533/546、长尾 177/363，扩展 37 份语料核心表 786/861、长尾 239/687（相等 ÷ 可验证，只算映射表里 map / pending 的行；0 格变差逐批推进）。按对照工具 26.12 官方 **1825 个参数条目**逐条计（按（流类型, 参数名）数）：等值对齐 **73**、有差异已登记 **17**、缺证或待接 **99**、无样本未验证 **5**、无规则或按设计不比对 **1631**（其中语料出现但未登记 **0**；五类之和 1825 = 被规则覆盖 263 + 没规则 1562；映射规则 385 = map 198 + pending 24 + out_of_scope 163）。有意差异登记在 `tests/oracle/KNOWN_DIFFERENCES.md`，取不到的事实一律留空、不补默认值、不猜。

## 许可证

Apache-2.0
