///|
// ts_hevc2 白盒（复核意见 ①③）：直接看槽位 buf / pend / state，不只看报告。
// ① ts_es_packet 的 PUSI 分支：上一 PES 收尾写回后必须立即停，不把下一 PES 塞进同一槽；第三次尝试的无界 PES 已有可信事实时，
//    第四个 PUSI 只作结束标志（与 EOF 一致），不解第四份，尝试上限 ts_es_pes_tries = 3 不动。
// ③ ts_es_find_hevc_sps：首个完整 SPS 后紧接 00 00 01 恰到窗尾（start >= n）不能把已得的 got 丢掉。
// 向量用 avc_hex（avc_wbtest.mbt）嵌 ts_hevc_test.mbt 同字节的 SPS；包 / 节 / 喂包复用 ts_adts_verify_wbtest.mbt 的 tvw_*。

///|
fn hv_sps_a() -> Bytes {
  avc_hex("420101014000000300b0000003000003001ea0208105eb924dac80")
}

///|
fn hv_sps_b() -> Bytes {
  avc_hex("420101014000000300b0000003000003001ea003c0801107c4b7ae4936b2")
}

///|
fn hv_fill(n : Int32) -> Bytes {
  Bytes::from_array([0x46, 0x01, 0x50]) + Bytes::make(n - 3, 0x00)
}

///|
/// 无界视频 PES（len 0、无 PTS、9 字节头）
fn hv_unbounded(payload : Bytes) -> Bytes {
  Bytes::from_array([0x00, 0x00, 0x01, 0xE0, 0x00, 0x00, 0x80, 0x00, 0x00]) +
  payload
}

///|
/// Annex-B 负载：[sc4][A][sc3][B][sc3][尾 NAL 6]
fn hv_two(a : Bytes, b : Bytes) -> Bytes {
  b"\x00\x00\x00\x01" + a + b"\x00\x00\x01" + b + b"\x00\x00\x01" + hv_fill(6)
}

///|
/// PMT 0x24 → 0x102 + 若干段无界 PES 的包（cc 续）
fn hv_feed_pes(pess : Array[Bytes]) -> TsLayout {
  let pkts : Array[Bytes] = tvw_psi3([(0x24, 0x102, b"")])
  let cc = pkts.length().to_int()
  let mut c = cc
  for pes in pess {
    let ps = tvw_split(0x102, pes, cc0=c)
    for p in ps {
      pkts.push(p)
    }
    c = (c + ps.length().to_int()) & 0x0F
  }
  tvw_feed(pkts)
}

///|
/// 某 PID 的 (state, buf 长度, pend 是否为空)
fn hv_slot(layout : TsLayout, pid : Int32) -> (Int32, Int32, Bool) {
  for e in layout.es {
    if e.pid == pid {
      return (e.state, e.buf.length(), e.pend is None)
    }
  }
  (-1, -1, true)
}

///|
test "ts_hevc2 ① 白盒：无界 PES（两条同值 SPS）收尾写回后，下一 PUSI 立即停——槽 state 1 / buf 0 / pend 空；下一 PES（无 SPS）的包不塞进该槽" {
  let layout = hv_feed_pes([
    hv_unbounded(hv_two(hv_sps_a(), hv_sps_a())),
    hv_unbounded(b"\x00\x00\x00\x01" + hv_fill(400)),
  ])
  assert_eq(tvw_state(layout, 0x102), 1)
  assert_eq(hv_slot(layout, 0x102), (1, 0, true))
  assert_true(tvw_es(layout, 0x102))
}

///|
test "ts_hevc2 ① 白盒：第三次尝试的无界 PES 才有可信事实——第四个 PUSI 只作结束标志（与 EOF 一致）：事实写回、state 1、buf 0、pend 空；不解第四份（第四份带冲突 SPS 也不改写）" {
  let layout = hv_feed_pes([
    hv_unbounded(b"\x00\x00\x00\x01" + hv_fill(30)),
    hv_unbounded(b"\x00\x00\x00\x01" + hv_fill(30)),
    hv_unbounded(hv_two(hv_sps_a(), hv_sps_a())),
    hv_unbounded(hv_two(hv_sps_a(), hv_sps_b())),
  ])
  assert_eq(hv_slot(layout, 0x102), (1, 0, true))
  assert_true(tvw_es(layout, 0x102))
}

///|
test "ts_hevc2 ① 白盒 · 冲突对照：第三次尝试的无界 PES 两条 SPS 冲突 → 第四个 PUSI 到来时放弃、不写回、state 2、buf 0" {
  let layout = hv_feed_pes([
    hv_unbounded(b"\x00\x00\x00\x01" + hv_fill(30)),
    hv_unbounded(b"\x00\x00\x00\x01" + hv_fill(30)),
    hv_unbounded(hv_two(hv_sps_a(), hv_sps_b())),
    hv_unbounded(b"\x00\x00\x00\x01" + hv_fill(30)),
  ])
  assert_eq(hv_slot(layout, 0x102), (2, 0, true))
  assert_false(tvw_es(layout, 0x102))
}

///|
/// 直接喂 ts_es_find_hevc_sps：缓冲 = [sc4][A][sc3][A][sc3]（64 B，末尾的 00 00 01 恰在窗尾、后面没有字节）
fn hv_es_with(buf : Bytes) -> TsEs {
  {
    pid: 0x102,
    program: 1,
    version: 0,
    kind: 3,
    state: 0,
    last_cc: -1,
    last_pay: b"",
    last_pusi: false,
    dup: false,
    in_pes: true,
    pes_tries: 1,
    bounded: true,
    need: 1,
    buf: buf.to_array(),
    scan: 0,
    packets: 1,
    pend: None,
  }
}

///|
test "ts_hevc2 ③ 白盒：两条同值 SPS 后 00 00 01 恰在窗尾（start >= n）→ 已得的事实不丢：(Some(64×64 / 8), false)；冲突对照 → (None, true)；单条同形 → (Some, false)" {
  let both = b"\x00\x00\x00\x01" +
    hv_sps_a() +
    b"\x00\x00\x01" +
    hv_sps_a() +
    b"\x00\x00\x01"
  assert_eq(both.length(), 4 + 27 + 3 + 27 + 3)
  let (f, c) = ts_es_find_hevc_sps(hv_es_with(both))
  assert_false(c)
  assert_true(f is Some(_))
  assert_eq(f.unwrap().width, 64)
  let conflict = b"\x00\x00\x00\x01" +
    hv_sps_a() +
    b"\x00\x00\x01" +
    hv_sps_b() +
    b"\x00\x00\x01"
  let (g, d) = ts_es_find_hevc_sps(hv_es_with(conflict))
  assert_true(d)
  assert_true(g is None)
  let single = b"\x00\x00\x00\x01" + hv_sps_a() + b"\x00\x00\x01"
  let (h, k) = ts_es_find_hevc_sps(hv_es_with(single))
  assert_false(k)
  assert_eq(h.unwrap().width, 64)
}
