///|
/// FCPXML 的中间结果：片段先带着原始 lane 收集，最后再折算同类轨道序号。
priv struct FcpClipDraft {
  name : String
  track_kind : String
  lane : Int32
  record_start : @moodiainfo.Rational
  duration : @moodiainfo.Rational
  source_start : @moodiainfo.Rational?
  media_ref : String?
  enabled : Bool
}

///|
priv struct FcpContext {
  /// 资源 id → `<media-rep src>`（没有 src 的资源不在表里）
  media_src : Map[String, String]
  markers : Array[TimelineMarker]
  clips : Array[FcpClipDraft]
}

///|
/// 解析 Apple Final Cut Pro / DaVinci Resolve 导出的 FCPXML（`1.8`–`1.11`）。
///
/// 读 `<resources>` 里的 `<format frameDuration width height>` 与 `<asset>`（含 `<media-rep src>`）；
/// `<sequence format duration tcStart tcFormat>`；每个 `<spine lane>` 内的 `<asset-clip>` / `<clip>` / `<video>` /
/// `<title>` / `<audio>`（`offset` = 时间线起点、`start` = 源入点、`duration`、`ref`、`enabled`），嵌套 spine 也走；
/// `<gap>` 不列片段；`<marker>` / `<chapter-marker>` 在序列下按 `start` 取时间线位置、在片段内按
/// `片段 offset + (start - 片段 start)` 折算。时间一律按 `"1001/24000s"` / `"10s"` 有理数秒解析。
/// 根元素不是 `<fcpxml>`、没有 `<sequence>`、XML 结构坏掉 → `Err`。
pub fn parse_fcpxml(xml_text : String) -> Result[TimelineReport, String] {
  let root = match tl_xml_parse(xml_text) {
    Some(r) => r
    None => return Err("FCPXML：XML 结构无法解析")
  }
  if !(root.name is "fcpxml") {
    return Err("FCPXML：根元素不是 <fcpxml>，而是 <\{root.name}>")
  }
  let sequence = match root.find("sequence") {
    Some(s) => s
    None => return Err("FCPXML：没有 <sequence>")
  }
  let ctx : FcpContext = { media_src: Map([]), markers: [], clips: [], }
  // 资源：format / asset → media-rep src
  let mut frame_rate : @moodiainfo.Rational? = None
  let mut width : Int32? = None
  let mut height : Int32? = None
  let mut first_format : XmlElement? = None
  match root.find("resources") {
    None => ()
    Some(resources) =>
      for res in resources.children {
        if res.name is "format" {
          if first_format is None {
            first_format = Some(res)
          }
          if sequence.attr("format") is Some(id) &&
            res.attr("id") is Some(rid) &&
            id == rid {
            frame_rate = fcp_format_frame_rate(res)
            width = fcp_parse_width(res)
            height = fcp_parse_height(res)
          }
        } else if res.name is "asset" ||
          res.name is "effect" ||
          res.name is "title" {
          match res.attr("id") {
            Some(id) =>
              match res.find("media-rep") {
                Some(rep) =>
                  match rep.attr("src") {
                    Some(src) => ctx.media_src[id] = src
                    None => ()
                  }
                None => ()
              }
            None => ()
          }
        }
      }
  }
  if frame_rate is None && first_format is Some(fmt) {
    frame_rate = fcp_format_frame_rate(fmt)
    width = fcp_parse_width(fmt)
    height = fcp_parse_height(fmt)
  }
  // 遍历序列子树（spine 可嵌套在片段里）
  fcp_walk(sequence, 0, None, None, ctx)
  // 轨道序号与计数
  let (video_count, audio_count, indexed) = tl_assign_track_indexes(ctx.clips)
  let project_name = match root.find("project") {
    Some(p) => p.attr("name")
    None => sequence.attr("name")
  }
  let tc_format = sequence.attr("tcformat").map(fn(v) { v.to_lower() })
  let drop_frame = match tc_format {
    Some("df") => Some(true)
    Some("ndf") => Some(false)
    _ => None
  }
  Ok({
    format: "fcpxml",
    format_version: root.attr("version"),
    timeline_name: project_name,
    frame_rate,
    width,
    height,
    timecode_start: fcp_tc_start(sequence, frame_rate),
    drop_frame,
    duration: match sequence.attr("duration") {
      Some(d) => tl_parse_rational_seconds(d)
      None => None
    },
    video_track_count: video_count,
    audio_track_count: audio_count,
    clips: indexed,
    markers: ctx.markers,
  })
}

///|
/// `<format frameDuration="1001/24000s">` → 帧率 = 1 / frameDuration。
fn fcp_format_frame_rate(fmt : XmlElement) -> @moodiainfo.Rational? {
  match fmt.attr("frameduration") {
    Some(text) =>
      match tl_parse_rational_seconds(text) {
        Some(r) => tl_rat_reciprocal(r)
        None => None
      }
    None => None
  }
}

///|
fn fcp_parse_width(fmt : XmlElement) -> Int32? {
  match fmt.attr("width") {
    Some(t) => tl_parse_int32(t)
    None => None
  }
}

///|
fn fcp_parse_height(fmt : XmlElement) -> Int32? {
  match fmt.attr("height") {
    Some(t) => tl_parse_int32(t)
    None => None
  }
}

///|
/// `tcStart`：有理数秒；写不成秒的就按时间码（`HH:MM:SS:FF` / `;`）用帧率换算。
fn fcp_tc_start(
  sequence : XmlElement,
  fps : @moodiainfo.Rational?,
) -> @moodiainfo.Rational? {
  let text = match sequence.attr("tcstart") {
    Some(t) => t
    None => return None
  }
  match tl_parse_rational_seconds(text) {
    Some(r) => Some(r)
    None =>
      match fps {
        Some(f) =>
          match tl_timecode_to_seconds(text, f) {
            Some(pair) => Some(pair.0)
            None => None
          }
        None => None
      }
  }
}

///|
/// 深度优先：spine 决定 lane；片段类元素出一条草稿并带着自身 offset / start 下钻；标记按宿主折算。
fn fcp_walk(
  elem : XmlElement,
  lane : Int32,
  host_offset : @moodiainfo.Rational?,
  host_start : @moodiainfo.Rational?,
  ctx : FcpContext,
) -> Unit {
  for child in elem.children {
    if child.name is "spine" {
      let spine_lane = match child.attr("lane") {
        Some(t) => tl_parse_int32(t).unwrap_or(lane)
        None => lane
      }
      fcp_walk(child, spine_lane, host_offset, host_start, ctx)
    } else if child.name
      is ("asset-clip" | "clip" | "video" | "title" | "audio") {
      let kind = if child.name is "audio" {
        "audio"
      } else if child.name is "title" {
        "title"
      } else {
        "video"
      }
      let offset = match child.attr("offset") {
        Some(t) =>
          tl_parse_rational_seconds(t).unwrap_or(
            @moodiainfo.Rational::of_int(0L),
          )
        None => @moodiainfo.Rational::of_int(0L)
      }
      let start = match child.attr("start") {
        Some(t) => tl_parse_rational_seconds(t)
        None => None
      }
      let duration = match child.attr("duration") {
        Some(t) => tl_parse_rational_seconds(t)
        None => None
      }
      let clip_lane = match child.attr("lane") {
        Some(t) => tl_parse_int32(t).unwrap_or(lane)
        None => lane
      }
      let media_ref = match child.attr("ref") {
        Some(id) =>
          match ctx.media_src.get(id) {
            Some(src) => Some(src)
            None => Some(id)
          }
        None => None
      }
      ctx.clips.push({
        name: child.attr("name").unwrap_or(""),
        track_kind: kind,
        lane: clip_lane,
        record_start: offset,
        duration: duration.unwrap_or(@moodiainfo.Rational::of_int(0L)),
        source_start: start,
        media_ref,
        enabled: child.attr("enabled") is None ||
        tl_parse_bool(child.attr("enabled").unwrap_or("")) != Some(false),
      })
      fcp_walk(child, clip_lane, Some(offset), start, ctx)
    } else if child.name is ("marker" | "chapter-marker") {
      let start = match child.attr("start") {
        Some(t) => tl_parse_rational_seconds(t)
        None => None
      }
      match start {
        None => ()
        Some(s) => {
          let position = match host_offset {
            None => Some(s)
            Some(offset) =>
              match host_start {
                None => tl_rat_add(offset, s)
                Some(hs) => tl_rat_add(offset, tl_rat_sub(s, hs).unwrap_or(s))
              }
          }
          match position {
            None => ()
            Some(p) =>
              ctx.markers.push({
                name: child.attr("value").unwrap_or(""),
                start: p,
                note: child.attr("note"),
              })
          }
        }
      }
    } else if child.name is "gap" {
      // 空隙推进时间线但不是片段；不列
      ()
    } else {
      fcp_walk(child, lane, host_offset, host_start, ctx)
    }
  }
}

///|
/// 把草稿按 lane 折算成同类轨道序号（视频 / 字幕一类，音频一类）：lane 值相加排序，序号从 1 起；
/// 返回 (视频轨数, 音频轨数, 片段列表)。
fn tl_assign_track_indexes(
  drafts : Array[FcpClipDraft],
) -> (Int32, Int32, Array[TimelineClip]) {
  let video_lanes : Array[Int32] = []
  let audio_lanes : Array[Int32] = []
  for d in drafts {
    let bucket = if d.track_kind is "audio" { audio_lanes } else { video_lanes }
    if !bucket.exists(fn(l) { l == d.lane }) {
      bucket.push(d.lane)
    }
  }
  // 视频 lane 从小到大（主轨 0 排前，附加轨正数在后；负 lane 若有排更前），音频 lane 从小到大
  video_lanes.sort()
  audio_lanes.sort()
  let out : Array[TimelineClip] = []
  for d in drafts {
    let bucket = if d.track_kind is "audio" { audio_lanes } else { video_lanes }
    let mut idx = 1
    for i, l in bucket {
      if l == d.lane {
        idx = i + 1
        break
      }
    }
    out.push({
      name: d.name,
      track_kind: d.track_kind,
      track_index: idx,
      record_start: d.record_start,
      duration: d.duration,
      source_start: d.source_start,
      media_ref: d.media_ref,
      enabled: d.enabled,
    })
  }
  (video_lanes.length(), audio_lanes.length(), out)
}
