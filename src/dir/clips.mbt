///|
// clips.mbt — P2 剪辑 XML 与 XDCAM MEDIAPRO.XML 的标签摘要（建立在 xml.mbt 的有界扫描之上）。
//   只提实际存在、直接文本非空的标签；标签名按公开文档口径，未经真片核对——缺的标签留 None，不编造。
//   P2 剪辑 XML：`ClipName` / `Duration` / `FrameRate` / `EditUnit`，以及 `Video` / `Audio` 的第一个有文本的子元素。
//   XDCAM MEDIAPRO.XML：每个 `Material`（或 `Media`）条目的 `Path` / `Type` 子元素文本。

///|
#derive(Debug, Eq)
pub(all) struct ClipSummary {
  clip_name : String?
  duration : String?
  frame_rate : String?
  edit_unit : String?
  /// `Video` 元素的第一个有文本的子元素（如格式 / 编码名）
  video : String?
  /// `Audio` 元素的第一个有文本的子元素
  audio : String?
  /// XML 扫描是否被截断 / 停止
  xml_truncated : Bool
  xml_stop_reason : String?
}

///|
/// 解析 P2 剪辑 XML（CONTENTS/CLIP/*.XML）：非法 UTF-8 / 空 → None
pub fn summarize_p2_clip(
  bytes : Bytes,
  limits~ : XmlLimits = XmlLimits::default(),
) -> ClipSummary? {
  let xml = match parse_xml(bytes, limits~) {
    None => return None
    Some(v) => v
  }
  Some(ClipSummary::{
    clip_name: xml_first_text(xml, "ClipName"),
    duration: xml_first_text(xml, "Duration"),
    frame_rate: xml_first_text(xml, "FrameRate"),
    edit_unit: xml_first_text(xml, "EditUnit"),
    video: xml_first_child_text(xml, "Video"),
    audio: xml_first_child_text(xml, "Audio"),
    xml_truncated: xml.truncated,
    xml_stop_reason: xml.stop_reason,
  })
}

///|
#derive(Debug, Eq)
pub(all) struct MaterialEntry {
  /// 条目在文档里的序号（从 0）
  index : Int32
  path : String?
  kind : String?
}

///|
/// 解析 XDCAM MEDIAPRO.XML：每个容器元素（默认 `Material`）下的 `Path` / `Type` 子元素文本。
/// 容器元素一个都没有 → None（文件不是这种结构）；有 → 逐条列出，缺的子元素留 None。
pub fn summarize_xdcam_mediapro(
  bytes : Bytes,
  container~ : String = "Material",
  limits~ : XmlLimits = XmlLimits::default(),
) -> Array[MaterialEntry]? {
  let xml = match parse_xml(bytes, limits~) {
    None => return None
    Some(v) => v
  }
  let out : Array[MaterialEntry] = []
  let els = xml.elements
  for i in 0..<els.length() {
    let e = els[i]
    if e.name != container {
      continue
    }
    let mut path : String? = None
    let mut kind : String? = None
    // 子元素：深度恰为 +1，直到下一个深度 ≤ 该深度的元素
    let mut j = i + 1
    while j < els.length() {
      let c = els[j]
      if c.depth <= e.depth {
        break
      }
      if c.depth != e.depth + 1 || c.text.length() == 0 {
        continue
      }
      if c.name == "Path" && path is None {
        path = Some(c.text)
      } else if c.name == "Type" && kind is None {
        kind = Some(c.text)
      }
      j += 1
    }
    out.push({ index: out.length(), path, kind, })
  }
  if out.length() == 0 {
    return None
  }
  Some(out)
}
