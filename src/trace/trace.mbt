///|
/// 自家追踪 schema 版本。0.x 不稳，改了格式就升。
pub let trace_schema_version : String = "1.0"

///|
/// 解析上限：防止畸形输入放大或死循环。超限时解析停止，报告标 `truncated=true` 与 `stop_reason`。
#derive(Debug, Eq)
pub(all) struct TraceLimits {
  /// 嵌套深度上限（根节点为 0）。默认 16。
  max_depth : Int32
  /// 节点总数上限（含所有层）。默认 4096。
  max_nodes : Int32
  /// 异步入口最多读入分析的字节数；同步入口不受此限（分析整个输入）。默认 64 MiB。
  max_bytes : Int64
}

///|
/// 默认上限：深度 16、节点 4096、异步读入 64 MiB。
pub fn TraceLimits::default() -> TraceLimits {
  { max_depth: 16, max_nodes: 4096, max_bytes: 67108864L, }
}

///|
/// 一个关键头字段：键是本包定义的名字，值是按原值格式化的文本（整数 / 十六进制 / 字符串原样）。
#derive(Debug, Eq)
pub(all) struct TraceField {
  key : String
  value : String
}

///|
/// 一个结构元素（盒 / 块 / EBML 元素 / 元数据块 / 帧区）。
#derive(Debug, Eq)
pub(all) struct TraceNode {
  /// 元素种类：`"box"`（ISO BMFF）/ `"chunk"`（RIFF / RealMedia）/ `"list"`（RIFF LIST）/ `"ebml"` / `"block"`（FLAC）/ `"frames"`（FLAC 音频帧区）/
  /// `"packet"`（TS / M2TS）/ `"klv"`（MXF）/ `"page"`（Ogg）/ `"object"`（ASF）/ `"header"`（FLV 文件头）/ `"tag"`（FLV）。
  kind : String
  /// 名字：fourcc / chunk id / EBML 元素名 / FLAC 块名。
  name : String
  /// 元素起始（含头），相对输入起点。
  offset : Int64
  /// 元素总大小（含头）。声明到末尾（size=0 / 未知 VINT）或声明超出可用数据时，是到末尾 / 可用末尾的实际大小。
  size : Int64
  /// 头字节数（不含子元素与载荷）。
  header_size : Int32
  /// 文件里是否显式写明了大小（ISO size=0、EBML 未知尺寸为 false）。
  size_known : Bool
  /// 声明大小是否超出可用数据而被裁短。
  truncated : Bool
  /// 关键头字段。
  fields : Array[TraceField]
  /// 子元素。
  children : Array[TraceNode]
}

///|
/// 一次追踪的结果：格式、总大小、是否因上限 / 截断提前停止、结构树。
#derive(Debug, Eq)
pub(all) struct TraceReport {
  schema_version : String
  /// `"isobmff"` / `"riff"` / `"ebml"` / `"flac"` / `"mpegts"` / `"m2ts"` / `"mxf"` / `"ogg"` / `"asf"` / `"flv"` / `"realmedia"` / `"unknown"`。
  format : String
  /// 输入总大小（异步入口为读取器声明的长度）。
  total_size : Int64
  /// 实际分析的字节数（异步入口可能少于 `total_size`）。
  bytes_analyzed : Int64
  /// 解析是否提前停止（上限、截断、非法结构）。
  truncated : Bool
  /// 提前停止的原因：`"max_depth"` / `"max_nodes"` / `"truncated_input"` / `"invalid"`；完整解析为 `None`。
  stop_reason : String?
  /// 本次使用的上限。
  limits : TraceLimits
  /// 顶层元素。
  nodes : Array[TraceNode]
}

///|
/// 按魔数识别格式：字节 4..8 是已知 ISO BMFF 顶层 fourcc → `isobmff`；`RIFF` / `RF64` → `riff`；
/// `1A 45 DF A3` → `ebml`；`fLaC` → `flac`；`06 0E 2B 34` + 合法 BER → `mxf`；`OggS` → `ogg`；
/// ASF Header GUID → `asf`；`FLV` → `flv`；`.RMF` → `realmedia`；
/// `0x47` 在 4 / 196 / 388（192 字节包）→ `m2ts`；`0x47` 在 0 / 188 / 376（188 字节包）→ `mpegts`；其它 → `unknown`。
pub fn detect_format(data : BytesView) -> String {
  let n = data.length()
  if n >= 12 {
    let fourcc = data[4:8]
    if tr_is_known_top_fourcc(fourcc) {
      return "isobmff"
    }
  }
  if n >= 4 {
    let head = data[0:4]
    if head == b"RIFF" || head == b"RF64" {
      return "riff"
    }
    if head == b"\x1A\x45\xDF\xA3" {
      return "ebml"
    }
    if head == b"fLaC" {
      return "flac"
    }
    if data[0:3] == b"FLV"[:] {
      return "flv"
    }
    if head == b".RMF" {
      return "realmedia"
    }
    if head == b"OggS" {
      return "ogg"
    }
    if head == b"\x06\x0E\x2B\x34" {
      return "mxf"
    }
    if head == b"\x30\x26\xB2\x75" &&
      n >= 16 &&
      tr_is_asf_header_guid(data[0:16]) {
      return "asf"
    }
  }
  // M2TS 先于 TS：192 字节包的 0x47 在 +4；188 字节包的 0x47 在 +0。要求连续三个同步字节都对，避免把载荷里的 0x47 当包起点
  if n >= 576 && data[4] == 0x47 && data[196] == 0x47 && data[388] == 0x47 {
    return "m2ts"
  }
  if n >= 564 && data[0] == 0x47 && data[188] == 0x47 && data[376] == 0x47 {
    return "mpegts"
  }
  "unknown"
}

///|
/// 前 16 字节是否 ASF Header Object GUID（小端字节序）
fn tr_is_asf_header_guid(guid : BytesView) -> Bool {
  guid == b"\x30\x26\xB2\x75\x8E\x66\xCF\x11\xA6\xD9\x00\xAA\x00\x62\xCE\x6C"[:]
}

///|
fn tr_is_known_top_fourcc(fourcc : BytesView) -> Bool {
  let known = [
    b"ftyp", b"moov", b"mdat", b"free", b"skip", b"wide", b"styp", b"sidx", b"moof",
    b"mfra", b"pdin", b"uuid", b"cmov", b"rmra", b"scpt",
  ]
  for k in known {
    if fourcc == k {
      return true
    }
  }
  false
}

///|
/// 解析一块内存字节：按魔数分派到对应解析器；未知格式返回 `format="unknown"`、`nodes=[]`、`stop_reason=None`。
/// 同步纯函数，同一输入同一上限结果逐字节相同。
pub fn trace_bytes(
  data : Bytes,
  limits~ : TraceLimits = TraceLimits::default(),
) -> TraceReport {
  let fmt = detect_format(data[:])
  let total = data.length().to_int64()
  let state = TrState::new(total, limits)
  let nodes : Array[TraceNode] = []
  match fmt {
    "isobmff" => tr_isobmff_top(data, state, nodes)
    "riff" => tr_riff_top(data, state, nodes)
    "ebml" => tr_ebml_top(data, state, nodes)
    "flac" => tr_flac_top(data, state, nodes)
    "mpegts" | "m2ts" => tr_ts_top(data, state, nodes, fmt)
    "mxf" => tr_mxf_top(data, state, nodes)
    "ogg" => tr_ogg_top(data, state, nodes)
    "asf" => tr_asf_top(data, state, nodes)
    "flv" => tr_flv_top(data, state, nodes)
    "realmedia" => tr_rm_top(data, state, nodes)
    _ => ()
  }
  if state.invalid && state.stop_reason is None {
    state.stop_reason = Some("invalid")
  }
  let stop = match state.stop_reason {
    Some(r) => Some(r)
    None =>
      if tr_any_truncated(nodes) {
        // 有元素被裁短（声明超出可用 / 父边界）而解析本身没报错：按截断输入记
        Some("truncated_input")
      } else {
        None
      }
  }
  {
    schema_version: trace_schema_version,
    format: fmt,
    total_size: total,
    bytes_analyzed: total,
    truncated: stop is Some(_),
    stop_reason: stop,
    limits,
    nodes,
  }
}

///|
/// 解析一个读取器：先问长度，再按 `max_bytes` 读入内存分析；读到的少于长度时报告 `truncated_input`。
/// 核心解析器是同步纯函数（`trace_bytes`），这里只做读取。
pub async fn trace_reader(
  reader : &@moodiainfo.Reader,
  limits~ : TraceLimits = TraceLimits::default(),
) -> TraceReport raise @moodiainfo.ReaderError {
  let total = reader.length()
  let want = if total > limits.max_bytes { limits.max_bytes } else { total }
  let want_i32 = if want > 2147483647L { 2147483647 } else { want.to_int() }
  let data = if want_i32 <= 0 { b"" } else { reader.read(at=0, len=want_i32) }
  let report = trace_bytes(data, limits~)
  if data.length().to_int64() < total && report.stop_reason is None {
    // 读取器比读到的长：按截断输入标记（格式仍按已读字节判定）
    {
      ..report,
      total_size: total,
      bytes_analyzed: data.length().to_int64(),
      truncated: true,
      stop_reason: Some("truncated_input"),
    }
  } else {
    { ..report, total_size: total, bytes_analyzed: data.length().to_int64(), }
  }
}

///|
/// 解析过程中的共享状态（私有）：可用长度、上限、节点计数、停止原因。
priv struct TrState {
  available : Int64
  limits : TraceLimits
  mut node_count : Int32
  mut stop_reason : String?
  mut invalid : Bool
  /// 真正停止解析（节点上限 / 非法结构）；`max_depth` 只记录原因、剪掉超深的那一枝，兄弟照常
  mut stop_now : Bool
}

///|
fn TrState::new(available : Int64, limits : TraceLimits) -> TrState {
  {
    available,
    limits,
    node_count: 0,
    stop_reason: None,
    invalid: false,
    stop_now: false,
  }
}

///|
/// 还能不能再加一个节点；超限记原因并返回 false。
fn TrState::can_add(self : TrState) -> Bool {
  if self.node_count >= self.limits.max_nodes {
    self.stop_reason = Some("max_nodes")
    self.stop_now = true
    false
  } else {
    true
  }
}

///|
fn TrState::add(self : TrState) -> Unit {
  self.node_count += 1
}

///|
/// 任一节点被裁短（递归检查）。
fn tr_any_truncated(nodes : Array[TraceNode]) -> Bool {
  for n in nodes {
    if n.truncated {
      return true
    }
    if tr_any_truncated(n.children) {
      return true
    }
  }
  false
}

///|
/// 受检加法：溢出 Int64 → None。
fn tr_add(a : Int64, b : Int64) -> Int64? {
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
/// 元素声明的结束位置：`offset + size`。溢出、`size < header`、或结束不大于起点（死循环）→ None（非法）；
/// 超出可用数据 → 裁到可用末尾并标 `truncated`。
fn tr_element_end(
  offset : Int64,
  size : Int64,
  header_size : Int32,
  available : Int64,
) -> Result[(Int64, Bool), Unit] {
  if size < header_size.to_int64() || offset < 0L || offset >= available {
    return Err(())
  }
  let end = match tr_add(offset, size) {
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
