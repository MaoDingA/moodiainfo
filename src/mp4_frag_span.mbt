///|
// mp4_frag_span.mbt — 分片 MP4 的文件呈现跨度（定稿口径：「有效 mvhd 优先，没声明才考虑分片；
// 仅对完整无歧义情形返回最晚呈现终点的精确有理数，保留胜出轨时间基，不能向影片刻度取整」）。
// 只做一件事：从已解析的 layout（moov 的轨 / trex、文件顺序的分片段、顶层遍历的确切 EOF）推出「呈现终点」= 各轨解码时间线终点里最晚的那个，
// 以那条轨的时间基给有理数（Duration{units, timescale}）。任一证据缺就 None，不猜。
//
// 门槛（缺一不可，全部是保守项；复核核出的漏判①②③已补）：
//  · moov 读全、mvhd 没给有效时长（调用方保证：mvhd 有效时根本不进来）；顶层遍历确切走到 EOF（pos == size，尾余字节 / 截断的下一盒头都不算）；
//    没有任何 moof 体没读全；没有任何 moof 里结构不完整的 traf（moof_struct_bad）
//  · 至少一段分片；每段都盖了真实 moof 序号；mfhd 恰一个且值 = moof 序号 + 1（1..N 连续，按真实 moof 边界核，不靠值变化推断）；
//    同一 moof 内轨号不重复
//  · 轨表：时间基有效、无编辑表、没有非空初始采样（stts）；trex 轨号不重复；每条有效轨都是分片轨且至少有一段；每段的轨号都在轨表里（未知轨 → 不给）
//  · 每段都有 tfdt 且不坏（traf 里恰一个）；每条轨首个 tfdt = 0；后续每段的 tfdt 恰等于该轨上一段终点（tfdt + Σ时长）——缺口 / 重叠 / 乱序 → 不给
//  · 每段所在 traf 的 tfhd / trun 字段级无畸形（span_bad：tfhd 版本非 0、flags 带允许位以外的位、声明的可选字段装不下；
//    trun 版本非 0、1 或 flags 带允许位以外的位）；mfhd 版本非 0 或 flags 非零 → 同样留空
//  · 每段的时长齐全（durs_full：trun 条目都解析了；时长来源按 trun 显式 / tfhd 默认 / trex 默认既有优先级，由 iso_frag_from_runs 算）
//  · 没有任何 trun 置合成时间偏移位（ct 不解析，有就留空）
//  · 载荷（①）：每段区间算得出、逐段确在 mdat 载荷内（iso_in_mdat_payload）、全部段（含跨轨）互不重叠（iso_ranges_overlap）
//  · 终点比较用 Int64 交叉相乘（先判终点 / 时间基 ≤ 2^31，乘积 ≤ 2^62 安全；超限不给）；累加前先防溢出
//  · 零样本 / 全零时长的轨：终点 = 0，不参与「最晚」胜出
//
// 一遍有界：段循环按 layout.frags 单次扫描收集每轨链 + 全部载荷区间，不按轨 × 全部分片反复扫。
// 不改任何旧字段：Frag 新增字段（tfdt / ct_present / mfhd / moof_idx / span_bad）与 IsoLayout 的 top_exact_eof / moof_count / moof_struct_bad 只在这里被读；
// 码率、各轨、章节、读请求一律不变。

///|
/// mvhd 为 0 / 没声明时的容器时长：先取分片呈现跨度（严格链：最晚呈现终点、胜出轨时间基），跨度证不出时退回
/// 最长轨源时长（iso_frag_source_duration：全部轨都是纯分片且分片时长齐全）。两者共用同一道完整性门槛
///（moov 读全 + 确切 EOF + 没没读全的 moof + 无结构坏段 + 有分片）；门槛不过 → None。
fn iso_frag_presentation_span(layout : IsoLayout) -> Duration? {
  if !iso_frag_gates(layout) {
    return None
  }
  match iso_frag_span_strict(layout) {
    Some(d) => Some(d)
    None => iso_frag_source_duration(layout)
  }
}

///|
/// 完整性门槛：moov 读全 + 确切 EOF + 没有没读全的 moof + 无结构坏段 + 有分片
fn iso_frag_gates(layout : IsoLayout) -> Bool {
  layout.moov_seen &&
  !layout.moov_unread &&
  !layout.moof_unread &&
  !layout.moof_struct_bad &&
  layout.top_exact_eof &&
  layout.frags.length() > 0
}

///|
/// 最长轨源时长（与 iso_total_bitrate 的最长轨口径一致）：每条轨都是纯分片（无编辑表、无初始采样、时间基有效、
/// 轨号唯一、有 trex 且 trex 不重复 / 不悬空）且全部分片时长齐全（iso_frag_durations_complete）、时长和 > 0 → 取最长；
/// 任一条件不满足 → None。分数比较走 iso_frac_greater（不裸乘）
fn iso_frag_source_duration(layout : IsoLayout) -> Duration? {
  if layout.traks.length() == 0 {
    return None
  }
  // 任一分片有字段级畸形（mfhd / tfhd / trun 版本、未支持的标志位、坏盒…）、mfhd 缺 / 坏、moof 归属不明、
  // tfdt 缺 / 坏 → 时间线不明，整体不给（trun 的合成偏移只挪呈现位置、不改样本时长，不拒：真实 CMAF 带 B 帧偏移）
  for f in layout.frags {
    if f.span_bad || f.mfhd < 0 || f.moof_idx < 0 || f.tfdt < 0 {
      return None
    }
  }
  let ids : Array[Int32] = []
  let trex_ids : Array[Int32] = []
  for (tid, _, _) in layout.trex {
    for x in trex_ids {
      if x == tid {
        return None
      }
    }
    trex_ids.push(tid)
  }
  for t in layout.traks {
    if t.elst_present ||
      t.info.stts_runs.length() > 0 ||
      t.info.stts_sum > 0 ||
      t.info.stts_bad ||
      t.info.timescale <= 0 ||
      t.id <= 0 {
      return None
    }
    for x in ids {
      if x == t.id {
        return None
      }
    }
    ids.push(t.id)
    let mut has_trex = false
    for x in trex_ids {
      if x == t.id {
        has_trex = true
      }
    }
    if !has_trex {
      return None
    }
  }
  for tid in trex_ids {
    let mut known = false
    for x in ids {
      if x == tid {
        known = true
      }
    }
    if !known {
      return None
    }
  }
  let mut best : Duration? = None
  for t in layout.traks {
    let trex_default = iso_trex_default(layout.trex, t.id)
    if !iso_frag_durations_complete(layout.frags, t.id, trex_default) {
      return None
    }
    let total = iso_frag_total(layout.frags, t.id, trex_default)
    if total <= 0L {
      return None
    }
    let d = match
      Duration::make(units=total, timescale=t.info.timescale.to_int64()) {
      None => return None
      Some(x) => x
    }
    match best {
      None => best = Some(d)
      Some(cur) =>
        if iso_frac_greater(d.units, d.timescale, cur.units, cur.timescale) {
          best = Some(d)
        }
    }
  }
  best
}

///|
/// 分片呈现跨度（严格链）：返回最晚呈现终点的精确有理数（胜出轨时间基），任一门槛不过 → None
fn iso_frag_span_strict(layout : IsoLayout) -> Duration? {
  // moov 读全 + 确切 EOF + 没有没读全的 moof + 无结构坏段 + 有分片
  if !layout.moov_seen ||
    layout.moov_unread ||
    layout.moof_unread ||
    layout.moof_struct_bad ||
    !layout.top_exact_eof ||
    layout.frags.length() == 0 {
    return None
  }
  // 轨表：id → timescale；只认时间基有效、无编辑表、无初始采样的轨；轨号重复 → 不给
  let ids : Array[Int32] = []
  let scales : Array[Int32] = []
  for t in layout.traks {
    // 编辑表 / 已有非空初始采样（stts 条目数或样本总数 > 0）→ 时间线不是纯分片，不给
    if t.elst_present ||
      t.info.stts_runs.length() > 0 ||
      t.info.stts_sum > 0 ||
      t.info.stts_bad {
      return None
    }
    if t.info.timescale <= 0 || t.id <= 0 {
      return None
    }
    for x in ids {
      if x == t.id {
        return None
      }
    }
    ids.push(t.id)
    scales.push(t.info.timescale)
  }
  // 有效轨 = 有 trex 的轨；trex 轨号重复 / trex 指向轨表里没有的轨（frag_duration4：未知 trex）→ 不给
  let trex_ids : Array[Int32] = []
  for (tid, _, _) in layout.trex {
    let mut known = false
    for x in ids {
      if x == tid {
        known = true
      }
    }
    if !known {
      return None
    }
    for x in trex_ids {
      if x == tid {
        return None
      }
    }
    trex_ids.push(tid)
  }
  let has_trex = fn(id : Int32) -> Bool {
    let mut found = false
    for x in trex_ids {
      if x == id {
        found = true
      }
    }
    found
  }
  let in_traks = fn(id : Int32) -> Bool {
    let mut found = false
    for x in ids {
      if x == id {
        found = true
      }
    }
    found
  }
  // mfhd 按真实 moof 边界核：段按文件顺序；同一 moof_idx 内 mfhd 必须一致且 = moof_idx + 1；moof_idx 从 0 连续递增；同 moof 轨号不重复
  let mut expect_idx = 0L
  let mut seen_in_moof : Array[Int32] = []
  let mut cur_idx = -1L
  for f in layout.frags {
    if f.moof_idx < 0 || f.mfhd < 0 {
      return None
    }
    if f.moof_idx != cur_idx {
      if f.moof_idx != expect_idx || f.mfhd != f.moof_idx + 1 {
        return None
      }
      cur_idx = f.moof_idx
      expect_idx = expect_idx + 1
      seen_in_moof = []
    } else if f.mfhd != cur_idx + 1 {
      return None
    }
    for x in seen_in_moof {
      if x == f.id {
        return None
      }
    }
    seen_in_moof.push(f.id)
  }
  // moof 盒数必须与盖到段上的 moof 序号一致（有 moof 却一段都没产出 → 空段不许悄悄跳过）
  if layout.moof_count != expect_idx {
    return None
  }
  // 一遍有界：按段顺序核每轨 tfdt 链、累加终点，同时收全部载荷区间
  let n = ids.length()
  let started : Array[Bool] = []
  let ends : Array[Int64] = []
  let counts : Array[Int64] = []
  let mut i0 = 0
  while i0 < n {
    started.push(false)
    ends.push(0L)
    counts.push(0L)
    i0 = i0 + 1
  }
  let ranges : Array[(Int64, Int64)] = []
  for f in layout.frags {
    // ③ 有效轨表外的未知分片轨 → 不给
    if !in_traks(f.id) {
      return None
    }
    let mut ti = -1
    for i, x in ids {
      if x == f.id {
        ti = i
      }
    }
    if ti < 0 {
      return None
    }
    if f.tfdt < 0 ||
      f.span_bad ||
      f.ct_present ||
      !f.durs_full ||
      !f.ranges_full ||
      f.count64 <= 0 {
      return None
    }
    if !started[ti] {
      if f.tfdt != 0 {
        return None
      }
      started[ti] = true
    } else if f.tfdt != ends[ti] {
      return None
    }
    // 本段时长 = 显式逐样本时长和 + 回退默认 × 不带时长 trun 的已解析条数（与既有轨时长同一算法）；
    // 回退默认：tfhd 显式（≥ 0，含显式 0）优先，否则 trex；不带时长的条目回退到 0 → 分不清零长样本与缺默认，不给
    if f.tfhd_dur_bad {
      return None
    }
    let seg_default : Int64 = if f.tfhd_default >= 0 {
      f.tfhd_default
    } else {
      iso_trex_default(layout.trex, f.id).to_int64()
    }
    if f.dur_fallback_parsed > 0 && seg_default <= 0 {
      return None
    }
    // 累乘累加先防溢出
    if f.dur_fallback_parsed > 0 &&
      seg_default > 9223372036854775807L / f.dur_fallback_parsed {
      return None
    }
    let seg = f.explicit_total + seg_default * f.dur_fallback_parsed
    if seg < 0 || ends[ti] > 9223372036854775807L - seg {
      return None
    }
    ends[ti] = ends[ti] + seg
    counts[ti] = counts[ti] + 1
    // ① 载荷区间：算得出、逐段确在 mdat 内；全部段（含跨轨）互不重叠在后面统一核
    if f.ranges.length() == 0 {
      return None
    }
    for (s, e) in f.ranges {
      if e < s || !iso_in_mdat_payload(s, e - s, layout.mdats) {
        return None
      }
      ranges.push((s, e))
    }
  }
  if ranges.length() == 0 || iso_ranges_overlap(ranges) {
    return None
  }
  // 每条有效轨（有 trex 且在轨表）必须至少有一段；非分片轨混在分片文件里 → 不给
  let mut n_ok = 0
  let mut best_units = 0L
  let mut best_scale = 0L
  for i, tid in ids {
    if !has_trex(tid) {
      return None
    }
    if counts[i] == 0 {
      return None
    }
    let end = ends[i]
    let ts = scales[i].to_int64()
    if end <= 0 {
      continue
    }
    // 溢出边界：终点 / 时间基都 ≤ 2^31 才允许交叉相乘
    if end > 2147483647L || ts > 2147483647L {
      return None
    }
    n_ok = n_ok + 1
    if best_scale == 0 || end * best_scale > best_units * ts {
      best_units = end
      best_scale = ts
    }
  }
  if n_ok == 0 || best_scale <= 0 {
    return None
  }
  Duration::make(units=best_units, timescale=best_scale)
}
