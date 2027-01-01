///|
/// 自家输出格式的 schema 版本。0.x 不稳，改了就升；1.0 冻结，之后改格式走版本号。
/// 1.1（加法，消费方按「未知键忽略」即兼容）：音频轨新增 8 个可选键、视频轨新增 2 个可选键，**缺证时省略键**（与 1.0 的「缺证写 null」不同），
/// 全部来自各解析器已读事实：`ac3_acmod` / `ac3_lfeon` / `ac3_bsid`（AC-3 / E-AC-3 同步帧头原值）、`mp3_version` / `mp3_layer`（MPEG 音频帧头原值）、
/// `aac_profile`（ADTS 的 profile 字段：0 Main / 1 LC / 2 SSR）、`samples_per_frame`（只对帧长恒定的编码：AC-3 块数 × 256、MPEG 音频按版本 / 层表、AAC 1024；Opus 不给）、
/// `block_align`（WAV fmt 块）、`ref_frames`（AVC SPS 的 max_num_ref_frames）、`matrix_default`（MPEG-2 序列头两个量化矩阵装载标志都为 0）。既有键名与语义一字不变。
/// 1.2（加法，口径同 1.1，缺证省略键）：ISO BMFF 容器层事实——轨道的 `default`（tkhd flags 的 enabled ∧ in_movie）、`alternate_group`（tkhd 的 alternate_group，0 不给）、
/// `stream_size`（该轨完整样本载荷字节数；分片轨取分片载荷）；容器级的 `header_size`（首个 mdat 盒之前的字节）/ `data_size`（唯一的 mdat 盒整盒字节，含盒头；分片文件不给）/
/// `footer_size`（末 mdat 载荷之后的字节；分片文件不给）/ `stream_size`（文件大小减全部 mdat 载荷）。只对顶层盒走查恰好到文件尾且无盒声明越界的文件给。
/// 1.0（冻结）：新增 `Report.is_streamable`（流式布局）、`Report.created` / `Report.modified` 与各轨的 `created` / `modified`（Unix 秒）、
/// `Report.profile`（容器 profile）、视频轨 `profile` / `level` / `tier`（编码档位），全部缺省 null；
/// 0.5 的 `AudioTrack.samples`、`VideoTrack.sampling`、0.4 的 `static_hdr` 等键名与语义一字不变。
/// 0.5（audio_samples1 + mp4_timing1 同版合流）：音频轨新增 `samples`（每声道源采样数，Int64，缺省 null）；
/// 视频轨新增可选嵌套对象 `sampling`（解码样本数 / 解码间隔是否固定 / 最后一个解码采样的 stts 间隔；三项各自缺证各自 null，都没有时整个是 null）。
/// 0.4（mkv_hdr_joint1）：视频轨新增 `static_hdr`（MKV 的 MaxCLL / MaxFALL / MasteringMetadata 原值，缺省 null）；0.3 的时间码结构与其它键不变。
/// 1.3（加法，口径同 1.1 / 1.2，缺证省略键）：码流层与 Matroska 容器层事实——音频轨 `aac_object_type`（AudioSpecificConfig 的 audioObjectType）/ `sbr`（显式 SBR 标志）/
/// `bitrate_mode`（"cbr" / "vbr"）/ `encoder`（MPEG 音频 LAME 扩展的编码器串）；视频轨 `cabac`（PPS 的 entropy_coding_mode_flag）/ `forced`（MKV FlagForced）/ `bitrate_mode`；
/// Report 的 `container_version`（MKV / WebM 的 EBML DocTypeVersion、CAF 文件头的版本；Container 是带载荷的枚举，版本放 Report 级）；`stream_size` / `default` 复用 1.2。既有键名与语义一字不变。
/// 1.4（加法，口径同 1.1–1.3，缺证省略键）：视频轨 `mpeg2_gop_timecode`（MPEG-1/2 码流首个 GOP 头的 time_code，`HH:MM:SS:FF`）/
/// `mpeg2_first_gop_closed`（首个 GOP 头的 closed_gop）；裸流 / MXF / GXF / PS 同一解析。既有键名与语义一字不变；
/// 值变化说明：GXF 的时间码轨 `kind` 由 `data` 改为 `timecode`（它本来就是时间码 Data Definition，此前归错类；0.x 语义修正，非加法）。
/// 1.5（加法，口径同 1.1–1.4，缺证省略键）：视频轨 `vbv_buffer_size`（MPEG-1/2 序列头 vbv_buffer_size_value 与
/// sequence_extension 的 vbv_buffer_size_extension：H.262 §6.3.3 的 (extension << 10) | value，单位 16 × 1024 bit = 2048 字节；
/// 裸流 / MXF / GXF / PS 同一解析）、音频轨 `ac3_service_kind`（AC-3 同步帧头 bsmod 3 位按 A/52 表 5.7 的服务类型：
/// CM / ME / VI / HI / D / C / E，7 按 acmod 分 VO（1/0）或 K；E-AC-3 标准帧头无此字段，不给）。
/// 1.6（加法，缺证省略键）：视频轨 `mpeg2_gop_length`（MPEG-2 图像头扫描：第 1 个 I 到第 2 个 I 之间的图像数，含首 I，
/// 如 I P×11 I → 12）与 `mpeg2_b_frames`（期间有没有 B 帧）；PS / MXF / GXF 逐 PES / 逐元素 / 逐包有界扫头窗，
/// 没扫到第 2 个 I、非法 coding_type、场图像、截断 → 不给；裸流只看 512 字节头窗，不给。
/// 1.7（加法，缺证省略键）：视频轨 `stored_width` / `stored_height`（AVC/HEVC 的编码尺寸，只在等于显示尺寸时不写）、
/// `mxf_wrapping`（MXF 本质封装，按 Essence UL 精确匹配：frame / frame_aes；视频 / 音频轨都可有）、`first_packet_order`
///（MPEG-PS 每条流首个 PES 包在「不同流首次出现」里的序号，视频 / 音频轨都可有）。既有键名与语义一字不变。
pub let schema_version : String = "1.7"

///|
/// 一个文件的读取结果：容器、文件级的事实、标签、轨道、章节。
///
/// 读不到的项是 `None`，不是空串；列表没有就是空数组。
/// JSON 输出按自家 schema，见 `to_json`。
#derive(Debug, Eq)
pub(all) struct Report {
  /// 容器类型。
  container : Container
  /// 文件大小，字节。来自读取器的 `length`。
  file_size : Int64
  /// 容器层的时长。
  duration : Duration?
  /// 容器层声明的总码率，bit/s。文件里没写就是 `None`。
  bitrate : Int64?
  /// 容器 profile：ISO BMFF 按主品牌（`isom` / `iso2` … 系列为 `Base Media`、`M4A ` 为 `M4A`、`qt  ` 为 `QuickTime`），
  /// MXF 为 Operational Pattern（`OP-1a` 这种规范名）。容器没有这个概念就是 `None`。
  profile : String?
  /// 流式布局：索引区在前、媒体数据在后（可以边下边播）为 `Some(true)`，反之为 `Some(false)`。
  /// ISO BMFF 按 `moov` 与首个 `mdat` 的先后判；Matroska / WebM 的元数据在 Segment 头部，恒为 `Some(true)`；
  /// 没有这种头尾布局语义的容器（TS / PS / MXF / 裸流）是 `None`。
  is_streamable : Bool?
  /// 容器写的创建时间，Unix 秒（UTC）。ISO BMFF 取 `mvhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）；
  /// Matroska 取 Info > DateUTC（2001 纪元纳秒换算）；MXF 取 Identification / Preface 的时间戳。没写就是 `None`。
  created : Int64?
  /// 容器写的修改时间，Unix 秒（UTC）。ISO BMFF 取 `mvhd` 的 modification_time；没写就是 `None`。
  modified : Int64?
  /// 容器层的标签，按文件里的顺序。
  tags : Array[Tag]
  /// 轨道，按文件里的顺序。
  tracks : Array[Track]
  /// 章节，按开始时间排。
  chapters : Array[Chapter]
  /// 1.2（可选，缺证省略键）：ISO BMFF 首个 mdat 盒（含盒头）之前的字节数；没有 mdat 或顶层盒走查未恰好到文件尾时不给
  header_size : Int64?
  /// 1.2：ISO BMFF 唯一 mdat 盒的整盒字节数（含盒头）；没有 mdat、多个 mdat、分片文件或走查不完整时不给
  data_size : Int64?
  /// 1.2：ISO BMFF 末 mdat 载荷之后的字节数；没有 mdat、多个 mdat、分片文件或走查不完整时不给
  footer_size : Int64?
  /// 1.2：文件大小减全部 mdat 载荷字节；顶层盒走查未恰好到文件尾时不给
  stream_size : Int64?
  /// 1.3（可选，缺证省略键）：容器版本——Matroska / WebM 的 EBML DocTypeVersion（十进制）、CAF 文件头的版本（解析时已核为 1）；其它容器没有可证的版本事实
  container_version : String?
  /// 1.3：容器级码率模式 "cbr" / "vbr"，由各轨合成：任一轨 vbr → vbr；全部轨 cbr → cbr；有轨无判 → None（在 probe 入口统一合成，各容器不单独填）
  bitrate_mode : String?
}

///|
/// 键值对标签。`key` 是文件里存的原始键（例如 `©ART`、`TIT2`、`TITLE`），不翻译。
/// 同一个键可以出现多次，顺序按文件里的。
#derive(Debug, Eq)
pub(all) struct Tag {
  key : String
  value : String
}

///|
/// 章节。`start`、`end` 是容器时间基上的时长；最后一章的 `end` 文件里不一定有。
#derive(Debug, Eq)
pub(all) struct Chapter {
  title : String?
  start : Duration
  end : Duration?
}

///|
/// 轨道。类型由变体决定；每种轨道是一个结构，读不到的字段是 `None`，不是空串。
///
/// 所有轨道都有的字段：`id`、`codec`、`codec_id`、`title`、`language`、`duration`、`playback_duration`、`bitrate`。
/// `duration` 是源时长，`playback_duration` 是播放时间线上的总长（有编辑表时两者不等，见字段说明）。
/// `codec` 是自家的编码名（`h264`、`hevc`、`prores`、`aac`、`pcm_s16le` …），认不出就是 `None`；
/// `codec_id` 是容器里的原始标识（MP4 的 `avc1`、MKV 的 `V_MPEG4/ISO/AVC`），容器没有标识就是 `None`。
/// `language` 是文件里存的语言代码（MP4、MKV 都是 ISO 639-2 三字母），不翻译。
#derive(Debug, Eq)
pub(all) enum Track {
  Video(VideoTrack)
  Audio(AudioTrack)
  Subtitle(SubtitleTrack)
  Data(DataTrack)
  Timecode(TimecodeTrack)
  Chapter(ChapterTrack)
}

///|
/// 轨道种类的小写名字：`video`、`audio`、`subtitle`、`data`、`timecode`、`chapter`。
/// JSON 的 `kind` 字段用它。
pub fn Track::kind(self : Track) -> String {
  match self {
    Video(_) => "video"
    Audio(_) => "audio"
    Subtitle(_) => "subtitle"
    Data(_) => "data"
    Timecode(_) => "timecode"
    Chapter(_) => "chapter"
  }
}

///|
/// 视频轨的采样计时事实（0.5 起可选嵌套对象；全是**解码采样**口径——容器采样表能证的部分，不是显示帧节奏）。
/// 三项各自缺证就各自 `None`；三项都没有时 `VideoTrack.sampling` 整个是 `None`（JSON 写 null）。
#derive(Debug, Eq)
pub(all) struct VideoSampling {
  /// 解码样本数：MP4 非分片轨 = stts 整表可信且与每张合法 stsz 样本数核得上时的采样总数；
  /// 分片轨 = 每条 trun 声明的条目数之和（只在每条 trun 的条目都解析齐了才给）。计数 Int64，不窄成 Int32。
  samples : Int64?
  /// 解码间隔是否固定：stts 里 count > 0 的条目只有一个不同的 delta → true；≥ 2 个 → false。
  /// 这是解码时间戳的间隔，不是显示节奏：ctts 重排 / 编辑表都会让显示帧间隔与它不同，所以不宣称 CFR / VFR。
  /// 分片轨只有显式逐样本时长的一部分（限读量）时无法证明整轨 → None。
  constant_interval : Bool?
  /// 最后一个解码采样在 stts 里的间隔（最后一个 count > 0 条目的 delta，媒体时间基）。
  /// stts 不写最后样本自身的时长（它只有后继样本的差），这里报的是末条目 delta 的原值——不是最后显示帧的时长。
  /// 分片轨的 trex / tfhd 默认时长不是末样本事实 → None。
  last_interval : Duration?
}

///|
/// 视频轨。`width`、`height` 是采样描述里的编码尺寸（清 aperture 之前），单位像素。
#derive(Debug, Eq)
pub(all) struct VideoTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 编码宽度，像素。
  width : Int32
  /// 编码高度，像素。
  height : Int32
  /// 1.7（可选，缺证省略键）：AVC/HEVC 的编码尺寸（SPS 裁剪前：AVC 为 (w_mbs+1)*16 × (h_mbs+1)*16·fmo，HEVC 为 pic_width/height_in_luma_samples）；
  /// 与显示尺寸相同（无裁剪）时不写——对照工具对无裁剪样片也不报 Stored_Width / Height
  stored_width : Int32?
  stored_height : Int32?
  /// 1.7（可选）：MXF 本质封装（按描述符 Essence UL 精确匹配：SMPTE 386M D-10 Picture → "frame"、SMPTE 382M AES3/BWF → "frame_aes"）；其它 UL 不给
  mxf_wrapping : String?
  /// 1.7（可选）：MPEG-PS 该流首个 PES 包在「不同 stream_id 首次出现」里的序号（第 0 条新流 0、第 1 条 1）；其它容器不给
  first_packet_order : Int32?
  /// 帧率。MP4 从采样表算（时间基 / 常见增量）；变帧率的文件这里是常见值。
  frame_rate : Rational?
  /// 位深，位。
  bit_depth : Int32?
  chroma_subsampling : ChromaFormat?
  color : ColorInfo?
  /// 静态亮度与母版元数据（容器里写的原值，MKV 的 Video > Colour > MaxCLL / MaxFALL / MasteringMetadata），与 `color` 平级。
  /// 没有任何可证子项时整个是 `None`；不由它推断 HDR 标志或制式（是否 HDR 看 `color.transfer`）。
  static_hdr : StaticHdr?
  /// 显示时要顺时针转多少度：0、90、180、270。来自 tkhd 的矩阵。
  rotation : Int32?
  interlaced : Bool?
  /// 采样计时事实（解码样本数 / 解码间隔是否固定 / 末解码采样间隔）；没有可证项时是 `None`。见 `VideoSampling`。
  sampling : VideoSampling?
  /// 编码档位（profile），规范名：AVC 的 `Baseline` / `Constrained Baseline` / `Main` / `High` / `High 10` / `High 4:2:2` /
  /// `High 4:4:4 Predictive`（含 `Intra` 变体），HEVC 的 `Main` / `Main 10` / `Main Still Picture` / `Range Extensions`，
  /// ProRes 的 `422 Proxy` / `422 LT` / `422` / `422 HQ` / `4444` / `4444 XQ`，DNxHD 的 `HD` / `HR` / `LB`，
  /// MPEG-1/2 Video 的 `Simple` / `Main` / `High` / `4:2:2`，VP9 的 `Profile 0` … `Profile 3`，AV1 的 `Main` / `High` / `Professional`。
  /// 只从码流 / 采样描述里写明的事实取；认不出是 `None`。
  profile : String?
  /// 编码档位的级别（level），规范名：AVC 的 `1` / `1b` / `1.1` / `1.3` / `3.1` / `4` …（`level_idc`），
  /// HEVC 的 `2` / `3.1` / `5.1` …（`general_level_idc` ÷ 30），AV1 的 `2.0` / `3.1` …（`seq_level_idx`），
  /// DNxHD 的 `SQ` / `HQ` / `HQX` / `LB`，MPEG-1/2 Video 的 `Low` / `Main` / `High` / `High 1440`。认不出是 `None`。
  level : String?
  /// 编码档位的层级（tier）：HEVC 的 `Main` / `High`（`general_tier_flag`）。没有这个概念的编码是 `None`。
  tier : String?
  /// 这条轨的创建时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）。没写是 `None`。
  created : Int64?
  /// 这条轨的修改时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 modification_time。没写是 `None`。
  modified : Int64?
  /// 1.1（可选，缺证省略键）：AVC SPS 的 max_num_ref_frames
  ref_frames : Int32?
  /// 1.1：MPEG-2 序列头的两个量化矩阵装载标志都为 0（即使用默认矩阵）
  matrix_default : Bool?
  /// 1.2（可选，缺证省略键）：ISO BMFF 的 tkhd flags：track_enabled 且 track_in_movie 为 true；两者任一为假为 false。
  default : Bool?
  /// 1.2：ISO BMFF 的 tkhd alternate_group 原值（0 = 不分组，不给）
  alternate_group : Int32?
  /// 1.2：这条轨的完整样本载荷字节数（ISO BMFF 渐进式轨按 stbl 索引、分片轨按分片载荷）
  stream_size : Int64?
  /// 1.3（可选，缺证省略键）：AVC 的 PPS entropy_coding_mode_flag（ISO BMFF avcC / MKV CodecPrivate / TS Annex-B 同一解析）；多条 PPS 不一致不给
  cabac : Bool?
  /// 1.3：Matroska 的 FlagForced（缺省元素时按规范默认 false）；其它容器没有
  forced : Bool?
  /// 1.3：码率模式 "cbr" / "vbr"：ISO BMFF 按 stsz 齐次（恒定 → cbr、变化 → vbr）与 esds 声明（maxBitrate 与 avgBitrate 相等 → cbr、不等 → vbr）；不可判不给
  bitrate_mode : String?
  /// 1.4（可选，缺证省略键）：MPEG-1/2 视频码流**首个** GOP 头（group_start_code 0xB8）的 time_code，按 MPEG-1 布局解出后格式化 `HH:MM:SS:FF`
  /// （本库语料 drop_frame_flag 均为 0，帧号按 pic 原值）；没有 GOP / marker 位不为 1 / 窗口尾都不给
  mpeg2_gop_timecode : String?
  /// 1.4：首个 GOP 头的 closed_gop_flag（1 = Closed）；没有 GOP 不给
  mpeg2_first_gop_closed : Bool?
  /// 1.5（可选，缺证省略键）：MPEG-1/2 的 VBV 缓冲区大小（字节）= ((vbv_buffer_size_extension << 10) | vbv_buffer_size_value) × 2048
  ///（H.262 §6.3.3：extension 占 18 位值的 bit 10..17），value 与 extension 全 0 时不给；非 MPEG-1/2 不给
  vbv_buffer_size : Int64?
  /// 1.6（可选，缺证省略键）：MPEG-2 图像头扫描得到的 GOP 长度——第 1 个 I 到第 2 个 I 之间的图像数（含首 I，不含第二 I）；
  /// 只认帧图像；没收口 / 非法 / 截断 → 不给
  mpeg2_gop_length : Int32?
  /// 1.6（可选，缺证省略键）：同一 GOP 内有没有 B 帧（picture_coding_type = 3）；与 mpeg2_gop_length 同收同缺
  mpeg2_b_frames : Bool?
}

///|
/// 音频轨。
#derive(Debug, Eq)
pub(all) struct AudioTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 声道数。
  channels : Int32?
  /// 采样率，Hz。
  sample_rate : Int32?
  /// 位深，位。
  bit_depth : Int32?
  /// 每声道源采样数：按现有源时长（`duration`）对应的那条轨、一个声道的采样计数，Int64。
  /// 不是声道合计（立体声 44100 帧仍是 44100）、不是压缩包数 / 帧数（MP3 40 帧 → 46080 采样、ADTS 3 帧 → 3072）、
  /// 不是播放采样（MP3 扣掉 LAME 延迟 / 填充后的 44100 写在 `playback_duration`，不写这里）。
  /// 只在容器自己证出的原始计数上给（WAV 的 fact / data ÷ 块对齐、FLAC STREAMINFO、MP3 索引帧数 × 每帧采样、
  /// ADTS / AC-3 帧链 Σ 块数 × 每块采样、AIFF COMM、CAF pakt 有效帧 / lpcm data ÷ 每包字节）；
  /// 缺 / 坏 / 截断 / 冲突 / 短读一律 `None`，不填零、不由 `duration` 或时长 × 采样率推算。
  samples : Int64?
  /// 这条轨的创建时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）。没写是 `None`。
  created : Int64?
  /// 这条轨的修改时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 modification_time。没写是 `None`。
  modified : Int64?
  /// 1.2（可选，缺证省略键）：ISO BMFF 的 tkhd flags：track_enabled 且 track_in_movie 为 true；两者任一为假为 false。
  default : Bool?
  /// 1.2：ISO BMFF 的 tkhd alternate_group 原值（0 = 不分组，不给）
  alternate_group : Int32?
  /// 1.2：这条轨的完整样本载荷字节数（ISO BMFF 渐进式轨按 stbl 索引、分片轨按分片载荷）
  stream_size : Int64?
  /// 1.1（以下全部可选，缺证省略键）：AC-3 / E-AC-3 的声道模式 acmod 原值（0..7）
  ac3_acmod : Int32?
  /// AC-3 / E-AC-3 有无 LFE 声道
  ac3_lfeon : Bool?
  /// AC-3 / E-AC-3 的 bsid 原值（AC-3 本版 8、E-AC-3 本版 16）
  ac3_bsid : Int32?
  /// MPEG 音频帧头的版本（解析器归一值：1 = MPEG 1、2 = MPEG 2、25 = MPEG 2.5）
  mp3_version : Int32?
  /// MPEG 音频帧头的层字段原值（1 = Layer I、2 = Layer II、3 = Layer III）
  mp3_layer : Int32?
  /// ADTS 的 profile 字段原值（0 Main、1 LC、2 SSR）
  aac_profile : Int32?
  /// 每帧采样数，只对帧长恒定的编码给（AC-3 块数 × 256、MPEG 音频按版本 / 层、AAC 1024）
  samples_per_frame : Int32?
  /// WAV fmt 块的块对齐字节数
  /// 1.3（可选，缺证省略键）：ISO BMFF 的 esds AudioSpecificConfig 的 audioObjectType 原值（2 = AAC LC）；与 ADTS 的 aac_profile 是两套编码，不复用
  block_align : Int32?
  aac_object_type : Int32?
  /// 1.3：AudioSpecificConfig 的 SyncExtension（syncExtensionType 0x2B7，extAOT 5）给出的显式 SBR 标志；没有扩展不给
  sbr : Bool?
  /// 1.3：码率模式 "cbr" / "vbr"：ISO BMFF 按 esds 声明（maxBitrate 与 avgBitrate 相等且 > 0 → cbr、不等 → vbr）或 stsz 齐次；PCM 按 BPS 标志；AC-3 / E-AC-3 按同步帧链闭合；MPEG 音频按帧头 + VBR 索引；FLAC 按帧长变化；不可判不给
  bitrate_mode : String?
  /// 1.3：MPEG 音频 LAME 扩展起点起的编码器串（只采信 LAME / Lavc / Lavf 前缀，到首个非可打印或 NUL 止）
  encoder : String?
  /// 1.5（可选，缺证省略键）：AC-3 的服务类型（同步帧头 bsmod 3 位按 A/52 表 5.7）：CM / ME / VI / HI / D / C / E，
  /// 7 在 acmod = 1（1/0）时为 VO、acmod ≥ 2 时为 K；acmod = 0（1+1）且 bsmod = 7 不给；E-AC-3 标准帧头无 bsmod，不给
  ac3_service_kind : String?
  /// 1.7（可选）：MXF 本质封装（与视频轨同口径：frame / frame_aes）
  mxf_wrapping : String?
  /// 1.7（可选）：MPEG-PS 该流首个 PES 包在「不同 stream_id 首次出现」里的序号
  first_packet_order : Int32?
}

///|
/// 字幕轨。
#derive(Debug, Eq)
pub(all) struct SubtitleTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 这条轨的创建时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）。没写是 `None`。
  created : Int64?
  /// 这条轨的修改时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 modification_time。没写是 `None`。
  modified : Int64?
}

///|
/// 数据轨：不是视频、音频、字幕、时间码的轨道。`handler` 是容器的处理器名（MP4 的 `hdlr`，例如 `meta`、`url `）。
#derive(Debug, Eq)
pub(all) struct DataTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  handler : String?
  /// 这条轨的创建时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）。没写是 `None`。
  created : Int64?
  /// 这条轨的修改时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 modification_time。没写是 `None`。
  modified : Int64?
}

///|
/// MXF 头内时间码轨的一段（Timecode Component，ST 377-1:2019 B.17），只在整轨完整可证时随 `MxfTimecode` 出现。
#derive(Debug, Eq)
pub(all) struct MxfTimecodeSegment {
  /// 15.01 Start Timecode Position：Int64 有符号原值（可负）。
  start_frame : Int64
  /// 15.02 Rounded Timecode Base（= int_part(Edit Rate + 0.5)）。
  base : Int32
  /// 15.03 Drop Frame：00 = false，其它字节 = true（解码器口径，行 985–988）。
  drop_frame : Bool
  /// 02.02 Duration：单位是该轨的编辑单位（Edit Rate 的分子/分母）。
  duration_units : Int64
}

///|
/// MXF 文件头里已证完整的时间码轨（mxf_tc_api1；MP4 的 `tmcd` 轨此字段为 `None`）。
/// 只在 V 的整轨校验通过、所属包可信、TrackID 合法且包内不重号时出现；旧 `tmcd` 五个字段对 MXF 全为 `None`，
/// 不拿首段冒充整轨、不外推。
#derive(Debug, Eq)
pub(all) struct MxfTimecode {
  /// \"material\"（材料包）/ \"source\"（文件源包）
  package_role : String
  /// 所属包的 Instance UID（3C.0A，16 字节，点分大写十六进制）；不是 UMID。
  package_instance_uid : String
  /// 轨的 Edit Rate（4B.01 原分数）。
  edit_rate : Rational
  /// 轨的 Origin（4B.02）；文件没写 → `None`。
  origin : Int64?
  /// 按序列 10.01 引用顺序的全部段。
  segments : Array[MxfTimecodeSegment]
}

///|
/// 时间码轨：MP4 的 `tmcd`（下面字段都是 `tmcd` 盒里的原值）；MXF 头内时间码轨（`codec = "mxf_tc"`）只填 `id` / `codec` /
/// `codec_id`（已证时间码 Data Definition 原 UL）和 `mxf`，旧 `tmcd` 字段全 `None`。
#derive(Debug, Eq)
pub(all) struct TimecodeTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 起始帧号。
  start_frame : Int32?
  /// 每秒多少 tick。
  timescale : Int64?
  /// 一帧多少 tick；帧率是 `timescale / frame_duration`。
  frame_duration : Int32?
  /// 轨道里的帧数。
  frame_count : Int32?
  /// `tmcd` 的标志位，原样。
  flags : Int32?
  /// MXF 头内时间码轨的已证事实；MP4 为 `None`（JSON 里不出现这个键）。
  mxf : MxfTimecode?
  /// 这条轨的创建时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）。没写是 `None`。
  created : Int64?
  /// 这条轨的修改时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 modification_time。没写是 `None`。
  modified : Int64?
}

///|
/// 章节轨：容器用一条轨道存章节时出现（例如 MKV 的 chapter track）。
#derive(Debug, Eq)
pub(all) struct ChapterTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 这条轨的创建时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 creation_time（1904 纪元换算，原值 0 视为未写）。没写是 `None`。
  created : Int64?
  /// 这条轨的修改时间，Unix 秒（UTC）：ISO BMFF 取 `tkhd` 的 modification_time。没写是 `None`。
  modified : Int64?
}

///|
/// 色度采样。`label` 给常见的写法。
#derive(Debug, Eq)
pub(all) enum ChromaFormat {
  Monochrome
  Yuv420
  Yuv422
  Yuv444
}

///|
/// `4:0:0`、`4:2:0`、`4:2:2`、`4:4:4`。
pub fn ChromaFormat::label(self : ChromaFormat) -> String {
  match self {
    Monochrome => "4:0:0"
    Yuv420 => "4:2:0"
    Yuv422 => "4:2:2"
    Yuv444 => "4:4:4"
  }
}

///|
/// 色彩描述。`primaries`、`transfer`、`matrix` 是 ISO/IEC 23091-11（H.273）的整数代码，原样存；
/// `full_range` 为 true 是全范围。文件里没写的项是 `None`。
#derive(Debug, Eq)
pub(all) struct ColorInfo {
  primaries : Int32?
  transfer : Int32?
  matrix : Int32?
  full_range : Bool?
}

///|
/// 静态亮度与母版元数据（容器里写的原值，不是测量值）。
/// `max_cll` / `max_fall` 是最大内容 / 帧平均亮度（cd/m²，无符号整数原值，0 也原样保留——
/// 0 是否等于「未指定」属 CTA-861.3 口径，这里不判）；`mastering` 是母版显示元数据（SMPTE 2086 那组）。
/// 文件里没写的项是 `None`，不填 0、不推断。只有三个都为 `None` 时上层把整个结构留 `None`。
#derive(Debug, Eq)
pub(all) struct StaticHdr {
  max_cll : Int64?
  max_fall : Int64?
  mastering : MasteringDisplay?
}

///|
/// 母版显示元数据：三原色与白点的 CIE-1931 xy 坐标（0.0–1.0）、最大 / 最小亮度（cd/m²，>= 0.0），都是有限原值。
/// 4 字节浮点存进来是加宽后的 Double（例如 f32 的 0.1 是 0.10000000149011612），JSON 照原值写。
/// 顺序固定：红、绿、蓝、白点，不互换。
#derive(Debug, Eq)
pub(all) struct MasteringDisplay {
  red_x : Double?
  red_y : Double?
  green_x : Double?
  green_y : Double?
  blue_x : Double?
  blue_y : Double?
  white_x : Double?
  white_y : Double?
  max_luminance : Double?
  min_luminance : Double?
}
