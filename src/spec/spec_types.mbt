///|
// spec_types.mbt — 交付规范模型（DeliverySpec）：对 probe 报告做机械比对用的规范 JSON 的内存形状。
// 所有约束项都是可选：没配置的项不检查。只产出事实（passed / expected / actual），不建议、不评分、不下结论。
// 本文件只放类型与 to_json；严格解析在 spec_parse.mbt，比对引擎在 spec_check.mbt，两文件对比在 report_compare.mbt。

///|
/// 规范 JSON 的结构版本（`spec_schema_version` 键的常量值；解析时必须一字不差）
pub let spec_schema_version : String = "0.1"

///|
/// 整数区间（Int32；min / max 至少给一个，都含端点）
pub(all) struct IntRange {
  min : Int32?
  max : Int32?
}

///|
/// 大整数区间（Int64：文件字节数、码率）
pub(all) struct Int64Range {
  min : Int64?
  max : Int64?
}

///|
/// 精确有理数区间（秒；比对用交叉相乘，不转浮点）
pub(all) struct RationalRange {
  min : @moodiainfo.Rational?
  max : @moodiainfo.Rational?
}

///|
/// 容器约束
pub(all) struct ContainerSpec {
  kinds : Array[String]?
  isobmff_brands_any : Array[String]?
  isobmff_brands_all : Array[String]?
  matroska_doctypes : Array[String]?
  riff_form_types : Array[String]?
  mpeg_ts_m2ts : Bool?
  file_size : Int64Range?
  duration_sec : RationalRange?
  bitrate : Int64Range?
}

///|
/// 六类轨的条数约束
pub(all) struct TrackCountsSpec {
  video : IntRange?
  audio : IntRange?
  subtitle : IntRange?
  data : IntRange?
  timecode : IntRange?
  chapter : IntRange?
}

///|
/// 视频轨约束；`scope` = "all" 检所有视频轨 / "first" 只检首条。配置了但文件无视频轨 → 一条 `track_present` 未通过项
pub(all) struct VideoSpec {
  scope : String
  codecs : Array[String]?
  codec_ids : Array[String]?
  width : IntRange?
  height : IntRange?
  frame_rates : Array[@moodiainfo.Rational]?
  bit_depths : Array[Int32]?
  chroma_subsamplings : Array[String]?
  interlaced : Bool?
  rotations : Array[Int32]?
  color_primaries : Array[Int32]?
  color_transfers : Array[Int32]?
  color_matrices : Array[Int32]?
  color_full_range : Bool?
  constant_interval : Bool?
  static_hdr_required : Bool?
  bitrate : Int64Range?
}

///|
/// 音频轨约束（scope 同视频）
pub(all) struct AudioSpec {
  scope : String
  codecs : Array[String]?
  codec_ids : Array[String]?
  channels : Array[Int32]?
  sample_rates : Array[Int32]?
  bit_depths : Array[Int32]?
  bitrate : Int64Range?
}

///|
/// 字幕轨约束（languages_any：轨语言须在列表内）
pub(all) struct SubtitleSpec {
  codecs : Array[String]?
  languages_any : Array[String]?
}

///|
/// 时间码轨约束（MXF：drop_frame 须等于给定值；edit_rate 须在列表内）
pub(all) struct TimecodeSpec {
  codecs : Array[String]?
  mxf_drop_frame : Bool?
  mxf_edit_rates : Array[@moodiainfo.Rational]?
}

///|
/// 交付规范
pub(all) struct DeliverySpec {
  id : String
  name : String
  spec_version : String
  description : String?
  container : ContainerSpec?
  track_counts : TrackCountsSpec?
  video : VideoSpec?
  audio : AudioSpec?
  subtitle : SubtitleSpec?
  timecode : TimecodeSpec?
  tags_required : Array[String]?
  chapters_required : Bool?
}

// ---------- JSON 构造 ----------

///|
fn sp_json_i32(v : Int32) -> @json.Json {
  @json.Json::number(v.to_double())
}

///|
/// Int64 原样输出（不经 Double 舍入）
fn sp_json_i64(v : Int64) -> @json.Json {
  @json.Json::number(v.to_double(), repr=v.to_string())
}

///|
fn sp_json_rat(r : @moodiainfo.Rational) -> @json.Json {
  @json.Json::string("\{r.num}/\{r.den}")
}

///|
fn sp_json_strs(arr : Array[String]) -> @json.Json {
  @json.Json::array(arr.map(fn(s) { @json.Json::string(s) }))
}

///|
fn sp_json_ints(arr : Array[Int32]) -> @json.Json {
  @json.Json::array(arr.map(fn(v) { sp_json_i32(v) }))
}

///|
fn sp_json_rats(arr : Array[@moodiainfo.Rational]) -> @json.Json {
  @json.Json::array(arr.map(fn(r) { sp_json_rat(r) }))
}

///|
/// 只在有值时放键
fn sp_put(m : Map[String, @json.Json], key : String, v : @json.Json?) -> Unit {
  if v is Some(x) {
    m[key] = x
  }
}

///|
fn IntRange::to_json(self : IntRange) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "min", self.min.map(fn(v) { sp_json_i32(v) }))
  sp_put(m, "max", self.max.map(fn(v) { sp_json_i32(v) }))
  @json.Json::object(m)
}

///|
fn Int64Range::to_json(self : Int64Range) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "min", self.min.map(fn(v) { sp_json_i64(v) }))
  sp_put(m, "max", self.max.map(fn(v) { sp_json_i64(v) }))
  @json.Json::object(m)
}

///|
fn RationalRange::to_json(self : RationalRange) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "min", self.min.map(fn(v) { sp_json_rat(v) }))
  sp_put(m, "max", self.max.map(fn(v) { sp_json_rat(v) }))
  @json.Json::object(m)
}

///|
fn ContainerSpec::to_json(self : ContainerSpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "kinds", self.kinds.map(fn(a) { sp_json_strs(a) }))
  sp_put(
    m,
    "isobmff_brands_any",
    self.isobmff_brands_any.map(fn(a) { sp_json_strs(a) }),
  )
  sp_put(
    m,
    "isobmff_brands_all",
    self.isobmff_brands_all.map(fn(a) { sp_json_strs(a) }),
  )
  sp_put(
    m,
    "matroska_doctypes",
    self.matroska_doctypes.map(fn(a) { sp_json_strs(a) }),
  )
  sp_put(
    m,
    "riff_form_types",
    self.riff_form_types.map(fn(a) { sp_json_strs(a) }),
  )
  sp_put(
    m,
    "mpeg_ts_m2ts",
    self.mpeg_ts_m2ts.map(fn(b) { @json.Json::boolean(b) }),
  )
  sp_put(m, "file_size", self.file_size.map(fn(r) { r.to_json() }))
  sp_put(m, "duration_sec", self.duration_sec.map(fn(r) { r.to_json() }))
  sp_put(m, "bitrate", self.bitrate.map(fn(r) { r.to_json() }))
  @json.Json::object(m)
}

///|
fn TrackCountsSpec::to_json(self : TrackCountsSpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "video", self.video.map(fn(r) { r.to_json() }))
  sp_put(m, "audio", self.audio.map(fn(r) { r.to_json() }))
  sp_put(m, "subtitle", self.subtitle.map(fn(r) { r.to_json() }))
  sp_put(m, "data", self.data.map(fn(r) { r.to_json() }))
  sp_put(m, "timecode", self.timecode.map(fn(r) { r.to_json() }))
  sp_put(m, "chapter", self.chapter.map(fn(r) { r.to_json() }))
  @json.Json::object(m)
}

///|
fn VideoSpec::to_json(self : VideoSpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["scope"] = @json.Json::string(self.scope)
  sp_put(m, "codecs", self.codecs.map(fn(a) { sp_json_strs(a) }))
  sp_put(m, "codec_ids", self.codec_ids.map(fn(a) { sp_json_strs(a) }))
  sp_put(m, "width", self.width.map(fn(r) { r.to_json() }))
  sp_put(m, "height", self.height.map(fn(r) { r.to_json() }))
  sp_put(m, "frame_rates", self.frame_rates.map(fn(a) { sp_json_rats(a) }))
  sp_put(m, "bit_depths", self.bit_depths.map(fn(a) { sp_json_ints(a) }))
  sp_put(
    m,
    "chroma_subsamplings",
    self.chroma_subsamplings.map(fn(a) { sp_json_strs(a) }),
  )
  sp_put(m, "interlaced", self.interlaced.map(fn(b) { @json.Json::boolean(b) }))
  sp_put(m, "rotations", self.rotations.map(fn(a) { sp_json_ints(a) }))
  sp_put(
    m,
    "color_primaries",
    self.color_primaries.map(fn(a) { sp_json_ints(a) }),
  )
  sp_put(
    m,
    "color_transfers",
    self.color_transfers.map(fn(a) { sp_json_ints(a) }),
  )
  sp_put(
    m,
    "color_matrices",
    self.color_matrices.map(fn(a) { sp_json_ints(a) }),
  )
  sp_put(
    m,
    "color_full_range",
    self.color_full_range.map(fn(b) { @json.Json::boolean(b) }),
  )
  sp_put(
    m,
    "constant_interval",
    self.constant_interval.map(fn(b) { @json.Json::boolean(b) }),
  )
  sp_put(
    m,
    "static_hdr_required",
    self.static_hdr_required.map(fn(b) { @json.Json::boolean(b) }),
  )
  sp_put(m, "bitrate", self.bitrate.map(fn(r) { r.to_json() }))
  @json.Json::object(m)
}

///|
fn AudioSpec::to_json(self : AudioSpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["scope"] = @json.Json::string(self.scope)
  sp_put(m, "codecs", self.codecs.map(fn(a) { sp_json_strs(a) }))
  sp_put(m, "codec_ids", self.codec_ids.map(fn(a) { sp_json_strs(a) }))
  sp_put(m, "channels", self.channels.map(fn(a) { sp_json_ints(a) }))
  sp_put(m, "sample_rates", self.sample_rates.map(fn(a) { sp_json_ints(a) }))
  sp_put(m, "bit_depths", self.bit_depths.map(fn(a) { sp_json_ints(a) }))
  sp_put(m, "bitrate", self.bitrate.map(fn(r) { r.to_json() }))
  @json.Json::object(m)
}

///|
fn SubtitleSpec::to_json(self : SubtitleSpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "codecs", self.codecs.map(fn(a) { sp_json_strs(a) }))
  sp_put(m, "languages_any", self.languages_any.map(fn(a) { sp_json_strs(a) }))
  @json.Json::object(m)
}

///|
fn TimecodeSpec::to_json(self : TimecodeSpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  sp_put(m, "codecs", self.codecs.map(fn(a) { sp_json_strs(a) }))
  sp_put(
    m,
    "mxf_drop_frame",
    self.mxf_drop_frame.map(fn(b) { @json.Json::boolean(b) }),
  )
  sp_put(
    m,
    "mxf_edit_rates",
    self.mxf_edit_rates.map(fn(a) { sp_json_rats(a) }),
  )
  @json.Json::object(m)
}

///|
/// 规范 → JSON（键序稳定：与 schema/delivery-spec.schema.json 同序；没配置的项不出键）
pub fn DeliverySpec::to_json(self : DeliverySpec) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["spec_schema_version"] = @json.Json::string(spec_schema_version)
  m["id"] = @json.Json::string(self.id)
  m["name"] = @json.Json::string(self.name)
  m["spec_version"] = @json.Json::string(self.spec_version)
  sp_put(
    m,
    "description",
    self.description.map(fn(s) { @json.Json::string(s) }),
  )
  sp_put(m, "container", self.container.map(fn(c) { c.to_json() }))
  sp_put(m, "track_counts", self.track_counts.map(fn(c) { c.to_json() }))
  sp_put(m, "video", self.video.map(fn(c) { c.to_json() }))
  sp_put(m, "audio", self.audio.map(fn(c) { c.to_json() }))
  sp_put(m, "subtitle", self.subtitle.map(fn(c) { c.to_json() }))
  sp_put(m, "timecode", self.timecode.map(fn(c) { c.to_json() }))
  sp_put(m, "tags_required", self.tags_required.map(fn(a) { sp_json_strs(a) }))
  sp_put(
    m,
    "chapters_required",
    self.chapters_required.map(fn(b) { @json.Json::boolean(b) }),
  )
  @json.Json::object(m)
}

///|
pub fn DeliverySpec::to_json_string(
  self : DeliverySpec,
  indent~ : Int32 = 2,
) -> String {
  self.to_json().stringify(indent~)
}
