# Changelog

All notable changes to this project are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). This project is pre-1.0: additive report keys bump the
minor version; a change to an existing key's value or meaning is called out explicitly under **Breaking**.

## [Unreleased]

## [0.4.0] - 2027-01-02

### Report Schema 1.0 → 1.7（加法升版；1.0 的键名、语义与 `required` 一字不变）

- **Schema 1.1**：十个已读事实以可选键外露（`T?`、缺证省略键、进 `properties` 不进 `required`），含 AVC 的 `ref_frames`、
  MPEG-2 序列头的 `matrix_default`、ISO BMFF 轨的 `stream_size` / `frame_count` 等；四个子包（`dir` / `codecs` / `tags` /
  `trace`）的接口版本不动。
- **Schema 1.2**：ISO BMFF 容器层事实——视频 / 音频轨的 `default`（tkhd flag）、`alternate_group`、`stream_size`；Report 的
  `header_size` / `data_size` / `footer_size` / `stream_size`（唯一 mdat、顶层盒走查恰好到文件尾才给）；`codec_id` 对 MP4 的 AAC
  写 `mp4a-40-N`（N = AudioSpecificConfig 的 audioObjectType）。
- **Schema 1.3**：码流层与 Matroska 容器层——音频轨 `aac_object_type`（ASC 原值）、`sbr`（SyncExtension 0x2B7 的显式标志）、
  `samples_per_frame`（AAC-LC 且 frameLengthFlag=0 且未显式 SBR → 1024）、`bitrate_mode`（"cbr" / "vbr"：esds 的 maxBitrate 与
  avgBitrate 关系、stsz 齐次、AC-3 / E-AC-3 帧链闭合、MPEG Audio 索引类型、PCM 块对齐）、`encoder`（MPEG Audio 的 LAME 扩展
  编码器串）；视频轨 `cabac`（PPS entropy_coding_mode_flag，avcC / Matroska CodecPrivate / TS Annex-B 同一解析）、`forced`
  （Matroska FlagForced）；Report 的 `container_version`（Matroska / WebM 的 DocTypeVersion、CAF 文件头版本）与容器级
  `bitrate_mode`（各轨合成）。
- **Schema 1.4**：视频轨 `mpeg2_gop_timecode`（MPEG-1/2 码流首个 GOP 头的 time_code，`HH:MM:SS:FF`）与
  `mpeg2_first_gop_closed`（closed_gop）；裸流、MXF、GXF、PS 同一解析，marker 位不为 1 / 时分秒越界不给。
- **Schema 1.5**：视频轨 `vbv_buffer_size`（MPEG-1/2 序列头 10 位 value 与 sequence_extension 8 位 extension 拼成 18 位，
  `((extension << 10) | value) × 2048` 字节；全 0 不给；裸流、MXF、GXF、PS 同一解析）与音频轨 `ac3_service_kind`
  （AC-3 同步帧头 `bsmod` 按 A/52 表 5.7：CM / ME / VI / HI / D / C / E，7 依 `acmod` 分 VO / K；E-AC-3 标准帧头无该字段，
  诚实留空；裸流、TS、M2TS、PS、MKV 都透传）。
- **Schema 1.6**：视频轨 `mpeg2_gop_length`（第 1 个 I 到第 2 个 I 之间的图像数，含首 I）与 `mpeg2_b_frames`（期间有无 B 帧）：
  有界流式扫描图像头（`00 00 01 00` 的 picture_coding_type）并核图像编码扩展的 `picture_structure`，只认帧图像；未见第二个 I、
  非法类型、截断 → 留空；PS / MXF / GXF 逐 PES / 逐元素 / 逐包读头窗续喂，裸流 512 字节头窗不给。
- **Schema 1.7**：视频轨 `stored_width` / `stored_height`（AVC/HEVC 的 SPS 编码尺寸，仅在与显示尺寸不同即有裁剪时输出；
  MKV、ISO BMFF、TS、FLV 透传）、`mxf_wrapping`（MXF 描述符 Essence UL 精确匹配两条已证 16 字节 UL：`frame` / `frame_aes`，
  其它 UL 留空；音频轨同口径）、`first_packet_order`（MPEG-PS 按不同 `stream_id` 首次出现的顺序记账，上限 64 条，音频按
  `0xBD` 计；音频轨同口径）。以上 10 个新键均已同步接入 JSON Schema、`template`、`i18n`（中英文）与 `standards`（外部标准输出）。

### Breaking

- GXF 的时间码轨 `kind` 由 `data` 改为 `timecode`（Schema 1.4；它本来就是时间码 Data Definition，此前归错类；`kind` 的枚举值
  `timecode` 早已存在）。按 `kind == data` 过滤 GXF 轨的消费方行为会变；旧 Data 轨的 `handler` 串不再输出。
  `count:other` 把 data / timecode 都算 other，不受影响。

### Added

- 六种外部标准输出（PBCore 2.1 / EBUCore 1.10 / FIMS 1.3 / NISO Z39.87-MIX 2.0 / reVTMD / MPEG-7）接入 Schema 1.2 / 1.3 的新事实。
- 识别 JPEG 2000（JP2 签名盒与 `FF 4F FF 51` 原始码流）与独立 SubRip / ASS / WebVTT 字幕文件：只识别为容器，不出轨；
  字幕内容经 `captions` 子包读取。
- ASF 音频轨与 IVF 视频轨外露码率：ASF 取 WAVEFORMATEX 的 `nAvgBytesPerSec` × 8（声明码率，≤ 0 不给；WAV / BWF 自身仍按实际
  数据载荷算）；IVF 单视频轨按 `(文件大小 − 32) × 8 ÷ 时长` 四舍五入（含 32 字节文件头与各帧 12 字节帧头的开销；对照工具按去帧头的
  流字节数报，两者相差帧头开销），时长未知或文件只有头时不给。
- WTV 音频轨外露 `codec`：有效 tag（EXTENSIBLE 取 base 子类型首 u32，否则 wFormatTag）先过 ASF 的 WMA 名表（wmav1 / wmav2 / wmapro /
  wmalossless），再回落 WAV 的 tag 表（MP3 / PCM 等），并认 WTV 常见的 AC-3（`0x2000` → ac3）。
- `template` 与 `i18n`（中英文）接入 Schema 1.1–1.4 新增的全部 31 个键：容器级 6、视频轨 10、音频轨 15（同名键 `StreamSize` /
  `Default` / `AlternateGroup` / `BitrateMode` 按所在节取对应层级），`supported_fields` / `supported_field_keys` 去重后各 +25；
  模板纯值（布尔 true / false、码率模式 / 版本 / GOP 时间码原值），本地化文本字节数带单位（N bytes / N 字节），缺证给空串或整行省略。
- Matroska 内嵌字幕轨（`S_TEXT/UTF8` / `S_TEXT/ASS`）外露 `duration`：读 `Cluster > BlockGroup` 末块的 `BlockDuration`，
  时长 = 末块时间戳 + 末块 BlockDuration − 首块时间戳（末 cue 的结束时间）；没有 BlockDuration 时沿用块间隔口径；字幕块不参与码率。
- 命令行接入标签块、编码码流与目录包三个子包。
- 对照工装接入 Schema 1.5–1.7 的全部新键（`BufferSize` / `ServiceKind` / `Format_Settings_GOP` / `Format_Settings_BVOP` /
  `Stored_Width` / `Stored_Height` / `Format_Settings_Wrapping` / `FirstPacketOrder`，GOP 仅在无 B 帧时写 `N=n`）；按主线实测，
  扩展 37 份语料长尾覆盖率由 212/687 升到 239/687（核心 786/861 不变；默认 14 份 533/546 · 177/363 不变，0 格变差）；
  官方 1825 个参数条目的五类实测为 A 等值对齐 73 / B 有差异已登记 17 / C 缺证或待接 99 / D 无样本未验证 5 / E 无规则 1631
  （映射规则 map 198 / pending 24 / out_of_scope 163）。
- 对照工装（`tests/oracle/`，字段名只出现在该目录、不进公开 API）：映射表登记扩展语料里对照工具报过的 217 键；接入
  Schema 1.1–1.4 的全部新键（含 `ChannelPositions` / `ChannelLayout` / 显示比换算、TS CodecID、PS Audio.ID、MXF 包角色、
  ColorSpace、MPEG Audio 播放时长窄门、MPEG-2 首 GOP 两键、GXF 时间码轨两格）；工装自测 231 条全过（`selftest --only-g` 139 条）。

### Changed

- MPEG Audio 裸流的码率口径（与对照工具一致）：Info 索引（CBR 带）→ 首帧头声明码率；Xing / VBRI（VBR）→ 音频帧字节
  （索引字节数减索引帧帧长）× 8 ÷ 精确源时长，四舍五入；单轨带索引时容器码率 = 轨码率。
- QuickTime 风格 `mp4a` 条目（版本 1：28 字节基础头 + 16 字节 v1 扩展）的 `esds` 放在 `wave` 子盒里：走查进 `wave` 一层
  （深度上限 2；第二张 / 越界 / 体超限规则不变），`codec_id` 对 14 份核心语料中的 10 条 AAC 轨 10/10 写 `mp4a-40-2`（此前 9/10）。
  `aac_object_type` / `sbr` / `samples_per_frame` 与 `aac_rate` 同受一道门：esds 走坏时不外露残留值。
- 对照工装的无损名单补入 rawvideo。

### Fixed

- `vbv_buffer_size` 的两处注释（`report.mbt` 字段注释与对照工装映射表 `BufferSize` 行）里遗留的「value + 32 × extension」
  改为与实现一致的 `(extension << 10) | value`。
- 裸 TrueHD / MLP 的采样率与声道数：此前读在 major sync 的签名字节，现按 sync 后第 1 字节高 4 位读采样率码，声道按主呈现
  5 位声道图（每组 1–2 声道求和）。
- NISO-MIX 输出对 `mix:formatVersion` 的误读。
- Windows 上包扫描测试的临时目录路径（相对 `_build/` 而非绝对路径）。

[Unreleased]: https://github.com/MaoDingA/moodiainfo/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/MaoDingA/moodiainfo/compare/v0.3.0...v0.4.0
