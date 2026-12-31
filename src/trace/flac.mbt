///|
/// FLAC 结构追踪：`fLaC` 魔数 + 元数据块链表（头 4 字节：`is_last` 1 位 + `type` 7 位、长度 24 位大端），
/// STREAMINFO 解出关键头字段，其它块只记类型与大小；最后一个元数据块之后到输入末尾是音频帧区（只记范围，不解码）。

///|
fn tr_flac_block_name(block_type : Int64) -> String {
  match block_type {
    0L => "STREAMINFO"
    1L => "PADDING"
    2L => "APPLICATION"
    3L => "SEEKTABLE"
    4L => "VORBIS_COMMENT"
    5L => "CUESHEET"
    6L => "PICTURE"
    _ => "reserved"
  }
}

///|
fn tr_flac_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  if !state.can_add() {
    return
  }
  // 根：魔数
  let magic : TraceNode = {
    kind: "block",
    name: "fLaC",
    offset: 0L,
    size: 4L,
    header_size: 4,
    size_known: true,
    truncated: false,
    fields: [{ key: "magic", value: "fLaC", }],
    children: [],
  }
  state.add()
  // 根先挂上：后续任何提前返回都保留根与已收集的块
  out.push(magic)
  let mut pos = 4L
  let mut is_last = false
  // 元数据块挂在根节点下
  let blocks : Array[TraceNode] = magic.children
  while !is_last && pos < available {
    if available - pos < 4L {
      state.stop_reason = Some("truncated_input")
      break
    }
    if !state.can_add() {
      break
    }
    let off = pos.to_int()
    let head0 = data[off].to_int64()
    is_last = (head0 & 0x80L) != 0L
    let block_type = head0 & 0x7FL
    let length = (data[off + 1].to_int64() << 16) |
      (data[off + 2].to_int64() << 8) |
      data[off + 3].to_int64()
    let size = length + 4L
    let (elem_end, truncated) = match tr_element_end(pos, size, 4, available) {
      Ok(pair) => pair
      Err(_) => {
        state.invalid = true
        return
      }
    }
    let node : TraceNode = {
      kind: "block",
      name: tr_flac_block_name(block_type),
      offset: pos,
      size: elem_end - pos,
      header_size: 4,
      size_known: true,
      truncated,
      fields: [
        { key: "block_type", value: block_type.to_string(), },
        { key: "is_last", value: if is_last { "true" } else { "false" }, },
        { key: "length", value: length.to_string(), },
      ],
      children: [],
    }
    state.add()
    if block_type == 0L && !truncated && length >= 34L {
      tr_flac_streaminfo(data, node, off + 4)
    }
    if block_type == 127L {
      // 127 是无效值，规范禁止；如实记下并停止链表
      node.fields.push({ key: "invalid", value: "block_type 127", })
      state.invalid = true
      blocks.push(node)
      return
    }
    blocks.push(node)
    pos = elem_end
  }
  // 音频帧区：最后一个元数据块之后到输入末尾（不解码）
  if pos < available && is_last {
    if !state.can_add() {
      return
    }
    blocks.push({
      kind: "frames",
      name: "audio_frames",
      offset: pos,
      size: available - pos,
      header_size: 0,
      size_known: true,
      truncated: false,
      fields: [],
      children: [],
    })
    state.add()
  }
}

///|
/// STREAMINFO（34 字节）：min/max 块大小、min/max 帧大小、采样率 / 声道 / 位深 / 总采样、MD5。
fn tr_flac_streaminfo(data : Bytes, node : TraceNode, at : Int32) -> Unit {
  let f = node.fields
  f.push({ key: "min_blocksize", value: tr_be16(data, at).to_string(), })
  f.push({ key: "max_blocksize", value: tr_be16(data, at + 2).to_string(), })
  let min_frame = (data[at + 4].to_int64() << 16) |
    (data[at + 5].to_int64() << 8) |
    data[at + 6].to_int64()
  let max_frame = (data[at + 7].to_int64() << 16) |
    (data[at + 8].to_int64() << 8) |
    data[at + 9].to_int64()
  f.push({ key: "min_framesize", value: min_frame.to_string(), })
  f.push({ key: "max_framesize", value: max_frame.to_string(), })
  let b10 = data[at + 10].to_int64()
  let b11 = data[at + 11].to_int64()
  let b12 = data[at + 12].to_int64()
  let b13 = data[at + 13].to_int64()
  let sample_rate = (b10 << 12) | (b11 << 4) | (b12 >> 4)
  let channels = ((b12 >> 1) & 0x7L) + 1L
  let bits_per_sample = (((b12 & 0x1L) << 4) | (b13 >> 4)) + 1L
  let mut total = (b13 & 0x0FL) << 32
  for i in 14..<18 {
    total = (total << 8) | data[at + i].to_int64()
  }
  f.push({ key: "sample_rate", value: sample_rate.to_string(), })
  f.push({ key: "channels", value: channels.to_string(), })
  f.push({ key: "bits_per_sample", value: bits_per_sample.to_string(), })
  f.push({ key: "total_samples", value: total.to_string(), })
  let md5 = StringBuilder()
  for i in 18..<34 {
    md5.write_string(data[at + i].to_hex())
  }
  f.push({ key: "md5", value: md5.to_string(), })
}
