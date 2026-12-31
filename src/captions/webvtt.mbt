///|
/// WebVTT cue 文本：取第一个 `<v 名字[.class]>` 的名字做说话人；剥掉所有 `<…>`（含 `<c.cls>`、`<00:00:01.000>` 时间戳、
/// `<b>` `<i>` `<u>` `<lang xx>`）并解实体；多行以 `\n` 连接。返回 (说话人, 纯文本)。
fn cap_webvtt_text(raw : String) -> (String?, String) {
  let mut speaker : String? = None
  let out_lines : Array[String] = []
  for line in cap_split_lines(raw) {
    let n = line.length()
    let out = StringBuilder()
    let mut i = 0
    while i < n {
      if line[i] == '<' {
        let close = cap_find_char_from(line, i + 1, '>')
        match close {
          Some(c) => {
            let inner = line[i + 1:c].to_owned()
            if speaker is None &&
              inner.has_prefix("v") &&
              (inner.length() == 1 || inner[1] is (' ' | '\t' | '.' | '>')) {
              let name_part = match cap_split_once(inner, '.') {
                Some(pair) => pair.0
                None => inner
              }
              let name = match cap_split_once(name_part, ' ') {
                Some(pair) => cap_trim(pair.1)
                None => ""
              }
              if !(name is "") {
                speaker = Some(name)
              }
            }
            i = c + 1
          }
          None => {
            out.write_char('<')
            i += 1
          }
        }
      } else {
        match line.get_char(i) {
          Some(ch) => {
            out.write_char(ch)
            i += cap_char_width(line[i])
          }
          None => i += 1
        }
      }
    }
    out_lines.push(cap_decode_entities(out.to_string()).trim().to_owned())
  }
  (speaker, out_lines.join("\n"))
}

///|
/// 从 cue settings 里取 `region:名字`；没有 → None。
fn cap_webvtt_region(settings : String) -> String? {
  for token in settings.split(" ") {
    let t = token.to_owned()
    if t.has_prefix("region:") && t.length() > 7 {
      return Some(t[7:].to_owned())
    }
  }
  None
}

///|
/// 解析 WebVTT 文本。
///
/// 必须以 `WEBVTT` 开头（允许 BOM 与前导空白），头行后面的文字记为 `header_title`；不是则返回空文档。
/// 块以空行分隔：`NOTE` / `STYLE` / `REGION` 块整块跳过；cue 可带 id 行（纯数字就用它当序号，否则按顺序编号）；
/// 时间轴 `MM:SS.mmm` 或 `HH:MM:SS.mmm`，后面的 cue settings 原串放进 `style`、`region:` 的值放进 `region`。
pub fn parse_webvtt(text : String) -> CaptionDocument {
  let b = CapBuilder::new()
  let src = cap_strip_bom(text).trim_start().to_owned()
  if !src.has_prefix("WEBVTT") {
    return b.to_doc("webvtt")
  }
  let lines = cap_split_lines(src)
  let header = cap_trim(lines[0][6:].to_owned())
  if !(header is "") {
    b.header_title = Some(header)
  }
  let mut pos = 1
  let mut auto_index = 0
  while pos < lines.length() {
    let (block, next) = match cap_next_block(lines, pos) {
      Some(pair) => pair
      None => break
    }
    pos = next
    let first = cap_trim(block[0])
    let kind = cap_block_keyword(first)
    if kind is ("note" | "style" | "region") {
      continue
    }
    // 第一行不含 --> 且第二行含 --> → 第一行是 cue id
    let (id_line, time_idx) = if block.length() >= 2 &&
      cap_find_str(block[0], "-->") is None &&
      cap_find_str(block[1], "-->") is Some(_) {
      (Some(cap_trim(block[0])), 1)
    } else if cap_find_str(block[0], "-->") is Some(_) {
      (None, 0)
    } else {
      continue
    }
    let times = match cap_parse_cue_line(block[time_idx]) {
      Some(triple) => triple
      None => continue
    }
    let (start, end, settings) = times
    let raw_lines : Array[String] = []
    for k in (time_idx + 1)..<block.length() {
      raw_lines.push(block[k])
    }
    let raw_text = raw_lines.join("\n")
    let (speaker, plain_text) = cap_webvtt_text(raw_text)
    auto_index += 1
    let style = if settings is "" { None } else { Some(settings) }
    b.cues.push({
      index: match id_line {
        Some(id) =>
          match cap_parse_int32(id) {
            Some(v) => v
            None => auto_index
          }
        None => auto_index
      },
      start_ms: start,
      end_ms: end,
      speaker,
      style,
      region: cap_webvtt_region(settings),
      raw_text,
      plain_text,
    })
  }
  b.to_doc("webvtt")
}

///|
/// 块首行是不是 WebVTT 的 NOTE / STYLE / REGION 关键字（后跟空白或就是整行）。
fn cap_block_keyword(first : String) -> String {
  let upper = first.to_upper()
  for keyword in ["NOTE", "STYLE", "REGION"] {
    if upper == keyword ||
      upper.has_prefix(keyword + " ") ||
      upper.has_prefix(keyword + "\t") {
      return keyword.to_lower()
    }
  }
  ""
}
