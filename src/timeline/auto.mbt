///|
/// 按内容自动识别工程文件格式并解析：文本含 `<fcpxml` → FCPXML；含 `<xmeml` → FCP7 XML；
/// 否则（去空白后以 `{` 开头）含 `"OTIO_SCHEMA"` → OTIO；都不是 → `Err`。
pub fn parse_timeline(text : String) -> Result[TimelineReport, String] {
  let head = text.trim_start().to_owned()
  let lower = head.to_lower()
  if lower.contains("<fcpxml") {
    return parse_fcpxml(text)
  }
  if lower.contains("<xmeml") {
    return parse_xmeml(text)
  }
  if head.has_prefix("{") && text.contains("OTIO_SCHEMA") {
    return parse_otio(text)
  }
  Err(
    "无法识别的工程文件格式：既不是 <fcpxml> / <xmeml>，也不是带 OTIO_SCHEMA 的 JSON",
  )
}
