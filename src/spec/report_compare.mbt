///|
// report_compare.mbt — 两文件事实对比（compare_reports）：两份 probe 报告按自家 schema 稳定键序逐项比对。
// 只报逐字段异同事实：identical / left_value / right_value，汇总 identical / equal_count / diff_count。
// 时长与帧率按精确值等价判定（units/timescale 交叉相乘；1000/1000 与 1/1 等价），同时原样展示两边的 units/timescale；
// 文件大小 / 采样数等 Int64 直接按整数比较（> 2^53 不丢精度）。不建议、不评分、不下结论。

///|
/// 一个字段的对比事实
pub(all) struct FieldDiff {
  path : String
  left : String?
  right : String?
  identical : Bool
}

///|
/// 两份报告的对比结果
pub(all) struct DiffReport {
  schema_version : String
  left_path : String
  right_path : String
  identical : Bool
  equal_count : Int32
  diff_count : Int32
  entries : Array[FieldDiff]
}

// ---------- 文本化 ----------

///|
fn cd_i32(v : Int32?) -> String? {
  v.map(fn(x) { x.to_string() })
}

///|
fn cd_i64(v : Int64?) -> String? {
  v.map(fn(x) { x.to_string() })
}

///|
fn cd_bool(v : Bool?) -> String? {
  v.map(fn(b) { if b { "true" } else { "false" } })
}

///|
fn cd_rat(v : @moodiainfo.Rational?) -> String? {
  v.map(fn(r) { "\{r.num}/\{r.den}" })
}

///|
fn cd_dur(v : @moodiainfo.Duration?) -> String? {
  v.map(fn(d) { "\{d.units}/\{d.timescale}" })
}

///|
fn cd_f64(v : Double?) -> String? {
  v.map(fn(x) { x.to_string() })
}

///|
/// 时长等价：都缺 → true；一缺一有 → false；都有 → units/timescale 交叉比较
fn cd_dur_eq(a : @moodiainfo.Duration?, b : @moodiainfo.Duration?) -> Bool {
  match (a, b) {
    (None, None) => true
    (Some(x), Some(y)) =>
      if x.timescale <= 0L || y.timescale <= 0L {
        false
      } else {
        sp_cmp_frac(an=x.units, ad=x.timescale, cn=y.units, cd=y.timescale) == 0
      }
    _ => false
  }
}

///|
/// 有理数等价：都缺 → true；都有 → 交叉比较
fn cd_rat_eq(a : @moodiainfo.Rational?, b : @moodiainfo.Rational?) -> Bool {
  match (a, b) {
    (None, None) => true
    (Some(x), Some(y)) =>
      sp_cmp_frac(an=x.num, ad=x.den, cn=y.num, cd=y.den) == 0
    _ => false
  }
}

// ---------- 收集器 ----------

///|
priv struct CdDiff {
  entries : Array[FieldDiff]
  mut equal_count : Int32
  mut diff_count : Int32
}

///|
fn CdDiff::field(
  self : CdDiff,
  path~ : String,
  left~ : String?,
  right~ : String?,
  eq~ : Bool = left == right,
) -> Unit {
  self.entries.push({ path, left, right, identical: eq, })
  if eq {
    self.equal_count += 1
  } else {
    self.diff_count += 1
  }
}

// ---------- 轨字段表 ----------

///|
/// 一条轨的全部事实字段（稳定顺序；与自家 JSON 输出同名字段）
fn cd_track_fields(t : @moodiainfo.Track) -> (String, Array[(String, String?)]) {
  let f : Array[(String, String?)] = []
  let kind = match t {
    @moodiainfo.Video(v) => {
      f.push(("id", cd_i32(Some(v.id))))
      f.push(("codec", v.codec))
      f.push(("codec_id", v.codec_id))
      f.push(("title", v.title))
      f.push(("language", v.language))
      f.push(("duration", cd_dur(v.duration)))
      f.push(("playback_duration", cd_dur(v.playback_duration)))
      f.push(("bitrate", cd_i64(v.bitrate)))
      f.push(("width", cd_i32(Some(v.width))))
      f.push(("height", cd_i32(Some(v.height))))
      f.push(("frame_rate", cd_rat(v.frame_rate)))
      f.push(("bit_depth", cd_i32(v.bit_depth)))
      f.push(
        ("chroma_subsampling", v.chroma_subsampling.map(fn(c) { c.label() })),
      )
      f.push(
        (
          "color.primaries",
          match v.color {
            Some(ci) => cd_i32(ci.primaries)
            None => None
          },
        ),
      )
      f.push(
        (
          "color.transfer",
          match v.color {
            Some(ci) => cd_i32(ci.transfer)
            None => None
          },
        ),
      )
      f.push(
        (
          "color.matrix",
          match v.color {
            Some(ci) => cd_i32(ci.matrix)
            None => None
          },
        ),
      )
      f.push(
        (
          "color.full_range",
          match v.color {
            Some(ci) => cd_bool(ci.full_range)
            None => None
          },
        ),
      )
      f.push(
        (
          "static_hdr.max_cll",
          match v.static_hdr {
            Some(h) => cd_i64(h.max_cll)
            None => None
          },
        ),
      )
      f.push(
        (
          "static_hdr.max_fall",
          match v.static_hdr {
            Some(h) => cd_i64(h.max_fall)
            None => None
          },
        ),
      )
      let md = match v.static_hdr {
        Some(h) => h.mastering
        None => None
      }
      f.push(("static_hdr.mastering.red_x", cd_f64(md.bind(fn(m) { m.red_x }))))
      f.push(("static_hdr.mastering.red_y", cd_f64(md.bind(fn(m) { m.red_y }))))
      f.push(
        ("static_hdr.mastering.green_x", cd_f64(md.bind(fn(m) { m.green_x }))),
      )
      f.push(
        ("static_hdr.mastering.green_y", cd_f64(md.bind(fn(m) { m.green_y }))),
      )
      f.push(
        ("static_hdr.mastering.blue_x", cd_f64(md.bind(fn(m) { m.blue_x }))),
      )
      f.push(
        ("static_hdr.mastering.blue_y", cd_f64(md.bind(fn(m) { m.blue_y }))),
      )
      f.push(
        ("static_hdr.mastering.white_x", cd_f64(md.bind(fn(m) { m.white_x }))),
      )
      f.push(
        ("static_hdr.mastering.white_y", cd_f64(md.bind(fn(m) { m.white_y }))),
      )
      f.push(
        (
          "static_hdr.mastering.max_luminance",
          cd_f64(md.bind(fn(m) { m.max_luminance })),
        ),
      )
      f.push(
        (
          "static_hdr.mastering.min_luminance",
          cd_f64(md.bind(fn(m) { m.min_luminance })),
        ),
      )
      f.push(("rotation", cd_i32(v.rotation)))
      f.push(("interlaced", cd_bool(v.interlaced)))
      f.push(
        (
          "sampling.samples",
          match v.sampling {
            Some(s) => cd_i64(s.samples)
            None => None
          },
        ),
      )
      f.push(
        (
          "sampling.constant_interval",
          match v.sampling {
            Some(s) => cd_bool(s.constant_interval)
            None => None
          },
        ),
      )
      f.push(
        (
          "sampling.last_interval",
          match v.sampling {
            Some(s) => cd_dur(s.last_interval)
            None => None
          },
        ),
      )
      "video"
    }
    @moodiainfo.Audio(a) => {
      f.push(("id", cd_i32(Some(a.id))))
      f.push(("codec", a.codec))
      f.push(("codec_id", a.codec_id))
      f.push(("title", a.title))
      f.push(("language", a.language))
      f.push(("duration", cd_dur(a.duration)))
      f.push(("playback_duration", cd_dur(a.playback_duration)))
      f.push(("bitrate", cd_i64(a.bitrate)))
      f.push(("channels", cd_i32(a.channels)))
      f.push(("sample_rate", cd_i32(a.sample_rate)))
      f.push(("bit_depth", cd_i32(a.bit_depth)))
      f.push(("samples", cd_i64(a.samples)))
      "audio"
    }
    @moodiainfo.Subtitle(s) => {
      f.push(("id", cd_i32(Some(s.id))))
      f.push(("codec", s.codec))
      f.push(("codec_id", s.codec_id))
      f.push(("title", s.title))
      f.push(("language", s.language))
      f.push(("duration", cd_dur(s.duration)))
      f.push(("playback_duration", cd_dur(s.playback_duration)))
      f.push(("bitrate", cd_i64(s.bitrate)))
      "subtitle"
    }
    @moodiainfo.Data(d) => {
      f.push(("id", cd_i32(Some(d.id))))
      f.push(("codec", d.codec))
      f.push(("codec_id", d.codec_id))
      f.push(("title", d.title))
      f.push(("language", d.language))
      f.push(("duration", cd_dur(d.duration)))
      f.push(("playback_duration", cd_dur(d.playback_duration)))
      f.push(("bitrate", cd_i64(d.bitrate)))
      f.push(("handler", d.handler))
      "data"
    }
    @moodiainfo.Timecode(x) => {
      f.push(("id", cd_i32(Some(x.id))))
      f.push(("codec", x.codec))
      f.push(("codec_id", x.codec_id))
      f.push(("title", x.title))
      f.push(("language", x.language))
      f.push(("duration", cd_dur(x.duration)))
      f.push(("playback_duration", cd_dur(x.playback_duration)))
      f.push(("bitrate", cd_i64(x.bitrate)))
      f.push(("start_frame", cd_i32(x.start_frame)))
      f.push(("timescale", cd_i64(x.timescale)))
      f.push(("frame_duration", cd_i32(x.frame_duration)))
      f.push(("frame_count", cd_i32(x.frame_count)))
      f.push(("flags", cd_i32(x.flags)))
      f.push(
        (
          "mxf.package_role",
          match x.mxf {
            Some(m) => Some(m.package_role)
            None => None
          },
        ),
      )
      f.push(
        (
          "mxf.package_instance_uid",
          match x.mxf {
            Some(m) => Some(m.package_instance_uid)
            None => None
          },
        ),
      )
      f.push(
        (
          "mxf.edit_rate",
          match x.mxf {
            Some(m) => cd_rat(Some(m.edit_rate))
            None => None
          },
        ),
      )
      f.push(
        (
          "mxf.origin",
          match x.mxf {
            Some(m) => cd_i64(m.origin)
            None => None
          },
        ),
      )
      f.push(
        (
          "mxf.segments.count",
          match x.mxf {
            Some(m) => Some(m.segments.length().to_string())
            None => None
          },
        ),
      )
      match x.mxf {
        Some(m) =>
          for i, seg in m.segments {
            let p = "mxf.segments[\{i}]."
            f.push((p + "start_frame", cd_i64(Some(seg.start_frame))))
            f.push((p + "base", cd_i32(Some(seg.base))))
            f.push((p + "drop_frame", cd_bool(Some(seg.drop_frame))))
            f.push((p + "duration_units", cd_i64(Some(seg.duration_units))))
          }
        None => ()
      }
      "timecode"
    }
    @moodiainfo.Chapter(h) => {
      f.push(("id", cd_i32(Some(h.id))))
      f.push(("codec", h.codec))
      f.push(("codec_id", h.codec_id))
      f.push(("title", h.title))
      f.push(("language", h.language))
      f.push(("duration", cd_dur(h.duration)))
      f.push(("playback_duration", cd_dur(h.playback_duration)))
      f.push(("bitrate", cd_i64(h.bitrate)))
      "chapter"
    }
  }
  (kind, f)
}

///|
/// 哪些字段按时长 / 有理数精确等价判定（其余按文本相等）
fn cd_field_eq(
  name : String,
  l : String?,
  r : String?,
  lv : @moodiainfo.Track,
  rv : @moodiainfo.Track,
) -> Bool {
  if l is None || r is None {
    return l == r
  }
  let (ld, lr) = cd_track_dur_rat(lv, name)
  let (rd, rr) = cd_track_dur_rat(rv, name)
  match (ld, rd) {
    (Some(a), Some(b)) => cd_dur_eq(Some(a), Some(b))
    _ =>
      match (lr, rr) {
        (Some(a), Some(b)) => cd_rat_eq(Some(a), Some(b))
        _ => l == r
      }
  }
}

///|
/// 取某轨上名为 name 的时长 / 有理数字段（供精确等价判定）
fn cd_track_dur_rat(
  t : @moodiainfo.Track,
  name : String,
) -> (@moodiainfo.Duration?, @moodiainfo.Rational?) {
  match t {
    @moodiainfo.Video(v) =>
      if name == "duration" {
        (v.duration, None)
      } else if name == "playback_duration" {
        (v.playback_duration, None)
      } else if name == "frame_rate" {
        (None, v.frame_rate)
      } else if name == "sampling.last_interval" {
        match v.sampling {
          Some(s) => (s.last_interval, None)
          None => (None, None)
        }
      } else {
        (None, None)
      }
    @moodiainfo.Audio(a) =>
      if name == "duration" {
        (a.duration, None)
      } else if name == "playback_duration" {
        (a.playback_duration, None)
      } else {
        (None, None)
      }
    @moodiainfo.Subtitle(s) =>
      if name == "duration" {
        (s.duration, None)
      } else if name == "playback_duration" {
        (s.playback_duration, None)
      } else {
        (None, None)
      }
    @moodiainfo.Data(d) =>
      if name == "duration" {
        (d.duration, None)
      } else if name == "playback_duration" {
        (d.playback_duration, None)
      } else {
        (None, None)
      }
    @moodiainfo.Timecode(x) =>
      if name == "duration" {
        (x.duration, None)
      } else if name == "playback_duration" {
        (x.playback_duration, None)
      } else if name == "mxf.edit_rate" {
        match x.mxf {
          Some(m) => (None, Some(m.edit_rate))
          None => (None, None)
        }
      } else {
        (None, None)
      }
    @moodiainfo.Chapter(h) =>
      if name == "duration" {
        (h.duration, None)
      } else if name == "playback_duration" {
        (h.playback_duration, None)
      } else {
        (None, None)
      }
  }
}

///|
fn cd_group_tracks(
  r : @moodiainfo.Report,
) -> Map[String, Array[@moodiainfo.Track]] {
  let groups : Map[String, Array[@moodiainfo.Track]] = Map([])
  for kind in ["video", "audio", "subtitle", "data", "timecode", "chapter"] {
    groups[kind] = []
  }
  for t in r.tracks {
    let (kind, _) = cd_track_fields(t)
    groups[kind].push(t)
  }
  groups
}

///|
/// 在字段表里按名取值（首条匹配）
fn cd_find_field(fields : Array[(String, String?)], name : String) -> String? {
  let mut out : String? = None
  for (k, v) in fields {
    if k == name && out is None {
      out = v
    }
  }
  out
}

///|
/// 在标签表里按键取首个值
fn cd_find_tag(tags : Array[@moodiainfo.Tag], key : String) -> String? {
  let mut out : String? = None
  for t in tags {
    if t.key == key && out is None {
      out = Some(t.value)
    }
  }
  out
}

// ---------- 顶层 ----------

///|
/// 两份报告逐字段事实对比：容器、文件大小、时长、码率、六类轨条数、按同类型序号配对的全部字段、标签、章节
pub fn compare_reports(
  left_path : String,
  left : @moodiainfo.Report,
  right_path : String,
  right : @moodiainfo.Report,
) -> DiffReport {
  let d = CdDiff::{ entries: [], equal_count: 0, diff_count: 0, }
  d.field(
    path="container.kind",
    left=Some(container_kind(left.container)),
    right=Some(container_kind(right.container)),
  )
  d.field(
    path="container.detail",
    left=cd_container_detail(left.container),
    right=cd_container_detail(right.container),
  )
  d.field(
    path="file_size",
    left=cd_i64(Some(left.file_size)),
    right=cd_i64(Some(right.file_size)),
    eq=left.file_size == right.file_size,
  )
  d.field(
    path="duration",
    left=cd_dur(left.duration),
    right=cd_dur(right.duration),
    eq=cd_dur_eq(left.duration, right.duration),
  )
  d.field(
    path="bitrate",
    left=cd_i64(left.bitrate),
    right=cd_i64(right.bitrate),
  )
  let lg = cd_group_tracks(left)
  let rg = cd_group_tracks(right)
  for kind in ["video", "audio", "subtitle", "data", "timecode", "chapter"] {
    let lt = lg[kind]
    let rt = rg[kind]
    d.field(
      path="track_counts.\{kind}",
      left=Some(lt.length().to_string()),
      right=Some(rt.length().to_string()),
    )
    let n = if lt.length() > rt.length() { lt.length() } else { rt.length() }
    for i in 0..<n {
      if i >= lt.length() || i >= rt.length() {
        d.field(
          path="\{kind}[\{i}]",
          left=if i < lt.length() { Some("present") } else { None },
          right=if i < rt.length() { Some("present") } else { None },
        )
        continue
      }
      let (_, lf) = cd_track_fields(lt[i])
      let (_, rf) = cd_track_fields(rt[i])
      for (fname, lval) in lf {
        let rval = cd_find_field(rf, fname)
        d.field(
          path="\{kind}[\{i}].\{fname}",
          left=lval,
          right=rval,
          eq=cd_field_eq(fname, lval, rval, lt[i], rt[i]),
        )
      }
    }
  }
  // 标签：按首次出现的键序取并集
  let keys : Array[String] = []
  for tag in left.tags {
    if !keys.contains(tag.key) {
      keys.push(tag.key)
    }
  }
  for tag in right.tags {
    if !keys.contains(tag.key) {
      keys.push(tag.key)
    }
  }
  for key in keys {
    let lv = cd_find_tag(left.tags, key)
    let rv = cd_find_tag(right.tags, key)
    d.field(path="tags.\{key}", left=lv, right=rv)
  }
  d.field(
    path="chapters.count",
    left=Some(left.chapters.length().to_string()),
    right=Some(right.chapters.length().to_string()),
  )
  let cn = if left.chapters.length() > right.chapters.length() {
    left.chapters.length()
  } else {
    right.chapters.length()
  }
  for i in 0..<cn {
    if i >= left.chapters.length() || i >= right.chapters.length() {
      d.field(
        path="chapters[\{i}]",
        left=if i < left.chapters.length() { Some("present") } else { None },
        right=if i < right.chapters.length() { Some("present") } else { None },
      )
      continue
    }
    let lc = left.chapters[i]
    let rc = right.chapters[i]
    d.field(path="chapters[\{i}].title", left=lc.title, right=rc.title)
    d.field(
      path="chapters[\{i}].start",
      left=cd_dur(Some(lc.start)),
      right=cd_dur(Some(rc.start)),
      eq=cd_dur_eq(Some(lc.start), Some(rc.start)),
    )
    d.field(
      path="chapters[\{i}].end",
      left=cd_dur(lc.end),
      right=cd_dur(rc.end),
      eq=cd_dur_eq(lc.end, rc.end),
    )
  }
  {
    schema_version: @moodiainfo.schema_version,
    left_path,
    right_path,
    identical: d.diff_count == 0,
    equal_count: d.equal_count,
    diff_count: d.diff_count,
    entries: d.entries,
  }
}

///|
/// 容器细节：品牌 / doc type / form / m2ts
fn cd_container_detail(c : @moodiainfo.Container) -> String? {
  match c {
    @moodiainfo.Isobmff(b) => Some(b.join(","))
    @moodiainfo.Matroska(x) => Some(x)
    @moodiainfo.Riff(x) => Some(x)
    @moodiainfo.MpegTs(b) => Some(if b { "m2ts" } else { "ts" })
    _ => None
  }
}

// ---------- JSON ----------

///|
fn FieldDiff::to_json(self : FieldDiff) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["path"] = @json.Json::string(self.path)
  m["left"] = match self.left {
    Some(s) => @json.Json::string(s)
    None => @json.Json::null()
  }
  m["right"] = match self.right {
    Some(s) => @json.Json::string(s)
    None => @json.Json::null()
  }
  m["identical"] = @json.Json::boolean(self.identical)
  @json.Json::object(m)
}

///|
pub fn DiffReport::to_json(self : DiffReport) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["schema_version"] = @json.Json::string(self.schema_version)
  m["left_path"] = @json.Json::string(self.left_path)
  m["right_path"] = @json.Json::string(self.right_path)
  m["identical"] = @json.Json::boolean(self.identical)
  m["equal_count"] = sp_json_i32(self.equal_count.to_int())
  m["diff_count"] = sp_json_i32(self.diff_count.to_int())
  m["entries"] = @json.Json::array(self.entries.map(fn(e) { e.to_json() }))
  @json.Json::object(m)
}

///|
pub fn DiffReport::to_json_string(
  self : DiffReport,
  indent~ : Int32 = 2,
) -> String {
  self.to_json().stringify(indent~)
}
