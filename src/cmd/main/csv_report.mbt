///|
// csv_report.mbt — CSV 输出（RFC 4180）：稳定表头，一条事实一行；多文件只打一次表头。
// 字段：schema_version,path,section,track_index,track_id,track_kind,field,value。
// 转义：含 `,` `"` `\r` `\n` 时整体双引号包裹，`"` 双写成 `""`；Int64 等值已是原样文本，不经浮点。

///|
fn csv_header() -> String {
  "schema_version,path,section,track_index,track_id,track_kind,field,value"
}

///|
fn csv_cell(s : String) -> String {
  if s.contains(",") || s.contains("\"") || s.contains("\r") || s.contains("\n") {
    // 逐字符：`"` 双写成 `""`，整体再用 `"` 包起来
    let out = StringBuilder()
    out <+ "\""
    for ch in s {
      if ch == '"' {
        out <+ "\"\""
      } else {
        out.write_char(ch)
      }
    }
    out <+ "\""
    out.to_string()
  } else {
    s
  }
}

///|
/// 一条事实一行（不含换行）
fn csv_fact_line(path : String, f : Fact) -> String {
  let cells = [
    csv_cell(@moodiainfo.schema_version),
    csv_cell(path),
    csv_cell(f.section),
    csv_cell(f.track_index.to_string()),
    csv_cell(f.track_id.to_string()),
    csv_cell(f.track_kind),
    csv_cell(f.field),
    csv_cell(f.value),
  ]
  cells.join(",")
}

///|
/// 一个文件的事实行 → CSV 文本（不含表头，每行以 \r\n 结尾，RFC 4180）
fn csv_report(path : String, facts : Array[Fact]) -> String {
  let out = StringBuilder()
  for f in facts {
    out.write_string(csv_fact_line(path, f))
    out <+ "\r\n"
  }
  out.to_string()
}
