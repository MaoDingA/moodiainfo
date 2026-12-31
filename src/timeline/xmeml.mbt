///|
/// `<rate><timebase>24</timebase><ntsc>TRUE|FALSE</ntsc></rate>` → 帧率：
/// `ntsc=TRUE` 时 24 → `24000/1001`、30 → `30000/1001`、60 → `60000/1001`（其它时基按时基整数记）；`FALSE` → `timebase/1`。
fn xmeml_rate(rate : XmlElement) -> @moodiainfo.Rational? {
  let timebase = match rate.child_text("timebase") {
    Some(t) =>
      match tl_parse_int64(t) {
        Some(v) => v
        None => return None
      }
    None => return None
  }
  if timebase <= 0 {
    return None
  }
  let ntsc = rate.child_text("ntsc").unwrap_or("").to_lower()
  if ntsc is ("true" | "1" | "yes") {
    match timebase {
      24L => @moodiainfo.Rational::make(num=24000, den=1001)
      30L => @moodiainfo.Rational::make(num=30000, den=1001)
      60L => @moodiainfo.Rational::make(num=60000, den=1001)
      _ => @moodiainfo.Rational::make(num=timebase, den=1L)
    }
  } else {
    @moodiainfo.Rational::make(num=timebase, den=1L)
  }
}

///|
/// 一个 `<clipitem>` → 片段（`track_index` 由调用方按轨道填）。帧数按给定帧率换成有理数秒。
fn xmeml_clipitem(
  item : XmlElement,
  media_type : String,
  seq_fps : @moodiainfo.Rational?,
) -> TimelineClip {
  let zero = @moodiainfo.Rational::of_int(0L)
  let clip_fps = match item.child("rate") {
    Some(r) => xmeml_rate(r)
    None => seq_fps
  }
  let start = item.child_text("start").bind(tl_parse_int64)
  let end = item.child_text("end").bind(tl_parse_int64)
  let record_start = match (start, seq_fps) {
    (Some(fr), Some(f)) => tl_frames_to_seconds(fr, f).unwrap_or(zero)
    _ => zero
  }
  let duration = match (start, end, seq_fps) {
    (Some(a), Some(b), Some(f)) =>
      tl_frames_to_seconds(b - a, f).unwrap_or(zero)
    _ => zero
  }
  let source_start = match
    (item.child_text("in").bind(tl_parse_int64), clip_fps) {
    (Some(fr), Some(f)) => tl_frames_to_seconds(fr, f)
    _ => None
  }
  let enabled = match item.child_text("enabled") {
    Some(t) => tl_parse_bool(t).unwrap_or(true)
    None => true
  }
  let media_ref = match item.child("file") {
    None => item.child_text("name")
    Some(file) =>
      match file.child_text("pathurl") {
        Some(url) => Some(url)
        None =>
          match file.child_text("name") {
            Some(n) => Some(n)
            None => item.child_text("name")
          }
      }
  }
  {
    name: item.child_text("name").unwrap_or(""),
    track_kind: media_type,
    track_index: 0,
    record_start,
    duration,
    source_start,
    media_ref,
    enabled,
  }
}

///|
/// 解析 Premiere / DaVinci Resolve 导出的 FCP7 XML（`<xmeml version="4|5">`）。
///
/// 读 `<sequence>` 的 `<name>`、`<duration>`（帧）、`<rate>`、`<timecode>`（`<frame>` 优先，否则 `<string>`；`<displayformat>`），
/// `<media><video><format><samplecharacteristics>` 的 `<width>` / `<height>`；`<video>` / `<audio>` 下每个 `<track>` 的
/// `<clipitem>`（`name` / `start` / `end` / `in` / `out` / `enabled` / `<file><pathurl>`），轨道序号同类从 1 起、
/// 没有片段的轨道不计数；`<marker>` 取 `<in>` 帧、`<comment>`（空则 `<name>`）。
/// `start` / `end` / 标记按序列帧率换成有理数秒；`in` / `out` 优先按片段自身 `<rate>`，没有才用序列帧率。
/// `<transitionitem>` 等非片段项跳过。没有 `<sequence>` 或 XML 结构坏掉 → `Err`。
pub fn parse_xmeml(xml_text : String) -> Result[TimelineReport, String] {
  let root = match tl_xml_parse(xml_text) {
    Some(r) => r
    None => return Err("xmeml：XML 结构无法解析")
  }
  if !(root.name is "xmeml") {
    return Err("xmeml：根元素不是 <xmeml>，而是 <\{root.name}>")
  }
  let sequence = match root.find("sequence") {
    Some(s) => s
    None => return Err("xmeml：没有 <sequence>")
  }
  let fps = match sequence.child("rate") {
    Some(r) => xmeml_rate(r)
    None => None
  }
  let duration = match
    (sequence.child_text("duration").bind(tl_parse_int64), fps) {
    (Some(frames), Some(f)) => tl_frames_to_seconds(frames, f)
    _ => None
  }
  let timecode = xmeml_timecode(sequence, fps)
  let mut width : Int32? = None
  let mut height : Int32? = None
  let clips : Array[TimelineClip] = []
  let mut video_tracks = 0
  let mut audio_tracks = 0
  match sequence.child("media") {
    None => ()
    Some(media) =>
      for section in media.children {
        if !(section.name is ("video" | "audio")) {
          continue
        }
        let is_video = section.name is "video"
        if is_video {
          match
            section
            .child("format")
            .bind(fn(f) { f.find("samplecharacteristics") }) {
            None => ()
            Some(sc) => {
              width = sc.child_text("width").bind(tl_parse_int32)
              height = sc.child_text("height").bind(tl_parse_int32)
            }
          }
        }
        for track in section.children_named("track") {
          let items = track.children_named("clipitem")
          if items.is_empty() {
            continue
          }
          let idx = if is_video {
            video_tracks += 1
            video_tracks
          } else {
            audio_tracks += 1
            audio_tracks
          }
          for item in items {
            let clip = xmeml_clipitem(item, section.name, fps)
            clips.push({ ..clip, track_index: idx, })
          }
        }
      }
  }
  let markers : Array[TimelineMarker] = []
  for marker in sequence.children_named("marker") {
    let name = match marker.child_text("comment") {
      Some(c) =>
        if c is "" {
          marker.child_text("name").unwrap_or("")
        } else {
          c
        }
      None => marker.child_text("name").unwrap_or("")
    }
    match (marker.child_text("in").bind(tl_parse_int64), fps) {
      (Some(frames), Some(f)) =>
        match tl_frames_to_seconds(frames, f) {
          Some(s) => markers.push({ name, start: s, note: None, })
          None => ()
        }
      _ => ()
    }
  }
  Ok({
    format: "xmeml",
    format_version: root.attr("version"),
    timeline_name: sequence.child_text("name"),
    frame_rate: fps,
    width,
    height,
    timecode_start: timecode.0,
    drop_frame: timecode.1,
    duration,
    video_track_count: video_tracks,
    audio_track_count: audio_tracks,
    clips,
    markers,
  })
}

///|
/// `<timecode>`：`<frame>` 优先按帧率换算；否则 `<string>` 按时间码解析（`;` 分隔即丢帧）；`<displayformat>` 给丢帧标志。
fn xmeml_timecode(
  sequence : XmlElement,
  fps : @moodiainfo.Rational?,
) -> (@moodiainfo.Rational?, Bool?) {
  let tc = match sequence.child("timecode") {
    Some(t) => t
    None => return (None, None)
  }
  let tc_fps = match tc.child("rate") {
    Some(r) => xmeml_rate(r)
    None => fps
  }
  let mut drop : Bool? = None
  match tc.child("displayformat") {
    Some(df) =>
      if df.text.to_lower() is "df" {
        drop = Some(true)
      } else if df.text.to_lower() is "ndf" {
        drop = Some(false)
      }
    None => ()
  }
  let start = match tc.child_text("frame").bind(tl_parse_int64) {
    Some(frames) =>
      match tc_fps {
        Some(f) => tl_frames_to_seconds(frames, f)
        None => None
      }
    None =>
      match tc.child_text("string") {
        None => None
        Some(text) =>
          match tc_fps {
            None => None
            Some(f) =>
              match tl_timecode_to_seconds(text, f) {
                None => None
                Some(pair) => {
                  if drop is None {
                    drop = Some(pair.1)
                  }
                  Some(pair.0)
                }
              }
          }
      }
  }
  (start, drop)
}
