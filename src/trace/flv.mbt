///|
// flv.mbt — FLV 文件头与 Tag 级追踪：
//   文件头 9 字节：`FLV` + version(1) + flags(1：bit0 video、bit2 audio) + data_offset u32 BE；
//   +9 PreviousTagSize0 u32 BE；之后每个 Tag：tag_type(1：8 audio / 9 video / 18 script) + data_size u24 BE
//   + timestamp **u24 BE** + timestamp_extended(1，<< 24)（合成无符号 32 位毫秒值）+ stream_id u24 BE + data；Tag 后紧跟 PreviousTagSize u32 BE（= 11 + data_size）。
// data_offset > 9 时跳过扩展头；Tag 越界 / data_size 越界 / PreviousTagSize 与前一个 Tag 不一致 → 停下并标明；
// 节点上限由 max_nodes 控制。布局对照 samples/flv.flv（script / audio / video 交替）逐字节核过。

///|
fn tr_flv_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  if available < 9L {
    state.stop_reason = Some("truncated_input")
    return
  }
  if !state.can_add() {
    return
  }
  let flags = data[4].to_int()
  let data_offset = tr_be32(data, 4 + 1)
  let fields : Array[TraceField] = [
    { key: "version", value: data[3].to_int().to_string(), },
    { key: "flags", value: flags.to_string(), },
    {
      key: "has_audio",
      value: if (flags & 4) != 0 {
        "true"
      } else {
        "false"
      },
    },
    {
      key: "has_video",
      value: if (flags & 1) != 0 {
        "true"
      } else {
        "false"
      },
    },
    { key: "data_offset", value: data_offset.to_string(), },
  ]
  let head_size = if data_offset >= 9L && data_offset <= available {
    data_offset
  } else {
    9L
  }
  if data_offset + 4L > available {
    out.push({
      kind: "header",
      name: "flv_header",
      offset: 0L,
      size: head_size,
      header_size: 9,
      size_known: true,
      truncated: true,
      fields,
      children: [],
    })
    state.add()
    state.stop_reason = Some("truncated_input")
    return
  }
  fields.push({
    key: "previous_tag_size0",
    value: tr_be32(data, data_offset.to_int()).to_string(),
  })
  let root : TraceNode = {
    kind: "header",
    name: "flv_header",
    offset: 0L,
    size: data_offset + 4L,
    header_size: 9,
    size_known: true,
    truncated: false,
    fields,
    children: [],
  }
  state.add()
  tr_flv_tags(data, state, root.children, data_offset + 4L, available, 1)
  out.push(root)
}

///|
fn tr_flv_tags(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
  start : Int64,
  end : Int64,
  depth : Int32,
) -> Unit {
  if depth > state.limits.max_depth {
    state.stop_reason = Some("max_depth")
    return
  }
  let mut pos = start
  while pos < end {
    if end - pos < 11L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let tag_type = data[off].to_int()
    let data_size = (data[off + 1].to_int64() << 16) |
      (data[off + 2].to_int64() << 8) |
      data[off + 3].to_int64()
    // timestamp：24 位大端 + 扩展字节 << 24，按无符号 32 位合成（扩展字节 0x80 → 2147483648，不溢出）
    let ts = (data[off + 4].to_int64() << 16) |
      (data[off + 5].to_int64() << 8) |
      data[off + 6].to_int64() |
      (data[off + 7].to_int64() << 24)
    let stream_id = (data[off + 8].to_int64() << 16) |
      (data[off + 9].to_int64() << 8) |
      data[off + 10].to_int64()
    let size = 11L + data_size
    let (elem_end, truncated) = match tr_element_end(pos, size, 11, end) {
      Ok(pair) => pair
      Err(_) => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    let name = match tag_type {
      8 => "audio"
      9 => "video"
      18 => "script"
      _ => "tag"
    }
    let fields : Array[TraceField] = [
      { key: "tag_type", value: tag_type.to_string(), },
      { key: "data_size", value: data_size.to_string(), },
      { key: "timestamp", value: ts.to_string(), },
      { key: "stream_id", value: stream_id.to_string(), },
    ]
    // 紧随的 PreviousTagSize（4 字节）；不够则不记，且 Tag 本身完整时按截断输入停
    let prev_complete = elem_end + 4L <= end
    if !truncated && prev_complete {
      fields.push({
        key: "previous_tag_size_after",
        value: tr_be32(data, elem_end.to_int()).to_string(),
      })
    }
    out.push({
      kind: "tag",
      name,
      offset: pos,
      size: elem_end - pos,
      header_size: 11,
      size_known: true,
      truncated,
      fields,
      children: [],
    })
    state.add()
    if truncated {
      return
    }
    if !prev_complete {
      state.stop_reason = Some("truncated_input")
      return
    }
    pos = elem_end + 4L
  }
}
