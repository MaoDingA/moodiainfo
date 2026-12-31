///|
// ts_adts_verify1 白盒（只在本实现 T 副本跑）：走真实全链（ts_timing_packet → ts_packet → ts_es_packet，与 ts_walk 同序）喂包，然后直接看
// layout.es 里各收集器的 state 与 programs[..].streams[..].es——用状态确证，不靠字段空推断。
// 口径：state 0 收集中 / 1 已证 / 2 放弃；pes_tries ≥ ts_es_pes_tries 时再来 PUSI 才放弃（一个坏 PES 头只走到 None => ()，仍是收集中）。
// 白盒看不到 *_test.mbt 的助手，本文件自带最小夹具：CRC_32/MPEG-2、PAT / PMT（0x81 带注册 / 0x0F / 0x11）、PSI 包、空包、PES 切包、
// AC-3 帧（0B77 + fscod 0 + frmsizecod 0 → 128 B、bsid 8、acmod 2）、ADTS 帧（LC、48 kHz、2 声道）。

///|
fn tvw_crc32(data : Bytes) -> Int64 {
  let mut c : Int64 = 0xFFFFFFFFL
  for i in 0..<data.length() {
    c = c ^ (data[i].to_int().to_int64() << 24)
    for _ in 0..<8 {
      c = if (c & 0x80000000L) != 0L {
        ((c << 1) & 0xFFFFFFFFL) ^ 0x04C11DB7L
      } else {
        (c << 1) & 0xFFFFFFFFL
      }
    }
  }
  c & 0xFFFFFFFFL
}

///|
fn tvw_section(body : Bytes) -> Bytes {
  let crc = tvw_crc32(body)
  body +
  Bytes::from_array([
    ((crc >> 24) & 0xFFL).to_byte(),
    ((crc >> 16) & 0xFFL).to_byte(),
    ((crc >> 8) & 0xFFL).to_byte(),
    (crc & 0xFFL).to_byte(),
  ])
}

///|
/// PAT：tsid 0x1234、版本 0、节目 1 → PMT PID 0x0100
fn tvw_pat() -> Bytes {
  tvw_section(
    Bytes::from_array([
      0x00, 0xB0, 0x0D, 0x12, 0x34, 0xC1, 0x00, 0x00, 0x00, 0x01, 0xE1, 0x00,
    ]),
  )
}

///|
/// AC-3 注册描述符
fn tvw_reg_ac3() -> Bytes {
  Bytes::from_array([0x05, 0x04, 0x41, 0x43, 0x2D, 0x33])
}

///|
/// PMT 节目 1：版本 ver、PCR 0x0100；streams = (stream_type, pid, 描述符)
fn tvw_pmt(ver : Int32, streams : Array[(Int32, Int32, Bytes)]) -> Bytes {
  let mut body_len = 9 + 4
  for s in streams {
    body_len = body_len + 5 + s.2.length()
  }
  let out : Array[Byte] = [
    0x02,
    (0xB0 | ((body_len >> 8) & 0x0F)).to_byte(),
    (body_len & 0xFF).to_byte(),
    0x00,
    0x01,
    (0xC1 | ((ver & 0x1F) << 1)).to_byte(),
    0x00,
    0x00,
    0xE1,
    0x00,
    0xF0,
    0x00,
  ]
  for s in streams {
    let (st, pid, desc) = s
    out.push(st.to_byte())
    out.push((0xE0 | ((pid >> 8) & 0x1F)).to_byte())
    out.push((pid & 0xFF).to_byte())
    out.push((0xF0 | ((desc.length() >> 8) & 0x0F)).to_byte())
    out.push((desc.length() & 0xFF).to_byte())
    for b in desc {
      out.push(b)
    }
  }
  tvw_section(Bytes::from_array(out))
}

///|
/// PSI 包（afc 01、PUSI、pointer 0 + 节 + 0xFF 填充），cc 指定
fn tvw_psi(pid : Int32, cc : Int32, section : Bytes) -> Bytes {
  let b1 = 0x40 | ((pid >> 8) & 0x1F)
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | (cc & 0x0F)).to_byte(),
  ]) +
  Bytes::from_array([0x00]) +
  section +
  Bytes::make(183 - section.length(), 0xFF)
}

///|
fn tvw_null() -> Bytes {
  Bytes::from_array([0x47, 0x1F, 0xFF, 0x10]) + Bytes::make(184, 0xFF)
}

///|
/// PES：起始码 + sid + 长度（-1 = 3 + 负载）+ 80 00 00 + 负载
fn tvw_pes(sid : Int32, payload : Bytes) -> Bytes {
  let lf = 3 + payload.length()
  Bytes::from_array([
    0x00,
    0x00,
    0x01,
    sid.to_byte(),
    ((lf >> 8) & 0xFF).to_byte(),
    (lf & 0xFF).to_byte(),
    0x80,
    0x00,
    0x00,
  ]) +
  payload
}

///|
/// 把 PES 切成 188 字节包：首包 PUSI，cc 从 cc0 起连续，尾部 0xFF 填充
fn tvw_split(pid : Int32, pes : Bytes, cc0~ : Int32 = 0) -> Array[Bytes] {
  let out : Array[Bytes] = []
  let mut off = 0
  let mut first = true
  let mut cc = cc0
  while off < pes.length() {
    let take = if pes.length() - off < 184 { pes.length() - off } else { 184 }
    let b1 = (if first { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
    let head = Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | (cc & 0x0F)).to_byte(),
    ])
    out.push(
      head + pes[off:off + take].to_owned() + Bytes::make(184 - take, 0xFF),
    )
    off = off + take
    cc = (cc + 1) & 0x0F
    first = false
  }
  out
}

///|
/// AC-3 同步帧（128 B）：0B77 + fscod 0（48 kHz）+ frmsizecod 0（128 B）+ bsid 8 + acmod 2（2 声道）
fn tvw_ac3() -> Bytes {
  Bytes::from_array([0x0B, 0x77, 0x00, 0x00, 0x00, 0x40, 0x40, 0x00]) +
  Bytes::make(120, 0x00)
}

///|
/// AC-3 PES（0xBD 直起，两帧）
fn tvw_ac3_pes() -> Bytes {
  tvw_pes(0xBD, tvw_ac3() + tvw_ac3())
}

///|
/// ADTS 帧（LC、ID 0、无 CRC、sf_idx、ch_cfg、帧长、1 块）
fn tvw_adts(sf_idx : Int32, ch_cfg : Int32, frame_len : Int32) -> Bytes {
  let b2 = (1 << 6) | ((sf_idx & 0xF) << 2) | ((ch_cfg >> 2) & 1)
  let b3 = ((ch_cfg & 3) << 6) | ((frame_len >> 11) & 3)
  let b4 = (frame_len >> 3) & 0xFF
  let b5 = ((frame_len & 7) << 5) | 0x1F
  Bytes::from_array([
    0xFF,
    0xF1,
    b2.to_byte(),
    b3.to_byte(),
    b4.to_byte(),
    b5.to_byte(),
    0xFC,
  ]) +
  Bytes::make(frame_len - 7, 0x00)
}

///|
/// 全链喂包：建布局 → 逐包 ts_timing_packet + ts_packet（与 ts_walk 同序）
fn tvw_feed(pkts : Array[Bytes]) -> TsLayout {
  let layout = ts_layout_default(m2ts=false)
  let bufs : Array[TsSectionBuf] = []
  let cc_last = Array::make(8192, -1)
  for p in pkts {
    let pkt = p[0:ts_packet_len]
    ts_timing_packet(pkt, layout)
    ts_packet(pkt, layout, bufs, cc_last)
  }
  layout
}

///|
/// 某 PID 的收集器状态；没有收集器 -1
fn tvw_state(layout : TsLayout, pid : Int32) -> Int32 {
  for e in layout.es {
    if e.pid == pid {
      return e.state
    }
  }
  -1
}

///|
/// 某 PID 在节目流表里写下的本质流头有没有（Some = 已写字段）
fn tvw_es(layout : TsLayout, pid : Int32) -> Bool {
  for p in layout.programs {
    for s in p.streams {
      if s.pid == pid {
        return s.es is Some(_)
      }
    }
  }
  false
}

///|
/// 一个坏 PES 起点（sid 0xE0、完整两帧 80 B 负载）
fn tvw_bad(pid : Int32, cc~ : Int32 = 0) -> Array[Bytes] {
  tvw_split(pid, tvw_pes(0xE0, tvw_adts(3, 2, 80) + tvw_adts(3, 2, 80)), cc0=cc)
}

///|
/// 一个好 PES（两帧 80 B）→ 已证
fn tvw_good(pid : Int32, cc~ : Int32 = 0) -> Array[Bytes] {
  tvw_split(pid, tvw_pes(0xC0, tvw_adts(3, 2, 80) + tvw_adts(3, 2, 80)), cc0=cc)
}

///|
/// 基础 PSI 三包：空包 → PAT → PMT（节目 1、PCR 0x100、版本 0）
fn tvw_psi3(streams : Array[(Int32, Int32, Bytes)]) -> Array[Bytes] {
  [
    tvw_null(),
    tvw_psi(0x0000, 0, tvw_pat()),
    tvw_psi(0x0100, 0, tvw_pmt(0, streams)),
  ]
}

///|
test "ts_adts_verify 白盒 ① 三种状态同一时刻共存（全链确证）：0x110 收集中（两帧各 200 B 只到首包）、0x111 确实放弃（3 个坏起点后再来 PUSI）、0x112 已证；一个坏起点只到 None => ()：0x113 仍收集中" {
  let pkts = tvw_psi3([
    (0x0F, 0x110, b""),
    (0x0F, 0x111, b""),
    (0x0F, 0x112, b""),
    (0x0F, 0x113, b""),
  ])
  let half = tvw_split(
    0x110,
    tvw_pes(0xC0, tvw_adts(3, 2, 200) + tvw_adts(3, 2, 200)),
  )
  pkts.push(half[0])
  for p in tvw_good(0x112, cc=2) {
    pkts.push(p)
  }
  // 0x111：3 个坏起点（cc 0,1,2）再来一个好 PUSI（cc 3）→ pes_tries ≥ 3 → 放弃
  for k in 0..<3 {
    for p in tvw_bad(0x111, cc=k) {
      pkts.push(p)
    }
  }
  for p in tvw_good(0x111, cc=3) {
    pkts.push(p)
  }
  // 0x113：只一个坏起点
  for p in tvw_bad(0x113, cc=0) {
    pkts.push(p)
  }
  let layout = tvw_feed(pkts)
  assert_eq(tvw_state(layout, 0x110), 0)
  assert_eq(tvw_state(layout, 0x111), 2)
  assert_eq(tvw_state(layout, 0x112), 1)
  assert_eq(tvw_state(layout, 0x113), 0)
  assert_false(tvw_es(layout, 0x110))
  assert_false(tvw_es(layout, 0x111))
  assert_true(tvw_es(layout, 0x112))
  assert_false(tvw_es(layout, 0x113))
  // 对照：3 个坏起点后还没来第 4 个 PUSI → 仍是收集中（pes_tries = 3，但放弃要等下一次 PUSI）
  let pk2 = tvw_psi3([(0x0F, 0x111, b"")])
  for k in 0..<3 {
    for p in tvw_bad(0x111, cc=k) {
      pk2.push(p)
    }
  }
  let l2 = tvw_feed(pk2)
  assert_eq(tvw_state(l2, 0x111), 0)
}

///|
test "ts_adts_verify 白盒 ② 池满引入旧轨：先移除放弃的（0x111），不是最早那条（0x110 已证）；再收集中（0x112）先于已证；最后才撤回已证（0x110）且不留脏值；第 17 条旧流拿不到槽" {
  let streams : Array[(Int32, Int32, Bytes)] = [
    (0x81, 0x103, tvw_reg_ac3()),
    (0x81, 0x104, tvw_reg_ac3()),
    (0x81, 0x105, tvw_reg_ac3()),
  ]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pkts = tvw_psi3(streams)
  // 0x110 已证（最早）；0x111 确实放弃；0x112 收集中（半帧）；0x113–0x11F 已证（13）→ 共 16 槽
  for p in tvw_good(0x110, cc=0) {
    pkts.push(p)
  }
  for k in 0..<3 {
    for p in tvw_bad(0x111, cc=k) {
      pkts.push(p)
    }
  }
  for p in tvw_good(0x111, cc=3) {
    pkts.push(p)
  }
  let half = tvw_split(
    0x112,
    tvw_pes(0xC0, tvw_adts(3, 2, 200) + tvw_adts(3, 2, 200)),
  )
  pkts.push(half[0])
  for i in 3..<16 {
    for p in tvw_good(0x110 + i, cc=i & 0x0F) {
      pkts.push(p)
    }
  }
  let l0 = tvw_feed(pkts)
  assert_eq(l0.es.length(), 16)
  assert_eq(
    (tvw_state(l0, 0x110), tvw_state(l0, 0x111), tvw_state(l0, 0x112)),
    (1, 2, 0),
  )
  assert_true(tvw_es(l0, 0x110))
  // 基线快照（后面的追加都发生在同一数组上，这里留一份给第 4 条旧流的场景用）
  let base = pkts.copy()
  // AC-3 0x103 到：池满 → 让 0x111（放弃）出局，不是 0x110
  let pk1 = pkts
  for p in tvw_split(0x103, tvw_ac3_pes()) {
    pk1.push(p)
  }
  let l1 = tvw_feed(pk1)
  assert_eq(l1.es.length(), 16)
  assert_eq(tvw_state(l1, 0x111), -1)
  assert_eq(tvw_state(l1, 0x110), 1)
  assert_true(tvw_es(l1, 0x110))
  assert_eq(tvw_state(l1, 0x103), 1)
  // AC-3 0x104 到：让收集中的 0x112（先于已证）
  let pk2 = pk1
  for p in tvw_split(0x104, tvw_ac3_pes()) {
    pk2.push(p)
  }
  let l2 = tvw_feed(pk2)
  assert_eq(tvw_state(l2, 0x112), -1)
  assert_eq(tvw_state(l2, 0x110), 1)
  assert_eq(tvw_state(l2, 0x104), 1)
  // AC-3 0x105 到：只剩已证的 AAC 可让 → 让最早那条 0x110，撤回它的字段（不留脏值），其余已证不动
  let pk3 = pk2
  for p in tvw_split(0x105, tvw_ac3_pes()) {
    pk3.push(p)
  }
  let l3 = tvw_feed(pk3)
  assert_eq(l3.es.length(), 16)
  assert_eq(tvw_state(l3, 0x110), -1)
  assert_false(tvw_es(l3, 0x110))
  assert_true(tvw_es(l3, 0x113))
  assert_eq(tvw_state(l3, 0x105), 1)
  // 再来第 4 条旧流（0x106）：池里 13 已证 AAC + 3 旧 = 16，仍让一条已证 AAC（最早的 0x113）——旧类型优先持续有效
  let streams4 : Array[(Int32, Int32, Bytes)] = streams.copy()
  streams4.push((0x81, 0x106, tvw_reg_ac3()))
  let pk4 = tvw_psi3(streams4)
  for p in base[3:] {
    pk4.push(p)
  }
  for pid in [0x103, 0x104, 0x105, 0x106] {
    for p in tvw_split(pid, tvw_ac3_pes()) {
      pk4.push(p)
    }
  }
  let l4 = tvw_feed(pk4)
  assert_eq(l4.es.length(), 16)
  assert_eq(tvw_state(l4, 0x106), 1)
  assert_eq(tvw_state(l4, 0x113), -1)
  assert_false(tvw_es(l4, 0x113))
  assert_true(tvw_es(l4, 0x114))
}

///|
test "ts_adts_verify 白盒 ③ 映射变化仍撤回：AAC 已证后 PMT 换版把它改成 0x11 → 0x110 撤回 / 放弃；同版未变的 0x111 按 ts_es1 口径也放弃 / 撤回（节目版本变 → 该节目全部收集器放弃）" {
  let pkts = tvw_psi3([(0x0F, 0x110, b""), (0x0F, 0x111, b"")])
  let pk = pkts
  for p in tvw_good(0x110, cc=0) {
    pk.push(p)
  }
  for p in tvw_good(0x111, cc=1) {
    pk.push(p)
  }
  let l0 = tvw_feed(pk)
  assert_true(tvw_es(l0, 0x110))
  assert_true(tvw_es(l0, 0x111))
  pk.push(
    tvw_psi(0x0100, 1, tvw_pmt(1, [(0x11, 0x110, b""), (0x0F, 0x111, b"")])),
  )
  // 空包在 ts_packet 里先于 ts_es_packet 就返回（PID 0x1FFF），不触发 sweep；用一个无关 PID 的包触发（报告前 ts_report 也会 sweep：ts.mbt:1150）
  pk.push(Bytes::from_array([0x47, 0x1F, 0xFE, 0x10]) + Bytes::make(184, 0xFF))
  let l1 = tvw_feed(pk)
  assert_false(tvw_es(l1, 0x110))
  assert_eq(tvw_state(l1, 0x110), 2)
  // 0x111（同版未变）：ts_es1 既有口径——节目版本一变，该节目所有收集器都放弃、字段都撤回（ts_es_valid 比版本），AAC 走同一套
  assert_eq(tvw_state(l1, 0x111), 2)
  assert_false(tvw_es(l1, 0x111))
}

///|
/// ④ 既有行为登记（N 与 T 都跑）：AC-3 两条都证出后 PMT 换版只把 0x110 改成 0x06 → 按 ts_es1 口径该节目全部收集器放弃、字段撤回（含同版未变的 0x111）；与 AAC 无关、N 同
test "ts_adts_verify 白盒 ④ 既有行为登记：PMT 换版（AC-3 0x110 → 0x06）→ 0x110 与同版未变的 0x111 都撤回 / 放弃（ts_es1 口径，N 同）" {
  let pkts = tvw_psi3([
    (0x81, 0x110, tvw_reg_ac3()),
    (0x81, 0x111, tvw_reg_ac3()),
  ])
  let pk = pkts
  for p in tvw_split(0x110, tvw_ac3_pes()) {
    pk.push(p)
  }
  for p in tvw_split(0x111, tvw_ac3_pes(), cc0=1) {
    pk.push(p)
  }
  let l0 = tvw_feed(pk)
  assert_true(tvw_es(l0, 0x110))
  assert_true(tvw_es(l0, 0x111))
  pk.push(
    tvw_psi(
      0x0100,
      1,
      tvw_pmt(1, [(0x06, 0x110, b""), (0x81, 0x111, tvw_reg_ac3())]),
    ),
  )
  pk.push(Bytes::from_array([0x47, 0x1F, 0xFE, 0x10]) + Bytes::make(184, 0xFF))
  let l1 = tvw_feed(pk)
  assert_false(tvw_es(l1, 0x110))
  assert_eq(tvw_state(l1, 0x110), 2)
  assert_eq(tvw_state(l1, 0x111), 2)
  assert_false(tvw_es(l1, 0x111))
}
