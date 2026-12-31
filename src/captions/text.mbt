///|
/// 文本辅助（包内私有）：去 BOM、分行、时间轴解析、标签剥离、实体解码、字节解码。

///|
/// 一个 UTF-16 码点在串里占几个单元（代理对 2，其余 1）。
fn cap_char_width(code : UInt16) -> Int32 {
  if code >= 0xD800 && code <= 0xDBFF {
    2
  } else {
    1
  }
}

///|
/// 去掉开头的 UTF-8 BOM（U+FEFF）。
fn cap_strip_bom(text : String) -> String {
  if text.has_prefix("\u{FEFF}") {
    text[1:].to_owned()
  } else {
    text
  }
}

///|
/// 分行：CRLF / LF / 孤立 CR 都当换行。
fn cap_split_lines(text : String) -> Array[String] {
  let out : Array[String] = []
  let current = StringBuilder()
  let n = text.length()
  let mut i = 0
  while i < n {
    let ch = text[i]
    if ch == '\r' {
      if i + 1 < n && text[i + 1] == '\n' {
        i += 1
      }
      out.push(current.to_string())
      current.reset()
      i += 1
    } else if ch == '\n' {
      out.push(current.to_string())
      current.reset()
      i += 1
    } else {
      let width = cap_char_width(ch)
      match text.get_char(i) {
        Some(c) => current.write_char(c)
        None => ()
      }
      i += width
    }
  }
  out.push(current.to_string())
  out
}

///|
fn cap_trim(text : String) -> String {
  text.trim().to_owned()
}

///|
/// 整个串是十进制数字（至少一位）。
fn cap_is_digits(text : String) -> Bool {
  let t = text.trim()
  if t is "" {
    return false
  }
  for ch in t {
    if !(ch is ('0'..<='9')) {
      return false
    }
  }
  true
}

///|
/// 十进制非负整数 → Int64；空、非数字、超 18 位 → None。
fn cap_parse_int64_strict(text : String) -> Int64? {
  if !cap_is_digits(text) || text.length() > 18 {
    return None
  }
  let mut v : Int64 = 0L
  for ch in text.trim() {
    v = v * 10L + (ch.to_int() - 48).to_int64()
  }
  Some(v)
}

///|
/// 十进制非负整数 → Int32；超出 Int32 → None。
fn cap_parse_int32(text : String) -> Int32? {
  match cap_parse_int64_strict(text) {
    Some(v) => if v > 2147483647L { None } else { Some(v.to_int()) }
    None => None
  }
}

///|
/// 按 `sep` 切一次。
fn cap_split_once(text : String, sep : Char) -> (String, String)? {
  let n = text.length()
  let mut i = 0
  while i < n {
    match text.get_char(i) {
      Some(c) =>
        if c == sep {
          return Some((text[:i].to_owned(), text[i + 1:].to_owned()))
        } else {
          i += cap_char_width(text[i])
        }
      None => ()
    }
  }
  None
}

///|
/// 字幕时间轴 `HH:MM:SS,mmm` / `HH:MM:SS.mmm` / `MM:SS.mmm`（分隔符 `,` 或 `.` 都认）→ 毫秒。
/// 时 / 分 / 秒按位数原样读，小数部分 1–3 位按位放大到毫秒（`12` → 120ms）；位数不对或非数字 → None。
fn cap_parse_clock_ms(text : String) -> Int64? {
  let t = cap_trim(text)
  let colon_parts = t.split(":").collect()
  if colon_parts.length() < 2 || colon_parts.length() > 3 {
    return None
  }
  let last = colon_parts[colon_parts.length() - 1].to_owned()
  let (sec_text, frac_text) = match cap_split_once(last, ',') {
    Some(pair) => pair
    None =>
      match cap_split_once(last, '.') {
        Some(pair) => pair
        None => (last, "")
      }
  }
  let frac_digits = frac_text.length()
  if frac_digits > 3 {
    return None
  }
  let mut ms_frac : Int64 = 0L
  for ch in frac_text {
    if !(ch is ('0'..<='9')) {
      return None
    }
    ms_frac = ms_frac * 10L + (ch.to_int() - 48).to_int64()
  }
  for _ in frac_digits..<3 {
    ms_frac *= 10L
  }
  let mut total : Int64 = 0L
  for part in colon_parts[:colon_parts.length() - 1] {
    let v = match cap_parse_int64_strict(part.to_owned()) {
      Some(value) => value
      None => return None
    }
    if v > 9223372036854775L {
      return None
    }
    total = total * 60L + v
  }
  let sec = match cap_parse_int64_strict(sec_text) {
    Some(value) => value
    None => return None
  }
  Some((total * 60L + sec) * 1000L + ms_frac)
}

///|
/// ASS / SSA 时间 `H:MM:SS.cc`（厘秒）→ 毫秒，整数十倍精确；位数不对 → None。
fn cap_parse_ass_time_ms(text : String) -> Int64? {
  let t = cap_trim(text)
  let colon_parts = t.split(":").collect()
  if colon_parts.length() != 3 {
    return None
  }
  let (sec_text, cs_text) = match
    cap_split_once(colon_parts[2].to_owned(), '.') {
    Some(pair) => pair
    None => return None
  }
  if cs_text.length() != 2 {
    return None
  }
  let h = match cap_parse_int64_strict(colon_parts[0].to_owned()) {
    Some(v) => v
    None => return None
  }
  let m = match cap_parse_int64_strict(colon_parts[1].to_owned()) {
    Some(v) => v
    None => return None
  }
  let s = match cap_parse_int64_strict(sec_text) {
    Some(v) => v
    None => return None
  }
  let cs = match cap_parse_int64_strict(cs_text) {
    Some(v) => v
    None => return None
  }
  Some(((h * 60L + m) * 60L + s) * 1000L + cs * 10L)
}

///|
/// 实体解码：`&amp;` `&lt;` `&gt;` `&quot;` `&apos;` `&#NNN;` `&#xHH;`；不认识的原样保留。
fn cap_decode_entities(text : String) -> String {
  if cap_find_char(text, '&') is None {
    return text
  }
  let n = text.length()
  let out = StringBuilder()
  let mut i = 0
  while i < n {
    if text[i] == '&' {
      let start = i
      let mut j = i + 1
      while j < n && text[j] != ';' && j - start <= 12 {
        j += 1
      }
      if j < n && text[j] == ';' {
        let name = text[start + 1:j].to_owned()
        match cap_entity_to_text(name) {
          Some(decoded) => {
            out.write_string(decoded)
            i = j + 1
          }
          None => {
            out.write_char('&')
            i += 1
          }
        }
      } else {
        out.write_char('&')
        i += 1
      }
    } else {
      match text.get_char(i) {
        Some(c) => {
          out.write_char(c)
          i += cap_char_width(text[i])
        }
        None => i += 1
      }
    }
  }
  out.to_string()
}

///|
fn cap_entity_to_text(name : String) -> String? {
  match name {
    "amp" => Some("&")
    "lt" => Some("<")
    "gt" => Some(">")
    "quot" => Some("\"")
    "apos" => Some("'")
    "nbsp" => Some("\u{00A0}")
    _ =>
      if name.has_prefix("#x") || name.has_prefix("#X") {
        match cap_parse_hex(name[2:].to_owned()) {
          Some(code) => cap_code_to_string(code)
          None => None
        }
      } else if name.has_prefix("#") {
        match cap_parse_int64_strict(name[1:].to_owned()) {
          Some(code) => cap_code_to_string(code.to_int())
          None => None
        }
      } else {
        None
      }
  }
}

///|
fn cap_code_to_string(code : Int32) -> String? {
  match code.to_char() {
    Some(c) => Some(c.to_string())
    None => None
  }
}

///|
fn cap_parse_hex(text : String) -> Int32? {
  let n = text.length()
  if n == 0 || n > 6 {
    return None
  }
  let mut acc = 0
  for i in 0..<n {
    let ch = text[i]
    let digit = if ch >= '0' && ch <= '9' {
      ch - '0'
    } else if ch >= 'a' && ch <= 'f' {
      ch - 'a' + 10
    } else if ch >= 'A' && ch <= 'F' {
      ch - 'A' + 10
    } else {
      return None
    }
    acc = acc * 16 + digit.to_int()
  }
  Some(acc)
}

///|
fn cap_find_char(text : String, target : UInt16) -> Int32? {
  cap_find_char_from(text, 0, target)
}

///|
fn cap_find_char_from(text : String, from : Int32, target : UInt16) -> Int32? {
  let n = text.length()
  let mut i = from
  while i < n {
    if text[i] == target {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// 剥掉所有 `<…>` 标签（`<i>`、`<font face=…>`、`<c.cls>`、`<00:00:01.000>`、`<v 名字>` …），再解实体；
/// 每行剥完去首尾空白。标签没闭合时余下部分原样保留。
fn cap_strip_tags(text : String) -> String {
  if cap_find_char(text, '<') is None {
    return cap_decode_entities(text)
  }
  let out_per_line : Array[String] = []
  for line in cap_split_lines(text) {
    let n = line.length()
    let out = StringBuilder()
    let mut i = 0
    while i < n {
      if line[i] == '<' {
        match cap_find_char_from(line, i + 1, '>') {
          Some(close) => i = close + 1
          None => {
            out.write_char('<')
            i += 1
          }
        }
      } else {
        match line.get_char(i) {
          Some(c) => {
            out.write_char(c)
            i += cap_char_width(line[i])
          }
          None => i += 1
        }
      }
    }
    out_per_line.push(cap_decode_entities(out.to_string()).trim().to_owned())
  }
  out_per_line.join("\n")
}

///|
/// 字节 → 文本：`FF FE` 开头按 UTF-16LE、`FE FF` 按 UTF-16BE，其余按 UTF-8。
fn cap_decode_bytes(bytes : Bytes) -> String {
  let n = bytes.length()
  if n >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE {
    cap_decode_utf16(bytes, little=true)
  } else if n >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF {
    cap_decode_utf16(bytes, little=false)
  } else {
    @utf8.decode_lossy(bytes)
  }
}

///|
/// 读一个 UTF-16 单元。
fn cap_utf16_unit(bytes : Bytes, at : Int32, little~ : Bool) -> UInt16 {
  if little {
    ((bytes[at + 1].to_uint() << 8) | bytes[at].to_uint()).to_uint16()
  } else {
    ((bytes[at].to_uint() << 8) | bytes[at + 1].to_uint()).to_uint16()
  }
}

///|
/// UTF-16 解码（跳过 BOM），代理对合成一个码点；孤立代理按替换字符输出。
fn cap_decode_utf16(bytes : Bytes, little~ : Bool) -> String {
  let out = StringBuilder()
  let n = bytes.length()
  let mut i = 2
  while i + 1 < n {
    let unit = cap_utf16_unit(bytes, i, little~)
    i += 2
    if unit >= 0xD800 && unit <= 0xDBFF && i + 1 < n {
      let low = cap_utf16_unit(bytes, i, little~)
      if low >= 0xDC00 && low <= 0xDFFF {
        i += 2
        let code = 0x10000 +
          ((unit.to_int() - 0xD800) << 10) +
          (low.to_int() - 0xDC00)
        match code.to_char() {
          Some(c) => out.write_char(c)
          None => ()
        }
        continue
      }
    }
    match unit.to_int().to_char() {
      Some(c) => out.write_char(c)
      None => ()
    }
  }
  out.to_string()
}

///|
/// 有理数秒 → 毫秒，四舍五入到最近毫秒（恰好一半远离零）。
fn cap_rational_to_ms(value : @moodiainfo.Rational) -> Int64 {
  let num = value.num * 1000L
  let den = value.den
  if den <= 0 {
    return 0L
  }
  let q = num / den
  let twice = 2L * (num % den)
  if twice >= den {
    q + 1L
  } else if twice <= -den {
    q - 1L
  } else {
    q
  }
}
