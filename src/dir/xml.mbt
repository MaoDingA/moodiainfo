///|
// xml.mbt — 最小、有界的 XML 文本抽取（纯 MoonBit，供 P2 / XDCAM 的 XML 元数据用）。
//   输入字节先按严格 UTF-8 解码（非法 → None）；只扫前 max_bytes 个 UTF-16 码元、深度 ≤ max_depth、元素 ≤ max_nodes。
//   一次线性扫描、显式栈、无递归；每个循环分支都前进。跳过声明 / 注释 / DOCTYPE / 处理指令；CDATA 当文本。
//   记录每个元素的本地名（去命名空间前缀）、属性、直接文本（解码实体后 trim）、深度，按出现顺序（前序）输出。
//   实体：只解码 `&amp; &lt; &gt; &quot; &apos;` 与数字引用（≤ 0x10FFFF 且非代理项）；其它命名实体原样保留。
//   坏结构（闭合名不符）→ 停在该处，stop_reason = "mismatch"；到尾未闭合 → truncated = true。

///|
#derive(Debug, Eq)
pub(all) struct XmlLimits {
  max_bytes : Int32
  max_depth : Int32
  max_nodes : Int32
}

///|
/// 默认上限：1 MiB / 64 层 / 10000 个元素
pub fn XmlLimits::default() -> XmlLimits {
  { max_bytes: 1048576, max_depth: 64, max_nodes: 10000, }
}

///|
/// 输入字节硬上限（超过直接拒，不部分解析）
let xml_input_hard_cap : Int32 = 16777216

///|
/// 单个名字 / 属性值 / 文本的最大码元数（超出截断到上限并记 stop_reason = "max_text"）
let xml_text_cap : Int32 = 65536

///|
#derive(Debug, Eq)
pub(all) struct XmlElement {
  /// 本地名（去命名空间前缀）
  name : String
  /// 属性（按出现顺序，值已解码实体）
  attrs : Array[(String, String)]
  /// 直接文本（实体已解码、首尾空白已 trim；只有子元素时为空串）
  text : String
  /// 深度（根 = 0）
  depth : Int32
}

///|
#derive(Debug, Eq)
pub(all) struct XmlSummary {
  /// 元素（前序）
  elements : Array[XmlElement]
  /// 文本被截断 / 到尾未闭合
  truncated : Bool
  /// 停因：`max_bytes` / `max_depth` / `max_nodes` / `max_text` / `mismatch` / `truncated`
  stop_reason : String?
}

///|
priv struct XmlBuild {
  name : String
  attrs : Array[(String, String)]
  mut text : String
  depth : Int32
}

///|
/// 解析 XML：空输入 / 非法 UTF-8 / 超硬上限 → None；其它按上限与结构停因返回摘要
pub fn parse_xml(
  bytes : Bytes,
  limits~ : XmlLimits = XmlLimits::default(),
) -> XmlSummary? {
  if bytes.length() == 0 || bytes.length() > xml_input_hard_cap {
    return None
  }
  let decoded = @utf8.decode(bytes, ignore_bom=true) catch { _ => return None }
  let mut stop : String? = None
  let mut text = decoded
  if text.length() > limits.max_bytes {
    text = text[0:limits.max_bytes].to_owned()
    // 不在代理对中间截断
    if text.length() > 0 {
      let last = text[text.length() - 1].to_int()
      if last >= 0xD800 && last <= 0xDBFF {
        text = text[0:text.length() - 1].to_owned()
      }
    }
    stop = Some("max_bytes")
  }
  let out : Array[XmlBuild] = []
  let stack : Array[Int32] = [] // 打开元素在 out 里的下标
  let n = text.length()
  let mut p = 0
  let mut truncated = stop is Some(_)
  let mut bad_text = false
  while p < n {
    if stack.length() == 0 && out.length() > 0 && text[p].to_int() != 0x3C {
      // 根元素之后的尾随内容：只有空白允许
      if xml_is_space(text[p].to_int()) {
        p += 1
        continue
      }
      stop = Some("trailing")
      break
    }
    if text[p].to_int() == 0x3C {
      // '<'
      let nx = if p + 1 < n { text[p + 1].to_int() } else { -1 }
      if nx == 0x3F {
        // <? ... ?>
        let e = xml_find(text, "?>", p + 2)
        if e < 0 {
          truncated = true
          stop = Some("truncated")
          break
        }
        p = e + 2
        continue
      }
      if nx == 0x21 {
        // <! 注释 / DOCTYPE / CDATA
        if xml_has_at(text, p, "<!--") {
          let e = xml_find(text, "-->", p + 4)
          if e < 0 {
            truncated = true
            stop = Some("truncated")
            break
          }
          p = e + 3
          continue
        }
        if xml_has_at(text, p, "<![CDATA[") {
          let e = xml_find(text, "]]>", p + 9)
          if e < 0 {
            truncated = true
            stop = Some("truncated")
            break
          }
          if stack.length() > 0 {
            if !xml_append_text(
                out[stack[stack.length() - 1]],
                text[p + 9:e].to_owned(),
              ) {
              bad_text = true
            }
          }
          p = e + 3
          continue
        }
        if xml_has_at(text, p, "<!DOCTYPE") {
          // 跳到 '>'；内部子集 [ ... ] 里的 '>' 不算
          let mut q = p + 9
          let mut depth = 0
          let mut closed = false
          while q < n {
            let c = text[q].to_int()
            if c == 0x5B {
              depth += 1
            } else if c == 0x5D {
              depth -= 1
            } else if c == 0x3E && depth <= 0 {
              closed = true
              break
            }
            q += 1
          }
          if !closed {
            truncated = true
            stop = Some("truncated")
            break
          }
          p = q + 1
          continue
        }
        // 不认识的 <!：按坏结构停
        stop = Some("mismatch")
        break
      }
      if nx == 0x2F {
        // '</' 闭合
        let (name, q) = xml_read_name(text, p + 2)
        if name.length() == 0 {
          stop = Some("mismatch")
          break
        }
        let mut r = q
        while r < n && xml_is_space(text[r].to_int()) {
          r += 1
        }
        if r >= n || text[r].to_int() != 0x3E || stack.length() == 0 {
          stop = Some("mismatch")
          break
        }
        let top = stack[stack.length() - 1]
        if out[top].name != name {
          stop = Some("mismatch")
          break
        }
        ignore(stack.pop())
        p = r + 1
        continue
      }
      // 开始标签
      let (name, q) = xml_read_name(text, p + 1)
      if name.length() == 0 {
        stop = Some("mismatch")
        break
      }
      if out.length() >= limits.max_nodes {
        stop = Some("max_nodes")
        break
      }
      if stack.length() >= limits.max_depth {
        stop = Some("max_depth")
        break
      }
      let depth = stack.length()
      let (attrs, r, attrs_ok) = xml_read_attrs(text, q)
      if !attrs_ok || r >= n {
        stop = Some("mismatch")
        break
      }
      let c = text[r].to_int()
      if c == 0x2F {
        // '/>' 自闭合
        if r + 1 >= n || text[r + 1].to_int() != 0x3E {
          stop = Some("mismatch")
          break
        }
        out.push({ name, attrs, text: "", depth, })
        p = r + 2
        continue
      }
      if c != 0x3E {
        stop = Some("mismatch")
        break
      }
      out.push({ name, attrs, text: "", depth, })
      stack.push(out.length() - 1)
      p = r + 1
      continue
    }
    if nx0_is_amp(text, p) {
      // 文本里的实体
      let (decoded, q) = xml_entity(text, p)
      if stack.length() > 0 {
        if !xml_append_text(out[stack[stack.length() - 1]], decoded) {
          bad_text = true
        }
      } else if decoded.trim() != "" {
        stop = Some("trailing")
        break
      }
      p = q
      continue
    }
    // 普通文本：连续到下一个 '<' 或 '&'
    let mut q = p
    while q < n {
      let c = text[q].to_int()
      if c == 0x3C || c == 0x26 {
        break
      }
      q += 1
    }
    if stack.length() > 0 {
      if !xml_append_text(out[stack[stack.length() - 1]], text[p:q].to_owned()) {
        bad_text = true
      }
    } else if text[p:q].to_owned().trim() != "" {
      stop = Some("trailing")
      break
    }
    p = q
  }
  if stack.length() > 0 {
    truncated = true
    if stop is None {
      stop = Some("truncated")
    }
  }
  if bad_text && stop is None {
    stop = Some("max_text")
  }
  let elements : Array[XmlElement] = []
  for b in out {
    elements.push({
      name: b.name,
      attrs: b.attrs,
      text: b.text.trim().to_owned(),
      depth: b.depth,
    })
  }
  Some({ elements, truncated, stop_reason: stop, })
}

///|
fn nx0_is_amp(text : String, p : Int32) -> Bool {
  text[p].to_int() == 0x26
}

///|
/// 把一个 UTF-16 码元追加到文本：合法字符照收；孤立代理项（不成对的半截）按 U+FFFD 记
fn xml_push_unit(out : String, unit : UInt16) -> String {
  match unit.to_char() {
    Some(c) => out + c.to_string()
    None => out + "\u{FFFD}"
  }
}

///|
/// 把码点（≤ 0x10FFFF、非代理项）写成 UTF-16：BMP 一个码元，增补平面拆成代理对
fn xml_push_code_point(out : String, v : Int32) -> String {
  // 调用方已核：非 0、非代理项、≤ 0x10FFFF → 按 UTF-8 编码后严格解码
  let b : Array[Int32] = []
  if v < 0x80 {
    b.push(v)
  } else if v < 0x800 {
    b.push(0xC0 | (v >> 6))
    b.push(0x80 | (v & 0x3F))
  } else if v < 0x10000 {
    b.push(0xE0 | (v >> 12))
    b.push(0x80 | ((v >> 6) & 0x3F))
    b.push(0x80 | (v & 0x3F))
  } else {
    b.push(0xF0 | (v >> 18))
    b.push(0x80 | ((v >> 12) & 0x3F))
    b.push(0x80 | ((v >> 6) & 0x3F))
    b.push(0x80 | (v & 0x3F))
  }
  let bytes = Bytes::makei(b.length(), fn(i) { b[i].to_byte() })
  out + (@utf8.decode(bytes, ignore_bom=false) catch { _ => "" })
}

///|
fn xml_is_space(c : Int32) -> Bool {
  c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
}

///|
/// 从 `from` 起找 `needle`，找不到 → -1
fn xml_has_at(text : String, at : Int32, needle : String) -> Bool {
  at >= 0 &&
  at + needle.length() <= text.length() &&
  text[at:at + needle.length()].to_owned() == needle
}

///|
/// 从 `from` 起找 `needle`，找不到 → -1
fn xml_find(text : String, needle : String, from : Int32) -> Int32 {
  let n = text.length()
  let mut i = from
  while i + needle.length() <= n {
    if xml_has_at(text, i, needle) {
      return i
    }
    i += 1
  }
  -1
}

///|
/// XML 名字字符（ASCII 子集：字母 / 数字 / `_` / `-` / `.` / `:`；非 ASCII 一律停）
fn xml_is_name_char(c : Int32, first : Bool) -> Bool {
  let alpha = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
  if first {
    alpha
  } else {
    alpha || (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x2E || c == 0x3A
  }
}

///|
/// 读名字（去命名空间前缀），返回 (本地名, 下一个位置)
fn xml_read_name(text : String, from : Int32) -> (String, Int32) {
  let n = text.length()
  let mut raw = ""
  let mut p = from
  while p < n && xml_is_name_char(text[p].to_int(), p == from) {
    raw = xml_push_unit(raw, text[p])
    p += 1
  }
  // 去命名空间前缀：最后一个 `:` 之后
  let mut cut = -1
  for i in 0..<raw.length() {
    if raw[i].to_int() == 0x3A {
      cut = i
    }
  }
  let name = if cut < 0 { raw } else { raw[cut + 1:].to_owned() }
  (name, p)
}

///|
/// 读名字（保留命名空间前缀），返回 (原名, 下一个位置)
fn xml_read_name_raw(text : String, from : Int32) -> (String, Int32) {
  let n = text.length()
  let mut raw = ""
  let mut p = from
  while p < n && xml_is_name_char(text[p].to_int(), p == from) {
    raw = xml_push_unit(raw, text[p])
    p += 1
  }
  (raw, p)
}

///|
/// 读属性到 `>` 或 `/>` 之前；返回 (属性, 位置, 合法)
fn xml_read_attrs(
  text : String,
  from : Int32,
) -> (Array[(String, String)], Int32, Bool) {
  let attrs : Array[(String, String)] = []
  let n = text.length()
  let mut p = from
  while true {
    while p < n && xml_is_space(text[p].to_int()) {
      p += 1
    }
    if p >= n {
      return (attrs, p, false)
    }
    let c = text[p].to_int()
    if c == 0x3E || c == 0x2F {
      return (attrs, p, true)
    }
    // 属性名保留原写法（含命名空间前缀 / xmlns 声明），不去前缀
    let (name, q) = xml_read_name_raw(text, p)
    if name.length() == 0 {
      return (attrs, p, false)
    }
    p = q
    while p < n && xml_is_space(text[p].to_int()) {
      p += 1
    }
    if p >= n || text[p].to_int() != 0x3D {
      // 没有值的属性：按空串记
      attrs.push((name, ""))
      continue
    }
    p += 1
    while p < n && xml_is_space(text[p].to_int()) {
      p += 1
    }
    if p >= n {
      return (attrs, p, false)
    }
    let quote = text[p].to_int()
    if quote == 0x22 || quote == 0x27 {
      p += 1
      let mut value = ""
      let mut closed = false
      while p < n {
        let ch = text[p].to_int()
        if ch == quote {
          closed = true
          break
        }
        if ch == 0x26 {
          let (decoded, q2) = xml_entity(text, p)
          value = value + decoded
          p = q2
          continue
        }
        value = xml_push_unit(value, text[p])
        p += 1
      }
      if !closed {
        return (attrs, p, false)
      }
      attrs.push((name, value))
      p += 1
    } else {
      // 无引号值：到空白 / `>` / `/`
      let mut value = ""
      while p < n {
        let ch = text[p].to_int()
        if xml_is_space(ch) || ch == 0x3E || ch == 0x2F {
          break
        }
        if ch == 0x26 {
          let (decoded, q2) = xml_entity(text, p)
          value = value + decoded
          p = q2
          continue
        }
        value = xml_push_unit(value, text[p])
        p += 1
      }
      attrs.push((name, value))
    }
  }
  (attrs, p, false)
}

///|
/// 实体：`&amp;` 等五个预定义 / `&#NN;` / `&#xHH;`；其它 `&name;` 与裸 `&` 原样保留。返回 (文本, 下一个位置)
fn xml_entity(text : String, from : Int32) -> (String, Int32) {
  let e = xml_find(text, ";", from + 1)
  if e < 0 || e - from > 12 {
    return ("&", from + 1)
  }
  let body = text[from + 1:e].to_owned()
  if body == "amp" {
    return ("&", e + 1)
  }
  if body == "lt" {
    return ("<", e + 1)
  }
  if body == "gt" {
    return (">", e + 1)
  }
  if body == "quot" {
    return ("\"", e + 1)
  }
  if body == "apos" {
    return ("'", e + 1)
  }
  if body.length() >= 2 && body[0].to_int() == 0x23 {
    // '#'
    let hex = body[1].to_int() == 0x78 || body[1].to_int() == 0x58
    let digits = if hex { body[2:].to_owned() } else { body[1:].to_owned() }
    if digits.length() == 0 || digits.length() > 7 {
      return (text[from:e + 1].to_owned(), e + 1)
    }
    let mut v = 0
    for ch in digits {
      let d = xml_digit(ch.to_int())
      if d < 0 || (hex && d > 15) || (!hex && d > 9) {
        return (text[from:e + 1].to_owned(), e + 1)
      }
      v = v * (if hex { 16 } else { 10 }) + d
    }
    if v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF) || v == 0 {
      return (text[from:e + 1].to_owned(), e + 1)
    }
    return (xml_push_code_point("", v), e + 1)
  }
  (text[from:e + 1].to_owned(), e + 1)
}

///|
fn xml_digit(c : Int32) -> Int32 {
  if c >= 0x30 && c <= 0x39 {
    c - 0x30
  } else if c >= 0x41 && c <= 0x46 {
    c - 0x41 + 10
  } else if c >= 0x61 && c <= 0x66 {
    c - 0x61 + 10
  } else {
    -1
  }
}

///|
/// 追加文本（上限 xml_text_cap，超出截断并返回 false）
fn xml_append_text(e : XmlBuild, piece : String) -> Bool {
  if piece.length() == 0 {
    return true
  }
  if e.text.length() >= xml_text_cap {
    return false
  }
  if e.text.length() + piece.length() > xml_text_cap {
    e.text = e.text + piece[0:xml_text_cap - e.text.length()].to_owned()
    return false
  }
  e.text = e.text + piece
  true
}

///|
/// 第一个同名元素的直接文本（非空才给）
pub fn xml_first_text(summary : XmlSummary, name : String) -> String? {
  for e in summary.elements {
    if e.name == name && e.text.length() > 0 {
      return Some(e.text)
    }
  }
  None
}

///|
/// 按元素名取第一个元素的属性（属性名精确匹配）
pub fn xml_first_attr(
  summary : XmlSummary,
  name : String,
  attr : String,
) -> String? {
  for e in summary.elements {
    if e.name == name {
      for pair in e.attrs {
        if pair.0 == attr {
          return Some(pair.1)
        }
      }
      return None
    }
  }
  None
}

///|
/// 第一个同名元素的第一个有非空直接文本的子元素文本（深度恰为该元素 + 1 且排在其后、下一个同深度元素之前）
pub fn xml_first_child_text(summary : XmlSummary, name : String) -> String? {
  let mut start = -1
  let mut depth = -1
  for i in 0..<summary.elements.length() {
    let e = summary.elements[i]
    if start < 0 {
      if e.name == name {
        start = i
        depth = e.depth
      }
    } else if e.depth == depth {
      return None
    } else if e.depth == depth + 1 && e.text.length() > 0 {
      return Some(e.text)
    }
  }
  None
}
