///|
/// 相机字段文本值的解析：整数、十进制精确有理数、`a/b` 分数、带单位的帧率 / 焦距 / 光圈 / 色温 / 快门。
/// 全部按文本原值精确转换，不经过浮点；解析不了的返回 `None`，不猜。

///|
/// 空值占位符：空串、`-`、`--`、`n/a`、`na`、`(empty)`、`—`。
fn cam_is_placeholder(value : String) -> Bool {
  let t = value.trim().to_lower()
  t is ("" | "-" | "--" | "n/a" | "na" | "(empty)" | "—" | "?")
}

///|
/// 严格的十进制非负整数文本 → UInt64（至少一位数字；空串、非数字、溢出 → None）。
fn cam_parse_uint64(text : String) -> UInt64? {
  let n = text.length()
  if n == 0 || n > 20 {
    return None
  }
  let mut acc : UInt64 = 0UL
  for i in 0..<n {
    let ch = text[i]
    if ch < '0' || ch > '9' {
      return None
    }
    let digit = (ch - '0').to_uint64()
    if acc > (0xFFFFFFFFFFFFFFFFUL - digit) / 10UL {
      return None
    }
    acc = acc * 10UL + digit
  }
  Some(acc)
}

///|
/// 十进制整数文本 → Int64（允许前置 `-` / `+` 与千分位逗号）；非法或溢出 → None。
fn cam_parse_int64(text : String) -> Int64? {
  let cleaned = text.replace_all(old=",", new="").trim().to_owned()
  let n = cleaned.length()
  if n == 0 {
    return None
  }
  let mut start = 0
  let mut negative = false
  match cleaned.get_char(0) {
    Some('-') => {
      negative = true
      start = 1
    }
    Some('+') => start = 1
    _ => ()
  }
  if start >= n {
    return None
  }
  let mag = match cam_parse_uint64(cleaned[start:].to_owned()) {
    Some(m) => m
    None => return None
  }
  let two_pow_63 : UInt64 = 9223372036854775808UL
  if negative {
    if mag > two_pow_63 {
      None
    } else if mag == two_pow_63 {
      Some(-9223372036854775808L)
    } else {
      Some(-mag.reinterpret_as_int64())
    }
  } else if mag >= two_pow_63 {
    None
  } else {
    Some(mag.reinterpret_as_int64())
  }
}

///|
/// 十进制整数文本 → Int32；超出 Int32 范围 → None。
fn cam_parse_int32(text : String) -> Int32? {
  match cam_parse_int64(text) {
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
/// 10 的 k 次幂（Int64），k 在 0..=18。
fn cam_pow10(k : Int32) -> Int64 {
  let mut p = 1L
  for _ in 0..<k {
    p = p * 10L
  }
  p
}

///|
/// 十进制文本 → 精确有理数：`"24.7"` → `247/10`，`"-3"` → `-3/1`。小数位超过 15 位或溢出 → None。
fn cam_decimal_to_rational(text : String) -> @moodiainfo.Rational? {
  let n = text.length()
  if n == 0 {
    return None
  }
  let mut start = 0
  let mut negative = false
  match text.get_char(0) {
    Some('-') => {
      negative = true
      start = 1
    }
    Some('+') => start = 1
    _ => ()
  }
  let body = text[start:].to_owned()
  let bn = body.length()
  if bn == 0 {
    return None
  }
  let dot = cam_find_char(body, '.')
  match dot {
    None =>
      match cam_parse_uint64(body) {
        Some(mag) =>
          cam_rational_from_magnitude(negative, mag.reinterpret_as_int64(), 1L)
        None => None
      }
    Some(idx) => {
      let int_part = body[:idx].to_owned()
      let frac_part = body[idx + 1:].to_owned()
      let k = frac_part.length()
      if k == 0 || k > 15 {
        return None
      }
      let int_mag = if int_part is "" {
        0UL
      } else {
        match cam_parse_uint64(int_part) {
          Some(m) => m
          None => return None
        }
      }
      let frac_mag = match cam_parse_uint64(frac_part) {
        Some(m) => m
        None => return None
      }
      let scale = cam_pow10(k)
      if int_mag > 1000000000000000000UL {
        return None
      }
      let int_v = int_mag.reinterpret_as_int64()
      if int_v >
        (9223372036854775807L - frac_mag.reinterpret_as_int64()) / scale {
        return None
      }
      let num = int_v * scale + frac_mag.reinterpret_as_int64()
      cam_rational_from_magnitude(negative, num, scale)
    }
  }
}

///|
/// 由绝对值分子与正分母建有理数，符号单独处理（Int64 最小值取负会溢出）。
fn cam_rational_from_magnitude(
  negative : Bool,
  magnitude : Int64,
  den : Int64,
) -> @moodiainfo.Rational? {
  if den <= 0 {
    None
  } else if negative {
    @moodiainfo.Rational::make(num=-magnitude, den~)
  } else {
    @moodiainfo.Rational::make(num=magnitude, den~)
  }
}

///|
/// 在串里找第一个字符；没有 → None。
fn cam_find_char(text : String, target : UInt16) -> Int32? {
  let n = text.length()
  for i in 0..<n {
    if text[i] == target {
      return Some(i)
    }
  }
  None
}

///|
/// 去掉尾部单位：字母、空格、`°`、`/s`（`"23.98p"` → `"23.98"`，`"180°"` → `"180"`，`"1/48 s"` → `"1/48"`）。
fn cam_strip_trailing_units(text : String) -> String {
  let s = text.trim()
  let mut end = s.length()
  while end > 0 {
    let ch = s[end - 1]
    let is_unit = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      ch == ' ' ||
      ch == '°' ||
      ch == 0xB0
    if is_unit {
      end = end - 1
    } else {
      break
    }
  }
  s[:end].trim().to_owned()
}

///|
/// 分数或十进制文本 → 有理数：`"24000/1001"`、`"23.98"`、`"25"`；`"1/0"`、`"abc"`、`"1/"` → None。
fn cam_parse_rational(text : String) -> @moodiainfo.Rational? {
  let body = cam_strip_trailing_units(text)
  if body is "" {
    return None
  }
  match cam_find_char(body, '/') {
    None => cam_decimal_to_rational(body)
    Some(idx) =>
      if cam_find_char(body[idx + 1:].to_owned(), '/') is Some(_) {
        None
      } else {
        let num = match cam_parse_int64(body[:idx].to_owned()) {
          Some(v) => v
          None => return None
        }
        let den = match cam_parse_int64(body[idx + 1:].to_owned()) {
          Some(v) => v
          None => return None
        }
        @moodiainfo.Rational::make(num~, den~)
      }
  }
}

///|
/// 帧率文本：`"23.98"` / `"29.97p"` / `"50i"` / `"24000/1001"` / `"25 fps"` → 有理数（十进制按原值精确转分数）。
fn cam_parse_fps(text : String) -> @moodiainfo.Rational? {
  let body = cam_strip_trailing_units(text)
  cam_parse_rational(body)
}

///|
/// 焦距文本：`"32 mm"` / `"24.7mm"` / `"35"` → 毫米有理数。
fn cam_parse_focal_length(text : String) -> @moodiainfo.Rational? {
  cam_parse_rational(text)
}

///|
/// 光圈文本：`"T2.8"` / `"f/2.8"` / `"F4"` / `"1.78"` → 有理数；`"T"` / `"f"` 前缀与斜杠剥掉。
fn cam_parse_fnumber(text : String) -> @moodiainfo.Rational? {
  let mut body = text.trim().to_owned()
  while !(body is "") {
    let head = body[0]
    let is_prefix = head == 't' ||
      head == 'T' ||
      head == 'f' ||
      head == 'F' ||
      head == '/' ||
      head == ' '
    if is_prefix {
      body = body[1:].to_owned()
    } else {
      break
    }
  }
  if body is "" {
    return None
  }
  cam_parse_rational(body)
}

///|
/// ISO / 曝光指数文本：`"800"` / `"ISO 800"` / `"800 ISO"` / `"12,800"` → Int32。
fn cam_parse_iso(text : String) -> Int32? {
  let body = cam_strip_words(text, ["iso", "ei", "exposure index", "index"])
  cam_parse_int32(body)
}

///|
/// 色温文本：`"5600K"` / `"5600 K"` / `"3200"` / `"D56"`（后者不是数字 → None）→ 开尔文 Int32。
fn cam_parse_kelvin(text : String) -> Int32? {
  let body = cam_strip_words(text, ["kelvin", "k"])
  cam_parse_int32(body)
}

///|
/// 快门速度文本：`"1/48"` / `"1/50 s"` / `"0.5"` → 秒的有理数。
fn cam_parse_shutter_speed(text : String) -> @moodiainfo.Rational? {
  let body = cam_strip_words(text, ["sec", "s"])
  cam_parse_rational(body)
}

///|
/// 快门角度文本：`"180"` / `"172.8"` / `"180°"` / `"180 deg"` → 度的有理数。
fn cam_parse_shutter_angle(text : String) -> @moodiainfo.Rational? {
  let body = cam_strip_words(text, ["degrees", "degree", "deg"])
  cam_parse_rational(body)
}

///|
/// 去掉开头 / 结尾出现的给定词（大小写无关的整个词；结尾的单位可紧贴数字，如 `5600K`），再去首尾空白。
fn cam_strip_words(text : String, words : Array[String]) -> String {
  let mut body = text.trim().to_owned()
  let mut changed = true
  while changed {
    changed = false
    for word in words {
      if body is "" {
        break
      }
      let lower = body.to_lower()
      if lower.has_prefix(word) {
        let rest = body[word.length():].to_owned()
        if rest is "" || rest[0] is (' ' | '/' | ',' | ';' | ':') {
          body = rest.trim_start().to_owned()
          changed = true
        }
      }
      if !(body is "") {
        let lower2 = body.to_lower()
        if lower2.has_suffix(word) {
          let head = body[:body.length() - word.length()].to_owned()
          if !(head is "") {
            body = head.trim_end().to_owned()
            changed = true
          }
        }
      }
    }
  }
  body.trim().to_owned()
}

///|
/// 厂商名归一：认得出的厂商名（大小写无关的词首）写成固定大小写，其余原样保留。
fn cam_normalize_vendor(value : String) -> String {
  let t = value.trim().to_owned()
  let lower = t.to_lower()
  let known : Array[(String, String)] = [
    ("sony", "Sony"),
    ("arri", "ARRI"),
    ("red", "RED"),
    ("canon", "Canon"),
    ("blackmagic", "Blackmagic"),
    ("panasonic", "Panasonic"),
    ("dji", "DJI"),
    ("apple", "Apple"),
  ]
  for pair in known {
    if lower.has_prefix(pair.0) {
      let rest = lower[pair.0.length():].to_owned()
      if rest is "" || rest is [' ' | '-' | ',' | '.' | '/' | '0'..<='9', ..] {
        return pair.1
      }
    }
  }
  t
}
