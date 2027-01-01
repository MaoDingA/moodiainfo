///|
// rm.mbt — RealMedia 顶层块追踪：fourcc(4) + size u32 BE（含 10 字节头）+ version u16 BE（.RMF 是文件版本）。
// 顶层块 `.RMF` / `PROP` / `CONT` / `MDPR` / `DATA` / `INDX`（其它 fourcc 原样列出）；size < 10 → invalid；越界 → truncated_input；
// 不下钻块体（MDPR 的流属性、DATA 的帧头留后续）；节点上限由 max_nodes 控制。
// 布局对照 samples/real.rm（.RMF / PROP / CONT / MDPR ×2 / DATA）逐字节核过。

///|
fn tr_rm_top(data : Bytes, state : TrState, out : Array[TraceNode]) -> Unit {
  let available = state.available
  let mut pos = 0L
  while pos < available {
    if available - pos < 10L {
      state.stop_reason = Some("truncated_input")
      return
    }
    if !state.can_add() {
      return
    }
    let off = pos.to_int()
    let fourcc = tr_ascii4(data, off)
    let size = tr_be32(data, off + 4)
    if size < 10L {
      state.stop_reason = Some("invalid")
      return
    }
    let (elem_end, truncated) = match tr_element_end(pos, size, 10, available) {
      Ok(pair) => pair
      Err(_) => {
        state.stop_reason = Some("invalid")
        return
      }
    }
    let version = tr_be16(data, off + 8)
    let fields : Array[TraceField] = [
      { key: "version", value: version.to_string(), },
    ]
    if fourcc == ".RMF" && elem_end - pos >= 18L {
      fields.push({
        key: "file_version",
        value: tr_be32(data, off + 10).to_string(),
      })
      fields.push({
        key: "num_headers",
        value: tr_be32(data, off + 14).to_string(),
      })
    }
    out.push({
      kind: "chunk",
      name: fourcc,
      offset: pos,
      size: elem_end - pos,
      header_size: 10,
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
