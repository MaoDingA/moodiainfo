///|
/// 模板字段取值（包内私有）：只从 `Report` 读出的事实，纯值不带单位；取不到 → `None`（渲染为空串）。
/// `%Width%` / `%Height%` / `%AspectRatio%` 两维都 `> 0` 才有值；帧率十进制在分母只含 2、5 时精确、否则 6 位四舍五入（溢出 → 取不到值），
/// `%FrameRateRatio%` 给 `num/den`；不用 `unwrap_or(0)`、不猜。

// ────────────────────────── 格式化（与 i18n 包各自独立实现） ──────────────────────────

///|
fn tf_abs(v : Int64) -> Int64 {
  if v < 0 {
    -v
  } else {
    v
  }
}

///|
fn tf_pow10(k : Int32) -> Int64 {
  let mut p = 1L
  for _ in 0..<k {
    p = p * 10L
  }
  p
}

///|
fn tf_mul(a : Int64, b : Int64) -> Int64? {
  if a == 0L || b == 0L {
    Some(0L)
  } else if tf_abs(a) > 9223372036854775807L / tf_abs(b) {
    None
  } else {
    Some(a * b)
  }
}

///|
fn tf_den_shape(den : Int64) -> (Int32, Int32, Int64) {
  let mut d = den
  let mut twos = 0
  let mut fives = 0
  while d % 2L == 0L {
    d = d / 2L
    twos += 1
  }
  while d % 5L == 0L {
    d = d / 5L
    fives += 1
  }
  (twos, fives, d)
}

///|
/// 乘法溢出 Int64 且降位到 0 仍放不下 → `None`（不显示成别的值）。
fn tf_rat_decimal(r : @moodiainfo.Rational) -> String? {
  let (twos, fives, rest) = tf_den_shape(r.den)
  let mut digits = if rest == 1L {
    let needed = if twos > fives { twos } else { fives }
    if needed > 12 {
      6
    } else {
      needed
    }
  } else {
    6
  }
  let negative = r.num < 0L
  let mut scaled = tf_mul(tf_abs(r.num), tf_pow10(digits))
  while scaled is None && digits > 0 {
    digits -= 1
    scaled = tf_mul(tf_abs(r.num), tf_pow10(digits))
  }
  let scale = tf_pow10(digits)
  // 乘法溢出且已降到 0 位：|num| × 1 不会溢出，这里只是把不变量写明，不静默兜底
  let num = match scaled {
    Some(v) => v
    None => return None
  }
  let q = num / r.den
  let rem = num % r.den
  let rounded = if rem * 2L >= r.den { q + 1L } else { q }
  let sign = if negative { "-" } else { "" }
  Some(
    if digits == 0 {
      "\{sign}\{rounded}"
    } else {
      let int_part = rounded / scale
      let mut frac = (rounded % scale).to_string()
      while frac.length() < digits {
        frac = "0" + frac
      }
      while frac.length() > 1 && frac[frac.length() - 1] == '0' {
        frac = frac[:frac.length() - 1].to_owned()
      }
      if frac is "0" {
        "\{sign}\{int_part}"
      } else {
        "\{sign}\{int_part}.\{frac}"
      }
    },
  )
}

///|
fn tf_rat_ratio(r : @moodiainfo.Rational) -> String {
  if r.den == 1L {
    r.num.to_string()
  } else {
    "\{r.num}/\{r.den}"
  }
}

///|
fn tf_rat_ms(r : @moodiainfo.Rational) -> Int64? {
  let scaled = match tf_mul(r.num, 1000L) {
    Some(v) => v
    None => return None
  }
  let q = scaled / r.den
  let rem = scaled % r.den
  Some(
    if tf_abs(rem) * 2L >= r.den {
      q + (if r.num < 0L { -1L } else { 1L })
    } else {
      q
    },
  )
}

///|
fn tf_clock(r : @moodiainfo.Rational) -> String? {
  if r.num < 0L {
    return None
  }
  let ms = match tf_rat_ms(r) {
    Some(v) => v
    None => return None
  }
  let two = fn(v : Int64) -> String {
    if v < 10L {
      "0\{v}"
    } else {
      v.to_string()
    }
  }
  let three = fn(v : Int64) -> String {
    if v < 10L {
      "00\{v}"
    } else if v < 100L {
      "0\{v}"
    } else {
      v.to_string()
    }
  }
  Some(
    "\{two(ms / 3600000L)}:\{two((ms % 3600000L) / 60000L)}:\{two((ms % 60000L) / 1000L)}.\{three(ms % 1000L)}",
  )
}

///|
fn tf_iso8601(secs : Int64) -> String {
  let days = if secs >= 0L { secs / 86400L } else { (secs - 86399L) / 86400L }
  let sod = secs - days * 86400L
  let (y, m, d) = tf_civil(days)
  let two = fn(v : Int64) -> String {
    if v < 10L {
      "0\{v}"
    } else {
      v.to_string()
    }
  }
  "\{y.to_string()}-\{two(m)}-\{two(d)}T\{two(sod / 3600L)}:\{two((sod % 3600L) / 60L)}:\{two(sod % 60L)}Z"
}

///|
fn tf_civil(z_in : Int64) -> (Int64, Int64, Int64) {
  let z = z_in + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y0 = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m0 = mp + (if mp < 10L { 3L } else { -9L })
  (if m0 <= 2L { y0 + 1L } else { y0 }, m0, d)
}

///|
fn tf_gcd(a : Int64, b : Int64) -> Int64 {
  let mut x = tf_abs(a)
  let mut y = tf_abs(b)
  while y != 0L {
    let t = x % y
    x = y
    y = t
  }
  x
}

///|
fn tf_has_size(v : @moodiainfo.VideoTrack) -> Bool {
  v.width > 0 && v.height > 0
}

///|
fn tf_aspect(width : Int32, height : Int32) -> String? {
  if width <= 0 || height <= 0 {
    return None
  }
  let g = tf_gcd(width.to_int64(), height.to_int64())
  Some("\{width.to_int64() / g}:\{height.to_int64() / g}")
}

///|
fn tf_timecode(t : @moodiainfo.TimecodeTrack) -> String? {
  let start = match t.start_frame {
    Some(v) => v
    None => return None
  }
  let ts = match t.timescale {
    Some(v) => v
    None => return None
  }
  let fd = match t.frame_duration {
    Some(v) => v
    None => return None
  }
  if ts <= 0L || fd <= 0 || start < 0 {
    return None
  }
  let nominal = (2L * ts + fd.to_int64()) / (2L * fd.to_int64())
  if nominal <= 0L {
    return None
  }
  let total = start.to_int64()
  let drop = match t.flags {
    Some(f) => (f & 1) != 0
    None => false
  }
  let two = fn(v : Int64) -> String {
    if v < 10L {
      "0\{v}"
    } else {
      v.to_string()
    }
  }
  Some(
    "\{two(total / nominal / 3600L)}:\{two((total / nominal % 3600L) / 60L)}:\{two(total / nominal % 60L)}\{if drop { ";" } else { ":" }}\{two(total % nominal)}",
  )
}

///|
fn tf_bool(v : Bool) -> String {
  if v {
    "true"
  } else {
    "false"
  }
}

// ────────────────────────── 字段取值 ──────────────────────────

///|
/// 标签取值：所有匹配键的值按出现顺序以 `, ` 连接；没有 → 空串。键按原样比较。
fn tpl_tag_values(report : @moodiainfo.Report, key : String) -> String {
  let values : Array[String] = []
  for tag in report.tags {
    if tag.key == key {
      values.push(tag.value)
    }
  }
  values.join(", ")
}

///|
/// 按节与轨道取值：General 忽略轨道；章节节用 `chapter_index`（从 1 起）；轨道节按 `track` 解构，
/// 节与轨道种类不匹配时所有字段都取不到值。
fn tpl_field_value(
  report : @moodiainfo.Report,
  kind : TplKind,
  track : @moodiainfo.Track?,
  chapter_index : Int32,
  name : String,
) -> String? {
  match kind {
    TplGeneral => tf_general_value(report, name)
    TplChapter =>
      if chapter_index >= 1 && chapter_index <= report.chapters.length() {
        tf_chapter_value(
          chapter_index,
          report.chapters[chapter_index - 1],
          name,
        )
      } else {
        None
      }
    TplVideo =>
      match track {
        Some(@moodiainfo.Video(v)) => tf_video_value(v, name)
        _ => None
      }
    TplAudio =>
      match track {
        Some(@moodiainfo.Audio(a)) => tf_audio_value(a, name)
        _ => None
      }
    TplSubtitle =>
      match track {
        Some(@moodiainfo.Subtitle(s)) =>
          tf_common_value(
            name,
            s.id,
            s.codec,
            s.codec_id,
            s.title,
            s.language,
            s.duration,
            s.bitrate,
            "subtitle",
            None,
          )
        _ => None
      }
    TplData =>
      match track {
        Some(@moodiainfo.Data(d)) =>
          tf_common_value(
            name,
            d.id,
            d.codec,
            d.codec_id,
            d.title,
            d.language,
            d.duration,
            d.bitrate,
            "data",
            d.handler,
          )
        Some(@moodiainfo.Chapter(c)) =>
          tf_common_value(
            name,
            c.id,
            c.codec,
            c.codec_id,
            c.title,
            c.language,
            c.duration,
            c.bitrate,
            "chapter",
            None,
          )
        _ => None
      }
    TplTimecode =>
      match track {
        Some(@moodiainfo.Timecode(t)) => tf_timecode_value(t, name)
        _ => None
      }
  }
}

///|
fn tf_general_value(report : @moodiainfo.Report, name : String) -> String? {
  match name {
    "Format" => Some(report.container.label())
    "Profile" => report.profile
    "FileSize" => Some(report.file_size.to_string())
    "Duration" => report.duration.bind(fn(d) { d.seconds() }).bind(tf_clock)
    "DurationMs" =>
      report.duration
      .bind(fn(d) { d.seconds() })
      .bind(tf_rat_ms)
      .map(fn(v) { v.to_string() })
    "OverallBitRate" => report.bitrate.map(fn(b) { b.to_string() })
    "Streamable" => report.is_streamable.map(tf_bool)
    "Created" => report.created.map(tf_iso8601)
    "Modified" => report.modified.map(tf_iso8601)
    "TrackCount" => Some(report.tracks.length().to_string())
    // schema 1.2 / 1.3 的容器级事实：字节数与版本原值，码率模式原值（cbr / vbr）
    "ContainerVersion" => report.container_version
    "HeaderSize" => report.header_size.map(fn(v) { v.to_string() })
    "DataSize" => report.data_size.map(fn(v) { v.to_string() })
    "FooterSize" => report.footer_size.map(fn(v) { v.to_string() })
    "StreamSize" => report.stream_size.map(fn(v) { v.to_string() })
    "BitrateMode" => report.bitrate_mode
    _ => None
  }
}

///|
/// 轨道共有字段（纯值）。`Profile` 在轨道里是编码档位（仅视频轨会传进来）。
fn tf_common_value(
  name : String,
  id : Int32,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
  track_kind : String,
  handler : String?,
) -> String? {
  match name {
    "ID" => Some(id.to_string())
    "Codec" => codec
    "CodecID" => codec_id
    "Title" => title
    "Language" => language
    "BitRate" => bitrate.map(fn(b) { b.to_string() })
    "Duration" => duration.bind(fn(d) { d.seconds() }).bind(tf_clock)
    "DurationMs" =>
      duration
      .bind(fn(d) { d.seconds() })
      .bind(tf_rat_ms)
      .map(fn(v) { v.to_string() })
    "Kind" => Some(track_kind)
    "Handler" => handler
    _ => None
  }
}

///|
fn tf_video_value(v : @moodiainfo.VideoTrack, name : String) -> String? {
  match name {
    "Width" => if tf_has_size(v) { Some(v.width.to_string()) } else { None }
    "Height" => if tf_has_size(v) { Some(v.height.to_string()) } else { None }
    "AspectRatio" => tf_aspect(v.width, v.height)
    "FrameRate" => v.frame_rate.bind(tf_rat_decimal)
    "FrameRateRatio" => v.frame_rate.map(tf_rat_ratio)
    "BitDepth" => v.bit_depth.map(fn(b) { b.to_string() })
    "ChromaSubsampling" => v.chroma_subsampling.map(fn(c) { c.label() })
    "ScanType" =>
      match v.interlaced {
        Some(true) => Some("Interlaced")
        Some(false) => Some("Progressive")
        None => None
      }
    "ColorPrimaries" =>
      v.color.bind(fn(c) { c.primaries }).map(fn(p) { p.to_string() })
    "Transfer" =>
      v.color.bind(fn(c) { c.transfer }).map(fn(p) { p.to_string() })
    "Matrix" => v.color.bind(fn(c) { c.matrix }).map(fn(p) { p.to_string() })
    "ColorSpace" =>
      v.color.bind(fn(c) { c.matrix }).map(fn(p) { p.to_string() })
    "ColorRange" =>
      match v.color.bind(fn(c) { c.full_range }) {
        Some(true) => Some("Full")
        Some(false) => Some("Limited")
        None => None
      }
    "FrameCount" =>
      v.sampling.bind(fn(s) { s.samples }).map(fn(n) { n.to_string() })
    "ConstantFrameRate" =>
      v.sampling.bind(fn(s) { s.constant_interval }).map(tf_bool)
    "Rotation" => v.rotation.map(fn(r) { r.to_string() })
    "Profile" => v.profile
    "Level" => v.level
    "Tier" => v.tier
    "MaxCLL" =>
      v.static_hdr.bind(fn(h) { h.max_cll }).map(fn(n) { n.to_string() })
    "MaxFALL" =>
      v.static_hdr.bind(fn(h) { h.max_fall }).map(fn(n) { n.to_string() })
    // schema 1.1–1.4：码流层与容器层事实（整数 / 布尔 / 原值字串，None 不写）
    "RefFrames" => v.ref_frames.map(fn(n) { n.to_string() })
    "MatrixDefault" => v.matrix_default.map(tf_bool)
    "Cabac" => v.cabac.map(tf_bool)
    "Forced" => v.forced.map(tf_bool)
    "Mpeg2GopTimecode" => v.mpeg2_gop_timecode
    "Mpeg2FirstGopClosed" => v.mpeg2_first_gop_closed.map(tf_bool)
    "VbvBufferSize" => v.vbv_buffer_size.map(fn(n) { n.to_string() })
    "Mpeg2GopLength" => v.mpeg2_gop_length.map(fn(n) { n.to_string() })
    "Mpeg2BFrames" => v.mpeg2_b_frames.map(tf_bool)
    "StoredWidth" => v.stored_width.map(fn(n) { n.to_string() })
    "StoredHeight" => v.stored_height.map(fn(n) { n.to_string() })
    "MxfWrapping" => v.mxf_wrapping
    "FirstPacketOrder" => v.first_packet_order.map(fn(n) { n.to_string() })
    "Default" => v.default.map(tf_bool)
    "AlternateGroup" => v.alternate_group.map(fn(n) { n.to_string() })
    "StreamSize" => v.stream_size.map(fn(n) { n.to_string() })
    "BitrateMode" => v.bitrate_mode
    _ =>
      tf_common_value(
        name,
        v.id,
        v.codec,
        v.codec_id,
        v.title,
        v.language,
        v.duration,
        v.bitrate,
        "video",
        None,
      )
  }
}

///|
fn tf_audio_value(a : @moodiainfo.AudioTrack, name : String) -> String? {
  match name {
    "Channels" => a.channels.map(fn(c) { c.to_string() })
    "SampleRate" => a.sample_rate.map(fn(s) { s.to_string() })
    "BitDepth" => a.bit_depth.map(fn(b) { b.to_string() })
    "Samples" => a.samples.map(fn(n) { n.to_string() })
    // schema 1.1–1.3：码流层与容器层事实（整数 / 布尔 / 原值字串，None 不写）
    "Default" => a.default.map(tf_bool)
    "AlternateGroup" => a.alternate_group.map(fn(n) { n.to_string() })
    "StreamSize" => a.stream_size.map(fn(n) { n.to_string() })
    "BitrateMode" => a.bitrate_mode
    "Ac3Acmod" => a.ac3_acmod.map(fn(n) { n.to_string() })
    "Ac3Lfeon" => a.ac3_lfeon.map(tf_bool)
    "Ac3Bsid" => a.ac3_bsid.map(fn(n) { n.to_string() })
    "MpegAudioVersion" => a.mp3_version.map(fn(n) { n.to_string() })
    "MpegAudioLayer" => a.mp3_layer.map(fn(n) { n.to_string() })
    "AacProfile" => a.aac_profile.map(fn(n) { n.to_string() })
    "AacObjectType" => a.aac_object_type.map(fn(n) { n.to_string() })
    "SamplesPerFrame" => a.samples_per_frame.map(fn(n) { n.to_string() })
    "BlockAlign" => a.block_align.map(fn(n) { n.to_string() })
    "Sbr" => a.sbr.map(tf_bool)
    "Encoder" => a.encoder
    "Ac3ServiceKind" => a.ac3_service_kind
    "MxfWrapping" => a.mxf_wrapping
    "FirstPacketOrder" => a.first_packet_order.map(fn(n) { n.to_string() })
    _ =>
      tf_common_value(
        name,
        a.id,
        a.codec,
        a.codec_id,
        a.title,
        a.language,
        a.duration,
        a.bitrate,
        "audio",
        None,
      )
  }
}

///|
fn tf_timecode_value(t : @moodiainfo.TimecodeTrack, name : String) -> String? {
  match name {
    "StartTimecode" => tf_timecode(t)
    "TimecodeDropFrame" => t.flags.map(fn(f) { tf_bool((f & 1) != 0) })
    "StartFrame" => t.start_frame.map(fn(v) { v.to_string() })
    "Timescale" => t.timescale.map(fn(v) { v.to_string() })
    "FrameDuration" => t.frame_duration.map(fn(v) { v.to_string() })
    "FrameCount" => t.frame_count.map(fn(v) { v.to_string() })
    _ =>
      tf_common_value(
        name,
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.bitrate,
        "timecode",
        None,
      )
  }
}

///|
fn tf_chapter_value(
  index : Int32,
  chapter : @moodiainfo.Chapter,
  name : String,
) -> String? {
  match name {
    "Index" => Some(index.to_string())
    "Title" => chapter.title
    "Start" => chapter.start.seconds().bind(tf_clock)
    "StartMs" =>
      chapter.start.seconds().bind(tf_rat_ms).map(fn(v) { v.to_string() })
    "End" => chapter.end.bind(fn(d) { d.seconds() }).bind(tf_clock)
    "EndMs" =>
      chapter.end
      .bind(fn(d) { d.seconds() })
      .bind(tf_rat_ms)
      .map(fn(v) { v.to_string() })
    _ => None
  }
}
