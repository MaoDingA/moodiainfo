///|
// codecs.mbt — 长尾音频编码与字幕流的只读解析子包：WavPack / Monkey's Audio / DSD（DSF、DSDIFF）/ AMR / PGS / VobSub 索引。
// 全部同步纯函数，只读传入字节；取不到的事实不补默认值；所有偏移 / 长度先比后加，循环恒前进；超上限 / 截断 / 非法结构如实停下并标明。

///|
/// 自家 schema 版本。改了格式就升。
pub let codecs_schema_version : String = "1.0"

///|
/// 解析上限：防畸形输入放大或死循环。
#derive(Debug, Eq)
pub(all) struct CodecLimits {
  /// 列出的块 / 帧 / 页 / 段 / 索引条目数上限。默认 65536。
  max_items : Int32
  /// 异步入口最多读入分析的字节数；同步入口不受此限。默认 64 MiB。
  max_bytes : Int64
  /// 单条文本行（VobSub 索引）的字节上限。默认 4096。
  max_line : Int32
}

///|
/// 默认上限：条目 65536、读入 64 MiB、行 4096。
pub fn CodecLimits::default() -> CodecLimits {
  { max_items: 65536, max_bytes: 67108864L, max_line: 4096, }
}

///|
/// 一条事实：键是本包定义的名字，值是按原值格式化的文本。
#derive(Debug, Eq)
pub(all) struct CodecField {
  key : String
  value : String
}

///|
/// 一个条目：WavPack 块 / AMR 帧 / PGS 显示单元 / VobSub 索引条目等。
#derive(Debug, Eq)
pub(all) struct CodecItem {
  /// 条目种类：`block` / `frame` / `display_unit` / `cue` / `track`。
  kind : String
  /// 起始偏移（含头）
  offset : Int64
  /// 总大小（含头）；声明超出可用数据时为可用部分。
  size : Int64
  /// 条目字段。
  fields : Array[CodecField]
  /// 声明大小是否超出可用数据。
  truncated : Bool
}

///|
/// 一次解析的结果。
#derive(Debug, Eq)
pub(all) struct CodecReport {
  schema_version : String
  /// `wavpack` / `ape` / `dsf` / `dsdiff` / `amr_nb` / `amr_wb` / `pgs` / `vobsub_idx` / `unknown`
  kind : String
  /// 输入总大小
  total_size : Int64
  /// 实际分析到的字节数（停下时是停下的位置）
  bytes_analyzed : Int64
  /// 顶层事实（头字段与汇总）
  facts : Array[CodecField]
  /// 条目
  items : Array[CodecItem]
  /// 结构合法但按设计不列出的条目数（如 VobSub 的注释行、PGS 的未知段）
  skipped : Int32
  /// 是否提前停止
  truncated : Bool
  /// 停因：`max_items` / `max_line` / `truncated_input` / `invalid`；完整解析为 `None`
  stop_reason : String?
  /// 本次上限
  limits : CodecLimits
}

///|
/// 按魔数识别：`wvpk` → `wavpack`；`MAC ` → `ape`；`DSD ` → `dsf`；`FRM8` 且 +12 为 `DSD ` → `dsdiff`；
/// `#!AMR\n` → `amr_nb`；`#!AMR-WB\n` → `amr_wb`；`PG` 且首段类型合法 → `pgs`；首行以 `# VobSub index file` 起 → `vobsub_idx`；其它 → `unknown`。
pub fn detect_codec(data : BytesView) -> String {
  let n = data.length()
  if n >= 4 {
    let head = data[0:4]
    if head == b"wvpk" {
      return "wavpack"
    }
    if head == b"MAC " {
      return "ape"
    }
    if head == b"DSD " {
      return "dsf"
    }
    if head == b"FRM8" {
      return if n >= 16 && data[12:16] == b"DSD "[:] {
        "dsdiff"
      } else {
        "unknown"
      }
    }
    if head == b"#!AM" {
      if n >= 15 && data[0:15] == b"#!AMR-WB_MC1.0\n"[:] {
        return "amr_wb"
      }
      if n >= 12 && data[0:12] == b"#!AMR_MC1.0\n"[:] {
        return "amr_nb"
      }
      if n >= 9 && data[0:9] == b"#!AMR-WB\n"[:] {
        return "amr_wb"
      }
      if n >= 6 && data[0:6] == b"#!AMR\n"[:] {
        return "amr_nb"
      }
      return "unknown"
    }
    // PGS：`PG` + PTS/DTS（各 4 字节）+ 第一个段头（type u8 + size u16）；至少 13 字节，且首段类型在合法集合内
    if n >= 13 && data[0] == 0x50 && data[1] == 0x47 {
      let st = data[10].to_int()
      if st == 0x14 || st == 0x15 || st == 0x16 || st == 0x17 || st == 0x80 {
        return "pgs"
      }
      return "unknown"
    }
    if n >= 19 && data[0:19] == b"# VobSub index file"[:] {
      return "vobsub_idx"
    }
  }
  "unknown"
}

///|
fn cd_report(kind : String, total : Int64, limits : CodecLimits) -> CodecReport {
  {
    schema_version: codecs_schema_version,
    kind,
    total_size: total,
    bytes_analyzed: 0L,
    facts: [],
    items: [],
    skipped: 0,
    truncated: false,
    stop_reason: None,
    limits,
  }
}

///|
/// 公共入口：按魔数分派；未知格式返回 `kind="unknown"`、空事实。
pub fn parse_codec(
  data : Bytes,
  limits~ : CodecLimits = CodecLimits::default(),
) -> CodecReport {
  let kind = detect_codec(data[:])
  match kind {
    "wavpack" => parse_wavpack(data, limits~)
    "ape" => parse_ape(data, limits~)
    "dsf" => parse_dsf(data, limits~)
    "dsdiff" => parse_dsdiff(data, limits~)
    "amr_nb" | "amr_wb" => parse_amr(data, limits~)
    "pgs" => parse_pgs(data, limits~)
    "vobsub_idx" => parse_vobsub_idx(data, limits~)
    _ => {
      let r = cd_report("unknown", data.length().to_int64(), limits)
      { ..r, bytes_analyzed: data.length().to_int64(), }
    }
  }
}

// ======== 小端 / 大端整数（无符号；超出 Int64 正数范围由调用方先比） ========

///|
fn cd_le16(d : Bytes, at : Int32) -> Int64 {
  d[at].to_int64() | (d[at + 1].to_int64() << 8)
}

///|
fn cd_le32(d : Bytes, at : Int32) -> Int64 {
  d[at].to_int64() |
  (d[at + 1].to_int64() << 8) |
  (d[at + 2].to_int64() << 16) |
  (d[at + 3].to_int64() << 24)
}

///|
/// u64 小端 → Int64；≥ 2^63 → None（不窄化、不强转）
fn cd_le64(d : Bytes, at : Int32) -> Int64? {
  let hi = cd_le32(d, at + 4)
  if hi > 0x7FFFFFFFL {
    None
  } else {
    Some(cd_le32(d, at) | (hi << 32))
  }
}

///|
fn cd_be16(d : Bytes, at : Int32) -> Int64 {
  (d[at].to_int64() << 8) | d[at + 1].to_int64()
}

///|
fn cd_be32(d : Bytes, at : Int32) -> Int64 {
  (d[at].to_int64() << 24) |
  (d[at + 1].to_int64() << 16) |
  (d[at + 2].to_int64() << 8) |
  d[at + 3].to_int64()
}

///|
/// u64 大端 → Int64；≥ 2^63 → None
fn cd_be64(d : Bytes, at : Int32) -> Int64? {
  let hi = cd_be32(d, at)
  if hi > 0x7FFFFFFFL {
    None
  } else {
    Some((hi << 32) | cd_be32(d, at + 4))
  }
}

///|
fn cd_ascii(d : Bytes, at~ : Int32, len~ : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<len {
    let b = d[at + i]
    if b >= 0x20 && b <= 0x7E {
      sb.write_char(b.to_char())
    } else {
      break
    }
  }
  sb.to_string()
}

///|
/// 受检加法：溢出 Int64 → None
fn cd_add(a : Int64, b : Int64) -> Int64? {
  if b >= 0L {
    if a > 9223372036854775807L - b {
      None
    } else {
      Some(a + b)
    }
  } else {
    Some(a + b)
  }
}

///|
/// 条目的声明结束位置：`offset + size`；溢出 / `size < 0` / 不前进 → None；超出可用 → 裁到可用并标截断。
fn cd_item_end(
  offset : Int64,
  size : Int64,
  available : Int64,
) -> Result[(Int64, Bool), Unit] {
  if size < 0L || offset < 0L || offset >= available {
    return Err(())
  }
  let end = match cd_add(offset, size) {
    Some(e) => e
    None => return Err(())
  }
  if end <= offset {
    return Err(())
  }
  if end > available {
    Ok((available, true))
  } else {
    Ok((end, false))
  }
}

///|
/// 解析期间的共享状态
priv struct CdState {
  limits : CodecLimits
  mut count : Int32
  mut skipped : Int32
  mut stop_reason : String?
}

///|
fn CdState::new(available : Int64, limits : CodecLimits) -> CdState {
  ignore(available)
  { limits, count: 0, skipped: 0, stop_reason: None, }
}

///|
fn CdState::can_add(self : CdState) -> Bool {
  if self.count >= self.limits.max_items {
    self.stop_reason = Some("max_items")
    false
  } else {
    true
  }
}

///|
fn CdState::add(self : CdState) -> Unit {
  self.count += 1
}

///|
fn CdState::stop(self : CdState, reason : String) -> Unit {
  if self.stop_reason is None {
    self.stop_reason = Some(reason)
  }
}

///|
/// 收尾：把状态写回报告
fn cd_finish(r : CodecReport, st : CdState, analyzed : Int64) -> CodecReport {
  {
    ..r,
    bytes_analyzed: analyzed,
    skipped: st.skipped,
    truncated: st.stop_reason is Some(_),
    stop_reason: st.stop_reason,
  }
}

// ======== 渲染 ========

///|
fn cd_hex32(v : Int64) -> String {
  let digits = "0123456789ABCDEF"
  let sb = StringBuilder()
  let mut shift = 28
  while shift >= 0 {
    let d = ((v >> shift) & 0xF).to_int()
    match digits.get_char(d) {
      Some(c) => sb.write_char(c)
      None => ()
    }
    shift -= 4
  }
  sb.to_string()
}

///|
fn cd_fact(facts : Array[CodecField], key : String, value : String) -> Unit {
  facts.push({ key, value, })
}

///|
/// 文本：首行 `[kind] total_size=… analyzed=… items=… skipped=…`，事实与条目逐行缩进。
pub fn codec_to_text(r : CodecReport) -> String {
  let sb = StringBuilder()
  sb.write_string(
    "[\{r.kind}] total_size=\{r.total_size} bytes_analyzed=\{r.bytes_analyzed} items=\{r.items.length()} skipped=\{r.skipped}",
  )
  if r.truncated {
    sb.write_char(' ')
    sb.write_string("truncated=true")
  }
  match r.stop_reason {
    Some(reason) => sb.write_string(" stop_reason=\{reason}")
    None => ()
  }
  sb.write_string(" schema_version=\{r.schema_version}\n")
  for f in r.facts {
    sb.write_string("  \{f.key}: \{f.value}\n")
  }
  for it in r.items {
    sb.write_string("  [\{cd_hex32(it.offset)}] \{it.kind} size=\{it.size}")
    if it.truncated {
      sb.write_string(" (truncated)")
    }
    sb.write_char('\n')
    for f in it.fields {
      sb.write_string("    \{f.key}: \{f.value}\n")
    }
  }
  sb.to_string()
}

///|
fn cd_json_i64(v : Int64) -> @json.Json {
  @json.Json::number(v.to_double(), repr=v.to_string())
}

///|
fn cd_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn cd_json_fields(fields : Array[CodecField]) -> @json.Json {
  let arr : Array[(String, @json.Json)] = []
  for f in fields {
    arr.push((f.key, @json.Json::string(f.value)))
  }
  cd_json_object(arr)
}

///|
fn cd_json_items(items : Array[CodecItem]) -> Array[@json.Json] {
  items.map(fn(it) {
    cd_json_object([
      ("kind", @json.Json::string(it.kind)),
      ("offset", cd_json_i64(it.offset)),
      ("size", cd_json_i64(it.size)),
      ("truncated", @json.Json::boolean(it.truncated)),
      ("fields", cd_json_fields(it.fields)),
    ])
  })
}

///|
/// 自家 JSON：键序 `schema_version` / `kind` / `total_size` / `bytes_analyzed` / `skipped` / `truncated` / `stop_reason` / `facts` / `items`。
pub fn codec_to_json(r : CodecReport) -> @json.Json {
  let stop = match r.stop_reason {
    Some(reason) => @json.Json::string(reason)
    None => @json.Json::null()
  }
  cd_json_object([
    ("schema_version", @json.Json::string(r.schema_version)),
    ("kind", @json.Json::string(r.kind)),
    ("total_size", cd_json_i64(r.total_size)),
    ("bytes_analyzed", cd_json_i64(r.bytes_analyzed)),
    ("skipped", @json.Json::number(r.skipped.to_int64().to_double())),
    ("truncated", @json.Json::boolean(r.truncated)),
    ("stop_reason", stop),
    ("facts", cd_json_fields(r.facts)),
    ("items", @json.Json::array(cd_json_items(r.items))),
  ])
}

///|
pub fn codec_to_json_string(r : CodecReport, indent~ : Int32 = 2) -> String {
  codec_to_json(r).stringify(indent~)
}

///|
/// 找字符首次出现位置
fn cd_find_char(s : String, c : Char) -> Int32? {
  let mut i = 0
  let n = s.length()
  while i < n {
    if s[i].to_int() == c.to_int() {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// 文本里控制字符的转义（用于文本索引条目值）
fn cd_escape(s : String) -> String {
  let sb = StringBuilder()
  for c in s {
    let code = c.to_int()
    if code < 0x20 || code == 0x7F || (code >= 0x80 && code <= 0x9F) {
      if code == 9 {
        sb.write_string("\\t")
      } else if code == 10 {
        sb.write_string("\\n")
      } else if code == 13 {
        sb.write_string("\\r")
      } else {
        sb.write_string("\\u{\{code}}")
      }
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}
