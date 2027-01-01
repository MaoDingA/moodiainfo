# codecs：长尾音频编码与字幕流的只读解析

把六种此前没有解析器的码流 / 索引解成 `CodecReport`（只读）：顶层事实、条目（块 / 帧 / 显示单元 / 轨道 / 索引条目）、是否截断与停因。
全部是**同步纯函数**（wasm / js / wasm-gc / native 四目标都能跑），只读传入字节、不碰文件系统；解码不了（坏魔数、坏长度、超上限、非法编码）
要么识别层不认（`kind="unknown"`、空事实），要么停在那里标 `truncated` + `stop_reason`——**不补默认值、不猜**。

```moonbit
let report = @codecs.parse_codec(bytes)              // 按魔数分派
let text = @codecs.codec_to_text(report)             // 事实 + 条目
let json = @codecs.codec_to_json_string(report)      // 自家 schema_version 1.0
```

布局依据解码器实现（libavformat / libavcodec release/9.0）：`wvdec.c` `wavpack.c` `wavpack.h`、`ape.c`、`dsfdec.c`、`iff.c`、`amr.c`、`supdec.c` `pgssubdec.c`、`mpeg.c`（VobSub 索引）。
WavPack 用本机 ffmpeg 9.0.2 编码器造的真实文件核对；DSF / DSDIFF / AMR / PGS / Monkey's Audio 的样本按源码布局合成、并经本机 ffmpeg 9.0.2 的解复用器读回核对；VobSub 索引按源码核（无独立读回）。

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `let codecs_schema_version = "1.0"` | JSON 的 `schema_version` |
| `struct CodecLimits { max_items : Int32; max_bytes : Int64; max_line : Int32 }` + `CodecLimits::default()` | 条目上限 65536 / 读入 64 MiB / 单行 4096 |
| `struct CodecField { key : String; value : String }` | 一条事实 |
| `struct CodecItem { kind : String; offset : Int64; size : Int64; fields : Array[CodecField]; truncated : Bool }` | 一个条目：`block` / `frame` / `display_unit` / `cue` / `track` |
| `struct CodecReport { schema_version; kind; total_size : Int64; bytes_analyzed : Int64; facts; items; skipped : Int32; truncated : Bool; stop_reason : String?; limits }` | 只读 |
| `detect_codec(BytesView) -> String` | `wavpack` / `ape` / `dsf` / `dsdiff` / `amr_nb` / `amr_wb` / `pgs` / `vobsub_idx` / `unknown` |
| `parse_codec(Bytes, limits?) -> CodecReport` | 按魔数分派 |
| `parse_wavpack` / `parse_ape` / `parse_dsf` / `parse_dsdiff` / `parse_amr` / `parse_pgs` / `parse_vobsub_idx` | 各格式入口（同签名） |
| `codec_to_text(CodecReport) -> String` / `codec_to_json(…) -> Json` / `codec_to_json_string(…, indent? = 2)` | 渲染 |

`stop_reason`：`max_items` / `max_line` / `truncated_input` / `invalid`；完整解析为 `None`。识别层不认的输入返回 `kind="unknown"`、空事实、`stop_reason=None`。
`skipped`：结构合法但按设计不列出的条目数（PGS 未知段、DSDIFF 未读子块、VobSub 注释行与非法行、重复 `id:` 行）。

## 各格式

### WavPack（`parse_wavpack`）
- 块头 32 B 全小端：`wvpk` · ckSize（块总长 = ckSize + 8）· version（0x402–0x410，与解码器一致，否则列出该块后 `invalid`）· block_index_u8 / total_samples_u8（多声道块索引）· total_samples（0xFFFFFFFF = `unknown`）· block_index · block_samples（> 150000 → `invalid`）· flags · crc。
- flags 位：bits0–1 位深（`((flags&3)+1)<<3`，DSD 块为 1）· bit2 mono · bit3 hybrid · bit4 joint_stereo · bit6 float · bit8 int32 · bit9/10 hybrid bitrate/balance · bit11 initial · bit12 final · bits23–26 采样率索引（表 `6000 8000 9600 11025 12000 16000 22050 24000 32000 44100 48000 64000 88200 96000 192000 0`，索引 15 = 未知）· bit30 false_stereo · bit31 DSD（采样率 ×4）。
- 汇总：`blocks` / `total_samples` / `sample_rate` / `dsd` / `duration_seconds`（只在 total_samples 已知且采样率已知时给）。
- 块链之后：能证明是尾随标签（此处 `ID3`，或文件末 32 B 是 `APETAGEX` 页脚）→ 记 `trailing_offset` / `trailing_bytes` 后停（标签体由 `src/tags/` 读）；否则 `invalid`。

### Monkey's Audio（`parse_ape`）
- `MAC ` + version u16 LE（接受 3800–3990，否则 `invalid` 不猜）。
- ≥ 3980：descriptor 52 B（含 `MAC ` + version；`descriptor_length` 字段 = 52，> 52 的部分跳过）：padding / descriptor_length / header_length / seektable_length / wavheader_length / audio_data_length / audio_data_length_high（64 位合成先比上限）/ wavtail_length / md5；头 24 B：compression_type（1000 Fast / 2000 Normal / 3000 High / 4000 Extra High / 5000 Insane——**等级名取自公开规范，解码器不映射名字**）/ format_flags / blocks_per_frame / final_frame_blocks / total_frames / bps / channels / samplerate；seek 表每条 u32（条目数 = seektable_length / 4，与 total_frames 不符时只记 `seektable_matches_frames=false`）。
- < 3980（3800–3970）：compression_type / format_flags / channels / samplerate / wavheader_length / wavtail_length / total_frames / final_frame_blocks；format_flags bit2 HAS_PEAK_LEVEL 跳 4、bit4 HAS_SEEK_ELEMENTS 读 seektable_length；bps 由 bit0（8）/ bit3（24）/ 否则 16；`blocks_per_frame` 与时长 `unknown`。
- 时长：`(total_frames − 1) × blocks_per_frame + final_frame_blocks`，先比后乘。

### DSD（`parse_dsf` / `parse_dsdiff`）
- **DSF**（全小端）：`DSD ` 28 B（chunk_size / file_size / metadata_ptr）+ `fmt ` 52 B（format_version 要求 1、format_id 要求 0、channel_type 作布局表索引 0 基、channel_num、sampling_frequency（DSD 域，÷8 另记 PCM 等效）、bits_per_sample 1 或 8、sample_count u64、block_size_per_channel、reserved）+ `data`（size 含 12 B 头）；u64 ≥ 2^63 → `invalid`；metadata_ptr 非零只记位置（ID3v2 由 `src/tags/` 读）。
- **DSDIFF**（全大端）：`FRM8` + size u64（不参与步进，≥ 2^63 只记 `overflow`）+ `DSD ` / `DST `；子块 tag 4 + size u64 BE + body（奇数补 1 B，**外层与 `PROP` 内层子块都补**；内层补齐字节须落在父边界内，否则 `truncated_input`）；`FVER` version 四段；`PROP` type `SND ` + 子块 `FS  `（÷8）/ `CHNL`（channels u16 + 每通道 4 B id）/ `CMPR`（type 4 B + 0 + 名字，名字读到首个 NUL 或子块末尾）/ `LSCO` / `ABSS`，其它子块计 skipped；`DSD ` / `DST ` 数据块只记大小；时长 = `data_bytes × 8 / channels / dsd_rate`（`data_bytes > Int64 最大值 / 8` 时记 `overflow`，不回绕）。
- 识别：`FRM8` 且 +12 为 `DSD `。

### AMR（`parse_amr`）
- 魔数：`#!AMR\n`（NB 8 kHz）/ `#!AMR-WB\n`（WB 16 kHz）；多声道 `#!AMR_MC1.0\n` / `#!AMR-WB_MC1.0\n` 只报 `multichannel=true` 与通道数（+12 / +15 u32 LE），`frame_chain=not_parsed_multichannel`。
- 帧头 1 B：P(bit7) · FT(bits6–3) · Q(bits2–0)；有效帧要求 bit2 置位且 bit1–0 为 0（解码器探测同），否则列出后 `invalid`。帧大小（含头）：NB `13 14 16 18 20 21 27 32 6 1 …`、WB `18 24 33 37 41 47 51 59 61 6 1 …`；FT 0–7/0–8 speech、8/9 SID（6 B）、10–14 保留（列出后 `invalid`，不猜）、15 no_data（1 B）。
- 汇总：`frames` / `speech_frames` / `sid_frames` / `no_data_frames` / `duration_ms = frames × 20` / `first_ft` / `last_ft`；**`estimated_bitrate_bps` 只在完整无截断时给**（`bits × 50 / frames`），否则 `unknown`。

### PGS（`parse_pgs`）
- 全大端：`PG` + PTS u32 + DTS u32（90 kHz）；段 = type u8 + size u16 BE + body：`0x16` PCS / `0x17` WDS / `0x14` PDS / `0x15` ODS / `0x80` END（零长度，允许）；未知段计 skipped。一个显示单元 = 若干段直到 END，每单元一条目（`pts` / `dts` / `pts_seconds` / `segments` 序列如 `PCS:18 WDS:9 END:0`）。
- 首个 PCS 载荷 ≥ 11 B（偏移按载荷起算）：`video_width`(+0) / `video_height`(+2) / `frame_rate_code`(+4) / `composition_number`(+5) / `composition_state`(+7；normal / acquisition_point / epoch_start / epoch_continue) / `palette_id`(+9) / `object_count`(+10)；没有 PCS 时宽高 `unknown`。
- 识别：`PG` 且 ≥ 13 B 且首段类型 ∈ {`0x14`, `0x15`, `0x16`, `0x17`, `0x80`}，否则 `unknown`。
- 汇总：`display_units` / 各类段计数 / `first_pts` / `last_pts`。

### VobSub 索引（`parse_vobsub_idx`）
- 文本，严格 ASCII（任一非 ASCII 字节 → `invalid`，不猜编码）；首行 `# VobSub index file`；`#` 行为注释（skipped）。
- `size: WxH`；`palette:` 16 个 6 位 RGB（文本 rrggbb → `0xBBGGRR`，与 DVD 调色板字节序一致）；`custom colors:` 原文；`langidx:`；`id: <lang>, index: <n>`（`sscanf("id: %63[^,], index: %u")`，重复 index 计 skipped）；`timestamp: HH:MM:SS:mmm, filepos: <hex>`（`sscanf("%02d:%02d:%02d:%03d, filepos: %x)`，filepos 十六进制无前缀）；非法数值行计 skipped。
- 汇总：`lines` / `size` / `palette_entries` / `palette_bbggrr` / `tracks` / `track_list` / `cues` / `first_time_ms` / `last_time_ms` / `first_filepos` / `last_filepos`。
- **`size:` / `palette:` 两行解复用器不解析**（交给 `.sub` 解复用器），本包按 VobSub 公开格式实现，无 ffmpeg 实证。

## 未覆盖（如实）

- WavPack 的子块（`WP_ID_*`：熵表 / 装饰 / 混合参数）与音频体不解析；多声道块的声道分配不合并。
- Monkey's Audio 的 WAV 头 / 音频帧 / `APETAGEX` 标签（标签由 `src/tags/` 读）。
- DSF 的 ID3v2 元数据（由 `src/tags/` 读）；DSDIFF 的 `DIIN`（`EMID` / `MARK`）与 `ID3 ` 子块只计 skipped；DST 压缩帧不解码。
- AMR 多声道帧格式（`AMR_MC1.0`）不下钻；码率只给估算值（按帧大小加权），不是信令值。
- PGS 的 PCS 对象引用、WDS 窗口坐标、PDS 调色板项、ODS RLE 位图不解析；只统计与读首个 PCS 的宽高 / 帧率码。
- VobSub 的 `.sub` 位图（DVD sub-picture）不解析；`alt:` / `delay:` / `langidx:` 之外的未知行计 skipped。
- DVB Subtitle / Teletext / EIA-608/708 / CineForm / Dirac / RealVideo 等不在本包（盘点另见随包外文档）。

## 渲染

- 文本：首行 `[kind] total_size=… bytes_analyzed=… items=… skipped=…`（有则追加 `truncated=true stop_reason=…`）+ ` schema_version=1.0`；事实每行 `  key: value`；条目 `  [OFFSET_HEX] kind size=N`（截断加 ` (truncated)`）+ `    key: value`。
- JSON：键序 `schema_version` / `kind` / `total_size` / `bytes_analyzed` / `skipped` / `truncated` / `stop_reason` / `facts` / `items`；Int64 以原样数字输出（带 repr，不经 Double）；条目 `kind` / `offset` / `size` / `truncated` / `fields`。同一报告渲染两次逐字节相同。

## 测试

`codecs_test.mbt`（纯同步黑盒，四目标含 wasm-gc 全跑）+ `codecs_snapshots_test.mbt`（hex 快照）：WavPack 真实立体声 / 单声道块的字段与 flags 位、截断块、坏魔数、版本越界、ckSize 极大、total_samples 未知、尾随标签与垃圾、DSD 块；Monkey's Audio 新 / 旧头、等级名、seek 表、版本范围、时长；DSF 全字段、坏魔数、version / id / bits 非法、u64 溢出、metadata 指针、截断；DSDIFF 全字段、奇数补齐、子块 ≥ 2^63 / 越界、DST 块、截断；AMR NB / WB 帧表、20 ms、码率估算条件、坏帧头、保留 FT、SID、截断、多声道魔数；PGS 两单元段序列与计数、PDS / ODS / 未知段、坏魔数、段截断、无 PCS、上限；VobSub 索引调色板字节序、轨道、cue 十六进制 filepos、48 位 filepos、非法行、非 ASCII、CRLF、行上限、条目上限；公共分派、文本首行、JSON 键序。
