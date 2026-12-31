///|
// m5_facts.mbt — 把一份 Report 摊成「事实行」：CSV / HTML / XML / --Inform 与 --Full 展开共用同一份事实，
// 四种格式只是不同的排版；字段名全部是自家 schema 的键名（嵌套对象用点号连接），值只报客观事实。
//
// 一条事实 = 段（general / track / tag / chapter）+ 轨序号 / 轨 id / 轨类 + 字段名 + 文本值 + 是否缺证。
// `--Full` 时缺证的事实也列（值留空）；不开 `--Full` 时缺证的不出现。

///|
struct Fact {
  /// `general` / `track` / `tag` / `chapter`
  section : String
  /// 轨序号（从 1 起）；非轨事实为 0
  track_index : Int32
  track_id : Int32
  /// `video` / `audio` / `subtitle` / `data` / `timecode` / `chapter`；非轨为空串
  track_kind : String
  field : String
  /// 已是文本：Int64 原样、时长 `units/timescale`、分数 `num/den`、布尔 `true` / `false`、数组为 JSON 文本
  value : String
  /// 缺证（Option 为 None）
  missing : Bool
}

///|
fn fact_general(field : String, value : String) -> Fact {
  {
    section: "general",
    track_index: 0,
    track_id: 0,
    track_kind: "",
    field,
    value,
    missing: false,
  }
}

///|
fn fact_general_opt(field : String, value : String?) -> Fact {
  {
    section: "general",
    track_index: 0,
    track_id: 0,
    track_kind: "",
    field,
    value: value.unwrap_or(""),
    missing: value is None,
  }
}

///|
fn fact_track(
  index : Int32,
  id : Int32,
  kind : String,
  field : String,
  value : String?,
) -> Fact {
  {
    section: "track",
    track_index: index,
    track_id: id,
    track_kind: kind,
    field,
    value: value.unwrap_or(""),
    missing: value is None,
  }
}

///|
fn fact_other(
  section : String,
  index : Int32,
  field : String,
  value : String?,
) -> Fact {
  {
    section,
    track_index: index,
    track_id: 0,
    track_kind: "",
    field,
    value: value.unwrap_or(""),
    missing: value is None,
  }
}

// ---------- 值 → 文本 ----------

///|
fn fact_i64(v : Int64?) -> String? {
  match v {
    Some(x) => Some(x.to_string())
    None => None
  }
}

///|
fn fact_i32(v : Int32?) -> String? {
  match v {
    Some(x) => Some(x.to_string())
    None => None
  }
}

///|
fn fact_bool(v : Bool?) -> String? {
  match v {
    Some(b) => Some(if b { "true" } else { "false" })
    None => None
  }
}

///|
/// 时长原值 `units/timescale`
fn fact_dur(v : @moodiainfo.Duration?) -> String? {
  match v {
    Some(d) => Some("\{d.units}/\{d.timescale}")
    None => None
  }
}

///|
/// 分数原值 `num/den`
fn fact_rat(v : @moodiainfo.Rational?) -> String? {
  match v {
    Some(r) => Some("\{r.num}/\{r.den}")
    None => None
  }
}

///|
/// Double 事实：有限值原样；NaN / ±Inf 与 None 一样按缺证处理（值留空、标 missing，不当成已存在的空串）
fn fact_f64(v : Double?) -> String? {
  match v {
    Some(x) => if x.is_finite() { Some(x.to_string()) } else { None }
    None => None
  }
}

// ---------- Report → 事实行 ----------

///|
fn report_facts(
  path : String,
  report : @moodiainfo.Report,
  full~ : Bool,
) -> Array[Fact] {
  let facts : Array[Fact] = []
  // 常规
  facts.push(fact_general("path", path))
  facts.push(fact_general("container", report.container.label()))
  facts.push(
    fact_general("container_kind", container_kind_text(report.container)),
  )
  match report.container {
    @moodiainfo.Isobmff(brands) =>
      facts.push(
        fact_general(
          "brands",
          @json.Json::array(brands.map(@json.Json::string)).stringify(),
        ),
      )
    @moodiainfo.Matroska(doc) => facts.push(fact_general("doctype", doc))
    @moodiainfo.Riff(form) => facts.push(fact_general("form_type", form))
    @moodiainfo.MpegTs(m2ts) =>
      facts.push(fact_general("m2ts", if m2ts { "true" } else { "false" }))
    _ => ()
  }
  facts.push(fact_general("file_size", report.file_size.to_string()))
  facts.push(fact_general_opt("duration", fact_dur(report.duration)))
  facts.push(fact_general_opt("bitrate", fact_i64(report.bitrate)))
  // 轨道
  for i, track in report.tracks {
    let index = (i + 1).to_int()
    let kind = @moodiainfo.Track::kind(track)
    let (id, common) = track_common_facts(track)
    facts.push(fact_track(index, id, kind, "kind", Some(kind)))
    for (field, value) in common {
      facts.push(fact_track(index, id, kind, field, value))
    }
    track_extra_facts(facts, index, id, kind, track)
  }
  // 标签
  for i, tag in report.tags {
    let index = (i + 1).to_int()
    facts.push(fact_other("tag", index, "key", Some(tag.key)))
    facts.push(fact_other("tag", index, "value", Some(tag.value)))
  }
  // 章节
  for i, ch in report.chapters {
    let index = (i + 1).to_int()
    facts.push(fact_other("chapter", index, "title", ch.title))
    facts.push(fact_other("chapter", index, "start", fact_dur(Some(ch.start))))
    facts.push(fact_other("chapter", index, "end", fact_dur(ch.end)))
  }
  if full {
    facts
  } else {
    facts.filter(fn(f) { !f.missing })
  }
}

///|
/// 容器 kind（与 JSON 的 `kind` 同名）
fn container_kind_text(c : @moodiainfo.Container) -> String {
  guard ToJson::to_json(c) is @json.Json::Object(fields) else { return "" }
  guard fields.get("kind") is Some(@json.Json::String(k)) else { return "" }
  k
}

///|
/// 所有轨道都有的字段（除 kind）
fn track_common_facts(
  track : @moodiainfo.Track,
) -> (Int32, Array[(String, String?)]) {
  let (id, codec, codec_id, title, language, duration, playback, bitrate) = match
    track {
    @moodiainfo.Video(t) =>
      (
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.playback_duration,
        t.bitrate,
      )
    @moodiainfo.Audio(t) =>
      (
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.playback_duration,
        t.bitrate,
      )
    @moodiainfo.Subtitle(t) =>
      (
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.playback_duration,
        t.bitrate,
      )
    @moodiainfo.Data(t) =>
      (
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.playback_duration,
        t.bitrate,
      )
    @moodiainfo.Timecode(t) =>
      (
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.playback_duration,
        t.bitrate,
      )
    @moodiainfo.Chapter(t) =>
      (
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.playback_duration,
        t.bitrate,
      )
  }
  let common : Array[(String, String?)] = [
    ("id", Some(id.to_string())),
    ("codec", codec),
    ("codec_id", codec_id),
    ("title", title),
    ("language", language),
    ("duration", fact_dur(duration)),
    ("playback_duration", fact_dur(playback)),
    ("bitrate", fact_i64(bitrate)),
  ]
  (id, common)
}

///|
/// 每类轨道自己的字段（嵌套对象用点号连接；数组给 JSON 文本）
fn track_extra_facts(
  facts : Array[Fact],
  index : Int32,
  id : Int32,
  kind : String,
  track : @moodiainfo.Track,
) -> Unit {
  fn push(field : String, value : String?) -> Unit {
    facts.push(fact_track(index, id, kind, field, value))
  }
  match track {
    @moodiainfo.Video(t) => {
      push("width", Some(t.width.to_string()))
      push("height", Some(t.height.to_string()))
      push("frame_rate", fact_rat(t.frame_rate))
      push("bit_depth", fact_i32(t.bit_depth))
      push(
        "chroma_subsampling",
        match t.chroma_subsampling {
          Some(c) => Some(c.label())
          None => None
        },
      )
      match t.color {
        None => {
          push("color.primaries", None)
          push("color.transfer", None)
          push("color.matrix", None)
          push("color.full_range", None)
        }
        Some(c) => {
          push("color.primaries", fact_i32(c.primaries))
          push("color.transfer", fact_i32(c.transfer))
          push("color.matrix", fact_i32(c.matrix))
          push("color.full_range", fact_bool(c.full_range))
        }
      }
      match t.static_hdr {
        None => {
          push("static_hdr.max_cll", None)
          push("static_hdr.max_fall", None)
          for k in mastering_keys() {
            push("static_hdr.mastering.\{k}", None)
          }
        }
        Some(h) => {
          push("static_hdr.max_cll", fact_i64(h.max_cll))
          push("static_hdr.max_fall", fact_i64(h.max_fall))
          match h.mastering {
            None =>
              for k in mastering_keys() {
                push("static_hdr.mastering.\{k}", None)
              }
            Some(m) => {
              push("static_hdr.mastering.red_x", fact_f64(m.red_x))
              push("static_hdr.mastering.red_y", fact_f64(m.red_y))
              push("static_hdr.mastering.green_x", fact_f64(m.green_x))
              push("static_hdr.mastering.green_y", fact_f64(m.green_y))
              push("static_hdr.mastering.blue_x", fact_f64(m.blue_x))
              push("static_hdr.mastering.blue_y", fact_f64(m.blue_y))
              push("static_hdr.mastering.white_x", fact_f64(m.white_x))
              push("static_hdr.mastering.white_y", fact_f64(m.white_y))
              push(
                "static_hdr.mastering.max_luminance",
                fact_f64(m.max_luminance),
              )
              push(
                "static_hdr.mastering.min_luminance",
                fact_f64(m.min_luminance),
              )
            }
          }
        }
      }
      push("rotation", fact_i32(t.rotation))
      push("interlaced", fact_bool(t.interlaced))
      match t.sampling {
        None => {
          push("sampling.samples", None)
          push("sampling.constant_interval", None)
          push("sampling.last_interval", None)
        }
        Some(s) => {
          push("sampling.samples", fact_i64(s.samples))
          push("sampling.constant_interval", fact_bool(s.constant_interval))
          push("sampling.last_interval", fact_dur(s.last_interval))
        }
      }
    }
    @moodiainfo.Audio(t) => {
      push("channels", fact_i32(t.channels))
      push("sample_rate", fact_i32(t.sample_rate))
      push("bit_depth", fact_i32(t.bit_depth))
      push("samples", fact_i64(t.samples))
    }
    @moodiainfo.Subtitle(_) => ()
    @moodiainfo.Data(t) => push("handler", t.handler)
    @moodiainfo.Timecode(t) => {
      push("start_frame", fact_i32(t.start_frame))
      push("timescale", fact_i64(t.timescale))
      push("frame_duration", fact_i32(t.frame_duration))
      push("frame_count", fact_i32(t.frame_count))
      push("flags", fact_i32(t.flags))
      match t.mxf {
        None => ()
        Some(m) => {
          push("mxf.package_role", Some(m.package_role))
          push("mxf.package_instance_uid", Some(m.package_instance_uid))
          push("mxf.edit_rate", fact_rat(Some(m.edit_rate)))
          push("mxf.origin", fact_i64(m.origin))
          push("mxf.segments", Some(mxf_segments_text(m)))
        }
      }
    }
    @moodiainfo.Chapter(_) => ()
  }
}

///|
fn mastering_keys() -> Array[String] {
  [
    "red_x", "red_y", "green_x", "green_y", "blue_x", "blue_y", "white_x", "white_y",
    "max_luminance", "min_luminance",
  ]
}

///|
/// MXF 时间码段数组：与 JSON 同形（start_frame / base / drop_frame / duration_units）
fn mxf_segments_text(m : @moodiainfo.MxfTimecode) -> String {
  let segs : Array[@json.Json] = []
  for s in m.segments {
    let seg : Map[String, @json.Json] = Map([])
    seg["start_frame"] = @json.Json::number(
      s.start_frame.to_double(),
      repr=s.start_frame.to_string(),
    )
    seg["base"] = @json.Json::number(s.base.to_double())
    seg["drop_frame"] = @json.Json::boolean(s.drop_frame)
    seg["duration_units"] = @json.Json::number(
      s.duration_units.to_double(),
      repr=s.duration_units.to_string(),
    )
    segs.push(@json.Json::object(seg))
  }
  @json.Json::array(segs).stringify()
}

// ---------- 字段标签（中文 / 英文） ----------

///|
/// 字段与段落标题的中英文（Text / HTML / XML 的标题用；`lang` 为 `zh` / `en`，未知按中文）
fn m5_label(key : String, lang : String) -> String {
  let en = lang == "en"
  match key {
    "general" => if en { "General" } else { "常规信息" }
    "tracks" => if en { "Tracks" } else { "轨道" }
    "tags" => if en { "Tags" } else { "标签" }
    "chapters" => if en { "Chapters" } else { "章节" }
    "disc" => if en { "Disc" } else { "盘目录" }
    "file" => if en { "File" } else { "文件" }
    "container" => if en { "Container" } else { "容器" }
    "container_kind" => if en { "Container kind" } else { "容器种类" }
    "path" => if en { "Path" } else { "路径" }
    "file_size" =>
      if en {
        "File size (bytes)"
      } else {
        "文件大小（字节）"
      }
    "duration" => if en { "Duration" } else { "时长" }
    "bitrate" => if en { "Bitrate (bit/s)" } else { "码率（bit/s）" }
    "playback_duration" => if en { "Playback duration" } else { "播放时长" }
    "codec" => if en { "Codec" } else { "编码" }
    "codec_id" => if en { "Codec ID" } else { "编码标识" }
    "title" => if en { "Title" } else { "标题" }
    "language" => if en { "Language" } else { "语言" }
    "width" => if en { "Width (px)" } else { "宽度（像素）" }
    "height" => if en { "Height (px)" } else { "高度（像素）" }
    "frame_rate" => if en { "Frame rate" } else { "帧率" }
    "bit_depth" => if en { "Bit depth" } else { "位深" }
    "chroma_subsampling" =>
      if en {
        "Chroma subsampling"
      } else {
        "色度采样"
      }
    "rotation" => if en { "Rotation (deg)" } else { "旋转（度）" }
    "interlaced" => if en { "Interlaced" } else { "隔行" }
    "channels" => if en { "Channels" } else { "声道数" }
    "sample_rate" => if en { "Sample rate (Hz)" } else { "采样率（Hz）" }
    "samples" => if en { "Samples per channel" } else { "每声道采样数" }
    "handler" => if en { "Handler" } else { "处理器" }
    "start_frame" => if en { "Start frame" } else { "起始帧" }
    "frame_count" => if en { "Frame count" } else { "帧数" }
    "flags" => if en { "Flags" } else { "标志位" }
    "start" => if en { "Start" } else { "开始" }
    "end" => if en { "End" } else { "结束" }
    "key" => if en { "Key" } else { "键" }
    "value" => if en { "Value" } else { "值" }
    "id" => "id"
    "kind" => if en { "Kind" } else { "种类" }
    "video" => if en { "Video" } else { "视频" }
    "audio" => if en { "Audio" } else { "音频" }
    "subtitle" => if en { "Subtitle" } else { "字幕" }
    "data" => if en { "Data" } else { "数据" }
    "timecode" => if en { "Timecode" } else { "时间码" }
    "chapter" => if en { "Chapter" } else { "章节" }
    "track" => if en { "Track" } else { "轨道" }
    "tag" => if en { "Tag" } else { "标签" }
    "none" => if en { "(none)" } else { "（缺）" }
    _ => key
  }
}
