///|
/// ASS / SSA 覆盖码与换行：剥掉 `{…}` 块（`\pos(…)` `\i1` `\fad(…)` 等），`\N` `\n` → 换行，`\h` → 空格；再解实体。
fn cap_ass_plain_text(text : String) -> String {
  if cap_find_char(text, '{') is None &&
    cap_find_str(text, "\\N") is None &&
    cap_find_str(text, "\\n") is None &&
    cap_find_str(text, "\\h") is None {
    return cap_decode_entities(text)
  }
  let out = StringBuilder()
  let n = text.length()
  let mut i = 0
  while i < n {
    let ch = text[i]
    if ch == '{' {
      match cap_find_char_from(text, i + 1, '}') {
        Some(close) => i = close + 1
        None => {
          out.write_char('{')
          i += 1
        }
      }
    } else if ch == '\\' && i + 1 < n {
      let next = text[i + 1]
      if next == 'N' || next == 'n' {
        out.write_char('\n')
        i += 2
      } else if next == 'h' {
        out.write_char(' ')
        i += 2
      } else {
        out.write_char('\\')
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
  cap_decode_entities(out.to_string()).trim().to_owned()
}

///|
/// 按 `Key: Value` 切一次（ASS / SSA 每行一个字段）。
fn cap_split_kv(line : String) -> (String, String)? {
  let at = match cap_find_char(line, ':') {
    Some(v) => v
    None => return None
  }
  Some((cap_trim(line[:at].to_owned()), cap_trim(line[at + 1:].to_owned())))
}

///|
/// 事件行按 `Format:` 列数切：前 n-1 列按逗号切，最后一列（Text）吞掉剩余所有逗号。
/// 列数不够 → None。
fn cap_split_event_fields(body : String, columns : Int32) -> Array[String]? {
  let fields : Array[String] = []
  let n = body.length()
  let mut start = 0
  let mut i = 0
  while i < n && fields.length() < columns - 1 {
    if body[i] == ',' {
      fields.push(cap_trim(body[start:i].to_owned()))
      start = i + 1
    }
    i += 1
  }
  if fields.length() < columns - 1 {
    return None
  }
  fields.push(cap_trim(body[start:].to_owned()))
  Some(fields)
}

///|
/// 在 Format 列名里找一列（大小写无关）；找不到 → None。
fn cap_column_index(format : Array[String], name : String) -> Int32? {
  for i, column in format {
    if column == name {
      return Some(i)
    }
  }
  None
}

///|
/// 解析 ASS / SSA 文本（SubStation Alpha、Advanced SSA）。
///
/// `[Script Info]` 的 `Title` 记为 `header_title`；`[Events]` 的 `Format:` 行决定列顺序（动态读，`Start` / `End` /
/// `Style` / `Name` / `Text` 按名定位），`Dialogue:` 行按该列序解析；`H:MM:SS.cc` 厘秒精确转毫秒（×10）；
/// `Name` 列非空即说话人、`Style` 列非空即样式；`Comment:` 等非对话事件跳过；`{\…}` 覆盖码剥掉、`\N` / `\n` 归一为换行。
pub fn parse_ass(text : String) -> CaptionDocument {
  let b = CapBuilder::new()
  let lines = cap_split_lines(cap_strip_bom(text))
  let mut section = ""
  let mut format : Array[String] = []
  let mut index = 0
  // SSA（`[V4 Styles]`）与 ASS（`[V4+ Styles]`）靠样式节区分；两者都没写就按 ASS 记
  let mut saw_ssa_styles = false
  let mut saw_ass_styles = false
  for raw_line in lines {
    let line = cap_trim(raw_line)
    if line is "" || line.has_prefix(";") {
      continue
    }
    if line.has_prefix("[") && line.has_suffix("]") {
      section = line.to_lower()
      if section is "[v4 styles]" {
        saw_ssa_styles = true
      } else if section is "[v4+ styles]" {
        saw_ass_styles = true
      }
      format = []
      continue
    }
    let (key, value) = match cap_split_kv(line) {
      Some(pair) => pair
      None => continue
    }
    let lower_key = key.to_lower()
    if section is "[script info]" {
      if lower_key is "title" && !(value is "") && b.header_title is None {
        b.header_title = Some(value)
      }
    } else if section is "[events]" {
      if lower_key is "format" {
        format = []
        for column in value.split(",") {
          format.push(cap_trim(column.to_owned()).to_lower())
        }
      } else if lower_key is "dialogue" {
        // Start / End / Text 必须有；Style / Name 列没有就当空
        let (start_i, end_i, text_i) = match
          (
            cap_column_index(format, "start"),
            cap_column_index(format, "end"),
            cap_column_index(format, "text"),
          ) {
          (Some(a), Some(e), Some(t)) => (a, e, t)
          _ => continue
        }
        let style_i = cap_column_index(format, "style")
        let name_i = cap_column_index(format, "name")
        let fields = match cap_split_event_fields(value, format.length()) {
          Some(list) => list
          None => continue
        }
        let start = match cap_parse_ass_time_ms(fields[start_i]) {
          Some(v) => v
          None => continue
        }
        let end = match cap_parse_ass_time_ms(fields[end_i]) {
          Some(v) => v
          None => continue
        }
        index += 1
        let raw_text = fields[text_i]
        let style = match style_i {
          Some(i) => if fields[i] is "" { None } else { Some(fields[i]) }
          None => None
        }
        let speaker = match name_i {
          Some(i) => if fields[i] is "" { None } else { Some(fields[i]) }
          None => None
        }
        b.cues.push({
          index,
          start_ms: start,
          end_ms: end,
          speaker,
          style,
          region: None,
          raw_text,
          plain_text: cap_ass_plain_text(raw_text),
        })
      }
    }
  }
  let format_name = if saw_ssa_styles && !saw_ass_styles {
    "ssa"
  } else {
    "ass"
  }
  b.to_doc(format_name)
}
