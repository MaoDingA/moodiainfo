///|
/// 字段值的事实提取与本地化格式化（包内私有）。原则：只从 `Report` 读出的事实填值；
/// 缺失 → `None`（整行省略）；视频宽高任一 `<= 0` → `None`；帧率用精确有理数（十进制在分母只含 2、5 时精确，否则 6 位四舍五入；
/// 分数形式另有键）；不用 `unwrap_or(0)`、不补默认值。

// ────────────────────────── 数值 / 时间格式化 ──────────────────────────

///|
fn tr_abs(v : Int64) -> Int64 {
  if v < 0 {
    -v
  } else {
    v
  }
}

///|
fn tr_pow10(k : Int32) -> Int64 {
  let mut p = 1L
  for _ in 0..<k {
    p = p * 10L
  }
  p
}

///|
/// 受检乘法：超出 Int64 → None。
fn tr_mul(a : Int64, b : Int64) -> Int64? {
  if a == 0L || b == 0L {
    Some(0L)
  } else if tr_abs(a) > 9223372036854775807L / tr_abs(b) {
    None
  } else {
    Some(a * b)
  }
}

///|
/// 分母因子分解：(2 的个数, 5 的个数, 剩余)。
fn tr_den_shape(den : Int64) -> (Int32, Int32, Int64) {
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
/// 有理数 → 十进制：有限小数精确（最多 12 位），否则四舍五入到 6 位；无尾零；负数带 `-`；
/// 乘法溢出 Int64 且降位到 0 仍放不下 → `None`（不显示成别的值）。
fn tr_rat_decimal(r : @moodiainfo.Rational) -> String? {
  let (twos, fives, rest) = tr_den_shape(r.den)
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
  let mut scaled = tr_mul(tr_abs(r.num), tr_pow10(digits))
  while scaled is None && digits > 0 {
    digits -= 1
    scaled = tr_mul(tr_abs(r.num), tr_pow10(digits))
  }
  let scale = tr_pow10(digits)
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
/// 有理数 → `num/den`（分母为 1 时就是整数）。
fn tr_rat_ratio(r : @moodiainfo.Rational) -> String {
  if r.den == 1L {
    r.num.to_string()
  } else {
    "\{r.num}/\{r.den}"
  }
}

///|
/// 有理数秒 → 毫秒（四舍五入）。
fn tr_rat_ms(r : @moodiainfo.Rational) -> Int64? {
  let scaled = match tr_mul(r.num, 1000L) {
    Some(v) => v
    None => return None
  }
  let q = scaled / r.den
  let rem = scaled % r.den
  Some(
    if tr_abs(rem) * 2L >= r.den {
      q + (if r.num < 0L { -1L } else { 1L })
    } else {
      q
    },
  )
}

///|
/// 非负有理数秒 → `HH:MM:SS.mmm`；负数 → None。
fn tr_clock(r : @moodiainfo.Rational) -> String? {
  if r.num < 0L {
    return None
  }
  let ms = match tr_rat_ms(r) {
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
/// Unix 秒（UTC）→ `YYYY-MM-DDThh:mm:ssZ`（整数算法）。
fn tr_iso8601(secs : Int64) -> String {
  let days = if secs >= 0L { secs / 86400L } else { (secs - 86399L) / 86400L }
  let sod = secs - days * 86400L
  let (y, m, d) = tr_civil(days)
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
/// 公历天数（1970-01-01 = 0）→ (年, 月, 日)。
fn tr_civil(z_in : Int64) -> (Int64, Int64, Int64) {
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
fn tr_gcd(a : Int64, b : Int64) -> Int64 {
  let mut x = tr_abs(a)
  let mut y = tr_abs(b)
  while y != 0L {
    let t = x % y
    x = y
    y = t
  }
  x
}

///|
/// 视频轨有没有可写出的尺寸：两维都 `> 0` 才算有值（任一 `<= 0` 两维都不写）。
fn tr_has_size(v : @moodiainfo.VideoTrack) -> Bool {
  v.width > 0 && v.height > 0
}

///|
/// 宽高比 `w:h`（约分）；任一 `<= 0` → None。
fn tr_aspect(width : Int32, height : Int32) -> String? {
  if width <= 0 || height <= 0 {
    return None
  }
  let g = tr_gcd(width.to_int64(), height.to_int64())
  Some("\{width.to_int64() / g}:\{height.to_int64() / g}")
}

///|
/// `tmcd` 轨时间码 `HH:MM:SS:FF`（丢帧标志 → `;`）。
fn tr_timecode(t : @moodiainfo.TimecodeTrack) -> String? {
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

// ────────────────────────── 单位文本 ──────────────────────────

///|
fn tr_unit_bytes(locale : Locale, v : Int64) -> String {
  match locale {
    En => "\{v} bytes"
    Zh => "\{v} 字节"
  }
}

///|
fn tr_unit_bitrate(locale : Locale, v : Int64) -> String {
  match locale {
    En => "\{v} bit/s"
    Zh => "\{v} 比特/秒"
  }
}

///|
fn tr_unit_pixels(locale : Locale, v : Int32) -> String {
  match locale {
    En => "\{v} pixels"
    Zh => "\{v} 像素"
  }
}

///|
/// 帧率带单位；十进制溢出 → `None`。
fn tr_unit_fps(locale : Locale, r : @moodiainfo.Rational) -> String? {
  match tr_rat_decimal(r) {
    None => None
    Some(text) =>
      Some(if locale is En { "\{text} fps" } else { "\{text} 帧/秒" })
  }
}

///|
fn tr_unit_hz(locale : Locale, v : Int32) -> String {
  match locale {
    En => "\{v} Hz"
    Zh => "\{v} 赫兹"
  }
}

///|
fn tr_unit_bits(locale : Locale, v : Int32) -> String {
  match locale {
    En => "\{v} bits"
    Zh => "\{v} 位"
  }
}

///|
fn tr_unit_degrees(locale : Locale, v : Int32) -> String {
  match locale {
    En => "\{v} degrees"
    Zh => "\{v} 度"
  }
}

///|
fn tr_bool_text(v : Bool) -> String {
  if v {
    "true"
  } else {
    "false"
  }
}

///|
fn tr_scan_type(locale : Locale, interlaced : Bool?) -> String? {
  match interlaced {
    None => None
    Some(true) => Some(if locale is En { "Interlaced" } else { "隔行" })
    Some(false) => Some(if locale is En { "Progressive" } else { "逐行" })
  }
}

///|
fn tr_color_range(locale : Locale, full : Bool?) -> String? {
  match full {
    None => None
    Some(true) => Some(if locale is En { "Full" } else { "全范围" })
    Some(false) => Some(if locale is En { "Limited" } else { "有限范围" })
  }
}

// ────────────────────────── 字段取值 ──────────────────────────

///|
/// 文件级字段。
fn tr_general_value(
  report : @moodiainfo.Report,
  key : String,
  locale : Locale,
) -> String? {
  match key {
    "Format" => Some(report.container.label())
    "Profile" => report.profile
    "FileSize" => Some(tr_unit_bytes(locale, report.file_size))
    "Duration" => report.duration.bind(fn(d) { d.seconds() }).bind(tr_clock)
    "DurationMs" =>
      report.duration
      .bind(fn(d) { d.seconds() })
      .bind(tr_rat_ms)
      .map(fn(v) { v.to_string() })
    "OverallBitRate" => report.bitrate.map(fn(b) { tr_unit_bitrate(locale, b) })
    "Streamable" => report.is_streamable.map(tr_bool_text)
    "Created" => report.created.map(tr_iso8601)
    "Modified" => report.modified.map(tr_iso8601)
    "TrackCount" => Some(report.tracks.length().to_string())
    // schema 1.2 / 1.3 的容器级事实：字节数带单位、版本与码率模式原值
    "ContainerVersion" => report.container_version
    "HeaderSize" => report.header_size.map(fn(v) { tr_unit_bytes(locale, v) })
    "DataSize" => report.data_size.map(fn(v) { tr_unit_bytes(locale, v) })
    "FooterSize" => report.footer_size.map(fn(v) { tr_unit_bytes(locale, v) })
    "StreamSize" => report.stream_size.map(fn(v) { tr_unit_bytes(locale, v) })
    "BitrateMode" => report.bitrate_mode
    _ => None
  }
}

///|
/// 各类轨道共有字段。
fn tr_track_common(
  key : String,
  id : Int32,
  codec : String?,
  codec_id : String?,
  title : String?,
  language : String?,
  duration : @moodiainfo.Duration?,
  bitrate : Int64?,
  locale : Locale,
) -> String? {
  match key {
    "ID" => Some(id.to_string())
    "Codec" => codec
    "CodecID" => codec_id
    "Title" => title
    "Language" => language
    "BitRate" => bitrate.map(fn(b) { tr_unit_bitrate(locale, b) })
    "Duration" => duration.bind(fn(d) { d.seconds() }).bind(tr_clock)
    "DurationMs" =>
      duration
      .bind(fn(d) { d.seconds() })
      .bind(tr_rat_ms)
      .map(fn(v) { v.to_string() })
    _ => None
  }
}

///|
fn tr_video_value(
  v : @moodiainfo.VideoTrack,
  key : String,
  locale : Locale,
) -> String? {
  match key {
    "Width" =>
      if tr_has_size(v) {
        Some(tr_unit_pixels(locale, v.width))
      } else {
        None
      }
    "Height" =>
      if tr_has_size(v) {
        Some(tr_unit_pixels(locale, v.height))
      } else {
        None
      }
    "FrameRate" => v.frame_rate.bind(fn(f) { tr_unit_fps(locale, f) })
    "FrameRateRatio" => v.frame_rate.map(tr_rat_ratio)
    "BitDepth" => v.bit_depth.map(fn(b) { tr_unit_bits(locale, b) })
    "ChromaSubsampling" => v.chroma_subsampling.map(fn(c) { c.label() })
    "ScanType" => tr_scan_type(locale, v.interlaced)
    "ColorPrimaries" =>
      v.color.bind(fn(c) { c.primaries }).map(fn(p) { p.to_string() })
    "Transfer" =>
      v.color.bind(fn(c) { c.transfer }).map(fn(p) { p.to_string() })
    "Matrix" => v.color.bind(fn(c) { c.matrix }).map(fn(p) { p.to_string() })
    "ColorSpace" =>
      v.color.bind(fn(c) { c.matrix }).map(fn(p) { p.to_string() })
    "ColorRange" => tr_color_range(locale, v.color.bind(fn(c) { c.full_range }))
    "AspectRatio" => tr_aspect(v.width, v.height)
    "FrameCount" =>
      v.sampling.bind(fn(s) { s.samples }).map(fn(n) { n.to_string() })
    "ConstantFrameRate" =>
      match v.sampling.bind(fn(s) { s.constant_interval }) {
        None => None
        Some(b) => Some(tr_bool_text(b))
      }
    "Rotation" => v.rotation.map(fn(r) { tr_unit_degrees(locale, r) })
    "Profile" => v.profile
    "Level" => v.level
    "Tier" => v.tier
    "MaxCLL" =>
      v.static_hdr.bind(fn(h) { h.max_cll }).map(fn(n) { n.to_string() })
    "MaxFALL" =>
      v.static_hdr.bind(fn(h) { h.max_fall }).map(fn(n) { n.to_string() })
    // schema 1.1–1.4：码流层与容器层事实（流字节数带单位，其余整数 / 布尔 / 原值）
    "RefFrames" => v.ref_frames.map(fn(n) { n.to_string() })
    "MatrixDefault" => v.matrix_default.map(tr_bool_text)
    "Cabac" => v.cabac.map(tr_bool_text)
    "Forced" => v.forced.map(tr_bool_text)
    "Mpeg2GopTimecode" => v.mpeg2_gop_timecode
    "Mpeg2FirstGopClosed" => v.mpeg2_first_gop_closed.map(tr_bool_text)
    "VbvBufferSize" => v.vbv_buffer_size.map(fn(n) { tr_unit_bytes(locale, n) })
    "Mpeg2GopLength" => v.mpeg2_gop_length.map(fn(n) { n.to_string() })
    "Mpeg2BFrames" => v.mpeg2_b_frames.map(tr_bool_text)
    "StoredWidth" => v.stored_width.map(fn(n) { n.to_string() })
    "StoredHeight" => v.stored_height.map(fn(n) { n.to_string() })
    "MxfWrapping" => v.mxf_wrapping
    "FirstPacketOrder" => v.first_packet_order.map(fn(n) { n.to_string() })
    "Default" => v.default.map(tr_bool_text)
    "AlternateGroup" => v.alternate_group.map(fn(n) { n.to_string() })
    "StreamSize" => v.stream_size.map(fn(n) { tr_unit_bytes(locale, n) })
    "BitrateMode" => v.bitrate_mode
    _ =>
      tr_track_common(
        key,
        v.id,
        v.codec,
        v.codec_id,
        v.title,
        v.language,
        v.duration,
        v.bitrate,
        locale,
      )
  }
}

///|
fn tr_audio_value(
  a : @moodiainfo.AudioTrack,
  key : String,
  locale : Locale,
) -> String? {
  match key {
    "Channels" => a.channels.map(fn(c) { c.to_string() })
    "SampleRate" => a.sample_rate.map(fn(s) { tr_unit_hz(locale, s) })
    "BitDepth" => a.bit_depth.map(fn(b) { tr_unit_bits(locale, b) })
    "Samples" => a.samples.map(fn(n) { n.to_string() })
    // schema 1.1–1.3：码流层与容器层事实（流字节数 / 块对齐带单位，其余整数 / 布尔 / 原值）
    "Default" => a.default.map(tr_bool_text)
    "AlternateGroup" => a.alternate_group.map(fn(n) { n.to_string() })
    "StreamSize" => a.stream_size.map(fn(n) { tr_unit_bytes(locale, n) })
    "BitrateMode" => a.bitrate_mode
    "Ac3Acmod" => a.ac3_acmod.map(fn(n) { n.to_string() })
    "Ac3Lfeon" => a.ac3_lfeon.map(tr_bool_text)
    "Ac3Bsid" => a.ac3_bsid.map(fn(n) { n.to_string() })
    "MpegAudioVersion" => a.mp3_version.map(fn(n) { n.to_string() })
    "MpegAudioLayer" => a.mp3_layer.map(fn(n) { n.to_string() })
    "AacProfile" => a.aac_profile.map(fn(n) { n.to_string() })
    "AacObjectType" => a.aac_object_type.map(fn(n) { n.to_string() })
    "SamplesPerFrame" => a.samples_per_frame.map(fn(n) { n.to_string() })
    "BlockAlign" =>
      a.block_align.map(fn(n) { tr_unit_bytes(locale, n.to_int64()) })
    "Sbr" => a.sbr.map(tr_bool_text)
    "Encoder" => a.encoder
    "Ac3ServiceKind" => a.ac3_service_kind
    "MxfWrapping" => a.mxf_wrapping
    "FirstPacketOrder" => a.first_packet_order.map(fn(n) { n.to_string() })
    _ =>
      tr_track_common(
        key,
        a.id,
        a.codec,
        a.codec_id,
        a.title,
        a.language,
        a.duration,
        a.bitrate,
        locale,
      )
  }
}

///|
fn tr_subtitle_value(
  s : @moodiainfo.SubtitleTrack,
  key : String,
  locale : Locale,
) -> String? {
  tr_track_common(
    key,
    s.id,
    s.codec,
    s.codec_id,
    s.title,
    s.language,
    s.duration,
    s.bitrate,
    locale,
  )
}

///|
fn tr_data_value(
  d : @moodiainfo.DataTrack,
  key : String,
  locale : Locale,
) -> String? {
  match key {
    "Handler" => d.handler
    "Kind" => Some("data")
    _ =>
      tr_track_common(
        key,
        d.id,
        d.codec,
        d.codec_id,
        d.title,
        d.language,
        d.duration,
        d.bitrate,
        locale,
      )
  }
}

///|
fn tr_chapter_track_value(
  c : @moodiainfo.ChapterTrack,
  key : String,
  locale : Locale,
) -> String? {
  match key {
    "Kind" => Some("chapter")
    _ =>
      tr_track_common(
        key,
        c.id,
        c.codec,
        c.codec_id,
        c.title,
        c.language,
        c.duration,
        c.bitrate,
        locale,
      )
  }
}

///|
fn tr_timecode_value(
  t : @moodiainfo.TimecodeTrack,
  key : String,
  locale : Locale,
) -> String? {
  match key {
    "StartTimecode" => tr_timecode(t)
    "TimecodeDropFrame" =>
      match t.flags {
        Some(f) => Some(tr_bool_text((f & 1) != 0))
        None => None
      }
    "StartFrame" => t.start_frame.map(fn(v) { v.to_string() })
    "Timescale" => t.timescale.map(fn(v) { v.to_string() })
    "FrameDuration" => t.frame_duration.map(fn(v) { v.to_string() })
    "FrameCount" => t.frame_count.map(fn(v) { v.to_string() })
    _ =>
      tr_track_common(
        key,
        t.id,
        t.codec,
        t.codec_id,
        t.title,
        t.language,
        t.duration,
        t.bitrate,
        locale,
      )
  }
}

///|
/// 章节列表项字段。
fn tr_chapter_item_value(
  index : Int32,
  chapter : @moodiainfo.Chapter,
  key : String,
) -> String? {
  match key {
    "Index" => Some(index.to_string())
    "Title" => chapter.title
    "Start" => chapter.start.seconds().bind(tr_clock)
    "StartMs" =>
      chapter.start.seconds().bind(tr_rat_ms).map(fn(v) { v.to_string() })
    "End" => chapter.end.bind(fn(d) { d.seconds() }).bind(tr_clock)
    "EndMs" =>
      chapter.end
      .bind(fn(d) { d.seconds() })
      .bind(tr_rat_ms)
      .map(fn(v) { v.to_string() })
    _ => None
  }
}
