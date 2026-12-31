///|
// xml_report.mbt — 良构 UTF-8 XML：`<?xml version="1.0" encoding="UTF-8"?>` + `<moodiainfo schema_version="…">` +
// 每文件 `<media path="…">`（`<general>` / `<tracks>` / `<tags>` / `<chapters>`）；严格转义 `& < > " '`，
// 并过滤 XML 1.0 非法控制字符（0x00..0x1F 中除 \t \n \r 外），任意标签串都不会产出坏 XML。

///|
/// XML 1.0 Char：#x9 | #xA | #xD | [#x20-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF]；
/// 控制字符之外，U+FFFE / U+FFFF（非字符）也不合法，一并过滤
fn xml_char_ok(ch : Char) -> Bool {
  let v = ch.to_int()
  ch == '\t' ||
  ch == '\n' ||
  ch == '\r' ||
  (v >= 0x20 && v != 0xFFFE && v != 0xFFFF)
}

///|
fn xml_escape(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    match ch {
      '&' => out <+ "&amp;"
      '<' => out <+ "&lt;"
      '>' => out <+ "&gt;"
      '"' => out <+ "&quot;"
      '\'' => out <+ "&apos;"
      _ => if xml_char_ok(ch) { out.write_char(ch) }
    }
  }
  out.to_string()
}

///|
/// 一个文件的事实行 → `<media>` 元素
fn xml_media(path : String, facts : Array[Fact], indent : String) -> String {
  let out = StringBuilder()
  out <+ "\{indent}<media path=\"\{xml_escape(path)}\">\n"
  xml_group(out, facts, "general", indent="\{indent}  ", element="general")
  xml_group(out, facts, "track", indent="\{indent}  ", element="tracks")
  xml_group(out, facts, "tag", indent="\{indent}  ", element="tags")
  xml_group(out, facts, "chapter", indent="\{indent}  ", element="chapters")
  out <+ "\{indent}</media>\n"
  out.to_string()
}

///|
/// 一组事实 → 一个容器元素；非 general 的按序号分组为子元素（track / tag / chapter）
fn xml_group(
  out : StringBuilder,
  facts : Array[Fact],
  section : String,
  indent~ : String,
  element~ : String,
) -> Unit {
  let rows = facts.filter(fn(f) { f.section == section })
  if rows.is_empty() {
    return
  }
  if section == "general" {
    out <+ "\{indent}<\{element}>\n"
    for f in rows {
      xml_field(out, f, "\{indent}  ")
    }
    out <+ "\{indent}</\{element}>\n"
    return
  }
  out <+ "\{indent}<\{element}>\n"
  let mut last = -1
  let mut open = false
  for f in rows {
    if f.track_index != last {
      if open {
        out <+ "\{indent}  </\{section}>\n"
      }
      last = f.track_index
      open = true
      if section == "track" {
        out <+
          "\{indent}  <\{section} index=\"\{f.track_index}\" id=\"\{f.track_id}\" kind=\"\{xml_escape(f.track_kind)}\">\n"
      } else {
        out <+ "\{indent}  <\{section} index=\"\{f.track_index}\">\n"
      }
    }
    xml_field(out, f, "\{indent}    ")
  }
  if open {
    out <+ "\{indent}  </\{section}>\n"
  }
  out <+ "\{indent}</\{element}>\n"
}

///|
fn xml_field(out : StringBuilder, f : Fact, indent : String) -> Unit {
  if f.missing {
    out <+
      "\{indent}<field name=\"\{xml_escape(f.field)}\" missing=\"true\"/>\n"
  } else {
    out <+
      "\{indent}<field name=\"\{xml_escape(f.field)}\" value=\"\{xml_escape(f.value)}\"/>\n"
  }
}

///|
fn xml_report(items : Array[(String, Array[Fact])]) -> String {
  let out = StringBuilder()
  out <+ "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  out <+
    "<moodiainfo schema_version=\"\{xml_escape(@moodiainfo.schema_version)}\">\n"
  for (path, facts) in items {
    out.write_string(xml_media(path, facts, "  "))
  }
  out <+ "</moodiainfo>\n"
  out.to_string()
}
