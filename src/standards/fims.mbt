///|
/// FIMS 1.3（`http://base.fims.tv` 前缀 `bms`，`http://description.fims.tv` 前缀 `desc`）输出：
/// `bms:bmContent` → `bms:bmContentFormats` → 一个 `desc:bmContentFormat`（容器 `desc:containerFormat`、文件 `desc:fileFormat`、
/// 每条视频轨一个 `desc:videoFormat`、每条音频轨一个 `desc:audioFormat`、字幕 / 数据 / 时间码 / 章节轨各一个 `desc:dataFormat`，
/// 以及 `bms:duration` / `bms:totalBitRate`）。`fileFormat` 用 `videoFormatRef` / `audioFormatRef` / `dataFormatRef` /
/// `containerFormatRef` 引用各格式块的 `formatId`。
///
/// FIMS 没有专属元素的量走自带的 `bms:bmTechnicalAttributeString` / `Integer` / `Rational` / `Boolean`（`typeLabel` 说明是什么），
/// 值是文件里的原值；读不到不写。`bmEssenceLocators` 需要 essences 的定位信息（路径 / URL），`Report` 没有这种事实，不产出。
/// 编目 / 权限 / 调度类节需人工输入，本库不产出。

///|
fn fims_tech_string(w : XmlWriter, label~ : String, text : String?) -> Unit {
  match text {
    Some(t) =>
      w.leaf("bms:bmTechnicalAttributeString", t, attrs=[("typeLabel", label)])
    None => ()
  }
}

///|
fn fims_tech_integer(w : XmlWriter, label~ : String, value : String?) -> Unit {
  match value {
    Some(t) =>
      w.leaf("bms:bmTechnicalAttributeInteger", t, attrs=[("typeLabel", label)])
    None => ()
  }
}

///|
fn fims_tech_boolean(w : XmlWriter, label~ : String, value : Bool?) -> Unit {
  match value {
    Some(b) =>
      w.leaf(
        "bms:bmTechnicalAttributeBoolean",
        if b {
          "true"
        } else {
          "false"
        },
        attrs=[("typeLabel", label)],
      )
    None => ()
  }
}

///|
fn fims_tech_rational(
  w : XmlWriter,
  label~ : String,
  value : @moodiainfo.Rational?,
) -> Unit {
  match value {
    None => ()
    Some(r) =>
      w.leaf("bms:bmTechnicalAttributeRational", std_rat_text(r), attrs=[
        ("typeLabel", label),
      ])
  }
}

///|
/// schema 1.2 / 1.3 的新事实：整数 / 字串 / 布尔各走对应的 bmTechnicalAttribute，None 不在表里
fn fims_tech_facts(w : XmlWriter, f : StdNewFacts) -> Unit {
  for pair in f.ints {
    fims_tech_integer(w, label=pair.0, Some(pair.1.to_string()))
  }
  for pair in f.strs {
    fims_tech_string(w, label=pair.0, Some(pair.1))
  }
  for pair in f.bools {
    fims_tech_boolean(w, label=pair.0, Some(pair.1))
  }
}

///|
fn fims_track_common(
  w : XmlWriter,
  id : Int32,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
  created : Int64?,
  modified : Int64?,
) -> Unit {
  fims_tech_integer(w, label="track id", Some(std_i32(id)))
  fims_tech_string(w, label="codec", codec)
  fims_tech_string(w, label="codec id", codec_id)
  fims_tech_string(w, label="title", title)
  fims_tech_string(w, label="language", language)
  fims_tech_rational(
    w,
    label="duration (seconds)",
    duration.bind(std_dur_seconds),
  )
  fims_tech_integer(w, label="bit rate (bit/s)", std_opt_i64(bitrate))
  fims_tech_string(
    w,
    label="track creation time (UTC)",
    created.map(std_iso8601),
  )
  fims_tech_string(
    w,
    label="track modification time (UTC)",
    modified.map(std_iso8601),
  )
}

///|
fn fims_document(report : @moodiainfo.Report) -> String {
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("bms:bmContent", attrs=[
    ("xmlns:bms", "http://base.fims.tv"),
    ("xmlns:desc", "http://description.fims.tv"),
    ("xmlns:xsi", "http://www.w3.org/2001/XMLSchema-instance"),
  ])
  w.open("bms:bmContentFormats")
  w.open("desc:bmContentFormat")
  // 容器格式
  w.open("desc:containerFormat", attrs=[("formatId", "container-1")])
  w.leaf("desc:formatName", report.container.label())
  fims_tech_string(w, label="container profile", report.profile)
  fims_tech_boolean(w, label="streamable layout", report.is_streamable)
  fims_tech_facts(w, std_nf_container(report))
  w.close("desc:containerFormat")
  // 视频格式块
  let video_refs : Array[String] = []
  let mut n = 0
  for v in std_facts(report).videos {
    n += 1
    let ref_id = "video-\{n}"
    video_refs.push(ref_id)
    w.open("desc:videoFormat", attrs=[("formatId", ref_id)])
    if std_has_size(v) {
      w.leaf("desc:width", std_i32(v.width))
      w.leaf("desc:height", std_i32(v.height))
    }
    match std_aspect_ratio(v.width, v.height) {
      Some(ar) => w.leaf("desc:aspectRatio", ar)
      None => ()
    }
    fims_track_common(
      w,
      v.id,
      v.codec,
      v.codec_id,
      v.title,
      v.language,
      v.duration,
      v.bitrate,
      v.created,
      v.modified,
    )
    fims_tech_rational(w, label="frame rate (frames per second)", v.frame_rate)
    fims_tech_integer(w, label="bit depth", std_opt_i32(v.bit_depth))
    fims_tech_string(
      w,
      label="chroma subsampling",
      v.chroma_subsampling.map(fn(c) { c.label() }),
    )
    fims_tech_string(w, label="profile", v.profile)
    fims_tech_string(w, label="level", v.level)
    fims_tech_string(w, label="tier", v.tier)
    fims_tech_boolean(w, label="interlaced", v.interlaced)
    fims_tech_integer(
      w,
      label="rotation degrees clockwise",
      std_opt_i32(v.rotation),
    )
    match v.color {
      None => ()
      Some(c) => {
        fims_tech_integer(
          w,
          label="color primaries (ITU-T H.273)",
          std_opt_i32(c.primaries),
        )
        fims_tech_integer(
          w,
          label="color transfer (ITU-T H.273)",
          std_opt_i32(c.transfer),
        )
        fims_tech_integer(
          w,
          label="color matrix (ITU-T H.273)",
          std_opt_i32(c.matrix),
        )
        fims_tech_boolean(w, label="color full range", c.full_range)
        // 规范简称：FIMS 1.3 的 videoFormat 没有把握得准的原色 / 传递 / 矩阵元素，名称仍走 bmTechnicalAttributeString
        std_color_names_each(
          c,
          fn(name) { fims_tech_string(w, label="color primaries", name) },
          fn(name) { fims_tech_string(w, label="color transfer", name) },
          fn(name) { fims_tech_string(w, label="color matrix", name) },
          fn(name) { fims_tech_string(w, label="color range", Some(name)) },
        )
      }
    }
    match v.sampling {
      None => ()
      Some(s) => {
        fims_tech_integer(
          w,
          label="decoded sample count",
          std_opt_i64(s.samples),
        )
        fims_tech_boolean(
          w,
          label="constant decode interval",
          s.constant_interval,
        )
      }
    }
    match v.static_hdr {
      None => ()
      Some(h) => {
        fims_tech_integer(w, label="MaxCLL", std_opt_i64(h.max_cll))
        fims_tech_integer(w, label="MaxFALL", std_opt_i64(h.max_fall))
      }
    }
    fims_tech_facts(w, std_nf_video(v))
    w.close("desc:videoFormat")
  }
  // 音频格式块
  let audio_refs : Array[String] = []
  n = 0
  for a in std_facts(report).audios {
    n += 1
    let ref_id = "audio-\{n}"
    audio_refs.push(ref_id)
    w.open("desc:audioFormat", attrs=[("formatId", ref_id)])
    w.leaf_opt("desc:audioChannelCount", std_opt_i32(a.channels))
    w.leaf_opt("desc:audioSampleRate", std_opt_i32(a.sample_rate))
    fims_track_common(
      w,
      a.id,
      a.codec,
      a.codec_id,
      a.title,
      a.language,
      a.duration,
      a.bitrate,
      a.created,
      a.modified,
    )
    fims_tech_integer(w, label="bit depth", std_opt_i32(a.bit_depth))
    fims_tech_integer(
      w,
      label="source sample count per channel",
      std_opt_i64(a.samples),
    )
    fims_tech_facts(w, std_nf_audio(a))
    w.close("desc:audioFormat")
  }
  // 数据 / 字幕 / 时间码 / 章节格式块
  let data_refs : Array[String] = []
  n = 0
  for track in report.tracks {
    let kind = track.kind()
    if kind is ("video" | "audio") {
      continue
    }
    n += 1
    let ref_id = "data-\{n}"
    data_refs.push(ref_id)
    w.open("desc:dataFormat", attrs=[("formatId", ref_id)])
    w.leaf("desc:dataFormatName", kind)
    match track {
      Subtitle(s) =>
        fims_track_common(
          w,
          s.id,
          s.codec,
          s.codec_id,
          s.title,
          s.language,
          s.duration,
          s.bitrate,
          s.created,
          s.modified,
        )
      Data(d) => {
        fims_track_common(
          w,
          d.id,
          d.codec,
          d.codec_id,
          d.title,
          d.language,
          d.duration,
          d.bitrate,
          d.created,
          d.modified,
        )
        fims_tech_string(w, label="handler", d.handler)
      }
      Timecode(t) => {
        fims_track_common(
          w,
          t.id,
          t.codec,
          t.codec_id,
          t.title,
          t.language,
          t.duration,
          t.bitrate,
          t.created,
          t.modified,
        )
        fims_tech_string(w, label="timecode", std_tmcd_timecode(t))
        fims_tech_integer(
          w,
          label="timecode start frame",
          std_opt_i32(t.start_frame),
        )
        fims_tech_integer(
          w,
          label="timecode timescale",
          std_opt_i64(t.timescale),
        )
        fims_tech_integer(
          w,
          label="timecode frame duration",
          std_opt_i32(t.frame_duration),
        )
        fims_tech_integer(
          w,
          label="timecode frame count",
          std_opt_i32(t.frame_count),
        )
        fims_tech_integer(w, label="timecode flags", std_opt_i32(t.flags))
        match t.mxf {
          None => ()
          Some(m) => {
            fims_tech_string(
              w,
              label="mxf timecode package role",
              Some(m.package_role),
            )
            fims_tech_string(
              w,
              label="mxf timecode package instance uid",
              Some(m.package_instance_uid),
            )
            fims_tech_rational(
              w,
              label="mxf timecode edit rate",
              Some(m.edit_rate),
            )
            fims_tech_integer(
              w,
              label="mxf timecode origin",
              std_opt_i64(m.origin),
            )
            let mut k = 0
            for seg in m.segments {
              k += 1
              fims_tech_integer(
                w,
                label="mxf timecode segment \{k} start frame",
                Some(std_i64(seg.start_frame)),
              )
              fims_tech_integer(
                w,
                label="mxf timecode segment \{k} rounded base",
                Some(std_i32(seg.base)),
              )
              fims_tech_boolean(
                w,
                label="mxf timecode segment \{k} drop frame",
                Some(seg.drop_frame),
              )
              fims_tech_integer(
                w,
                label="mxf timecode segment \{k} duration",
                Some(std_i64(seg.duration_units)),
              )
            }
          }
        }
      }
      Chapter(c) =>
        fims_track_common(
          w,
          c.id,
          c.codec,
          c.codec_id,
          c.title,
          c.language,
          c.duration,
          c.bitrate,
          c.created,
          c.modified,
        )
      _ => ()
    }
    w.close("desc:dataFormat")
  }
  // 文件格式块：引用各格式块 id
  let file_attrs : Array[(String, String)] = [
    ("containerFormatRef", "container-1"),
    ("videoFormatRef", video_refs.join(" ")),
    ("audioFormatRef", audio_refs.join(" ")),
    ("dataFormatRef", data_refs.join(" ")),
  ]
  let kept : Array[(String, String)] = []
  for pair in file_attrs {
    if !(pair.1 is "") {
      kept.push(pair)
    }
  }
  w.open("desc:fileFormat", attrs=kept)
  w.leaf("desc:fileSize", std_i64(report.file_size))
  fims_tech_integer(
    w,
    label="overall bit rate (bit/s)",
    std_opt_i64(report.bitrate),
  )
  fims_tech_string(
    w,
    label="file creation time (UTC)",
    report.created.map(std_iso8601),
  )
  fims_tech_string(
    w,
    label="file modification time (UTC)",
    report.modified.map(std_iso8601),
  )
  for tag in report.tags {
    fims_tech_string(w, label="tag: \{tag.key}", Some(tag.value))
  }
  w.close("desc:fileFormat")
  // 时长 / 总码率
  match report.duration.bind(std_dur_seconds).bind(std_xs_duration) {
    Some(text) => w.leaf("bms:duration", text)
    None => ()
  }
  match report.bitrate {
    Some(b) => w.leaf("bms:totalBitRate", b.to_string())
    None => ()
  }
  // 章节注记
  let mut k = 0
  for chapter in report.chapters {
    k += 1
    fims_tech_string(w, label="chapter \{k} title", chapter.title)
    fims_tech_rational(
      w,
      label="chapter \{k} start (seconds)",
      chapter.start.seconds(),
    )
    fims_tech_rational(
      w,
      label="chapter \{k} end (seconds)",
      chapter.end.bind(fn(d) { d.seconds() }),
    )
  }
  w.close("desc:bmContentFormat")
  w.close("bms:bmContentFormats")
  w.close("bms:bmContent")
  w.finish()
}
