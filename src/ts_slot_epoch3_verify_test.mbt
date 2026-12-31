///|
// epoch3 产品的换流与节间新映射补测 — 黑盒（公开 probe，只补实测、不修产品）。
// 基线 = epoch3 终态（ts.mbt ec0fc09b…）：换版期间旧表生效、新表攒到齐再切、切换时刷新携带节目、按全表记撤回、
// 携带资格只在换版首节判且对最近完整表的 tsid 判、暂存表指着的 PMT PID 也收进 pending、同版本不同 tsid = 另一张表不合并。
// 判据：①换流 / 缺节 / 首表不齐被打断 ②节间 PMT 与后续版打断（同一读窗内）③两节间唯一新 PMT 四形态 + 齐后重发对照
// ④三节乱序 + PAT/PMT 跨包交错 ⑤短读（内存 Reader 模拟，不算真实 HTTP Range）与 Io。每条独立测试、只记实得、疑似误报按原则设断言保红。
// 复用 多节 PAT 换版用例（epoch3）（tp3_pat_sec / tp3_pat_pkt / tp3_pmt / tp3_v0 / tp3_a）、换轨用例（epoch2）（te2_aac_pes / te2_push_pes / te2_file）、
// ts_es_test（tse_reader / tse_cat）、ts_test（tst_packet / tst_hex / tst_null_packet）、ts_epoch_test（te_section）、ts_ac3reg_test（tar_pmt）、
// ts_slot_epoch_test（tse_tag / TseShortReader / TseIoReader）。

///|
/// 一节 PAT 包（节号 / last / 条目 / tsid / 版本 / cc）
fn tvx_pat(
  ver~ : Int32,
  sec~ : Int32,
  last~ : Int32,
  entries~ : Array[(Int32, Int32)],
  cc~ : Int32,
  tsid~ : Int32 = 0x1234,
) -> Bytes {
  tp3_pat_pkt(cc~, tp3_pat_sec(version=ver, sec~, last~, entries~, tsid~))
}

///|
/// 推一路 AAC PES（首次 cc 0）
fn tvx_pes(pkts : Array[Bytes], pid : Int32, cc~ : Int32 = 0) -> Unit {
  te2_push_pes(pkts, pid, te2_aac_pes(), cc0=cc)
}

///|
/// PID 的三位大写十六进制（110 / 810）
fn tvx_hex(p : Int32) -> String {
  let digits = "0123456789ABCDEF".to_array()
  let mut out = ""
  let mut shift = 8
  while shift >= 0 {
    out = out + digits[((p >> shift) & 0xF).to_int()].to_string()
    shift = shift - 4
  }
  out
}

///|
/// 字串：轨数 + 各 PID 的 "采样率/声道"（无轨 absent）+ psi_scan + tsid + 包统计
fn tvx_facts(r : @moodiainfo.Report, pids : Array[Int32]) -> String {
  let mut out = "tracks " + r.tracks.length().to_string()
  for p in pids {
    out = out + " " + tvx_hex(p) + "=" + tp3_a(r, p)
  }
  out +
  " scan=" +
  (if tse_tag(r, "psi_scan") == "" { "-" } else { tse_tag(r, "psi_scan") }) +
  " tsid=" +
  tse_tag(r, "transport_stream_id") +
  " stats=" +
  tse_tag(r, "ts_packet_stats")
}

///|
/// 请求字串 "at:len:got …"
fn tvx_reqs(rd : TseReader) -> String {
  let mut out = ""
  for e in rd.log {
    out = out +
      " " +
      e.0.to_string() +
      ":" +
      e.1.to_string() +
      ":" +
      e.2.to_string()
  }
  out
}

///|
let tvx_pids : Array[Int32] = [0x110, 0x210, 0x310, 0x810]

///|
async test "tv1）跨流残表即 EOF（188 / 192）：v0 完整 0x1234 三节目已采，v1 只到 s0（tsid 0x5678，cc 2）就 EOF → 旧表照旧三轨 48000/2、truncated 不掩盖、tsid 仍 0x1234（禁旧轨标新 ID）" {
  let tail = [
    tvx_pat(
      ver=1,
      sec=0,
      last=1,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  ]
  let r188 = @moodiainfo.probe(
    tse_reader(te2_file(tp3_v0() + tail, m2ts=false)),
  )
  let r192 = @moodiainfo.probe(tse_reader(te2_file(tp3_v0() + tail, m2ts=true)))
  println("ET TV1 188 " + tvx_facts(r188, tvx_pids))
  println("ET TV1 192 " + tvx_facts(r192, tvx_pids))
  // 真实文件恰止在 s0 末尾（不补空包）：188 用 tse_cat 直接拼、192 用 tst_m2ts 套每包
  let exact = tp3_v0() + tail
  let e188 = @moodiainfo.probe(tse_reader(tse_cat(exact)))
  let e192 = @moodiainfo.probe(tse_reader(tst_m2ts(tse_cat(exact))))
  println("ET TV1 exact188 " + tvx_facts(e188, tvx_pids))
  println("ET TV1 exact192 " + tvx_facts(e192, tvx_pids))
  let want = "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=truncated tsid=4660"
  assert_true(
    tvx_facts(r188, tvx_pids).has_prefix(want),
    msg="188 补空包到 64 件 实得 " + tvx_facts(r188, tvx_pids),
  )
  assert_true(
    tvx_facts(r192, tvx_pids).has_prefix(want),
    msg="192 补空包到 64 件 实得 " + tvx_facts(r192, tvx_pids),
  )
  assert_true(
    tvx_facts(e188, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=truncated",
    ),
    msg="188 恰止 s0 末尾 实得 " + tvx_facts(e188, tvx_pids),
  )
  assert_true(
    tvx_facts(e192, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=truncated",
    ),
    msg="192 恰止 s0 末尾 实得 " + tvx_facts(e192, tvx_pids),
  )
  assert_true(
    tvx_facts(e188, tvx_pids).contains("tsid=4660"),
    msg="恰止 s0 末尾 188：旧轨不得标新 tsid；实得 " +
      tvx_facts(e188, tvx_pids),
  )
}

///|
async test "tv2）同版本换流（188 / 192）：v0 后 tsid 0x5678 的 PAT 仍用版本 0（单节）+ 重发 PMT + PES → 按产品口径「同版另一张表不合并」：旧三轨不动、tsid 仍 0x1234、新流那套不得出现" {
  let pk = tp3_v0()
  pk.push(
    tvx_pat(
      ver=0,
      sec=0,
      last=0,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  )
  pk.push(tp3_pmt(1, 0x100, 0, 0x110, cc=1))
  pk.push(tp3_pmt(3, 0x300, 0, 0x310, cc=1))
  tvx_pes(pk, 0x110, cc=1)
  tvx_pes(pk, 0x310, cc=1)
  let r188 = @moodiainfo.probe(tse_reader(te2_file(pk, m2ts=false)))
  let r192 = @moodiainfo.probe(tse_reader(te2_file(pk, m2ts=true)))
  println("ET TV2 188 " + tvx_facts(r188, tvx_pids))
  println("ET TV2 192 " + tvx_facts(r192, tvx_pids))
  // 对照：同版本、同 last（1，两节）、只改 tsid → 也是另一张表（bad_sections），旧三轨不动
  let pk2 = tp3_v0()
  pk2.push(
    tvx_pat(ver=0, sec=0, last=1, entries=[(1, 0x100)], cc=2, tsid=0x5678),
  )
  pk2.push(
    tvx_pat(
      ver=0,
      sec=1,
      last=1,
      entries=[(2, 0x200), (3, 0x300)],
      cc=3,
      tsid=0x5678,
    ),
  )
  pk2.push(tp3_pmt(1, 0x100, 0, 0x110, cc=1))
  tvx_pes(pk2, 0x110, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET TV2 same-last " + tvx_facts(r2, tvx_pids))
  let want = "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=bad_sections 1 tsid=4660"
  assert_true(
    tvx_facts(r188, tvx_pids).has_prefix(want),
    msg="188 实得 " + tvx_facts(r188, tvx_pids),
  )
  assert_true(
    tvx_facts(r192, tvx_pids).has_prefix(want),
    msg="192 实得 " + tvx_facts(r192, tvx_pids),
  )
  assert_true(
    tvx_facts(r2, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=bad_sections 2 tsid=4660",
    ),
    msg="同版本同 last 只改 tsid：两节都计 bad_sections、旧表不动；实得 " +
      tvx_facts(r2, tvx_pids),
  )
}

///|
async test "tv3）对照·同流缺节（188）：v0 + v1 s0（0x1234）即 EOF → 旧表三轨 48000/2 + truncated、tsid 0x1234" {
  let r = @moodiainfo.probe(
    tse_reader(te2_file(tp3_v0() + tp3_v1(order_a=true).0)),
  )
  println("ET TV3 " + tvx_facts(r, tvx_pids))
  assert_true(
    tvx_facts(r, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=truncated tsid=4660",
    ),
    msg="实得 " + tvx_facts(r, tvx_pids),
  )
}

///|
/// 首表不齐被打断的公共件：首 PAT v0 只到 s0（两节表）+ PMT(1) + PES 0x110 → v1 完整单节（1→0x100、3→0x300）+ PMT(3) + PES 0x310
fn tvx_first_interrupted() -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tvx_pat(ver=0, sec=0, last=1, entries=[(1, 0x100)], cc=0),
    tp3_pmt(1, 0x100, 0, 0x110),
  ]
  tvx_pes(pk, 0x110)
  pk.push(tvx_pat(ver=1, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(tp3_pmt(3, 0x300, 0, 0x310))
  tvx_pes(pk, 0x310)
  pk
}

///|
async test "tv4）首表不齐被打断（188）：新表生效后 3→0x310=48000/2；1 没有 PMT 不出轨；psi_scan=truncated 不掩盖" {
  let rd = tse_reader(te2_file(tvx_first_interrupted()))
  let r = @moodiainfo.probe(rd)
  println("ET TV4 " + tvx_facts(r, tvx_pids) + " reqs=" + tvx_reqs(rd))
  assert_true(
    tvx_facts(r, tvx_pids).has_prefix(
      "tracks 1 110=absent 210=absent 310=48000/2 810=absent scan=truncated tsid=4660",
    ),
    msg="实得 " + tvx_facts(r, tvx_pids),
  )
}

///|
async test "tv4b）首表不齐被打断、齐后重发 PMT(1,0x100) + PES 0x110：1→0x100 在新旧表同号同 PMT PID，不得因换版瞬间暂空被永久禁采 → 110=48000/2（疑似误报保红）" {
  let pk = tvx_first_interrupted()
  pk.push(tp3_pmt(1, 0x100, 0, 0x110, cc=1))
  tvx_pes(pk, 0x110, cc=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET TV4b " + tvx_facts(r, tvx_pids))
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="同号同 PMT PID 不得被永久禁采；实得 " +
      tvx_facts(r, tvx_pids),
  )
  assert_eq(tp3_a(r, 0x310), "48000/2")
}

///|
/// tv5 / tv6 公共前段：v1 s0 列 1→0x400 → 节间 PMT(1,0x400) 列全新 ES 0x810 → v2 完整单节改回 1→0x100（不列 400）→ v3 完整改回 1→0x400（不重发 PMT）
fn tvx_stale_pending_prefix() -> Array[Bytes] {
  let pk = tp3_v0()
  pk.push(tvx_pat(ver=1, sec=0, last=1, entries=[(1, 0x400)], cc=2))
  pk.push(
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[(0x0F, 0x810, b"")]),
    ),
  )
  pk.push(tvx_pat(ver=2, sec=0, last=0, entries=[(1, 0x100)], cc=3))
  pk.push(tvx_pat(ver=3, sec=0, last=0, entries=[(1, 0x400)], cc=4))
  pk
}

///|
async test "tv5）节间 PMT 被后续版打断（同一读窗内）：v3 改回 1→0x400 不重发 PMT + PES 0x810 → 不得出 v1 旧轨（0x810 absent、1 无 PMT → truncated）；核请求记录与实际消费" {
  let pk = tvx_stale_pending_prefix()
  tvx_pes(pk, 0x810)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET TV5 " +
    tvx_facts(r, tvx_pids) +
    " reqs=" +
    tvx_reqs(rd) +
    " pkts=" +
    pk.length().to_string(),
  )
  assert_eq(
    tp3_a(r, 0x810),
    "absent",
    msg="被打断版本的暂存 PMT 不得在下一版复用；实得 " +
      tvx_facts(r, tvx_pids),
  )
  assert_eq(
    tse_tag(r, "psi_scan"),
    "truncated",
    msg="1→0x400 无 PMT：PSI 不齐如实记",
  )
  // 读量单核（放在 810 之后，防数量断言遮住）：补空包到 64 包 = 一个读窗；实际请求 嗅探 16、首窗 512、376 起一次大读到 12032
  assert_eq(pk.length(), 14, msg="真实包数 14（9 + 5），补空包后 64")
  assert_eq(
    tvx_reqs(rd),
    " 0:16:16 0:512:512 376:11656:11656",
    msg="整件在一个读窗内完成的实际请求；实得 " + tvx_reqs(rd),
  )
}

///|
async test "tv6）对照·齐后重发不同 ES 的 PMT(1,0x400,[0x820]) + PES → 必须识别 820=48000/2、810 absent、PSI 齐" {
  let pk = tvx_stale_pending_prefix()
  pk.push(
    tse_psi(
      0x0400,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x0F, 0x820, b"")]),
    ),
  )
  tvx_pes(pk, 0x820)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET TV6 " + tvx_facts(r, [0x110, 0x810, 0x820]))
  assert_eq(
    tp3_a(r, 0x820),
    "48000/2",
    msg="实得 " + tvx_facts(r, [0x110, 0x810, 0x820]),
  )
  assert_eq(tp3_a(r, 0x810), "absent")
  assert_eq(tse_tag(r, "psi_scan"), "")
}

///|
async test "tv7）节间唯一新 PMT·同号换 PID（188 / 192）：v1 s0 列 1→0x400、3→0x300；节间 PMT(1,0x400,[0x810])；s1 列 2→0x200；齐后 PES 0x810 → 810=48000/2、110 absent、210/310 保留、PSI 齐" {
  let tail : Array[Bytes] = [
    tvx_pat(ver=1, sec=0, last=1, entries=[(1, 0x400), (3, 0x300)], cc=2),
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[(0x0F, 0x810, b"")]),
    ),
    tvx_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3),
  ]
  tvx_pes(tail, 0x810)
  let pk = tp3_v0() + tail
  let r188 = @moodiainfo.probe(tse_reader(te2_file(pk, m2ts=false)))
  let r192 = @moodiainfo.probe(tse_reader(te2_file(pk, m2ts=true)))
  println("ET TV7 188 " + tvx_facts(r188, tvx_pids))
  println("ET TV7 192 " + tvx_facts(r192, tvx_pids))
  let want = "tracks 3 110=absent 210=48000/2 310=48000/2 810=48000/2 scan=-"
  assert_true(
    tvx_facts(r188, tvx_pids).has_prefix(want),
    msg="188 实得 " + tvx_facts(r188, tvx_pids),
  )
  assert_true(
    tvx_facts(r192, tvx_pids).has_prefix(want),
    msg="192 实得 " + tvx_facts(r192, tvx_pids),
  )
}

///|
async test "tv8）节间唯一新 PMT·新节目首节已列（188）：v1 s0 列 1、3、4→0x400；节间 PMT(4,0x400,[0x810])；s1 列 2 → 810=48000/2、110/210/310 保留、PSI 齐" {
  let tail : Array[Bytes] = [
    tvx_pat(
      ver=1,
      sec=0,
      last=1,
      entries=[(1, 0x100), (3, 0x300), (4, 0x400)],
      cc=2,
    ),
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=4, version=0, pcr_pid=0x100, streams=[(0x0F, 0x810, b"")]),
    ),
    tvx_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3),
  ]
  tvx_pes(tail, 0x810)
  let r = @moodiainfo.probe(tse_reader(te2_file(tp3_v0() + tail)))
  println("ET TV8 " + tvx_facts(r, tvx_pids))
  assert_true(
    tvx_facts(r, tvx_pids).has_prefix(
      "tracks 4 110=48000/2 210=48000/2 310=48000/2 810=48000/2 scan=-",
    ),
    msg="实得 " + tvx_facts(r, tvx_pids),
  )
}

///|
async test "tv9）节间唯一新 PMT·末节才列（188）：v1 s0 列 1、3；节间 PMT(4,0x400,[0x810])；s1 列 2、4→0x400 → 810=48000/2、PSI 齐" {
  let tail : Array[Bytes] = [
    tvx_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2),
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=4, version=0, pcr_pid=0x100, streams=[(0x0F, 0x810, b"")]),
    ),
    tvx_pat(ver=1, sec=1, last=1, entries=[(2, 0x200), (4, 0x400)], cc=3),
  ]
  tvx_pes(tail, 0x810)
  let r = @moodiainfo.probe(tse_reader(te2_file(tp3_v0() + tail)))
  println("ET TV9 " + tvx_facts(r, tvx_pids))
  assert_true(
    tvx_facts(r, tvx_pids).has_prefix(
      "tracks 4 110=48000/2 210=48000/2 310=48000/2 810=48000/2 scan=-",
    ),
    msg="实得 " + tvx_facts(r, tvx_pids),
  )
}

///|
/// tv10 公共件：v1 tsid 0x5678：s0 列 1→0x100、3→0x300；节间 PMT(1,0x100,v1,[0x910])（旧 ES 0x110、新 ES 0x910）；s1 列 2→0x200
fn tvx_cross_same_pid() -> Array[Bytes] {
  let pk = tp3_v0()
  pk.push(
    tvx_pat(
      ver=1,
      sec=0,
      last=1,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  )
  pk.push(
    tse_psi(
      0x0100,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x0F, 0x910, b"")]),
    ),
  )
  pk.push(
    tvx_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3, tsid=0x5678),
  )
  pk
}

///|
async test "tv10）节间唯一新 PMT·跨流同号同 PID（新旧 ES 不同）：齐后只发新 ES PES 0x910 → 新表列着 1→0x100、该 PMT 在同一换版窗口内到达 → 应识别 910=48000/2、110 absent、tsid 0x5678（疑似误报保红）" {
  let pk = tvx_cross_same_pid()
  tvx_pes(pk, 0x910)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET TV10 " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]))
  assert_eq(
    tse_tag(r, "transport_stream_id"),
    "22136",
    msg="tsid 应为 0x5678 = 22136",
  )
  assert_eq(
    tp3_a(r, 0x910),
    "48000/2",
    msg="同一换版窗口内到达的同号同 PID 新 PMT 应被新表采用；实得 " +
      tvx_facts(r, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r, 0x110), "absent", msg="旧 ES 不得带到新流")
}

///|
async test "tv10b）对照·跨流同号同 PID、齐后重发 PMT(1,0x100,v1,[0x910]) + PES → 910=48000/2、110 absent" {
  let pk = tvx_cross_same_pid()
  pk.push(
    tse_psi(
      0x0100,
      2,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x0F, 0x910, b"")]),
    ),
  )
  tvx_pes(pk, 0x910)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET TV10b " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]))
  assert_eq(
    tp3_a(r, 0x910),
    "48000/2",
    msg="实得 " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r, 0x110), "absent")
}

///|
/// 一节 PSI 跨两个包（首包 PUSI + pointer 0 + 前 184 字节，续包带余下负载）；节不超过 184 字节时只出一包
fn tvx_psi_split(pid : Int32, cc~ : Int32, sec~ : Bytes) -> Array[Bytes] {
  let pay = b"\x00" + sec
  if pay.length() <= 184 {
    [tst_packet(pid, true, cc, pay)]
  } else {
    [
      tst_packet(pid, true, cc, pay[0:184].to_owned()),
      tst_packet(pid, false, cc + 1, pay[184:].to_owned()),
    ]
  }
}

///|
async test "tv11）三节乱序 + PAT/PMT 跨包交错（188）：v1 last=2，发序 s1 → 重发 PMT(2) → s2（3、4→0x400 + 45 个填充节目，节跨两包）→ PMT(4,0x400,[0x810]) 带 180 字节私有描述子跨两包 → s0；齐后 PES 0x810 → 110/210/310 保留、810=48000/2；填充节目无 PMT → truncated 如实记" {
  let s2 : Array[(Int32, Int32)] = [(3, 0x300), (4, 0x400)]
  for i in 0..<45 {
    s2.push((16 + i, 0x500 + i))
  }
  let pat_s2 = tp3_pat_sec(version=1, sec=2, last=2, entries=s2)
  let pmt4 = tar_pmt(program=4, version=0, pcr_pid=0x100, streams=[
    (0x0F, 0x810, b"\x80\xB4" + Bytes::make(180, (0xAA).to_byte())),
  ])
  let pk = tp3_v0()
  pk.push(tvx_pat(ver=1, sec=1, last=2, entries=[(2, 0x200)], cc=2))
  pk.push(tp3_pmt(2, 0x200, 0, 0x210, cc=1))
  let s2pk = tvx_psi_split(0x0000, cc=3, sec=pat_s2)
  assert_eq(s2pk.length(), 2, msg="PAT s2 跨两包")
  for p in s2pk {
    pk.push(p)
  }
  let p4 = tvx_psi_split(0x0400, cc=5, sec=pmt4)
  assert_eq(p4.length(), 2, msg="PMT 4 跨两包")
  for p in p4 {
    pk.push(p)
  }
  pk.push(tvx_pat(ver=1, sec=0, last=2, entries=[(1, 0x100)], cc=7))
  tvx_pes(pk, 0x810)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET TV11 " +
    tvx_facts(r, tvx_pids) +
    " reqs=" +
    tvx_reqs(rd) +
    " pkts=" +
    pk.length().to_string(),
  )
  assert_eq(
    tp3_a(r, 0x810),
    "48000/2",
    msg="跨包 PMT 的新 ES 应采到；实得 " + tvx_facts(r, tvx_pids),
  )
  assert_eq(tp3_a(r, 0x110), "48000/2")
  assert_eq(tp3_a(r, 0x210), "48000/2")
  assert_eq(tp3_a(r, 0x310), "48000/2")
  assert_eq(
    tse_tag(r, "psi_scan"),
    "truncated",
    msg="45 个填充节目无 PMT：PSI 不齐如实记",
  )
}

///|
/// 请求字串（短读 Reader）
fn tvx_reqs_short(rd : TseShortReader) -> String {
  let mut out = ""
  for e in rd.log {
    out = out +
      " " +
      e.0.to_string() +
      ":" +
      e.1.to_string() +
      ":" +
      e.2.to_string()
  }
  out
}

///|
/// tv10b 件（齐后重发 PMT(1,0x100,v1,[0x910]) + PES 0x910 → 完整读确有 910）补空包到 192 包（三个读窗；复用 tp3_file_n）；换流首节在零基第 9 包
fn tvx_tv10b_192() -> Bytes raise {
  let pk = tvx_cross_same_pid()
  pk.push(
    tse_psi(
      0x0100,
      2,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x0F, 0x910, b"")]),
    ),
  )
  tvx_pes(pk, 0x910)
  tp3_file_n(pk, n=192)
}

///|
/// 每条轨的规范字串 "pid:kind/codec sr/ch 或 WxH;"（按轨序）——完整与分段两份报告直接比
fn tvx_tracks(r : @moodiainfo.Report) -> String {
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) =>
        out = out +
          tvx_hex(a.id) +
          ":a/" +
          (match a.codec {
            Some(c) => c
            None => "none"
          }) +
          " " +
          (match a.sample_rate {
            Some(x) => x.to_string()
            None => "none"
          }) +
          "/" +
          (match a.channels {
            Some(x) => x.to_string()
            None => "none"
          }) +
          ";"
      @moodiainfo.Track::Video(v) =>
        out = out +
          tvx_hex(v.id) +
          ":v/" +
          (match v.codec {
            Some(c) => c
            None => "none"
          }) +
          " " +
          v.width.to_string() +
          "x" +
          v.height.to_string() +
          ";"
      _ => out = out + "other;"
    }
  }
  out
}

///|
/// 最小「缺字节」Reader：length() 仍是完整长度；read 只给到 cut_at（第 9 包末尾 1880）为止，之后实收 0；记请求 (at, len, got)
struct TvcCutReader {
  data : Bytes
  cut_at : Int64
  mut calls : Int32
  log : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for TvcCutReader with fn length(self : TvcCutReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TvcCutReader with fn read(
  self : TvcCutReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n : Int64 = if at >= self.cut_at {
    0L
  } else if at + len.to_int64() > self.cut_at {
    self.cut_at - at
  } else {
    len.to_int64()
  }
  let got = self.data[at.to_int():(at + n).to_int()].to_owned()
  self.log.push((at, len, got.length()))
  got
}

///|
/// 请求字串（缺字节 Reader）
fn tvx_reqs_cut(rd : TvcCutReader) -> String {
  let mut out = ""
  for e in rd.log {
    out = out +
      " " +
      e.0.to_string() +
      ":" +
      e.1.to_string() +
      ":" +
      e.2.to_string()
  }
  out
}

///|
async test "tv12）首窗短读 / 缺字节（内存 Reader 模拟，不算真实 HTTP Range），都用 tv10b 件（完整读确有 910）：① 分段读上限 1504（376 起第 2..9 包恰 8 包，16 字节嗅探不计入包长）→ TS 走包在短读后继续分段读到文件尾，两份报告逐轨（轨 ID / 编码 / 音参）、tsid、psi_scan 直接比同；② 最小缺字节 Reader：长度仍完整、实收只到 1880（第 9 包末尾）、从 1880 再请求实收 0 → 锁 TS 容器、换流首节后旧三轨归属照旧 48000/2、未收到的 910 不可出、请求记录；tsid / 注记如实记" {
  let f = tvx_tv10b_192()
  // 完整读 = 阳性对照：910 必须在
  let full : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let rf = @moodiainfo.probe(full)
  println(
    "ET TV12 full " +
    tvx_facts(rf, [0x110, 0x210, 0x310, 0x910]) +
    " tracks=" +
    tvx_tracks(rf) +
    " reqs=" +
    tvx_reqs_short(full),
  )
  assert_eq(
    tp3_a(rf, 0x910),
    "48000/2",
    msg="阳性对照：完整读确有 910；实得 " +
      tvx_facts(rf, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(full.log[0], (0L, 16, 16), msg="嗅探 16")
  assert_eq(full.log[1], (0L, 512, 512), msg="首窗 512")
  assert_eq(full.log[2], (376L, 12032, 12032), msg="376 起一次大读 64 包")
  // ① 分段读：第三次读实收恰到 s0 末尾，之后继续分段到文件尾；两份报告逐轨 / tsid / 注记同
  let cap : Int32 = 8 * 188
  let rs : TseShortReader = { data: f, cap, calls: 0, log: [], }
  let r = @moodiainfo.probe(rs)
  println(
    "ET TV12 seg cap=" +
    cap.to_string() +
    " " +
    tvx_facts(r, [0x110, 0x210, 0x310, 0x910]) +
    " tracks=" +
    tvx_tracks(r) +
    " reqs=" +
    tvx_reqs_short(rs),
  )
  assert_eq(
    r.container,
    @moodiainfo.Container::MpegTs(false),
    msg="实收字节里有完整同步 → TS 容器",
  )
  assert_eq(rs.log[0], (0L, 16, 16), msg="嗅探读完整")
  assert_eq(rs.log[1], (0L, 512, 512), msg="首窗完整")
  assert_eq(
    rs.log[2],
    (376L, 12032, cap),
    msg="第三次读请求同完整读、实收 1504 = 恰到第 9 包末尾；实得 " +
      tvx_reqs_short(rs),
  )
  let mut all_short_ok = true
  let mut at = 376L
  for i in 2..<rs.log.length() {
    let e = rs.log[i]
    let want : Int32 = if e.1 < cap { e.1 } else { cap }
    if e.0 != at || e.2 != want {
      all_short_ok = false
    }
    at = at + e.2.to_int64()
  }
  assert_true(
    all_short_ok,
    msg="每次实收 = min(上限, 请求) 且起点递进；实得 " +
      tvx_reqs_short(rs),
  )
  assert_eq(at, f.length().to_int64(), msg="分段读到文件尾")
  assert_eq(
    tvx_tracks(r),
    tvx_tracks(rf),
    msg="分段 vs 完整：轨 ID / 编码 / 音参逐轨同；实得 " +
      tvx_tracks(r) +
      " vs " +
      tvx_tracks(rf),
  )
  assert_eq(
    tse_tag(r, "transport_stream_id"),
    tse_tag(rf, "transport_stream_id"),
    msg="tsid 同",
  )
  assert_eq(tse_tag(r, "psi_scan"), tse_tag(rf, "psi_scan"), msg="psi_scan 同")
  // ② 缺字节：长度完整、实收只到 1880，之后 0
  let cut : TvcCutReader = { data: f, cut_at: 1880L, calls: 0, log: [], }
  let rc = @moodiainfo.probe(cut)
  println(
    "ET TV12 cut " +
    tvx_facts(rc, [0x110, 0x210, 0x310, 0x910]) +
    " tracks=" +
    tvx_tracks(rc) +
    " reqs=" +
    tvx_reqs_cut(cut),
  )
  assert_eq(rc.container, @moodiainfo.Container::MpegTs(false), msg="TS 容器")
  assert_eq(cut.log[0], (0L, 16, 16), msg="嗅探读完整")
  assert_eq(cut.log[1], (0L, 512, 512), msg="首窗完整")
  assert_eq(
    cut.log[2],
    (376L, 12032, 1504),
    msg="376 起请求 12032、实收 1504 = 恰到第 9 包（v1 s0）末尾",
  )
  assert_true(
    cut.log.length() >= 4 && cut.log[3].0 == 1880L && cut.log[3].2 == 0,
    msg="从 1880 再请求实收 0；实得 " + tvx_reqs_cut(cut),
  )
  assert_eq(
    rc.tracks.length(),
    3,
    msg="换流首节后旧三轨归属照旧；实得 " + tvx_tracks(rc),
  )
  assert_eq(tp3_a(rc, 0x110), "48000/2", msg="旧轨 110 归属与参数照旧")
  assert_eq(tp3_a(rc, 0x210), "48000/2")
  assert_eq(tp3_a(rc, 0x310), "48000/2")
  assert_eq(
    tp3_a(rc, 0x910),
    "absent",
    msg="未收到的 910 不可出（完整读有 910 = 阳性对照在上）",
  )
  println(
    "ET TV12 cut tsid=" +
    tse_tag(rc, "transport_stream_id") +
    " scan=" +
    tse_tag(rc, "psi_scan"),
  )
}

///|
async test "tv13）Io（独立用例）：偏移 0 失败只算嗅探（calls 1）；中途 = 完整读记录里第一个非零偏移的请求（376）→ 前两读成功、第三次原样抛 Io（calls 3），原文锁定" {
  let f = tvx_tv10b_192()
  let full : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let rf = @moodiainfo.probe(full)
  println(
    "ET TV13 full " +
    tvx_facts(rf, [0x110, 0x210, 0x310, 0x910]) +
    " reqs=" +
    tvx_reqs_short(full),
  )
  let mut idx = -1
  for i, e in full.log {
    if idx < 0 && e.0 > 0L {
      idx = i
    }
  }
  assert_true(
    idx >= 0,
    msg="完整读须有非零偏移请求；实得 " + tvx_reqs_short(full),
  )
  let mid_from = full.log[idx].0
  let rd0 : TseIoReader = { data: f, fail_from: 0L, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd0))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(rd0.calls, 1, msg="偏移 0 失败只算嗅探")
  let rd : TseIoReader = { data: f, fail_from: mid_from, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(
    rd.calls.to_int64(),
    idx.to_int64() + 1L,
    msg="前面各读成功、在中途读原样抛",
  )
  println(
    "ET TV13 io mid_from=" +
    mid_from.to_string() +
    " idx=" +
    idx.to_string() +
    " calls=" +
    rd.calls.to_string(),
  )
}
