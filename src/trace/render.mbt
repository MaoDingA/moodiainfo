///|
/// 文本渲染（确定性）：首行格式 / 总大小 / 分析字节 / 是否截断 / 停止原因，然后每个元素一行——
/// 两空格一级缩进、`[十六进制偏移 8 位]`、`size=` 十进制右对齐 10、名字、`fields` 以 `key=value` 空格分隔；
/// 声明到末尾的元素加 ` (to-end)`，被裁短的加 ` (truncated)`。

///|
/// 无符号整数 → 大写十六进制（无前导零；0 → "0"）。
fn tr_hex_u64(v : UInt64) -> String {
  if v == 0UL {
    return "0"
  }
  let digits = "0123456789ABCDEF"
  let mut n = v
  let sb = StringBuilder()
  while n != 0UL {
    let d = (n % 16UL).to_int()
    // 从低位往高位收集，最后反转
    sb.write_char(digits.get_char(d).unwrap_or('0'))
    n = n / 16UL
  }
  let raw = sb.to_string()
  let out = StringBuilder()
  let len = raw.length()
  let mut i = len - 1
  while i >= 0 {
    out.write_char(raw.get_char(i).unwrap_or('0'))
    i -= 1
  }
  out.to_string()
}

///|
fn tr_hex8(offset : Int64) -> String {
  let mut s = tr_hex_u64(offset.reinterpret_as_uint64())
  while s.length() < 8 {
    s = "0" + s
  }
  s
}

///|
fn tr_pad10(v : Int64) -> String {
  let mut s = v.to_string()
  while s.length() < 10 {
    s = " " + s
  }
  s
}

///|
fn tr_node_lines(node : TraceNode, depth : Int32, out : Array[String]) -> Unit {
  let sb = StringBuilder()
  for _ in 0..<depth {
    sb.write_string("  ")
  }
  sb.write_string(
    "[\{tr_hex8(node.offset)}] size=\{tr_pad10(node.size)} \{node.name}",
  )
  if !node.size_known {
    sb.write_string(" (to-end)")
  }
  if node.truncated {
    sb.write_string(" (truncated)")
  }
  for field in node.fields {
    sb.write_string(" \{field.key}=\{field.value}")
  }
  out.push(sb.to_string())
  for child in node.children {
    tr_node_lines(child, depth + 1, out)
  }
}

///|
/// 纯文本；末尾带换行。同一报告渲染两次逐字节相同。
pub fn trace_to_text(report : TraceReport) -> String {
  let lines : Array[String] = []
  let head = "format=\{report.format} total_size=\{report.total_size} bytes_analyzed=\{report.bytes_analyzed} nodes=\{tr_count_nodes(report.nodes)} truncated=\{report.truncated}\{match report.stop_reason { Some(r) => " stop_reason=\{r}" ; None => "" }} schema_version=\{report.schema_version}"
  lines.push(head)
  for node in report.nodes {
    tr_node_lines(node, 0, lines)
  }
  lines.join("\n") + "\n"
}

///|
/// 节点总数（含所有层）。
pub fn tr_count_nodes(nodes : Array[TraceNode]) -> Int32 {
  let mut n = 0
  for node in nodes {
    n += 1
    n += tr_count_nodes(node.children)
  }
  n
}

///|
/// JSON：顶层键按固定顺序 `schema_version` / `format` / `total_size` / `bytes_analyzed` / `truncated` / `stop_reason` / `limits` / `nodes`；
/// 节点键 `kind` / `name` / `offset` / `size` / `header_size` / `size_known` / `truncated` / `fields` / `children`；
/// 字段 `[{"key":…,"value":…}]`；Int64 原样写成数字（不经 Double）。转义交给 `@json`。
pub fn trace_to_json(report : TraceReport) -> @json.Json {
  let nodes : Array[@json.Json] = []
  for node in report.nodes {
    nodes.push(tr_node_json(node))
  }
  tr_json_object([
    ("schema_version", @json.Json::string(report.schema_version)),
    ("format", @json.Json::string(report.format)),
    ("total_size", tr_json_i64(report.total_size)),
    ("bytes_analyzed", tr_json_i64(report.bytes_analyzed)),
    ("truncated", @json.Json::boolean(report.truncated)),
    ("stop_reason", tr_json_opt(report.stop_reason)),
    (
      "limits",
      tr_json_object([
        (
          "max_depth",
          @json.Json::number(report.limits.max_depth.to_int64().to_double()),
        ),
        (
          "max_nodes",
          @json.Json::number(report.limits.max_nodes.to_int64().to_double()),
        ),
        ("max_bytes", tr_json_i64(report.limits.max_bytes)),
      ]),
    ),
    ("nodes", @json.Json::array(nodes)),
  ])
}

///|
/// JSON 文本；`indent` 是缩进空格数，缺省 2。
pub fn trace_to_json_string(
  report : TraceReport,
  indent~ : Int32 = 2,
) -> String {
  trace_to_json(report).stringify(indent~)
}

///|
fn tr_node_json(node : TraceNode) -> @json.Json {
  let fields : Array[@json.Json] = []
  for f in node.fields {
    fields.push(
      tr_json_object([
        ("key", @json.Json::string(f.key)),
        ("value", @json.Json::string(f.value)),
      ]),
    )
  }
  let children : Array[@json.Json] = []
  for c in node.children {
    children.push(tr_node_json(c))
  }
  tr_json_object([
    ("kind", @json.Json::string(node.kind)),
    ("name", @json.Json::string(node.name)),
    ("offset", tr_json_i64(node.offset)),
    ("size", tr_json_i64(node.size)),
    ("header_size", @json.Json::number(node.header_size.to_int64().to_double())),
    ("size_known", @json.Json::boolean(node.size_known)),
    ("truncated", @json.Json::boolean(node.truncated)),
    ("fields", @json.Json::array(fields)),
    ("children", @json.Json::array(children)),
  ])
}

///|
fn tr_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
/// Int64 原样写成 JSON 数字（不经 Double，大整数不丢位）。
fn tr_json_i64(value : Int64) -> @json.Json {
  @json.Json::number(value.to_double(), repr=value.to_string())
}

///|
fn tr_json_opt(value : String?) -> @json.Json {
  match value {
    Some(text) => @json.Json::string(text)
    None => @json.null
  }
}
