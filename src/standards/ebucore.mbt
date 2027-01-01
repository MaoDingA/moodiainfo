///|
/// EBUCore 1.10（EBU Tech 3293，命名空间 `urn:ebu:metadata-schema:ebuCore`）输出：
/// `ebuCoreMain` → `coreMetadata` → 一条 `format`（容器 / 文件级事实）→ `duration`（`normalPlayTime` 为 `xs:duration`，
/// 同时给 `editUnitNumber` / `editUnitBase` 的有理数秒）、`fileInfo`（`fileSize` + 技术属性）、每条视频轨一个 `videoFormat`
/// （`width` / `height` / `aspectRatio` / `videoEncoding` + 技术属性）、每条音频轨一个 `audioFormat`（`audioEncoding` / `channels` /
/// `samplingRate` + 技术属性）、每条字幕 / 数据 / 时间码 / 章节轨一个 `dataFormat`（技术属性）。
///
/// EBUCore 没有专属元素的量走它自带的 `technicalAttributeString` / `technicalAttributeInteger` / `technicalAttributeRational` /
/// `technicalAttributeBoolean`（`typeLabel` 说明是什么），值一律是文件里的原值；读不到的字段不写。
/// 编目类节（`title` / `identifier` / `contributor` / `rights` 等）需人工输入，本库不产出。

///|
fn ebu_tech_string(w : XmlWriter, label~ : String, text : String?) -> Unit {
  match text {
    Some(t) =>
      w.leaf("technicalAttributeString", t, attrs=[("typeLabel", label)])
    None => ()
  }
}

///|
fn ebu_tech_integer(w : XmlWriter, label~ : String, value : String?) -> Unit {
  match value {
    Some(t) =>
      w.leaf("technicalAttributeInteger", t, attrs=[("typeLabel", label)])
    None => ()
  }
}

///|
fn ebu_tech_boolean(w : XmlWriter, label~ : String, value : Bool?) -> Unit {
  match value {
    Some(b) =>
      w.leaf("technicalAttributeBoolean", if b { "true" } else { "false" }, attrs=[
        ("typeLabel", label),
      ])
    None => ()
  }
}

///|
/// 有理数：属性 `factorNumerator` / `factorDenominator` 与文本 `num/den` 同值。
fn ebu_tech_rational(
  w : XmlWriter,
  label~ : String,
  value : @moodiainfo.Rational?,
) -> Unit {
  match value {
    None => ()
    Some(r) =>
      w.leaf("technicalAttributeRational", std_rat_text(r), attrs=[
        ("typeLabel", label),
        ("factorNumerator", r.num.to_string()),
        ("factorDenominator", r.den.to_string()),
      ])
  }
}

///|
/// schema 1.2 / 1.3 的新事实：整数 / 字串 / 布尔各走对应的 technicalAttribute，None 不在表里
fn ebu_tech_facts(w : XmlWriter, f : StdNewFacts) -> Unit {
  for pair in f.ints {
    ebu_tech_integer(w, label=pair.0, Some(pair.1.to_string()))
  }
  for pair in f.strs {
    ebu_tech_string(w, label=pair.0, Some(pair.1))
  }
  for pair in f.bools {
    ebu_tech_boolean(w, label=pair.0, Some(pair.1))
  }
}

///|
/// 各轨道共有：轨道号、编码、编码 id、标题、语言、时长、码率、创建 / 修改时间。
fn ebu_track_common(
  w : XmlWriter,
  id : Int32,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
  created : Int64?,
  modified : Int64?,
) -> Unit {
  ebu_tech_integer(w, label="track id", Some(std_i32(id)))
  ebu_tech_string(w, label="codec id", codec_id)
  ebu_tech_string(w, label="title", title)
  ebu_tech_string(w, label="language", language)
  ebu_tech_rational(
    w,
    label="duration (seconds)",
    duration.bind(std_dur_seconds),
  )
  ebu_tech_integer(w, label="bit rate (bit/s)", std_opt_i64(bitrate))
  ebu_tech_string(
    w,
    label="track creation time (UTC)",
    created.map(std_iso8601),
  )
  ebu_tech_string(
    w,
    label="track modification time (UTC)",
    modified.map(std_iso8601),
  )
}

///|
fn ebu_video_format(w : XmlWriter, v : @moodiainfo.VideoTrack) -> Unit {
  w.open("videoFormat")
  match v.codec {
    Some(c) => w.leaf("videoEncoding", c)
    None => ()
  }
  if std_has_size(v) {
    w.leaf("width", std_i32(v.width))
    w.leaf("height", std_i32(v.height))
  }
  match std_aspect_ratio(v.width, v.height) {
    Some(ar) => w.leaf("aspectRatio", ar)
    None => ()
  }
  ebu_track_common(
    w,
    v.id,
    v.codec_id,
    v.title,
    v.language,
    v.duration,
    v.bitrate,
    v.created,
    v.modified,
  )
  ebu_tech_rational(w, label="frame rate (frames per second)", v.frame_rate)
  ebu_tech_integer(w, label="bit depth", std_opt_i32(v.bit_depth))
  ebu_tech_string(
    w,
    label="chroma subsampling",
    v.chroma_subsampling.map(fn(c) { c.label() }),
  )
  ebu_tech_string(w, label="profile", v.profile)
  ebu_tech_string(w, label="level", v.level)
  ebu_tech_string(w, label="tier", v.tier)
  ebu_tech_boolean(w, label="interlaced", v.interlaced)
  ebu_tech_integer(
    w,
    label="rotation degrees clockwise",
    std_opt_i32(v.rotation),
  )
  match v.color {
    None => ()
    Some(c) => {
      ebu_tech_integer(
        w,
        label="color primaries (ITU-T H.273)",
        std_opt_i32(c.primaries),
      )
      ebu_tech_integer(
        w,
        label="color transfer (ITU-T H.273)",
        std_opt_i32(c.transfer),
      )
      ebu_tech_integer(
        w,
        label="color matrix (ITU-T H.273)",
        std_opt_i32(c.matrix),
      )
      ebu_tech_boolean(w, label="color full range", c.full_range)
      // 规范简称：EBUCore 1.10 的 videoFormat 有 colorimetry 元素，但其取值是受控词表而非 H.273 名，
      // 把握不足，名称仍走 technicalAttributeString（README 标明）
      std_color_names_each(
        c,
        fn(name) { ebu_tech_string(w, label="color primaries", name) },
        fn(name) { ebu_tech_string(w, label="color transfer", name) },
        fn(name) { ebu_tech_string(w, label="color matrix", name) },
        fn(name) { ebu_tech_string(w, label="color range", Some(name)) },
      )
    }
  }
  match v.sampling {
    None => ()
    Some(s) => {
      ebu_tech_integer(w, label="decoded sample count", std_opt_i64(s.samples))
      ebu_tech_boolean(w, label="constant decode interval", s.constant_interval)
    }
  }
  match v.static_hdr {
    None => ()
    Some(h) => {
      ebu_tech_integer(w, label="MaxCLL", std_opt_i64(h.max_cll))
      ebu_tech_integer(w, label="MaxFALL", std_opt_i64(h.max_fall))
    }
  }
  ebu_tech_facts(w, std_nf_video(v))
  w.close("videoFormat")
}

///|
fn ebu_audio_format(w : XmlWriter, a : @moodiainfo.AudioTrack) -> Unit {
  w.open("audioFormat")
  match a.codec {
    Some(c) => w.leaf("audioEncoding", c)
    None => ()
  }
  w.leaf_opt("channels", std_opt_i32(a.channels))
  w.leaf_opt("samplingRate", std_opt_i32(a.sample_rate))
  ebu_track_common(
    w,
    a.id,
    a.codec_id,
    a.title,
    a.language,
    a.duration,
    a.bitrate,
    a.created,
    a.modified,
  )
  ebu_tech_integer(w, label="bit depth", std_opt_i32(a.bit_depth))
  ebu_tech_integer(
    w,
    label="source sample count per channel",
    std_opt_i64(a.samples),
  )
  ebu_tech_facts(w, std_nf_audio(a))
  w.close("audioFormat")
}

///|
/// 字幕 / 数据 / 时间码 / 章节轨 → `dataFormat`（`formatName` 记源轨道种类）。
fn ebu_data_format(
  w : XmlWriter,
  kind : String,
  body : (XmlWriter) -> Unit,
) -> Unit {
  w.open("dataFormat", attrs=[("formatName", kind)])
  body(w)
  w.close("dataFormat")
}

///|
fn ebucore_document(report : @moodiainfo.Report) -> String {
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("ebuCoreMain", attrs=[
    ("xmlns", "urn:ebu:metadata-schema:ebuCore"),
    ("schema", "EBUCore 1.10 (EBU Tech 3293)"),
    ("version", "1.10"),
    ("xml:lang", "en"),
  ])
  w.open("coreMetadata")
  w.open("format", attrs=[
    ("formatName", report.container.label()),
    ("formatType", "container"),
  ])
  // duration：xs:duration 与有理数秒两种写法同时给
  match report.duration.bind(std_dur_seconds) {
    None => ()
    Some(seconds) => {
      let normal = std_xs_duration(seconds)
      let attrs : Array[(String, String)] = [
        ("normalPlayTime", normal.unwrap_or("")),
        ("editUnitNumber", seconds.num.to_string()),
        ("editUnitBase", seconds.den.to_string()),
      ]
      let filtered : Array[(String, String)] = []
      for pair in attrs {
        if !(pair.1 is "") {
          filtered.push(pair)
        }
      }
      w.empty("duration", attrs=filtered)
    }
  }
  // fileInfo
  w.open("fileInfo", attrs=[("tracks", std_i32(report.tracks.length()))])
  w.leaf("fileSize", std_i64(report.file_size))
  ebu_tech_integer(
    w,
    label="overall bit rate (bit/s)",
    std_opt_i64(report.bitrate),
  )
  ebu_tech_string(w, label="container profile", report.profile)
  ebu_tech_boolean(w, label="streamable layout", report.is_streamable)
  ebu_tech_facts(w, std_nf_container(report))
  ebu_tech_string(
    w,
    label="file creation time (UTC)",
    report.created.map(std_iso8601),
  )
  ebu_tech_string(
    w,
    label="file modification time (UTC)",
    report.modified.map(std_iso8601),
  )
  for tag in report.tags {
    ebu_tech_string(w, label="tag: \{tag.key}", Some(tag.value))
  }
  let mut n = 0
  for chapter in report.chapters {
    n += 1
    ebu_tech_string(w, label="chapter \{n} title", chapter.title)
    ebu_tech_rational(
      w,
      label="chapter \{n} start (seconds)",
      chapter.start.seconds(),
    )
    ebu_tech_rational(
      w,
      label="chapter \{n} end (seconds)",
      chapter.end.bind(fn(d) { d.seconds() }),
    )
  }
  w.close("fileInfo")
  // 轨道
  for track in report.tracks {
    match track {
      Video(v) => ebu_video_format(w, v)
      Audio(a) => ebu_audio_format(w, a)
      Subtitle(s) =>
        ebu_data_format(w, "subtitle", fn(w) {
          ebu_track_common(
            w,
            s.id,
            s.codec_id,
            s.title,
            s.language,
            s.duration,
            s.bitrate,
            s.created,
            s.modified,
          )
        })
      Data(d) =>
        ebu_data_format(w, "data", fn(w) {
          ebu_track_common(
            w,
            d.id,
            d.codec_id,
            d.title,
            d.language,
            d.duration,
            d.bitrate,
            d.created,
            d.modified,
          )
          ebu_tech_string(w, label="handler", d.handler)
        })
      Timecode(t) =>
        ebu_data_format(w, "timecode", fn(w) {
          ebu_track_common(
            w,
            t.id,
            t.codec_id,
            t.title,
            t.language,
            t.duration,
            t.bitrate,
            t.created,
            t.modified,
          )
          ebu_tech_string(w, label="timecode", std_tmcd_timecode(t))
          ebu_tech_integer(
            w,
            label="timecode start frame",
            std_opt_i32(t.start_frame),
          )
          ebu_tech_integer(
            w,
            label="timecode timescale",
            std_opt_i64(t.timescale),
          )
          ebu_tech_integer(
            w,
            label="timecode frame duration",
            std_opt_i32(t.frame_duration),
          )
          ebu_tech_integer(
            w,
            label="timecode frame count",
            std_opt_i32(t.frame_count),
          )
          ebu_tech_integer(w, label="timecode flags", std_opt_i32(t.flags))
          match t.mxf {
            None => ()
            Some(m) => {
              ebu_tech_string(
                w,
                label="mxf timecode package role",
                Some(m.package_role),
              )
              ebu_tech_string(
                w,
                label="mxf timecode package instance uid",
                Some(m.package_instance_uid),
              )
              ebu_tech_rational(
                w,
                label="mxf timecode edit rate",
                Some(m.edit_rate),
              )
              ebu_tech_integer(
                w,
                label="mxf timecode origin",
                std_opt_i64(m.origin),
              )
              let mut k = 0
              for seg in m.segments {
                k += 1
                ebu_tech_integer(
                  w,
                  label="mxf timecode segment \{k} start frame",
                  Some(std_i64(seg.start_frame)),
                )
                ebu_tech_integer(
                  w,
                  label="mxf timecode segment \{k} rounded base",
                  Some(std_i32(seg.base)),
                )
                ebu_tech_boolean(
                  w,
                  label="mxf timecode segment \{k} drop frame",
                  Some(seg.drop_frame),
                )
                ebu_tech_integer(
                  w,
                  label="mxf timecode segment \{k} duration",
                  Some(std_i64(seg.duration_units)),
                )
              }
            }
          }
        })
      Chapter(c) =>
        ebu_data_format(w, "chapter", fn(w) {
          ebu_track_common(
            w,
            c.id,
            c.codec_id,
            c.title,
            c.language,
            c.duration,
            c.bitrate,
            c.created,
            c.modified,
          )
        })
    }
  }
  w.close("format")
  w.close("coreMetadata")
  w.close("ebuCoreMain")
  w.finish()
}
