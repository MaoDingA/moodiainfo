///|
// PAT 换版前后生效表 / 暂存映射 / ES 撤回归属错位的一单修订 — 黑盒（公开 probe）。
// 判据（四组）。①生效表身份（换版期间 tsid 不先变；齐后身份与轨同步）②暂存映射只属本轮换表、换版期间 PMT 一律只暂存给新表
// ③续列保护（只在首表未齐被同流新版打断时；真撤回含从未建槽 / 跨流 / 再被打断照旧禁采；新 PMT 到了不沿用旧参数、不跨版拼包）④守旧口径
// （同流节间更新、错号、未列无关 PID、重发不耗尽暂存、CRC 坏 / 非当前、乱序、PMT 先于 PAT、同版另一张表）。每条独立、只记实得。
// 复用 多节 PAT 换版用例（epoch3）（tp3_*）、epoch3 换流补测（tvx_pat / tvx_pes / tvx_facts / tvx_pids / tvx_tracks / tvx_hex / TvcCutReader /
// tvx_reqs_cut / tvx_first_interrupted / tvx_stale_pending_prefix / tvx_cross_same_pid / tvx_tv10b_192）、换轨用例（epoch2）（te2_aac_pes / te2_push_pes /
// te2_file）、ts_es_test（tse_reader / tse_cat / tse_psi / tse_pes）、ts_test（tst_m2ts / tst_hex / tst_null_packet）、ts_adts_test（tad_payload）、
// ts_ac3reg_test（tar_pmt）、ts_slot_epoch_test（tse_tag）。

///|
/// 一节 PAT 包
fn e4_pat(
  ver~ : Int32,
  sec~ : Int32,
  last~ : Int32,
  entries~ : Array[(Int32, Int32)],
  cc~ : Int32,
  tsid~ : Int32 = 0x1234,
) -> Bytes {
  tvx_pat(ver~, sec~, last~, entries~, cc~, tsid~)
}

///|
/// PMT 节包（列一条 AAC `pid`）
fn e4_pmt(
  prog : Int32,
  pmt_pid : Int32,
  ver : Int32,
  pid : Int32,
  cc~ : Int32 = 0,
) -> Bytes {
  tse_psi(
    pmt_pid,
    cc,
    tar_pmt(program=prog, version=ver, pcr_pid=0x100, streams=[(0x0F, pid, b"")]),
  )
}

///|
/// 翻 CRC 末字节（坏 CRC 节）
fn e4_bad_crc(sec : Bytes) -> Bytes {
  let n = sec.length()
  sec[0:n - 1].to_owned() +
  Bytes::from_array([(sec[n - 1].to_int() ^ 1).to_byte()])
}

///|
/// 非当前（current_next = 0）：版本字节 bit0 清零后重算 CRC（节本身要合法，只测「不应用」）
fn e4_not_current(sec : Bytes) -> Bytes {
  let n = sec.length()
  let b = sec[0:n - 4].to_owned().to_array()
  b[5] = (b[5].to_int() & 0xFE).to_byte()
  te_section(Bytes::from_array(b))
}

///|
/// 另一路 AAC PES：采样率下标 4（44100）、单声道
fn e4_aac_441_mono() -> Bytes {
  tse_pes(0xC0, payload=tad_payload(sf_idx=4, ch_cfg=1))
}

///|
async test "e4-1）换版期间身份不变：跨流只到 s0 即 EOF（188 真实 10 包 / 192 真实 10 包）→ 旧三轨 48000/2、truncated、tsid 显式 = 4660；补 s1 到齐 + 重发 PMT 后 tsid = 22136、轨 = 新表" {
  let tail0 = [
    e4_pat(
      ver=1,
      sec=0,
      last=1,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  ]
  let f188 = tse_cat(tp3_v0() + tail0)
  let f192 = tst_m2ts(tse_cat(tp3_v0() + tail0))
  let r188 = @moodiainfo.probe(tse_reader(f188))
  let r192 = @moodiainfo.probe(tse_reader(f192))
  println(
    "ET E4-1 eof188 bytes=" +
    f188.length().to_string() +
    " " +
    tvx_facts(r188, tvx_pids),
  )
  println(
    "ET E4-1 eof192 bytes=" +
    f192.length().to_string() +
    " " +
    tvx_facts(r192, tvx_pids),
  )
  assert_eq(f188.length(), 1880, msg="真实 10 包恰止 s0 末尾")
  assert_eq(f192.length(), 1920, msg="192 真实 10 包")
  assert_eq(
    tse_tag(r188, "transport_stream_id"),
    "4660",
    msg="188：换版期间 tsid 不得先变 0x5678",
  )
  assert_eq(
    tse_tag(r192, "transport_stream_id"),
    "4660",
    msg="192：换版期间 tsid 不得先变 0x5678",
  )
  assert_true(
    tvx_facts(r188, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=truncated",
    ),
    msg="188 实得 " + tvx_facts(r188, tvx_pids),
  )
  assert_true(
    tvx_facts(r192, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=truncated",
    ),
    msg="192 实得 " + tvx_facts(r192, tvx_pids),
  )
  // 到齐：tsid 与轨同步到新表（1、3 重发 PMT + PES）
  let full = tp3_v0() +
    tail0 +
    [
      e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3, tsid=0x5678),
      e4_pmt(1, 0x100, 0, 0x110, cc=1),
      e4_pmt(3, 0x300, 0, 0x310, cc=1),
    ]
  tvx_pes(full, 0x110, cc=1)
  tvx_pes(full, 0x310, cc=1)
  let rf = @moodiainfo.probe(tse_reader(te2_file(full)))
  println("ET E4-1 done " + tvx_facts(rf, tvx_pids))
  assert_eq(
    tse_tag(rf, "transport_stream_id"),
    "22136",
    msg="齐后 tsid = 新流",
  )
  assert_true(
    tvx_facts(rf, tvx_pids).has_prefix(
      "tracks 2 110=none/none 210=absent 310=none/none 810=absent",
    ),
    msg="跨流不捡旧轨（既有口径）；实得 " +
      tvx_facts(rf, tvx_pids),
  )
}

///|
async test "e4-2）缺字节 Reader（tv10b 件，长度完整、实收到 1880 后为 0）：tsid 显式 = 4660、旧三轨 48000/2、未收 910 不可出、TS 容器、请求记录" {
  let f = tvx_tv10b_192()
  let cut : TvcCutReader = { data: f, cut_at: 1880L, calls: 0, log: [], }
  let r = @moodiainfo.probe(cut)
  println(
    "ET E4-2 cut " +
    tvx_facts(r, [0x110, 0x210, 0x310, 0x910]) +
    " reqs=" +
    tvx_reqs_cut(cut),
  )
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(
    tse_tag(r, "transport_stream_id"),
    "4660",
    msg="缺字节：换流首节后旧轨不得标新 tsid",
  )
  assert_eq(r.tracks.length(), 3, msg="实得 " + tvx_tracks(r))
  assert_eq(tp3_a(r, 0x110), "48000/2")
  assert_eq(tp3_a(r, 0x210), "48000/2")
  assert_eq(tp3_a(r, 0x310), "48000/2")
  assert_eq(tp3_a(r, 0x910), "absent", msg="未收到的 910 不可出")
  assert_eq(cut.log[2], (376L, 12032, 1504))
  assert_true(
    cut.log.length() >= 4 && cut.log[3].0 == 1880L && cut.log[3].2 == 0,
    msg="实得 " + tvx_reqs_cut(cut),
  )
}

///|
/// 跨流换版 + 节间新 PMT（1,0x100,v1,[0x910]）的公共前段：v1 s0（0x5678）→ PMT → （EOF / s1）
fn e4_cross_prefix() -> Array[Bytes] {
  let pk = tp3_v0()
  pk.push(
    e4_pat(
      ver=1,
      sec=0,
      last=1,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  )
  pk.push(e4_pmt(1, 0x100, 1, 0x910, cc=1))
  pk
}

///|
async test "e4-3）跨流节间新 PMT 不污染旧表：到 PMT 即 EOF → 旧 110 仍 48000/2、tsid 4660、truncated；再被同新 tsid 的 v2 单节打断 → 残表暂存作废，重发 PMT(1,0x100,v2,[0x930]) + PES 才识别 930、110 absent" {
  let eof = @moodiainfo.probe(tse_reader(te2_file(e4_cross_prefix())))
  println("ET E4-3 eof " + tvx_facts(eof, [0x110, 0x210, 0x310, 0x910]))
  assert_eq(tse_tag(eof, "transport_stream_id"), "4660")
  assert_eq(
    tp3_a(eof, 0x110),
    "48000/2",
    msg="节间新 PMT 不得写旧表；实得 " +
      tvx_facts(eof, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(tp3_a(eof, 0x910), "absent")
  assert_eq(tse_tag(eof, "psi_scan"), "truncated")
  let pk = e4_cross_prefix()
  pk.push(
    e4_pat(
      ver=2,
      sec=0,
      last=0,
      entries=[(1, 0x100), (3, 0x300)],
      cc=3,
      tsid=0x5678,
    ),
  )
  tvx_pes(pk, 0x910, cc=0)
  let ri = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E4-3 interrupted " + tvx_facts(ri, [0x110, 0x210, 0x310, 0x910, 0x930]),
  )
  assert_eq(
    tp3_a(ri, 0x910),
    "absent",
    msg="被 v2 打断的 v1 暂存 PMT 不得复用；实得 " +
      tvx_facts(ri, [0x110, 0x210, 0x310, 0x910, 0x930]),
  )
  assert_eq(tse_tag(ri, "transport_stream_id"), "22136")
  pk.push(e4_pmt(1, 0x100, 2, 0x930, cc=2))
  tvx_pes(pk, 0x930, cc=0)
  let rr = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E4-3 resent " + tvx_facts(rr, [0x110, 0x210, 0x310, 0x910, 0x930]),
  )
  assert_eq(
    tp3_a(rr, 0x930),
    "48000/2",
    msg="重发的新 PMT 必须在；实得 " +
      tvx_facts(rr, [0x110, 0x210, 0x310, 0x910, 0x930]),
  )
  assert_eq(tp3_a(rr, 0x110), "absent")
}

///|
async test "e4-4）跨流同号同 PID：节间 PMT 只暂存、到齐后 910 可采、无新 PMT 严禁借旧；没有节间 PMT 时齐后重发同 PID 的 PMT + PES 仍留空（te3-4 既有口径）" {
  let pk = tvx_cross_same_pid()
  tvx_pes(pk, 0x910)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-4 staged " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]))
  assert_eq(
    tp3_a(r, 0x910),
    "48000/2",
    msg="实得 " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r, 0x110), "absent", msg="无新 PMT 不得借旧 ES")
  assert_eq(tse_tag(r, "transport_stream_id"), "22136")
  let pk2 = tp3_v0() +
    [
      e4_pat(
        ver=1,
        sec=0,
        last=1,
        entries=[(1, 0x100), (3, 0x300)],
        cc=2,
        tsid=0x5678,
      ),
      e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3, tsid=0x5678),
      e4_pmt(1, 0x100, 0, 0x110, cc=1),
    ]
  tvx_pes(pk2, 0x110, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println(
    "ET E4-4 no-staged-resend " + tvx_facts(r2, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r2, 0x110),
    "none/none",
    msg="跨流同 PID 重发仍留空；实得 " +
      tvx_facts(r2, [0x110, 0x210, 0x310, 0x910]),
  )
}

///|
async test "e4-5）跨流同 PMT PID 换节目号：节间 PMT(7,0x100,[0x910]) 不按旧表号拒、到齐按新表双匹配 → 910 可采、旧 1 号真撤回；错号（非换版期间）仍不应用；未列无关 PID 的暂存不影响结果；同（节目号,PID）重发 200 次不耗尽暂存" {
  let pk = tp3_v0()
  pk.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=2, tsid=0x5678))
  pk.push(e4_pmt(7, 0x100, 0, 0x910, cc=1))
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=3, tsid=0x5678))
  tvx_pes(pk, 0x910)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-5 renumbered " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]))
  assert_eq(
    tp3_a(r, 0x910),
    "48000/2",
    msg="新表双匹配接回；实得 " +
      tvx_facts(r, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r, 0x110), "absent", msg="节目 1 消失 = 真撤回")
  // 非换版期间错号：PMT(9,0x100) 与生效表节目 1 不符 → 不应用
  let pk2 = tp3_v0()
  pk2.push(e4_pmt(9, 0x100, 1, 0x950, cc=1))
  tvx_pes(pk2, 0x110, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-5 wrong-number " + tvx_facts(r2, [0x110, 0x210, 0x310, 0x950]))
  assert_eq(tp3_a(r2, 0x110), "48000/2", msg="错号不应用")
  assert_eq(tp3_a(r2, 0x950), "absent")
  // A. 200 个不同（节目号, PID）的无关 PMT 超过 128 上限（每个 PID 首包）：按上限如实报 capped、不错配；到齐后 4→0x400 无 PMT → truncated
  //    （件长 > 64 包：用 tse_cat 原长拼接）
  let pa = tp3_v0()
  pa.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2))
  for i in 0..<200 {
    pa.push(e4_pmt(20 + i, 0x500 + i, 0, 0x900 + i, cc=0))
  }
  pa.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200), (4, 0x400)], cc=3))
  tvx_pes(pa, 0x810)
  let ra = @moodiainfo.probe(tse_reader(tse_cat(pa)))
  println(
    "ET E4-5 flood-distinct pkts=" +
    pa.length().to_string() +
    " " +
    tvx_facts(ra, [0x110, 0x210, 0x310, 0x810, 0x900]),
  )
  assert_true(
    tse_tag(ra, "psi_scan").contains("capped"),
    msg="超 128 上限须如实报 capped；实得 " + tse_tag(ra, "psi_scan"),
  )
  assert_eq(
    tp3_a(ra, 0x110),
    "48000/2",
    msg="不错配；实得 " +
      tvx_facts(ra, [0x110, 0x210, 0x310, 0x810, 0x900]),
  )
  assert_eq(
    tp3_a(ra, 0x810),
    "absent",
    msg="4 的 PMT 不在这批里：不得错配",
  )
  assert_eq(tp3_a(ra, 0x900), "absent")
  // B. 同（节目号, PID）重发 200 次（cc 按 PID 递增模 16，免得被当重复包）→ 不耗尽暂存；之后发全新有效映射 PMT(5,0x500,[0x820])；
  //    s1 列 2、4、5 → 810 与 820 都采到、无 capped
  let pb = tp3_v0()
  pb.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2))
  for i in 0..<200 {
    pb.push(e4_pmt(4, 0x400, 0, 0x810, cc=i % 16))
  }
  pb.push(e4_pmt(5, 0x500, 0, 0x820, cc=0))
  pb.push(
    e4_pat(
      ver=1,
      sec=1,
      last=1,
      entries=[(2, 0x200), (4, 0x400), (5, 0x500)],
      cc=3,
    ),
  )
  tvx_pes(pb, 0x810)
  tvx_pes(pb, 0x820)
  let rb = @moodiainfo.probe(tse_reader(tse_cat(pb)))
  println(
    "ET E4-5 flood-resend pkts=" +
    pb.length().to_string() +
    " " +
    tvx_facts(rb, [0x110, 0x210, 0x310, 0x810, 0x820]),
  )
  assert_eq(
    tp3_a(rb, 0x810),
    "48000/2",
    msg="重发不耗尽暂存；实得 " +
      tvx_facts(rb, [0x110, 0x210, 0x310, 0x810, 0x820]),
  )
  assert_eq(
    tp3_a(rb, 0x820),
    "48000/2",
    msg="重发之后的全新映射未被挤掉",
  )
  assert_eq(tp3_a(rb, 0x110), "48000/2")
  assert_eq(
    tse_tag(rb, "psi_scan"),
    "",
    msg="未列无关 PID 的暂存不影响齐后结果；实得 " +
      tse_tag(rb, "psi_scan"),
  )
}

///|
async test "e4-6）暂存 PMT 只属本轮换表：v1 s0 列 1→0x400 + 节间 PMT(1,0x400,[0x810]) → v2 改回 1→0x100 → v3 改回 1→0x400 不重发 + PES 0x810 → 810 不出轨、truncated；对照：去掉节间 PMT 也 810 不出轨；重发新 820 必须在" {
  let pk = tvx_stale_pending_prefix()
  tvx_pes(pk, 0x810)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-6 stale " + tvx_facts(r, tvx_pids))
  assert_eq(
    tp3_a(r, 0x810),
    "absent",
    msg="v1 残表暂存不得被 v3 捡到；实得 " + tvx_facts(r, tvx_pids),
  )
  assert_eq(tse_tag(r, "psi_scan"), "truncated")
  let pk2 = tp3_v0()
  pk2.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x400)], cc=2))
  pk2.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x100)], cc=3))
  pk2.push(e4_pat(ver=3, sec=0, last=0, entries=[(1, 0x400)], cc=4))
  tvx_pes(pk2, 0x810)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-6 no-between " + tvx_facts(r2, tvx_pids))
  assert_eq(tp3_a(r2, 0x810), "absent", msg="没有节间 PMT 更不能出轨")
  let pk3 = tvx_stale_pending_prefix()
  pk3.push(e4_pmt(1, 0x400, 1, 0x820, cc=1))
  tvx_pes(pk3, 0x820)
  let r3 = @moodiainfo.probe(tse_reader(te2_file(pk3)))
  println("ET E4-6 resend-820 " + tvx_facts(r3, [0x110, 0x810, 0x820]))
  assert_eq(tp3_a(r3, 0x820), "48000/2", msg="重发新 820 必须在")
  assert_eq(tp3_a(r3, 0x810), "absent")
}

///|
async test "e4-7）节目末节才列：节间已到的有效当前 PMT 齐后按（节目号, PMT PID）双匹配接回 → 810 可采；对照：相同映射只在齐后发也应识别；错 PID 的节间 PMT 不接回" {
  let mk = fn(pmt_pid : Int32) -> Array[Bytes] {
    let pk = tp3_v0()
    pk.push(
      e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2),
    )
    pk.push(e4_pmt(4, pmt_pid, 0, 0x810))
    pk.push(
      e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200), (4, 0x400)], cc=3),
    )
    tvx_pes(pk, 0x810)
    pk
  }
  let r = @moodiainfo.probe(tse_reader(te2_file(mk(0x400))))
  println("ET E4-7 late-listed " + tvx_facts(r, tvx_pids))
  assert_eq(tp3_a(r, 0x810), "48000/2", msg="实得 " + tvx_facts(r, tvx_pids))
  assert_eq(tse_tag(r, "psi_scan"), "")
  let rw = @moodiainfo.probe(tse_reader(te2_file(mk(0x401))))
  println("ET E4-7 wrong-pid " + tvx_facts(rw, tvx_pids))
  assert_eq(tp3_a(rw, 0x810), "absent", msg="错 PID 不接回")
  assert_eq(tse_tag(rw, "psi_scan"), "truncated")
  let pk3 = tp3_v0()
  pk3.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2))
  pk3.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200), (4, 0x400)], cc=3))
  pk3.push(e4_pmt(4, 0x400, 0, 0x810, cc=0))
  tvx_pes(pk3, 0x810)
  let r3 = @moodiainfo.probe(tse_reader(te2_file(pk3)))
  println("ET E4-7 after-done " + tvx_facts(r3, tvx_pids))
  assert_eq(
    tp3_a(r3, 0x810),
    "48000/2",
    msg="齐后才发的相同映射应能识别",
  )
}

///|
async test "e4-8）同流节间更新（te3-3 口径不变）：s0 → 节间 PMT3 v1 列 0x310 + 0x710 → 0x710 PES 在节间就采 → s1 → 310 留空、710 48000/2；同流携带节目节间同版本不同 ES 的 PMT 按既有「同版本重发忽略」不应用" {
  let pk = tp3_v0()
  pk.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2))
  pk.push(
    tse_psi(
      0x0300,
      1,
      tar_pmt(program=3, version=1, pcr_pid=0x100, streams=[
        (0x0F, 0x310, b""),
        (0x0F, 0x710, b""),
      ]),
    ),
  )
  tvx_pes(pk, 0x710)
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3))
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E4-8 same-stream-between " + tvx_facts(r, [0x110, 0x210, 0x310, 0x710]),
  )
  assert_eq(
    tp3_a(r, 0x710),
    "48000/2",
    msg="实得 " + tvx_facts(r, [0x110, 0x210, 0x310, 0x710]),
  )
  assert_eq(tp3_a(r, 0x310), "none/none")
  assert_eq(tp3_a(r, 0x110), "48000/2")
  let pk2 = tp3_v0()
  pk2.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2))
  pk2.push(e4_pmt(1, 0x100, 0, 0x910, cc=1))
  tvx_pes(pk2, 0x910)
  pk2.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3))
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println(
    "ET E4-8 same-version-diff-es " +
    tvx_facts(r2, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r2, 0x110),
    "48000/2",
    msg="同流携带节目：同版本不同 ES 按既有口径忽略；实得 " +
      tvx_facts(r2, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(tp3_a(r2, 0x910), "absent")
}

///|
async test "e4-9）跨流同版本号不同 ES 的节间 PMT 要暂存并接回（跨流不比对旧表版本）；CRC 坏 / 非当前的节间 PMT 不暂存（bad_crc 诊断保留）；乱序（s1 先、s0 后）也接回" {
  let pk = tp3_v0()
  pk.push(
    e4_pat(
      ver=1,
      sec=0,
      last=1,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  )
  pk.push(e4_pmt(1, 0x100, 0, 0x910, cc=1))
  pk.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200)], cc=3, tsid=0x5678))
  tvx_pes(pk, 0x910)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E4-9 cross-same-ver " + tvx_facts(r, [0x110, 0x210, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r, 0x910),
    "48000/2",
    msg="跨流同版本号不同 ES：按新表接回；实得 " +
      tvx_facts(r, [0x110, 0x210, 0x310, 0x910]),
  )
  let base = tp3_v0()
  base.push(
    e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=2),
  )
  base.push(
    tse_psi(
      0x0400,
      0,
      e4_bad_crc(
        tar_pmt(program=4, version=0, pcr_pid=0x100, streams=[
          (0x0F, 0x810, b""),
        ]),
      ),
    ),
  )
  base.push(
    tse_psi(
      0x0400,
      1,
      e4_not_current(
        tar_pmt(program=4, version=0, pcr_pid=0x100, streams=[
          (0x0F, 0x810, b""),
        ]),
      ),
    ),
  )
  base.push(
    e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200), (4, 0x400)], cc=3),
  )
  tvx_pes(base, 0x810)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(base)))
  println("ET E4-9 bad-crc-not-current " + tvx_facts(r2, tvx_pids))
  assert_eq(tp3_a(r2, 0x810), "absent", msg="坏 CRC / 非当前不暂存")
  assert_true(
    tse_tag(r2, "psi_scan").contains("bad_crc 1"),
    msg="坏 CRC 诊断保留（非当前那条 CRC 合法、只不计入）；实得 " +
      tse_tag(r2, "psi_scan"),
  )
  assert_true(
    tse_tag(r2, "psi_scan").contains("truncated"),
    msg="缺有效 PMT 仍可 truncated；实得 " + tse_tag(r2, "psi_scan"),
  )
  let pk3 = tp3_v0()
  pk3.push(e4_pat(ver=1, sec=1, last=1, entries=[(2, 0x200), (4, 0x400)], cc=2))
  pk3.push(e4_pmt(4, 0x400, 0, 0x810))
  pk3.push(e4_pat(ver=1, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=3))
  tvx_pes(pk3, 0x810)
  let r3 = @moodiainfo.probe(tse_reader(te2_file(pk3)))
  println("ET E4-9 out-of-order " + tvx_facts(r3, tvx_pids))
  assert_eq(
    tp3_a(r3, 0x810),
    "48000/2",
    msg="乱序到齐也接回；实得 " + tvx_facts(r3, tvx_pids),
  )
}

///|
async test "e4-10）续列保护：首表未齐被同流新版打断——齐后重发 PMT(1,0x100) 但不发新 PES → 110 none/none（不沿用旧 48000/2）；发新 PES → 48000/2；换音参（44100/1）→ 按新证据" {
  let pk = tvx_first_interrupted()
  pk.push(e4_pmt(1, 0x100, 0, 0x110, cc=1))
  let r0 = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-10 pmt-only " + tvx_facts(r0, tvx_pids))
  assert_eq(
    tp3_a(r0, 0x110),
    "none/none",
    msg="新 PMT 到了没发新 PES：不得沿用旧参数；实得 " +
      tvx_facts(r0, tvx_pids),
  )
  assert_eq(r0.tracks.length(), 2)
  tvx_pes(pk, 0x110, cc=1)
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-10 pmt+pes " + tvx_facts(r1, tvx_pids))
  assert_eq(
    tp3_a(r1, 0x110),
    "48000/2",
    msg="新 PES 到了按新证据采；实得 " + tvx_facts(r1, tvx_pids),
  )
  let pk2 = tvx_first_interrupted()
  pk2.push(e4_pmt(1, 0x100, 1, 0x110, cc=1))
  te2_push_pes(pk2, 0x110, e4_aac_441_mono(), cc0=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-10 new-params " + tvx_facts(r2, tvx_pids))
  assert_eq(
    tp3_a(r2, 0x110),
    "44100/1",
    msg="换音参：报新参数不报旧；实得 " + tvx_facts(r2, tvx_pids),
  )
}

///|
async test "e4-11）续列保护的边界：首表未齐里不在新表的节目 2 → 0x210 真撤回、之后重列也不采；跨流打断（tsid 0x5678）不保护：重发同 PID PMT + PES 仍 none/none；保护期内再被同流 v2 打断且 1 号换了 PMT PID → 旧 0x110 真撤回" {
  // 首表 s0 确实列了节目 1、2（PMT(1)、PMT(2)、两路 PES 都到）→ 同流 v1 完整只列 1、3（节目 2 真撤回）→ v2 重列 2 + PMT + PES → 仍不采
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100), (2, 0x200)], cc=0),
    e4_pmt(1, 0x100, 0, 0x110),
    e4_pmt(2, 0x200, 0, 0x210),
  ]
  tvx_pes(pk, 0x110)
  tvx_pes(pk, 0x210)
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk.push(e4_pmt(3, 0x300, 0, 0x310))
  tvx_pes(pk, 0x310)
  pk.push(
    e4_pat(
      ver=2,
      sec=0,
      last=0,
      entries=[(1, 0x100), (2, 0x200), (3, 0x300)],
      cc=2,
    ),
  )
  pk.push(e4_pmt(2, 0x200, 1, 0x210, cc=1))
  tvx_pes(pk, 0x210, cc=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-11 withdrawn " + tvx_facts(r, tvx_pids))
  assert_eq(
    tp3_a(r, 0x210),
    "none/none",
    msg="真撤回（节目号消失后重列）仍禁采；实得 " +
      tvx_facts(r, tvx_pids),
  )
  let pk2 : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100)], cc=0),
    e4_pmt(1, 0x100, 0, 0x110),
  ]
  tvx_pes(pk2, 0x110)
  pk2.push(
    e4_pat(
      ver=1,
      sec=0,
      last=0,
      entries=[(1, 0x100), (3, 0x300)],
      cc=1,
      tsid=0x5678,
    ),
  )
  pk2.push(e4_pmt(1, 0x100, 0, 0x110, cc=1))
  tvx_pes(pk2, 0x110, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-11 cross " + tvx_facts(r2, tvx_pids))
  assert_eq(tse_tag(r2, "transport_stream_id"), "22136")
  assert_eq(
    tp3_a(r2, 0x110),
    "none/none",
    msg="跨流打断不保护：重发同 PID 仍留空；实得 " +
      tvx_facts(r2, tvx_pids),
  )
  let pk3 = tvx_first_interrupted()
  pk3.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=2))
  pk3.push(
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x0F, 0x110, b"")]),
    ),
  )
  tvx_pes(pk3, 0x110, cc=1)
  let r3 = @moodiainfo.probe(tse_reader(te2_file(pk3)))
  println("ET E4-11 interrupted-pid-change " + tvx_facts(r3, tvx_pids))
  assert_eq(
    tp3_a(r3, 0x110),
    "none/none",
    msg="换了 PMT PID = 旧流真撤回；实得 " + tvx_facts(r3, tvx_pids),
  )
}

///|
/// 首表未齐 + 节目 1 的 PMT 列 0x110 与从未送 PES 的 0x510（+ 可选另一节目 3 也列 0x510）→ 同流 v1 完整仍 1→0x100、等新 PMT
fn e4_keep_two(share~ : Bool) -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=0),
    tse_psi(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
        (0x0F, 0x110, b""),
        (0x0F, 0x510, b""),
      ]),
    ),
  ]
  if share {
    pk.push(
      tse_psi(
        0x0300,
        0,
        tar_pmt(program=3, version=0, pcr_pid=0x100, streams=[
          (0x0F, 0x510, b""),
        ]),
      ),
    )
  }
  tvx_pes(pk, 0x110)
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk
}

///|
async test "e4-12）真撤回含从未建槽的 PID：保护中新 PMT 只列 0x110（明确撤掉从未送 PES 的 0x510）→ 0x510 按真撤回记禁采；下版 PMT 重列 0x510 + 全新 0x610 + 两路 PES → 0x510 留空、0x610 可采；另一节目 3 仍列同 0x510 的不得误禁（其 PES 照采）" {
  let pk = e4_keep_two(share=false)
  pk.push(e4_pmt(1, 0x100, 1, 0x110, cc=1))
  pk.push(
    tse_psi(
      0x0100,
      2,
      tar_pmt(program=1, version=2, pcr_pid=0x100, streams=[
        (0x0F, 0x510, b""),
        (0x0F, 0x610, b""),
      ]),
    ),
  )
  tvx_pes(pk, 0x510, cc=0)
  tvx_pes(pk, 0x610, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET E4-12 never-slotted " + tvx_facts(r, [0x110, 0x310, 0x510, 0x610]),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "none/none",
    msg="从未建槽但被新 PMT 明确撤掉的 PID 须留空；实得 " +
      tvx_facts(r, [0x110, 0x310, 0x510, 0x610]),
  )
  assert_eq(tp3_a(r, 0x610), "48000/2", msg="同 PMT 的全新 PID 可采")
  // 另一节目仍列同 PID：节目 3 在新表也要有自己的新 PMT（不能凭旧残表判仍在）——顺序：先节目 1 的新 PMT 撤掉 0x510（此刻 0x510 只靠
  // 节目 3 的续列保护不被误禁），再节目 3 的新 PMT 列 0x510 + PES → 照采
  let pk2 = e4_keep_two(share=true)
  pk2.push(e4_pmt(1, 0x100, 1, 0x110, cc=1))
  pk2.push(e4_pmt(3, 0x300, 1, 0x510, cc=1))
  tvx_pes(pk2, 0x510, cc=0)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-12 shared-pid " + tvx_facts(r2, [0x110, 0x310, 0x510]))
  // 对照顺序：节目 3 先重发（节目 1 的新 PMT 还没到）→ 0x510 应照采
  let pk2b = e4_keep_two(share=true)
  pk2b.push(e4_pmt(3, 0x300, 1, 0x510, cc=1))
  tvx_pes(pk2b, 0x510, cc=0)
  let r2b = @moodiainfo.probe(tse_reader(te2_file(pk2b)))
  println("ET E4-12 shared-pid-first " + tvx_facts(r2b, [0x110, 0x310, 0x510]))
  assert_eq(
    tp3_a(r2b, 0x510),
    "48000/2",
    msg="节目 3 先重发：0x510 照采；实得 " +
      tvx_facts(r2b, [0x110, 0x310, 0x510]),
  )
  assert_eq(
    tp3_a(r2, 0x510),
    "48000/2",
    msg="另一节目仍列同 PID：不得误禁；实得 " +
      tvx_facts(r2, [0x110, 0x310, 0x510]),
  )
}

///|
async test "e4-13）新 PMT 前再遇换表直接清保护的同类路径：保护期内（1 号未重发 PMT，0x110 / 0x510 受保护）同流 v2 把 1 号换到 0x400 → 到齐时两 PID 按真撤回记（含从未建槽的 0x510）；之后 PMT(1,0x400) 重列 0x510 + 全新 0x710 + PES → 0x510 留空、0x710 可采；若 v2 仍 1→0x100 续列则保护延续、重发 PMT + PES 后 0x510 可采" {
  let pk = e4_keep_two(share=false)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=2))
  pk.push(
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
        (0x0F, 0x510, b""),
        (0x0F, 0x710, b""),
      ]),
    ),
  )
  tvx_pes(pk, 0x510, cc=0)
  tvx_pes(pk, 0x710, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-13 pid-change " + tvx_facts(r, [0x110, 0x310, 0x510, 0x710]))
  assert_eq(
    tp3_a(r, 0x510),
    "none/none",
    msg="换表时被清掉的保护须转为真撤回；实得 " +
      tvx_facts(r, [0x110, 0x310, 0x510, 0x710]),
  )
  assert_eq(tp3_a(r, 0x710), "48000/2")
  let pk2 = e4_keep_two(share=false)
  pk2.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=2))
  pk2.push(e4_pmt(1, 0x100, 1, 0x510, cc=1))
  tvx_pes(pk2, 0x510, cc=0)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-13 continued " + tvx_facts(r2, [0x110, 0x310, 0x510]))
  assert_eq(
    tp3_a(r2, 0x510),
    "48000/2",
    msg="续列的保护延续、重发后可采；实得 " +
      tvx_facts(r2, [0x110, 0x310, 0x510]),
  )
}

///|
async test "e4-14）守旧口径：同版本换流单节 → bad_sections 1、同 last 只改 tsid → bad_sections 2、旧三轨不动、tsid 4660；PMT 先于 PAT（PAT 前两条不同版本同号同 PID）接回最近到的（白盒两条旧断言由 ts_wbtest 守，这里黑盒看轨）" {
  let pk = tp3_v0()
  pk.push(
    e4_pat(
      ver=0,
      sec=0,
      last=0,
      entries=[(1, 0x100), (3, 0x300)],
      cc=2,
      tsid=0x5678,
    ),
  )
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET E4-14 same-ver " + tvx_facts(r, tvx_pids))
  assert_true(
    tvx_facts(r, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=bad_sections 1 tsid=4660",
    ),
    msg="实得 " + tvx_facts(r, tvx_pids),
  )
  let pk2 = tp3_v0()
  pk2.push(
    e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100)], cc=2, tsid=0x5678),
  )
  pk2.push(
    e4_pat(
      ver=0,
      sec=1,
      last=1,
      entries=[(2, 0x200), (3, 0x300)],
      cc=3,
      tsid=0x5678,
    ),
  )
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET E4-14 same-last " + tvx_facts(r2, tvx_pids))
  assert_true(
    tvx_facts(r2, tvx_pids).has_prefix(
      "tracks 3 110=48000/2 210=48000/2 310=48000/2 810=absent scan=bad_sections 2 tsid=4660",
    ),
    msg="实得 " + tvx_facts(r2, tvx_pids),
  )
  let pk3 : Array[Bytes] = [
    tse_psi(0x0100, 0, tst_hex("02B0120001FF0000E101F0001BE101F000E1F73F9F")),
    tse_psi(0x0100, 1, tst_hex("02B0120001C10000E102F0000FE102F00002692043")),
    tse_psi(0x0000, 0, tst_hex("00B0111234C100000001E1000002E200C354EBF0")),
  ]
  tvx_pes(pk3, 0x102, cc=0)
  let r3 = @moodiainfo.probe(tse_reader(te2_file(pk3)))
  println("ET E4-14 pmt-first " + tvx_facts(r3, [0x101, 0x102]))
  assert_eq(
    tp3_a(r3, 0x102),
    "48000/2",
    msg="PMT 先于 PAT：接回最近到的；实得 " +
      tvx_facts(r3, [0x101, 0x102]),
  )
  assert_eq(tp3_a(r3, 0x101), "absent")
}
