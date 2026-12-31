///|
/// 轻量 XML 读取（包内私有，纯 MoonBit，供 MHL 清单解析用）：标签本地名（小写、去命名空间前缀）、属性（实体已解码）、
/// 直接文本、子元素。跳过声明 / 注释 / DOCTYPE / CDATA / 处理指令；结构坏掉时整体返回 `None`。

///|
priv struct XmlElement {
  name : String
  attrs : Array[(String, String)]
  text : String
  children : Array[XmlElement]
}

///|
priv struct XmlCursor {
  src : String
  mut pos : Int32
}

///|
/// 按属性名（大小写无关）取属性值。
fn XmlElement::attr(self : XmlElement, name : String) -> String? {
  let lower = name.to_lower()
  for pair in self.attrs {
    if pair.0 == lower {
      return Some(pair.1)
    }
  }
  None
}

///|
/// 第一个同名直接子元素。
fn XmlElement::child(self : XmlElement, name : String) -> XmlElement? {
  for c in self.children {
    if c.name == name {
      return Some(c)
    }
  }
  None
}

///|
/// 子元素 `<name>` 的去空白文本；没有该子元素或文本为空 → None。
fn XmlElement::child_text(self : XmlElement, name : String) -> String? {
  match self.child(name) {
    Some(c) => if c.text is "" { None } else { Some(c.text) }
    None => None
  }
}

///|
/// 解析整段 XML，返回根元素；没有根元素或结构坏掉 → None。
fn mhl_x_parse(text : String) -> XmlElement? {
  let cursor : XmlCursor = { src: text, pos: 0, }
  mhl_x_skip_prolog(cursor)
  let n = cursor.src.length()
  if cursor.pos >= n || cursor.src[cursor.pos] != '<' {
    return None
  }
  mhl_x_read_element(cursor)
}

///|
fn mhl_x_peek(cursor : XmlCursor, needle : String) -> Bool {
  let m = needle.length()
  if cursor.pos + m > cursor.src.length() {
    return false
  }
  for k in 0..<m {
    if cursor.src[cursor.pos + k] != needle[k] {
      return false
    }
  }
  true
}

///|
fn mhl_x_find_from(cursor : XmlCursor, needle : String) -> Int32? {
  let n = cursor.src.length()
  let m = needle.length()
  let mut i = cursor.pos
  while i + m <= n {
    let mut ok = true
    for k in 0..<m {
      if cursor.src[i + k] != needle[k] {
        ok = false
        break
      }
    }
    if ok {
      return Some(i - cursor.pos)
    }
    i += 1
  }
  None
}

///|
fn mhl_x_skip_until(cursor : XmlCursor, end : String) -> Unit {
  match mhl_x_find_from(cursor, end) {
    Some(k) => cursor.pos += k + end.length()
    None => cursor.pos = cursor.src.length()
  }
}

///|
fn mhl_x_skip_prolog(cursor : XmlCursor) -> Unit {
  let n = cursor.src.length()
  while cursor.pos < n {
    let ch = cursor.src[cursor.pos]
    if ch is (' ' | '\n' | '\r' | '\t' | 0xFEFF) {
      cursor.pos += 1
    } else if ch == '<' {
      if mhl_x_peek(cursor, "<?") {
        mhl_x_skip_until(cursor, "?>")
      } else if mhl_x_peek(cursor, "<!--") {
        mhl_x_skip_until(cursor, "-->")
      } else if mhl_x_peek(cursor, "<!") {
        mhl_x_skip_until(cursor, ">")
      } else {
        return
      }
    } else {
      while cursor.pos < n && cursor.src[cursor.pos] != '<' {
        cursor.pos += 1
      }
    }
  }
}

///|
fn mhl_x_is_name_char(code : UInt16) -> Bool {
  (code >= 'a' && code <= 'z') ||
  (code >= 'A' && code <= 'Z') ||
  (code >= '0' && code <= '9') ||
  code == '_' ||
  code == '-' ||
  code == ':' ||
  code == '.' ||
  code >= 0x80
}

///|
fn mhl_x_read_name(cursor : XmlCursor) -> String {
  let start = cursor.pos
  let n = cursor.src.length()
  while cursor.pos < n && mhl_x_is_name_char(cursor.src[cursor.pos]) {
    cursor.pos += 1
  }
  cursor.src[start:cursor.pos].to_owned()
}

///|
/// 去命名空间前缀并转小写。
fn mhl_x_local_name(name : String) -> String {
  let lower = name.to_lower()
  match mhl_find_char(lower, ':') {
    Some(idx) => lower[idx + 1:].to_owned()
    None => lower
  }
}

///|
/// 读属性列表；结束时 `pos` 停在 `>` 或 `/>` 的 `/` 上。引号没闭合 → None。
fn mhl_x_read_attrs(cursor : XmlCursor) -> Array[(String, String)]? {
  let attrs : Array[(String, String)] = []
  let n = cursor.src.length()
  while cursor.pos < n {
    let ch = cursor.src[cursor.pos]
    if ch is (' ' | '\n' | '\r' | '\t') {
      cursor.pos += 1
      continue
    }
    if ch == '>' || ch == '/' {
      return Some(attrs)
    }
    let name = mhl_x_read_name(cursor)
    if name is "" {
      cursor.pos += 1
      continue
    }
    while cursor.pos < n && cursor.src[cursor.pos] is (' ' | '\n' | '\r' | '\t') {
      cursor.pos += 1
    }
    let value = if cursor.pos < n && cursor.src[cursor.pos] == '=' {
      cursor.pos += 1
      while cursor.pos < n &&
            cursor.src[cursor.pos] is (' ' | '\n' | '\r' | '\t') {
        cursor.pos += 1
      }
      if cursor.pos < n && cursor.src[cursor.pos] is ('"' | '\'') {
        let quote = cursor.src[cursor.pos]
        cursor.pos += 1
        let start = cursor.pos
        while cursor.pos < n && cursor.src[cursor.pos] != quote {
          cursor.pos += 1
        }
        if cursor.pos >= n {
          return None
        }
        let raw = cursor.src[start:cursor.pos].to_owned()
        cursor.pos += 1
        mhl_x_decode_entities(raw)
      } else {
        let start = cursor.pos
        while cursor.pos < n &&
              !(cursor.src[cursor.pos] is (' ' | '\n' | '\r' | '\t' | '>' | '/')) {
          cursor.pos += 1
        }
        mhl_x_decode_entities(cursor.src[start:cursor.pos].to_owned())
      }
    } else {
      ""
    }
    attrs.push((mhl_x_local_name(name), value))
  }
  Some(attrs)
}

///|
/// 读一个元素（`pos` 指向 `<`）。子元素坏掉 → 整体 None。
fn mhl_x_read_element(cursor : XmlCursor) -> XmlElement? {
  let n = cursor.src.length()
  cursor.pos += 1
  let raw_name = mhl_x_read_name(cursor)
  if raw_name is "" {
    return None
  }
  let name = mhl_x_local_name(raw_name)
  let attrs = match mhl_x_read_attrs(cursor) {
    Some(list) => list
    None => return None
  }
  let mut self_closing = false
  if cursor.pos < n && cursor.src[cursor.pos] == '/' {
    self_closing = true
    cursor.pos += 1
  }
  if cursor.pos >= n || cursor.src[cursor.pos] != '>' {
    return None
  }
  cursor.pos += 1
  let children : Array[XmlElement] = []
  let text = StringBuilder()
  let mut closed = self_closing
  while cursor.pos < n && !closed {
    if cursor.src[cursor.pos] == '<' {
      if mhl_x_peek(cursor, "</") {
        cursor.pos += 2
        ignore(mhl_x_read_name(cursor))
        mhl_x_skip_until(cursor, ">")
        closed = true
      } else if mhl_x_peek(cursor, "<!--") {
        mhl_x_skip_until(cursor, "-->")
      } else if mhl_x_peek(cursor, "<![CDATA[") {
        let start = cursor.pos + 9
        mhl_x_skip_until(cursor, "]]>")
        let end_at = cursor.pos - 3
        if end_at >= start {
          text.write_string(cursor.src[start:end_at].to_owned())
        }
      } else if mhl_x_peek(cursor, "<?") {
        mhl_x_skip_until(cursor, "?>")
      } else if mhl_x_peek(cursor, "<!") {
        mhl_x_skip_until(cursor, ">")
      } else {
        let child = match mhl_x_read_element(cursor) {
          Some(element) => element
          None => return None
        }
        children.push(child)
      }
    } else {
      let start = cursor.pos
      while cursor.pos < n && cursor.src[cursor.pos] != '<' {
        cursor.pos += 1
      }
      text.write_string(
        mhl_x_decode_entities(cursor.src[start:cursor.pos].to_owned()),
      )
    }
  }
  if !closed {
    return None
  }
  Some({ name, attrs, text: text.to_string().trim().to_owned(), children, })
}

///|
/// 实体解码：`&amp;` `&lt;` `&gt;` `&quot;` `&apos;` `&#NNN;` `&#xHH;`；不认识的原样保留。
fn mhl_x_decode_entities(text : String) -> String {
  if mhl_find_char(text, '&') is None {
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
        match mhl_x_entity_to_text(name) {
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
          i += if c.to_int() >= 0x10000 { 2 } else { 1 }
        }
        None => i += 1
      }
    }
  }
  out.to_string()
}

///|
fn mhl_x_entity_to_text(name : String) -> String? {
  match name {
    "amp" => Some("&")
    "lt" => Some("<")
    "gt" => Some(">")
    "quot" => Some("\"")
    "apos" => Some("'")
    _ =>
      if name.has_prefix("#x") || name.has_prefix("#X") {
        let hex = name[2:].to_owned()
        let mut acc = 0
        let mut ok = !(hex is "")
        for i in 0..<hex.length() {
          let ch = hex[i]
          let digit = if ch >= '0' && ch <= '9' {
            ch - '0'
          } else if ch >= 'a' && ch <= 'f' {
            ch - 'a' + 10
          } else if ch >= 'A' && ch <= 'F' {
            ch - 'A' + 10
          } else {
            ok = false
            0
          }
          acc = acc * 16 + digit.to_int()
        }
        if ok {
          match acc.to_char() {
            Some(c) => Some(c.to_string())
            None => None
          }
        } else {
          None
        }
      } else if name.has_prefix("#") {
        match mhl_parse_int32(name[1:].to_owned()) {
          Some(code) =>
            match code.to_char() {
              Some(c) => Some(c.to_string())
              None => None
            }
          None => None
        }
      } else {
        None
      }
  }
}

///|
fn mhl_find_char(text : String, target : UInt16) -> Int32? {
  let n = text.length()
  for i in 0..<n {
    if text[i] == target {
      return Some(i)
    }
  }
  None
}

///|
/// 带符号十进制整数 → Int64；空、非数字、超 18 位 → None。
fn mhl_parse_int64(text : String) -> Int64? {
  let t = text.trim().to_owned()
  if t is "" {
    return None
  }
  if t.has_prefix("-") {
    match mhl_parse_uint64(t[1:].to_owned()) {
      Some(mag) => Some(-mag)
      None => None
    }
  } else if t.has_prefix("+") {
    mhl_parse_uint64(t[1:].to_owned())
  } else {
    mhl_parse_uint64(t)
  }
}

///|
fn mhl_parse_uint64(text : String) -> Int64? {
  if !mhl_is_digits(text) || text.length() > 18 {
    return None
  }
  let mut v = 0L
  for ch in text.trim() {
    v = v * 10L + (ch.to_int() - 48).to_int64()
  }
  Some(v)
}

///|
fn mhl_is_digits(text : String) -> Bool {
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
/// 整数文本 → Int32；超出 Int32 → None。
fn mhl_parse_int32(text : String) -> Int32? {
  match mhl_parse_int64(text) {
    Some(v) =>
      if v < -2147483648L || v > 2147483647L {
        None
      } else {
        Some(v.to_int())
      }
    None => None
  }
}
