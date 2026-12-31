///|
// TS 共享基本流误禁采修订的新增回归 — 黑盒（公开 probe）。
// 一、v1 逆序且 1 改址、另一档 3 的 PMT 齐后才到 → 510 可读；反向 3 改址而 1 仍续列 → 510 可读；三节目共享仅一档仍续列 → 保留；
//   所有原持有者均撤回后另列 510 + 全新 610 + PES → 510 挂轨参数空、610 可读。
// 二、s4 / s5 四组（两节目都续列 / 1 号改 400、3 号仍在 × PMT 节间 / 齐后）各按 188 / 192 用记录实收的 Reader 逐件锁：恰三读、0:16:16、0:512:512、
//   2×step 起到尾（188 从 376、192 从 384）、累加实收 = 16 + 512 + (长 − 2×step)（首窗与续读有重叠，故不等于件长）、唯一 510:aac、tsid 4660、truncated 且无坏节；
//   请求与诊断断言全部排在预期红的参数比较之前；不同包长分别算、不强求字节量相同。每案先完整探测打印再独立断言、保留首败、不按实得倒填。
// 复用 epoch5 共享音轨补测（sv_tracks / sv_510 / sv_two_section / sv_keep_two_v1_reversed）、PAT 换版归属用例（epoch4）（e4_keep_two / e4_pat）、
// epoch4 复核（ev4_pmts / ev4_core）、多节 PAT 换版用例（epoch3）（tp3_a）、epoch3 换流补测（tvx_pes / tvx_reqs_short）、
// ts_es_test（tse_reader / tse_cat）、ts_test（tst_m2ts / tst_null_packet）、ts_slot_epoch_test（TseShortReader / tse_tag）。

///|
/// 三节目共享件：首表 s0 列 1 / 2 / 3，三份 PMT 都列 0x510（只有 110 送过 PES）→ 同流 v1 完整仍同号同 PID → 等新 PMT
fn s6_keep_three() -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(
      ver=0,
      sec=0,
      last=1,
      entries=[(1, 0x100), (2, 0x200), (3, 0x300)],
      cc=0,
    ),
    ev4_pmts(1, 0x100, 0, [0x110, 0x510], cc=0),
    ev4_pmts(2, 0x200, 0, [0x210, 0x510], cc=0),
    ev4_pmts(3, 0x300, 0, [0x310, 0x510], cc=0),
  ]
  tvx_pes(pk, 0x110)
  pk.push(
    e4_pat(
      ver=1,
      sec=0,
      last=0,
      entries=[(1, 0x100), (2, 0x200), (3, 0x300)],
      cc=1,
    ),
  )
  pk
}

///|
/// 读记录：三元组串、次数、实收总量（打印用）
fn s6_reads(rd : TseShortReader) -> String {
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  "reqs=" +
  tvx_reqs_short(rd) +
  " reads=" +
  rd.log.length().to_string() +
  " got_total=" +
  total.to_string()
}

///|
/// 锁一组读记录：恰三读后才取下标；0:16:16、0:512:512、2×step 起到尾且实收同请求；累加实收 = 16 + 512 + (长 − 2×step)
fn s6_lock_reads(
  rd : TseShortReader,
  step : Int32,
  flen : Int32,
  name : String,
) -> Unit raise {
  let third = flen - 2 * step
  assert_eq(
    rd.log.length(),
    3,
    msg=name + " 恰三读；实得 " + s6_reads(rd),
  )
  assert_eq(
    rd.log[0],
    (0L, 16, 16),
    msg=name + " 首读嗅探；实得 " + s6_reads(rd),
  )
  assert_eq(
    rd.log[1],
    (0L, 512, 512),
    msg=name + " 首窗 512；实得 " + s6_reads(rd),
  )
  assert_eq(
    rd.log[2],
    ((2 * step).to_int64(), third, third),
    msg=name +
      " 第三读 2×step 起到尾、实收同请求；实得 " +
      s6_reads(rd),
  )
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  assert_eq(
    total,
    16L + 512L + third.to_int64(),
    msg=name +
      " 累加实收 = 16 + 512 + (长 − 2×step)（首窗与续读重叠）；实得 " +
      s6_reads(rd),
  )
}

///|
/// 锁一组报告的结构：唯一 510:aac、tsid 4660、truncated 且无坏节（坏节 / 坏 CRC / 坏 PES）
fn s6_lock_report(r : @moodiainfo.Report, name : String) -> Unit raise {
  assert_eq(
    r.tracks.length(),
    1,
    msg=name + " 恰一轨；实得 " + sv_tracks(r),
  )
  assert_eq(
    sv_510(r),
    "1/510:aac",
    msg=name + " 唯一 510 声明 AAC；实得 " + sv_tracks(r),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660", msg=name + " tsid")
  let scan = tse_tag(r, "psi_scan")
  assert_true(
    scan.contains("truncated"),
    msg=name + " truncated；实得 scan=" + scan,
  )
  assert_true(
    !scan.contains("bad_sections") &&
    !scan.contains("bad_crc") &&
    !scan.contains("bad_pes"),
    msg=name + " 无坏节；实得 scan=" + scan,
  )
}

///|
async test "a）v1 逆序（entries [3,1]）且 1 改址 400、另一档 3 的 PMT 齐后才到 → 510 可读 48000/2，110 无轨" {
  let pk = sv_keep_two_v1_reversed()
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET S6 a " + sv_tracks(r) + " | " + ev4_core(r, [0x110, 0x510]))
  assert_eq(r.tracks.length(), 1, msg="唯一 510 轨；实得 " + sv_tracks(r))
  assert_eq(
    sv_510(r),
    "1/510:aac",
    msg="510 恰一轨、声明 AAC；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="1 改址后 3 仍续列：510 可读；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="110 无轨；实得 " + sv_tracks(r),
  )
}

///|
async test "b）反向：3 改址 400 而 1 仍续列 → PMT(1,[110,510]) + 新 PES → 510 可读 48000/2、110 48000/2" {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x100), (3, 0x400)], cc=2))
  pk.push(ev4_pmts(1, 0x100, 0, [0x110, 0x510], cc=1))
  tvx_pes(pk, 0x110, cc=1)
  tvx_pes(pk, 0x510, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET S6 b " + sv_tracks(r) + " | " + ev4_core(r, [0x110, 0x510]))
  assert_eq(
    sv_510(r),
    "1/510:aac",
    msg="510 恰一轨、声明 AAC；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="3 改址后 1 仍续列：510 可读；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="110 按新 PMT + 新 PES 可读；实得 " + sv_tracks(r),
  )
}

///|
async test "c）三节目共享 0x510、v2 只留 3（1 / 2 消失）→ PMT(3,[510]) + 新 PES → 510 可读 48000/2" {
  let pk = s6_keep_three()
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET S6 c " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x210, 0x310, 0x510]),
  )
  assert_eq(r.tracks.length(), 1, msg="唯一 510 轨；实得 " + sv_tracks(r))
  assert_eq(
    sv_510(r),
    "1/510:aac",
    msg="510 恰一轨、声明 AAC；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="仅 3 号续列：510 可读；实得 " + sv_tracks(r),
  )
}

///|
async test "d）所有原持有者均撤回（v2 只列新节目 4→400）→ PMT(4,[510,610]) + 两路 PES → 510 挂轨参数空 none/none、610 48000/2" {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(4, 0x400)], cc=2))
  pk.push(ev4_pmts(4, 0x400, 0, [0x510, 0x610], cc=0))
  tvx_pes(pk, 0x510, cc=0)
  tvx_pes(pk, 0x610, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET S6 d " + sv_tracks(r) + " | " + ev4_core(r, [0x110, 0x510, 0x610]),
  )
  assert_eq(
    sv_510(r),
    "1/510:aac",
    msg="510 恰一轨、仍声明 AAC；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "none/none",
    msg="全部原持有者撤回 → 另列的 510 挂轨参数空；实得 " +
      sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x610),
    "48000/2",
    msg="全新 610 可读；实得 " + sv_tracks(r),
  )
}

///|
/// 一组两节四件（节间 / 齐后 × 188 / 192）的探测：先全部打印，再按顺序锁读记录与结构，最后才比参数
async fn s6_four(
  tag : String,
  s0 : Array[(Int32, Int32)],
  s1 : Array[(Int32, Int32)],
  expect_params_equal : Bool,
) -> Unit {
  let kb = sv_two_section(s0, s1, true)
  let ka = sv_two_section(s0, s1, false)
  let f188b = tse_cat(kb.copy())
  let f192b = tst_m2ts(tse_cat(kb.copy()))
  let f188a = tse_cat(ka.copy())
  let f192a = tst_m2ts(tse_cat(ka))
  let rb188 : TseShortReader = { data: f188b, cap: 1000000, calls: 0, log: [], }
  let rb192 : TseShortReader = { data: f192b, cap: 1000000, calls: 0, log: [], }
  let ra188 : TseShortReader = { data: f188a, cap: 1000000, calls: 0, log: [], }
  let ra192 : TseShortReader = { data: f192a, cap: 1000000, calls: 0, log: [], }
  let b188 = @moodiainfo.probe(rb188)
  let b192 = @moodiainfo.probe(rb192)
  let a188 = @moodiainfo.probe(ra188)
  let a192 = @moodiainfo.probe(ra192)
  println(
    "ET S6 " +
    tag +
    " between-188 len=" +
    f188b.length().to_string() +
    " " +
    s6_reads(rb188) +
    " | " +
    sv_tracks(b188) +
    " | " +
    ev4_core(b188, [0x110, 0x510]),
  )
  println(
    "ET S6 " +
    tag +
    " between-192 len=" +
    f192b.length().to_string() +
    " " +
    s6_reads(rb192) +
    " | " +
    sv_tracks(b192) +
    " | " +
    ev4_core(b192, [0x110, 0x510]),
  )
  println(
    "ET S6 " +
    tag +
    " after-188 len=" +
    f188a.length().to_string() +
    " " +
    s6_reads(ra188) +
    " | " +
    sv_tracks(a188) +
    " | " +
    ev4_core(a188, [0x110, 0x510]),
  )
  println(
    "ET S6 " +
    tag +
    " after-192 len=" +
    f192a.length().to_string() +
    " " +
    s6_reads(ra192) +
    " | " +
    sv_tracks(a192) +
    " | " +
    ev4_core(a192, [0x110, 0x510]),
  )
  // 先锁件长与读记录（188 从 376、192 从 384 起；分别算）
  assert_eq(
    f188b.length(),
    kb.length() * 188,
    msg=tag + " between-188 件长 = 包数×188",
  )
  assert_eq(
    f192b.length(),
    kb.length() * 192,
    msg=tag + " between-192 件长 = 包数×192",
  )
  assert_eq(
    f188a.length(),
    ka.length() * 188,
    msg=tag + " after-188 件长 = 包数×188",
  )
  assert_eq(
    f192a.length(),
    ka.length() * 192,
    msg=tag + " after-192 件长 = 包数×192",
  )
  s6_lock_reads(rb188, 188, f188b.length(), tag + " between-188")
  s6_lock_reads(rb192, 192, f192b.length(), tag + " between-192")
  s6_lock_reads(ra188, 188, f188a.length(), tag + " after-188")
  s6_lock_reads(ra192, 192, f192a.length(), tag + " after-192")
  // 再锁结构：唯一 510:aac、tsid 4660、truncated 且无坏节
  s6_lock_report(b188, tag + " between-188")
  s6_lock_report(b192, tag + " between-192")
  s6_lock_report(a188, tag + " after-188")
  s6_lock_report(a192, tag + " after-192")
  // 最后才是参数（预期红处）
  if expect_params_equal {
    assert_eq(
      sv_tracks(b192),
      sv_tracks(b188),
      msg=tag + " 节间 188 / 192 轨道参数同",
    )
    assert_eq(
      sv_tracks(a192),
      sv_tracks(a188),
      msg=tag + " 齐后 188 / 192 轨道参数同",
    )
    assert_eq(
      sv_tracks(a188),
      sv_tracks(b188),
      msg=tag +
        " PMT(3) 节间 vs 齐后轨道参数同；节间 " +
        sv_tracks(b188) +
        " 齐后 " +
        sv_tracks(a188),
    )
  }
  assert_eq(
    tp3_a(b188, 0x510),
    "48000/2",
    msg=tag + " between-188 510；实得 " + sv_tracks(b188),
  )
  assert_eq(
    tp3_a(b192, 0x510),
    "48000/2",
    msg=tag + " between-192 510；实得 " + sv_tracks(b192),
  )
  assert_eq(
    tp3_a(a188, 0x510),
    "48000/2",
    msg=tag +
      " after-188 510（齐后才到 PMT 不得被误禁）；实得 " +
      sv_tracks(a188),
  )
  assert_eq(
    tp3_a(a192, 0x510),
    "48000/2",
    msg=tag + " after-192 510；实得 " + sv_tracks(a192),
  )
}

///|
async test "e）s4 阳性（两节目都续列）× PMT(3) 节间 / 齐后 × 188 / 192：先锁读记录与结构，再比参数 48000/2" {
  let s0 : Array[(Int32, Int32)] = [(3, 0x300)]
  let s1 : Array[(Int32, Int32)] = [(1, 0x100)]
  s6_four("e", s0, s1, true)
}

///|
async test "f）s5（1 号改 400、3 号仍在）× PMT(3) 节间 / 齐后 × 188 / 192：先锁读记录与结构，再比参数 48000/2（齐后才到 PMT 不得被误禁）" {
  let s0 : Array[(Int32, Int32)] = [(3, 0x300)]
  let s1 : Array[(Int32, Int32)] = [(1, 0x400)]
  s6_four("f", s0, s1, true)
}
