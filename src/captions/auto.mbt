///|
/// 按内容嗅探字幕格式并解析：去 BOM / 前导空白后以 `WEBVTT` 开头 → WebVTT；以 `[Script Info]` 或 `[Events]`
/// 开头（大小写无关）→ ASS / SSA；第一处 `-->` 所在行能解析成时间轴 → SRT；都不是 → `None`。
pub fn parse_captions_auto(bytes : Bytes) -> CaptionDocument? {
  let text = cap_strip_bom(cap_decode_bytes(bytes))
  let head = text.trim_start().to_owned()
  if head.has_prefix("WEBVTT") {
    return Some(parse_webvtt(text))
  }
  let lower = head.to_lower()
  if lower.has_prefix("[script info]") || lower.has_prefix("[events]") {
    return Some(parse_ass(text))
  }
  if cap_looks_like_srt(head) {
    return Some(parse_srt(text))
  }
  None
}

///|
/// 第一处 `-->` 所在行能解析成 `开始 --> 结束` 时间轴才算 SRT。
fn cap_looks_like_srt(text : String) -> Bool {
  for line in cap_split_lines(text) {
    if cap_find_str(line, "-->") is Some(_) {
      return cap_parse_cue_line(line) is Some(_)
    }
  }
  false
}

///|
/// 把报告里的章节换算成毫秒章节项：`Duration`（tick / timescale）→ 有理数秒 → 四舍五入到最近毫秒；
/// 标题缺省空串，结束缺省 `None`，`index` 从 1 起。`format` 为 `"report_chapters"`。
pub fn chapters_from_report(report : @moodiainfo.Report) -> CaptionDocument {
  let b = CapBuilder::new()
  let mut index = 0
  for chapter in report.chapters {
    index += 1
    let seconds = chapter.start.seconds()
    let start_ms = match seconds {
      Some(r) => cap_rational_to_ms(r)
      None => 0L
    }
    let end_ms = match chapter.end {
      None => None
      Some(duration) =>
        match duration.seconds() {
          Some(r) => Some(cap_rational_to_ms(r))
          None => None
        }
    }
    b.chapters.push({
      index,
      start_ms,
      end_ms,
      title: chapter.title.unwrap_or(""),
      language: None,
    })
  }
  b.to_doc("report_chapters")
}
