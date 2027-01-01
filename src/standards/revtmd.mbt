///|
/// reVTMD 0.1（纽约大学 reVTMD 视频技术元数据字典的 XML 绑定，命名空间 `http://nysa.nyu.edu/revtmd`）输出：
/// `revtmd` → `video` → `object`（文件级：`format` 容器名、`fileSize`、`duration`、`bitRate`、首条视频轨的 `dimensions` /
/// `codec` / `frame` / `color`）→ `audio/track`（每条音频轨）与 `otherTracks/track`（字幕 / 数据 / 时间码 / 章节轨，
/// `kind` 属性记源轨道种类）。
///
/// 元素集合按 reVTMD 公开的顶层元素（revtmd / video / object / dimensions / codec / frame / color / audio / track / duration /
/// fileSize）组织；`duration` 与 `bitRate` 文本是精确有理数秒 / bit/s；`color` 下是 ITU-T H.273 原值整数与全范围标志。
/// 读不到的字段整个元素不写。

///|
/// 轨道共有子元素。
fn revtmd_track_common(
  w : XmlWriter,
  id : Int32,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
) -> Unit {
  w.leaf("id", std_i32(id))
  w.leaf_opt("codec", codec)
  w.leaf_opt("codecId", codec_id)
  w.leaf_opt("title", title)
  w.leaf_opt("language", language)
  match duration.bind(std_dur_seconds) {
    Some(r) => w.leaf("duration", std_rat_text(r))
    None => ()
  }
  match bitrate {
    Some(b) => w.leaf("bitRate", b.to_string())
    None => ()
  }
}

///|
fn revtmd_document(report : @moodiainfo.Report) -> String {
  let f = std_facts(report)
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("revtmd", attrs=[
    ("xmlns", "http://nysa.nyu.edu/revtmd"),
    ("version", "0.1"),
  ])
  w.open("video")
  w.open("object")
  w.leaf("format", report.container.label())
  w.leaf("fileSize", std_i64(report.file_size))
  match report.duration.bind(std_dur_seconds) {
    Some(r) => w.leaf("duration", std_rat_text(r))
    None => ()
  }
  match report.bitrate {
    Some(b) => w.leaf("bitRate", b.to_string())
    None => ()
  }
  revtmd_nf(w, std_nf_container(report))
  if f.videos.length() > 0 {
    let v = f.videos[0]
    if std_has_size(v) {
      w.open("dimensions")
      w.leaf("width", std_i32(v.width))
      w.leaf("height", std_i32(v.height))
      w.close("dimensions")
    }
    w.leaf_opt("codec", v.codec)
    // 视频轨时长（源时长）
    match v.duration.bind(std_dur_seconds) {
      Some(r) => w.leaf("duration", std_rat_text(r))
      None => ()
    }
    w.open("frame")
    match v.frame_rate {
      Some(r) => w.leaf("rate", std_rat_text(r))
      None => ()
    }
    match v.sampling {
      Some(s) => w.leaf_opt("count", std_opt_i64(s.samples))
      None => ()
    }
    w.close("frame")
    match v.color {
      None => ()
      Some(c) => {
        w.open("color")
        w.leaf_opt("primaries", std_opt_i32(c.primaries))
        w.leaf_opt("transfer", std_opt_i32(c.transfer))
        w.leaf_opt("matrix", std_opt_i32(c.matrix))
        match c.full_range {
          Some(true) => w.leaf("fullRange", "true")
          Some(false) => w.leaf("fullRange", "false")
          None => ()
        }
        // 规范简称与范围（full / limited）：reVTMD 0.1 本身没有色彩元素，<color> 与 *Name 都是本库的扩展节点（README 标明）
        std_color_names_each(
          c,
          fn(name) { revtmd_name(w, "primariesName", name) },
          fn(name) { revtmd_name(w, "transferName", name) },
          fn(name) { revtmd_name(w, "matrixName", name) },
          fn(name) { w.leaf("range", name) },
        )
        w.close("color")
      }
    }
    revtmd_nf(w, std_nf_video(v))
  }
  // 音频轨
  if f.audios.length() > 0 {
    w.open("audio")
    for a in f.audios {
      w.open("track")
      revtmd_track_common(
        w,
        a.id,
        a.codec,
        a.codec_id,
        a.title,
        a.language,
        a.duration,
        a.bitrate,
      )
      w.leaf_opt("channels", std_opt_i32(a.channels))
      w.leaf_opt("sampleRate", std_opt_i32(a.sample_rate))
      w.leaf_opt("bitDepth", std_opt_i32(a.bit_depth))
      revtmd_nf(w, std_nf_audio(a))
      w.close("track")
    }
    w.close("audio")
  }
  // 其它轨
  let others = report.tracks.length() - f.videos.length() - f.audios.length()
  if others > 0 {
    w.open("otherTracks")
    for track in report.tracks {
      match track {
        Video(_) => ()
        Audio(_) => ()
        Subtitle(s) => {
          w.open("track", attrs=[("kind", "subtitle")])
          revtmd_track_common(
            w,
            s.id,
            s.codec,
            s.codec_id,
            s.title,
            s.language,
            s.duration,
            s.bitrate,
          )
          w.close("track")
        }
        Data(d) => {
          w.open("track", attrs=[("kind", "data")])
          revtmd_track_common(
            w,
            d.id,
            d.codec,
            d.codec_id,
            d.title,
            d.language,
            d.duration,
            d.bitrate,
          )
          w.leaf_opt("handler", d.handler)
          w.close("track")
        }
        Timecode(t) => {
          w.open("track", attrs=[("kind", "timecode")])
          revtmd_track_common(
            w,
            t.id,
            t.codec,
            t.codec_id,
            t.title,
            t.language,
            t.duration,
            t.bitrate,
          )
          match std_tmcd_timecode(t) {
            Some(tc) => w.leaf("timecode", tc)
            None => ()
          }
          w.leaf_opt("startFrame", std_opt_i32(t.start_frame))
          w.leaf_opt("timescale", std_opt_i64(t.timescale))
          w.leaf_opt("frameDuration", std_opt_i32(t.frame_duration))
          w.leaf_opt("frameCount", std_opt_i32(t.frame_count))
          w.leaf_opt("flags", std_opt_i32(t.flags))
          w.close("track")
        }
        Chapter(c) => {
          w.open("track", attrs=[("kind", "chapter")])
          revtmd_track_common(
            w,
            c.id,
            c.codec,
            c.codec_id,
            c.title,
            c.language,
            c.duration,
            c.bitrate,
          )
          w.close("track")
        }
      }
    }
    w.close("otherTracks")
  }
  // 章节
  let mut n = 0
  for chapter in report.chapters {
    n += 1
    w.open("chapter", attrs=[("index", n.to_string())])
    w.leaf_opt("title", chapter.title)
    match chapter.start.seconds() {
      Some(r) => w.leaf("start", std_rat_text(r))
      None => ()
    }
    match chapter.end.bind(fn(d) { d.seconds() }) {
      Some(r) => w.leaf("end", std_rat_text(r))
      None => ()
    }
    w.close("chapter")
  }
  // 标签
  for tag in report.tags {
    w.leaf("tag", tag.value, attrs=[("key", tag.key)])
  }
  w.close("object")
  w.close("video")
  w.close("revtmd")
  w.finish()
}

///|
/// schema 1.2 / 1.3 的新事实 → reVTMD 的子元素名（标签到元素名一一对应；None 不在表里就不写）
fn revtmd_nf(w : XmlWriter, f : StdNewFacts) -> Unit {
  let elem = fn(label : String) -> String {
    match label {
      "container version" => "version"
      "header size (bytes)" => "headerSize"
      "data size (bytes)" => "dataSize"
      "footer size (bytes)" => "footerSize"
      "stream size (bytes)" => "streamSize"
      "bitrate mode" => "bitrateMode"
      "default track" => "default"
      "forced" => "forced"
      "alternate group" => "alternateGroup"
      "reference frames" => "refFrames"
      "default quantizer matrix" => "matrixDefault"
      "CABAC" => "cabac"
      "AC-3 acmod" => "ac3Acmod"
      "AC-3 lfeon" => "ac3Lfeon"
      "AC-3 bsid" => "ac3Bsid"
      "MPEG audio version" => "mpegVersion"
      "MPEG audio layer" => "layer"
      "AAC profile" => "aacProfile"
      "AAC object type" => "aacObjectType"
      "SBR" => "sbr"
      "samples per frame" => "samplesPerFrame"
      "block alignment (bytes)" => "blockAlign"
      "encoder" => "encoder"
      _ => label
    }
  }
  for pair in f.ints {
    w.leaf(elem(pair.0), pair.1.to_string())
  }
  for pair in f.strs {
    w.leaf(elem(pair.0), pair.1)
  }
  for pair in f.bools {
    w.leaf(elem(pair.0), if pair.1 { "true" } else { "false" })
  }
}

///|
/// 名称子元素（有名字才写）
fn revtmd_name(w : XmlWriter, tag : String, name : String?) -> Unit {
  match name {
    Some(n) => w.leaf(tag, n)
    None => ()
  }
}
