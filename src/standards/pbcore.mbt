///|
/// PBCore 2.1（命名空间 `http://www.pbcore.org/PBCore#`）输出：一个 `pbcoreDescriptionDocument`，
/// 每个 `Report` 产出一条 `pbcoreInstantiation`（文件级事实：时长、大小、码率、轨道数、容器 / 标签注记、章节注记），
/// 每条轨道一个 `instantiationEssenceTrack`（类型、编码、帧率、采样率、位深、画面尺寸、宽高比、时长、语言、
/// 以及用 `essenceTrackAnnotation` 承载的轨道号 / 编码 id / 色度 / 色彩原值 / 档位 / 时间码）。
///
/// 元素名按 PBCore 2.1 XSD 原文（`instantiationStandard`、`instantiationEssenceTrack`、`essenceTrackFrameRate` …）；
/// PBCore 没有对应元素的量（声道数、色度采样、H.273 色彩整数、时间码）用 `essenceTrackAnnotation annotationType="…"` 记原值。
/// 读不到的字段整个元素不写。`pbcoreAsset`（编目描述）需要人工输入，本库不产出。

///|
/// 轨道种类 → PBCore `essenceTrackType` 受控词表值。
fn pbcore_track_type(kind : String) -> String {
  match kind {
    "video" => "Video"
    "audio" => "Audio"
    "subtitle" | "chapter" => "Text"
    _ => "Data"
  }
}

///|
/// 一条 `essenceTrackAnnotation`。
fn pbcore_annotation(w : XmlWriter, kind~ : String, text : String?) -> Unit {
  match text {
    Some(t) =>
      w.leaf("essenceTrackAnnotation", t, attrs=[("annotationType", kind)])
    None => ()
  }
}

///|
/// schema 1.2 / 1.3 的新事实：全部走 essenceTrackAnnotation（annotationType = 标签），None 不在表里
fn pbcore_annotations(w : XmlWriter, f : StdNewFacts) -> Unit {
  for pair in f.ints {
    pbcore_annotation(w, kind=pair.0, Some(pair.1.to_string()))
  }
  for pair in f.strs {
    pbcore_annotation(w, kind=pair.0, Some(pair.1))
  }
  for pair in f.bools {
    pbcore_annotation(
      w,
      kind=pair.0,
      Some(if pair.1 { "true" } else { "false" }),
    )
  }
}

///|
fn pbcore_essence_track_common(
  w : XmlWriter,
  track_id : Int32,
  kind : String,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
  created : Int64?,
  modified : Int64?,
) -> Unit {
  w.leaf("essenceTrackType", pbcore_track_type(kind))
  w.leaf_opt("essenceTrackEncoding", codec)
  pbcore_annotation(w, kind="track id", Some(track_id.to_string()))
  pbcore_annotation(w, kind="source track kind", Some(kind))
  pbcore_annotation(w, kind="codec id", codec_id)
  pbcore_annotation(w, kind="title", title)
  w.leaf_opt("essenceTrackLanguage", language)
  match bitrate {
    Some(b) =>
      w.leaf("essenceTrackDataRate", b.to_string(), attrs=[
        ("dataRateType", "bit rate"),
        ("dataRateUnits", "bps"),
      ])
    None => ()
  }
  match duration.bind(std_dur_seconds).bind(std_clock) {
    Some(text) => w.leaf("essenceTrackDuration", text)
    None => ()
  }
  match created {
    Some(s) =>
      w.leaf("essenceTrackAnnotation", std_iso8601(s), attrs=[
        ("annotationType", "track creation time (UTC)"),
      ])
    None => ()
  }
  match modified {
    Some(s) =>
      w.leaf("essenceTrackAnnotation", std_iso8601(s), attrs=[
        ("annotationType", "track modification time (UTC)"),
      ])
    None => ()
  }
}

///|
/// 色彩原值（ITU-T H.273 整数 / 全范围标志）注记。
fn pbcore_color(w : XmlWriter, color : @moodiainfo.ColorInfo?) -> Unit {
  match color {
    None => ()
    Some(c) => {
      pbcore_annotation(
        w,
        kind="color primaries (ITU-T H.273)",
        std_opt_i32(c.primaries),
      )
      pbcore_annotation(
        w,
        kind="color transfer (ITU-T H.273)",
        std_opt_i32(c.transfer),
      )
      pbcore_annotation(
        w,
        kind="color matrix (ITU-T H.273)",
        std_opt_i32(c.matrix),
      )
      match c.full_range {
        Some(true) =>
          pbcore_annotation(w, kind="color full range", Some("true"))
        Some(false) =>
          pbcore_annotation(w, kind="color full range", Some("false"))
        None => ()
      }
      // 规范简称（ITU-T H.273 表 2 / 3 / 4 的名字）：PBCore 2.1 的 XSD 没有 ColorSpace 类元素，仍走 annotation
      std_color_names_each(
        c,
        fn(name) { pbcore_annotation(w, kind="color primaries", name) },
        fn(name) { pbcore_annotation(w, kind="color transfer", name) },
        fn(name) { pbcore_annotation(w, kind="color matrix", name) },
        fn(name) { pbcore_annotation(w, kind="color range", Some(name)) },
      )
    }
  }
}

///|
fn pbcore_video_track(w : XmlWriter, v : @moodiainfo.VideoTrack) -> Unit {
  w.open("instantiationEssenceTrack")
  pbcore_essence_track_common(
    w,
    v.id,
    "video",
    v.codec,
    v.codec_id,
    v.title,
    v.language,
    v.duration,
    v.bitrate,
    v.created,
    v.modified,
  )
  match v.frame_rate {
    Some(f) => w.leaf("essenceTrackFrameRate", std_rat_text(f))
    None => ()
  }
  w.leaf_opt("essenceTrackBitDepth", std_opt_i32(v.bit_depth))
  if std_has_size(v) {
    w.leaf("essenceTrackFrameSize", "\{v.width} x \{v.height}", attrs=[
      ("frameSizeUnits", "pixels"),
    ])
  }
  match std_aspect_ratio(v.width, v.height) {
    Some(ar) => w.leaf("essenceTrackAspectRatio", ar)
    None => ()
  }
  pbcore_annotation(
    w,
    kind="chroma subsampling",
    v.chroma_subsampling.map(fn(c) { c.label() }),
  )
  pbcore_annotation(w, kind="profile", v.profile)
  pbcore_annotation(w, kind="level", v.level)
  pbcore_annotation(w, kind="tier", v.tier)
  match v.interlaced {
    Some(true) => pbcore_annotation(w, kind="interlaced", Some("true"))
    Some(false) => pbcore_annotation(w, kind="interlaced", Some("false"))
    None => ()
  }
  pbcore_annotation(
    w,
    kind="rotation degrees clockwise",
    std_opt_i32(v.rotation),
  )
  match v.sampling {
    None => ()
    Some(s) => {
      pbcore_annotation(w, kind="decoded sample count", std_opt_i64(s.samples))
      match s.constant_interval {
        Some(true) =>
          pbcore_annotation(w, kind="constant decode interval", Some("true"))
        Some(false) =>
          pbcore_annotation(w, kind="constant decode interval", Some("false"))
        None => ()
      }
    }
  }
  pbcore_color(w, v.color)
  match v.static_hdr {
    None => ()
    Some(h) => {
      pbcore_annotation(w, kind="MaxCLL", std_opt_i64(h.max_cll))
      pbcore_annotation(w, kind="MaxFALL", std_opt_i64(h.max_fall))
    }
  }
  pbcore_annotations(w, std_nf_video(v))
  w.close("instantiationEssenceTrack")
}

///|
fn pbcore_audio_track(w : XmlWriter, a : @moodiainfo.AudioTrack) -> Unit {
  w.open("instantiationEssenceTrack")
  pbcore_essence_track_common(
    w,
    a.id,
    "audio",
    a.codec,
    a.codec_id,
    a.title,
    a.language,
    a.duration,
    a.bitrate,
    a.created,
    a.modified,
  )
  // PBCore 2.1 XSD：pbcoreEssenceTrack/essenceTrackSamplingRate（属性 units）
  w.leaf_opt("essenceTrackSamplingRate", std_opt_i32(a.sample_rate))
  w.leaf_opt("essenceTrackBitDepth", std_opt_i32(a.bit_depth))
  pbcore_annotation(w, kind="channels", std_opt_i32(a.channels))
  pbcore_annotation(
    w,
    kind="source sample count per channel",
    std_opt_i64(a.samples),
  )
  pbcore_annotations(w, std_nf_audio(a))
  w.close("instantiationEssenceTrack")
}

///|
fn pbcore_text_or_data_track(
  w : XmlWriter,
  id : Int32,
  kind : String,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
  handler : String?,
  created : Int64?,
  modified : Int64?,
) -> Unit {
  w.open("instantiationEssenceTrack")
  pbcore_essence_track_common(
    w, id, kind, codec, codec_id, title, language, duration, bitrate, created, modified,
  )
  pbcore_annotation(w, kind="handler", handler)
  w.close("instantiationEssenceTrack")
}

///|
fn pbcore_timecode_track(w : XmlWriter, t : @moodiainfo.TimecodeTrack) -> Unit {
  w.open("instantiationEssenceTrack")
  pbcore_essence_track_common(
    w,
    t.id,
    "timecode",
    t.codec,
    t.codec_id,
    t.title,
    t.language,
    t.duration,
    t.bitrate,
    t.created,
    t.modified,
  )
  match std_tmcd_timecode(t) {
    Some(tc) => pbcore_annotation(w, kind="timecode", Some(tc))
    None => ()
  }
  pbcore_annotation(w, kind="timecode start frame", std_opt_i32(t.start_frame))
  pbcore_annotation(w, kind="timecode timescale", std_opt_i64(t.timescale))
  pbcore_annotation(
    w,
    kind="timecode frame duration",
    std_opt_i32(t.frame_duration),
  )
  pbcore_annotation(w, kind="timecode frame count", std_opt_i32(t.frame_count))
  pbcore_annotation(w, kind="timecode flags", std_opt_i32(t.flags))
  match t.mxf {
    None => ()
    Some(m) => {
      pbcore_annotation(
        w,
        kind="mxf timecode package role",
        Some(m.package_role),
      )
      pbcore_annotation(
        w,
        kind="mxf timecode package instance uid",
        Some(m.package_instance_uid),
      )
      pbcore_annotation(
        w,
        kind="mxf timecode edit rate",
        Some(std_rat_text(m.edit_rate)),
      )
      pbcore_annotation(w, kind="mxf timecode origin", std_opt_i64(m.origin))
      for seg in m.segments {
        pbcore_annotation(
          w,
          kind="mxf timecode segment start frame",
          Some(std_i64(seg.start_frame)),
        )
        pbcore_annotation(
          w,
          kind="mxf timecode segment rounded base",
          Some(std_i32(seg.base)),
        )
        pbcore_annotation(
          w,
          kind="mxf timecode segment drop frame",
          Some(if seg.drop_frame { "true" } else { "false" }),
        )
        pbcore_annotation(
          w,
          kind="mxf timecode segment duration",
          Some(std_i64(seg.duration_units)),
        )
      }
    }
  }
  w.close("instantiationEssenceTrack")
}

///|
/// 文件级：有视频轨 → `Moving Image`，只有音频 → `Sound`，其它不写。
fn pbcore_media_type(f : Facts) -> String? {
  if f.videos.length() > 0 {
    Some("Moving Image")
  } else if f.audios.length() > 0 {
    Some("Sound")
  } else {
    None
  }
}

///|
fn pbcore_document(report : @moodiainfo.Report) -> String {
  let f = std_facts(report)
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("pbcoreDescriptionDocument", attrs=[
    ("xmlns", "http://www.pbcore.org/PBCore#"),
    ("xmlns:xsi", "http://www.w3.org/2001/XMLSchema-instance"),
    (
      "xsi:schemaLocation", "http://www.pbcore.org/PBCore# https://www.pbcore.org/PBCore/xsd/pbcore-2.1.xsd",
    ),
    ("version", "2.1"),
  ])
  w.open("pbcoreInstantiation")
  match report.created {
    Some(s) =>
      w.leaf("instantiationDate", std_iso8601(s), attrs=[
        ("dateType", "created"),
      ])
    None => ()
  }
  match report.modified {
    Some(s) =>
      w.leaf("instantiationDate", std_iso8601(s), attrs=[
        ("dateType", "modified"),
      ])
    None => ()
  }
  w.leaf_opt("instantiationMediaType", pbcore_media_type(f))
  w.leaf("instantiationFileSize", std_i64(report.file_size), attrs=[
    ("unitsOfMeasure", "bytes"),
  ])
  match report.duration.bind(std_dur_seconds).bind(std_clock) {
    Some(text) => w.leaf("instantiationDuration", text)
    None => ()
  }
  pbcore_annotations(w, std_nf_container(report))
  match report.bitrate {
    Some(b) =>
      w.leaf("instantiationDataRate", b.to_string(), attrs=[
        ("dataRateType", "bit rate"),
        ("dataRateUnits", "bps"),
      ])
    None => ()
  }
  w.leaf("instantiationTracks", std_i32(report.tracks.length()))
  // 容器 / 档位 / 流式布局 / 标签：PBCore 没有专属元素，用 instantiationAnnotation 记原值
  let annotations : Array[(String, String?)] = [
    ("container format", Some(report.container.label())),
    ("container profile", report.profile),
    (
      "streamable layout",
      match report.is_streamable {
        Some(true) => Some("true")
        Some(false) => Some("false")
        None => None
      },
    ),
  ]
  for pair in annotations {
    match pair.1 {
      Some(text) =>
        w.leaf("instantiationAnnotation", text, attrs=[
          ("annotationType", pair.0),
        ])
      None => ()
    }
  }
  for tag in report.tags {
    w.leaf("instantiationAnnotation", tag.value, attrs=[
      ("annotationType", "tag: \{tag.key}"),
    ])
  }
  // 轨道
  for track in report.tracks {
    match track {
      Video(v) => pbcore_video_track(w, v)
      Audio(a) => pbcore_audio_track(w, a)
      Subtitle(s) =>
        pbcore_text_or_data_track(
          w,
          s.id,
          "subtitle",
          s.codec,
          s.codec_id,
          s.title,
          s.language,
          s.duration,
          s.bitrate,
          None,
          s.created,
          s.modified,
        )
      Data(d) =>
        pbcore_text_or_data_track(
          w,
          d.id,
          "data",
          d.codec,
          d.codec_id,
          d.title,
          d.language,
          d.duration,
          d.bitrate,
          d.handler,
          d.created,
          d.modified,
        )
      Timecode(t) => pbcore_timecode_track(w, t)
      Chapter(c) =>
        pbcore_text_or_data_track(
          w,
          c.id,
          "chapter",
          c.codec,
          c.codec_id,
          c.title,
          c.language,
          c.duration,
          c.bitrate,
          None,
          c.created,
          c.modified,
        )
    }
  }
  // 章节（文件级列表）
  let mut n = 0
  for chapter in report.chapters {
    n += 1
    match chapter.start.seconds().bind(std_clock) {
      Some(text) =>
        w.leaf("instantiationAnnotation", text, attrs=[
          ("annotationType", "chapter \{n} start"),
        ])
      None => ()
    }
    match chapter.title {
      Some(t) =>
        w.leaf("instantiationAnnotation", t, attrs=[
          ("annotationType", "chapter \{n} title"),
        ])
      None => ()
    }
    match chapter.end.bind(fn(d) { d.seconds() }).bind(std_clock) {
      Some(text) =>
        w.leaf("instantiationAnnotation", text, attrs=[
          ("annotationType", "chapter \{n} end"),
        ])
      None => ()
    }
  }
  w.close("pbcoreInstantiation")
  w.close("pbcoreDescriptionDocument")
  w.finish()
}
