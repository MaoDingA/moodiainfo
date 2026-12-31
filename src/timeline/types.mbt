///|
/// 时间线上的一个片段：轨道种类 / 序号、时间线起点与时长（秒，有理数）、源素材入点（秒）、素材引用、是否启用。
/// 帧数一律按文件里的帧率精确转成分数秒，不经过浮点。
#derive(Debug, Eq)
pub(all) struct TimelineClip {
  /// 片段名（文件里没写就是空串）。
  name : String
  /// `"video"` / `"audio"` / `"title"`。
  track_kind : String
  /// 同类轨道内从 1 起；主视频轨是 1。
  track_index : Int32
  /// 时间线上的起点，秒。
  record_start : @moodiainfo.Rational
  /// 时长，秒。
  duration : @moodiainfo.Rational
  /// 源素材入点，秒；文件没写 → `None`。
  source_start : @moodiainfo.Rational?
  /// 引用的素材：文件 URL / 路径 / 资源 id；文件没写 → `None`。
  media_ref : String?
  /// 片段是否启用（FCPXML `enabled="0"`、xmeml `<enabled>FALSE</enabled>` 为 false）。
  enabled : Bool
}

///|
/// 时间线上的一个标记：名字、时间线位置（秒）、备注（没有 → `None`）。
#derive(Debug, Eq)
pub(all) struct TimelineMarker {
  name : String
  start : @moodiainfo.Rational
  note : String?
}

///|
/// 一份剪辑工程文件的事实：格式与版本、帧率 / 尺寸 / 起始时间码、轨道数、片段、标记。
/// 只读列出文件里写了的东西；不判断剪辑、不做换算以外的推断。
#derive(Debug, Eq)
pub(all) struct TimelineReport {
  /// `"fcpxml"` / `"xmeml"` / `"otio"`。
  format : String
  /// FCPXML 的 `version` 属性（`"1.10"`）、xmeml 的 `version`（`"5"`）、OTIO 的 schema 名（`"Timeline.1"`）。
  format_version : String?
  /// 工程 / 序列名。
  timeline_name : String?
  /// 帧率，有理数（`24000/1001` 而不是 23.976）。
  frame_rate : @moodiainfo.Rational?
  /// 画面宽，像素。
  width : Int32?
  /// 画面高，像素。
  height : Int32?
  /// 时间线起始时间（FCPXML `tcStart`、xmeml `<timecode>`、OTIO `global_start_time`），秒。
  timecode_start : @moodiainfo.Rational?
  /// 起始时间码是否丢帧（FCPXML `tcFormat="DF"`、xmeml `<displayformat>DF` 或 `;` 分隔）；文件没写 → `None`。
  drop_frame : Bool?
  /// 序列总时长，秒；文件没写 → `None`（OTIO 取各轨游标的 最大值）。
  duration : @moodiainfo.Rational?
  /// 有视频 / 字幕片段的轨道数（主轨算一条）。
  video_track_count : Int32
  /// 有音频片段的轨道数。
  audio_track_count : Int32
  clips : Array[TimelineClip]
  markers : Array[TimelineMarker]
}

///|
/// 空报告（指定格式名）。
pub fn TimelineReport::empty(format : String) -> TimelineReport {
  {
    format,
    format_version: None,
    timeline_name: None,
    frame_rate: None,
    width: None,
    height: None,
    timecode_start: None,
    drop_frame: None,
    duration: None,
    video_track_count: 0,
    audio_track_count: 0,
    clips: [],
    markers: [],
  }
}

///|
/// JSON：顶层字段按声明顺序；`None` 写 `null`；有理数 `{ "num": …, "den": … }`；片段 / 标记各是对象数组。
pub impl @json.ToJson for TimelineReport with fn to_json(self) {
  tl_json_object([
    ("format", @json.Json::string(self.format)),
    ("format_version", tl_json_opt(self.format_version)),
    ("timeline_name", tl_json_opt(self.timeline_name)),
    ("frame_rate", tl_json_opt_rat(self.frame_rate)),
    ("width", tl_json_opt_i32(self.width)),
    ("height", tl_json_opt_i32(self.height)),
    ("timecode_start", tl_json_opt_rat(self.timecode_start)),
    ("drop_frame", tl_json_opt_bool(self.drop_frame)),
    ("duration", tl_json_opt_rat(self.duration)),
    (
      "video_track_count",
      @json.Json::number(self.video_track_count.to_int64().to_double()),
    ),
    (
      "audio_track_count",
      @json.Json::number(self.audio_track_count.to_int64().to_double()),
    ),
    ("clips", @json.Json::array(self.clips.map(ToJson::to_json))),
    ("markers", @json.Json::array(self.markers.map(ToJson::to_json))),
  ])
}

///|
pub extend TimelineReport with @json.ToJson::{to_json}

///|
/// JSON 文本；`indent` 是缩进空格数，缺省 2。
pub fn TimelineReport::to_json_string(
  self : TimelineReport,
  indent~ : Int32 = 2,
) -> String {
  ToJson::to_json(self).stringify(indent~)
}

///|
/// 片段的 JSON：字段按声明顺序。
pub impl @json.ToJson for TimelineClip with fn to_json(self) {
  tl_json_object([
    ("name", @json.Json::string(self.name)),
    ("track_kind", @json.Json::string(self.track_kind)),
    ("track_index", @json.Json::number(self.track_index.to_int64().to_double())),
    ("record_start", self.record_start.to_json()),
    ("duration", self.duration.to_json()),
    ("source_start", tl_json_opt_rat(self.source_start)),
    ("media_ref", tl_json_opt(self.media_ref)),
    ("enabled", @json.Json::boolean(self.enabled)),
  ])
}

///|
pub extend TimelineClip with @json.ToJson::{to_json}

///|
/// 标记的 JSON。
pub impl @json.ToJson for TimelineMarker with fn to_json(self) {
  tl_json_object([
    ("name", @json.Json::string(self.name)),
    ("start", self.start.to_json()),
    ("note", tl_json_opt(self.note)),
  ])
}

///|
pub extend TimelineMarker with @json.ToJson::{to_json}

///|
fn tl_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn tl_json_opt(value : String?) -> @json.Json {
  match value {
    Some(text) => @json.Json::string(text)
    None => @json.null
  }
}

///|
fn tl_json_opt_rat(value : @moodiainfo.Rational?) -> @json.Json {
  match value {
    Some(r) => r.to_json()
    None => @json.null
  }
}

///|
fn tl_json_opt_i32(value : Int32?) -> @json.Json {
  match value {
    Some(n) => @json.Json::number(n.to_int64().to_double())
    None => @json.null
  }
}

///|
fn tl_json_opt_bool(value : Bool?) -> @json.Json {
  match value {
    Some(b) => @json.Json::boolean(b)
    None => @json.null
  }
}
