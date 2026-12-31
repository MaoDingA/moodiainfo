# 与 MediaInfo 26.12 的有意差异登记

本文件只登记 `tier=core` 行里**两边都有值但口径不同**（`diff`）与**我方按完整性原则留空**（`missing`）的格子。每条给出样片、双方值、依据与结论。长尾行与 `na`（MediaInfo 没报）不在此列；`pending` 为零（原三行已核清并转 `map`）。

口径原则（`report.mbt` 与各解析器注释同口径）：我方只报**文件里写明的、可完整核实的事实**；MediaInfo 由启发式、毫秒截断或对截断文件的宽松读取得出的值，不作为我方口径，差异在此登记而不是对齐。

## 一、默认语料 14 份（`tests/corpus/samples`，全为 ISO BMFF）

### diff（19 格）

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| audio_m4a.m4a | General.Format | MP4 | M4A | ftyp 主品牌 `M4A `（ISO/IEC 14496-14 音频品牌）。我方 `container.label` 按品牌给 M4A；MediaInfo 对整个 isom 家族统一写 MP4。容器名口径不同，不对齐。 |
| hevc_mp4 / fmp4_frag / fmp4_sep_moof / timecode_mov_qt / subs_mov_text / trunc_mdat / trunc_moov / h264_faststart / h264_tail（10 格） | Audio.CodecID | mp4a-40-2 | mp4a | `stsd` 采样条目的类型是 `mp4a`；`-40-2` 是 `esds` 里 DecoderConfig 的 objectTypeIndication 与 AudioSpecificConfig 的音频对象类型。我方 `codec_id` 只放采样描述类型，另两个数字是编码参数，不并入标识。 |
| fmp4_frag / fmp4_sep_moof（2 格） | General.OverallBitRate | 388504 / 388757 | 388450 / 388703 | MediaInfo 按 FileSize ÷ Duration（毫秒截断）算；我方按文件字节 × 8 ÷ 精确有理数时长算。差值来自毫秒截断。 |
| fmp4_frag / fmp4_sep_moof（2 格） | Video.BitRate | 308437 | 308441 | 同上：MediaInfo 用流大小 ÷ 截断时长，我方用样本载荷 × 8 ÷ 精确源时长。 |
| fmp4_frag / fmp4_sep_moof（2 格） | Audio.BitRate | 69000 | 69734 | MediaInfo 对分片 AAC 报 69000（流大小 ÷ 截断时长），我方按分片 `trun` 逐样本尺寸求和 × 8 ÷ 源时长得 69734。实测值不取声明值。 |
| fmp4_frag / fmp4_sep_moof（2 格） | Video.FrameRate | 24.712 | 25.000 | 分片轨的 `trun` 显式逐样本时长不全恒定（50 个样本中有短样本），MediaInfo 取平均 24.712；我方 `frame_rate` 给常见增量 25（`sampling.constant_interval=false` 另报 VFR）。两种说法都有依据：平均帧率 vs 名义帧率，不对齐。 |
| fmp4_frag / fmp4_sep_moof（2 格） | Audio.SamplingCount | 89214 | 89224 | MediaInfo 用毫秒截断后的播放时长 2.023 s × 44100 = 89214.3；我方按精确播放时长 89224/44100 × 44100 = 89224。差 10 个采样来自截断。非分片文件两者一致（88200）。 |

### missing（2 格，我方留空）

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| trunc_mdat_last_byte.mp4 | Audio.BitRate | 69734 | null | `mdat` 末字节被截，最后一个音频样本不完整。我方轨码率要求全部样本载荷可证（`iso_stbl_payload`），任一样本越界即留空，不按声明尺寸求和冒充实测。MediaInfo 按 `stsz` 声明算。完整性优先，保持留空。 |
| trunc_moov_last_byte.mp4 | General.Encoded_Application | Lavf63.1.10 | null | `moov` 末字节被截，`ilst` 的 `©too` 值 `Lavf63.1.102` 缺最后一个字符。我方不报不完整的字符串；MediaInfo 原样报截断值。保持留空。 |

## 二、扩展语料 37 份（非 ISO 容器，不入库）

载荷级事实（读数据区但不解码）已接入的容器：Matroska / WebM 的 Cluster 块头（时长 / 帧数 / 帧率模式 / 码率 / VP9 首帧档位）、MPEG-PS 的 PES 载荷（视频时长 / 帧数 / 码率、AC-3 声明码率、容器时长与码率）、MPEG-TS 的全文件扫包（视频时长 / 码率、AC-3 声明码率）、Y4M 的逐帧标记（帧数 / 时长 / 码率）、MXF 时间码轨的帧率 / 帧数 / 首帧。

### diff（核心表，71 格）

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| mp3_cbr / mp3_vbr | General.Duration、Audio.Duration、Audio.SamplingCount、Audio.BitRate、General.OverallBitRate | 1.000 s / 44100 / 128000 … | 1.045 s / 46080 / 131189 … | 我方时长含 LAME 标签的编码器延迟 / 填充（Xing/Info 帧：40 × 1152 = 46080 采样 = 1.045 s）；MediaInfo 只算 1.000 s。码率：我方按帧字节实测，MediaInfo 按 128 kbps 声明。 |
| ac3_44k1_192k.ac3、aac_lc.adts、aac_id3.adts | Audio.BitRate / SamplingCount / OverallBitRate | 192000 / 89082 / 116295 … | 191994 / 89088 / 116306 … | 我方按帧链精确计数与帧字节实测；MediaInfo 用毫秒截断时长 × 采样率、按声明码率。精确值优先，差异 ≤ ±12 bit/s 或 ≤ 6 采样。 |
| caf_f32be / caf_s16le | Duration、SamplingCount、BitRate、OverallBitRate、Audio.Format | 0.340 s / 16320 / PCM … | 1.000 s / 48000 / pcm_f32be … | 两份 CAF 的 `pakt` 帧表覆盖的采样数与 `data` 块长度不一致（ffprobe 同样报 1.000 s）：我方按 `data` ÷ 每包字节给整秒，MediaInfo 按 `pakt` 给 0.340 / 0.370 s。样本自相矛盾，不对齐。Format：我方对 PCM 按字节序 / 符号 / 位深拼名，MediaInfo 对 CAF / AIFF / MXF / GXF 只写 PCM。 |
| caf_alac.caf | Audio.BitRate | 2880 | 2848 | 我方按帧字节实测；MediaInfo 按 ALAC 帧头声明。 |
| aifc_f32be.aifc | Audio.Format | PCM | pcm_f32be | 同上 PCM 拼名口径。 |
| mpeg2_ac3_ps / vob | Audio.ID | 189-128 | 189 | PS 的私有流 `0xBD` 子流号 128 与 AC-3 流号 189：MediaInfo 拼成 `189-128`；我方 `id` 只放 PES stream_id。 |
| mpeg2_ac3_ps / vob | Video.BitRate | 1735592 / 1751523 | 1768988 | 我方 = PES 帧数据字节（ffprobe 逐包之和 442247，两份相同）× 8 ÷ 2.000 s；MediaInfo 的 StreamSize 433898 / 437881 对同内容的 PS / VOB 给不同值，口径不明，登记。 |
| h264_ac3_ts / m2ts | Video.Duration | 1.980 | 2.000 | 我方 = 排序后 PTS 跨度（1.96 s）+ 唯一帧间隔（0.04 s）；MediaInfo 不加末帧间隔。 |
| h264_ac3_ts / m2ts | Video.BitRate | 343745 / 356711 | 294652 | 我方 = 闭合 PES 帧数据字节（两份相同）× 8 ÷ 2.000 s；MediaInfo 的 StreamSize 85077 / 88286 含 TS 层开销且两份不同，登记。 |
| 13 份 MKV / WebM | Video.BitRate | 19159 / 10103 / 19438 … | 16684 / 15060 / 24812 … | 我方 = 块帧数据字节（ffprobe 逐包之和，逐份一致）× 8 ÷ 轨时长；MediaInfo 的 StreamSize 对 VP9 少算 1343 B、对 AV1 多算 619 B，口径不明，登记。 |
| vp9_opus.webm、h264_ac3_chapters.mkv | Audio.Duration | 1.008 / 2.005 | 1.021 / 2.016 | Opus 每帧样本可变，我方按块显示时间戳跨度 + 块间隔，MediaInfo 按 48384 采样反推；AC-3 我方按块时间戳（每块 1024 B ≠ 帧界 768 B，2 帧 / 块），MediaInfo 按帧数。 |
| h264_ac3_chapters.mkv | Audio.BitRate | 256000 | 256003 | 我方按块帧数据字节实测；MediaInfo 按声明。 |
| vp9_opus.webm、h264_ac3_chapters.mkv | General.OverallBitRate | 39786 / 556912 | 39785 / 556911 | ±1：毫秒截断口径差。 |
| h264_ac3_ts / m2ts、mpeg2_pcm_op1a.mxf、gxf | Video.CodecID、Audio.CodecID | 27 / 129；0D010301…-…；12 | stream_type 0x1B / 0x81, registration AC-3；06.0E.2B.34…；media_type 12 | 同一事实的两种写法：十进制 stream_type / 每 4 字节加连字符的 UL / 十进制 media_type 对我方的带前缀文本与点分 UL。 |
| mpeg2_pcm_op1a.mxf | General.OtherCount、Other.ID | 3；1-Material / 1-Source | 2；1 / 1 | MediaInfo 把 Preface 关联的 GPI 时间码（SMPTE TC）也算一条 Other 轨并给轨号加包角色；我方只从包的轨道建轨，`id` 是包内轨号。 |
| testsrc2_720x576_mpeg2_pal.gxf | Video.CodecID、Audio.CodecID、Audio.Format、Video.BitRate、Video.ScanType、Video.Width | 12 / 10；PCM；4360466；Progressive；720 | media_type 12 / 10；pcm_s16le；4000000；Interlaced；0 | GXF 媒体字段只给行数与场标记、宽度与码率要读 UMF 或码流（本版未读）；ScanType 的 Interlaced 来自场标记，MediaInfo 按序列扩展判 Progressive。 |

### missing（核心表，50 格，按原因归类）

| 原因 | 涉及样片 | MediaInfo 字段 | 我方 |
|---|---|---|---|
| TS 的总时长 / 总码率要按末 PCR 之后的字节推算（MediaInfo 的 2.003 s = PCR 跨度 1.92 s + 估算尾巴），属估算不给 | h264_ac3_ts / m2ts | General.Duration、OverallBitRate | null |
| TS 的 AC-3 一 PES 含多帧（32 PES / 63 帧），帧数与帧长要解析 PES 载荷内的同步帧链（本版未做） | h264_ac3_ts / m2ts | Audio.Duration、Audio.SamplingCount | null |
| TS 的节目级 Menu 轨是 MediaInfo 自建的合成轨 | h264_ac3_ts / m2ts | Menu.ID / Format / Duration | 无此轨 |
| Matroska 的 AC-3 块不以帧为界、Opus 每帧样本可变：采样数不从时长推算 | h264_ac3_chapters.mkv、vp9_opus.webm | Audio.SamplingCount | null |
| Matroska 的章节表是 Container.chapters 而不是轨道；MediaInfo 把它当一条 Menu 轨 | h264_ac3_chapters.mkv | Menu.@type | 无此轨 |
| MXF 的 GPI 时间码轨（SMPTE TC）本版不建轨 | mpeg2_pcm_op1a.mxf | Other.Type / Format / FrameRate / Num / Den / FirstFrame | 无此轨 |
| MXF 的视频 / 音频码率、帧数、采样数要读 IndexTableSegment 与 EssenceContainerData 的 SID 关联（本版未做） | mpeg2_pcm_op1a.mxf | Video/Audio.BitRate、Video.FrameCount、Audio.SamplingCount | null |
| MXF 的 MPEG-2 档位在 essence 的序列扩展里；CDCI 描述符没有全范围标志 | mpeg2_pcm_op1a.mxf | Video.Format_Profile / Level、colour_range | null |
| GXF 的宽度 / 码率 / 档位 / 位深 / 帧数 / 音频时长要读 UMF 或媒体载荷；时间码轨本版不建 | gxf | Video.Width / BitRate / Format_Profile / Level / BitDepth / FrameCount、Audio.*、Other.* | null / 无此轨 |
| ADTS 裸流没有 stream_id / stream_type 标识 | aac_lc.adts、aac_id3.adts | Audio.CodecID | null |
| WAV 的 LIST/INFO 与 FLAC 的 STREAMINFO 码率未解析 | wav_pcm16.wav、flac.flac | Encoded_Application、Audio.BitRate | null |

## 三、已对齐（原待核三项）

- `Other.TimeCode_Stripped`：MediaInfo 源码（`File_Mpeg4_TimeCode.cpp`）定义为「全部时间码样本解析、没有一帧多个样本、没有跨多帧的样本」。我方用 `tmcd` 轨事实等价判定：`mdhd` 时长 = 样本数 × 每帧 tick ⇔ 每样本恰覆盖一帧 → Yes。语料 1 相等。
- `Video.Sampled_Width / Sampled_Height`：ISO BMFF 的 Width / Height 来自视觉条目（清 aperture 之前的编码尺寸），与 Sampled_Width 同源；窄门只在 ISO 容器接，非 ISO 不借 PixelWidth。语料 10 相等。
