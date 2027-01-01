///|
// ts.mbt — MPEG-TS（188 字节包）与 M2TS / BDAV（192 字节包：4 字节到达时间戳 + 188 字节包）的包级追踪。
// 到达时间戳按 BDAV TP_extra_header 的大端 u32 布局读，时钟基准不由本包判定（解码器实现里只跳过这 4 字节，不读）。
// 包头（ISO/IEC 13818-1）：+0 sync 0x47；+1 bit7 transport_error_indicator、bit6 payload_unit_start_indicator、bit5 transport_priority、低 5 位 PID 高位；
// +2 PID 低位；+3 bit7..6 transport_scrambling_control、bit5..4 adaptation_field_control、低 4 位 continuity_counter。
// 只走到节点上限（每个包一个节点），不解析载荷；包数按 188 / 192 整除算出，尾随不足一个包的字节记 truncated_input。
// 布局对照 samples/ts.ts（287 包）与 samples/m2ts.m2ts（287 包）逐字节核过。

///|
/// TS 包大小
let tr_ts_packet : Int64 = 188L

///|
/// M2TS 包大小（4 字节到达时间戳 + 188）
let tr_m2ts_packet : Int64 = 192L

///|
fn tr_ts_top(
  data : Bytes,
  state : TrState,
  out : Array[TraceNode],
  fmt : String,
) -> Unit {
  let m2ts = fmt == "m2ts"
  let stride = if m2ts { tr_m2ts_packet } else { tr_ts_packet }
  let head = if m2ts { 4 } else { 0 }
  let available = state.available
  let mut pos = 0L
  while pos + stride <= available {
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let h = off + head
    // 同步字节不在预期位置：剩余不当包解析
    if data[h] != 0x47 {
      state.stop_reason = Some("invalid")
      return
    }
    let b1 = data[h + 1].to_int()
    let b3 = data[h + 3].to_int()
    let pid = ((b1 & 0x1F) << 8) | data[h + 2].to_int()
    let fields : Array[TraceField] = [
      { key: "pid", value: pid.to_string(), },
      {
        key: "payload_unit_start_indicator",
        value: ((b1 >> 6) & 1).to_string(),
      },
      { key: "transport_error_indicator", value: (b1 >> 7).to_string(), },
      { key: "transport_priority", value: ((b1 >> 5) & 1).to_string(), },
      {
        key: "transport_scrambling_control",
        value: ((b3 >> 6) & 3).to_string(),
      },
      { key: "adaptation_field_control", value: ((b3 >> 4) & 3).to_string(), },
      { key: "continuity_counter", value: (b3 & 0xF).to_string(), },
    ]
    if m2ts {
      fields.push({ key: "arrival_ts", value: tr_be32(data, off).to_string(), })
    }
    out.push({
      kind: "packet",
      name: if m2ts {
        "m2ts_packet"
      } else {
        "ts_packet"
      },
      offset: pos,
      size: stride,
      header_size: head + 4,
      size_known: true,
      truncated: false,
      fields,
      children: [],
    })
    state.add()
    pos = pos + stride
  }
  if pos < available {
    // 尾随不足一个包
    state.stop_reason = Some("truncated_input")
  }
}
