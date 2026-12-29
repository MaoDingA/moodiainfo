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
///     tags: [],
///     tracks: [],
///     chapters: [],
///   }
///   inspect(
///     report.to_json_string(),
///     content=(
///       #|{
///       #|  "schema_version": "0.1",
///       #|  "container": {
///       #|    "kind": "isobmff",
///       #|    "label": "QuickTime",
///       #|    "brands": []
///       #|  },
///       #|  "file_size": 7,
///       #|  "duration": null,
///       #|  "bitrate": null,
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
  json_object([
    ("schema_version", @json.Json::string(schema_version)),
    ("container", ToJson::to_json(self.container)),
    ("file_size", json_int64(self.file_size)),
    ("duration", json_opt(self.duration)),
    ("bitrate", json_opt_i64(self.bitrate)),
    ("tags", json_array(self.tags)),
    ("tracks", json_array(self.tracks)),
    ("chapters", json_array(self.chapters)),
  ])
}

///|
pub extend Report with ToJson::{to_json}

///|
/// 容器：`kind` 是变体名（小写下划线），`label` 是给人看的名字，参数各自一个字段。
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
    MpegPs => "mpeg_ps"
    MpegTs(_) => "mpeg_ts"
    Mxf => "mxf"
    Asf => "asf"
    RealMedia => "real_media"
    Flv => "flv"
    Aiff => "aiff"
    Caff => "caf"
    Au => "au"
    Dpx => "dpx"
    Ivf => "ivf"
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
    ) +
    [
      ("width", json_int32(self.width)),
      ("height", json_int32(self.height)),
      ("frame_rate", json_opt(self.frame_rate)),
      ("bit_depth", json_opt(self.bit_depth)),
      ("chroma_subsampling", json_opt(self.chroma_subsampling)),
      ("color", json_opt(self.color)),
      ("rotation", json_opt(self.rotation)),
      ("interlaced", json_opt(self.interlaced)),
    ],
  )
}

///|
pub extend VideoTrack with ToJson::{to_json}

///|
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
    ) +
    [
      ("channels", json_opt(self.channels)),
      ("sample_rate", json_opt(self.sample_rate)),
      ("bit_depth", json_opt(self.bit_depth)),
    ],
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
    ) +
    [
      ("start_frame", json_opt(self.start_frame)),
      ("timescale", json_opt_i64(self.timescale)),
      ("frame_duration", json_opt(self.frame_duration)),
      ("frame_count", json_opt(self.frame_count)),
      ("flags", json_opt(self.flags)),
    ],
  )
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
    ),
  )
}

///|
pub extend ChapterTrack with ToJson::{to_json}

///|
/// 所有轨道都有的字段，顺序固定。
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
