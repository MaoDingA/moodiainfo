///|
/// 编译后的模板：按行序排列的节计划，字段私有，只能由 `compile_template` 产生。
/// 派生 `Eq` 便于调用方比较两次编译结果；渲染只读。
#derive(Debug, Eq)
pub struct Template {
  sections : Array[TplSection]
}

///|
/// 一行 `Section;body` 编译后的计划：节种类 + 线性的部件序列。
#derive(Debug, Eq)
struct TplSection {
  kind : TplKind
  parts : Array[TplPart]
}

///|
/// 节种类（与行前缀一一对应，大小写无关）。
#derive(Debug, Eq)
enum TplKind {
  TplGeneral
  TplVideo
  TplAudio
  TplSubtitle
  TplData
  TplTimecode
  TplChapter
}

///|
/// 部件：字面文本 / 字段 / 标签取值。
#derive(Debug, Eq)
enum TplPart {
  TplLit(String)
  TplField(String)
  TplTag(String)
}

///|
/// 编译错误：说明与模板文本里的偏移（UTF-16 码元位置，从 0 起）。
#derive(Debug, Eq)
pub(all) struct TemplateError {
  message : String
  offset : Int32
}

///|
/// `message (at offset N)`。
pub impl Show for TemplateError with fn output(self, logger) {
  logger.write_string("\{self.message} (at offset \{self.offset})")
}

///|
pub extend TemplateError with Show::{to_string}

///|
fn tpl_err(message : String, offset : Int32) -> TemplateError {
  { message, offset, }
}

///|
/// 模板长度上限（UTF-16 码元）。
let tpl_max_length : Int32 = 65536

///|
/// 节数上限（含重复节）。
let tpl_max_sections : Int32 = 64

///|
/// 单节部件数上限。
let tpl_max_parts : Int32 = 4096

///|
/// 字段名长度上限。
let tpl_max_name : Int32 = 64

///|
/// 解析并预编译模板。语法（详见 README）：
/// - 每行 `Section;body`（行首允许空白），`Section` 大小写无关，取 `General` / `Video` / `Audio` / `Subtitle` / `Data` / `Timecode` / `Chapter`；
///   同节多行按行序各自成段。模板里只要有一行带节前缀就是多节模式，此时无前缀的非空行是错误（空行忽略）。
/// - 一行节前缀都没有 → 整个模板（保留换行）作为 `General` 的 body。
/// - `%Field%` 占位符、`%Tag:<key>%` 标签取值；`%%` → `%`；`\n` `\r` `\t` `\\` 转义；
///   未闭合的 `%`、未知字段、未知转义、未知节名、超出上限 → `Err`，偏移指向出错位置。
///
/// ```mbt check
/// test {
///   let ok = @template.compile_template(
///     "General;File: %Format%, %FileSize% bytes%%",
///   )
///   assert_true(ok is Ok(_))
///   let bad = @template.compile_template("General;%NoSuchField%")
///   match bad {
///     Err(e) => {
///       assert_eq(e.offset, 8)
///       assert_eq(e.to_string(), "未知字段 NoSuchField (at offset 8)")
///     }
///     Ok(_) => fail("应报错")
///   }
/// }
/// ```
pub fn compile_template(text : String) -> Result[Template, TemplateError] {
  if text.length() > tpl_max_length {
    return Err(
      tpl_err("模板过长（上限 \{tpl_max_length}）", text.length()),
    )
  }
  // 行切分（记录每行起始偏移；CRLF 的 \r 归到行尾去掉）
  let lines : Array[String] = []
  let starts : Array[Int32] = []
  let n = text.length()
  let cur = StringBuilder()
  let mut line_start = 0
  let mut i = 0
  while i < n {
    let ch = text[i]
    if ch == '\r' {
      if i + 1 < n && text[i + 1] == '\n' {
        i += 1
      }
      lines.push(cur.to_string())
      starts.push(line_start)
      cur.reset()
      line_start = i + 1
      i += 1
      continue
    }
    if ch == '\n' {
      lines.push(cur.to_string())
      starts.push(line_start)
      cur.reset()
      line_start = i + 1
      i += 1
      continue
    }
    match text.get_char(i) {
      Some(c) => {
        cur.write_char(c)
        i += if c.to_int() >= 0x10000 { 2 } else { 1 }
      }
      None => i += 1
    }
  }
  lines.push(cur.to_string())
  starts.push(line_start)
  // 第一遍：识别节前缀
  let kinds : Array[TplKind?] = []
  let bodies : Array[String] = []
  let body_offsets : Array[Int32] = []
  let mut any_section = false
  for idx in 0..<lines.length() {
    let line = lines[idx]
    let (kind, body, body_at) = match tpl_parse_prefix(line, starts[idx]) {
      Ok(triple) => triple
      Err(e) => return Err(e)
    }
    match kind {
      Some(k) => {
        any_section = true
        kinds.push(Some(k))
        bodies.push(body)
        body_offsets.push(body_at)
      }
      None => {
        kinds.push(None)
        bodies.push(line)
        body_offsets.push(starts[idx])
      }
    }
  }
  let sections : Array[TplSection] = []
  if !any_section {
    // 单行模式：整个模板作为 General body（用原文，保留换行与转义位置）
    let parts = match tpl_compile_body(text, 0) {
      Ok(p) => p
      Err(e) => return Err(e)
    }
    return Ok({ sections: [{ kind: TplGeneral, parts, }], })
  }
  for idx in 0..<lines.length() {
    match kinds[idx] {
      Some(k) => {
        if sections.length() >= tpl_max_sections {
          return Err(
            tpl_err("节过多（上限 \{tpl_max_sections}）", starts[idx]),
          )
        }
        let parts = match tpl_compile_body(bodies[idx], body_offsets[idx]) {
          Ok(p) => p
          Err(e) => return Err(e)
        }
        sections.push({ kind: k, parts, })
      }
      None =>
        if tpl_is_blank(bodies[idx]) {
          ()
        } else {
          return Err(
            tpl_err("多节模板中的行缺少节前缀", starts[idx]),
          )
        }
    }
  }
  Ok({ sections, })
}

///|
/// 解析行首 `Name;`：返回 (节种类, body, body 偏移)。`Name;` 形式但不是七节之一 → Err；
/// 没有 `Name;` 形式 → (None, 原行, 行偏移)。
fn tpl_parse_prefix(
  line : String,
  line_start : Int32,
) -> Result[(TplKind?, String, Int32), TemplateError] {
  let n = line.length()
  let mut i = 0
  while i < n && line[i] is (' ' | '\t') {
    i += 1
  }
  let name_at = i
  while i < n && tpl_is_ascii_alpha(line[i]) {
    i += 1
  }
  if i == name_at {
    return Ok((None, line, line_start))
  }
  let name = line[name_at:i].to_owned()
  let mut j = i
  while j < n && line[j] is (' ' | '\t') {
    j += 1
  }
  if j >= n || line[j] != ';' {
    return Ok((None, line, line_start))
  }
  let kind = match name.to_lower() {
    "general" => TplGeneral
    "video" => TplVideo
    "audio" => TplAudio
    "subtitle" => TplSubtitle
    "data" => TplData
    "timecode" => TplTimecode
    "chapter" => TplChapter
    _ => return Err(tpl_err("未知节名 \{name}", line_start + name_at))
  }
  Ok((Some(kind), line[j + 1:].to_owned(), line_start + j + 1))
}

///|
fn tpl_is_ascii_alpha(code : UInt16) -> Bool {
  (code >= 'A' && code <= 'Z') || (code >= 'a' && code <= 'z')
}

///|
fn tpl_is_blank(line : String) -> Bool {
  for ch in line {
    if !(ch is (' ' | '\t')) {
      return false
    }
  }
  true
}

///|
/// 编译一段 body：转义与占位符 → 部件序列（线性扫描，无递归）。`base` 是这段 body 在模板里的起始偏移。
fn tpl_compile_body(
  body : String,
  base : Int32,
) -> Result[Array[TplPart], TemplateError] {
  let parts : Array[TplPart] = []
  let lit = StringBuilder()
  let n = body.length()
  let mut i = 0
  let flush = fn() {
    let text = lit.to_string()
    if !(text is "") {
      parts.push(TplLit(text))
    }
    lit.reset()
  }
  while i < n {
    let ch = body[i]
    if ch == '%' {
      if i + 1 < n && body[i + 1] == '%' {
        lit.write_char('%')
        i += 2
        continue
      }
      // 占位符：读到下一个 %
      let mut j = i + 1
      while j < n && body[j] != '%' {
        j += 1
      }
      if j >= n {
        return Err(tpl_err("未闭合的 %", base + i))
      }
      let inner = body[i + 1:j].to_owned()
      if inner.length() > tpl_max_name {
        return Err(tpl_err("占位符内容过长", base + i))
      }
      if inner is "" {
        return Err(tpl_err("空占位符", base + i))
      }
      if inner.has_prefix("Tag:") {
        let key = inner[4:].to_owned()
        if key is "" {
          return Err(tpl_err("标签键为空", base + i))
        }
        flush()
        parts.push(TplTag(key))
      } else {
        if !tpl_is_known_field(inner) {
          return Err(tpl_err("未知字段 \{inner}", base + i))
        }
        flush()
        parts.push(TplField(inner))
      }
      i = j + 1
      continue
    }
    if ch == '\\' {
      if i + 1 >= n {
        return Err(tpl_err("转义符 \\ 后没有字符", base + i))
      }
      let esc = body[i + 1]
      match esc {
        'n' => lit.write_char('\n')
        'r' => lit.write_char('\r')
        't' => lit.write_char('\t')
        '\\' => lit.write_char('\\')
        _ =>
          return Err(
            tpl_err(
              "未知转义 " +
              "\\" +
              esc.to_int().to_char().unwrap_or('?').to_string(),
              base + i,
            ),
          )
      }
      i += 2
      continue
    }
    match body.get_char(i) {
      Some(c) => {
        lit.write_char(c)
        i += if c.to_int() >= 0x10000 { 2 } else { 1 }
      }
      None => i += 1
    }
  }
  flush()
  if parts.length() > tpl_max_parts {
    return Err(tpl_err("单节部件过多（上限 \{tpl_max_parts}）", base))
  }
  Ok(parts)
}

///|
/// 字段名是否在支持清单里。
fn tpl_is_known_field(name : String) -> Bool {
  for f in supported_fields() {
    if f == name {
      return true
    }
  }
  false
}

///|
/// 全部支持的字段名（去重、字母序）。`Tag:<key>` 是前缀语法，不在清单里。
pub fn supported_fields() -> Array[String] {
  let names : Array[String] = [
    "AspectRatio", "BitDepth", "BitRate", "Channels", "ChromaSubsampling", "Codec",
    "CodecID", "ColorPrimaries", "ColorRange", "ColorSpace", "ConstantFrameRate",
    "Created", "Duration", "DurationMs", "End", "EndMs", "Format", "FrameCount",
    "FrameDuration", "FrameRate", "FrameRateRatio", "Handler", "Height", "ID", "Index",
    "Kind", "Language", "Level", "Matrix", "MaxCLL", "MaxFALL", "Modified", "OverallBitRate",
    "Profile", "Rotation", "SampleRate", "Samples", "ScanType", "Start", "StartFrame",
    "StartMs", "StartTimecode", "Streamable", "Tier", "TimecodeDropFrame", "Timescale",
    "Title", "TrackCount", "Transfer", "VbvBufferSize", "Mpeg2GopLength", "Mpeg2BFrames",
    "StoredWidth", "StoredHeight", "MxfWrapping", "FirstPacketOrder", "Width", "FileSize",
    // schema 1.1–1.4 新增（容器 6 / 视频 10 / 音频 15，同名键按节解析，清单去重后 25 个）
     "ContainerVersion", "HeaderSize", "DataSize", "FooterSize", "StreamSize", "BitrateMode",
    "RefFrames", "MatrixDefault", "Default", "AlternateGroup", "Cabac", "Forced",
    "Mpeg2GopTimecode", "Mpeg2FirstGopClosed", "Ac3Acmod", "Ac3Lfeon", "Ac3Bsid",
    "MpegAudioVersion", "MpegAudioLayer", "AacProfile", "AacObjectType", "SamplesPerFrame",
    "BlockAlign", "Sbr", "Encoder", "Ac3ServiceKind",
  ]
  // 字母序（ASCII 序）
  names.sort()
  names
}

///|
/// 按模板渲染：每一段按其节对每条轨道 / 章节 / 文件各渲染一次，各次结果以 `\n` 连接，末尾不加换行。
/// 字段取不到值 → 空串；`%Width%` / `%Height%` 任一维 `<= 0` → 空串；没有轨道的节不输出。
pub fn render_template(
  report : @moodiainfo.Report,
  template : Template,
) -> String {
  let out : Array[String] = []
  for section in template.sections {
    match section.kind {
      TplGeneral =>
        out.push(tpl_render_parts(report, TplGeneral, None, 0, section.parts))
      TplChapter =>
        for idx, _ in report.chapters {
          out.push(
            tpl_render_parts(report, TplChapter, None, idx + 1, section.parts),
          )
        }
      kind =>
        for track in report.tracks {
          if tpl_track_matches(kind, track) {
            out.push(
              tpl_render_parts(report, kind, Some(track), 0, section.parts),
            )
          }
        }
    }
  }
  out.join("\n")
}

///|
/// 编译 + 渲染的便捷组合。
pub fn format_with_template(
  report : @moodiainfo.Report,
  text : String,
) -> Result[String, TemplateError] {
  match compile_template(text) {
    Err(e) => Err(e)
    Ok(template) => Ok(render_template(report, template))
  }
}

///|
fn tpl_track_matches(kind : TplKind, track : @moodiainfo.Track) -> Bool {
  match (kind, track) {
    (TplVideo, Video(_)) => true
    (TplAudio, Audio(_)) => true
    (TplSubtitle, Subtitle(_)) => true
    (TplData, Data(_)) => true
    (TplData, Chapter(_)) => true
    (TplTimecode, Timecode(_)) => true
    _ => false
  }
}

///|
/// 渲染一段：字面 / 标签 / 字段（`track` 为轨道节所用；章节节用 `chapter_index`；General 两者都忽略）。
fn tpl_render_parts(
  report : @moodiainfo.Report,
  kind : TplKind,
  track : @moodiainfo.Track?,
  chapter_index : Int32,
  parts : Array[TplPart],
) -> String {
  let sb = StringBuilder()
  for part in parts {
    match part {
      TplLit(s) => sb.write_string(s)
      TplTag(key) => sb.write_string(tpl_tag_values(report, key))
      TplField(name) =>
        match tpl_field_value(report, kind, track, chapter_index, name) {
          Some(v) => sb.write_string(v)
          None => ()
        }
    }
  }
  sb.to_string()
}
