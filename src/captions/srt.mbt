///|
/// 一行时间轴 `开始 --> 结束 [设置…]` → (开始毫秒, 结束毫秒, 设置原串)；格式不对 → None。
/// 开始 / 结束用 `cap_parse_clock_ms`，`-->` 两侧允许空白，结束时间后到行尾是设置（SRT 里不解析，WebVTT 里用）。
fn cap_parse_cue_line(line : String) -> (Int64, Int64, String)? {
  let arrow = cap_find_str(line, "-->")
  let arrow_at = match arrow {
    Some(at) => at
    None => return None
  }
  let left = cap_trim(line[:arrow_at].to_owned())
  let right = cap_trim(line[arrow_at + 3:].to_owned())
  let (end_token, settings) = match cap_split_once(right, ' ') {
    Some(pair) => (cap_trim(pair.0), cap_trim(pair.1))
    None => (cap_trim(right), "")
  }
  let start = match cap_parse_clock_ms(left) {
    Some(v) => v
    None => return None
  }
  let end = match cap_parse_clock_ms(end_token) {
    Some(v) => v
    None => return None
  }
  Some((start, end, settings))
}

///|
fn cap_find_str(text : String, needle : String) -> Int32? {
  let n = text.length()
  let m = needle.length()
  let mut i = 0
  while i + m <= n {
    let mut ok = true
    for k in 0..<m {
      if text[i + k] != needle[k] {
        ok = false
        break
      }
    }
    if ok {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// 把非空行块收集起来（跳过空行）；到末尾返回 None。
fn cap_next_block(
  lines : Array[String],
  pos : Int32,
) -> (Array[String], Int32)? {
  let n = lines.length()
  let mut i = pos
  while i < n && cap_trim(lines[i]) is "" {
    i += 1
  }
  if i >= n {
    return None
  }
  let block : Array[String] = []
  while i < n && !(cap_trim(lines[i]) is "") {
    block.push(lines[i])
    i += 1
  }
  Some((block, i))
}

///|
/// 解析 SRT 文本。
///
/// 认 UTF-8 BOM、CRLF / LF / CR、`,` 或 `.` 毫秒分隔、可选序号行（缺序号按出现顺序从 1 起编号）、多行台词；
/// `<b>` `<i>` `<font …>` 等标签与实体从 `plain_text` 剥掉，`raw_text` 保留原文。时间轴解析不了的块整块跳过。
pub fn parse_srt(text : String) -> CaptionDocument {
  let b = CapBuilder::new()
  let lines = cap_split_lines(cap_strip_bom(text))
  let mut pos = 0
  let mut auto_index = 0
  while pos < lines.length() {
    let (block, next) = match cap_next_block(lines, pos) {
      Some(pair) => pair
      None => break
    }
    pos = next
    // 第一行是纯数字且第二行有时间轴 → 序号行；否则第一行应是时间轴
    let (index_opt, time_idx) = if block.length() >= 2 &&
      cap_is_digits(block[0]) &&
      cap_find_str(block[1], "-->") is Some(_) {
      (cap_parse_int32(block[0]), 1)
    } else {
      (None, 0)
    }
    if time_idx >= block.length() {
      continue
    }
    let times = match cap_parse_cue_line(block[time_idx]) {
      Some(triple) => triple
      None => continue
    }
    let (start, end, _) = times
    auto_index += 1
    let raw_lines : Array[String] = []
    for k in (time_idx + 1)..<block.length() {
      raw_lines.push(block[k])
    }
    let raw_text = raw_lines.join("\n")
    b.cues.push({
      index: match index_opt {
        Some(v) => v
        None => auto_index
      },
      start_ms: start,
      end_ms: end,
      speaker: None,
      style: None,
      region: None,
      raw_text,
      plain_text: cap_strip_tags(raw_text),
    })
  }
  b.to_doc("srt")
}
