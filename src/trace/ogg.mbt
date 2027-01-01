///|
// ogg.mbt — Ogg 页级追踪（RFC 3533 §3 / §4）：页头 27 字节 + 段表 + 载荷。
//   +0 `OggS`；+4 version；+5 header_type（bit0 continued、bit1 BOS、bit2 EOS）；+6 granule_position（**有符号** i64 LE，报原值）；
//   +14 serial_number（**无符号** u32 LE）；+18 page_sequence_number（u32 LE）；+22 CRC_checksum（u32 LE，计算时字段按 0）；
//   +26 page_segments；+27 segment_table[n]；载荷 = 表项之和。页长 = 27 + n + 载荷。
// CRC-32（RFC 3533：生成多项式 0x04C11DB7、初值 0、无反射、无最终异或、CRC 字段按 0）校验失败 → 字段 crc_ok=false 并停（invalid）。
// 非 `OggS` / 截断 → 停下并标明；每页一个节点（kind "page"），节点上限由 max_nodes 控制。
// 布局对照 samples/vid.ogg（3 页：BOS / 普通 / EOS，serial 1964571910）逐字节核过。

///|
/// Ogg CRC-32（无查表，逐位；页长 ≤ 64 KiB 量级，可接受）
fn tr_ogg_crc(data : Bytes, at~ : Int32, len~ : Int32) -> Int64 {
  let mut crc = 0L
  for i in 0..<len {
    // CRC 字段（+22..+25）按 0 参与计算
    let rel = i - 22
    let b = if rel >= 0 && rel < 4 { 0 } else { data[at + i].to_int() }
    crc = crc ^ (b.to_int64() << 24)
    for _ in 0..<8 {
      if (crc & 0x80000000L) != 0L {
        crc = ((crc << 1) ^ 0x04C11DB7L) & 0xFFFFFFFFL
      } else {
        crc = (crc << 1) & 0xFFFFFFFFL
      }
    }
  }
  crc
}

///|
fn tr_ogg_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  let mut pos = 0L
  while pos < available {
    if available - pos < 27L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    if !tr_bytes_eq(data, at=off, pattern=b"OggS") {
      state.stop_reason = Some("invalid")
      return
    }
    let nseg = data[off + 26].to_int()
    let header = 27 + nseg
    let mut payload = 0L
    for i in 0..<nseg {
      payload = payload + data[off + 27 + i].to_int64()
    }
    let size = header.to_int64() + payload
    let (elem_end, truncated) = match
      tr_element_end(pos, size, header, available) {
      Ok(pair) => pair
      Err(_) => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    let ht = data[off + 5].to_int()
    let crc_stored = tr_le32(data, off + 22)
    let fields : Array[TraceField] = [
      { key: "version", value: data[off + 4].to_int().to_string(), },
      { key: "header_type", value: ht.to_string(), },
      { key: "continued", value: if (ht & 1) != 0 { "true" } else { "false" }, },
      { key: "bos", value: if (ht & 2) != 0 { "true" } else { "false" }, },
      { key: "eos", value: if (ht & 4) != 0 { "true" } else { "false" }, },
      {
        key: "granule_position",
        value: tr_le64_s(data, at=off + 6).to_string(),
      },
      { key: "serial_number", value: tr_le32(data, off + 14).to_string(), },
      {
        key: "page_sequence_number",
        value: tr_le32(data, off + 18).to_string(),
      },
      { key: "crc_checksum", value: "0x" + tr_hex8(crc_stored), },
      { key: "segment_count", value: nseg.to_string(), },
      { key: "total_payload_size", value: payload.to_string(), },
    ]
    if !truncated {
      let crc_calc = tr_ogg_crc(data, at=off, len=size.to_int())
      fields.push({
        key: "crc_ok",
        value: if crc_calc == crc_stored {
          "true"
        } else {
          "false"
        },
      })
      out.push({
        kind: "page",
        name: "ogg_page",
        offset: pos,
        size: elem_end - pos,
        header_size: header,
        size_known: true,
        truncated,
        fields,
        children: [],
      })
      state.add()
      if crc_calc != crc_stored {
        state.stop_reason = Some("invalid")
        return
      }
    } else {
      out.push({
        kind: "page",
        name: "ogg_page",
        offset: pos,
        size: elem_end - pos,
        header_size: header,
        size_known: true,
        truncated,
        fields,
        children: [],
      })
      state.add()
      return
    }
    pos = elem_end
  }
}

///|
fn tr_bytes_eq(data : Bytes, at~ : Int32, pattern~ : Bytes) -> Bool {
  for i in 0..<pattern.length() {
    if data[at + i] != pattern[i] {
      return false
    }
  }
  true
}

///|
/// i64 小端（granule_position 是有符号量，按位 reinterpret）
fn tr_le64_s(data : Bytes, at~ : Int32) -> Int64 {
  tr_le32(data, at) | (tr_le32(data, at + 4) << 32)
}
