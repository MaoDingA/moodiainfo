///|
// mxf.mbt — MXF（SMPTE ST 377-1）KLV 结构追踪：Key 16 字节 Universal Label + BER 长度 + 载荷。
// BER：首字节 < 0x80 为短形式（1 字节）；0x80 不定长（本包不支持 → invalid）；否则低 7 位 = 后续长度字节数（≤ 8，> 8 → invalid）。
// 名称只给解码器实现里有的 UL（mxfdec.c 分派表 / mxfenc.c / mxf.c），分区按 byte13 / byte14 命名；GC essence 元素只报 essence_element + UL hex。
// 每条 KLV 一个节点（kind "klv"），节点上限由 max_nodes 控制；长度越界 → truncated_input；BER 非法 → invalid；校验键不以 06 0E 2B 34 起 → invalid。
// 布局对照 samples/op1a.mxf（214 个 KLV）逐字节核过。

///|
fn tr_mxf_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  let mut pos = 0L
  while pos < available {
    if available - pos < 17L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    if data[off] != 6 ||
      data[off + 1] != 0x0E ||
      data[off + 2] != 0x2B ||
      data[off + 3] != 0x34 {
      state.stop_reason = Some("invalid")
      return
    }
    let ber = data[off + 16].to_int()
    let mut ber_len = 1
    let mut size : Int64 = -1L
    if ber < 0x80 {
      size = ber.to_int64()
    } else if ber == 0x80 {
      // 不定长：本包不支持，停下
      state.stop_reason = Some("invalid")
      return
    } else {
      let n = ber & 0x7F
      if n > 8 || available - pos < 17L + n.to_int64() {
        state.stop_reason = Some("invalid")
        return
      }
      ber_len = 1 + n
      let mut v = 0L
      for i in 0..<n {
        let b = data[off + 17 + i].to_int64()
        // 超过 Int64 正数范围：不窄化、不强转
        if v > (9223372036854775807L - b) / 256L {
          state.stop_reason = Some("invalid")
          return
        }
        v = v * 256L + b
      }
      size = v
    }
    let header = (16 + ber_len).to_int64()
    let (elem_end, truncated) = match
      tr_element_end(pos, size + header, header.to_int(), available) {
      Ok(pair) => pair
      Err(_) => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    let name = tr_mxf_ul_name(data[off:off + 16].to_owned())
    let fields : Array[TraceField] = [
      { key: "ul", value: tr_hex_bytes(data, at=off, len=16), },
      { key: "ber_length_bytes", value: ber_len.to_string(), },
    ]
    if name is "header_partition" ||
      name is "body_partition" ||
      name is "footer_partition" ||
      name is "partition" {
      fields.push({
        key: "partition_status",
        value: tr_mxf_partition_status(data[off:off + 16].to_owned()),
      })
    }
    if name is "klv_fill" {
      fields.push({ key: "fill", value: "true", })
    }
    out.push({
      kind: "klv",
      name,
      offset: pos,
      size: elem_end - pos,
      header_size: header.to_int(),
      size_known: true,
      truncated,
      fields,
      children: [],
    })
    state.add()
    if truncated {
      return
    }
    pos = elem_end
  }
}

///|
/// MXF UL（16 字节）→ 名字（libavformat/mxfdec.c 分派表 + mxfenc.c / mxf.c 常量）；表外 → "klv"
fn tr_mxf_ul_name(key : Bytes) -> String {
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x01\x01\x01\x02\x03\x01\x02\x10\x01\x00\x00\x00",
    ) {
    return "klv_fill"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x05\x01\x01\x0d\x01\x02\x01\x01\x05\x01\x00",
    ) {
    return "primer_pack"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x05\x01\x01\x0d\x01\x02\x01\x01\x11\x01\x00",
    ) {
    return "random_index_pack"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x05\x01\x01\x0d\x01\x03\x01\x04\x01\x01\x00",
    ) {
    return "system_metadata_pack"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x05\x00",
    ) {
    return "essence_group"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x0c\x00",
    ) {
    return "pulldown_component"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x0f\x00",
    ) {
    return "sequence"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x11\x00",
    ) {
    return "source_clip"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x14\x00",
    ) {
    return "timecode_component"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x18\x00",
    ) {
    return "content_storage"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x23\x00",
    ) {
    return "essence_container_data"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x28\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x29\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x2f\x00",
    ) {
    return "preface_metadata"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x30\x00",
    ) {
    return "identification_metadata"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x36\x00",
    ) {
    return "package"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x37\x00",
    ) {
    return "package"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x3a\x00",
    ) {
    return "track"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x3b\x00",
    ) {
    return "track"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x3f\x00",
    ) {
    return "tagged_value"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x42\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x44\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x47\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x48\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x51\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x5b\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x5c\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x5e\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x64\x00",
    ) {
    return "generic_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x6b\x00",
    ) {
    return "mca_sub_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x6c\x00",
    ) {
    return "mca_sub_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x6d\x00",
    ) {
    return "mca_sub_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x01\x01\x01\x01\x81\x03",
    ) {
    return "ffv1_sub_descriptor"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x02\x01\x01\x10\x01\x00",
    ) {
    return "index_table_segment"
  }
  if tr_key_eq(
      key, b"\x06\x0e\x2b\x34\x02\x53\x01\x01\x0d\x01\x04\x01\x02\x02\x00\x00",
    ) {
    return "cryptographic_context"
  }
  // 分区包：byte13 = 02 Header / 03 Body / 04 Footer
  if tr_key_prefix(key, b"\x06\x0E\x2B\x34\x02\x05\x01\x01\x0D\x01\x02\x01\x01") {
    return match key[13] {
      2 => "header_partition"
      3 => "body_partition"
      4 => "footer_partition"
      _ => "partition"
    }
  }
  // GC essence 元素 key（SMPTE 379M 结构：06 0E 2B 34 | 01..07 xx | 01 01 | 0D 01 03 01 | …）：只报 essence_element，不猜编码名
  if key[0] == 6 &&
    key[1] == 0x0E &&
    key[2] == 0x2B &&
    key[3] == 0x34 &&
    key[4] >= 1 &&
    key[4] <= 7 &&
    key[6] == 1 &&
    key[7] == 1 &&
    key[8] == 0x0D &&
    key[9] == 1 &&
    key[10] == 3 &&
    key[11] == 1 {
    return "essence_element"
  }
  "klv"
}

///|
fn tr_key_eq(key : Bytes, pattern : Bytes) -> Bool {
  for i in 0..<16 {
    if key[i] != pattern[i] {
      return false
    }
  }
  true
}

///|
fn tr_key_prefix(key : Bytes, pattern : Bytes) -> Bool {
  for i in 0..<pattern.length() {
    if key[i] != pattern[i] {
      return false
    }
  }
  true
}

///|
/// 分区状态（byte14）：01 open-incomplete / 02 open-complete / 03 closed-incomplete / 04 closed-complete；表外按数字
fn tr_mxf_partition_status(key : Bytes) -> String {
  match key[14] {
    1 => "open-incomplete"
    2 => "open-complete"
    3 => "closed-incomplete"
    4 => "closed-complete"
    other => "status " + other.to_int().to_string()
  }
}

///|
/// 大写十六进制（16 字节 → 32 个字符）
fn tr_hex_bytes(data : Bytes, at~ : Int32, len~ : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<len {
    let b = data[at + i].to_int()
    let hi = tr_hex_digit((b >> 4) & 0xF)
    let lo = tr_hex_digit(b & 0xF)
    sb.write_char(hi)
    sb.write_char(lo)
  }
  sb.to_string()
}

///|
fn tr_hex_digit(d : Int32) -> Char {
  match d {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'A'
    11 => 'B'
    12 => 'C'
    13 => 'D'
    14 => 'E'
    _ => 'F'
  }
}
