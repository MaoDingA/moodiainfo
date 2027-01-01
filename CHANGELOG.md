# Changelog

All notable changes to this project are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). This project is pre-1.0: additive report keys bump the
minor version; a change to an existing key's value or meaning is called out explicitly under **Breaking**.

## [Unreleased]

### Report Schema 1.0 → 1.4（加法升版；1.0 的键名、语义与 `required` 一字不变）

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

### Breaking

- GXF 的时间码轨 `kind` 由 `data` 改为 `timecode`（Schema 1.4；它本来就是时间码 Data Definition，此前归错类；`kind` 的枚举值
  `timecode` 早已存在）。按 `kind == data` 过滤 GXF 轨的消费方行为会变；旧 Data 轨的 `handler` 串不再输出。
  `count:other` 把 data / timecode 都算 other，不受影响。

### Added

- 六种外部标准输出（PBCore 2.1 / EBUCore 1.10 / FIMS 1.3 / NISO Z39.87-MIX 2.0 / reVTMD / MPEG-7）接入 Schema 1.2 / 1.3 的新事实。
- 识别 JPEG 2000（JP2 签名盒与 `FF 4F FF 51` 原始码流）与独立 SubRip / ASS / WebVTT 字幕文件：只识别为容器，不出轨；
  字幕内容经 `captions` 子包读取。
- 命令行接入标签块、编码码流与目录包三个子包。
- 对照工装（`tests/oracle/`，字段名只出现在该目录、不进公开 API）：映射表登记扩展语料里对照工具报过的 217 键；接入
  Schema 1.1–1.4 的全部新键（含 `ChannelPositions` / `ChannelLayout` / 显示比换算、TS CodecID、PS Audio.ID、MXF 包角色、
  ColorSpace、MPEG Audio 播放时长窄门、MPEG-2 首 GOP 两键、GXF 时间码轨两格）；工装自测 231 条全过（`selftest --only-g` 139 条）。

### Changed

- MPEG Audio 裸流的码率口径（与对照工具一致）：Info 索引（CBR 带）→ 首帧头声明码率；Xing / VBRI（VBR）→ 音频帧字节
  （索引字节数减索引帧帧长）× 8 ÷ 精确源时长，四舍五入；单轨带索引时容器码率 = 轨码率。
- QuickTime 风格 `mp4a` 条目（版本 1：28 字节基础头 + 16 字节 v1 扩展）的 `esds` 放在 `wave` 子盒里：走查进 `wave` 一层
  （深度上限 2；第二张 / 越界 / 体超限规则不变），`codec_id` 对 14 份核心语料的 AAC 轨 10/10 写 `mp4a-40-2`（此前 9/10）。
  `aac_object_type` / `sbr` / `samples_per_frame` 与 `aac_rate` 同受一道门：esds 走坏时不外露残留值。
- 对照工装的无损名单补入 rawvideo。

### Fixed

- 裸 TrueHD / MLP 的采样率与声道数：此前读在 major sync 的签名字节，现按 sync 后第 1 字节高 4 位读采样率码，声道按主呈现
  5 位声道图（每组 1–2 声道求和）。
- NISO-MIX 输出对 `mix:formatVersion` 的误读。
- Windows 上包扫描测试的临时目录路径（相对 `_build/` 而非绝对路径）。

[Unreleased]: https://github.com/MaoDingA/moodiainfo/compare/v0.3.0...HEAD
