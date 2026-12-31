///|
/// 有理数运算与时间文本解析（包内私有）：`Rational` 本身只存值，加减 / 倒数 / 比较在这里补。

///|
/// 有理数加法（交叉相乘后约分）。
fn tl_rat_add(
  a : @moodiainfo.Rational,
  b : @moodiainfo.Rational,
) -> @moodiainfo.Rational? {
  @moodiainfo.Rational::make(
    num=a.num * b.den + b.num * a.den,
    den=a.den * b.den,
  )
}

///|
/// 有理数减法。
fn tl_rat_sub(
  a : @moodiainfo.Rational,
  b : @moodiainfo.Rational,
) -> @moodiainfo.Rational? {
  @moodiainfo.Rational::make(
    num=a.num * b.den - b.num * a.den,
    den=a.den * b.den,
  )
}

///|
/// 有理数比较：`a < b` → -1，相等 → 0，`a > b` → 1。
fn tl_rat_compare(a : @moodiainfo.Rational, b : @moodiainfo.Rational) -> Int32 {
  let left = a.num * b.den
  let right = b.num * a.den
  if left < right {
    -1
  } else if left > right {
    1
  } else {
    0
  }
}

///|
/// 倒数：`1001/24000` → `24000/1001`；零没有倒数。
fn tl_rat_reciprocal(a : @moodiainfo.Rational) -> @moodiainfo.Rational? {
  if a.num == 0 {
    None
  } else {
    @moodiainfo.Rational::make(num=a.den, den=a.num)
  }
}

///|
/// 严格十进制非负整数 → Int64；空、非数字、超 18 位 → None。
fn tl_parse_uint64(text : String) -> Int64? {
  let t = text.trim()
  if t is "" || t.length() > 18 {
    return None
  }
  for ch in t {
    if !(ch is ('0'..<='9')) {
      return None
    }
  }
  let mut v = 0L
  for ch in t {
    v = v * 10L + (ch.to_int() - 48).to_int64()
  }
  Some(v)
}

///|
/// 带符号十进制整数 → Int64。
fn tl_parse_int64(text : String) -> Int64? {
  let t = text.trim().to_owned()
  if t is "" {
    return None
  }
  if t.has_prefix("-") {
    match tl_parse_uint64(t[1:].to_owned()) {
      Some(mag) => Some(-mag)
      None => None
    }
  } else if t.has_prefix("+") {
    tl_parse_uint64(t[1:].to_owned())
  } else {
    tl_parse_uint64(t)
  }
}

///|
/// 十进制文本（可带小数）→ 精确有理数：`"10.5"` → `21/2`。
fn tl_parse_decimal(text : String) -> @moodiainfo.Rational? {
  let t = text.trim().to_owned()
  let negative = t.has_prefix("-")
  let body = if negative || t.has_prefix("+") { t[1:].to_owned() } else { t }
  match tl_find_char(body, '.') {
    None =>
      match tl_parse_uint64(body) {
        Some(v) =>
          @moodiainfo.Rational::make(num=if negative { -v } else { v }, den=1L)
        None => None
      }
    Some(dot) => {
      let int_part = body[:dot].to_owned()
      let frac_part = body[dot + 1:].to_owned()
      let k = frac_part.length()
      if k == 0 || k > 15 {
        return None
      }
      let int_v = if int_part is "" {
        0L
      } else {
        match tl_parse_uint64(int_part) {
          Some(v) => v
          None => return None
        }
      }
      let frac_v = match tl_parse_uint64(frac_part) {
        Some(v) => v
        None => return None
      }
      let mut scale = 1L
      for _ in 0..<k {
        scale *= 10L
      }
      let num = int_v * scale + frac_v
      @moodiainfo.Rational::make(
        num=if negative { -num } else { num },
        den=scale,
      )
    }
  }
}

///|
fn tl_find_char(text : String, target : UInt16) -> Int32? {
  let n = text.length()
  for i in 0..<n {
    if text[i] == target {
      return Some(i)
    }
  }
  None
}

///|
/// FCPXML 有理数秒：`"1001/24000s"`、`"10s"`、`"0s"`、`"1/2s"`；也接受不带 `s` 的 `"10"` / `"10.5"`。
fn tl_parse_rational_seconds(text : String) -> @moodiainfo.Rational? {
  let t = text.trim().to_owned()
  let body = if t.has_suffix("s") || t.has_suffix("S") {
    t[:t.length() - 1].to_owned()
  } else {
    t
  }
  if body is "" {
    return None
  }
  match tl_find_char(body, '/') {
    None => tl_parse_decimal(body)
    Some(idx) =>
      if tl_find_char(body[idx + 1:].to_owned(), '/') is Some(_) {
        None
      } else {
        let num = match tl_parse_int64(body[:idx].to_owned()) {
          Some(v) => v
          None => return None
        }
        let den = match tl_parse_int64(body[idx + 1:].to_owned()) {
          Some(v) => v
          None => return None
        }
        @moodiainfo.Rational::make(num~, den~)
      }
  }
}

///|
/// 帧数 → 秒：`frames / fps`。
fn tl_frames_to_seconds(
  frames : Int64,
  fps : @moodiainfo.Rational,
) -> @moodiainfo.Rational? {
  @moodiainfo.Rational::make(num=frames * fps.den, den=fps.num)
}

///|
/// 帧率四舍五入到最近的整数（时间码的标称帧率：`24000/1001` → 24，`30000/1001` → 30，`25` → 25）。
fn tl_nominal_fps(fps : @moodiainfo.Rational) -> Int64? {
  // (num * 2 + den) / (den * 2) 对正数四舍五入
  let twice = 2L * fps.num + fps.den
  let den2 = 2L * fps.den
  if den2 == 0 {
    None
  } else {
    Some(twice / den2)
  }
}

///|
/// 时间码文本 `HH:MM:SS:FF`（NDF）或 `HH:MM:SS;FF`（DF）→ (秒, 是否丢帧)。
/// NDF：帧数 = ((h*60+m)*60+s) * 标称帧率 + ff，秒 = 帧数 / fps。
/// DF（丢帧时间码，29.97 / 59.94）：按标准丢帧规则把时间码还原成实际帧数再除以 fps——
/// 每分钟丢 `标称/15` 帧（30 → 2，60 → 4），整十分钟不丢。
fn tl_timecode_to_seconds(
  text : String,
  fps : @moodiainfo.Rational,
) -> (@moodiainfo.Rational, Bool)? {
  let t = text.trim().to_owned()
  let drop_frame = tl_find_char(t, ';') is Some(_)
  let parts : Array[String] = if drop_frame {
    let pieces = t.split(";").collect()
    if pieces.length() != 2 {
      return None
    }
    let head = pieces[0].to_owned().split(":").collect()
    if head.length() != 3 {
      return None
    }
    [
      head[0].to_owned(),
      head[1].to_owned(),
      head[2].to_owned(),
      pieces[1].to_owned(),
    ]
  } else {
    let out : Array[String] = []
    for piece in t.split(":") {
      out.push(piece.to_owned())
    }
    out
  }
  if parts.length() != 4 {
    return None
  }
  let h = match tl_parse_uint64(parts[0]) {
    Some(v) => v
    None => return None
  }
  let m = match tl_parse_uint64(parts[1]) {
    Some(v) => v
    None => return None
  }
  let s = match tl_parse_uint64(parts[2]) {
    Some(v) => v
    None => return None
  }
  let ff = match tl_parse_uint64(parts[3]) {
    Some(v) => v
    None => return None
  }
  let nominal = match tl_nominal_fps(fps) {
    Some(v) => v
    None => return None
  }
  if nominal <= 0 || ff >= nominal {
    return None
  }
  let frames = if drop_frame {
    tl_drop_frame_count(h, m, s, ff, nominal)
  } else {
    ((h * 60L + m) * 60L + s) * nominal + ff
  }
  let seconds = match tl_frames_to_seconds(frames, fps) {
    Some(r) => r
    None => return None
  }
  Some((seconds, drop_frame))
}

///|
/// 丢帧时间码 → 实际帧数（见 `tl_timecode_to_seconds` 的说明）。
fn tl_drop_frame_count(
  h : Int64,
  m : Int64,
  s : Int64,
  ff : Int64,
  nominal : Int64,
) -> Int64 {
  let drop = nominal / 15L
  let total_minutes = h * 60L + m
  let blocks = total_minutes / 10L
  let rest = total_minutes % 10L
  // 每个 10 分钟块：10*60*nominal - 9*drop；块内第 0 分钟满额，第 1–9 分钟各少 drop
  let per_block = nominal * 600L - 9L * drop
  let minutes_frames = blocks * per_block +
    (if rest == 0L {
      0L
    } else {
      nominal * 60L + (rest - 1L) * (nominal * 60L - drop)
    })
  let (sec_frames, ff_adj) = if rest != 0L && ff < drop {
    // 这种标号在丢帧时间码里不存在；按最近的合法标号（丢帧后的第一个）算
    (s * nominal, 0L)
  } else if rest != 0L {
    (s * nominal, ff - drop)
  } else {
    (s * nominal, ff)
  }
  minutes_frames + sec_frames + ff_adj
}

///|
/// 整数文本 → Int32。
fn tl_parse_int32(text : String) -> Int32? {
  match tl_parse_int64(text) {
    Some(v) =>
      if v < -2147483648L || v > 2147483647L {
        None
      } else {
        Some(v.to_int())
      }
    None => None
  }
}

///|
/// 属性 / 文本解析成布尔：`"0"` / `"false"`（大小写无关）为 false，其余非空为 true，空为 None。
fn tl_parse_bool(text : String) -> Bool? {
  let t = text.trim().to_lower()
  if t is "" {
    None
  } else {
    Some(!(t is ("0" | "false" | "no")))
  }
}
