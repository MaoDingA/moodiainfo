# MediaInfo 26.12 对照报告

语料：`tests/corpus/samples`（仓库内默认语料；样本以 tests/corpus/generate.mbtx 重生成，sha256 见 tests/corpus/MANIFEST.md）（14 个样本）；我们的输出来源：`moon run src/cmd/main --target native -- --json {file}`。
覆盖率 = 相等 ÷ (相等 + 不同 + 漏报 + 待核 + 未接通)，只算 mapping.tsv 里 status=map / pending 的行；out_of_scope 不进分母，unverified（没样本）单列，多报单列。

**未接通 0/14 个样本**（我们的 JSON 整个拿不到：命令失败、输出不是 JSON、或还没接 CLI）——这些字段进分母、记「未接通」，和「正常漏报」分开列。

| 类别 | 核心 相等/可验证 | 长尾 相等/可验证 | 未定 相等/可验证 | 全部 |
|---|---|---|---|---|
| container | 126/181 | 1/60 | 0/0 | 127/241 |
| video | 113/215 | 0/132 | 0/0 | 113/347 |
| audio | 75/132 | 0/158 | 0/0 | 75/290 |
| subtitle | 3/6 | 0/13 | 0/0 | 3/19 |
| chapter | 0/0 | 0/0 | 0/0 | 0/0 |
| tags | 0/12 | 0/0 | 0/0 | 0/12 |
| output | — | — | — | 无样本（未验证） |
| unmapped | — | — | — | 0（语料里出现的键都已登记进 mapping.tsv） |
| **合计** | **317/546** | 1/363 | 0/0 | **318/909** |

结果分布（全部）：{'extra': 39, 'na': 1079, 'equal': 318, 'missing': 543, 'diff': 27, 'pending': 21}

## 未接通的字段（按出现次数；样本级原因见上）

| 次数 | 类别 | MI 轨 | MI 字段 |
|---|---|---|---|

## 正常漏报（我们的 JSON 有，这个字段没有；按出现次数）

| 次数 | 类别 | MI 轨 | MI 字段 | 我们的字段 |
|---|---|---|---|---|
| 14 | container | General | `StreamSize` | `-` |
| 12 | container | General | `HeaderSize` | `-` |
| 12 | container | General | `DataSize` | `-` |
| 12 | container | General | `FooterSize` | `-` |
| 12 | container | General | `IsStreamable` | `-` |
| 12 | container | General | `Encoded_Date` | `-` |
| 12 | container | General | `Tagged_Date` | `-` |
| 12 | audio | Audio | `BitRate_Mode` | `-` |
| 12 | audio | Audio | `ChannelPositions` | `-` |
| 12 | audio | Audio | `ChannelLayout` | `-` |
| 12 | audio | Audio | `SamplingCount` | `-` |
| 12 | audio | Audio | `StreamSize` | `-` |
| 12 | audio | Audio | `Default` | `-` |
| 12 | audio | Audio | `AlternateGroup` | `-` |
| 12 | audio | Audio | `Encoded_Date` | `-` |
| 12 | audio | Audio | `Tagged_Date` | `-` |
| 12 | tags | General | `Encoded_Application` | `tags[tag:©too].value` |
| 11 | video | Video | `Format_Profile` | `-` |
| 11 | video | Video | `PixelAspectRatio` | `-` |
| 11 | video | Video | `DisplayAspectRatio` | `track.pixel_aspect_ratio` |
| 11 | video | Video | `FrameRate_Mode` | `-` |
| 11 | video | Video | `FrameCount` | `-` |
| 11 | video | Video | `ColorSpace` | `-` |
| 11 | video | Video | `ChromaSubsampling` | `track.chroma_subsampling` |
| 11 | video | Video | `ScanType` | `track.interlaced` |
| 11 | video | Video | `StreamSize` | `-` |
| 11 | video | Video | `Encoded_Library` | `-` |
| 11 | video | Video | `Encoded_Date` | `-` |
| 11 | video | Video | `Tagged_Date` | `-` |
| 10 | video | Video | `Format_Level` | `-` |
| 10 | video | Video | `BitDepth` | `track.bit_depth` |
| 10 | audio | Audio | `Format_AdditionalFeatures` | `-` |
| 10 | audio | Audio | `Format_Settings_SBR` | `-` |
| 10 | audio | Audio | `SamplesPerFrame` | `-` |
| 10 | audio | Audio | `FrameRate` | `track.samples_per_frame` |
| 10 | audio | Audio | `FrameCount` | `-` |
| 9 | container | General | `Format_Profile` | `-` |
| 9 | video | Video | `Encoded_Library_Name` | `-` |
| 9 | video | Video | `Encoded_Library_Version` | `-` |
| 9 | video | Video | `Encoded_Library_Settings` | `-` |
| 8 | audio | Audio | `Source_Duration` | `-` |
| 8 | audio | Audio | `Source_Duration_LastFrame` | `-` |
| 8 | audio | Audio | `Source_StreamSize` | `-` |
| 8 | audio | Audio | `extra.Source_Delay` | `-` |
| 8 | video | Video | `Format_Settings_CABAC` | `-` |
| 8 | video | Video | `Format_Settings_RefFrames` | `-` |
| 4 | container | General | `OverallBitRate_Mode` | `-` |
| 3 | container | General | `CodecID_Version` | `-` |
| 2 | container | General | `Duration` | `duration` |
| 2 | video | Video | `FrameRate_Minimum` | `-` |
| 2 | video | Video | `FrameRate_Maximum` | `-` |
| 2 | video | Video | `Format_Version` | `-` |
| 2 | video | Video | `BitRate_Mode` | `-` |
| 1 | video | Video | `Format_Tier` | `-` |
| 1 | video | Video | `colour_range` | `track.color.full_range` |
| 1 | video | Video | `Format_Commercial_IfAny` | `-` |
| 1 | video | Video | `colour_description_present` | `track.color` |
| 1 | container | Other | `Format` | `track.codec` |
| 1 | container | Other | `FrameRate` | `track.frame_rate` |
| 1 | container | Other | `Language` | `track.language` |
| 1 | container | Other | `Default` | `-` |
| 1 | container | Other | `extra.Encoded_Date` | `-` |
| 1 | container | Other | `extra.Tagged_Date` | `-` |
| 1 | video | Video | `Delay` | `-` |
| 1 | video | Video | `Delay_DropFrame` | `-` |
| 1 | video | Video | `Delay_Settings` | `-` |
| 1 | audio | Audio | `ChannelLayout_Original` | `-` |
| 1 | audio | Audio | `Delay` | `-` |
| 1 | audio | Audio | `Delay_DropFrame` | `-` |
| 1 | audio | Audio | `Video_Delay` | `-` |
| 1 | subtitle | Text | `Format` | `track.codec` |
| 1 | subtitle | Text | `MuxingMode` | `-` |
| 1 | subtitle | Text | `Duration_FirstFrame` | `-` |
| 1 | subtitle | Text | `BitRate_Mode` | `-` |
| 1 | subtitle | Text | `BitRate` | `-` |
| 1 | subtitle | Text | `StreamSize` | `-` |
| 1 | subtitle | Text | `FrameRate` | `-` |
| 1 | subtitle | Text | `FrameRate_Num` | `-` |
| 1 | subtitle | Text | `FrameRate_Den` | `-` |
| 1 | subtitle | Text | `FrameCount` | `-` |
| 1 | subtitle | Text | `Events_Total` | `-` |
| 1 | subtitle | Text | `Default` | `-` |
| 1 | subtitle | Text | `Forced` | `-` |
| 1 | subtitle | Text | `AlternateGroup` | `-` |
| 1 | subtitle | Text | `Encoded_Date` | `-` |
| 1 | subtitle | Text | `Tagged_Date` | `-` |
| 1 | audio | Audio | `BitRate` | `track.bitrate` |

## 待核（MediaInfo 报了、含义没核清；进分母，不给相等）

| 次数 | 类别 | MI 轨 | MI 字段 | 我们的字段 |
|---|---|---|---|---|
| 10 | video | Video | `Sampled_Width` | `-` |
| 10 | video | Video | `Sampled_Height` | `-` |
| 1 | container | Other | `TimeCode_Stripped` | `track.flags` |

## 差异登记（两边都有、值不同）

| 样本 | MI 轨 | MI 字段 | MI 值 | 我们 | 说明 |
|---|---|---|---|---|---|
| hevc_mp4.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| hevc_mp4.mp4 | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| audio_m4a.m4a | General | `Format` | MP4 | M4A | MediaInfo 的容器名 → 我们的 label |
| audio_m4a.m4a | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| audio_m4a.m4a | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| fmp4_frag.mp4 | General | `OverallBitRate` | 388504 | 388450 | MI 由 FileSize/Duration 算出；我们的 bitrate 按文件字节数 × 8 ÷ 时长计算（实测值，不取文件声明值）；两者口径不同的行只列数、不归因 |
| fmp4_frag.mp4 | Video | `BitRate` | 308437 | 308441 | MI 多由流大小 / 时长算出；我们按样本载荷 × 8 ÷ 源时长计算（实测值，不取文件声明值）；不同的行只列数、不归因 |
| fmp4_frag.mp4 | Video | `FrameRate` | 24.712 | 25.000 | 三位小数；30000/1001 显示 29.970 |
| fmp4_frag.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| fmp4_frag.mp4 | Audio | `BitRate` | 69000 | 69734 | MI 多由流大小 / 时长算出（分片 AAC 一例报 69000）；我们按样本载荷 × 8 ÷ 源时长计算（同例 69734）；只列数、不归因 |
| fmp4_sep_moof.mp4 | General | `OverallBitRate` | 388757 | 388703 | MI 由 FileSize/Duration 算出；我们的 bitrate 按文件字节数 × 8 ÷ 时长计算（实测值，不取文件声明值）；两者口径不同的行只列数、不归因 |
| fmp4_sep_moof.mp4 | Video | `BitRate` | 308437 | 308441 | MI 多由流大小 / 时长算出；我们按样本载荷 × 8 ÷ 源时长计算（实测值，不取文件声明值）；不同的行只列数、不归因 |
| fmp4_sep_moof.mp4 | Video | `FrameRate` | 24.712 | 25.000 | 三位小数；30000/1001 显示 29.970 |
| fmp4_sep_moof.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| fmp4_sep_moof.mp4 | Audio | `BitRate` | 69000 | 69734 | MI 多由流大小 / 时长算出（分片 AAC 一例报 69000）；我们按样本载荷 × 8 ÷ 源时长计算（同例 69734）；只列数、不归因 |
| timecode_mov_qt.mov | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| timecode_mov_qt.mov | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| subs_mov_text_mp4.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| subs_mov_text_mp4.mp4 | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| trunc_mdat_last_byte.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| trunc_mdat_last_byte.mp4 | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| trunc_moov_last_byte.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| trunc_moov_last_byte.mp4 | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| h264_aac_mp4_faststart.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| h264_aac_mp4_faststart.mp4 | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |
| h264_aac_mp4_tail_moov.mp4 | Audio | `CodecID` | mp4a-40-2 | mp4a | MI 在 mp4a 后面拼 esds 的 objectType（mp4a-40-2），我们 codec_id 只放采样描述类型，差异登记 |
| h264_aac_mp4_tail_moov.mp4 | Audio | `Duration` | 2.000 | 2.023 | 毫秒 |

## 多报（我们有、MediaInfo 没报；不进分母）

| 次数 | 类别 | MI 轨 | MI 字段 | 我们的字段 |
|---|---|---|---|---|
| 13 | container | General | `TextCount` | `count:subtitle` |
| 13 | container | General | `OtherCount` | `count:other` |
| 3 | container | General | `VideoCount` | `count:video` |
| 2 | container | General | `Format` | `container.label` |
| 2 | container | General | `AudioCount` | `count:audio` |
| 2 | video | Video | `FrameRate_Num` | `track.frame_rate` |
| 2 | video | Video | `FrameRate_Den` | `track.frame_rate` |
| 2 | audio | Audio | `Compression_Mode` | `track.codec` |

## 未验证（没样本；不进分母）

| 次数 | 类别 | MI 轨 | MI 字段 |
|---|---|---|---|

## 分母对账（mapping.tsv × 本次结果）

进分母的只有 status=map / pending 的行；每行的「可比次数」= 相等 + 不同 + 漏报 + 待核 + 未接通，也就是 MediaInfo 在语料上报出这个字段的次数。

| 层 | 类别 | MI 轨 | MI 字段 | 我们的字段 | 可比次数 | 结果 |
|---|---|---|---|---|---|---|
| core | container | General | `Format` | `container.label` | 12 | equal=11，diff=1 |
| core | container | General | `Format_Profile` | `-` | 9 | missing=9 |
| core | container | General | `CodecID` | `container.brands[0]` | 12 | equal=12 |
| longtail | container | General | `CodecID_Version` | `-` | 3 | missing=3 |
| core | container | General | `CodecID_Compatible` | `container.brands` | 12 | equal=12 |
| core | container | General | `FileSize` | `file_size` | 14 | equal=14 |
| core | container | General | `Duration` | `duration` | 12 | equal=10，missing=2 |
| core | container | General | `OverallBitRate` | `bitrate` | 12 | equal=10，diff=2 |
| longtail | container | General | `OverallBitRate_Mode` | `-` | 4 | missing=4 |
| core | container | General | `VideoCount` | `count:video` | 11 | equal=11 |
| core | container | General | `AudioCount` | `count:audio` | 12 | equal=12 |
| core | container | General | `TextCount` | `count:subtitle` | 1 | equal=1 |
| core | container | General | `OtherCount` | `count:other` | 1 | equal=1 |
| longtail | container | General | `StreamSize` | `-` | 14 | missing=14 |
| longtail | container | General | `HeaderSize` | `-` | 12 | missing=12 |
| longtail | container | General | `DataSize` | `-` | 12 | missing=12 |
| longtail | container | General | `FooterSize` | `-` | 12 | missing=12 |
| core | container | General | `IsStreamable` | `-` | 12 | missing=12 |
| core | container | General | `Encoded_Date` | `-` | 12 | missing=12 |
| core | container | General | `Tagged_Date` | `-` | 12 | missing=12 |
| core | container | * | `@type` | `track.kind` | 25 | equal=25 |
| core | container | Other | `Type` | `track.kind` | 1 | equal=1 |
| core | container | Other | `Format` | `track.codec` | 1 | missing=1 |
| core | container | Other | `ID` | `track.id` | 1 | equal=1 |
| core | container | Other | `Duration` | `track.duration` | 1 | equal=1 |
| core | container | Other | `FrameRate` | `track.frame_rate` | 1 | missing=1 |
| core | container | Other | `FrameRate_Num` | `track.timescale` | 1 | equal=1 |
| core | container | Other | `FrameRate_Den` | `track.frame_duration` | 1 | equal=1 |
| core | container | Other | `FrameCount` | `track.frame_count` | 1 | equal=1 |
| core | container | Other | `TimeCode_FirstFrame` | `track.start_frame` | 1 | equal=1 |
| longtail | container | Other | `TimeCode_LastFrame` | `track.start_frame` | 1 | equal=1 |
| longtail（待核） | container | Other | `TimeCode_Stripped` | `track.flags` | 1 | pending=1 |
| core | container | Other | `Language` | `track.language` | 1 | missing=1 |
| longtail | container | Other | `Default` | `-` | 1 | missing=1 |
| core | container | Other | `extra.Encoded_Date` | `-` | 1 | missing=1 |
| core | container | Other | `extra.Tagged_Date` | `-` | 1 | missing=1 |
| core | video | Video | `ID` | `track.id` | 11 | equal=11 |
| core | video | Video | `Format` | `track.codec` | 11 | equal=11 |
| longtail | video | Video | `Format_Commercial_IfAny` | `-` | 1 | missing=1 |
| longtail | video | Video | `Format_Version` | `-` | 2 | missing=2 |
| core | video | Video | `Format_Profile` | `-` | 11 | missing=11 |
| core | video | Video | `Format_Level` | `-` | 10 | missing=10 |
| longtail | video | Video | `Format_Tier` | `-` | 1 | missing=1 |
| longtail | video | Video | `Format_Settings_CABAC` | `-` | 8 | missing=8 |
| longtail | video | Video | `Format_Settings_RefFrames` | `-` | 8 | missing=8 |
| core | video | Video | `CodecID` | `track.codec_id` | 11 | equal=11 |
| core | video | Video | `Duration` | `track.duration` | 11 | equal=11 |
| core | video | Video | `BitRate` | `track.bitrate` | 11 | equal=9，diff=2 |
| longtail | video | Video | `BitRate_Mode` | `-` | 2 | missing=2 |
| core | video | Video | `Width` | `track.width` | 11 | equal=11 |
| core | video | Video | `Height` | `track.height` | 11 | equal=11 |
| longtail（待核） | video | Video | `Sampled_Width` | `-` | 10 | pending=10 |
| longtail（待核） | video | Video | `Sampled_Height` | `-` | 10 | pending=10 |
| longtail | video | Video | `PixelAspectRatio` | `-` | 11 | missing=11 |
| longtail | video | Video | `DisplayAspectRatio` | `track.pixel_aspect_ratio` | 11 | missing=11 |
| core | video | Video | `Rotation` | `track.rotation` | 11 | equal=11 |
| core | video | Video | `FrameRate_Mode` | `-` | 11 | missing=11 |
| core | video | Video | `FrameRate` | `track.frame_rate` | 11 | equal=9，diff=2 |
| core | video | Video | `FrameRate_Num` | `track.frame_rate` | 9 | equal=9 |
| core | video | Video | `FrameRate_Den` | `track.frame_rate` | 9 | equal=9 |
| longtail | video | Video | `FrameRate_Minimum` | `-` | 2 | missing=2 |
| longtail | video | Video | `FrameRate_Maximum` | `-` | 2 | missing=2 |
| core | video | Video | `FrameCount` | `-` | 11 | missing=11 |
| longtail | video | Video | `ColorSpace` | `-` | 11 | missing=11 |
| core | video | Video | `ChromaSubsampling` | `track.chroma_subsampling` | 11 | missing=11 |
| core | video | Video | `BitDepth` | `track.bit_depth` | 10 | missing=10 |
| core | video | Video | `ScanType` | `track.interlaced` | 11 | missing=11 |
| longtail | video | Video | `StreamSize` | `-` | 11 | missing=11 |
| longtail | video | Video | `Encoded_Library` | `-` | 11 | missing=11 |
| longtail | video | Video | `Encoded_Library_Name` | `-` | 9 | missing=9 |
| longtail | video | Video | `Encoded_Library_Version` | `-` | 9 | missing=9 |
| longtail | video | Video | `Encoded_Library_Settings` | `-` | 9 | missing=9 |
| core | video | Video | `Encoded_Date` | `-` | 11 | missing=11 |
| core | video | Video | `Tagged_Date` | `-` | 11 | missing=11 |
| core | video | Video | `colour_range` | `track.color.full_range` | 1 | missing=1 |
| core | video | Video | `colour_primaries` | `track.color.primaries` | 0 |  |
| core | video | Video | `transfer_characteristics` | `track.color.transfer` | 0 |  |
| core | video | Video | `matrix_coefficients` | `track.color.matrix` | 0 |  |
| longtail | video | Video | `colour_description_present` | `track.color` | 1 | missing=1 |
| longtail | video | Video | `Delay` | `-` | 1 | missing=1 |
| longtail | video | Video | `Delay_DropFrame` | `-` | 1 | missing=1 |
| longtail | video | Video | `Delay_Settings` | `-` | 1 | missing=1 |
| core | audio | Audio | `ID` | `track.id` | 12 | equal=12 |
| core | audio | Audio | `Format` | `track.codec` | 12 | equal=12 |
| longtail | audio | Audio | `Format_AdditionalFeatures` | `-` | 10 | missing=10 |
| longtail | audio | Audio | `Format_Settings_SBR` | `-` | 10 | missing=10 |
| core | audio | Audio | `CodecID` | `track.codec_id` | 12 | equal=2，diff=10 |
| core | audio | Audio | `Duration` | `track.duration` | 12 | equal=4，diff=8 |
| longtail | audio | Audio | `Source_Duration` | `-` | 8 | missing=8 |
| longtail | audio | Audio | `Source_Duration_LastFrame` | `-` | 8 | missing=8 |
| longtail | audio | Audio | `Source_StreamSize` | `-` | 8 | missing=8 |
| longtail | audio | Audio | `extra.Source_Delay` | `-` | 8 | missing=8 |
| longtail | audio | Audio | `BitRate_Mode` | `-` | 12 | missing=12 |
| core | audio | Audio | `BitRate` | `track.bitrate` | 12 | equal=9，diff=2，missing=1 |
| core | audio | Audio | `Channels` | `track.channels` | 12 | equal=12 |
| longtail | audio | Audio | `ChannelPositions` | `-` | 12 | missing=12 |
| longtail | audio | Audio | `ChannelLayout` | `-` | 12 | missing=12 |
| longtail | audio | Audio | `ChannelLayout_Original` | `-` | 1 | missing=1 |
| longtail | audio | Audio | `SamplesPerFrame` | `-` | 10 | missing=10 |
| core | audio | Audio | `SamplingRate` | `track.sample_rate` | 12 | equal=12 |
| core | audio | Audio | `SamplingCount` | `-` | 12 | missing=12 |
| longtail | audio | Audio | `FrameRate` | `track.samples_per_frame` | 10 | missing=10 |
| longtail | audio | Audio | `FrameCount` | `-` | 10 | missing=10 |
| core | audio | Audio | `Compression_Mode` | `track.codec` | 10 | equal=10 |
| core | audio | Audio | `BitDepth` | `track.bit_depth` | 2 | equal=2 |
| longtail | audio | Audio | `StreamSize` | `-` | 12 | missing=12 |
| longtail | audio | Audio | `Default` | `-` | 12 | missing=12 |
| longtail | audio | Audio | `AlternateGroup` | `-` | 12 | missing=12 |
| core | audio | Audio | `Encoded_Date` | `-` | 12 | missing=12 |
| core | audio | Audio | `Tagged_Date` | `-` | 12 | missing=12 |
| longtail | audio | Audio | `Delay` | `-` | 1 | missing=1 |
| longtail | audio | Audio | `Delay_DropFrame` | `-` | 1 | missing=1 |
| longtail | audio | Audio | `Video_Delay` | `-` | 1 | missing=1 |
| core | subtitle | Text | `ID` | `track.id` | 1 | equal=1 |
| core | subtitle | Text | `Format` | `track.codec` | 1 | missing=1 |
| longtail | subtitle | Text | `MuxingMode` | `-` | 1 | missing=1 |
| core | subtitle | Text | `CodecID` | `track.codec_id` | 1 | equal=1 |
| core | subtitle | Text | `Duration` | `track.duration` | 1 | equal=1 |
| longtail | subtitle | Text | `Duration_FirstFrame` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `BitRate_Mode` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `BitRate` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `StreamSize` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `FrameRate` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `FrameRate_Num` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `FrameRate_Den` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `FrameCount` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `Events_Total` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `Default` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `Forced` | `-` | 1 | missing=1 |
| longtail | subtitle | Text | `AlternateGroup` | `-` | 1 | missing=1 |
| core | subtitle | Text | `Encoded_Date` | `-` | 1 | missing=1 |
| core | subtitle | Text | `Tagged_Date` | `-` | 1 | missing=1 |
| core | tags | General | `Encoded_Application` | `tags[tag:©too].value` | 12 | missing=12 |
| longtail | tags | General | `Encoded_Library` | `-` | 0 |  |
| core | chapter | Menu | `ID` | `track.id` | 0 |  |
| core | chapter | Menu | `Format` | `track.codec` | 0 |  |
| core | chapter | Menu | `CodecID` | `track.codec_id` | 0 |  |
| core | chapter | Menu | `Duration` | `track.duration` | 0 |  |
| core | chapter | Menu | `Language` | `track.language` | 0 |  |
| longtail | chapter | Menu | `extra.Menu_For` | `-` | 0 |  |
| core | chapter | Menu | `extra._HH_MM_SS_mmm` | `chapters[]` | 0 |  |
| longtail | chapter | Menu | `extra.BitRate_Mode` | `-` | 0 |  |
| core | chapter | Menu | `extra.Encoded_Date` | `-` | 0 |  |
| core | chapter | Menu | `extra.Tagged_Date` | `-` | 0 |  |

小计：核心 546，长尾 363，未定 0，全部 909。

### status=out_of_scope：不进分母的行，按理由归类

- **MediaInfo 标注自己的读取来源，不是文件里的事实**（8）：Video.`colour_description_present_Source`、Video.`colour_primaries_Source`、Video.`transfer_characteristics_Source`、Video.`matrix_coefficients_Source`、Video.`colour_range_Source`、Video.`Delay_Source`、Audio.`extra.Source_Delay_Source`、Audio.`Delay_Source`
- **同一事实已在别处进分母（镜像 / 并入 / 显示版 / 由 codec_id 唯一决定），不重复计**（7）：General.`Format_Commercial_IfAny`、General.`FrameRate`、General.`FrameCount`、Video.`extra.CodecConfigurationBox`、Audio.`Format_Settings_Endianness`、Audio.`Format_Settings_Sign`、Menu.`extra.BitRate_Mode_String`
- **文件系统派生（文件名后缀、文件时间戳），不是文件里写的事实**（5）：General.`FileExtension`、General.`File_Created_Date`、General.`File_Created_Date_Local`、General.`File_Modified_Date`、General.`File_Modified_Date_Local`
- **完整性检查（项目立项时裁掉的超越项），不扩项**（2）：General.`extra.ConformanceErrors`、General.`extra.IsTruncated`
- **结构信息（数组顺序、两条 Menu 轨的序号），不是文件里的事实**（2）：*.`StreamOrder`、Menu.`@typeorder`

小计 24 行。

### 官方表计数与 mapping 计数的差别（之前的 31 与 36）

`oracle.mbtx official` 只对**官方参数表里有名字的行**计数：现在是 18 行 out_of_scope；mapping.tsv 里一共 24 行，多出来的是 MediaInfo 运行时才生成的键（General.`extra.ConformanceErrors`、General.`extra.IsTruncated`、Video.`extra.CodecConfigurationBox`、Audio.`extra.Source_Delay_Source`、Menu.`@typeorder`、Menu.`extra.BitRate_Mode_String`），不在 `--Info-Parameters` 里。口径校正前这两个数是 31 和 36（当时多出的 5 个动态键里有 4 个是章节相关的 extra.* / @typeorder / StreamOrder，现在 Menu 的两个 extra 日期已进分母；`Menu.StreamOrder`、`Menu.@type` 两条和通配行重复，已删，由 `*` 行管）。校正后从 out_of_scope 回到分母的有 11 行：`General.IsStreamable`、`Other.TimeCode_LastFrame`、`Other.extra.Encoded_Date`、`Other.extra.Tagged_Date`、`Video.DisplayAspectRatio`、`Video.colour_description_present`、`Audio.FrameRate`、`Audio.Compression_Mode`、`Text.MuxingMode`、`Menu.extra.Encoded_Date`、`Menu.extra.Tagged_Date`。

### status=pending：已报但含义没核清，进分母、不给相等

- Other.`TimeCode_Stripped`：语料上 1 次 —— 待核：tmcd 标志位含义（Apple 规范）没核清；核过前按可见缺口计，不给相等、不算无样本
- Video.`Sampled_Width`：语料上 10 次 —— 待核：本语料里和 Width 相同，clap（清 aperture）场景没样本；核过前按可见缺口计，不拿 width 冒充相等
- Video.`Sampled_Height`：语料上 10 次 —— 待核：同上

小计 21 次。以前按「未验证」单列、不进分母，会让满分虚高；现在是可见缺口。（之前报的 23 次多算了 2 次：旧逻辑在 MediaInfo 没报这个字段的样本上也记了一次未验证，现在只在它真报了时记待核。）

### 历史基线与当前分母（同一批 14 个样本；前两行仅为历史）

| 版本 | 口径 | 核心 | 长尾 | 合计 |
|---|---|---|---|---|
| 历史：第 1 轮基线（无 JSON 输出） | 只按语料出现的键映射，31 项排除、6 项未验证不进分母 | 0/521 | 0/313 | 0/834 |
| 历史：官方全表守门（无 JSON 输出） | 语料出现未登记的键按漏报计，补 4 个键；章节键改正 | 0/522 | 0/318 | 0/840 |
| 当前口径分母 | 口径校正：11 项技术事实回归分母、3 项改待核进分母、未映射键层级「未定」 | 546 | 363 | 909 |

旧基线记录保留不改，数字只增不减：每次口径变化都把之前被排除的事实请回分母，所以覆盖率不会因为改口径而变高。

### 未接通 vs 正常漏报

未接通 = 我们的 JSON 整个拿不到（命令失败、输出不是 JSON、CLI 还没接），样本级原因在报告开头；正常漏报 = 我们的 JSON 有、这个字段没有。两种都进分母，分开列是为了看清楚缺口在哪一层。

### 缺样本 / 没报（na）：1079 次

MediaInfo 在该样本上没报这个字段（没有章节轨、ProRes 没有 Format_Level…）。既不算相等也不算漏报。章节的键格式已在本地用 ffmpeg 造的 2 章节 MP4/MOV 上核过（样本不入库，造法见 README），语料补了章节样本这些行就从 na 变成可比。

### 官方参数表对账（四个口径分开数，再桥接）

- 官方参数条目 **1825**（按 (流类型, 参数名) 逐条数；同名键在不同流类型里算不同条目） = 被规则覆盖 **159** + 没规则 **1666**。各流类型条目 / 已覆盖：General 360/31，Video 399/53，Audio 285/34，Text 305/20，Other 193/14，Image 182/1，Menu 101/6。
- 映射规则 **168** 条（mapping.tsv 一行一条，同一条只数一次） = 进分母 map 141 + 待核 pending 3 + 排除 out_of_scope 24 + 没样本 unverified 0。
- 桥接：覆盖条目的规则只有 **153** 条，却覆盖了 159 个条目，差 6 来自通配规则（mi_type=*，一条管所有流类型）：`*.StreamOrder` 覆盖 7 个条目。
- 不在官方表里的运行时动态键 **15** 条规则（extra.*、@type、@typeorder、章节表），覆盖 0 个官方条目：`General.extra.ConformanceErrors`、`General.extra.IsTruncated`、`*.@type`、`Other.extra.Encoded_Date`、`Other.extra.Tagged_Date`、`Video.extra.CodecConfigurationBox`、`Audio.extra.Source_Delay`、`Audio.extra.Source_Delay_Source`、`Menu.@typeorder`、`Menu.extra.Menu_For`、`Menu.extra._HH_MM_SS_mmm`、`Menu.extra.BitRate_Mode`、`Menu.extra.BitRate_Mode_String`、`Menu.extra.Encoded_Date`、`Menu.extra.Tagged_Date`。
- 重复规则：无。
- 语料观测：**154** 个不同的 (流类型, 键)，共 **1032** 次出现。
- 这四个口径互不相加：覆盖率分母（909）按「样本 × 规则 × MediaInfo 报了的字段」数，和上面的条目数 / 规则数是两套账。

### 基线说明

0/N 是本库还没有 JSON 输出时的漏报基线，**仅为历史**；当前成绩以本次 diff 结果为准（相等 ÷ 分母，见上表）。命令跑不起来 / 输出不是 JSON 的样本记「未接通」进分母，与正常漏报分开列。
