///|
// epoch4 修订的复核漏测 — 黑盒（公开 probe，只测不改）。
// 判据：①e4_keep_two(false) 底：v2 两节齐后 PMT 重列 + 全新 PES 三者可读（单节 v2 对照独立一条）；
//   v2 只到 s0 被 v3 打断后续列 / 换 PID
// ②完整旧表：同号换 PMT PID 下从未送 PES 的 510 被撤再列不复采；同流同 PMT PID 换节目号：节间 PMT 旧号错配不生效；
//   只在节间发 PMT(7)、齐后不重发只送新 PES → 新表确列 7→0x100 则 910 应可读（齐后发对照独立一条）
// ③首表未齐 → v1 两节：节间同流同号同 PID PMT 换版 [110]（新表信息）→ 齐后不重发：有新 PES 按新证据、无新 PES 留空；换音参；同版重发后 v2 撤 v3 重列不复采；
//   对照（e4-10 式）：v0 同号同 PID 只移 PMT 位置（节间）→ 齐后无新 PES 空、有新 PES 用新参数
// ④三节跨流乱序缺末节（实际长度真 EOF）与补齐；192 分段 / 缺字节与 188 等义、读量不加。
// 规矩：CC 按 PID 发送次序接续（底件已发 110 cc=0 → 本单 110 只发 cc=1；510 / 610 从 cc=0）；一个测试里多个探测先全部打印再断言（一红不挡）；保留所有首败。
// 注：空包在 ts_packet 里先于 ts_es_packet 返回 → 不触发 sweep；节间的空包不改变收集器状态，s1 本身（非空）才触发。
// 复用 PAT 换版归属用例（epoch4）（e4_pat / e4_pmt / e4_keep_two / e4_aac_441_mono）、epoch3 换流补测（tvx_pes / tvx_facts / tvx_reqs / tvx_reqs_short /
// tvx_cross_same_pid / tvx_tv10b_192 / tvx_hex / tvx_pids / TvcCutReader / tvx_reqs_cut）、多节 PAT 换版用例（epoch3）（tp3_v0 / tp3_a / tp3_file_n）、
// ts_es_test（tse_reader / tse_psi / tse_cat）、换轨用例（epoch2）（te2_file / te2_push_pes）、ts_test（tst_null_packet / tst_m2ts）、ts_ac3reg_test（tar_pmt）、
// ts_slot_epoch_test（tse_tag）。

///|
/// 不含包统计的核心字串：轨数 + 各 PID 采样率/声道 + psi_scan + tsid + remap
fn ev4_core(r : @moodiainfo.Report, pids : Array[Int32]) -> String {
  let mut out = "tracks " + r.tracks.length().to_string()
  for p in pids {
    out = out + " " + tvx_hex(p) + "=" + tp3_a(r, p)
  }
  out +
  " scan=" +
  tse_tag(r, "psi_scan") +
  " tsid=" +
  tse_tag(r, "transport_stream_id") +
  " remap=" +
  ev4_remap(r)
}

///|
/// ts_packet_stats 里的 remap 计数（没有则 none）
fn ev4_remap(r : @moodiainfo.Report) -> String {
  let arr = tse_tag(r, "ts_packet_stats").to_array()
  let word = "remap".to_array()
  let n = arr.length()
  let mut i = 0
  while i + word.length() <= n {
    let mut hit = true
    for j in 0..<word.length() {
      if arr[i + j] != word[j] {
        hit = false
      }
    }
    if hit {
      let mut out = ""
      let mut k = i + word.length()
      while k < n && arr[k] != ',' {
        out = out + arr[k].to_string()
        k = k + 1
      }
      return out
    }
    i = i + 1
  }
  "none"
}

///|
/// 一条多流 PMT 包（列若干 AAC PID）
fn ev4_pmts(
  prog : Int32,
  pmt_pid : Int32,
  ver : Int32,
  pids : Array[Int32],
  cc~ : Int32,
) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = []
  for p in pids {
    streams.push((0x0F, p, b""))
  }
  tse_psi(
    pmt_pid,
    cc,
    tar_pmt(program=prog, version=ver, pcr_pid=0x100, streams~),
  )
}

///|
/// 三路全新 PES：110 cc=1（底件已发 cc=0）、510 / 610 各 cc=0
fn ev4_pes_three(pk : Array[Bytes]) -> Unit {
  tvx_pes(pk, 0x110, cc=1)
  tvx_pes(pk, 0x510, cc=0)
  tvx_pes(pk, 0x610, cc=0)
}

///|
/// 完整旧表：null + PAT v0 单节（1→0x100、3→0x300）+ PMT(1)[110（可选 510）] + PMT(3)[310] + PES 110 / 310（510 从未送 PES）
fn ev4_complete_base(with_510~ : Bool) -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=0),
  ]
  if with_510 {
    pk.push(ev4_pmts(1, 0x100, 0, [0x110, 0x510], cc=0))
  } else {
    pk.push(ev4_pmts(1, 0x100, 0, [0x110], cc=0))
  }
  pk.push(ev4_pmts(3, 0x300, 0, [0x310], cc=0))
  tvx_pes(pk, 0x110)
  tvx_pes(pk, 0x310)
  pk
}

///|
/// 首表未齐：null + PAT v0 s0（last 1，1→0x100、3→0x300）+ PMT(1)[110] + PES 110
fn ev4_first_incomplete() -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=0),
    ev4_pmts(1, 0x100, 0, [0x110], cc=0),
  ]
  tvx_pes(pk, 0x110)
  pk
}

///|
async test "ev1a）e4_keep_two(false) 底：v2 两节（s0 → 空包 ×3 → s1，仍 1→0x100）齐后 PMT 重列 110/510 + 新 610、三路全新 PES → 三者应可读" {
  let pids : Array[Int32] = [0x110, 0x510, 0x610]
  let two = e4_keep_two(share=false)
  two.push(e4_pat(ver=2, sec=0, last=1, entries=[(1, 0x100)], cc=2))
  two.push(tst_null_packet())
  two.push(tst_null_packet())
  two.push(tst_null_packet())
  two.push(e4_pat(ver=2, sec=1, last=1, entries=[(3, 0x300)], cc=3))
  two.push(ev4_pmts(1, 0x100, 2, pids, cc=1))
  ev4_pes_three(two)
  let rd = tse_reader(te2_file(two))
  let r = @moodiainfo.probe(rd)
  println(
    "ET EV1a two-section " +
    ev4_core(r, pids) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats") +
    " | reqs=" +
    tvx_reqs(rd),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="110 可读；实得 " + ev4_core(r, pids),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="510 可读；实得 " + ev4_core(r, pids),
  )
  assert_eq(
    tp3_a(r, 0x610),
    "48000/2",
    msg="610 可读；实得 " + ev4_core(r, pids),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "ev1a-ctl）对照：单节 v2（仍 1→0x100、3→0x300）齐后同一份 PMT + 三路全新 PES → 三者可读，与两节版逐字段同" {
  let pids : Array[Int32] = [0x110, 0x510, 0x610]
  let one = e4_keep_two(share=false)
  one.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=2))
  one.push(ev4_pmts(1, 0x100, 2, pids, cc=1))
  ev4_pes_three(one)
  let rd1 = tse_reader(te2_file(one))
  let r1 = @moodiainfo.probe(rd1)
  println(
    "ET EV1a-ctl single-section " +
    ev4_core(r1, pids) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats") +
    " | reqs=" +
    tvx_reqs(rd1),
  )
  assert_eq(
    tp3_a(r1, 0x110),
    "48000/2",
    msg="对照 110 可读；实得 " + ev4_core(r1, pids),
  )
  assert_eq(tp3_a(r1, 0x510), "48000/2")
  assert_eq(tp3_a(r1, 0x610), "48000/2")
  assert_eq(tse_tag(r1, "transport_stream_id"), "4660")
}

///|
async test "ev1b）v2 只到 s0 被 v3 单节打断：v3 续列（仍 1→0x100）→ 齐后 PMT 重列 110/510/610 + 三路全新 PES → 三者仍可读" {
  let pids : Array[Int32] = [0x110, 0x510, 0x610]
  let pk = e4_keep_two(share=false)
  pk.push(e4_pat(ver=2, sec=0, last=1, entries=[(1, 0x100)], cc=2))
  pk.push(tst_null_packet())
  pk.push(e4_pat(ver=3, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=3))
  pk.push(ev4_pmts(1, 0x100, 3, pids, cc=1))
  ev4_pes_three(pk)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET EV1b interrupted-continued " +
    ev4_core(r, pids) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats") +
    " | reqs=" +
    tvx_reqs(rd),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="续列：110 仍可读；实得 " + ev4_core(r, pids),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="续列：510 仍可读；实得 " + ev4_core(r, pids),
  )
  assert_eq(
    tp3_a(r, 0x610),
    "48000/2",
    msg="续列：610 可读；实得 " + ev4_core(r, pids),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "ev1c）v2 只到 s0 被 v3 单节打断且 v3 把 1 号换 PMT PID 到 0x400 → 齐后 PMT(1,0x400) 重列 110/510/610 + 三路全新 PES → 110/510 真撤回不复采（none/none）、610 阳性" {
  let pids : Array[Int32] = [0x110, 0x510, 0x610]
  let pk = e4_keep_two(share=false)
  pk.push(e4_pat(ver=2, sec=0, last=1, entries=[(1, 0x100)], cc=2))
  pk.push(tst_null_packet())
  pk.push(e4_pat(ver=3, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=3))
  pk.push(ev4_pmts(1, 0x400, 0, pids, cc=0))
  ev4_pes_three(pk)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET EV1c interrupted-pid-change " +
    ev4_core(r, pids) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats") +
    " | reqs=" +
    tvx_reqs(rd),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "none/none",
    msg="换 PID：110 真撤回不复采；实得 " + ev4_core(r, pids),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "none/none",
    msg="换 PID：510（从未建槽）真撤回不复采；实得 " +
      ev4_core(r, pids),
  )
  assert_eq(
    tp3_a(r, 0x610),
    "48000/2",
    msg="换 PID：610 阳性；实得 " + ev4_core(r, pids),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "ev2a）完整旧表同号换 PMT PID（1→0x400）：首个新 PMT 只列 110（从未送 PES 的 510 被撤）→ 110 留空（既有口径）、510 无轨；再下版 PMT 重列 510 + PES → 510 不得复采（真撤回含从未建槽）" {
  let pk = ev4_complete_base(with_510=true)
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x400, 0, [0x110], cc=0))
  tvx_pes(pk, 0x110, cc=1)
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pk.copy())))
  println(
    "ET EV2a after-pid-change " +
    ev4_core(r1, [0x110, 0x310, 0x510]) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  pk.push(ev4_pmts(1, 0x400, 1, [0x110, 0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET EV2a relist-510 " +
    ev4_core(r2, [0x110, 0x310, 0x510]) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r1, 0x110),
    "none/none",
    msg="同号换 PMT PID：旧 PID 留空（既有口径）；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x510]),
  )
  assert_eq(
    tp3_a(r1, 0x510),
    "absent",
    msg="510 未被新 PMT 列：无轨；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x510]),
  )
  assert_eq(tp3_a(r1, 0x310), "48000/2")
  assert_eq(
    tp3_a(r2, 0x510),
    "none/none",
    msg="被撤后再列的从未建槽 510 不得复采；实得 " +
      ev4_core(r2, [0x110, 0x310, 0x510]),
  )
}

///|
/// 勘误（2026-12-30 复核定）：原断言「齐后未发 PMT(7)：910 不出轨」与 epoch5 正式口径相反——
/// s1 到齐即声明接回（节间已给有效 PMT(7)），齐前 PES 不沿用、齐后未重发 PMT → 910 一轨参数空 none/none；原三段构造与字节一字不改，
/// 逐段用 Bytes 相等断言核原始构造 = sv_ev2b_prefix 三阶段（从未齐 → 齐 → 重发），中间不加 PES；其余断言（r0 110 / 910 absent、r2 910 48000/2、110 撤回、310 不受影响）保留。
async test "ev2b）同流同 PMT PID 换节目号（1→7 在 0x100）：节间 PMT(7,0x100,[910]) + PES 910 齐前不生效（旧号错配：旧表节目 1 不改写、110 仍 48000/2、910 不出轨、truncated、tsid 4660）；齐后未发 PMT(7) 910 一轨参数空 none/none（勘误）；齐后才发 PMT(7) + PES → 910 可采、旧 1 号不出轨" {
  let pre = ev4_complete_base(with_510=false)
  pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=1))
  tvx_pes(pre, 0x910, cc=0)
  // 阶段一（从未齐）：独立参照 = sv_ev2b_prefix()；整件 te2_file 字节相等（双方都 copy，避免填充改动原数组）
  let ref0 = sv_ev2b_prefix()
  assert_true(
    te2_file(pre.copy()) == te2_file(ref0.copy()),
    msg="阶段一整件字节 = sv_ev2b_prefix() 整件",
  )
  let n0 = pre.length()
  let r0 = @moodiainfo.probe(tse_reader(te2_file(pre.copy())))
  println(
    "ET EV2b between " +
    ev4_core(r0, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r0, "ts_packet_stats"),
  )
  // 阶段二（齐）：只在阶段一之后追加 v1 s1（7→0x100），不加任何 PES；参照 = 独立 prefix + 自己的 s1（同 ev2b 复刻 r1）
  pre.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  let ref1 = sv_ev2b_prefix()
  ref1.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  assert_eq(
    pre.length(),
    n0 + 1,
    msg="阶段二恰加一包（s1），无中间 PES",
  )
  assert_true(
    te2_file(pre.copy()) == te2_file(ref1.copy()),
    msg="阶段二整件字节 = e-r1 整件",
  )
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pre.copy())))
  println(
    "ET EV2b done-no-pmt " +
    ev4_core(r1, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  // 阶段三（重发）：追加 PMT(7,0x100,[910]) cc=2 + 一包 PES 910 cc=1；参照 = 阶段二参照 + 自己的 PMT + PES（同 ev2b 复刻 r2）
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=2))
  tvx_pes(pre, 0x910, cc=1)
  let ref2 = ref1.copy()
  ref2.push(ev4_pmts(7, 0x100, 0, [0x910], cc=2))
  tvx_pes(ref2, 0x910, cc=1)
  assert_eq(
    pre.length(),
    n0 + 3,
    msg="阶段三恰加两包（PMT + PES 910）",
  )
  assert_true(
    te2_file(pre.copy()) == te2_file(ref2.copy()),
    msg="阶段三整件字节 = e-r2 整件",
  )
  let last = pre[n0 + 2]
  assert_eq(
    ((last[1].to_int() & 0x1F) << 8) | last[2].to_int(),
    0x910,
    msg="阶段三末包 PID = 0x910",
  )
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET EV2b done-with-pmt " +
    ev4_core(r2, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r0, 0x110),
    "48000/2",
    msg="节间旧号错配不生效：旧表节目 1 不改写；实得 " +
      ev4_core(r0, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r0, 0x910),
    "absent",
    msg="节间旧号错配：910 不出轨；实得 " +
      ev4_core(r0, [0x110, 0x310, 0x910]),
  )
  assert_eq(tse_tag(r0, "transport_stream_id"), "4660")
  assert_true(tse_tag(r0, "psi_scan").contains("truncated"))
  assert_eq(
    tp3_a(r1, 0x110),
    "absent",
    msg="节目号 1 消失：110 不出轨；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r1, 0x910),
    "none/none",
    msg="齐后未发 PMT(7)：声明接回、齐前 PES 不沿用 → 910 一轨参数空（勘误，同 e-r1）；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    r1.tracks.length(),
    2,
    msg="r1 恰两轨（310 + 910）；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r1, 0x310),
    "48000/2",
    msg="r1 310 不受影响；实得 " + ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(tse_tag(r1, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(r2, 0x910),
    "48000/2",
    msg="齐后才发的 PMT(7) + PES：910 可采；实得 " +
      ev4_core(r2, [0x110, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r2, 0x110), "absent")
  assert_eq(tp3_a(r2, 0x310), "48000/2")
}

///|
async test "ev2c）同流同 PMT PID 换节目号（1→7 在 0x100）：只在节间发 PMT(7,0x100,[910])，齐后不重发 PMT、只送新 PES 910 → 新表确列 7→0x100 则 910 应可读（节间到的新表 PMT 须暂存接回）" {
  let pre = ev4_complete_base(with_510=false)
  pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=1))
  pre.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  tvx_pes(pre, 0x910, cc=0)
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET EV2c between-only-pmt " +
    ev4_core(r1, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r1, 0x910),
    "48000/2",
    msg="节间 PMT(7) + 齐后新 PES（不重发）：910 应可读；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r1, 0x110), "absent")
}

///|
async test "ev2c-ctl）对照：PMT(7,0x100,[910]) 齐后才发 + 新 PES → 910 可采、旧 1 号不出轨" {
  let ctl = ev4_complete_base(with_510=false)
  ctl.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
  ctl.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  ctl.push(ev4_pmts(7, 0x100, 0, [0x910], cc=1))
  tvx_pes(ctl, 0x910, cc=0)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(ctl)))
  println(
    "ET EV2c-ctl after-pmt " +
    ev4_core(r2, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r2, 0x910),
    "48000/2",
    msg="对照（齐后发 PMT(7) + PES）：910 可采；实得 " +
      ev4_core(r2, [0x110, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r2, 0x110), "absent")
  assert_eq(tp3_a(r2, 0x310), "48000/2")
}

///|
async test "ev3a）首表未齐 → v1 两节，节间同流同号同 PID PMT 换版 [110]（新表信息）→ 齐后不重发、给新 PES → 110 按新证据（48000/2）；不套完整旧表的跨版禁采预期" {
  let pk = ev4_first_incomplete()
  pk.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x100, 1, [0x110], cc=1))
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=2))
  tvx_pes(pk, 0x110, cc=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET EV3a between-pmt-new-pes " +
    ev4_core(r, [0x110]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="节间 PMT（新表信息）+ 齐后新 PES：110 按新证据可读；实得 " +
      ev4_core(r, [0x110]),
  )
}

///|
async test "ev3b）同上但不给新 PES → 110 留空" {
  let pk = ev4_first_incomplete()
  pk.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x100, 1, [0x110], cc=1))
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=2))
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET EV3b between-pmt-no-pes " +
    ev4_core(r, [0x110]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "none/none",
    msg="无新 PES：110 留空；实得 " + ev4_core(r, [0x110]),
  )
}

///|
async test "ev3c）节间 PMT 换音参 [0x111] → 齐后 PES 0x111（44100/1）→ 0x111 44100/1、110 不出轨（旧流撤回）" {
  let pk = ev4_first_incomplete()
  pk.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x100, 1, [0x111], cc=1))
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=2))
  te2_push_pes(pk, 0x111, e4_aac_441_mono(), cc0=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET EV3c new-params " +
    ev4_core(r, [0x110, 0x111]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x111),
    "44100/1",
    msg="换音参：0x111 按新证据 44100/1；实得 " +
      ev4_core(r, [0x110, 0x111]),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="旧流 110 撤回不出轨；实得 " + ev4_core(r, [0x110, 0x111]),
  )
}

///|
async test "ev3d）节间 PMT 换版后齐后同版重发 PMT → v2 撤节目 1 → v3 重列 → PMT + PES → 110 不得复采（真撤回）" {
  let pk = ev4_first_incomplete()
  pk.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x100, 1, [0x110], cc=1))
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=2))
  pk.push(ev4_pmts(1, 0x100, 1, [0x110], cc=2))
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(3, 0x300)], cc=3))
  pk.push(e4_pat(ver=3, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=4))
  pk.push(ev4_pmts(1, 0x100, 2, [0x110], cc=3))
  tvx_pes(pk, 0x110, cc=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET EV3d withdraw-relist " +
    ev4_core(r, [0x110]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "none/none",
    msg="v2 撤节目 1 再 v3 重列：110 不得复采；实得 " +
      ev4_core(r, [0x110]),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "ev3e）对照（e4-10 式，只移 PMT 位置到节间）：同版本 v0、同号同 PID 的 PMT(1,0x100,[110]) 在 v1 两节之间到 → 齐后不重发：无新 PES → 110 留空；给新 PES（44100/1）→ 110 用新参数" {
  let pre = ev4_first_incomplete()
  pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pre.push(ev4_pmts(1, 0x100, 0, [0x110], cc=1))
  pre.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=2))
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pre.copy())))
  println(
    "ET EV3e between-v0-no-pes " +
    ev4_core(r1, [0x110]) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  te2_push_pes(pre, 0x110, e4_aac_441_mono(), cc0=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET EV3e between-v0-new-pes " +
    ev4_core(r2, [0x110]) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r1, 0x110),
    "none/none",
    msg="无新 PES：110 留空（不沿用旧事实）；实得 " +
      ev4_core(r1, [0x110]),
  )
  assert_eq(
    tp3_a(r2, 0x110),
    "44100/1",
    msg="有新 PES：110 用新参数；实得 " + ev4_core(r2, [0x110]),
  )
}

///|
async test "ev4a）三节跨流乱序（tsid 0x5678，last 2）：s2、s0 先到、缺 s1 即真 EOF（实际长度、不补空包）→ 旧表照旧三轨 48000/2（含 210）、truncated、tsid 4660；补 s1 齐 → tsid 22136，重发三份 PMT + PES → 三轨 none/none（跨流既有口径）" {
  let pre = tp3_v0()
  pre.push(
    e4_pat(ver=1, sec=2, last=2, entries=[(3, 0x300)], cc=2, tsid=0x5678),
  )
  pre.push(
    e4_pat(ver=1, sec=0, last=2, entries=[(1, 0x100)], cc=3, tsid=0x5678),
  )
  let f0 = tse_cat(pre)
  println(
    "ET EV4a missing-s1 packets=" +
    pre.length().to_string() +
    " bytes=" +
    f0.length().to_string() +
    "（真 EOF，不补）",
  )
  let r0 = @moodiainfo.probe(tse_reader(f0))
  println(
    "ET EV4a missing-s1 " +
    ev4_core(r0, tvx_pids) +
    " | stats=" +
    tse_tag(r0, "ts_packet_stats"),
  )
  pre.push(
    e4_pat(ver=1, sec=1, last=2, entries=[(2, 0x200)], cc=4, tsid=0x5678),
  )
  let r1 = @moodiainfo.probe(tse_reader(tse_cat(pre.copy())))
  println(
    "ET EV4a done " +
    ev4_core(r1, tvx_pids) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  pre.push(ev4_pmts(1, 0x100, 0, [0x110], cc=1))
  pre.push(ev4_pmts(2, 0x200, 0, [0x210], cc=1))
  pre.push(ev4_pmts(3, 0x300, 0, [0x310], cc=1))
  tvx_pes(pre, 0x110, cc=1)
  tvx_pes(pre, 0x210, cc=1)
  tvx_pes(pre, 0x310, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(tse_cat(pre)))
  println(
    "ET EV4a done-resend " +
    ev4_core(r2, tvx_pids) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r0, 0x110),
    "48000/2",
    msg="缺 s1：旧表照旧；实得 " + ev4_core(r0, tvx_pids),
  )
  assert_eq(
    tp3_a(r0, 0x210),
    "48000/2",
    msg="缺 s1：210 照旧；实得 " + ev4_core(r0, tvx_pids),
  )
  assert_eq(tp3_a(r0, 0x310), "48000/2")
  assert_eq(tse_tag(r0, "transport_stream_id"), "4660")
  assert_true(tse_tag(r0, "psi_scan").contains("truncated"))
  assert_eq(
    tse_tag(r1, "transport_stream_id"),
    "22136",
    msg="三节到齐：tsid = 新流；实得 " + ev4_core(r1, tvx_pids),
  )
  assert_eq(
    tp3_a(r2, 0x110),
    "none/none",
    msg="跨流既有口径：旧 PID 留空；实得 " + ev4_core(r2, tvx_pids),
  )
  assert_eq(tp3_a(r2, 0x210), "none/none")
  assert_eq(tp3_a(r2, 0x310), "none/none")
}

///|
async test "ev4b）192 分段 / 缺字节与 188 等义、读量不加：同一 tv10b 件（跨流 + 节间 PMT + 齐后重发 910 + PES，补到 192 包）188 / 192（tst_m2ts）→ 轨 / 参数 / tsid / 注记逐字段同、完整读次数同、缺字节（实收到第 10 包末尾后为 0）读次数同、旧三轨归属照旧、910 不可出" {
  let f188 = tvx_tv10b_192()
  let f192 = tst_m2ts(f188)
  let full188 : TseShortReader = {
    data: f188,
    cap: 1000000,
    calls: 0,
    log: [],
  }
  let full192 : TseShortReader = {
    data: f192,
    cap: 1000000,
    calls: 0,
    log: [],
  }
  let r188 = @moodiainfo.probe(full188)
  let r192 = @moodiainfo.probe(full192)
  println(
    "ET EV4b full188 " +
    ev4_core(r188, [0x110, 0x910]) +
    " | reqs=" +
    tvx_reqs_short(full188),
  )
  println(
    "ET EV4b full192 " +
    ev4_core(r192, [0x110, 0x910]) +
    " | reqs=" +
    tvx_reqs_short(full192),
  )
  let cut188 : TvcCutReader = { data: f188, cut_at: 1880L, calls: 0, log: [], }
  let cut192 : TvcCutReader = { data: f192, cut_at: 1920L, calls: 0, log: [], }
  let c188 = @moodiainfo.probe(cut188)
  let c192 = @moodiainfo.probe(cut192)
  println(
    "ET EV4b cut188 " +
    ev4_core(c188, [0x110, 0x210, 0x310, 0x910]) +
    " | reqs=" +
    tvx_reqs_cut(cut188),
  )
  println(
    "ET EV4b cut192 " +
    ev4_core(c192, [0x110, 0x210, 0x310, 0x910]) +
    " | reqs=" +
    tvx_reqs_cut(cut192),
  )
  let seg192 : TseShortReader = { data: f192, cap: 8 * 192, calls: 0, log: [], }
  let s192 = @moodiainfo.probe(seg192)
  println(
    "ET EV4b seg192 cap=1536 " +
    ev4_core(s192, [0x110, 0x910]) +
    " reads=" +
    seg192.log.length().to_string() +
    " | reqs=" +
    tvx_reqs_short(seg192),
  )
  assert_eq(f188.length(), 36096)
  assert_eq(f192.length(), 36864, msg="192 = 每包 +4")
  assert_eq(
    ev4_core(r192, [0x110, 0x910]),
    ev4_core(r188, [0x110, 0x910]),
    msg="完整读：188 / 192 逐字段同",
  )
  assert_eq(
    full192.log.length(),
    full188.log.length(),
    msg="完整读次数同（读量不加）",
  )
  assert_eq(full188.log.length(), 5)
  assert_eq(
    ev4_core(c192, [0x110, 0x210, 0x310, 0x910]),
    ev4_core(c188, [0x110, 0x210, 0x310, 0x910]),
    msg="缺字节：188 / 192 逐字段同",
  )
  assert_eq(
    cut192.log.length(),
    cut188.log.length(),
    msg="缺字节读次数同（读量不加）",
  )
  assert_eq(cut188.log.length(), 4)
  assert_eq(cut192.log[3].0, 1920L, msg="192：第 10 包末尾后再请求")
  assert_eq(cut192.log[3].2, 0, msg="192：实收 0")
  assert_eq(
    tse_tag(c192, "transport_stream_id"),
    "4660",
    msg="缺字节：旧轨不得标新 tsid",
  )
  assert_eq(tp3_a(c192, 0x110), "48000/2")
  assert_eq(tp3_a(c192, 0x910), "absent", msg="未收到的 910 不可出")
  assert_eq(
    seg192.log[2],
    (384L, 12288, 1536),
    msg="192 分段：第三次读请求同完整读、实收 1536 = 恰到第 10 包末尾",
  )
  assert_eq(
    ev4_core(s192, [0x110, 0x910]),
    ev4_core(r192, [0x110, 0x910]),
    msg="分段读到尾：结果与完整读同",
  )
}
