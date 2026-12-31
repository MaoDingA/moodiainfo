///|
// 多节 PAT 换版丢轨 — 黑盒（公开 probe）。
// 判据：v0 PAT（tsid 0x1234）两节：s0 节目 1→0x0100、s1 节目 2→0x0200 / 3→0x0300；三份 v0 PMT 各列一条 AAC（0x110 / 0x210 / 0x310），都已采 48000/2。
// v1 两节内容固定：s0 只列 3、s1 只列 1，PMT PID 不变，节目 2 真撤回；A 先 s0 后 s1、B 先 s1 后 s0，节号归属不变、CRC 有效。
// CC 纪律：每 PID 按发送次序接续——v0 PAT 0/1，v1 两序都是先 2 后 3（重复 / 坏 CRC / 非当前 / 换 tsid / 后续版各自顺延）；v0 PMT 各 0，重发各 1；
// 三路 AAC 首次各 0，再次各 1（全新 PID 首次 0）；A/B 的重发段顺序与内容逐包一致。
// 两节齐后不重发 PMT，两序都应按 PID 保留 1、3 两轨及 48000/2，不得标 PSI 未齐；之后重发原版本 PMT1、PMT3 与两路有效 PES，仍应两轨参数全在。
// 真撤回的 0x210 之后重列不得重采（含从未建槽的流——真被重列、给了 PES、同 PMT 的新 PID 阳性），全新 PID 仍可采。
// 另核：缺节（新表不齐 → 不误记永久撤回、旧完整表照旧）、两节之间的 PMT 换版 / PES、重复节 / 坏 CRC（诊断保留）/ current_next=0、换 tsid（含残表被同新 tsid 的
// 下一版打断）、同号换 PMT PID、另一节目仍列相同 PID、后续版打断、188 / 192、跨读窗（按真实读请求：零基 65 / 66 跨界，第二次大读 376、第三次 12408）、
// 读量、短读 / Io。未动：16 槽 / 4096 / 65536 / 128-129 capped / AVC 窗界。
// 复用 换轨用例（epoch2）（te2_aac_pes / te2_aac_streams / te2_push_pes / te2_file / te2_a）、ts_es_test（tse_psi / tse_split / tse_cat / tse_reader /
// tst_hex）、ts_ac3reg_test（tar_pmt）、ts_epoch_test（te_section）、ts_test（tst_null_packet / tst_m2ts）、
// ts_slot_epoch_test（tse_tag / TseShortReader / TseIoReader / tse_pad64）。

///|
/// 一节 PAT（table_id 0、section_syntax 1、tsid、version、current_next、section_number、last、节目→PMT PID 条目、CRC32）；bad_crc 翻 CRC 末字节
fn tp3_pat_sec(
  version~ : Int32,
  sec~ : Int32,
  last~ : Int32,
  entries~ : Array[(Int32, Int32)],
  tsid~ : Int32 = 0x1234,
  current~ : Bool = true,
  bad_crc~ : Bool = false,
) -> Bytes {
  let n = entries.length()
  // section_length = 5（tsid 2 + 版本字节 + 节号 + last）+ 4n + CRC 4
  let mut b = tst_hex("00") +
    Bytes::from_array([
      (0xB0 | (((9 + 4 * n) >> 8) & 0x0F)).to_byte(),
      ((9 + 4 * n) & 0xFF).to_byte(),
      ((tsid >> 8) & 0xFF).to_byte(),
      (tsid & 0xFF).to_byte(),
      (0xC0 | ((version & 0x1F) << 1) | (if current { 1 } else { 0 })).to_byte(),
      (sec & 0xFF).to_byte(),
      (last & 0xFF).to_byte(),
    ])
  for e in entries {
    b = b +
      Bytes::from_array([
        ((e.0 >> 8) & 0xFF).to_byte(),
        (e.0 & 0xFF).to_byte(),
        (0xE0 | ((e.1 >> 8) & 0x1F)).to_byte(),
        (e.1 & 0xFF).to_byte(),
      ])
  }
  let s = te_section(b)
  if bad_crc {
    s[0:s.length() - 1].to_owned() +
    Bytes::from_array([(s[s.length() - 1].to_int() ^ 1).to_byte()])
  } else {
    s
  }
}

///|
/// PAT 节包（PAT PID，按发送次序的 cc）
fn tp3_pat_pkt(cc~ : Int32, sec : Bytes) -> Bytes {
  tse_psi(0x0000, cc, sec)
}

///|
/// 节目 PMT 包（列一条 AAC `pid`；cc 按该 PMT PID 的发送次序）
fn tp3_pmt(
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
/// v0 基线（9 包）：空包 + PAT v0 s0（cc 0）/ s1（cc 1）+ PMT v0 ×3（各 cc 0）+ 三路 AAC PES（各 cc 0，都已采）
fn tp3_v0() -> Array[Bytes] {
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tp3_pat_pkt(
      cc=0,
      tp3_pat_sec(version=0, sec=0, last=1, entries=[(1, 0x100)]),
    ),
    tp3_pat_pkt(
      cc=1,
      tp3_pat_sec(version=0, sec=1, last=1, entries=[(2, 0x200), (3, 0x300)]),
    ),
    tp3_pmt(1, 0x100, 0, 0x110),
    tp3_pmt(2, 0x200, 0, 0x210),
    tp3_pmt(3, 0x300, 0, 0x310),
  ]
  te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=0)
  te2_push_pes(pkts, 0x210, te2_aac_pes(), cc0=0)
  te2_push_pes(pkts, 0x310, te2_aac_pes(), cc0=0)
  pkts
}

///|
/// v1 两节（s0 只列 3、s1 只列 1）：order_a = 先 s0 后 s1；先发的 cc、后发的 cc+1（两序都是 2 → 3）；返回 (先发包, 后发包)
fn tp3_v1(
  order_a~ : Bool,
  cc~ : Int32 = 2,
  tsid~ : Int32 = 0x1234,
  bad_s1~ : Bool = false,
  nc_s0~ : Bool = false,
) -> (Array[Bytes], Array[Bytes]) {
  let s0 = tp3_pat_pkt(
    cc~,
    tp3_pat_sec(
      version=1,
      sec=0,
      last=1,
      entries=[(3, 0x300)],
      tsid~,
      current=!nc_s0,
    ),
  )
  let s1 = tp3_pat_pkt(
    cc=cc + 1,
    tp3_pat_sec(
      version=1,
      sec=1,
      last=1,
      entries=[(1, 0x100)],
      tsid~,
      bad_crc=bad_s1,
    ),
  )
  if order_a {
    ([s0], [s1])
  } else {
    ([s1], [s0])
  }
}

///|
fn tp3_a(r : @moodiainfo.Report, pid : Int32) -> String {
  te2_a(r, pid)
}

///|
/// 三路字串：0x110 / 0x210 / 0x310 的 "采样率/声道"（无轨 absent）+ 轨数 + psi_scan
fn tp3_facts(r : @moodiainfo.Report) -> String {
  "tracks " +
  r.tracks.length().to_string() +
  " 110=" +
  tp3_a(r, 0x110) +
  " 210=" +
  tp3_a(r, 0x210) +
  " 310=" +
  tp3_a(r, 0x310) +
  " scan=" +
  (if tse_tag(r, "psi_scan") == "" { "-" } else { tse_tag(r, "psi_scan") })
}

///|
/// 重发段（与 v1 两节同序：A = s0 后 s1 → 先 PMT3 后 PMT1）：原版本 PMT1、PMT3（各 cc 1）+ 两路有效 PES（各 cc 1 = 该 PID 第二次）
fn tp3_resend(order_a~ : Bool) -> Array[Bytes] {
  let pkts : Array[Bytes] = []
  if order_a {
    pkts.push(tp3_pmt(3, 0x300, 0, 0x310, cc=1))
    pkts.push(tp3_pmt(1, 0x100, 0, 0x110, cc=1))
    te2_push_pes(pkts, 0x310, te2_aac_pes(), cc0=1)
    te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=1)
  } else {
    pkts.push(tp3_pmt(1, 0x100, 0, 0x110, cc=1))
    pkts.push(tp3_pmt(3, 0x300, 0, 0x310, cc=1))
    te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=1)
    te2_push_pes(pkts, 0x310, te2_aac_pes(), cc0=1)
  }
  pkts
}

///|
async test "te3-1）换版两节齐、不重发 PMT：A（s0→s1）/ B（s1→s0）× 188 / 192 → 按 PID 保留 1、3 两轨 48000/2，0x210 不出轨，PSI 不标未齐；重发原版本 PMT1、PMT3 + 两路 PES 后参数仍全在" {
  let base = tp3_v0()
  let a = tp3_v1(order_a=true)
  let b = tp3_v1(order_a=false)
  let a188 = @moodiainfo.probe(
    tse_reader(te2_file(base + a.0 + a.1, m2ts=false)),
  )
  let a192 = @moodiainfo.probe(
    tse_reader(te2_file(base + a.0 + a.1, m2ts=true)),
  )
  let b188 = @moodiainfo.probe(
    tse_reader(te2_file(base + b.0 + b.1, m2ts=false)),
  )
  let b192 = @moodiainfo.probe(
    tse_reader(te2_file(base + b.0 + b.1, m2ts=true)),
  )
  println("ET TE3-1 A188 " + tp3_facts(a188))
  println("ET TE3-1 A192 " + tp3_facts(a192))
  println("ET TE3-1 B188 " + tp3_facts(b188))
  println("ET TE3-1 B192 " + tp3_facts(b192))
  assert_eq(
    tp3_facts(a188),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
    msg="A：先漏后到的节目 1 不得丢、不得空",
  )
  assert_eq(
    tp3_facts(a192),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
  )
  assert_eq(
    tp3_facts(b188),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
  )
  assert_eq(
    tp3_facts(b192),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
  )
  for r in [a188, a192, b188, b192] {
    let st = tse_tag(r, "ts_packet_stats")
    assert_true(st.contains("cc_jump 0"), msg=st)
    assert_true(st.contains("duplicate 0"), msg=st)
  }
  let ra_r = @moodiainfo.probe(
    tse_reader(te2_file(base + a.0 + a.1 + tp3_resend(order_a=true))),
  )
  let rb_r = @moodiainfo.probe(
    tse_reader(te2_file(base + b.0 + b.1 + tp3_resend(order_a=false))),
  )
  println("ET TE3-1 A-resend " + tp3_facts(ra_r))
  println("ET TE3-1 B-resend " + tp3_facts(rb_r))
  assert_eq(
    tp3_facts(ra_r),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
  )
  assert_eq(
    tp3_facts(rb_r),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
  )
}

///|
async test "te3-2）真撤回不重采、全新 PID 可采：v1 两节齐后 v2（单节，PAT cc 4）重列节目 2（PMT 0x200 cc 1、v1，列 0x210 + 全新 0x410）并给 PES → 0x210 出轨但 none/none，0x410 采到 48000/2，1 / 3 仍在；从未建过槽的流（0x510 只列不采）撤回后重列 + PMT 换版 + PES 也不采，同 PMT 的全新 0x610 阳性" {
  let base = tp3_v0()
  let a = tp3_v1(order_a=true)
  let pkts = base + a.0 + a.1
  pkts.push(
    tp3_pat_pkt(
      cc=4,
      tp3_pat_sec(version=2, sec=0, last=0, entries=[
        (1, 0x100),
        (2, 0x200),
        (3, 0x300),
      ]),
    ),
  )
  pkts.push(
    tse_psi(
      0x0200,
      1,
      tar_pmt(program=2, version=1, pcr_pid=0x100, streams=[
        (0x0F, 0x210, b""),
        (0x0F, 0x410, b""),
      ]),
    ),
  )
  te2_push_pes(pkts, 0x210, te2_aac_pes(), cc0=1)
  te2_push_pes(pkts, 0x410, te2_aac_pes(), cc0=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pkts)))
  println("ET TE3-2 " + tp3_facts(r) + " 410=" + tp3_a(r, 0x410))
  assert_eq(
    tp3_a(r, 0x210),
    "none/none",
    msg="真撤回的 0x210 重列不重采",
  )
  assert_eq(tp3_a(r, 0x410), "48000/2", msg="全新 PID 仍可采")
  assert_eq(
    tp3_facts(r),
    "tracks 4 110=48000/2 210=none/none 310=48000/2 scan=-",
  )
  // 从未建过槽的流：v1 单节（cc 2）加节目 4（PMT 0x400 cc 0 列 0x510、不给 PES）→ v2（cc 3）撤节目 4 → v3（cc 4）重列节目 4 + PMT 换版（cc 1，列 0x510 + 全新 0x610）+ 两路 PES → 0x510 仍不采、0x610 阳性
  let base2 = base.copy()
  base2.push(
    tp3_pat_pkt(
      cc=2,
      tp3_pat_sec(version=1, sec=0, last=0, entries=[
        (1, 0x100),
        (3, 0x300),
        (4, 0x400),
      ]),
    ),
  )
  base2.push(tp3_pmt(4, 0x400, 0, 0x510))
  base2.push(
    tp3_pat_pkt(
      cc=3,
      tp3_pat_sec(version=2, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)]),
    ),
  )
  base2.push(
    tp3_pat_pkt(
      cc=4,
      tp3_pat_sec(version=3, sec=0, last=0, entries=[
        (1, 0x100),
        (3, 0x300),
        (4, 0x400),
      ]),
    ),
  )
  base2.push(
    tse_psi(
      0x0400,
      1,
      tar_pmt(program=4, version=1, pcr_pid=0x100, streams=[
        (0x0F, 0x510, b""),
        (0x0F, 0x610, b""),
      ]),
    ),
  )
  te2_push_pes(base2, 0x510, te2_aac_pes(), cc0=0)
  te2_push_pes(base2, 0x610, te2_aac_pes(), cc0=0)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(base2)))
  println(
    "ET TE3-2 never-slotted " +
    tp3_facts(r2) +
    " 510=" +
    tp3_a(r2, 0x510) +
    " 610=" +
    tp3_a(r2, 0x610),
  )
  assert_eq(
    tp3_a(r2, 0x510),
    "none/none",
    msg="从未建槽的流：真被重列（轨在）且给了 PES，仍不采",
  )
  assert_eq(
    tp3_a(r2, 0x610),
    "48000/2",
    msg="同一 PMT 里的全新 PID 阳性",
  )
  assert_eq(
    r2.tracks.length(),
    4,
    msg="0x110 / 0x310 / 0x510（轨在） / 0x610",
  )
}

///|
async test "te3-3）缺节 / 节间 PMT·PES / 重复节 / 坏 CRC / current_next=0 / 节间 PMT 换版：v1 只到 s0 → 新表不齐，旧完整表照旧三轨 48000/2、不误记永久撤回（注记 truncated 是 PSI 不齐到文件尾的既有诊断）；s0 与 s1 之间来重发 + 两路 PES → 两轨参数在；s0 重发（cc 3）/ s1 坏 CRC（cc 3）后补好（cc 4）/ s0 非当前（cc 2）后补好（cc 3）→ 都齐且两轨参数在、bad_crc 诊断保留；节间 PMT3 换版（v1 列 0x310 + 全新 0x710）→ 切换带走最新流表：0x310 留空（同 PID 跨版本不重采）、0x710 阳性、0x110 在" {
  let base = tp3_v0()
  let a = tp3_v1(order_a=true)
  let miss = @moodiainfo.probe(tse_reader(te2_file(base + a.0)))
  println("ET TE3-3 missing-s1 " + tp3_facts(miss))
  assert_eq(
    tp3_facts(miss),
    "tracks 3 110=48000/2 210=48000/2 310=48000/2 scan=truncated",
    msg="缺节：旧完整表照旧、不标永久撤回",
  )
  let rb = @moodiainfo.probe(
    tse_reader(te2_file(base + a.0 + tp3_resend(order_a=true) + a.1)),
  )
  println("ET TE3-3 between " + tp3_facts(rb))
  assert_eq(tp3_facts(rb), "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-")
  let dup_s0 = tp3_pat_pkt(
    cc=3,
    tp3_pat_sec(version=1, sec=0, last=1, entries=[(3, 0x300)]),
  )
  let s1_cc4 = tp3_pat_pkt(
    cc=4,
    tp3_pat_sec(version=1, sec=1, last=1, entries=[(1, 0x100)]),
  )
  let rd = @moodiainfo.probe(
    tse_reader(te2_file(base + a.0 + [dup_s0] + [s1_cc4])),
  )
  println("ET TE3-3 dup-s0 " + tp3_facts(rd))
  assert_eq(tp3_facts(rd), "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-")
  let bad = tp3_v1(order_a=true, bad_s1=true)
  let rbad = @moodiainfo.probe(
    tse_reader(te2_file(base + bad.0 + bad.1 + [s1_cc4])),
  )
  println("ET TE3-3 bad-crc-then-good " + tp3_facts(rbad))
  assert_eq(
    tp3_facts(rbad),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=bad_crc 1",
    msg="坏 CRC 节的既有诊断 bad_crc 1 保留",
  )
  let nc = tp3_v1(order_a=true, nc_s0=true)
  let rnc = @moodiainfo.probe(
    tse_reader(
      te2_file(
        base +
        nc.0 +
        [
          tp3_pat_pkt(
            cc=3,
            tp3_pat_sec(version=1, sec=0, last=1, entries=[(3, 0x300)]),
          ),
        ] +
        [s1_cc4],
      ),
    ),
  )
  println("ET TE3-3 not-current-then-good " + tp3_facts(rnc))
  assert_eq(
    tp3_facts(rnc),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
  )
  // 节间有效 PMT 换版：s0（cc 2）→ PMT3 v1（0x300 cc 1，列 0x310 + 全新 0x710）→ 0x710 PES → s1（cc 3）
  let mid = base +
    a.0 +
    [
      tse_psi(
        0x0300,
        1,
        tar_pmt(program=3, version=1, pcr_pid=0x100, streams=[
          (0x0F, 0x310, b""),
          (0x0F, 0x710, b""),
        ]),
      ),
    ]
  te2_push_pes(mid, 0x710, te2_aac_pes(), cc0=0)
  let rmid = @moodiainfo.probe(tse_reader(te2_file(mid + a.1)))
  println(
    "ET TE3-3 pmt-version-between " +
    tp3_facts(rmid) +
    " 710=" +
    tp3_a(rmid, 0x710) +
    " stats=" +
    tse_tag(rmid, "ts_packet_stats"),
  )
  // 对照定位：同一两流 PMT 放在两节之后（version 1）/ 节间（version 2）/ 任何 v1 节之前（version 1）
  let pmt2 = fn(v : Int32) -> Bytes {
    tse_psi(
      0x0300,
      1,
      tar_pmt(program=3, version=v, pcr_pid=0x100, streams=[
        (0x0F, 0x310, b""),
        (0x0F, 0x710, b""),
      ]),
    )
  }
  let c1 = base + a.0 + a.1 + [pmt2(1)]
  te2_push_pes(c1, 0x710, te2_aac_pes(), cc0=0)
  let rc1 = @moodiainfo.probe(tse_reader(te2_file(c1)))
  println(
    "ET TE3-3 ctl-after-v1 " +
    tp3_facts(rc1) +
    " 710=" +
    tp3_a(rc1, 0x710) +
    " scan=" +
    tse_tag(rc1, "psi_scan"),
  )
  let c2 = base + a.0 + [pmt2(2)] + a.1
  te2_push_pes(c2, 0x710, te2_aac_pes(), cc0=0)
  let rc2 = @moodiainfo.probe(tse_reader(te2_file(c2)))
  println(
    "ET TE3-3 ctl-between-v2 " +
    tp3_facts(rc2) +
    " 710=" +
    tp3_a(rc2, 0x710) +
    " scan=" +
    tse_tag(rc2, "psi_scan"),
  )
  let c3 = base + [pmt2(1)] + a.0 + a.1
  te2_push_pes(c3, 0x710, te2_aac_pes(), cc0=0)
  let rc3 = @moodiainfo.probe(tse_reader(te2_file(c3)))
  // 对照定位：节间给节目 1（0x100，在 s1 里）换版 PMT（列 0x110 + 0x810）
  let c4 = base +
    a.0 +
    [
      tse_psi(
        0x0100,
        1,
        tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
          (0x0F, 0x110, b""),
          (0x0F, 0x810, b""),
        ]),
      ),
    ]
  te2_push_pes(c4, 0x810, te2_aac_pes(), cc0=0)
  let rc4 = @moodiainfo.probe(tse_reader(te2_file(c4 + a.1)))
  println(
    "ET TE3-3 ctl-between-prog1 " +
    tp3_facts(rc4) +
    " 810=" +
    tp3_a(rc4, 0x810) +
    " scan=" +
    tse_tag(rc4, "psi_scan"),
  )
  // 对照定位：节间重发 PMT3 原版本（cc 1）
  let c5 = base + a.0 + [tp3_pmt(3, 0x300, 0, 0x310, cc=1)] + a.1
  let rc5 = @moodiainfo.probe(tse_reader(te2_file(c5)))
  println(
    "ET TE3-3 ctl-between-pmt3-v0 " +
    tp3_facts(rc5) +
    " scan=" +
    tse_tag(rc5, "psi_scan"),
  )
  println(
    "ET TE3-3 ctl-before-v1 " +
    tp3_facts(rc3) +
    " 710=" +
    tp3_a(rc3, 0x710) +
    " scan=" +
    tse_tag(rc3, "psi_scan"),
  )
  assert_eq(tp3_a(rmid, 0x110), "48000/2")
  assert_eq(
    tp3_a(rmid, 0x310),
    "none/none",
    msg="节间 PMT 换版：旧收集器按既有口径作废",
  )
  assert_eq(
    tp3_a(rmid, 0x710),
    "48000/2",
    msg="节间 PMT 换版的流表不被首节携带的旧流覆盖",
  )
  assert_eq(tse_tag(rmid, "psi_scan"), "", msg="两节齐后 PSI 齐")
  // 对照：同一 PMT 换版放在两节之后
  let after = base +
    a.0 +
    a.1 +
    [
      tse_psi(
        0x0300,
        1,
        tar_pmt(program=3, version=1, pcr_pid=0x100, streams=[
          (0x0F, 0x310, b""),
          (0x0F, 0x710, b""),
        ]),
      ),
    ]
  te2_push_pes(after, 0x710, te2_aac_pes(), cc0=0)
  let rafter = @moodiainfo.probe(tse_reader(te2_file(after)))
  println(
    "ET TE3-3 pmt-version-after " +
    tp3_facts(rafter) +
    " 710=" +
    tp3_a(rafter, 0x710),
  )
  assert_eq(tp3_a(rafter, 0x710), "48000/2")
}

///|
async test "te3-4）换 tsid / 残表被同新 tsid 下一版打断 / 同号换 PMT PID / 另一节目仍列相同 PID / 后续版打断：换 tsid（两节 cc 2/3、PMT 不重发）→ 两节都不继承旧表、不捡旧轨；跨 tsid 的 v1 只到一节、同新 tsid 的 v2 单节打断 → 不因新 tsid 等于暂存 tsid 就复用旧流（重发 PMT + PES 后 1 / 3 留空）；同号换 PMT PID + 新 PMT + PES → 旧 PID 留空（既有口径）；节目 4 仍列 0x310 → 0x310 归节目 4 但留空、0x110 在；v2 单节打断 v1 → 按 v2 全表" {
  let base = tp3_v0()
  let ts = tp3_v1(order_a=true, tsid=0x5678)
  let rts = @moodiainfo.probe(tse_reader(te2_file(base + ts.0 + ts.1)))
  println("ET TE3-4 tsid " + tp3_facts(rts))
  assert_eq(
    tp3_facts(rts),
    "tracks 0 110=absent 210=absent 310=absent scan=truncated",
    msg="换 tsid：两节都不继承旧表；节目无 PMT → PSI 不齐到文件尾的既有注记",
  )
  // 残表（新 tsid 0x5678）只到 s0，随后同 tsid 的 v2 单节（cc 3）打断 → 携带资格对最近完整表（0x1234）判 → 不许
  let half = base +
    tp3_v1(order_a=true, tsid=0x5678).0 +
    [
      tp3_pat_pkt(
        cc=3,
        tp3_pat_sec(
          version=2,
          sec=0,
          last=0,
          entries=[(1, 0x100), (3, 0x300)],
          tsid=0x5678,
        ),
      ),
    ] +
    [tp3_pmt(1, 0x100, 0, 0x110, cc=1), tp3_pmt(3, 0x300, 0, 0x310, cc=1)]
  te2_push_pes(half, 0x110, te2_aac_pes(), cc0=1)
  te2_push_pes(half, 0x310, te2_aac_pes(), cc0=1)
  let rhalf = @moodiainfo.probe(tse_reader(te2_file(half)))
  println("ET TE3-4 tsid-then-interrupted " + tp3_facts(rhalf))
  assert_eq(
    tp3_facts(rhalf),
    "tracks 2 110=none/none 210=absent 310=none/none scan=-",
    msg="不因新 tsid 等于暂存 tsid 就复用旧流",
  )
  let pid : Array[Bytes] = [
    tp3_pat_pkt(
      cc=2,
      tp3_pat_sec(version=1, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)]),
    ),
    tp3_pmt(1, 0x400, 0, 0x110),
    tp3_pmt(3, 0x300, 0, 0x310, cc=1),
  ]
  let pk = base + pid
  te2_push_pes(pk, 0x110, te2_aac_pes(), cc0=1)
  let rpid = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println("ET TE3-4 pmt-pid-change " + tp3_facts(rpid))
  assert_eq(
    tp3_a(rpid, 0x110),
    "none/none",
    msg="同号换 PMT PID：旧 PID 不重采（既有口径，留空）",
  )
  assert_eq(tp3_a(rpid, 0x310), "48000/2")
  let other : Array[Bytes] = [
    tp3_pat_pkt(
      cc=2,
      tp3_pat_sec(version=1, sec=0, last=1, entries=[(4, 0x400)]),
    ),
    tp3_pat_pkt(
      cc=3,
      tp3_pat_sec(version=1, sec=1, last=1, entries=[(1, 0x100)]),
    ),
    tse_psi(
      0x0400,
      0,
      tar_pmt(program=4, version=0, pcr_pid=0x100, streams=[(0x0F, 0x310, b"")]),
    ),
    tp3_pmt(1, 0x100, 0, 0x110, cc=1),
  ]
  let pk2 = base + other
  te2_push_pes(pk2, 0x310, te2_aac_pes(), cc0=1)
  let rother = @moodiainfo.probe(tse_reader(te2_file(pk2)))
  println("ET TE3-4 other-program-same-pid " + tp3_facts(rother))
  assert_eq(tp3_a(rother, 0x110), "48000/2")
  assert_eq(
    tp3_a(rother, 0x310),
    "none/none",
    msg="0x310 转到节目 4：轨在、旧收集器按既有口径作废不重采",
  )
  let intr = base +
    tp3_v1(order_a=true).0 +
    [
      tp3_pat_pkt(
        cc=3,
        tp3_pat_sec(version=2, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)]),
      ),
    ]
  let rintr = @moodiainfo.probe(tse_reader(te2_file(intr)))
  println("ET TE3-4 interrupted " + tp3_facts(rintr))
  assert_eq(
    tp3_facts(rintr),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
    msg="后续版打断：按 v2 全表，不拼接 v1 残表",
  )
}

///|
/// 补空包到恰 n 包再拼（读窗 = 64 包；n = 192 → 三个窗）
fn tp3_file_n(pkts : Array[Bytes], n~ : Int32) -> Bytes raise {
  let all = pkts.copy()
  while all.length() < n {
    all.push(tst_null_packet())
  }
  assert_eq(all.length(), n)
  tse_cat(all)
}

///|
/// 读请求字串："at:len:got …"
fn tp3_reqs(rd : TseReader) -> String {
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
async test "te3-5）跨读窗（真实读请求：嗅探 16 / 首窗 512 / 第二次大读 376 起 12032 到 12408）：两序同内容，新版首节放在第二次读的最后一个整包（零基 65）、另一节放到第三次读（12408 起）第一个整包（零基 66）→ 未齐时第三次读发生（证明未齐还读），齐后结果同；据实锁两序请求序列；短读不崩；Io 原样抛" {
  let base = tp3_v0()
  assert_eq(
    base.length(),
    9,
    msg="v0 基线 9 包（6 单包 + 3 路 PES 各 1 包），零基 65 之前补空包",
  )
  let a = tp3_v1(order_a=true)
  let b = tp3_v1(order_a=false)
  let mk = fn(first : Array[Bytes], second : Array[Bytes]) -> Bytes raise {
    let pk = base.copy()
    while pk.length() < 65 {
      pk.push(tst_null_packet())
    }
    assert_eq(pk.length(), 65)
    tp3_file_n(pk + first + second, n=192)
  }
  let fa = mk(a.0, a.1)
  let fb = mk(b.0, b.1)
  let rd_a = tse_reader(fa)
  let ra = @moodiainfo.probe(rd_a)
  let rd_b = tse_reader(fb)
  let rb = @moodiainfo.probe(rd_b)
  println("ET TE3-5 straddle A " + tp3_facts(ra) + " reqs=" + tp3_reqs(rd_a))
  println("ET TE3-5 straddle B " + tp3_facts(rb) + " reqs=" + tp3_reqs(rd_b))
  assert_eq(tp3_facts(ra), "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-")
  assert_eq(tp3_facts(rb), "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-")
  // 真实读请求（两序同）：嗅探 16、首窗 512、第二次大读 376→12408（含零基 65 首节）、第三次读 12408 起（含零基 66 第二节；未齐时发生）
  assert_eq(tp3_reqs(rd_a), tp3_reqs(rd_b), msg="两序请求序列逐条同")
  assert_eq(rd_a.log[0], (0L, 16, 16))
  assert_eq(rd_a.log[1], (0L, 512, 512))
  assert_eq(
    rd_a.log[2],
    (376L, 12032, 12032),
    msg="第二次大读到 12408（零基 65 是它最后一个整包）",
  )
  assert_eq(
    rd_a.log[3],
    (12408L, 12032, 12032),
    msg="新版本只到首节时第三次读发生（未齐还读）",
  )
  // 短读 / Io 用同一跨窗件：短读每次 ≤ 1000 → 第三次读只要到 1000 字节（376..1376），整包只到零基第 6 包（v0 的 PAT 两节 + 三份 PMT + 0x110 的 PES），
  // 新版两节（65 / 66）根本没收到的整包 → 按真实收到的整包判：三轨都在，只有 0x110 采到，0x210 / 0x310 留空，没有换版注记
  let rs : TseShortReader = { data: fa, cap: 1000, calls: 0, log: [], }
  let r2 = @moodiainfo.probe(rs)
  println(
    "ET TE3-5 short calls=" +
    rs.calls.to_string() +
    " " +
    tp3_facts(r2) +
    " reqs=" +
    tp3_reqs_short(rs),
  )
  // PSI 齐后仍有本质流要统计载荷 → 短读 reader 每次只得 1000、按整包前进 940，一直读到文件尾（40 次）
  assert_eq(rs.calls, 40)
  assert_eq(rs.log[2], (376L, 12032, 1000), msg="第三次读实收 1000")
  // 继续读到尾：第三版首节与之后的包都收到 → 三条轨的事实齐
  assert_eq(
    tp3_facts(r2),
    "tracks 2 110=48000/2 210=absent 310=48000/2 scan=-",
    msg="按真实收到的整包判定",
  )
  let rd : TseIoReader = { data: fa, fail_from: 12408L, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(rd.calls, 4, msg="第三次读（12408 起）原样抛 Io")
}

///|
/// 短读 Reader 的请求字串："at:len:got …"
fn tp3_reqs_short(rd : TseShortReader) -> String {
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
