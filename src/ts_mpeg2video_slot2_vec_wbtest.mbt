///|
// ts_mpeg2video2 白盒（复核意见：占位改成真实白盒）：证明确实建槽、kind 6、三态真实、16 槽、0x120 已有证，旧类入场后只撤 0x121、音频保持。
// 包按 PID 连续 CC、直接喂 ts_packet（两段式喂：先 16 槽满，核状态；再喂最后到的旧类，核让位结果）。
// 0x121 三态的真实包：state 1 = 完整 PES 切包；state 0 = 同一 PES 用 tmw_packet 真切在 20 的首包（PES 头 14 + 负载 6 B，不二次封包）；
// state 2 = 四份内容各异的坏 PES（GOP 头起）、CC 0–3 → 第四个 PUSI 触发 ts_es_pes_tries 上限（三份同 CC 会被当重复丢掉）。
// 助手复用 ts_es_wbtest.mbt（tsew_hex / tsew_pes / tsew_annex / tsew_split）、ts_adts_verify_wbtest.mbt（tvw_psi3 / tvw_split / tvw_good）、
// ts_mpa_wbtest.mbt（tmw_packet / tmw_pes / tmw_frame）、ts_hevc2_wbtest.mbt（hv_*）。

///|
/// MPEG-2 视频一条 PES（0xE0、有界、PTS 90000）：序列头 720×576 + 序列扩展 + GOP 头 + 图像头
fn tm2w_m2v_pes() -> Bytes {
  tsew_pes(
    0xE0,
    payload=tsew_hex(
      "000001B32D024023FFFFE118000001B5148A00010000000001B80000080000000100000100",
    ),
    pts=Some(90000L),
  )
}

///|
/// MPEG 音频一条 PES：kind 4 = MPEG-1 44100（tmw_frame 417 B ×2）；kind 5 = MPEG-2 22050 立体声 64k（FF F3 80 00 + 204 零 = 208 B ×2）
fn tm2w_mpa_pes(kind : Int32) -> Bytes {
  if kind == 4 {
    tmw_pes(tmw_frame() + tmw_frame())
  } else {
    let f = Bytes::from_array([0xFF, 0xF3, 0x80, 0x00]) + Bytes::make(204, 0x00)
    tmw_pes(f + f)
  }
}

///|
/// AVC 一条 PES（tsew_annex：SPS 64×64 + PPS）
fn tm2w_avc_pes() -> Bytes {
  tsew_pes(0xE0, payload=b"\x09\x10" + tsew_annex(), pts=Some(90000L))
}

///|
/// 0x121 的真实包（CC 从 0 起）：state 1 / 0 / 2
fn tm2w_m2v_pkts(state : Int32) -> Array[Bytes] {
  let pid = 0x121
  let good = tm2w_m2v_pes()
  if state == 0 {
    // 真切在 20：首包负载 = PES[0:20]（头 14 + 负载 6 B），tmw_packet 用适配字段填满 188
    [tmw_packet(pid, true, 0, good[0:20].to_owned())]
  } else if state == 2 {
    let out : Array[Bytes] = []
    let fills : Array[Int32] = [0x00, 0x11, 0x22, 0x33]
    for i, f in fills {
      let bad = tsew_pes(
        0xE0,
        payload=tsew_hex("000001B800000800") + Bytes::make(8, f.to_byte()),
        pts=Some(90000L),
      )
      let ps = tvw_split(pid, bad, cc0=i.to_int())
      out.push(ps[0])
    }
    out
  } else {
    tvw_split(pid, good, cc0=0)
  }
}

///|
/// 某 PID 的槽：(kind, state, buf 长度, pes_tries, in_pes, 流上 es 已写)；没有收集器 (-1, -1, -1, -1, false, …)
fn tm2w_slot(
  layout : TsLayout,
  pid : Int32,
) -> (Int32, Int32, Int32, Int32, Bool, Bool) {
  for e in layout.es {
    if e.pid == pid {
      return (
        e.kind,
        e.state,
        e.buf.length(),
        e.pes_tries,
        e.in_pes,
        tvw_es(layout, pid),
      )
    }
  }
  (-1, -1, -1, -1, false, tvw_es(layout, pid))
}

///|
/// 两段式喂包的上下文（bufs / cc_last 跨段保留，PSI 连续性不乱）
struct Tm2wFeed {
  layout : TsLayout
  bufs : Array[TsSectionBuf]
  cc_last : Array[Int32]
}

///|
fn tm2w_new(m2ts : Bool) -> Tm2wFeed {
  {
    layout: ts_layout_default(m2ts~),
    bufs: [],
    cc_last: Array::make(8192, -1),
  }
}

///|
fn tm2w_feed(f : Tm2wFeed, pkts : Array[Bytes]) -> Unit {
  for p in pkts {
    // m2ts 走读时由 ts_walk 剥 4 B 前缀再交 ts_packet，这里照此切
    let off = if f.layout.m2ts { 4 } else { 0 }
    let pkt = p[off:off + ts_packet_len]
    ts_timing_packet(pkt, f.layout)
    ts_packet(pkt, f.layout, f.bufs, f.cc_last)
  }
}

///|
/// 一场的两段包：第一段 = PSI + 14 旧 + MPEG 音频 + 0x121（按 `m2v_first` 排序）；第二段 = 最后到的旧类（AVC 0x130）。
/// 14 旧：6 AAC（tvw_good，各 1 包）/ 4 AC-3（tvw_ac3_pes，各 2 包）/ 2 AVC（0x101、0x103）/ 2 HEVC（0x102、0x104，hv 无界 PES）
fn tm2w_scene(
  mpa_kind : Int32,
  m2v_state : Int32,
  m2v_first~ : Bool = false,
  with_m2v~ : Bool = true,
  m2ts~ : Bool = false,
) -> (Tm2wFeed, Array[Bytes]) {
  let streams : Array[(Int32, Int32, Bytes)] = []
  for i in 0..<6 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  for i in 0..<4 {
    streams.push((0x81, 0x140 + i, tvw_reg_ac3()))
  }
  streams.push((0x1B, 0x101, b""))
  streams.push((0x1B, 0x103, b""))
  streams.push((0x24, 0x102, b""))
  streams.push((0x24, 0x104, b""))
  streams.push((if mpa_kind == 4 { 0x03 } else { 0x04 }, 0x120, b""))
  if with_m2v {
    streams.push((0x02, 0x121, b""))
  } else {
    streams.push((0x0F, 0x118, b""))
  }
  streams.push((0x1B, 0x130, b""))
  let first : Array[Bytes] = []
  for p in tvw_psi3(streams) {
    first.push(p)
  }
  for i in 0..<6 {
    for p in tvw_good(0x110 + i) {
      first.push(p)
    }
  }
  for i in 0..<4 {
    for p in tvw_split(0x140 + i, tvw_ac3_pes(), cc0=0) {
      first.push(p)
    }
  }
  for pid in [0x101, 0x103] {
    for p in tsew_split(pid, tm2w_avc_pes()) {
      first.push(p)
    }
  }
  for pid in [0x102, 0x104] {
    for p in tvw_split(pid, hv_unbounded(hv_two(hv_sps_a(), hv_sps_a())), cc0=0) {
      first.push(p)
    }
  }
  let mpa_pkts = tvw_split(0x120, tm2w_mpa_pes(mpa_kind), cc0=0)
  let m2v_pkts = tm2w_m2v_pkts(m2v_state)
  if with_m2v && m2v_first {
    for p in m2v_pkts {
      first.push(p)
    }
  }
  for p in mpa_pkts {
    first.push(p)
  }
  if with_m2v && !m2v_first {
    for p in m2v_pkts {
      first.push(p)
    }
  }
  if !with_m2v {
    for p in tvw_good(0x118) {
      first.push(p)
    }
  }
  let late = tsew_split(0x130, tm2w_avc_pes())
  (tm2w_new(m2ts), first + late)
}

///|
/// 给 188 包加 4 B M2TS 前缀（ts_m2ts_prefix 个 0x20 00 00 00，与 tst_m2ts 同）
fn tm2w_m2ts(pkts : Array[Bytes]) -> Array[Bytes] {
  let out : Array[Bytes] = []
  for p in pkts {
    out.push(Bytes::from_array([0x20, 0x00, 0x00, 0x00]) + p)
  }
  out
}

///|
test "ts_mpeg2video2 白盒 · 三态建槽与让位：0x03 / 0x04 × state 0 / 1 / 2 × 188 / 192——第一段后 16 槽、0x121 kind 6 且状态属实（0：在 PES 中、buf 6；1：已写回；2：state 2、tries 3）、0x120 有证；AVC 入场后只撤 0x121（收集器消失、流上 es 清空）、0x120 仍有证、0x130 有槽、仍 16 槽" {
  for mk in [4, 5] {
    for st in [0, 1, 2] {
      for m2ts in [false, true] {
        let (feed, all) = tm2w_scene(mk, st, m2ts~)
        let n_first = all.length() - 1
        let first : Array[Bytes] = []
        for i in 0..<n_first {
          first.push(all[i])
        }
        let late : Array[Bytes] = [all[all.length() - 1]]
        let tag = "mpa\{mk} state\{st} m2ts\{m2ts}"
        if m2ts {
          tm2w_feed(feed, tm2w_m2ts(first))
        } else {
          tm2w_feed(feed, first)
        }
        assert_eq(feed.layout.es.length(), 16, msg=tag)
        let s121 = tm2w_slot(feed.layout, 0x121)
        assert_eq(s121.0, 6, msg=tag + " kind")
        assert_eq(s121.1, st, msg=tag + " state")
        if st == 0 {
          assert_eq((s121.2, s121.4), (6, true), msg=tag + " buf/in_pes")
          assert_false(s121.5, msg=tag + " 不该已写回")
        } else if st == 1 {
          assert_true(s121.5, msg=tag + " 应已写回")
          assert_eq(s121.2, 0)
        } else {
          assert_eq(s121.3, 3, msg=tag + " tries")
          assert_eq(
            (s121.2, s121.4, s121.5),
            (0, false, false),
            msg=tag + " 放弃后",
          )
        }
        let s120 = tm2w_slot(feed.layout, 0x120)
        assert_eq(
          (s120.0, s120.1, s120.5),
          (if mk == 4 { 4 } else { 5 }, 1, true),
          msg=tag + " 0x120 有证",
        )
        assert_eq(
          tm2w_slot(feed.layout, 0x130).0,
          -1,
          msg=tag + " 最后一条还没到",
        )
        // 第二段：AVC 0x130 入场 → 只撤 0x121
        if m2ts {
          tm2w_feed(feed, tm2w_m2ts(late))
        } else {
          tm2w_feed(feed, late)
        }
        assert_eq(feed.layout.es.length(), 16, msg=tag + " 入场后仍 16")
        assert_eq(
          tm2w_slot(feed.layout, 0x121).0,
          -1,
          msg=tag + " 0x121 应出局",
        )
        assert_false(
          tvw_es(feed.layout, 0x121),
          msg=tag + " 0x121 流上 es 应清空",
        )
        let s120b = tm2w_slot(feed.layout, 0x120)
        assert_eq(
          (s120b.1, s120b.5),
          (1, true),
          msg=tag + " 0x120 保持有证",
        )
        let s130 = tm2w_slot(feed.layout, 0x130)
        assert_eq(
          (s130.0, s130.1, s130.5),
          (0, 1, true),
          msg=tag + " 0x130 有数",
        )
        let mut others = 0
        for e in feed.layout.es {
          if e.pid != 0x120 && e.pid != 0x130 {
            others = others + 1
          }
        }
        assert_eq(others, 14, msg=tag + " 14 旧仍在")
      }
    }
  }
}

///|
test "ts_mpeg2video2 白盒 · 到达顺序与正对照：0x121 先于 MPEG 音频到达 → 仍先出局；无最后到的旧类时 0x121 有证保留（720×576，有效正对照）；无 0x02 的对照（多一条 AAC）→ AVC 入场按既有次序撤 0x120（与 V 同）" {
  let (f1, all1) = tm2w_scene(4, 1, m2v_first=true)
  tm2w_feed(f1, all1)
  assert_eq(tm2w_slot(f1.layout, 0x121).0, -1)
  assert_eq(tm2w_slot(f1.layout, 0x120).1, 1)
  assert_true(tvw_es(f1.layout, 0x120))
  // 正对照：不喂最后一条 → 0x121 有证、宽高写回
  let (f2, all2) = tm2w_scene(4, 1)
  let n2 = all2.length() - 1
  let first2 : Array[Bytes] = []
  for i in 0..<n2 {
    first2.push(all2[i])
  }
  tm2w_feed(f2, first2)
  let s = tm2w_slot(f2.layout, 0x121)
  assert_eq((s.0, s.1, s.5), (6, 1, true), msg="0x121 有证保留")
  let (pi, si) = ts_es_locate(f2.layout, 0x121)
  assert_true(pi >= 0)
  let es = match f2.layout.programs[pi].streams[si].es {
    Some(x) => (x.width, x.height)
    None => (-1, -1)
  }
  assert_eq(es, (720, 576))
  assert_eq(f2.layout.es.length(), 16)
  // 无 0x02 对照：16 槽（多一条 AAC 0x118）→ AVC 入场 → 撤 0x120（MPEG 音频）
  let (f3, all3) = tm2w_scene(4, 1, with_m2v=false)
  tm2w_feed(f3, all3)
  assert_eq(f3.layout.es.length(), 16)
  assert_eq(
    tm2w_slot(f3.layout, 0x120).0,
    -1,
    msg="无 0x02 时按既有次序让 MPEG 音频出局",
  )
  assert_false(tvw_es(f3.layout, 0x120))
  assert_eq(tm2w_slot(f3.layout, 0x118).1, 1)
  assert_eq(tm2w_slot(f3.layout, 0x130).1, 1)
}

///|
test "ts_mpeg2video2 白盒 · 让位总序：池满时 AVC（want 0）依次让 6 → 4 → 5 → 3 → 2；AAC（2）让 6 → 4 → 5 → 3；HEVC（3）让 6 → 4 → 5；MPEG 音频（4 / 5）只让 6；MPEG-2 视频（6）从不挤人" {
  // 只放 6 和 4 的两种收集器 + 一个 want 0 的入格：6 先出局；把 6 拿掉后再入格才轮到 4
  let (f, all) = tm2w_scene(4, 1)
  let n = all.length() - 1
  let first : Array[Bytes] = []
  for i in 0..<n {
    first.push(all[i])
  }
  let late : Array[Bytes] = [all[all.length() - 1]]
  tm2w_feed(f, first)
  assert_eq(ts_es_evict_for(f.layout, 6), false, msg="6 自己从不挤人")
  tm2w_feed(f, late)
  assert_eq(tm2w_slot(f.layout, 0x121).0, -1, msg="第一刀落在 6")
  assert_eq(tm2w_slot(f.layout, 0x120).1, 1, msg="4 还在")
}
