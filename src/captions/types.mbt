///|
/// 一条字幕 cue：时间轴（毫秒）、说话人 / 样式 / 区域（文件里没有就是 `None`）、原文与剥掉样式控制码后的纯文本。
#derive(Debug, Eq)
pub(all) struct CaptionCue {
  /// 序号：文件里有的用它，没有按出现顺序从 1 起；单个 `tx3g` 样本是 0。
  index : Int32
  /// 开始，毫秒。
  start_ms : Int64
  /// 结束，毫秒。
  end_ms : Int64
  /// 说话人（WebVTT 的 `<v 名字>`、ASS 的 `Name` 列）；没有 → `None`。
  speaker : String?
  /// 样式（WebVTT 的 cue settings 原串、ASS 的 `Style` 列）；没有 → `None`。
  style : String?
  /// 区域（WebVTT 的 `region:` 设置）；没有 → `None`。
  region : String?
  /// 原文（含标签与控制码，多行以 `\n` 连接）。
  raw_text : String
  /// 纯文本：剥掉 `<…>` 标签、`{…}` 覆盖码，解掉实体；不做翻译、不改写。
  plain_text : String
}

///|
/// 一条章节：开始毫秒必有，结束文件里没写就是 `None`。
#derive(Debug, Eq)
pub(all) struct ChapterItem {
  /// 从 1 起。
  index : Int32
  /// 开始，毫秒。
  start_ms : Int64
  /// 结束，毫秒；最后一章常常没有。
  end_ms : Int64?
  /// 章节标题（文件里没有就是空串）。
  title : String
  /// 语言代码；章节一般没有 → `None`。
  language : String?
}

///|
/// 一份字幕 / 章节文档：`format` 是 `"srt"` / `"webvtt"` / `"ass"` / `"ssa"` / `"tx3g"` / `"report_chapters"`。
/// 本包只做内容读取：cue 与章节按文件里的顺序，时间按毫秒 `Int64`，不评分、不翻译、不合并。
#derive(Debug, Eq)
pub(all) struct CaptionDocument {
  format : String
  /// 文件级语言；这几种格式本身不写文件级语言，多数是 `None`。
  language : String?
  /// 文件头标题（WebVTT 头行文字、ASS 的 `[Script Info] Title`）。
  header_title : String?
  cues : Array[CaptionCue]
  chapters : Array[ChapterItem]
}

///|
/// 包内累积器：语言与标题边读边填，cue / 章节按顺序追加，读完冻结成 `CaptionDocument`。
priv struct CapBuilder {
  language : String?
  mut header_title : String?
  cues : Array[CaptionCue]
  chapters : Array[ChapterItem]
}

///|
fn CapBuilder::new() -> CapBuilder {
  { language: None, header_title: None, cues: [], chapters: [], }
}

///|
fn CapBuilder::to_doc(self : CapBuilder, format : String) -> CaptionDocument {
  {
    format,
    language: self.language,
    header_title: self.header_title,
    cues: self.cues,
    chapters: self.chapters,
  }
}

///|
/// 空文档（指定格式名）。
pub fn CaptionDocument::empty(format : String) -> CaptionDocument {
  { format, language: None, header_title: None, cues: [], chapters: [], }
}

///|
/// JSON：`format` / `language` / `header_title` / `cues` / `chapters`；`None` 写 `null`，毫秒按 Int64 原样写数字。
pub impl @json.ToJson for CaptionDocument with fn to_json(self) {
  cap_json_object([
    ("format", @json.Json::string(self.format)),
    ("language", cap_json_opt(self.language)),
    ("header_title", cap_json_opt(self.header_title)),
    ("cues", @json.Json::array(self.cues.map(ToJson::to_json))),
    ("chapters", @json.Json::array(self.chapters.map(ToJson::to_json))),
  ])
}

///|
pub extend CaptionDocument with @json.ToJson::{to_json}

///|
/// JSON 文本；`indent` 是缩进空格数，缺省 2。
pub fn CaptionDocument::to_json_string(
  self : CaptionDocument,
  indent~ : Int32 = 2,
) -> String {
  ToJson::to_json(self).stringify(indent~)
}

///|
/// 单条 cue 的 JSON。
pub impl @json.ToJson for CaptionCue with fn to_json(self) {
  cap_json_object([
    ("index", @json.Json::number(self.index.to_int64().to_double())),
    ("start_ms", cap_json_i64(self.start_ms)),
    ("end_ms", cap_json_i64(self.end_ms)),
    ("speaker", cap_json_opt(self.speaker)),
    ("style", cap_json_opt(self.style)),
    ("region", cap_json_opt(self.region)),
    ("raw_text", @json.Json::string(self.raw_text)),
    ("plain_text", @json.Json::string(self.plain_text)),
  ])
}

///|
pub extend CaptionCue with @json.ToJson::{to_json}

///|
/// 单条章节的 JSON。
pub impl @json.ToJson for ChapterItem with fn to_json(self) {
  cap_json_object([
    ("index", @json.Json::number(self.index.to_int64().to_double())),
    ("start_ms", cap_json_i64(self.start_ms)),
    ("end_ms", cap_json_opt_i64(self.end_ms)),
    ("title", @json.Json::string(self.title)),
    ("language", cap_json_opt(self.language)),
  ])
}

///|
pub extend ChapterItem with @json.ToJson::{to_json}

///|
fn cap_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn cap_json_opt(value : String?) -> @json.Json {
  match value {
    Some(text) => @json.Json::string(text)
    None => @json.null
  }
}

///|
/// Int64 原样写成 JSON 数字（不经 Double 丢精度）。
fn cap_json_i64(value : Int64) -> @json.Json {
  @json.Json::number(value.to_double(), repr=value.to_string())
}

///|
fn cap_json_opt_i64(value : Int64?) -> @json.Json {
  match value {
    Some(n) => cap_json_i64(n)
    None => @json.null
  }
}
