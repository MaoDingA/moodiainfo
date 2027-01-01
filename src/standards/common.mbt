///|
/// 六类轨道的只读视图（从 `Report.tracks` 按出现顺序挑出来，不改任何值）。
priv struct Facts {
  videos : Array[@moodiainfo.VideoTrack]
  audios : Array[@moodiainfo.AudioTrack]
  subtitles : Array[@moodiainfo.SubtitleTrack]
  datas : Array[@moodiainfo.DataTrack]
  timecodes : Array[@moodiainfo.TimecodeTrack]
  chapters : Array[@moodiainfo.ChapterTrack]
}

///|
fn std_facts(report : @moodiainfo.Report) -> Facts {
  let f : Facts = {
    videos: [],
    audios: [],
    subtitles: [],
    datas: [],
    timecodes: [],
    chapters: [],
  }
  for track in report.tracks {
    match track {
      Video(v) => f.videos.push(v)
      Audio(a) => f.audios.push(a)
      Subtitle(s) => f.subtitles.push(s)
      Data(d) => f.datas.push(d)
      Timecode(t) => f.timecodes.push(t)
      Chapter(c) => f.chapters.push(c)
    }
  }
  f
}

// ────────────────────────── 数值格式化 ──────────────────────────

///|
fn std_abs_i64(v : Int64) -> Int64 {
  if v < 0 {
    -v
  } else {
    v
  }
}

///|
fn std_i32(v : Int32) -> String {
  v.to_string()
}

///|
fn std_i64(v : Int64) -> String {
  v.to_string()
}

///|
fn std_opt_i32(v : Int32?) -> String? {
  match v {
    Some(x) => Some(x.to_string())
    None => None
  }
}

///|
fn std_opt_i64(v : Int64?) -> String? {
  match v {
    Some(x) => Some(x.to_string())
    None => None
  }
}

///|
/// 有理数文本 `num/den`（已约分、分母为正）。分母为 1 时就是整数文本。
fn std_rat_text(r : @moodiainfo.Rational) -> String {
  if r.den == 1L {
    r.num.to_string()
  } else {
    "\{r.num}/\{r.den}"
  }
}

///|
fn std_pow10(k : Int32) -> Int64 {
  let mut p = 1L
  for _ in 0..<k {
    p = p * 10L
  }
  p
}

///|
/// 受检乘法：`a * b` 超出 Int64 → None。
fn std_mul_checked(a : Int64, b : Int64) -> Int64? {
  if a == 0L || b == 0L {
    Some(0L)
  } else if std_abs_i64(a) > 9223372036854775807L / std_abs_i64(b) {
    None
  } else {
    Some(a * b)
  }
}

///|
/// 分母里的因子 2 / 5 个数，以及去掉 2、5 后的剩余；剩余为 1 就是有限小数。
fn std_den_shape(den : Int64) -> (Int32, Int32, Int64) {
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
/// 有理数 → 十进制文本：分母只含 2、5 时给精确有限小数（最多 12 位）；否则四舍五入到 `places` 位（默认 6）。
/// 整数不带小数点；负数带 `-`。
fn std_rat_decimal(r : @moodiainfo.Rational, places~ : Int32 = 6) -> String {
  let (twos, fives, rest) = std_den_shape(r.den)
  let k = if rest == 1L {
    let needed = if twos > fives { twos } else { fives }
    if needed > 12 {
      places
    } else {
      needed
    }
  } else {
    places
  }
  // 分子 × 10^k 可能超出 Int64：溢出就少取一位，直到放得下
  let mut digits = k
  let negative = r.num < 0L
  let mut scaled = std_mul_checked(std_abs_i64(r.num), std_pow10(digits))
  while scaled is None && digits > 0 {
    digits -= 1
    scaled = std_mul_checked(std_abs_i64(r.num), std_pow10(digits))
  }
  let scale = std_pow10(digits)
  let num = scaled.unwrap_or(0L)
  let q = num / r.den
  let rem = num % r.den
  let rounded = if rem * 2L >= r.den { q + 1L } else { q }
  let k = digits
  let sign = if negative { "-" } else { "" }
  if k == 0 {
    "\{sign}\{rounded}"
  } else {
    let int_part = rounded / scale
    let frac_part = rounded % scale
    let mut frac = frac_part.to_string()
    while frac.length() < k {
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
  }
}

///|
/// `Duration` → 秒的有理数。
fn std_dur_seconds(d : @moodiainfo.Duration) -> @moodiainfo.Rational? {
  d.seconds()
}

///|
/// 非负有理数秒 → ISO 8601 时长 `P[n]D T[n]H[n]M[n]S`（`xs:duration`）：秒以下有小数时精确到有限小数位；
/// 分母含 2、5 以外因子时四舍五入到 9 位（纳秒精度）。零 → `PT0S`。负数 → `None`。
fn std_xs_duration(r : @moodiainfo.Rational) -> String? {
  if r.num < 0L {
    return None
  }
  let (twos, fives, rest) = std_den_shape(r.den)
  let k = if rest == 1L {
    let needed = if twos > fives { twos } else { fives }
    if needed > 9 {
      9
    } else {
      needed
    }
  } else {
    9
  }
  // 分子 × 10^k 可能超出 Int64：溢出就少取一位，直到放得下
  let mut digits = k
  let mut scaled = std_mul_checked(r.num, std_pow10(digits))
  while scaled is None && digits > 0 {
    digits -= 1
    scaled = std_mul_checked(r.num, std_pow10(digits))
  }
  let scale = std_pow10(digits)
  let k = digits
  let total = scaled.unwrap_or(0L) / r.den
  let rem = scaled.unwrap_or(0L) % r.den
  // 四舍五入后的总 tick 数（每秒 10^k 个）；进位自然滚到上一单位
  let mut ticks = if rem * 2L >= r.den { total + 1L } else { total }
  let day_ticks = 86400L * scale
  let days = ticks / day_ticks
  ticks = ticks % day_ticks
  let hour_ticks = 3600L * scale
  let hours = ticks / hour_ticks
  let mut rest = ticks % hour_ticks
  let minute_ticks = 60L * scale
  let minutes = rest / minute_ticks
  rest = rest % minute_ticks
  let seconds_int = rest / scale
  let seconds_frac = rest % scale
  let out = StringBuilder()
  out.write_string("P")
  if days > 0L {
    out.write_string("\{days}D")
  }
  if hours > 0L ||
    minutes > 0L ||
    seconds_int > 0L ||
    seconds_frac > 0L ||
    days == 0L {
    out.write_string("T")
  }
  if hours > 0L {
    out.write_string("\{hours}H")
  }
  if minutes > 0L {
    out.write_string("\{minutes}M")
  }
  if seconds_int > 0L ||
    seconds_frac > 0L ||
    (days == 0L && hours == 0L && minutes == 0L) {
    out.write_string("\{seconds_int}")
    if seconds_frac > 0L {
      let mut frac = seconds_frac.to_string()
      while frac.length() < k {
        frac = "0" + frac
      }
      while frac.length() > 1 && frac[frac.length() - 1] == '0' {
        frac = frac[:frac.length() - 1].to_owned()
      }
      out.write_string(".\{frac}")
    }
    out.write_string("S")
  }
  Some(out.to_string())
}

///|
/// 非负有理数秒 → `HH:MM:SS.mmm`（四舍五入到毫秒；负数 → `None`）。
fn std_clock(r : @moodiainfo.Rational) -> String? {
  if r.num < 0L {
    return None
  }
  let ms_total = std_mul_checked(r.num, 1000L).unwrap_or(9223372036854775807L)
  let q = ms_total / r.den
  let rem = ms_total % r.den
  let ms = if rem * 2L >= r.den { q + 1L } else { q }
  let hours = ms / 3600000L
  let minutes = ms % 3600000L / 60000L
  let seconds = ms % 60000L / 1000L
  let millis = ms % 1000L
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
  Some("\{two(hours)}:\{two(minutes)}:\{two(seconds)}.\{three(millis)}")
}

///|
/// Unix 秒（UTC）→ `YYYY-MM-DDThh:mm:ssZ`（整数算术，无时区、无闰秒处理；负值按同算法外推）。
fn std_iso8601(secs : Int64) -> String {
  // 向下取整的天数
  let days = if secs >= 0L { secs / 86400L } else { (secs - 86399L) / 86400L }
  let secs_of_day = secs - days * 86400L
  let (y, m, d) = std_civil_from_days(days)
  let hh = secs_of_day / 3600L
  let mm = secs_of_day % 3600L / 60L
  let ss = secs_of_day % 60L
  let two = fn(v : Int64) -> String {
    if v < 10L {
      "0\{v}"
    } else {
      v.to_string()
    }
  }
  "\{y.to_string()}-\{two(m)}-\{two(d)}T\{two(hh)}:\{two(mm)}:\{two(ss)}Z"
}

///|
/// 公历日期天数（1970-01-01 为 0）→ (年, 月, 日)，Howard Hinnant 的 `civil_from_days` 整数算法。
fn std_civil_from_days(z_in : Int64) -> (Int64, Int64, Int64) {
  let z = z_in + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y0 = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m0 = mp + (if mp < 10L { 3L } else { -9L })
  let y = if m0 <= 2L { y0 + 1L } else { y0 }
  (y, m0, d)
}

///|
fn std_gcd(a : Int64, b : Int64) -> Int64 {
  let mut x = std_abs_i64(a)
  let mut y = std_abs_i64(b)
  while y != 0L {
    let t = x % y
    x = y
    y = t
  }
  x
}

///|
/// 视频轨有没有可写出的尺寸：`width` / `height` 是非可选 `Int32`，0 表示没读到，不能当事实写出。
fn std_has_size(v : @moodiainfo.VideoTrack) -> Bool {
  v.width > 0 && v.height > 0
}

///|
/// 宽高比 `w:h`（按最大公约数约分，如 1920×1080 → `16:9`）；任一为 0 → `None`。
fn std_aspect_ratio(width : Int32, height : Int32) -> String? {
  if width <= 0 || height <= 0 {
    return None
  }
  let g = std_gcd(width.to_int64(), height.to_int64())
  if g == 0L {
    None
  } else {
    Some("\{width.to_int64() / g}:\{height.to_int64() / g}")
  }
}

///|
/// `tmcd` 轨的时间码 `HH:MM:SS:FF`（丢帧标志置位时用 `;`）：`timescale / frame_duration` 是帧率，
/// 标称帧率取最近整数；起始帧按标称帧率拆成时分秒帧。缺字段 → `None`。
fn std_tmcd_timecode(t : @moodiainfo.TimecodeTrack) -> String? {
  let start = match t.start_frame {
    Some(v) => v
    None => return None
  }
  let timescale = match t.timescale {
    Some(v) => v
    None => return None
  }
  let frame_duration = match t.frame_duration {
    Some(v) => v
    None => return None
  }
  if timescale <= 0L || frame_duration <= 0 || start < 0 {
    return None
  }
  // 标称帧率 = round(timescale / frame_duration)
  let nominal = (2L * timescale + frame_duration.to_int64()) /
    (2L * frame_duration.to_int64())
  if nominal <= 0L {
    return None
  }
  let total = start.to_int64()
  let frame = total % nominal
  let seconds = total / nominal
  let drop = match t.flags {
    Some(f) => (f & 1) != 0
    None => false
  }
  let sep = if drop { ";" } else { ":" }
  let two = fn(v : Int64) -> String {
    if v < 10L {
      "0\{v}"
    } else {
      v.to_string()
    }
  }
  Some(
    "\{two(seconds / 3600L)}:\{two((seconds % 3600L) / 60L)}:\{two(seconds % 60L)}\{sep}\{two(frame)}",
  )
}

///|
/// ITU-T H.273 表 2（colour primaries）码 → 规范简称（与 ffprobe 的 color_primaries 同名）。
/// 0 / 3 / 13..21 / 23 保留、2 unspecified（整数条目已写 2，不再起名）、表外 → None。
fn std_color_primaries_name(code : Int32) -> String? {
  match code {
    1 => Some("bt709")
    4 => Some("bt470m")
    5 => Some("bt470bg")
    6 => Some("smpte170m")
    7 => Some("smpte240m")
    8 => Some("film")
    9 => Some("bt2020")
    10 => Some("smpte428-1")
    11 => Some("smpte431-2")
    12 => Some("smpte432-1")
    22 => Some("ebu3213")
    _ => None
  }
}

///|
/// ITU-T H.273 表 3（transfer characteristics）码 → 规范简称（与 ffprobe 的 color_transfer 同名）。
fn std_color_transfer_name(code : Int32) -> String? {
  match code {
    1 => Some("bt709")
    4 => Some("bt470m")
    5 => Some("bt470bg")
    6 => Some("smpte170m")
    7 => Some("smpte240m")
    8 => Some("linear")
    9 => Some("log100")
    10 => Some("log316")
    11 => Some("iec61966-2-4")
    12 => Some("bt1361e")
    13 => Some("iec61966-2-1")
    14 => Some("bt2020-10")
    15 => Some("bt2020-12")
    16 => Some("smpte2084")
    17 => Some("smpte428-1")
    18 => Some("arib-std-b67")
    _ => None
  }
}

///|
/// ITU-T H.273 表 4（matrix coefficients）码 → 规范简称（与 ffprobe 的 color_space 同名）。
fn std_color_matrix_name(code : Int32) -> String? {
  match code {
    0 => Some("gbr")
    1 => Some("bt709")
    4 => Some("fcc")
    5 => Some("bt470bg")
    6 => Some("smpte170m")
    7 => Some("smpte240m")
    8 => Some("ycgco")
    9 => Some("bt2020nc")
    10 => Some("bt2020c")
    11 => Some("smpte2085")
    12 => Some("chroma-derived-nc")
    13 => Some("chroma-derived-c")
    14 => Some("ictcp")
    _ => None
  }
}

///|
/// 色彩范围：full / limited（H.273 的 video_full_range_flag）
fn std_color_range_name(full_range : Bool) -> String {
  if full_range {
    "full"
  } else {
    "limited"
  }
}

///|
/// 把色彩四元组的名称分发给四个写入器（名称在 H.273 表内才给；`range` 只在 full_range 存在时给）。
fn std_color_names_each(
  c : @moodiainfo.ColorInfo,
  write_primaries : (String?) -> Unit,
  write_transfer : (String?) -> Unit,
  write_matrix : (String?) -> Unit,
  write_range : (String) -> Unit,
) -> Unit {
  write_primaries(c.primaries.bind(std_color_primaries_name))
  write_transfer(c.transfer.bind(std_color_transfer_name))
  write_matrix(c.matrix.bind(std_color_matrix_name))
  match c.full_range {
    Some(full) => write_range(std_color_range_name(full))
    None => ()
  }
}

///|
/// MPEG-7 的色彩注释：`<!-- color primaries: bt2020 (H.273 9); color transfer: smpte2084 (H.273 16); ... -->`。
/// 表外码写 `code 200`；一个事实都没有 → 不写。
fn std_color_comment(w : XmlWriter, color : @moodiainfo.ColorInfo?) -> Unit {
  let c = match color {
    None => return
    Some(c) => c
  }
  let parts : Array[String] = []
  let item = fn(
    label : String,
    code : Int32?,
    name : (Int32) -> String?,
  ) -> Unit {
    match code {
      None => ()
      Some(v) =>
        match name(v) {
          Some(n) => parts.push("\{label}: \{n} (H.273 \{v})")
          None => parts.push("\{label}: code \{v} (H.273)")
        }
    }
  }
  item("color primaries", c.primaries, std_color_primaries_name)
  item("color transfer", c.transfer, std_color_transfer_name)
  item("color matrix", c.matrix, std_color_matrix_name)
  match c.full_range {
    Some(full) => parts.push("color range: \{std_color_range_name(full)}")
    None => ()
  }
  if parts.is_empty() {
    return
  }
  w.comment(parts.join("; "))
}

// ────────────────────────── schema 1.2 / 1.3 新事实 ──────────────────────────

///|
/// 报告里 1.2 / 1.3 新增的可选事实，按值型分组；`None` 不进表（渲染时整个元素省略，不补默认值）。
/// 标签是各标准 technicalAttribute / annotation 的 `typeLabel` 文案，六标准共用同一套，便于跨标准对账。
priv struct StdNewFacts {
  ints : Array[(String, Int64)]
  strs : Array[(String, String)]
  bools : Array[(String, Bool)]
}

///|
fn std_nf_new() -> StdNewFacts {
  { ints: [], strs: [], bools: [], }
}

///|
fn StdNewFacts::add_i64(
  self : StdNewFacts,
  label~ : String,
  v : Int64?,
) -> Unit {
  match v {
    Some(x) => self.ints.push((label, x))
    None => ()
  }
}

///|
fn StdNewFacts::add_str(
  self : StdNewFacts,
  label~ : String,
  v : String?,
) -> Unit {
  match v {
    Some(x) => self.strs.push((label, x))
    None => ()
  }
}

///|
fn StdNewFacts::add_bool(
  self : StdNewFacts,
  label~ : String,
  v : Bool?,
) -> Unit {
  match v {
    Some(x) => self.bools.push((label, x))
    None => ()
  }
}

///|
/// 容器级：版本、四尺寸、码率模式
fn std_nf_container(report : @moodiainfo.Report) -> StdNewFacts {
  let f = std_nf_new()
  f.add_str(label="container version", report.container_version)
  f.add_i64(label="header size (bytes)", report.header_size)
  f.add_i64(label="data size (bytes)", report.data_size)
  f.add_i64(label="footer size (bytes)", report.footer_size)
  f.add_i64(label="stream size (bytes)", report.stream_size)
  f.add_str(label="bitrate mode", report.bitrate_mode)
  f
}

///|
/// 视频轨：尺寸、码率模式、标志、参考帧、矩阵、CABAC
fn std_nf_video(v : @moodiainfo.VideoTrack) -> StdNewFacts {
  let f = std_nf_new()
  f.add_i64(label="stream size (bytes)", v.stream_size)
  f.add_str(label="bitrate mode", v.bitrate_mode)
  f.add_bool(label="default track", v.default)
  f.add_bool(label="forced", v.forced)
  f.add_i64(
    label="alternate group",
    v.alternate_group.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(
    label="reference frames",
    v.ref_frames.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_bool(label="default quantizer matrix", v.matrix_default)
  f.add_i64(label="VBV buffer size (bytes)", v.vbv_buffer_size)
  f.add_i64(
    label="MPEG-2 GOP length (pictures between two I, incl. first)",
    v.mpeg2_gop_length.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_bool(label="MPEG-2 B frames present", v.mpeg2_b_frames)
  f.add_i64(
    label="stored width (coded, before cropping)",
    v.stored_width.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(
    label="stored height (coded, before cropping)",
    v.stored_height.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_str(label="MXF essence wrapping", v.mxf_wrapping)
  f.add_i64(
    label="first packet order (MPEG-PS)",
    v.first_packet_order.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_bool(label="CABAC", v.cabac)
  f
}

///|
/// 音频轨：尺寸、码率模式、标志、AC-3 / MPEG 音频 / AAC 编码参数、每帧采样数、编码器
fn std_nf_audio(a : @moodiainfo.AudioTrack) -> StdNewFacts {
  let f = std_nf_new()
  f.add_i64(label="stream size (bytes)", a.stream_size)
  f.add_str(label="bitrate mode", a.bitrate_mode)
  f.add_bool(label="default track", a.default)
  f.add_i64(
    label="alternate group",
    a.alternate_group.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(label="AC-3 acmod", a.ac3_acmod.bind(fn(x) { Some(x.to_int64()) }))
  f.add_bool(label="AC-3 lfeon", a.ac3_lfeon)
  f.add_i64(label="AC-3 bsid", a.ac3_bsid.bind(fn(x) { Some(x.to_int64()) }))
  f.add_i64(
    label="MPEG audio version",
    a.mp3_version.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(
    label="MPEG audio layer",
    a.mp3_layer.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(
    label="AAC profile",
    a.aac_profile.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(
    label="AAC object type",
    a.aac_object_type.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_bool(label="SBR", a.sbr)
  f.add_i64(
    label="samples per frame",
    a.samples_per_frame.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_i64(
    label="block alignment (bytes)",
    a.block_align.bind(fn(x) { Some(x.to_int64()) }),
  )
  f.add_str(label="encoder", a.encoder)
  f.add_str(label="AC-3 service kind", a.ac3_service_kind)
  f.add_str(label="MXF essence wrapping", a.mxf_wrapping)
  f.add_i64(
    label="first packet order (MPEG-PS)",
    a.first_packet_order.bind(fn(x) { Some(x.to_int64()) }),
  )
  f
}
