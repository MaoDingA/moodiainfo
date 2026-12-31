///|
/// 轻量 XML 读取（本包私有，纯 MoonBit）：只取伴生元数据 XML 用得上的部分——
/// 标签的本地名（小写，去命名空间前缀）、属性（实体已解码）、直接文本、子元素。
/// 跳过声明、注释、DOCTYPE、CDATA 与处理指令；结构坏掉（标签没闭合、属性引号没闭合）时整体返回 `None`。

///|
priv struct XmlElement {
  name : String
  attrs : Array[(String, String)]
  text : String
  children : Array[XmlElement]
}

///|
/// 读游标。
priv struct XmlCursor {
  src : String
  mut pos : Int32
}

///|
/// 解析整段 XML，返回根元素；没有根元素或结构坏掉 → None。
fn xml_parse(text : String) -> XmlElement? {
  let cursor : XmlCursor = { src: text, pos: 0, }
  xml_skip_prolog(cursor)
  let n = cursor.src.length()
  if cursor.pos >= n || cursor.src[cursor.pos] != '<' {
    return None
  }
  xml_read_element(cursor)
}

///|
/// 从 `pos` 起是否以 `needle` 开头。
fn xml_peek(cursor : XmlCursor, needle : String) -> Bool {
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
/// 从 `pos` 起找 `needle`，返回相对偏移；没有 → None。
fn xml_find_from(cursor : XmlCursor, needle : String) -> Int32? {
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
/// 跳到 `end` 之后；找不到就跳到末尾。
fn xml_skip_until(cursor : XmlCursor, end : String) -> Unit {
  match xml_find_from(cursor, end) {
    Some(k) => cursor.pos += k + end.length()
    None => cursor.pos = cursor.src.length()
  }
}

///|
/// 跳过空白、声明、注释、DOCTYPE 与根元素外的杂散文本，停在第一个普通标签 `<` 上。
fn xml_skip_prolog(cursor : XmlCursor) -> Unit {
  let n = cursor.src.length()
  while cursor.pos < n {
    let ch = cursor.src[cursor.pos]
    if ch is (' ' | '\n' | '\r' | '\t' | 0xFEFF) {
      cursor.pos += 1
    } else if ch == '<' {
      if xml_peek(cursor, "<?") {
        xml_skip_until(cursor, "?>")
      } else if xml_peek(cursor, "<!--") {
        xml_skip_until(cursor, "-->")
      } else if xml_peek(cursor, "<!") {
        xml_skip_until(cursor, ">")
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
/// 标签名 / 属性名字符：字母、数字、`_` `-` `:` `.`。
fn xml_is_name_char(code : UInt16) -> Bool {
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
/// 读一个名字（到空白 / `>` / `/` / `=` 为止）。
fn xml_read_name(cursor : XmlCursor) -> String {
  let start = cursor.pos
  let n = cursor.src.length()
  while cursor.pos < n && xml_is_name_char(cursor.src[cursor.pos]) {
    cursor.pos += 1
  }
  cursor.src[start:cursor.pos].to_owned()
}

///|
/// 去命名空间前缀并转小写：`ascmhl:hashlist` → `hashlist`。
fn xml_local_name(name : String) -> String {
  let lower = name.to_lower()
  match cam_find_char(lower, ':') {
    Some(idx) => lower[idx + 1:].to_owned()
    None => lower
  }
}

///|
/// 读属性列表；结束时 `pos` 停在 `>` 或 `/>` 的 `/` 上。引号没闭合 → None。
fn xml_read_attrs(cursor : XmlCursor) -> Array[(String, String)]? {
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
    let name = xml_read_name(cursor)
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
        xml_decode_entities(raw)
      } else {
        let start = cursor.pos
        while cursor.pos < n &&
              !(cursor.src[cursor.pos] is (' ' | '\n' | '\r' | '\t' | '>' | '/')) {
          cursor.pos += 1
        }
        xml_decode_entities(cursor.src[start:cursor.pos].to_owned())
      }
    } else {
      ""
    }
    attrs.push((xml_local_name(name), value))
  }
  Some(attrs)
}

///|
/// 读一个元素（`pos` 指向 `<`）。子元素坏掉 → 整体 None。
fn xml_read_element(cursor : XmlCursor) -> XmlElement? {
  let n = cursor.src.length()
  cursor.pos += 1
  let raw_name = xml_read_name(cursor)
  if raw_name is "" {
    return None
  }
  let name = xml_local_name(raw_name)
  let attrs = match xml_read_attrs(cursor) {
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
      if xml_peek(cursor, "</") {
        cursor.pos += 2
        ignore(xml_read_name(cursor))
        xml_skip_until(cursor, ">")
        closed = true
      } else if xml_peek(cursor, "<!--") {
        xml_skip_until(cursor, "-->")
      } else if xml_peek(cursor, "<![CDATA[") {
        let start = cursor.pos + 9
        xml_skip_until(cursor, "]]>")
        let end_at = cursor.pos - 3
        if end_at >= start {
          text.write_string(cursor.src[start:end_at].to_owned())
        }
      } else if xml_peek(cursor, "<?") {
        xml_skip_until(cursor, "?>")
      } else if xml_peek(cursor, "<!") {
        xml_skip_until(cursor, ">")
      } else {
        let child = match xml_read_element(cursor) {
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
        xml_decode_entities(cursor.src[start:cursor.pos].to_owned()),
      )
    }
  }
  if !closed {
    return None
  }
  Some({ name, attrs, text: text.to_string().trim().to_owned(), children, })
}

///|
/// 实体解码：`&amp;` `&lt;` `&gt;` `&quot;` `&apos;` `&#NNN;` `&#xHH;`；不认识的实体原样保留。
fn xml_decode_entities(text : String) -> String {
  if cam_find_char(text, '&') is None {
    return text
  }
  let n = text.length()
  let out = StringBuilder()
  let mut i = 0
  while i < n {
    let ch = text[i]
    if ch == '&' {
      let start = i
      let mut j = i + 1
      while j < n && text[j] != ';' && j - start <= 12 {
        j += 1
      }
      if j < n && text[j] == ';' {
        let name = text[start + 1:j].to_owned()
        match xml_entity_to_text(name) {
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
fn xml_entity_to_text(name : String) -> String? {
  match name {
    "amp" => Some("&")
    "lt" => Some("<")
    "gt" => Some(">")
    "quot" => Some("\"")
    "apos" => Some("'")
    _ =>
      if name.has_prefix("#x") || name.has_prefix("#X") {
        match cam_parse_hex_u32(name[2:].to_owned()) {
          Some(code) => xml_code_to_string(code)
          None => None
        }
      } else if name.has_prefix("#") {
        match cam_parse_int32(name[1:].to_owned()) {
          Some(code) => xml_code_to_string(code)
          None => None
        }
      } else {
        None
      }
  }
}

///|
/// 码点 → 单字符字符串；不是合法字符 → None。
fn xml_code_to_string(code : Int32) -> String? {
  match code.to_char() {
    Some(c) => Some(c.to_string())
    None => None
  }
}

///|
/// 十六进制文本 → Unicode 码点（Int32）；非法或超出 0x10FFFF → None。
fn cam_parse_hex_u32(text : String) -> Int32? {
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
