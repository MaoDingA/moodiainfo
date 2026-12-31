///|
// TS 换表第二批修订的新增用例 — 黑盒（公开 probe）。
// 只补此前复核没覆盖的：①保护等待期（齐后 PMT 未到）再遇两节换版 + 节间同流同号同 PID 的合法 PMT（换版 / 与旧版同文），只移到达点：
//   齐后无新 PES → 挂轨但参数空；送新 PES → 新参数；真撤回不复采另发下一版 PMT 重列 510 + 新 610 作独立对照（无轨 absent 与挂轨 none/none 分清）
// ②同号改 PMT PID 时共享 PID 不误禁 ③版本回绕（31→0）单节 / 两节 ④同流换号的 negatives（错 PID / 未列 / 非当前 / 坏 CRC / 被打断过期）⑤188 / 192 等义。
// 每条独立、多探测先全部打印再断言、保留首败。e4-8「已生效同版本号不同 ES 按既有口径忽略」的旧断言不改（在既有测试里）。
// 复用 epoch4 复核（ev4_core / ev4_pmts / ev4_pes_three / ev4_complete_base / ev4_first_incomplete）、PAT 换版归属用例（epoch4）（e4_pat / e4_pmt / e4_bad_crc /
// e4_not_current / e4_aac_441_mono）、epoch3 换流补测（tvx_pes / tvx_reqs）、ts_es_test（tse_reader / tse_psi / tse_cat）、换轨用例（epoch2）（te2_file / te2_push_pes）、
// ts_test（tst_null_packet / tst_m2ts）、ts_ac3reg_test（tar_pmt）、ts_slot_epoch_test（tse_tag）。

///|
/// 大端 u32（核节尾 CRC 用）
fn e5_u32(b : Bytes, at : Int32) -> Int64 {
  (b[at].to_int().to_int64() << 24) |
  (b[at + 1].to_int().to_int64() << 16) |
  (b[at + 2].to_int().to_int64() << 8) |
  b[at + 3].to_int().to_int64()
}

///|
/// e4_keep_two(false) 之后：v2 两节（s0 → 空包 → s1，仍 1→0x100、3→0x300），节间给 PMT(1,0x100, 版本 ver, 列 pids)；齐后不再给 PMT
fn e5_wait_two(ver~ : Int32, pids~ : Array[Int32]) -> Array[Bytes] {
  let pk = e4_keep_two(share=false)
  pk.push(e4_pat(ver=2, sec=0, last=1, entries=[(1, 0x100)], cc=2))
  pk.push(tst_null_packet())
  pk.push(ev4_pmts(1, 0x100, ver, pids, cc=1))
  pk.push(e4_pat(ver=2, sec=1, last=1, entries=[(3, 0x300)], cc=3))
  pk
}

///|
async test "e5-1）保护等待期再遇两节换版 + 节间同流同号同 PID PMT 换版 [110]（不列 510）：齐后无新 PES → 110 挂轨参数空、510 无轨（absent）；给新 PES → 110 按新证据可读；再下一版 PMT 重列 510 + 新 610 + 两路新 PES → 510 真撤回不复采（none/none）、610 阳性" {
  let a = e5_wait_two(ver=1, pids=[0x110])
  let ra = @moodiainfo.probe(tse_reader(te2_file(a.copy())))
  println(
    "ET E5-1a no-pes " +
    ev4_core(ra, [0x110, 0x510]) +
    " | stats=" +
    tse_tag(ra, "ts_packet_stats"),
  )
  let b = e5_wait_two(ver=1, pids=[0x110])
  tvx_pes(b, 0x110, cc=1)
  let rb = @moodiainfo.probe(tse_reader(te2_file(b.copy())))
  println(
    "ET E5-1b new-pes " +
    ev4_core(rb, [0x110, 0x510]) +
    " | stats=" +
    tse_tag(rb, "ts_packet_stats"),
  )
  b.push(ev4_pmts(1, 0x100, 2, [0x110, 0x510, 0x610], cc=2))
  tvx_pes(b, 0x110, cc=2)
  tvx_pes(b, 0x510, cc=0)
  tvx_pes(b, 0x610, cc=0)
  let rc = @moodiainfo.probe(tse_reader(te2_file(b)))
  println(
    "ET E5-1c relist-510+610 " +
    ev4_core(rc, [0x110, 0x510, 0x610]) +
    " | stats=" +
    tse_tag(rc, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(ra, 0x110),
    "none/none",
    msg="齐后无新 PES：110 挂轨但参数空（不沿用旧事实）；实得 " +
      ev4_core(ra, [0x110, 0x510]),
  )
  assert_eq(
    tp3_a(ra, 0x510),
    "absent",
    msg="节间 PMT 没列 510：无轨；实得 " +
      ev4_core(ra, [0x110, 0x510]),
  )
  assert_eq(tse_tag(ra, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(rb, 0x110),
    "48000/2",
    msg="送新 PES：110 按新证据可读；实得 " +
      ev4_core(rb, [0x110, 0x510]),
  )
  assert_eq(
    tp3_a(rc, 0x510),
    "none/none",
    msg="被撤后再列的 510 不得复采；实得 " +
      ev4_core(rc, [0x110, 0x510, 0x610]),
  )
  assert_eq(
    tp3_a(rc, 0x610),
    "48000/2",
    msg="新 610 阳性；实得 " + ev4_core(rc, [0x110, 0x510, 0x610]),
  )
  assert_eq(
    tp3_a(rc, 0x110),
    "none/none",
    msg="下一版 PMT 是已生效节目的版本变更：按完整表旧规则 110 不重采（留空）；实得 " +
      ev4_core(rc, [0x110, 0x510, 0x610]),
  )
}

///|
async test "e5-2）同一合法 PMT 只移到达点（与旧版同文：v0 [110,510]，首表 PMT 同款）到节间：齐后未送新 PES → 110 / 510 挂轨参数空；送新 PES → 110 48000/2、510 用新参数 44100/1；不依赖齐后重发" {
  let a = e5_wait_two(ver=0, pids=[0x110, 0x510])
  let ra = @moodiainfo.probe(tse_reader(te2_file(a.copy())))
  println(
    "ET E5-2a no-pes " +
    ev4_core(ra, [0x110, 0x510]) +
    " | stats=" +
    tse_tag(ra, "ts_packet_stats"),
  )
  let b = e5_wait_two(ver=0, pids=[0x110, 0x510])
  tvx_pes(b, 0x110, cc=1)
  te2_push_pes(b, 0x510, e4_aac_441_mono(), cc0=0)
  let rb = @moodiainfo.probe(tse_reader(te2_file(b)))
  println(
    "ET E5-2b new-pes " +
    ev4_core(rb, [0x110, 0x510]) +
    " | stats=" +
    tse_tag(rb, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(ra, 0x110),
    "none/none",
    msg="齐后无新 PES：110 挂轨参数空；实得 " +
      ev4_core(ra, [0x110, 0x510]),
  )
  assert_eq(
    tp3_a(ra, 0x510),
    "none/none",
    msg="齐后无新 PES：510 挂轨参数空；实得 " +
      ev4_core(ra, [0x110, 0x510]),
  )
  assert_eq(tse_tag(ra, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(rb, 0x110),
    "48000/2",
    msg="送新 PES：110 按新证据；实得 " + ev4_core(rb, [0x110, 0x510]),
  )
  assert_eq(
    tp3_a(rb, 0x510),
    "44100/1",
    msg="送新 PES：510 用新参数；实得 " + ev4_core(rb, [0x110, 0x510]),
  )
}

///|
async test "e5-3）完整旧表、0x510 被节目 1（[110,510]）和节目 3（[310,510]）共享：v1 节目 1 同号换 PMT PID 到 0x400、节目 3 续列 → PMT(1,0x400,[110]) + PES 110 / 510 → 110 留空、510 仍属节目 3 可读（不误禁）、310 可读" {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=0),
    ev4_pmts(1, 0x100, 0, [0x110, 0x510], cc=0),
    ev4_pmts(3, 0x300, 0, [0x310, 0x510], cc=0),
  ]
  tvx_pes(pk, 0x110)
  tvx_pes(pk, 0x310)
  tvx_pes(pk, 0x510)
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x400, 0, [0x110], cc=0))
  tvx_pes(pk, 0x110, cc=1)
  tvx_pes(pk, 0x510, cc=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E5-3 shared-pid-pid-change " +
    ev4_core(r, [0x110, 0x310, 0x510]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "none/none",
    msg="同号换 PMT PID：110 留空；实得 " +
      ev4_core(r, [0x110, 0x310, 0x510]),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="另一节目（3）仍列 0x510：不误禁、可读；实得 " +
      ev4_core(r, [0x110, 0x310, 0x510]),
  )
  assert_eq(tp3_a(r, 0x310), "48000/2")
}

///|
/// 首表 v31 s0 未齐（PMT(1) v0 [110] + PES 110）→ v0 单节齐 → PMT(1,0x100,0,[110]) + PES
fn e5_wrap_base() -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=31, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=0),
    ev4_pmts(1, 0x100, 0, [0x110], cc=0),
  ]
  tvx_pes(pk, 0x110)
  pk
}

///|
async test "e5-4）版本回绕 31→0 单节：首表 v31 未齐 → v0 齐（仍 1→0x100）→ 齐后 PMT + 新 PES → 110 可读（保护跨回绕有效）" {
  let pk = e5_wrap_base()
  pk.push(e4_pat(ver=0, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(ev4_pmts(1, 0x100, 0, [0x110], cc=1))
  tvx_pes(pk, 0x110, cc=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E5-4 wrap-single " +
    ev4_core(r, [0x110]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="31→0 回绕后齐：PMT + 新 PES 可读；实得 " +
      ev4_core(r, [0x110]),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "e5-5）版本回绕 31→0 两节（s0 → 空包 → s1）→ 齐后 PMT 重列 110/510 + 新 610、三路新 PES → 三者可读" {
  let pk = e5_wrap_base()
  pk.push(e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100)], cc=1))
  pk.push(tst_null_packet())
  pk.push(e4_pat(ver=0, sec=1, last=1, entries=[(3, 0x300)], cc=2))
  pk.push(ev4_pmts(1, 0x100, 1, [0x110, 0x510, 0x610], cc=1))
  ev4_pes_three(pk)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E5-5 wrap-two-section " +
    ev4_core(r, [0x110, 0x510, 0x610]) +
    " | stats=" +
    tse_tag(r, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="回绕两节：110 可读；实得 " +
      ev4_core(r, [0x110, 0x510, 0x610]),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="510 可读；实得 " + ev4_core(r, [0x110, 0x510, 0x610]),
  )
  assert_eq(tp3_a(r, 0x610), "48000/2")
}

///|
async test "e5-6）同流换号 negatives：v1 两节（1→7 在 0x100），节间依次到 错 PID PMT(7,0x200)、未列 PMT(8,0x100)、非当前 PMT(7,0x100)、坏 CRC PMT(7,0x100) + PES 910 → 齐后无 PMT(7) 可接回：910 不出轨、旧表节目 1 不被改写；齐后才发 PMT(7) → 910 可读" {
  let pre = ev4_complete_base(with_510=false)
  pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
  pre.push(ev4_pmts(7, 0x200, 0, [0x910], cc=0))
  pre.push(ev4_pmts(8, 0x100, 0, [0x910], cc=1))
  // 坏节助手接收的是 tar_pmt 节（不是 188 整包——整包末字节可能是填充）：先改节、再 tse_psi 封包；分别核 CRC 坏 / 非当前节本身合法
  let good = tar_pmt(program=7, version=0, pcr_pid=0x100, streams=[
    (0x0F, 0x910, b""),
  ])
  let bad = e4_bad_crc(good)
  let nc = e4_not_current(good)
  let n = good.length()
  // CRC 用夹具自己的 te_section（节体 → 节 + CRC）重算比对（产品的 ts_crc32 是私有的，测试里不直接用）
  assert_eq(
    e5_u32(te_section(good[0:n - 4].to_owned()), n - 4),
    e5_u32(good, n - 4),
    msg="原件 CRC 合法",
  )
  assert_true(
    e5_u32(te_section(bad[0:n - 4].to_owned()), n - 4) != e5_u32(bad, n - 4),
    msg="坏 CRC 节：节体重算的 CRC 与尾部不符",
  )
  assert_eq(
    nc[5].to_int(),
    good[5].to_int() & 0xFE,
    msg="非当前：只清 bit0",
  )
  assert_eq(
    e5_u32(te_section(nc[0:n - 4].to_owned()), n - 4),
    e5_u32(nc, n - 4),
    msg="非当前节 CRC 合法（只测不应用）",
  )
  println(
    "ET E5-6 fixtures good=" +
    good.length().to_string() +
    "B crc_ok bad_crc_mismatch nc_bit0=" +
    nc[5].to_string(),
  )
  pre.push(tse_psi(0x0100, 2, nc))
  pre.push(tse_psi(0x0100, 3, bad))
  tvx_pes(pre, 0x910, cc=0)
  let r0 = @moodiainfo.probe(tse_reader(te2_file(pre.copy())))
  println(
    "ET E5-6 between-negatives " +
    ev4_core(r0, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r0, "ts_packet_stats"),
  )
  pre.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pre.copy())))
  println(
    "ET E5-6 done-no-valid-pmt " +
    ev4_core(r1, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=4))
  tvx_pes(pre, 0x910, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET E5-6 done-with-pmt " +
    ev4_core(r2, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r0, 0x110),
    "48000/2",
    msg="节间 negatives 不污染旧表；实得 " +
      ev4_core(r0, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r0, 0x910),
    "absent",
    msg="错 PID / 未列 / 非当前 / 坏 CRC 均不生效；实得 " +
      ev4_core(r0, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r1, 0x910),
    "absent",
    msg="齐后没有可接回的有效 PMT(7)：910 不出轨；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(tse_tag(r1, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(r2, 0x910),
    "48000/2",
    msg="齐后才发的有效 PMT(7)：910 可读；实得 " +
      ev4_core(r2, [0x110, 0x310, 0x910]),
  )
}

///|
async test "e5-7）暂存被打断过期：v1 两节节间 PMT(7,0x100,[910]) + PES → 被 v2 单节（仍 7→0x100）打断 → v2 到齐时 v1 轮的暂存作废：910 不出轨；之后 PMT(7) 齐后发 → 可读" {
  let pre = ev4_complete_base(with_510=false)
  pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=1))
  tvx_pes(pre, 0x910, cc=0)
  pre.push(e4_pat(ver=2, sec=0, last=0, entries=[(7, 0x100), (3, 0x300)], cc=2))
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pre.copy())))
  println(
    "ET E5-7 interrupted-expired " +
    ev4_core(r1, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r1, "ts_packet_stats"),
  )
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=2))
  tvx_pes(pre, 0x910, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET E5-7 then-pmt " +
    ev4_core(r2, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(r2, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(r1, 0x910),
    "absent",
    msg="被打断那一轮的暂存不得接回；实得 " +
      ev4_core(r1, [0x110, 0x310, 0x910]),
  )
  assert_eq(tse_tag(r1, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(r2, 0x910),
    "48000/2",
    msg="之后齐后发的 PMT(7)：可读；实得 " +
      ev4_core(r2, [0x110, 0x310, 0x910]),
  )
}

///|
async test "e5-8）188 / 192 等义：两节场景（e4_keep_two 底 + v2 两节 + 重列 + 三路 PES）与首表未齐场景（v1 两节节间 PMT 换版 + 新 PES）各按 188 / 192（tst_m2ts）→ 逐字段同且 110 可读" {
  let two = e4_keep_two(share=false)
  two.push(e4_pat(ver=2, sec=0, last=1, entries=[(1, 0x100)], cc=2))
  two.push(tst_null_packet())
  two.push(e4_pat(ver=2, sec=1, last=1, entries=[(3, 0x300)], cc=3))
  two.push(ev4_pmts(1, 0x100, 2, [0x110, 0x510, 0x610], cc=1))
  ev4_pes_three(two)
  let a188 = @moodiainfo.probe(tse_reader(tse_cat(two.copy())))
  let a192 = @moodiainfo.probe(tse_reader(tst_m2ts(tse_cat(two))))
  println("ET E5-8 two-section 188 " + ev4_core(a188, [0x110, 0x510, 0x610]))
  println("ET E5-8 two-section 192 " + ev4_core(a192, [0x110, 0x510, 0x610]))
  let three = ev4_first_incomplete()
  three.push(
    e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=1),
  )
  three.push(ev4_pmts(1, 0x100, 1, [0x110], cc=1))
  three.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=2))
  tvx_pes(three, 0x110, cc=1)
  let b188 = @moodiainfo.probe(tse_reader(tse_cat(three.copy())))
  let b192 = @moodiainfo.probe(tse_reader(tst_m2ts(tse_cat(three))))
  println("ET E5-8 first-incomplete 188 " + ev4_core(b188, [0x110]))
  println("ET E5-8 first-incomplete 192 " + ev4_core(b192, [0x110]))
  assert_eq(
    ev4_core(a192, [0x110, 0x510, 0x610]),
    ev4_core(a188, [0x110, 0x510, 0x610]),
    msg="两节场景 188 / 192 逐字段同",
  )
  assert_eq(
    ev4_core(b192, [0x110]),
    ev4_core(b188, [0x110]),
    msg="首表未齐场景 188 / 192 逐字段同",
  )
  assert_eq(
    tp3_a(a192, 0x110),
    "48000/2",
    msg="两节 192：110 可读；实得 " +
      ev4_core(a192, [0x110, 0x510, 0x610]),
  )
  assert_eq(
    tp3_a(b192, 0x110),
    "48000/2",
    msg="首表未齐 192：110 按新证据可读；实得 " +
      ev4_core(b192, [0x110]),
  )
}

///|
async test "e5-9）勘误对照（与 N 的 ev2b 同一输入：完整旧表 → v1 两节节间 PMT(7,0x100,[910]) + PES 910）：齐前 910 无轨（节间 PES 不沿用）；齐后不重发 PMT → 910 挂轨参数空（none/none）；齐后只给新 PES → 可读；重发同版 PMT 再给 PES → 仍可读。ev2b 第二步「齐后 absent」的旧断言与此冲突，冻结不改、留红交报" {
  let mk = fn() -> Array[Bytes] {
    let pre = ev4_complete_base(with_510=false)
    pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
    pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=1))
    tvx_pes(pre, 0x910, cc=0)
    pre
  }
  let a = mk()
  let ra = @moodiainfo.probe(tse_reader(te2_file(a)))
  println(
    "ET E5-9a before-done " +
    ev4_core(ra, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(ra, "ts_packet_stats"),
  )
  let b = mk()
  b.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  let rb = @moodiainfo.probe(tse_reader(te2_file(b.copy())))
  println(
    "ET E5-9b done-no-pes " +
    ev4_core(rb, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(rb, "ts_packet_stats"),
  )
  tvx_pes(b, 0x910, cc=1)
  let rc = @moodiainfo.probe(tse_reader(te2_file(b.copy())))
  println(
    "ET E5-9c done-pes-only " +
    ev4_core(rc, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(rc, "ts_packet_stats"),
  )
  b.push(ev4_pmts(7, 0x100, 0, [0x910], cc=2))
  tvx_pes(b, 0x910, cc=2)
  let rd = @moodiainfo.probe(tse_reader(te2_file(b)))
  println(
    "ET E5-9d resend-pmt-pes " +
    ev4_core(rd, [0x110, 0x310, 0x910]) +
    " | stats=" +
    tse_tag(rd, "ts_packet_stats"),
  )
  assert_eq(
    tp3_a(ra, 0x910),
    "absent",
    msg="齐前：节间 PES 不沿用、910 无轨；实得 " +
      ev4_core(ra, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(ra, 0x110),
    "48000/2",
    msg="齐前旧表节目 1 不被改写",
  )
  assert_eq(
    tp3_a(rb, 0x910),
    "none/none",
    msg="齐后不重发 PMT：按声明挂轨参数空；实得 " +
      ev4_core(rb, [0x110, 0x310, 0x910]),
  )
  assert_eq(tse_tag(rb, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(rc, 0x910),
    "48000/2",
    msg="齐后只给新 PES（不重发 PMT）：可读；实得 " +
      ev4_core(rc, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(rd, 0x910),
    "48000/2",
    msg="重发同版 PMT + PES：仍可读；实得 " +
      ev4_core(rd, [0x110, 0x310, 0x910]),
  )
  assert_eq(tp3_a(rd, 0x110), "absent")
  assert_eq(tp3_a(rd, 0x310), "48000/2")
}
