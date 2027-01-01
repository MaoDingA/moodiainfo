# 与 MediaInfo 26.12 的有意差异登记

本文件只登记 `tier=core` 行里**两边都有值但口径不同**（`diff`）与**我方按完整性原则留空**（`missing`）的格子。每条给出样片、双方值、依据与结论。长尾行与 `na`（MediaInfo 没报）不在此列；`pending` 为零（原三行已核清并转 `map`）。

口径原则（`report.mbt` 与各解析器注释同口径）：我方只报**文件里写明的、可完整核实的事实**；MediaInfo 由启发式、毫秒截断或对截断文件的宽松读取得出的值，不作为我方口径，差异在此登记而不是对齐。

## 一、默认语料 14 份（`tests/corpus/samples`，全为 ISO BMFF）

### diff（21 格）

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

载荷级事实（读数据区但不解码）已接入的容器：Matroska / WebM 的 Cluster 块头（时长 / 帧数 / 帧率模式 / 码率 / VP9 首帧档位）、MPEG-PS 的 PES 载荷（视频时长 / 帧数 / 码率、AC-3 声明码率、容器时长与码率）、MPEG-TS 的全文件扫包（视频时长 / 码率、AC-3 声明码率、AC-3 整条帧链的采样数与时长）、Y4M 的逐帧标记（帧数 / 时长 / 码率）、MXF 的本质容器 KLV 头走查（按 TrackNumber 归属的 GC 元素数 / 载荷字节 → 帧数 / 码率 / PCM 采样数；首元素的 MPEG-2 序列头 → 档位 / 级别）、GXF 的首媒体包序列头（宽高 / 位深 / 色度 / 扫描类型 / 档位 / 级别）与 UMF 媒体描述（帧数 / 音频时长 / PCM 码率）、FLAC 的音频帧区（末块之后到文件尾）码率、RIFF INFO 的 ISFT（编码器声明）。

### diff（核心表，70 格）

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| mp3_cbr / mp3_vbr | General.Duration、Audio.Duration、Audio.SamplingCount、Audio.BitRate、General.OverallBitRate | 1.000 s / 44100 / 128000 … | 1.045 s / 46080 / 131189 … | 我方时长含 LAME 标签的编码器延迟 / 填充（Xing/Info 帧：40 × 1152 = 46080 采样 = 1.045 s）；MediaInfo 只算 1.000 s。码率：我方按帧字节实测，MediaInfo 按 128 kbps 声明。 |
| ac3_44k1_192k.ac3、aac_lc.adts、aac_id3.adts | Audio.BitRate / SamplingCount / OverallBitRate | 192000 / 89082 / 116295 … | 191994 / 89088 / 116306 … | 我方按帧链精确计数与帧字节实测；MediaInfo 用毫秒截断时长 × 采样率、按声明码率。精确值优先，差异 ≤ ±12 bit/s 或 ≤ 6 采样。 |
| caf_f32be / caf_s16le | Duration、SamplingCount、BitRate、OverallBitRate、Audio.Format | 0.340 s / 16320 / PCM … | 1.000 s / 48000 / pcm_f32be … | 两份 CAF 的 `pakt` 帧表覆盖的采样数与 `data` 块长度不一致（ffprobe 同样报 1.000 s）：我方按 `data` ÷ 每包字节给整秒，MediaInfo 按 `pakt` 给 0.340 / 0.370 s。样本自相矛盾，不对齐。Format：我方对 PCM 按字节序 / 符号 / 位深拼名，MediaInfo 对 CAF / AIFF 一律写 PCM。 |
| caf_alac.caf | Audio.BitRate | 2880 | 2848 | 我方按帧字节实测；MediaInfo 按 ALAC 帧头声明。 |
| aifc_f32be.aifc | Audio.Format | PCM | pcm_f32be | 同上 PCM 拼名口径。 |
| mpeg2_ac3_ps / vob（已对齐：`ps_audio_id` 把 id 与 codec_id 里的子流号拼成 MediaInfo 的写法） | Audio.ID | 189-128 | 189-128 | 同一事实：stream_id 0xBD = 189、子流号 0x80 = 128；我方 `id` 只放 stream_id、子流号在 `codec_id`，换算后相等。 |
| mpeg2_ac3_ps / vob | Video.BitRate | 1735592 / 1751523 | 1768988 | 我方 = PES 帧数据字节（ffprobe 逐包之和 442247，两份相同）× 8 ÷ 2.000 s；MediaInfo 的 StreamSize 433898 / 437881 对同内容的 PS / VOB 给不同值，口径不明，登记。 |
| mpeg2_pcm_op1a.mxf | Video.BitRate | 2000000 | 1768988 | 我方 = 本质容器该轨 GC 元素载荷字节（442247，与 ffprobe 逐包之和一致）× 8 ÷ 2.000 s；MediaInfo 的 StreamSize 500000 与载荷不符（按声明 / 索引推算），登记。 |
| h264_ac3_ts / m2ts | Video.Duration | 1.980 | 2.000 | 我方 = 排序后 PTS 跨度（1.96 s）+ 唯一帧间隔（0.04 s）；MediaInfo 不加末帧间隔。 |
| h264_ac3_ts / m2ts | Video.BitRate | 343745 / 356711 | 294652 | 我方 = 闭合 PES 帧数据字节（两份相同）× 8 ÷ 2.000 s；MediaInfo 的 StreamSize 85077 / 88286 含 TS 层开销且两份不同，登记。 |
| 13 份 MKV / WebM | Video.BitRate | 19159 / 10103 / 19438 … | 16684 / 15060 / 24812 … | 我方 = 块帧数据字节（ffprobe 逐包之和，逐份一致）× 8 ÷ 轨时长；MediaInfo 的 StreamSize 对 VP9 少算 1343 B、对 AV1 多算 619 B，口径不明，登记。 |
| vp9_opus.webm、h264_ac3_chapters.mkv | Audio.Duration | 1.008 / 2.005 | 1.021 / 2.016 | Opus 每帧样本可变，我方按块显示时间戳跨度 + 块间隔，MediaInfo 按 48384 采样反推；AC-3 我方按块时间戳（每块 1024 B ≠ 帧界 768 B，2 帧 / 块），MediaInfo 按帧数。 |
| h264_ac3_chapters.mkv | Audio.BitRate | 256000 | 256003 | 我方按块帧数据字节实测；MediaInfo 按声明。 |
| vp9_opus.webm、h264_ac3_chapters.mkv | General.OverallBitRate | 39786 / 556912 | 39785 / 556911 | ±1：毫秒截断口径差。 |
| mpeg2_pcm_op1a.mxf、gxf（TS / M2TS 两份已对齐：`ts_stream_type_dec` 按同一事实把 stream_type 0xNN 写成十进制） | Video.CodecID、Audio.CodecID | 0D010301…-…；12 | 06.0E.2B.34…；media_type 12 | 同一事实的两种写法：每 4 字节加连字符的 UL / 十进制 media_type 对我方的点分 UL / 带前缀文本；MXF 的 UL 分组写法与 GXF 的 media_type 前缀暂不换算，登记。 |
| mpeg2_pcm_op1a.mxf、gxf | Audio.Format | PCM | pcm | 我方对 PCM 带位深 / 字节序后缀（pcm / pcm_s16le），MediaInfo 一律写 PCM。 |
| mpeg2_pcm_op1a.mxf | General.OtherCount、Other.ID | 3；1-Material / 1-Source | 2；1 / 1 | MediaInfo 把 Preface 关联的 GPI 时间码（SMPTE TC）也算一条 Other 轨并给轨号加包角色；我方只从包的轨道建轨，`id` 是包内轨号。 |
| testsrc2_720x576_mpeg2_pal.gxf | Video.BitRate | 4360466 | 4000000 | 我方 = map 轨描述里 MPEG 辅助信息的 Br 声明值；MediaInfo 按媒体载荷实测。声明值与实测（同内容的 PS / MXF 为 1768988）不同，登记。 |

### missing（核心表，31 格，按原因归类）

| 原因 | 涉及样片 | MediaInfo 字段 | 我方 |
|---|---|---|---|
| TS 的总时长 / 总码率要按末 PCR 之后的字节推算（MediaInfo 的 2.003 s = PCR 跨度 1.92 s + 估算尾巴），属估算不给 | h264_ac3_ts / m2ts | General.Duration、OverallBitRate | null |
| TS 的节目级 Menu 轨是 MediaInfo 自建的合成轨 | h264_ac3_ts / m2ts | Menu.ID / Format / Duration、Menu.@type | 无此轨 |
| Matroska 的 AC-3 块不以帧为界、Opus 每帧样本可变：采样数不从时长推算 | h264_ac3_chapters.mkv、vp9_opus.webm | Audio.SamplingCount | null |
| Matroska 的章节表是 Container.chapters 而不是轨道；MediaInfo 把它当一条 Menu 轨 | h264_ac3_chapters.mkv | Menu.@type | 无此轨 |
| MXF 的 GPI 时间码轨（SMPTE TC）是 Preface 关联的独立数据，不是包内的轨；不建合成轨 | mpeg2_pcm_op1a.mxf、gxf | Other.@type / Type / Format / FrameRate / Num / Den / FirstFrame、Other.ID | 无此轨 |
| MXF 的 MPEG-2 序列扩展没有全范围标志；MediaInfo 的 Limited 是缺省推断 | mpeg2_pcm_op1a.mxf | Video.colour_range | null |
| GXF 的音频包「首 / 末有效样本号」是复用器写死的填充值（每包 0..32768，第三包同样），不是可证样本数；采样数不从时长推算 | gxf | Audio.SamplingCount | null |
| ADTS 裸流没有 stream_id / stream_type 标识（MediaInfo 的 `2` 是 AAC 的 audioObjectType；我方 Report 对 ADTS 不出该字段，工装侧无从推导，维持漏报、不硬凑） | aac_lc.adts、aac_id3.adts | Audio.CodecID | null |

### 补登记后的 diff（映射表把扩展语料里 MediaInfo 报过、此前未登记的 217 键全部归类之后）

217 键按既有规则分三类：`map` 且接到真实字段 15 键（Title / Performer / Album / Director / Movie、CAF 的 extra.title / artist / encoder、Video.Compression_Mode、Video / Audio / Other 的 Title、Other.CodecID、Audio.FrameRate_Num / Den）、`map` 但 Report 未出 19 键（记漏报进分母，如 Format_Version、Default / Forced、Encoded_Library）、`pending` 44 键（AC-3 私有字段、MPEG-2 序列头级事实、DVB SDT 的 Menu.* 等，进分母不给相等）；其余 139 键为显示串 / 文件名层 / MediaInfo 自算或自注 / 同一事实不重复计，`out_of_scope` 不进分母。默认 14 份语料里这 217 键一个都没出现，分母不变。新接通后多出的 diff 与漏报如下：

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| wav_pcm16.wav、aiff_s16be.aiff | General.Title | WAV / AIFF 后接乱码 | WAV 标题 / AIFF 标题 | RIFF INFO 的 INAM 与 AIFF 的 NAME 按 UTF-8 写入（夹具如此）；MediaInfo 按单字节码页解读成乱码。我方按 UTF-8 解，正确，不对齐。 |
| testsrc2_320x240.y4m | Video.Compression_Mode | Lossless | Lossy → **Lossless（已修正，不再 diff）** | 原因在 oracle.mbtx 的无损名单没有 `rawvideo`（换算表的事，不是 Report 的事）；名单已补入，现相等，自测 F1b 锁定（直接按 codec 表换算，不依赖语料）。 |
| testsrc2_720x576_mpeg2_pal.gxf | Video.Title | EXT:/PDR/default/ES | EXT:/PDR/default/ES.M0 | UMF 媒体名我方原样给；MediaInfo 截到 `.` 之前（同一文件的 Audio.Title / Other.Title 保留 `.A0` / `.T0`，口径不一致）。我方保留全名。 |
| testsrc2_720x576_mpeg2_pal.gxf | General.Title、General.Movie；Other.Title / CodecID / TimeCode_DropFrame | 素材名；ES.T0 / 8 / No | null | 素材名只在 `material` 标签串里（`name …`），没有独立键；GXF 时间码轨我方 `kind=data`，与 MediaInfo 的 Other 轨不同种不配对（与既有 Other.Type / Format / ID 漏报同源）。记漏报。 |
| mpeg2_pcm_op1a.mxf | Audio.FrameRate_Num / Den | 25 / 1 | null | 我方音频轨不出 timescale / frame_duration（视频轨与时间码轨出）。记漏报。 |

另有两类不进分母的副产物：①「多报」——我方有、MediaInfo 未报的样本（CAF 的 title / artist 在 MediaInfo 落 `extra.*`；MKV / WebM / TS 我方按 codec 推出 Lossy 而 MediaInfo 不报 Compression_Mode；VP9 的三份 WebM 我方按色度子采样给出 ColorSpace=YUV 而 MediaInfo 对 VP9 不报该字段），与音频轨 `Compression_Mode` 行既有的多报同机制，单列；②`pending` 142 格——MediaInfo 报了、我方解析器未外露的码流级 / 私有字段，进分母不给相等（MXF 的 `Other.TimeCode_Settings` 两格已接到 `track.mxf.package_role`，pending → equal）。

两项纯工装对齐的口径说明：`Video.ColorSpace` 由 `track.chroma_subsampling` 推出——按 YUV 编码的视频才有色度子采样字段，MediaInfo 对 4:2:0 / 4:2:2 写 YUV（两套语料 27/27 格一致），对 4:4:4 留空（口径不可核实，不给）；PCM 的 `Audio.Format` 早已按 MediaInfo 的 Endianness / Sign / BitDepth 推我方名（WAV / AIFF / MOV 11 格相等），余下 CAF 两份（MediaInfo 不给 Endianness / Sign）、MXF（我方为裸 `pcm`）、GXF（MediaInfo 不给 Sign）5 格是真实差异，不硬凑。

### Report schema 1.1 的十个新键接入后仍漏报的格（真实缺口，不硬凑）

十个键（音频 `ac3_acmod` / `ac3_lfeon` / `ac3_bsid` / `mp3_version` / `mp3_layer` / `aac_profile` / `samples_per_frame` / `block_align`，视频 `ref_frames` / `matrix_default`）接入后两套语料共 **+82 格相等、0 格由等变差**；下面是接入后 MediaInfo 报了、我方没有值的格，全部是解析器尚未读的事实：

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| h264_ac3_chapters.mkv | Audio.extra.acmod / lfeon / bsid、SamplesPerFrame、FrameCount、FrameRate | 2 / 0 / 8；1536；null；31.250 | null | Matroska 内的 AC-3 不解同步帧头（Report 只在裸流 / TS / PS 读 AC-3 帧头）；采样数也不从时长推算。记漏报，后续源码批补帧头读取。 |
| mpeg2_ac3_ps.mpg、mpeg2_ac3_vob.vob | Video.Format_Settings_Matrix | Default | null | MPEG-PS 的序列头 +11 字节（两个量化矩阵装载标志）未读；裸流 / GXF / MXF 已读且相等。记漏报，后续源码批补。 |
| mpeg2_pcm_op1a.mxf | Audio.extra.BlockAlignment、SamplesPerFrame、FrameCount | 4；1920；50 | null | MXF 的 PCM 块对齐与块长是本质容器事实（每包 1920 采样 = 一帧），我方 PCM 不给每帧采样数、`block_align` 只在 WAV 读。记漏报。WAV 的 `block_align` 我方有值而 MediaInfo 不报，成多报（不进分母）。两套语料分开看：14 份（全 ISO）MediaInfo 不报 `extra.BlockAlignment`（0 格，我方 `block_align` 也只在 WAV 给）；37 份里只有 MXF 的 PCM 报 `4`（1 格漏报），WAV 不报。 |
| caf_alac.caf | Audio.FrameCount | 11 | null | ALAC 帧长 4096 不整除 44100，MediaInfo 取整；我方只给整除的帧数，不猜。记漏报。 |
| aac_id3.adts、aac_lc.adts | Audio.Format_Version | 4 | null | 这是 AAC 的版本（MPEG-4），我方 `mp3_version` 只对 MPEG 音频给；不借字段硬凑。记漏报。 |
| aifc_f32be.aifc | Audio.Format_Profile | Float | null | PCM 的 Float 由 codec 可推但 `mp3_layer` 对非 MPEG 音频不给；记漏报。 |
| aac_id3.adts、mp3_cbr.mp3、mp3_vbr.mp3 | General.Encoded_Library | Lavf63.1.102 / Lavc63.1. | null | ADTS 的 ID3 `TSSE` 与 MP3 的 LAME 扩展串我方不读；Matroska / WebM 的 14 格与 `Encoded_Application` 同一标签事实，已相等。记漏报。 |

纯工装对齐的口径说明：`mp3_version` 外露的是解析器归一值（1 / 2 / 25），工装写回 MediaInfo 的 `1` / `2` / `2.5`（语料只有 1）；`extra.lfeon` 的 `0` / `1` 是布尔换算；`Format_Settings_Matrix` 的 `Default` / `Custom` 由 `matrix_default` 布尔换算（语料只有 Default）；`Audio.FrameCount` = 采样数 ÷ 每帧采样数、整除才给（语料 11 格全整除、全相等）；`Format_AdditionalFeatures` 的 `LC` 来自 ADTS 的 profile 1（MP4 / MKV 内的 AAC 不解帧头，10 格仍漏报）。按语料实值登记（与此前预估不同的三项）：`extra.BlockAlignment` MediaInfo 只在 MXF PCM 报、不在 WAV 报；MKV 内 AC-3 三键省略；`Encoded_Library` 的 MKV / WebM 是 14 格而非 15。

### Report schema 1.2 的容器层事实接入后的差异（14 份）与不给的格

接入 `default` / `alternate_group` / `stream_size`（轨与 Report）/ `header_size` / `data_size` / `footer_size` 与两条声道换算、显示比换算后，14 份长尾 +106 格相等、37 份 +45 格；下面是接入后仍与 MediaInfo 不同或没有值的格，全部按语料实值登记：

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| audio_m4a、h264_aac_mp4_faststart / tail_moov、hevc_mp4、subs_mov_text、timecode_mov_qt、trunc_moov（7 格） | Audio.StreamSize | 17401 | 17636 | MediaInfo 按编辑表窗口（`media_time = 1024` 采样的 priming 帧）计载荷；我方 = stbl 全部样本字节之和（Σstsz = 17636，首帧 256 B、末帧 5 B）。17401 也不等于 Σ − 首帧（17380），窗口口径不可复现；无编辑表的 fMP4 两份 17636 与 MediaInfo 一致。我方为完整载荷，不对齐。 |
| timecode_mov_qt.mov | General.StreamSize | 3362 | 3358 | 顶层 `ftyp(20) + wide(8) + mdat(90976) + moov(3322)`；我方 = 文件 − Σmdat 载荷 = 3358；MediaInfo 的 H(28) + D(90976) + F(3322) 恰等于文件，而 StreamSize 3362 对应载荷 90964（比盒法少 4 字节，疑与 `wide` 盒相关）。内部口径不可复现，不对齐。 |
| dnxhd_mov_qt、prores_mov_qt、timecode_mov_qt（3 格） | Audio.ChannelLayout | C | M | 三份主品牌 `qt  ` 的单声道，MediaInfo 写 `C`；其余 MP4 / M4A 单声道（9）写 `M`。「主品牌 `qt  ` → `C`」在语料 12/12 成立，但工装换算拿不到容器品牌且只有 3 例，不按品牌猜；待 Report 给规范来源（QuickTime 声道布局标签）的 `channel_layout` 再消解。 |
| fmp4_frag、fmp4_sep_moof | General.DataSize / FooterSize | 49482 / 46950；40330 / 56422 | null | MediaInfo 按「首个 mdat 为数据、其后全算尾部」拆分片文件；我方的四尺寸只在非分片 ISO 文件上按走查给（分片轨的 mdat 边界与 moof 交织，不给），记漏报。 |
| empty、trunc_ftyp、trunc_mdat、trunc_moov | General.StreamSize / HeaderSize / DataSize / FooterSize | 0；12；2692 / 2685 / 90971 / 0；2692 / 40 / 90972 / 2644 | null 或 3358 | 无 mdat 且走查不到尾 / mdat 越界 / moov 越界的文件，四尺寸一律不给（截断文件不做部分汇总）；trunc_mdat 的 Audio.StreamSize 同理不给。记漏报。 |
| 全部 ISO（11 格） | Video.PixelAspectRatio | 1.000 | null | ISO 文件没有 `pasp` 盒，MediaInfo 按 1.000 报属其缺省假设；我方 `pixel_aspect_ratio` 只在 pasp 存在时给。DisplayAspectRatio 则按宽高 1:1 算（MediaInfo 同样报 1.000 的像素比），11 格相等。像素比行诚实留 missing。 |

纯工装对齐的口径说明：`Audio.Default` = tkhd 的 enabled 且 in_movie（12/12）；`AlternateGroup` 原值（0 = 无组时双方都不报）；`Video.StreamSize` 11/11 等于 stsz 求和；`Audio.ChannelPositions` 1 → `Front: C`、2 → `Front: L R`（24/24）；`ChannelLayout` 2 → `L R`（12/12）、1 → `M`（9/12，`C` ×3 见上表）；`DisplayAspectRatio` = 宽 ÷ 高 ×（可选像素比）千分位半进位（32/32）。37 份里 `Default` / `AlternateGroup` / `StreamSize` / 四尺寸在非 ISO 容器上没有 Report 字段，维持漏报（MKV 的 FlagDefault / FlagForced 与各容器载荷字节留后续批次）。

### 核心表三处接入后的差异与口径（37 份）

接入 `Audio.Format` 的 PCM 族匹配、GXF `media_type` 前缀换算、MXF 时间码轨「ID-角色」拼接后，37 份核心 +9 格相等、零格变差；仍不同的是：

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| mpeg2_pcm_op1a.mxf | Video.CodecID | 0D01030102046001-0401020201011100 | 06.0E.2B.34.04.01.01.03.04.01.02.02.01.01.11.00 | 对照工具写的是**本质容器 / 复用 UL**（0D010301…，带 MPEG-2 Video GC 的 -0401… 后缀），我方写的是**编码 UL**（06.0E.2B.34…）。两个不同事实，我方 JSON 没有容器 UL，不从编码 UL 推——登记差异，不硬凑。 |
| mpeg2_pcm_op1a.mxf | Audio.CodecID | 0D01030102060300 | 06.0E.2B.34.04.01.01.0A.04.02.02.01.01.00.00.00 | 同上（PCM 的容器 UL vs 编码 UL）。 |
| testsrc2_720x576_mpeg2_pal.gxf | Video.Title | EXT:/PDR/default/ES | EXT:/PDR/default/ES.M0 | 对照工具截到 `.` 之前，但同一文件的 Audio.Title / Other.Title 保留 `.A0` / `.T0`（口径不一致）；我方保留 UMF 媒体全名，不对齐。 |

已对齐的口径：`Audio.Format` 对照工具对全部 PCM 只写 `PCM`，按 Endianness / Sign / BitDepth 推我方名时 Float（CAF / AIFF 的 f32be）与 MXF / GXF（缺 Endianness / Sign）推不出，改按我方 `pcm` 族前缀判等（51 份语料里 pcm 族 11 条全部对应 PCM，非 PCM 编码不受影响）；GXF 的 `media_type 12 / 10` 与对照工具的 `12 / 10` 是同一事实；MXF 两条时间码轨的 `1-Material / 1-Source` 由我方 `id = 1` 与 `track.mxf.package_role` 拼出（第三条 GPI 时间码轨我方没有，仍漏报）。

### 源码级核查后确认不可对齐的格（按字节核实改写原因）

| 样片 | MediaInfo 轨.字段 | MediaInfo | 我方 | 依据与结论 |
|---|---|---|---|---|
| caf_f32be、caf_s16le | Audio.Duration / SamplingCount / BitRate、General.Duration / OverallBitRate（8 格） | 0.340 / 0.370 s；16320 / 16317 | 1.000 s；48000 / 44100 | 两份 PCM CAF **没有 pakt 块**，我方按 `data` 数据区 ÷ 每帧字节 = 48000 / 44100，与文件事实一致。对照工具侧：三份**大小不同**的 PCM CAF（数据区 88200 / 192000 / 176400 B）它都报 StreamSize **65411**（固定值，与数据区大小、`info` 块奇偶都无关），带 pakt 的 ALAC 采样数则正确——是它对无 pakt 的 PCM CAF 固定读错（此前「奇数 info 错位」的推测撤回）。我方正确，不对齐。 |
| vp9_opus.webm | Audio.Duration（1 格） | 1.008 | 1.021 | `OpusHead` 的 pre-skip = 312 采样，但对照工具与我方差 624 = 2 × 312，另一半来源（CodecDelay / 末块 end-trim）不可从字节证实；不猜，不对齐。旁证（schema 1.4 批，隔离样片实证）：Ogg Opus 两份的对照工具 `SamplingCount` = 末 granulepos + 24 = 规范值 + **336**（恒定，与长度无关；我方 = gp − pre_skip 是 RFC 7845 规范定义），是对照工具多报；MKV 的 −624 是另一口径，维持不可证。 |
| trunc_moov_last_byte.mp4 | General.Encoded_Application（1 格） | Lavf63.1.10 | null | 文件恰少 1 字节，被截的正是 ©too 值的末字节（完整应为 Lavf63.1.102）；对照工具报的是越界读出的截断串。我方对声明越界的子盒整体不采信，正确，不对齐。 |
| mp3_cbr、mp3_vbr | General.Duration（2 格） | 1.000 | 1.045 | 对照工具的容器时长 = 播放时长（已扣 LAME 延迟 / 填充）；我方容器级 `duration` 是源时长。多轨语义未核，本批不把容器时长改按最长轨播放时长推，登记。 |
| mpeg2_ac3_ps / vob、mpeg2_pcm_op1a.mxf、gxf | Video.Gop_OpenClosed、Format_Settings_GOP（8 格） | Open；N=12 | null | 需扫到末个 GOP 头 / 统计 GOP 长度，本批只登记。首个 GOP 的 `TimeCode_FirstFrame` / `Gop_OpenClosed_FirstFrame` 已在 schema 1.4 接入（MPEG-1 布局解 GOP 头，裸流 / MXF / GXF / PS 同一助手；语料四份均 `00:00:00:00` / Closed），末 GOP 与 M,N 不做。 |
| flac.flac | Audio.extra.MD5_Unencoded | 不报 | null | 对照工具对本语料不报该键，无对账收益，不做。 |

### schema 1.4 批的登记（源码已接、口径按字节核实）

| 项 | 状态 | 说明 |
|---|---|---|
| MPEG Audio 裸流的码率（mp3_cbr / mp3_vbr ×2 + OverallBitRate ×2，共 4 格核心） | 已对齐 | Info 索引（LAME 约定 CBR 带）→ 首帧头声明码率（128000）；Xing / VBRI → 音频帧字节（索引字节数 − 索引帧帧长）× 8 ÷ 精确源时长，四舍五入（mp3_vbr：4760 × 8 ÷ 46080/44100 = 36444）；单轨带索引时容器码率 = 轨码率。**登记**：隔离实证的 5 s VBR 样片对照工具 `Audio.BitRate = 32000`（首帧头声明 56 kbps 也不是 32000，分支未复现；Overall 仍按公式），语料外长 VBR 样片可能 diff。 |
| QuickTime 风格 `mp4a` 条目的 esds（timecode_mov_qt.mov 的 Audio.CodecID，1 格核心） | 已对齐 | 条目版本 1 的头 = 28 字节基础 + 16 字节 v1 扩展（samplesPerPacket / bytesPerPacket / bytesPerFrame / bytesPerSample），esds 嵌在 `wave` 子盒里；走查进 wave 一层（深度上限 2），第二张 / 越界 / 体超限规则不变。语料 14 份的 AAC 轨 10/10 写 `mp4a-40-2`。版本 2 条目仍不读。 |
| GXF 时间码轨的 `kind`（Other.ID / CodecID / Type / Format，4 格核心） | 值变化 | GXF 的时间码 Data Definition 此前归到 `data` 轨，现按 `timecode` 轨报（`kind` 枚举值早已存在；旧 Data 轨的 `handler` 串不再输出）。消费方按 `kind == data` 过滤 GXF 轨的行为会变；`count:other` 把两者都算 other，不受影响。 |
| HE-AAC / SBR 的 `samples_per_frame = 2048` | unavailable | 本机 ffmpeg 9.0.2 无 libfdk_aac，原生 aac 编码器无 SBR 选项；无样本可验，维持登记。 |

已对齐的口径（本批）：MPEG Audio 裸流的 `Audio.Duration` / `SamplingCount` 按播放时长换算——LAME 的编码器延迟 / 填充已扣在我方 `playback_duration`（与 ISO 编辑表后的播放时长同义），只在容器 `mpeg_audio` ∧ 轨 `audio` 且播放时长可辨时改判（`mp3_cbr` / `mp3_vbr`：44100/44100 × 44100 = 44100 整除）；其余容器与 ISO 专属的「不可辨 → 待核」口径不变。

## 三、已对齐（原待核三项）

- `Other.TimeCode_Stripped`：MediaInfo 源码（`File_Mpeg4_TimeCode.cpp`）定义为「全部时间码样本解析、没有一帧多个样本、没有跨多帧的样本」。我方用 `tmcd` 轨事实等价判定：`mdhd` 时长 = 样本数 × 每帧 tick ⇔ 每样本恰覆盖一帧 → Yes。语料 1 相等。
- `Video.Sampled_Width / Sampled_Height`：ISO BMFF 的 Width / Height 来自视觉条目（清 aperture 之前的编码尺寸），与 Sampled_Width 同源；窄门只在 ISO 容器接，非 ISO 不借 PixelWidth。语料 10 相等。
