///|
// mp4_frag_span.mbt — 分片 MP4 的文件呈现跨度：mvhd 没给有效时长时，容器时长 = 各轨「最晚呈现终点」
// 的精确有理数（保留胜出轨时间基，不向影片时间基取整）。
//
// 只用已经解析好的 layout（moov 的轨 / trex、按文件顺序的每条 traf 时间事实 FragTime、顶层遍历的 EOF /
// 截断事实、mdat 载荷区间），不读 I/O、不新增请求、不按声明条数遍历。任一证据缺就 None（留空），不猜。
//
// 门槛（缺一不可，全部是保守项）：
//  · moov 读全；所有 moof 盒体读全（短读 / 预算截断 / 盒体缺都算）；顶层遍历确切走到文件尾且没有任何盒被
//    文件尾截断；没有任何结构坏的 traf（见 FragTime.bad）
//  · 轨表：时间基有效、id 为正、不重复、无编辑表、没有初始采样（stts 条目 / 样本或 stsz 样本数 > 0 都算有）
//  · trex：轨号不重复、都指向轨表里的轨；每条有效轨都有 trex 且至少一段
//  · moof 顺序：按文件顺序 moof 序号从 0 连续递增，每段 mfhd 恰一个、版本 0、值 = 序号 + 1；同一 moof 内轨不重复；
//    moof 盒数与盖到段上的序号一致（空 moof 不许悄悄跳过）
//  · 每段：恰一条 trun 且条目都解析了（声明 = 解析）、带 tfdt 且不坏、无合成时间偏移位；时长来源：trun 显式之和，
//    否则 tfhd 默认 / trex 默认 × 条数（默认 ≤ 0 时分不清零长样本与缺默认，留空）
//  · tfdt 链：每轨首段 tfdt = 0，后续每段 tfdt 恰等于该轨上一段终点
//  · 载荷：每段区间算得出、逐段在 mdat 载荷内、全部段（含跨轨）互不重叠
//  · 终点比较用 Int64 交叉相乘（终点 / 时间基 ≤ 2147483647 即 2^31 − 1 才允许）；累加前先防溢出
//  · 零样本 / 全零时长的轨不参与「最晚」胜出

///|
/// 分片呈现跨度：返回最晚呈现终点的精确有理数（胜出轨时间基），任一门槛不过 → None
fn iso_frag_presentation_span(layout : IsoLayout) -> Duration? {
  if !layout.moov_seen ||
    layout.moov_unread ||
    layout.moof_unread ||
    layout.top_truncated ||
    !layout.top_exact_eof ||
    layout.frag_times.length() == 0 {
    return None
  }
  // 轨表：id → timescale
  let ids : Array[Int32] = []
  let scales : Array[Int32] = []
  for t in layout.traks {
    if t.elst_present ||
      t.info.stts_runs > 0 ||
      t.info.stts_sum > 0 ||
      t.info.stts_bad ||
      t.info.frame_count > 0 {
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
  // trex：不重复、不指向未知轨
  let trex_ids : Array[Int32] = []
  for (tid, _) in layout.trex {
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
  // 一遍有界：按文件顺序核 moof 顺序 / mfhd / 同 moof 轨不重复，同时核每轨 tfdt 链、累加终点、收载荷区间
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
  let mut expect_idx = 0L
  let mut cur_idx = -1L
  let mut seen_in_moof : Array[Int32] = []
  for f in layout.frag_times {
    if f.bad || f.mfhd_bad {
      return None
    }
    if f.moof_idx != cur_idx {
      if f.moof_idx != expect_idx || f.mfhd_seq != f.moof_idx + 1 {
        return None
      }
      cur_idx = f.moof_idx
      expect_idx = expect_idx + 1
      seen_in_moof = []
    } else if f.mfhd_seq != cur_idx + 1 {
      return None
    }
    for x in seen_in_moof {
      if x == f.id {
        return None
      }
    }
    seen_in_moof.push(f.id)
    let mut ti = -1
    for i, x in ids {
      if x == f.id {
        ti = i
      }
    }
    if ti < 0 {
      return None
    }
    if f.tfdt < 0L ||
      f.ct_present ||
      f.declared <= 0L ||
      f.parsed.to_int64() != f.declared {
      return None
    }
    if !started[ti] {
      if f.tfdt != 0L {
        return None
      }
      started[ti] = true
    } else if f.tfdt != ends[ti] {
      return None
    }
    let seg : Int64 = if f.durs_explicit {
      f.explicit_total
    } else {
      let d = if f.tfhd_default >= 0 {
        f.tfhd_default.to_int64()
      } else {
        iso_trex_default(layout.trex, f.id).to_int64()
      }
      if d <= 0L || d > 9223372036854775807L / f.declared {
        return None
      }
      d * f.declared
    }
    if seg < 0L || ends[ti] > 9223372036854775807L - seg {
      return None
    }
    ends[ti] = ends[ti] + seg
    counts[ti] = counts[ti] + 1
    if !f.pay_ok || f.pay_len <= 0L {
      return None
    }
    if !iso_in_mdat_payload(f.pay_start, f.pay_len, layout.mdats) {
      return None
    }
    ranges.push((f.pay_start, f.pay_start + f.pay_len))
  }
  if ranges.length() == 0 || iso_ranges_overlap(ranges) {
    return None
  }
  if layout.moof_count != expect_idx {
    return None
  }
  // 每条有效轨都要有 trex 且至少一段；最晚终点按交叉相乘比较，只认终点 / 时间基都 ≤ 2147483647（2^31 − 1）的轨
  let mut n_ok = 0
  let mut best_units = 0L
  let mut best_scale = 0L
  for i, tid in ids {
    let mut has_trex = false
    for x in trex_ids {
      if x == tid {
        has_trex = true
      }
    }
    if !has_trex || counts[i] == 0 {
      return None
    }
    let end = ends[i]
    let ts = scales[i].to_int64()
    if end <= 0L {
      continue
    }
    if end > 2147483647L || ts > 2147483647L {
      return None
    }
    n_ok = n_ok + 1
    if best_scale == 0L || end * best_scale > best_units * ts {
      best_units = end
      best_scale = ts
    }
  }
  if n_ok == 0 || best_scale <= 0L {
    return None
  }
  Duration::make(units=best_units, timescale=best_scale)
}
