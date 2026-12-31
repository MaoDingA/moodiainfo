///|
/// 共用 XML 写入器（包内私有，纯 MoonBit，无递归）：
/// - 文本转义 `& < >`，属性值转义 `& < > " '`；
/// - 剔除 XML 1.0 `Char` 生产式之外的码点（控制字符、孤立代理、U+FFFE / U+FFFF），不替换成别的东西，直接去掉；
/// - 固定两空格缩进、`\n` 换行、属性按传入顺序写；
/// - 元素名 / 属性名只接受 ASCII 字母、数字、`-` `.` `_` 与命名空间前缀 `:`，其它一律拒绝（调用方写错名会在测试里暴露）。
/// 所有输出只由输入决定，同一份 `Report` 渲染两次逐字节相同。

///|
priv struct XmlWriter {
  out : StringBuilder
  mut depth : Int32
}

///|
fn XmlWriter::new() -> XmlWriter {
  { out: StringBuilder(), depth: 0, }
}

///|
/// XML 声明：`<?xml version="1.0" encoding="UTF-8"?>`。
fn xml_declaration() -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
}

///|
/// 元素 / 属性名合法性：非空，只含 `A-Z a-z 0-9 - . _`，`:` 只允许出现一次且不在首尾。
fn xml_is_name(name : String) -> Bool {
  let n = name.length()
  if n == 0 {
    return false
  }
  let mut colons = 0
  for i in 0..<n {
    let ch = name[i]
    if ch == ':' {
      colons += 1
      if i == 0 || i == n - 1 {
        return false
      }
    } else if !((ch >= 'A' && ch <= 'Z') ||
      (ch >= 'a' && ch <= 'z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '-' ||
      ch == '.' ||
      ch == '_') {
      return false
    }
  }
  colons <= 1
}

///|
/// XML 1.0 `Char`：`#x9 | #xA | #xD | #x20-#xD7FF | #xE000-#xFFFD | #x10000-#x10FFFF`。
fn xml_is_char(code : Int32) -> Bool {
  code == 0x9 ||
  code == 0xA ||
  code == 0xD ||
  (code >= 0x20 && code <= 0xD7FF) ||
  (code >= 0xE000 && code <= 0xFFFD) ||
  (code >= 0x10000 && code <= 0x10FFFF)
}

///|
/// 串里第一个非法 `Char` 码点的位置；全部合法 → None。
fn xml_first_illegal(text : String) -> Int32? {
  let n = text.length()
  let mut i = 0
  while i < n {
    match text.get_char(i) {
      Some(c) => {
        if !xml_is_char(c.to_int()) {
          return Some(i)
        }
        i += if c.to_int() >= 0x10000 { 2 } else { 1 }
      }
      None => return Some(i)
    }
  }
  None
}

///|
/// 剔除非法 `Char`（控制字符 / 孤立代理 / 非字符）；合法时返回原串。
fn xml_strip_illegal(text : String) -> String {
  match xml_first_illegal(text) {
    None => text
    Some(_) => {
      let out = StringBuilder()
      let n = text.length()
      let mut i = 0
      while i < n {
        match text.get_char(i) {
          Some(c) => {
            if xml_is_char(c.to_int()) {
              out.write_char(c)
            }
            i += if c.to_int() >= 0x10000 { 2 } else { 1 }
          }
          None => i += 1
        }
      }
      out.to_string()
    }
  }
}

///|
/// 文本节点转义（先剔非法字符）：`&` → `&amp;`、`<` → `&lt;`、`>` → `&gt;`。
fn xml_escape_text(text : String) -> String {
  let clean = xml_strip_illegal(text)
  let out = StringBuilder()
  for ch in clean {
    match ch {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// 属性值转义（先剔非法字符）：在文本转义之上再加 `"` → `&quot;`、`'` → `&apos;`。
fn xml_escape_attr(text : String) -> String {
  let clean = xml_strip_illegal(text)
  let out = StringBuilder()
  for ch in clean {
    match ch {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&quot;")
      '\'' => out.write_string("&apos;")
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn XmlWriter::indent(self : XmlWriter) -> Unit {
  for _ in 0..<self.depth {
    self.out.write_string("  ")
  }
}

///|
/// 属性串：` k="v"…`（值已转义、顺序按传入）。
fn xml_attr_string(attrs : Array[(String, String)]) -> String {
  let out = StringBuilder()
  for pair in attrs {
    if xml_is_name(pair.0) {
      out.write_string(" ")
      out.write_string(pair.0)
      out.write_string("=\"")
      out.write_string(xml_escape_attr(pair.1))
      out.write_string("\"")
    }
  }
  out.to_string()
}

///|
/// 起标签 `<name attrs>` 并下钻一层；名字非法时不写。
fn XmlWriter::open(
  self : XmlWriter,
  name : String,
  attrs~ : Array[(String, String)] = [],
) -> Unit {
  if xml_is_name(name) {
    self.write_open(name, attrs)
  }
}

///|
fn XmlWriter::write_open(
  self : XmlWriter,
  name : String,
  attrs : Array[(String, String)],
) -> Unit {
  self.indent()
  self.out.write_string("<")
  self.out.write_string(name)
  self.out.write_string(xml_attr_string(attrs))
  self.out.write_string(">\n")
  self.depth += 1
}

///|
/// 闭标签 `</name>` 并上浮一层。
fn XmlWriter::close(self : XmlWriter, name : String) -> Unit {
  self.depth -= 1
  self.indent()
  self.out.write_string("</")
  self.out.write_string(name)
  self.out.write_string(">\n")
}

///|
/// 空元素 `<name attrs/>`；名字非法时不写。
fn XmlWriter::empty(
  self : XmlWriter,
  name : String,
  attrs~ : Array[(String, String)] = [],
) -> Unit {
  if xml_is_name(name) {
    self.write_empty(name, attrs)
  }
}

///|
fn XmlWriter::write_empty(
  self : XmlWriter,
  name : String,
  attrs : Array[(String, String)],
) -> Unit {
  self.indent()
  self.out.write_string("<")
  self.out.write_string(name)
  self.out.write_string(xml_attr_string(attrs))
  self.out.write_string("/>\n")
}

///|
/// 叶子 `<name attrs>text</name>`；名字非法时不写。
fn XmlWriter::leaf(
  self : XmlWriter,
  name : String,
  text : String,
  attrs~ : Array[(String, String)] = [],
) -> Unit {
  if xml_is_name(name) {
    self.write_leaf(name, text, attrs)
  }
}

///|
fn XmlWriter::write_leaf(
  self : XmlWriter,
  name : String,
  text : String,
  attrs : Array[(String, String)],
) -> Unit {
  self.indent()
  self.out.write_string("<")
  self.out.write_string(name)
  self.out.write_string(xml_attr_string(attrs))
  self.out.write_string(">")
  self.out.write_string(xml_escape_text(text))
  self.out.write_string("</")
  self.out.write_string(name)
  self.out.write_string(">\n")
}

///|
/// 可选文本叶子：`None` 或空串时整个元素不写。
fn XmlWriter::leaf_opt(
  self : XmlWriter,
  name : String,
  text : String?,
  attrs~ : Array[(String, String)] = [],
) -> Unit {
  match text {
    Some(t) => if !(t is "") { self.leaf(name, t, attrs~) }
    None => ()
  }
}

///|
/// 注释节点：XML 1.0 不允许注释内出现 `--`。单遍替换对奇数个连续连字符会留下 `--`（`a---b` → `a- --b`），
/// 所以反复替换直到不含 `--`（每轮都让连续连字符减少，必终止）；结尾的 `-` 补一个空格；剔除非法码点。
fn XmlWriter::comment(self : XmlWriter, text : String) -> Unit {
  let mut cleaned = xml_strip_illegal(text)
  while cleaned.contains("--") {
    cleaned = cleaned.replace_all(old="--", new="- -")
  }
  let body = if cleaned.has_suffix("-") { cleaned + " " } else { cleaned }
  self.indent()
  self.out.write_string("<!--")
  self.out.write_string(body)
  self.out.write_string("-->\n")
}

///|
/// 完工：返回整段文本。
fn XmlWriter::finish(self : XmlWriter) -> String {
  self.out.to_string()
}
