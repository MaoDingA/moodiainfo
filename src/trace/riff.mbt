///|
/// RIFF 家族（WAV / AVI / RF64 基础）结构追踪：`RIFF|RF64 <size:le32> <form>` 根，内部 chunk `id <size:le32>`，
/// 奇数大小补 1 字节 pad；`LIST <size> <list_type>` 递归；`RF64` 的 `ds64` 给出 data 实际大小（data 声明 0xFFFFFFFF 时记为未知）。
/// 不解码采样。

///|
fn tr_le32(data : Bytes, at : Int32) -> Int64 {
  data[at].to_int64() |
  (data[at + 1].to_int64() << 8) |
  (data[at + 2].to_int64() << 16) |
  (data[at + 3].to_int64() << 24)
}

///|
fn tr_le16(data : Bytes, at : Int32) -> Int64 {
  data[at].to_int64() | (data[at + 1].to_int64() << 8)
}

///|
fn tr_ascii(data : Bytes, at : Int32, len : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<len {
    let b = data[at + i]
    if b >= 0x20 && b <= 0x7E {
      sb.write_char(b.to_char())
    } else {
      break
    }
  }
  sb.to_string()
}

///|
fn tr_riff_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  if available < 12L {
    state.stop_reason = Some("truncated_input")
    return
  }
  if !state.can_add() {
    return
  }
  let riff_kind = tr_ascii4(data, 0)
  let form = tr_ascii4(data, 8)
  let declared = tr_le32(data, 4)
  // RIFF 声明的大小不含前 8 字节
  let size = match tr_add(declared, 8L) {
    Some(v) => v
    None => {
      state.invalid = true
      return
    }
  }
  let (elem_end, truncated) = match tr_element_end(0L, size, 12, available) {
    Ok(pair) => pair
    Err(_) => {
      state.invalid = true
      return
    }
  }
  let root : TraceNode = {
    kind: "list",
    name: riff_kind,
    offset: 0L,
    size: elem_end,
    header_size: 12,
    size_known: true,
    truncated,
    fields: [{ key: "form_type", value: form, }],
    children: [],
  }
  state.add()
  // data 块声明 0xFFFFFFFF（RF64）时 size 记为到末尾、size_known=false；ds64 的 data_size 只记在 ds64 节点上，不改 data（如实）
  tr_riff_range(data, state, root.children, 12L, elem_end, 0, "")
  out.push(root)
}

///|
fn tr_riff_range(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
  start : Int64,
  end : Int64,
  depth : Int32,
  parent_list_type : String,
) -> Unit {
  let mut pos = start
  while pos < end {
    if end - pos < 8L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let id = tr_ascii4(data, off)
    let declared = tr_le32(data, off + 4)
    let is_list = id == "LIST"
    let header = if is_list { 12 } else { 8 }
    if is_list && end - pos < 12L {
      state.stop_reason = Some("truncated_input")
      return
    }
    let size_known = declared != 0xFFFFFFFFL
    let size = if size_known { declared + 8L } else { end - pos }
    let (body_end, truncated) = match tr_element_end(pos, size, header, end) {
      Ok(pair) => pair
      Err(_) => {
        state.invalid = true
        return
      }
    }
    // 奇数载荷补 1 字节 pad：对齐后的下一个 chunk 起点
    let body_len = body_end - pos - 8L
    let padded_end = if body_len % 2L == 1L {
      match tr_add(body_end, 1L) {
        Some(v) => if v > end { end } else { v }
        None => end
      }
    } else {
      body_end
    }
    let node : TraceNode = {
      kind: if is_list {
        "list"
      } else {
        "chunk"
      },
      name: if is_list {
        "LIST"
      } else {
        id
      },
      offset: pos,
      size: body_end - pos,
      header_size: header,
      size_known,
      truncated,
      fields: [],
      children: [],
    }
    if body_len % 2L == 1L {
      node.fields.push({ key: "pad", value: "1", })
    }
    state.add()
    let body = pos.to_int() + 8
    if is_list && depth + 1 > state.limits.max_depth {
      state.stop_reason = Some("max_depth")
      node.fields.push({ key: "list_type", value: tr_ascii4(data, off + 8), })
    } else if is_list {
      let list_type = tr_ascii4(data, off + 8)
      node.fields.push({ key: "list_type", value: list_type, })
      tr_riff_range(
        data,
        state,
        node.children,
        pos + 12L,
        body_end,
        depth + 1,
        list_type,
      )
    } else {
      tr_riff_fields(data, node, body, body_end.to_int(), parent_list_type)
    }
    out.push(node)
    if state.stop_now {
      return
    }
    pos = padded_end
  }
}

///|
/// 关键头字段：`fmt ` / `ds64` / AVI `strh` / `strf` / `avih` / INFO 列表项；其它 chunk 不解码。
fn tr_riff_fields(
  data : Bytes,
  node : TraceNode,
  body : Int32,
  body_end : Int32,
  parent_list_type : String,
) -> Unit {
  let have = body_end - body
  match node.name {
    "fmt " =>
      if have >= 16 {
        node.fields.push({
          key: "format_tag",
          value: tr_le16(data, body).to_string(),
        })
        node.fields.push({
          key: "channels",
          value: tr_le16(data, body + 2).to_string(),
        })
        node.fields.push({
          key: "samples_per_sec",
          value: tr_le32(data, body + 4).to_string(),
        })
        node.fields.push({
          key: "bits_per_sample",
          value: tr_le16(data, body + 14).to_string(),
        })
      }
    "ds64" =>
      if have >= 12 {
        node.fields.push({
          key: "riff_size",
          value: tr_le32(data, body).to_string(),
        })
        node.fields.push({
          key: "data_size",
          value: tr_le32(data, body + 4).to_string(),
        })
        node.fields.push({
          key: "sample_count",
          value: tr_le32(data, body + 8).to_string(),
        })
      }
    "avih" =>
      if have >= 40 {
        node.fields.push({
          key: "micro_sec_per_frame",
          value: tr_le32(data, body).to_string(),
        })
        node.fields.push({
          key: "max_bytes_per_sec",
          value: tr_le32(data, body + 4).to_string(),
        })
        node.fields.push({
          key: "flags",
          value: tr_le32(data, body + 12).to_string(),
        })
        node.fields.push({
          key: "total_frames",
          value: tr_le32(data, body + 16).to_string(),
        })
        node.fields.push({
          key: "streams",
          value: tr_le32(data, body + 24).to_string(),
        })
        node.fields.push({
          key: "width",
          value: tr_le32(data, body + 32).to_string(),
        })
        node.fields.push({
          key: "height",
          value: tr_le32(data, body + 36).to_string(),
        })
      }
    "strh" =>
      if have >= 48 {
        node.fields.push({ key: "fcc_type", value: tr_ascii4(data, body), })
        node.fields.push({
          key: "fcc_handler",
          value: tr_ascii4(data, body + 4),
        })
        node.fields.push({
          key: "scale",
          value: tr_le32(data, body + 20).to_string(),
        })
        node.fields.push({
          key: "rate",
          value: tr_le32(data, body + 24).to_string(),
        })
        node.fields.push({
          key: "length",
          value: tr_le32(data, body + 32).to_string(),
        })
      }
    "strf" =>
      // 视频位图头（40 字节）或波形格式扩展（18 字节）：按父 LIST 的 strh 类型不可知，这里按长度判
      if have >= 40 && tr_le32(data, body) == 40L {
        node.fields.push({
          key: "bi_width",
          value: tr_le32(data, body + 4).to_string(),
        })
        node.fields.push({
          key: "bi_height",
          value: tr_le32(data, body + 8).to_string(),
        })
        node.fields.push({
          key: "bi_bit_count",
          value: tr_le16(data, body + 14).to_string(),
        })
        node.fields.push({
          key: "bi_compression",
          value: tr_ascii4(data, body + 16),
        })
      } else if have >= 18 {
        node.fields.push({
          key: "format_tag",
          value: tr_le16(data, body).to_string(),
        })
        node.fields.push({
          key: "channels",
          value: tr_le16(data, body + 2).to_string(),
        })
        node.fields.push({
          key: "samples_per_sec",
          value: tr_le32(data, body + 4).to_string(),
        })
      }
    _ =>
      // INFO 列表里的条目（INAM / IART / ICMT …）载荷是文本
      if parent_list_type == "INFO" &&
        node.name.has_prefix("I") &&
        have > 0 &&
        node.name.length() == 4 {
        let text = tr_ascii(data, body, have)
        if !(text is "") {
          node.fields.push({ key: "text", value: text, })
        }
      }
  }
}
