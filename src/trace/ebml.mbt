///|
/// EBML（Matroska / WebM）结构追踪：元素 = VINT id + VINT size + 载荷；VINT 长度由首字节前导零决定（1–8 字节），
/// size VINT 全 1 表示未知尺寸（到父 / 输入末尾）。只按元素 ID 下钻已知容器、抽已知叶的关键值；
/// 非法 VINT（长度 > 8、长度超出可用）记为 invalid / truncated 并停止，不死循环。

///|
/// VINT 解析结果：(值, 字节长度, 是否未知尺寸标记)。
fn tr_vint(
  data : Bytes,
  at : Int32,
  end : Int32,
  keep_marker~ : Bool = false,
) -> Result[(Int64, Int32, Bool), Unit] {
  if at >= end {
    return Err(())
  }
  let first = data[at].to_int()
  if first == 0 {
    // 首字节为 0：前导零 ≥ 8，非法
    return Err(())
  }
  let mut len = 1
  let mut mask = 0x80
  while (first & mask) == 0 {
    len += 1
    mask = mask >> 1
  }
  if len > 8 || at + len > end {
    return Err(())
  }
  let mut value : Int64 = if keep_marker {
    first.to_int64()
  } else {
    (first & (mask - 1)).to_int64()
  }
  for i in 1..<len {
    value = (value << 8) | data[at + i].to_int64()
  }
  // 去 marker 后的数据位全 1 = 未知尺寸（只对 size VINT 有意义）
  let unknown = !keep_marker && value == (1L << (7 * len)) - 1L
  Ok((value, len, unknown))
}

///|
/// 元素 ID → 名（Matroska / WebM 常见元素）；未知 ID 用十六进制。
fn tr_ebml_name(id : Int64) -> String {
  match id {
    0x1A45DFA3L => "EBML"
    0x4286L => "EBMLVersion"
    0x42F7L => "EBMLMaxIDLength"
    0x42F2L => "EBMLMaxSizeLength"
    0x4282L => "DocType"
    0x4287L => "DocTypeVersion"
    0x4285L => "DocTypeReadVersion"
    0x18538067L => "Segment"
    0x114D9B74L => "SeekHead"
    0x4DBBL => "Seek"
    0x53ABL => "SeekID"
    0x53ACL => "SeekPosition"
    0x1549A966L => "Info"
    0x2AD7B1L => "TimecodeScale"
    0x4489L => "Duration"
    0x4D80L => "MuxingApp"
    0x5741L => "WritingApp"
    0x73A4L => "SegmentUID"
    0x1654AE6BL => "Tracks"
    0xAEL => "TrackEntry"
    0xD7L => "TrackNumber"
    0x73C5L => "TrackUID"
    0x83L => "TrackType"
    0x86L => "CodecID"
    0x258688L => "CodecName"
    0x9CL => "LacingNumber"
    0xE0L => "Video"
    0xB0L => "PixelWidth"
    0xBAL => "PixelHeight"
    0x54B0L => "DisplayWidth"
    0x54BAL => "DisplayHeight"
    0xE1L => "Audio"
    0xB5L => "SamplingFrequency"
    0x9FL => "Channels"
    0x6264L => "BitDepth"
    0x1F43B675L => "Cluster"
    0xE7L => "Timecode"
    0xA3L => "SimpleBlock"
    0xA0L => "BlockGroup"
    0xA1L => "Block"
    0x1C53BB6BL => "Cues"
    0xBBL => "CuePoint"
    0x1043A770L => "Chapters"
    0x1254C367L => "Tags"
    0x1941A469L => "Attachments"
    0xECL => "Void"
    _ => "0x\{tr_hex_u64(id.reinterpret_as_uint64())}"
  }
}

///|
fn tr_ebml_is_container(name : String) -> Bool {
  match name {
    "EBML"
    | "Segment"
    | "SeekHead"
    | "Seek"
    | "Info"
    | "Tracks"
    | "TrackEntry"
    | "Video"
    | "Audio"
    | "Cluster"
    | "BlockGroup"
    | "Cues"
    | "CuePoint"
    | "Chapters"
    | "Tags"
    | "Attachments" => true
    _ => false
  }
}

///|
/// 叶元素的值类型（只对已知 ID）。
fn tr_ebml_value_kind(name : String) -> String {
  match name {
    "DocType" | "MuxingApp" | "WritingApp" | "CodecID" | "CodecName" => "string"
    "Duration" | "SamplingFrequency" => "float"
    "SegmentUID" => "binary"
    "SimpleBlock" | "Block" | "SeekID" | "Void" => "binary"
    _ => "uint"
  }
}

///|
fn tr_ebml_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  tr_ebml_range(data, state, out, 0L, state.available, 0)
}

///|
fn tr_ebml_range(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
  start : Int64,
  end : Int64,
  depth : Int32,
) -> Unit {
  let mut pos = start
  while pos < end {
    if end - pos < 2L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let (id, id_len) = match
      tr_vint(data, off, end.to_int(), keep_marker=true) {
      Ok(triple) => (triple.0, triple.1)
      Err(_) => {
        state.invalid = true
        return
      }
    }
    let (size_val, size_len, unknown) = match
      tr_vint(data, off + id_len, end.to_int()) {
      Ok(triple) => triple
      Err(_) => {
        state.invalid = true
        return
      }
    }
    let header = id_len + size_len
    let name = tr_ebml_name(id)
    // 未知尺寸只允许在容器上（规范如此）；叶元素遇到未知尺寸按非法处理
    if unknown && !tr_ebml_is_container(name) {
      state.invalid = true
      return
    }
    let size_known = !unknown
    let size = if unknown { end - pos } else { size_val + header.to_int64() }
    let (elem_end, truncated) = match tr_element_end(pos, size, header, end) {
      Ok(pair) => pair
      Err(_) => {
        state.invalid = true
        return
      }
    }
    let node : TraceNode = {
      kind: "ebml",
      name,
      offset: pos,
      size: elem_end - pos,
      header_size: header,
      size_known,
      truncated,
      fields: [
        { key: "id", value: "0x\{tr_hex_u64(id.reinterpret_as_uint64())}", },
      ],
      children: [],
    }
    state.add()
    if tr_ebml_is_container(name) && depth + 1 > state.limits.max_depth {
      state.stop_reason = Some("max_depth")
    } else if tr_ebml_is_container(name) {
      tr_ebml_range(
        data,
        state,
        node.children,
        pos + header.to_int64(),
        elem_end,
        depth + 1,
      )
    } else {
      tr_ebml_fields(data, node, pos.to_int() + header, elem_end.to_int())
    }
    out.push(node)
    if state.stop_now {
      return
    }
    pos = elem_end
  }
}

///|
fn tr_ebml_fields(
  data : Bytes,
  node : TraceNode,
  body : Int32,
  body_end : Int32,
) -> Unit {
  let have = body_end - body
  if have <= 0 {
    return
  }
  match tr_ebml_value_kind(node.name) {
    "uint" => {
      let mut v = 0L
      let mut overflow = false
      for i in 0..<have {
        if i >= 8 {
          overflow = true
          break
        }
        v = (v << 8) | data[body + i].to_int64()
        if v < 0L {
          overflow = true
          break
        }
      }
      if !overflow {
        node.fields.push({ key: "value", value: v.to_string(), })
      } else {
        node.fields.push({ key: "value", value: "(exceeds 64 bits)", })
      }
    }
    "float" =>
      if have == 4 {
        let bits = tr_be32(data, body)
        node.fields.push({ key: "value", value: tr_float32(bits), })
      } else if have == 8 {
        let bits = tr_be64(data, body)
        node.fields.push({
          key: "value",
          value: bits.reinterpret_as_double().to_string(),
        })
      }
    "string" =>
      // ASCII 可打印部分；非 ASCII 用 ?，不猜编码
      node.fields.push({ key: "value", value: tr_ascii(data, body, have), })
    _ => node.fields.push({ key: "payload_bytes", value: have.to_string(), })
  }
}

///|
/// IEEE 754 单精度 → 文本（经 Double，只用于显示）。
fn tr_float32(bits : Int64) -> String {
  let sign = bits & 0x80000000L
  let exp = bits & 0x7F800000L
  let frac = bits & 0x007FFFFFL
  let value = if exp == 0L {
    // 非规格化 / 零：按 Double 精确表示
    let d = frac.to_double() * 1.401298464324817e-45
    d
  } else {
    let e = (exp >> 23).to_int() - 150
    let d = (frac | 0x800000L).to_double() * tr_pow2(e)
    d
  }
  if sign != 0L {
    (-value).to_string()
  } else {
    value.to_string()
  }
}

///|
fn tr_pow2(e : Int32) -> Double {
  let mut v = 1.0
  let mut k = e
  if k < 0 {
    while k < 0 {
      v = v / 2.0
      k += 1
    }
  } else {
    while k > 0 {
      v = v * 2.0
      k -= 1
    }
  }
  v
}
