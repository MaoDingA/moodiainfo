///|
/// OTIO 的 JSON 读取辅助（包内私有）：只认 `Object` / `Array` / `String` / `Number` 四种形态，其它 → None。

///|
/// 遍历过程中的可变槽位：帧率（取第一个见到的 `RationalTime.rate`）、片段与标记列表。
priv struct OtlState {
  mut frame_rate : @moodiainfo.Rational?
  clips : Array[TimelineClip]
  markers : Array[TimelineMarker]
}

///|
fn otio_object(value : @json.Json) -> Map[String, @json.Json]? {
  match value {
    Object(map) => Some(map)
    _ => None
  }
}

///|
fn otio_array(value : @json.Json) -> Array[@json.Json]? {
  match value {
    Array(items) => Some(items)
    _ => None
  }
}

///|
fn otio_string(value : @json.Json) -> String? {
  match value {
    String(text) => Some(text)
    _ => None
  }
}

///|
/// 取键；JSON `null` 视同没有。
fn otio_get(object : Map[String, @json.Json], key : String) -> @json.Json? {
  match object.get(key) {
    Some(Null) => None
    Some(v) => Some(v)
    None => None
  }
}

///|
fn otio_schema(object : Map[String, @json.Json]) -> String? {
  match otio_get(object, "OTIO_SCHEMA") {
    Some(v) => otio_string(v)
    None => None
  }
}

///|
/// JSON 数字 → 有理数：优先用原文（`preserve_number_repr`）按十进制精确转分数；原文是科学计数法或没有原文时退回
/// `Double::to_string` 的十进制文本。
fn otio_number(value : @json.Json) -> @moodiainfo.Rational? {
  match value {
    Number(double, repr~) => {
      let text = match repr {
        Some(t) =>
          if tl_find_char(t, 'e') is Some(_) || tl_find_char(t, 'E') is Some(_) {
            double.to_string()
          } else {
            t
          }
        None => double.to_string()
      }
      tl_parse_decimal(text)
    }
    _ => None
  }
}

///|
/// `RationalTime.1`：`{ "value": v, "rate": r }` → 秒 `v / r`；并把 `r` 记进状态的帧率槽（只记第一次）。
fn otio_rational_time(
  value : @json.Json,
  state : OtlState,
) -> @moodiainfo.Rational? {
  let obj = match otio_object(value) {
    Some(o) => o
    None => return None
  }
  let v = match otio_get(obj, "value") {
    Some(j) =>
      match otio_number(j) {
        Some(r) => r
        None => return None
      }
    None => return None
  }
  let r = match otio_get(obj, "rate") {
    Some(j) =>
      match otio_number(j) {
        Some(rate) => rate
        None => return None
      }
    None => return None
  }
  if state.frame_rate is None {
    state.frame_rate = Some(r)
  }
  if r.num == 0 {
    None
  } else {
    @moodiainfo.Rational::make(num=v.num * r.den, den=v.den * r.num)
  }
}

///|
/// `TimeRange.1`：`{ "start_time": RationalTime, "duration": RationalTime }` → (开始秒, 时长秒)。
fn otio_time_range(
  value : @json.Json,
  state : OtlState,
) -> (@moodiainfo.Rational?, @moodiainfo.Rational?)? {
  let obj = match otio_object(value) {
    Some(o) => o
    None => return None
  }
  let start = match otio_get(obj, "start_time") {
    Some(j) => otio_rational_time(j, state)
    None => None
  }
  let duration = match otio_get(obj, "duration") {
    Some(j) => otio_rational_time(j, state)
    None => None
  }
  Some((start, duration))
}

///|
/// `media_reference`：对象取 `target_url`，没有就 `name`；是字符串（旧写法）直接当引用。
fn otio_media_ref(value : @json.Json) -> String? {
  match value {
    String(text) => Some(text)
    _ =>
      match otio_object(value) {
        None => None
        Some(obj) =>
          match otio_get(obj, "target_url") {
            Some(j) => otio_string(j)
            None =>
              match otio_get(obj, "name") {
                Some(j) => otio_string(j)
                None => None
              }
          }
      }
  }
}

///|
/// 一组 `Marker.1`：`name`、`comment`、`marked_range.start_time`（相对宿主起点）→ 时间线位置 = `host_offset + start`。
fn otio_markers(
  value : @json.Json,
  host_offset : @moodiainfo.Rational,
  state : OtlState,
) -> Unit {
  let items = match otio_array(value) {
    Some(a) => a
    None => return
  }
  for item in items {
    let obj = match otio_object(item) {
      Some(o) => o
      None => continue
    }
    let start = match otio_get(obj, "marked_range") {
      Some(j) =>
        match otio_time_range(j, state) {
          Some(triple) => triple.0
          None => None
        }
      None => None
    }
    match start {
      None => ()
      Some(s) =>
        match tl_rat_add(host_offset, s) {
          None => ()
          Some(pos) =>
            state.markers.push({
              name: match otio_get(obj, "name") {
                Some(j) => otio_string(j).unwrap_or("")
                None => ""
              },
              start: pos,
              note: match otio_get(obj, "comment") {
                Some(j) => otio_string(j)
                None => None
              },
            })
        }
    }
  }
}

///|
/// 一条 `Track.1`：子项按顺序推进游标；`Gap.1` 只推进；`Clip.1`（及带 `media_reference` 的项）出片段；
/// 没有片段的轨也计数（OTIO 的轨是显式的）。返回本轨结束时的游标。
fn otio_walk_track(
  track : Map[String, @json.Json],
  index : Int32,
  kind : String,
  state : OtlState,
) -> @moodiainfo.Rational {
  let zero = @moodiainfo.Rational::of_int(0L)
  let mut cursor = zero
  let children = match otio_get(track, "children") {
    Some(j) =>
      match otio_array(j) {
        Some(a) => a
        None => return cursor
      }
    None => return cursor
  }
  match otio_get(track, "markers") {
    Some(j) => otio_markers(j, zero, state)
    None => ()
  }
  for child in children {
    let obj = match otio_object(child) {
      Some(o) => o
      None => continue
    }
    let schema = otio_schema(obj).unwrap_or("")
    if schema.has_prefix("Gap.") {
      match otio_get(obj, "source_range") {
        Some(j) =>
          match otio_time_range(j, state) {
            Some(triple) =>
              match triple.1 {
                Some(d) =>
                  match tl_rat_add(cursor, d) {
                    Some(c) => cursor = c
                    None => ()
                  }
                None => ()
              }
            None => ()
          }
        None => ()
      }
      continue
    }
    let is_clip = schema.has_prefix("Clip.") ||
      schema.has_prefix("External.") ||
      schema.has_prefix("Missing.") ||
      schema.has_prefix("Transition.") ||
      schema.has_prefix("Generator.") ||
      schema is ""
    if !is_clip {
      continue
    }
    let range = match otio_get(obj, "source_range") {
      Some(j) => otio_time_range(j, state)
      None => None
    }
    let source_start = match range {
      Some(triple) => triple.0
      None => None
    }
    let mut duration : @moodiainfo.Rational? = match range {
      Some(triple) => triple.1
      None => None
    }
    // 没有 source_range 时用素材可用范围的 duration
    if duration is None {
      match otio_get(obj, "media_reference") {
        Some(j) =>
          match otio_object(j) {
            None => ()
            Some(ref_obj) =>
              match otio_get(ref_obj, "available_range") {
                Some(ar) =>
                  match otio_time_range(ar, state) {
                    Some(triple) => duration = triple.1
                    None => ()
                  }
                None => ()
              }
          }
        None => ()
      }
    }
    let dur = duration.unwrap_or(zero)
    let media_ref = match otio_get(obj, "media_reference") {
      Some(j) => otio_media_ref(j)
      None => None
    }
    state.clips.push({
      name: match otio_get(obj, "name") {
        Some(j) => otio_string(j).unwrap_or("")
        None => ""
      },
      track_kind: kind,
      track_index: index,
      record_start: cursor,
      duration: dur,
      source_start,
      media_ref,
      enabled: true,
    })
    match otio_get(obj, "markers") {
      Some(j) => otio_markers(j, cursor, state)
      None => ()
    }
    match tl_rat_add(cursor, dur) {
      Some(c) => cursor = c
      None => ()
    }
  }
  cursor
}

///|
/// 解析 Pixar / ASWF OpenTimelineIO `.otio` JSON（`"OTIO_SCHEMA": "Timeline.1"`）。
///
/// 读 `name`、`global_start_time`（`RationalTime.1` 的 `value` / `rate` 精确转分数秒）；`tracks.children` 里每个 `Track.1`
/// 按 `kind`（`Video` / `Audio`）归成视频 / 音频轨并编号，子项按顺序累计游标：`Gap.1` 只推进，
/// `Clip.1` 取 `source_range.start_time` / `duration`（没有 `source_range` 时取 `media_reference.available_range.duration`）、
/// `media_reference.target_url`；`markers` 在时间线 / 轨 / 片段三层都收，片段内的按片段起点折算。
/// 数字按原文精确转有理数；帧率取第一个见到的 `RationalTime.rate`（通常是 `global_start_time` 的）；
/// `duration` 取各轨游标的最大值。顶层不是对象、schema 不是 `Timeline.*`、`tracks.children` 不是数组、JSON 坏掉 → `Err`。
pub fn parse_otio(json_text : String) -> Result[TimelineReport, String] {
  let root = @json.parse(json_text, preserve_number_repr=true) catch {
    err => return Err("OTIO：JSON 无法解析：\{err}")
  }
  let obj = match otio_object(root) {
    Some(o) => o
    None => return Err("OTIO：顶层不是 JSON 对象")
  }
  let schema = match otio_schema(obj) {
    Some(s) => s
    None => return Err("OTIO：缺少 OTIO_SCHEMA")
  }
  if !schema.has_prefix("Timeline.") {
    return Err("OTIO：schema 是 \{schema}，不是 Timeline.*")
  }
  let name = match otio_get(obj, "name") {
    Some(j) => otio_string(j)
    None => None
  }
  let state : OtlState = { frame_rate: None, clips: [], markers: [], }
  let timecode_start = match otio_get(obj, "global_start_time") {
    Some(j) => otio_rational_time(j, state)
    None => None
  }
  match otio_get(obj, "markers") {
    Some(j) => otio_markers(j, @moodiainfo.Rational::of_int(0L), state)
    None => ()
  }
  let mut video_tracks = 0
  let mut audio_tracks = 0
  let mut longest : @moodiainfo.Rational? = None
  let tracks = match otio_get(obj, "tracks") {
    Some(j) =>
      match otio_object(j) {
        Some(t) => t
        None => return Err("OTIO：tracks 不是对象")
      }
    None => return Err("OTIO：没有 tracks")
  }
  let children = match otio_get(tracks, "children") {
    Some(c) =>
      match otio_array(c) {
        Some(a) => a
        None => return Err("OTIO：tracks.children 不是数组")
      }
    None => return Err("OTIO：tracks 没有 children")
  }
  for child in children {
    let track = match otio_object(child) {
      Some(t) => t
      None => continue
    }
    let kind_text = match otio_get(track, "kind") {
      Some(k) => otio_string(k).unwrap_or("").to_lower()
      None => otio_schema(track).unwrap_or("").to_lower()
    }
    let (kind, index) = if kind_text is ("audio" | "audiotrack" | "audio track") {
      audio_tracks += 1
      ("audio", audio_tracks)
    } else {
      video_tracks += 1
      ("video", video_tracks)
    }
    let end = otio_walk_track(track, index, kind, state)
    match longest {
      None => longest = Some(end)
      Some(current) =>
        if tl_rat_compare(end, current) > 0 {
          longest = Some(end)
        }
    }
  }
  Ok({
    format: "otio",
    format_version: Some(schema),
    timeline_name: name,
    frame_rate: state.frame_rate,
    width: None,
    height: None,
    timecode_start,
    drop_frame: None,
    duration: longest,
    video_track_count: video_tracks,
    audio_track_count: audio_tracks,
    clips: state.clips,
    markers: state.markers,
  })
}
