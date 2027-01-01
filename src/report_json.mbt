///|
/// 自家 JSON 格式：扁平对象、键按固定顺序、`None` 写成 `null`、Int64 原样写成数字。
///
/// 不用 `#derive(ToJson)`：core 把 Int64 写成字符串，枚举写成 `{"变体": …}`，
/// 轨道要的是 `kind` 字段加平铺的字段。这里只手写映射，转义和排版仍交给 `@json`。
///
/// ```mbt check
/// test {
///   let report : @moodiainfo.Report = {
///     container: @moodiainfo.Isobmff([]),
///     file_size: 7L,
///     duration: None,
///     bitrate: None,
///     profile: None,
///     is_streamable: None,
///     created: None,
///     modified: None,
///     tags: [],
///     tracks: [],
///     chapters: [],
///     header_size: None,
///     data_size: None,
///     footer_size: None,
///     stream_size: None,
///     container_version: None,
///     bitrate_mode: None,
///   }
///   inspect(
///     report.to_json_string(),
///     content=(
///       #|{
///       #|  "schema_version": "1.7",
///       #|  "container": {
///       #|    "kind": "isobmff",
///       #|    "label": "QuickTime",
///       #|    "brands": []
///       #|  },
///       #|  "file_size": 7,
///       #|  "duration": null,
///       #|  "bitrate": null,
///       #|  "profile": null,
///       #|  "is_streamable": null,
///       #|  "created": null,
///       #|  "modified": null,
///       #|  "tags": [],
///       #|  "tracks": [],
///       #|  "chapters": []
///       #|}
///     ),
///   )
/// }
/// ```
pub fn Report::to_json_string(self : Report, indent~ : Int32 = 2) -> String {
  ToJson::to_json(self).stringify(indent~)
}

///|
pub impl ToJson for Report with fn to_json(self) {
  json_object(
    [
      ("schema_version", @json.Json::string(schema_version)),
      ("container", ToJson::to_json(self.container)),
      ("file_size", json_int64(self.file_size)),
      ("duration", json_opt(self.duration)),
      ("bitrate", json_opt_i64(self.bitrate)),
      // 1.0 新增的四个容器级键紧跟码率：profile / is_streamable / created / modified，缺证写 null
      ("profile", json_opt(self.profile)),
      ("is_streamable", json_opt(self.is_streamable)),
      ("created", json_opt_i64(self.created)),
      ("modified", json_opt_i64(self.modified)),
      ("tags", json_array(self.tags)),
      ("tracks", json_array(self.tracks)),
      ("chapters", json_array(self.chapters)),
    ] +
    // 1.2：ISO BMFF 容器级四个尺寸，只在有值时输出（缺证省略键）
    json_opt_i64_key("header_size", self.header_size) +
    json_opt_i64_key("data_size", self.data_size) +
    json_opt_i64_key("footer_size", self.footer_size) +
    json_opt_i64_key("stream_size", self.stream_size) +
    // 1.3：容器版本（MKV / WebM DocTypeVersion、CAF 文件头版本），只在有值时输出
    json_opt_str_key("container_version", self.container_version) +
    // 1.3：容器级码率模式（各轨合成），只在有值时输出
    json_opt_str_key("bitrate_mode", self.bitrate_mode),
  )
}

///|
pub extend Report with ToJson::{to_json}

///|
/// 容器：`kind` 是变体名（小写下划线），`label` 是给人看的名字，参数各自一个字段。
/// container_recognition1 起新增四种只识别不出轨的容器：`lxf` / `wtv` / `dts` / `truehd`，报告里 `tracks` 为空数组。
///
/// ```mbt check
/// test {
///   // LXF 包头：ident + version 0 + header_size 60（LE）+ 其余包头补齐到 60 字节（container_recognition2 起要求整个包头在读窗内）
///   let lxf : @moodiainfo.Container = @moodiainfo.sniff(
///     b"LEITCH\x00\x00\x00\x00\x00\x00\x3C\x00\x00\x00" + Bytes::make(44, b'\x00'),
///   )
///   inspect(
///     ToJson::to_json(lxf).stringify(),
///     content="{\"kind\":\"lxf\",\"label\":\"LXF\"}",
///   )
///   inspect(@moodiainfo.Container::Wtv.label(), content="WTV")
///   inspect(@moodiainfo.Container::Dts.label(), content="DTS")
///   inspect(@moodiainfo.Container::Truehd.label(), content="TrueHD")
///   // mpeg_es_recognition1：MPEG-4 Visual 裸流（VOS + video_object + VOL 320×240 时基 30 + VOP）
///   let m4 : @moodiainfo.Container = @moodiainfo.sniff(
///     b"\x00\x00\x01\xB0\x01\x00\x00\x01\x00\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80\x00\x00\x01\xB6\x10\xC0",
///   )
///   inspect(
///     ToJson::to_json(m4).stringify(),
///     content="{\"kind\":\"mpeg4_visual\",\"label\":\"MPEG-4 Visual\"}",
///   )
///   inspect(@moodiainfo.Container::Mpeg12Video.label(), content="MPEG Video")
///   inspect(@moodiainfo.Container::Bdmv.label(), content="BDMV")
///   inspect(@moodiainfo.Container::DvdVideo.label(), content="DVD-Video")
///   inspect(@moodiainfo.DiscKind::Bdmv.label(), content="Blu-ray")
///   inspect(@moodiainfo.DiscKind::DvdVideo.label(), content="DVD-Video")
///   // BDMV / IFO 单文件 sniff 与目录 disc_sniff 的可运行示例见 src/disc_baseline_test.mbt（文档块不放 40 字节字面串）
/// }
/// ```
pub impl ToJson for Container with fn to_json(self) {
  let kind_and_label : Array[(String, @json.Json)] = [
    ("kind", @json.Json::string(container_kind(self))),
    ("label", @json.Json::string(self.label())),
  ]
  match self {
    Isobmff(brands) =>
      json_object(
        kind_and_label +
        [("brands", @json.Json::array(brands.map(@json.Json::string)))],
      )
    Matroska(doctype) =>
      json_object(kind_and_label + [("doctype", @json.Json::string(doctype))])
    Riff(form) =>
      json_object(kind_and_label + [("form_type", @json.Json::string(form))])
    MpegTs(m2ts) =>
      json_object(kind_and_label + [("m2ts", @json.Json::boolean(m2ts))])
    _ => json_object(kind_and_label)
  }
}

///|
pub extend Container with ToJson::{to_json}

///|
fn container_kind(container : Container) -> String {
  match container {
    Isobmff(_) => "isobmff"
    Matroska(_) => "matroska"
    Riff(_) => "riff"
    Ogg => "ogg"
    Flac => "flac"
    MpegAudio => "mpeg_audio"
    Adts => "adts"
    Ac3 => "ac3"
    Eac3 => "e_ac3"
    MpegPs => "mpeg_ps"
    MpegTs(_) => "mpeg_ts"
    Mxf => "mxf"
    Gxf => "gxf"
    Asf => "asf"
    RealMedia => "real_media"
    Flv => "flv"
    Aiff => "aiff"
    Caff => "caf"
    Dpx => "dpx"
    Ivf => "ivf"
    Y4m => "y4m"
    // container_recognition1：四种新识别容器（只识别不出轨），kind 用小写下划线
    Lxf => "lxf"
    Wtv => "wtv"
    Dts => "dts"
    Truehd => "truehd"
    // 图像与独立字幕的只识别容器
    Jpeg2000 => "jpeg2000"
    Subrip => "subrip"
    Ass => "ass"
    WebVtt => "webvtt"
    // mpeg_es_recognition1：两种裸视频识别容器（只识别不出轨）
    Mpeg12Video => "mpeg_video"
    Mpeg4Visual => "mpeg4_visual"
    // disc_recognition1：BDMV 入口文件 / DVD-Video IFO 单文件（只识别不出轨）
    Bdmv => "bdmv"
    DvdVideo => "dvd_video"
    // au_recognition1：Sun/NeXT AU（只识别不出轨）
    Au => "au"
    Unknown => "unknown"
  }
}

///|
pub impl ToJson for Duration with fn to_json(self) {
  json_object([
    ("units", json_int64(self.units)),
    ("timescale", json_int64(self.timescale)),
  ])
}

///|
pub extend Duration with ToJson::{to_json}

///|
pub impl ToJson for Rational with fn to_json(self) {
  json_object([("num", json_int64(self.num)), ("den", json_int64(self.den))])
}

///|
pub extend Rational with ToJson::{to_json}

///|
pub impl ToJson for Tag with fn to_json(self) {
  json_object([
    ("key", @json.Json::string(self.key)),
    ("value", @json.Json::string(self.value)),
  ])
}

///|
pub extend Tag with ToJson::{to_json}

///|
pub impl ToJson for Chapter with fn to_json(self) {
  json_object([
    ("title", json_opt(self.title)),
    ("start", ToJson::to_json(self.start)),
    ("end", json_opt(self.end)),
  ])
}

///|
pub extend Chapter with ToJson::{to_json}

///|
pub impl ToJson for ColorInfo with fn to_json(self) {
  json_object([
    ("primaries", json_opt(self.primaries)),
    ("transfer", json_opt(self.transfer)),
    ("matrix", json_opt(self.matrix)),
    ("full_range", json_opt(self.full_range)),
  ])
}

///|
pub extend ColorInfo with ToJson::{to_json}

///|
pub impl ToJson for ChromaFormat with fn to_json(self) {
  @json.Json::string(self.label())
}

///|
pub extend ChromaFormat with ToJson::{to_json}

///|
/// 轨道的 JSON 就是它那种轨道结构的 JSON：`kind` 在里面，字段平铺。
pub impl ToJson for Track with fn to_json(self) {
  match self {
    Video(t) => ToJson::to_json(t)
    Audio(t) => ToJson::to_json(t)
    Subtitle(t) => ToJson::to_json(t)
    Data(t) => ToJson::to_json(t)
    Timecode(t) => ToJson::to_json(t)
    Chapter(t) => ToJson::to_json(t)
  }
}

///|
pub extend Track with ToJson::{to_json}

///|
/// 母版显示元数据：十个键按固定顺序（红、绿、蓝、白点、最大亮度、最小亮度），缺项 null；
/// 有限原值照写（4 字节浮点的加宽值不凑整），非有限值不写成非法 JSON（防御：解析层已不收 NaN / Inf，这里兜底写 null）。
pub impl ToJson for MasteringDisplay with fn to_json(self) {
  json_object([
    ("red_x", json_opt_f64(self.red_x)),
    ("red_y", json_opt_f64(self.red_y)),
    ("green_x", json_opt_f64(self.green_x)),
    ("green_y", json_opt_f64(self.green_y)),
    ("blue_x", json_opt_f64(self.blue_x)),
    ("blue_y", json_opt_f64(self.blue_y)),
    ("white_x", json_opt_f64(self.white_x)),
    ("white_y", json_opt_f64(self.white_y)),
    ("max_luminance", json_opt_f64(self.max_luminance)),
    ("min_luminance", json_opt_f64(self.min_luminance)),
  ])
}

///|
pub extend MasteringDisplay with ToJson::{to_json}

///|
/// 静态亮度与母版元数据：max_cll / max_fall 是 Int64 原样数字（2^53 以上不丢位），mastering 缺省 null。
pub impl ToJson for StaticHdr with fn to_json(self) {
  json_object([
    ("max_cll", json_opt_i64(self.max_cll)),
    ("max_fall", json_opt_i64(self.max_fall)),
    ("mastering", json_opt(self.mastering)),
  ])
}

///|
pub extend StaticHdr with ToJson::{to_json}

///|
/// 有限 Double 原值：文本用 `to_string`（42.0 → "42"、0.1 → "0.1"）；None → null；非有限 → null（不写 NaN / Infinity）。
fn json_opt_f64(value : Double?) -> @json.Json {
  match value {
    None => @json.Json::null()
    Some(v) =>
      if v.is_finite() {
        @json.Json::number(v, repr=v.to_string())
      } else {
        @json.Json::null()
      }
  }
}

///|
/// 视频轨的采样计时事实（0.5 起可选嵌套对象）：三个键都写（缺证写 null），不加别名。
///
/// ```mbt check
/// test {
///   let s : @moodiainfo.VideoSampling = {
///     samples: Some(241L),
///     constant_interval: Some(false),
///     last_interval: @moodiainfo.Duration::make(units=1001L, timescale=30000L),
///   }
///   inspect(
///     ToJson::to_json(s).stringify(),
///     content="{\"samples\":241,\"constant_interval\":false,\"last_interval\":{\"units\":1001,\"timescale\":30000}}",
///   )
///   let none : @moodiainfo.VideoSampling = {
///     samples: None,
///     constant_interval: None,
///     last_interval: None,
///   }
///   inspect(
///     ToJson::to_json(none).stringify(),
///     content="{\"samples\":null,\"constant_interval\":null,\"last_interval\":null}",
///   )
/// }
/// ```
pub impl ToJson for VideoSampling with fn to_json(self) {
  json_object([
    ("samples", json_opt_i64(self.samples)),
    ("constant_interval", json_opt(self.constant_interval)),
    ("last_interval", json_opt(self.last_interval)),
  ])
}

///|
pub extend VideoSampling with ToJson::{to_json}

///|
/// 视频轨的 JSON：公共键之后是视频专属键；1.0 起末尾追加 `profile` / `level` / `tier`（编码档位，缺证 null）。
///
/// ```mbt check
/// test {
///   let v : @moodiainfo.VideoTrack = {
///     id: 1,
///     codec: Some("h264"),
///     codec_id: Some("avc1"),
///     title: None,
///     language: None,
///     duration: None,
///     playback_duration: None,
///     bitrate: None,
///     width: 320,
///     height: 240,
///     frame_rate: None,
///     bit_depth: Some(8),
///     chroma_subsampling: Some(@moodiainfo.Yuv420),
///     color: None,
///     static_hdr: None,
///     rotation: None,
///     interlaced: Some(false),
///     sampling: None,
///     profile: Some("Constrained Baseline"),
///     level: Some("1.3"),
///     tier: None,
///     created: Some(1767225600L),
///     modified: None,
///     ref_frames: None,
///     matrix_default: None,
///     default: None,
///     alternate_group: None,
///     stream_size: None,
///     cabac: None,
///     forced: None,
///     bitrate_mode: None,
///     mpeg2_gop_timecode: None,
///     mpeg2_first_gop_closed: None,
///     vbv_buffer_size: None,
///     mpeg2_gop_length: None,
///     mpeg2_b_frames: None,
///     stored_width: None,
///     stored_height: None,
///     mxf_wrapping: None,
///     first_packet_order: None,
///   }
///   inspect(
///     ToJson::to_json(v).stringify(),
///     content="{\"kind\":\"video\",\"id\":1,\"codec\":\"h264\",\"codec_id\":\"avc1\",\"title\":null,\"language\":null,\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":1767225600,\"modified\":null,\"width\":320,\"height\":240,\"frame_rate\":null,\"bit_depth\":8,\"chroma_subsampling\":\"4:2:0\",\"color\":null,\"static_hdr\":null,\"rotation\":null,\"interlaced\":false,\"sampling\":null,\"profile\":\"Constrained Baseline\",\"level\":\"1.3\",\"tier\":null}",
///   )
/// }
/// ```
pub impl ToJson for VideoTrack with fn to_json(self) {
  json_object(
    json_track_common(
      "video",
      self.id,
      self.codec,
      self.codec_id,
      self.title,
      self.language,
      self.duration,
      self.playback_duration,
      self.bitrate,
      self.created,
      self.modified,
    ) +
    [
      ("width", json_int32(self.width)),
      ("height", json_int32(self.height)),
      ("frame_rate", json_opt(self.frame_rate)),
      ("bit_depth", json_opt(self.bit_depth)),
      ("chroma_subsampling", json_opt(self.chroma_subsampling)),
      ("color", json_opt(self.color)),
      ("static_hdr", json_opt(self.static_hdr)),
      ("rotation", json_opt(self.rotation)),
      ("interlaced", json_opt(self.interlaced)),
      // mp4_timing1（0.5）：只增这一个可选键，放在视频对象末尾；缺证写 null
      ("sampling", json_opt(self.sampling)),
      // 1.0：编码档位三键（profile / level / tier），缺证写 null
      ("profile", json_opt(self.profile)),
      ("level", json_opt(self.level)),
      ("tier", json_opt(self.tier)),
    ] +
    // 1.1：只在有值时输出（缺证省略键）
    json_opt_i32_key("ref_frames", self.ref_frames) +
    json_opt_bool_key("matrix_default", self.matrix_default) +
    // 1.2：ISO BMFF 的 tkhd flags / alternate_group 与该轨载荷字节，只在有值时输出
    json_opt_bool_key("default", self.default) +
    json_opt_i32_key("alternate_group", self.alternate_group) +
    json_opt_i64_key("stream_size", self.stream_size) +
    // 1.3：PPS 的 entropy_coding_mode_flag / MKV FlagForced / 码率模式，只在有值时输出
    json_opt_bool_key("cabac", self.cabac) +
    json_opt_bool_key("forced", self.forced) +
    json_opt_str_key("bitrate_mode", self.bitrate_mode) +
    // 1.4：MPEG-1/2 首个 GOP 头的 time_code / closed_gop，只在有值时输出
    json_opt_str_key("mpeg2_gop_timecode", self.mpeg2_gop_timecode) +
    json_opt_bool_key("mpeg2_first_gop_closed", self.mpeg2_first_gop_closed) +
    // 1.5：MPEG-1/2 的 VBV 缓冲区大小（字节），只在有值时输出
    json_opt_i64_key("vbv_buffer_size", self.vbv_buffer_size) +
    // 1.6：MPEG-2 图像头 GOP 长度与 B 帧标志，只在有值时输出
    json_opt_i32_key("mpeg2_gop_length", self.mpeg2_gop_length) +
    json_opt_bool_key("mpeg2_b_frames", self.mpeg2_b_frames) +
    // 1.7：编码尺寸（只在 ≠ 显示尺寸时写）、MXF 封装、PS 首包序，只在有值时输出
    json_opt_i32_key("stored_width", self.stored_width) +
    json_opt_i32_key("stored_height", self.stored_height) +
    json_opt_str_key("mxf_wrapping", self.mxf_wrapping) +
    json_opt_i32_key("first_packet_order", self.first_packet_order),
  )
}

///|
pub extend VideoTrack with ToJson::{to_json}

///|
/// 音频轨的 JSON（0.5 起）：末键 `samples` 是每声道源采样数（Int64 原样数字，2^53 以上不丢位；缺证 null，不填零）。
/// 与视频轨的 `sampling` 同版共存、各归各轨：视频对象没有 `samples`，音频对象没有 `sampling`。
/// 1.0 起公共键区多了 `created` / `modified`（紧随 `bitrate`，缺证 null）。
///
/// ```mbt check
/// test {
///   let a : @moodiainfo.AudioTrack = {
///     id: 2,
///     codec: None,
///     codec_id: None,
///     title: None,
///     language: None,
///     duration: None,
///     playback_duration: None,
///     bitrate: None,
///     created: None,
///     modified: None,
///     channels: Some(2),
///     sample_rate: Some(48000),
///     bit_depth: None,
///     samples: Some(9007199254740993L),
///     ac3_acmod: None,
///     ac3_lfeon: None,
///     ac3_bsid: None,
///     mp3_version: None,
///     mp3_layer: None,
///     aac_profile: None,
///     samples_per_frame: None,
///     block_align: None,
///     default: None,
///     alternate_group: None,
///     stream_size: None,
///     aac_object_type: None,
///     sbr: None,
///     bitrate_mode: None,
///     encoder: None,
///     ac3_service_kind: None,
///     mxf_wrapping: None,
///     first_packet_order: None,
///   }
///   inspect(
///     ToJson::to_json(a).stringify(),
///     content="{\"kind\":\"audio\",\"id\":2,\"codec\":null,\"codec_id\":null,\"title\":null,\"language\":null,\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":48000,\"bit_depth\":null,\"samples\":9007199254740993}",
///   )
///   let none : @moodiainfo.AudioTrack = { ..a, samples: None, }
///   inspect(
///     ToJson::to_json(none).stringify(),
///     content="{\"kind\":\"audio\",\"id\":2,\"codec\":null,\"codec_id\":null,\"title\":null,\"language\":null,\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":48000,\"bit_depth\":null,\"samples\":null}",
///   )
/// }
/// ```
pub impl ToJson for AudioTrack with fn to_json(self) {
  json_object(
    json_track_common(
      "audio",
      self.id,
      self.codec,
      self.codec_id,
      self.title,
      self.language,
      self.duration,
      self.playback_duration,
      self.bitrate,
      self.created,
      self.modified,
    ) +
    [
      ("channels", json_opt(self.channels)),
      ("sample_rate", json_opt(self.sample_rate)),
      ("bit_depth", json_opt(self.bit_depth)),
      // 每声道源采样数（schema 0.5 新增）：Int64 原样数字，2^53 以上不丢位；缺省 null
      ("samples", json_opt_i64(self.samples)),
    ] +
    // 1.1：以下可选键只在有值时输出（缺证省略键，不写 null）
    json_opt_i32_key("ac3_acmod", self.ac3_acmod) +
    json_opt_bool_key("ac3_lfeon", self.ac3_lfeon) +
    json_opt_i32_key("ac3_bsid", self.ac3_bsid) +
    json_opt_i32_key("mp3_version", self.mp3_version) +
    json_opt_i32_key("mp3_layer", self.mp3_layer) +
    json_opt_i32_key("aac_profile", self.aac_profile) +
    json_opt_i32_key("samples_per_frame", self.samples_per_frame) +
    json_opt_i32_key("block_align", self.block_align) +
    // 1.2：ISO BMFF 的 tkhd flags / alternate_group 与该轨载荷字节，只在有值时输出
    json_opt_bool_key("default", self.default) +
    json_opt_i32_key("alternate_group", self.alternate_group) +
    json_opt_i64_key("stream_size", self.stream_size) +
    // 1.3：ASC 的 audioObjectType / 显式 SBR 标志 / 码率模式 / LAME 编码器串，只在有值时输出
    json_opt_i32_key("aac_object_type", self.aac_object_type) +
    json_opt_bool_key("sbr", self.sbr) +
    json_opt_str_key("bitrate_mode", self.bitrate_mode) +
    json_opt_str_key("encoder", self.encoder) +
    // 1.5：AC-3 的服务类型（bsmod），只在有值时输出
    json_opt_str_key("ac3_service_kind", self.ac3_service_kind) +
    // 1.7：MXF 封装、PS 首包序，只在有值时输出
    json_opt_str_key("mxf_wrapping", self.mxf_wrapping) +
    json_opt_i32_key("first_packet_order", self.first_packet_order),
  )
}

///|
pub extend AudioTrack with ToJson::{to_json}

///|
pub impl ToJson for SubtitleTrack with fn to_json(self) {
  json_object(
    json_track_common(
      "subtitle",
      self.id,
      self.codec,
      self.codec_id,
      self.title,
      self.language,
      self.duration,
      self.playback_duration,
      self.bitrate,
      self.created,
      self.modified,
    ),
  )
}

///|
pub extend SubtitleTrack with ToJson::{to_json}

///|
pub impl ToJson for DataTrack with fn to_json(self) {
  json_object(
    json_track_common(
      "data",
      self.id,
      self.codec,
      self.codec_id,
      self.title,
      self.language,
      self.duration,
      self.playback_duration,
      self.bitrate,
      self.created,
      self.modified,
    ) +
    [("handler", json_opt(self.handler))],
  )
}

///|
pub extend DataTrack with ToJson::{to_json}

///|
pub impl ToJson for TimecodeTrack with fn to_json(self) {
  json_object(
    json_track_common(
      "timecode",
      self.id,
      self.codec,
      self.codec_id,
      self.title,
      self.language,
      self.duration,
      self.playback_duration,
      self.bitrate,
      self.created,
      self.modified,
    ) +
    [
      ("start_frame", json_opt(self.start_frame)),
      ("timescale", json_opt_i64(self.timescale)),
      ("frame_duration", json_opt(self.frame_duration)),
      ("frame_count", json_opt(self.frame_count)),
      ("flags", json_opt(self.flags)),
    ] +
    (match self.mxf {
      // MP4 的 tmcd 轨没有 mxf 子对象 → 不加这个键（既有 JSON 原样）
      None => []
      Some(m) => [("mxf", mxf_timecode_json(m))]
    }),
  )
}

///|
/// MXF 时间码子对象：package_role / package_instance_uid / edit_rate（分数）/ origin / segments（段数组）。
/// 整数走 json_int64（repr 原数字字面，超 2^53 不丢位）。
fn mxf_timecode_json(m : MxfTimecode) -> @json.Json {
  let segs : Array[@json.Json] = []
  for s in m.segments {
    segs.push(
      json_object([
        ("start_frame", json_int64(s.start_frame)),
        ("base", json_int32(s.base)),
        ("drop_frame", @json.Json::boolean(s.drop_frame)),
        ("duration_units", json_int64(s.duration_units)),
      ]),
    )
  }
  json_object([
    ("package_role", @json.Json::string(m.package_role)),
    ("package_instance_uid", @json.Json::string(m.package_instance_uid)),
    ("edit_rate", ToJson::to_json(m.edit_rate)),
    ("origin", json_opt_i64(m.origin)),
    ("segments", json_array(segs)),
  ])
}

///|
pub extend TimecodeTrack with ToJson::{to_json}

///|
pub impl ToJson for ChapterTrack with fn to_json(self) {
  json_object(
    json_track_common(
      "chapter",
      self.id,
      self.codec,
      self.codec_id,
      self.title,
      self.language,
      self.duration,
      self.playback_duration,
      self.bitrate,
      self.created,
      self.modified,
    ),
  )
}

///|
pub extend ChapterTrack with ToJson::{to_json}

///|
/// 所有轨道都有的字段，顺序固定；1.0 起 `bitrate` 之后是 `created` / `modified`（缺证 null）。
fn json_track_common(
  kind : String,
  id : Int32,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : Duration?,
  playback_duration : Duration?,
  bitrate : Int64?,
  created : Int64?,
  modified : Int64?,
) -> Array[(String, @json.Json)] {
  [
    ("kind", @json.Json::string(kind)),
    ("id", json_int32(id)),
    ("codec", json_opt(codec)),
    ("codec_id", json_opt(codec_id)),
    ("title", json_opt(title)),
    ("language", json_opt(language)),
    ("duration", json_opt(duration)),
    ("playback_duration", json_opt(playback_duration)),
    ("bitrate", json_opt_i64(bitrate)),
    ("created", json_opt_i64(created)),
    ("modified", json_opt_i64(modified)),
  ]
}

///|
/// 按书写顺序建 JSON 对象。
fn json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
/// 列表：每项按自己的 `ToJson`。
fn[T : ToJson] json_array(items : Array[T]) -> @json.Json {
  @json.Json::array(items.map(ToJson::to_json))
}

///|
/// `None` 写成 `null`。
fn[T : ToJson] json_opt(value : T?) -> @json.Json {
  match value {
    Some(item) => ToJson::to_json(item)
    None => @json.null
  }
}

///|
/// Int64 原样写成 JSON 数字，不经过 Double，大整数不丢精度。
fn json_int64(value : Int64) -> @json.Json {
  @json.Json::number(value.to_double(), repr=value.to_string())
}

///|
/// 1.1 可选键：有值才给出一对，缺证给空数组（不写 null）
fn json_opt_i32_key(
  key : String,
  value : Int32?,
) -> Array[(String, @json.Json)] {
  match value {
    Some(v) =>
      [(key, @json.Json::number(v.to_int64().to_double(), repr=v.to_string()))]
    None => []
  }
}

///|
/// 1.1 可选布尔键：有值才给出一对，缺证给空数组
fn json_opt_bool_key(
  key : String,
  value : Bool?,
) -> Array[(String, @json.Json)] {
  match value {
    Some(v) => [(key, @json.Json::boolean(v))]
    None => []
  }
}

///|
/// 1.2 可选 Int64 键：有值才给出一对（原值数字，repr 保位），缺证给空数组
fn json_opt_i64_key(
  key : String,
  value : Int64?,
) -> Array[(String, @json.Json)] {
  match value {
    Some(v) => [(key, @json.Json::number(v.to_double(), repr=v.to_string()))]
    None => []
  }
}

///|
/// 1.3 可选字符串键：有值才给出一对，缺证给空数组
fn json_opt_str_key(
  key : String,
  value : String?,
) -> Array[(String, @json.Json)] {
  match value {
    Some(v) => [(key, @json.Json::string(v))]
    None => []
  }
}

///|
/// `Int64?` 的 `None` 写成 `null`，有值按 `json_int64` 写数字。
fn json_opt_i64(value : Int64?) -> @json.Json {
  match value {
    Some(item) => json_int64(item)
    None => @json.null
  }
}

///|
fn json_int32(value : Int32) -> @json.Json {
  @json.Json::number(value.to_double())
}
