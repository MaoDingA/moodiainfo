// ts_clock3_test.mbt — TS 计时 PCR 坏值按当时 PCR_PID 归属。黑盒：公开 probe + 内存用例，复用 ts_epoch_test 的 te_* 助手。
// 口径：坏 PCR（reserved 非全 1 / 长度不够 → pcr_bad；ext ≥ 300 → pcr_ext_bad）按收到它时节目当时的 PCR_PID 归属——
// 换 PCR_PID 前后各算各的（旧 PID 的不带给新 PID、新 PID 的不挂回旧 PID），同 PID 切回时按 PID 合并（与段分组同口径）；
// 只有坏值的 PID 也出一条自己的诊断（不捏造有效时钟 / 首末 / 跨度 / 时长）；坏值不计入有效数、不消费时基断点；
// 多节目共用 PCR_PID 时每个节目各记各的；连续坏值与多次换 PID 都有界（每个出现过的 PID 恰一条标签）。TS 与 M2TS 同口径。
// 公开 probe 在 PSI 收齐后只走到当前窗尾（ts_window_packets 64：包 2–65），流必须控制在窗内——这是既有读取策略，本单不改。

///|
fn tc3_pcr_labels(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    if t.key.has_prefix("pcr ") {
      out.push(t.key + " = " + t.value)
    }
  }
  out
}

///|
fn tc3_bad_ext_pkt(pid : Int32, cc : Int32) -> Bytes {
  te_packet(
    pid,
    cc,
    pusi=false,
    payload=b"",
    af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
  )
}

///|
fn tc3_bad_res_pkt(pid : Int32, cc : Int32) -> Bytes {
  te_packet(
    pid,
    cc,
    pusi=false,
    payload=b"",
    af=te_af(flags=0x10, pcr=Bytes::make(6, 0x00)),
  )
}

///|
/// 旧 PID 坏 ext + 有效 → 换版改 PCR_PID → 新 PID 坏 reserved + 有效（B-1 / B-3 形态）：包序列
fn tc3_b1_pkts() -> Bytes {
  let pmt1 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  te_head(pmt1) +
  tc3_bad_ext_pkt(0x0110, 0) +
  te_pcr_pkt(0x0110, 1, 100L) +
  te_psi_packet(0x0100, 1, pmt2) +
  tc3_bad_res_pkt(0x0111, 0) +
  te_pcr_pkt(0x0111, 1, 200L) +
  te_pes(0x0101, 0, 90000L)
}

///|
/// C01 TS：旧 PID 坏 ext 1 + 有效 1；新 PID 坏 reserved 1 + 有效 1 → 两条标签各带自己的异常，互不带
async test "C01 TS：坏值按当时 PCR_PID 归属，0x110 带 pcr_ext_bad、0x111 带 pcr_bad，互不带" {
  let r = @moodiainfo.probe(te_reader(tc3_b1_pkts()))
  let labels = tc3_pcr_labels(r)
  println("C1：" + labels.join(" || "))
  assert_eq(labels.length(), 2)
  assert_eq(
    labels[0],
    "pcr 0x110 = program 1, pcr 1 (first 100, last 100, span 0 tick 90 kHz; span is not duration), time_base_changes 0, pcr_ext_bad 1",
  )
  assert_eq(
    labels[1],
    "pcr 0x111 = program 1, pcr 1 (first 200, last 200, span 0 tick 90 kHz; span is not duration), time_base_changes 0, pcr_bad 1, pcr_pid_changes 1",
  )
  assert_false(labels[0].contains("pcr_bad"))
  assert_false(labels[1].contains("pcr_ext_bad"))
  // ES 不受影响
  assert_true(te_tag(r, "pes 0x101").contains("pts 1 (first 90000, last 90000"))
}

///|
/// C02 M2TS：同一包序列按 192 字节封装 → pcr 标签集合与 TS 逐字节同
async test "C02 M2TS：与 TS 同一 pcr 标签集合" {
  let r188 = @moodiainfo.probe(te_reader(tc3_b1_pkts()))
  let r192 = @moodiainfo.probe(te_reader(te_m2ts(tc3_b1_pkts())))
  let a = tc3_pcr_labels(r188)
  let b = tc3_pcr_labels(r192)
  println("C02：" + b.join(" || "))
  assert_eq(a.length(), b.length())
  for i, v in a {
    assert_eq(b[i], v)
  }
  assert_eq(b.length(), 2)
}

///|
/// C03 同 PID 切回：v0 0x110 坏 reserved → v1 0x111 有效 → v2 0x110 有效：0x110 两条时代合并（坏 1 + 有效 1），0x111 干净；
/// pcr_pid_changes 2 只在首次出现顺序的最后一组（0x111）上
async test "C03 同 PID 切回：0x110 = 坏 1 + 有效 1（两时代合并），0x111 无异常" {
  let pmt0 = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pmt1 = te_pmt(program=1, version=1, pcr_pid=0x0111, streams=[
    (0x1B, 0x0101),
  ])
  let pmt2 = te_pmt(program=1, version=2, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt0) +
    tc3_bad_res_pkt(0x0110, 0) +
    te_psi_packet(0x0100, 1, pmt1) +
    te_pcr_pkt(0x0111, 0, 200L) +
    te_psi_packet(0x0100, 2, pmt2) +
    te_pcr_pkt(0x0110, 1, 300L) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println("C3：" + labels.join(" || "))
  assert_eq(labels.length(), 2)
  assert_eq(
    labels[0],
    "pcr 0x110 = program 1, pcr 1 (first 300, last 300, span 0 tick 90 kHz; span is not duration), time_base_changes 0, pcr_bad 1",
  )
  assert_eq(
    labels[1],
    "pcr 0x111 = program 1, pcr 1 (first 200, last 200, span 0 tick 90 kHz; span is not duration), time_base_changes 0, pcr_pid_changes 2",
  )
}

///|
/// 两节目共用 PCR_PID 0x110 的头：PAT 2 节目（1 → 0x0100、2 → 0x0200），两 PMT 都指 0x110
fn tc3_shared_head() -> Bytes {
  te_psi_packet(0x0000, 0, te_pat2()) +
  te_null() +
  te_null() +
  te_psi_packet(
    0x0100,
    0,
    te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
  ) +
  te_psi_packet(
    0x0200,
    0,
    te_pmt(program=2, version=0, pcr_pid=0x0110, streams=[(0x0F, 0x0102)]),
  )
}

///|
/// C04 共用 + 节目重排 + 节目 2 换 PID：共用 PID 上的坏 ext 两节目各记 1（不在同一节目里重复计）；
/// PAT 重排（节目 2 在前）不丢记录；节目 2 换到 0x111 后 0x110 上的坏值仍留在节目 2 的 0x110 条，0x111 干净
async test "C04 共用 PCR_PID：坏值两节目各记 1；PAT 重排保留；节目 2 换 PID 后异常不带走" {
  // 重排后的 PAT：节目 2 → 0x0200 在前、节目 1 → 0x0100 在后
  let pat_reordered = te_section(te_hex("00B0111234C100000002E2000001E100"))
  let pmt2_v1 = te_pmt(program=2, version=1, pcr_pid=0x0111, streams=[
    (0x0F, 0x0102),
  ])
  let pk = tc3_shared_head() +
    tc3_bad_ext_pkt(0x0110, 0) +
    te_pcr_pkt(0x0110, 1, 100L) +
    te_psi_packet(0x0000, 1, pat_reordered) +
    te_psi_packet(0x0200, 1, pmt2_v1) +
    te_pcr_pkt(0x0111, 0, 200L) +
    te_pes(0x0101, 0, 90000L) +
    te_pes(0x0102, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println("C4：" + labels.join(" || "))
  assert_eq(labels.length(), 3)
  // 共用 0x110 的两节目：key 带节目号；各带自己的 pcr_ext_bad 1；节目 1 的那条没有 pcr_pid_changes
  assert_true(labels[0].has_prefix("pcr 0x110 program 1 = "), msg=labels[0])
  assert_true(labels[0].contains("pcr 1 (first 100, last 100"), msg=labels[0])
  assert_true(tc3_field(labels[0], "pcr_ext_bad", 1), msg=labels[0])
  assert_false(labels[0].contains("pcr_pid_changes"), msg=labels[0])
  assert_true(labels[1].has_prefix("pcr 0x110 program 2 = "), msg=labels[1])
  assert_true(labels[1].contains("pcr 1 (first 100, last 100"), msg=labels[1])
  assert_true(tc3_field(labels[1], "pcr_ext_bad", 1), msg=labels[1])
  assert_true(labels[2].has_prefix("pcr 0x111"), msg=labels[2])
  assert_true(labels[2].contains("pcr 1 (first 200, last 200"), msg=labels[2])
  assert_false(labels[2].contains("pcr_ext_bad"), msg=labels[2])
  assert_false(labels[2].contains("pcr_bad"), msg=labels[2])
}

///|
/// C05 连续坏值：20 个坏 ext + 20 个坏 reserved 交替、无有效值 → 恰一条标签，pcr_ext_bad 20 / pcr_bad 20，无有效读数
async test "C05 连续坏值：一条诊断标签，计数 20 / 20，不捏造读数" {
  let pk0 = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
  )
  let mut pk = pk0
  let mut i = 0
  while i < 20 {
    pk = pk +
      tc3_bad_ext_pkt(0x0110, i * 2 % 16) +
      tc3_bad_res_pkt(0x0110, (i * 2 + 1) % 16)
    i = i + 1
  }
  pk = pk + te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println("C5：" + labels.join(" || "))
  assert_eq(labels.length(), 1)
  assert_eq(
    labels[0],
    "pcr 0x110 = program 1, pcr 0 (no valid PCR on this pid), pcr_bad 20, pcr_ext_bad 20",
  )
  assert_false(labels[0].contains("first"))
  assert_false(labels[0].contains("span"))
}

///|
/// C06 坏值不消费时基断点：PCR 100 → discontinuity_indicator → 坏 ext → PCR 200：有效值 2 个、断点由 200 消费（time_base_changes 1），
/// 坏值只记 pcr_ext_bad 1
async test "C06 坏值不消费断点：time_base_changes 1 由有效 PCR 消费，pcr_ext_bad 1" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_disc_pkt(0x0110, 1) +
    tc3_bad_ext_pkt(0x0110, 2) +
    te_pcr_pkt(0x0110, 3, 200L) +
    te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println("C6：" + labels.join(" || "))
  assert_eq(labels.length(), 1)
  assert_eq(
    labels[0],
    "pcr 0x110 = program 1, pcr 2 in 2 time bases (base 1: pcr 1 (first 100, last 100, span 0 tick 90 kHz); base 2: pcr 1 (first 200, last 200, span 0 tick 90 kHz); spans are not duration), time_base_changes 1, pcr_ext_bad 1",
  )
}

///|
/// 整字段断言：标签里恰有「, key v,」或以「, key v」结尾（contains("pcr_ext_bad 1") 会把 10 也匹配，不能用）
fn tc3_field(l : String, key : String, v : Int64) -> Bool {
  let f = ", " + key + " " + v.to_string()
  l.contains(f + ",") || l.has_suffix(f)
}

///|
/// 13 位 PID 的大写十六进制（与产品标签 "pcr 0x110" 同写法：不补前导零）
fn tc3_hex4(pid : Int32) -> String {
  let digits = "0123456789ABCDEF"
  let hi = (pid >> 8) & 0x1F
  let lo = pid & 0xFF
  let mut out = ""
  if hi >= 0x10 {
    out = out + digits[(hi >> 4).to_int()].to_char().unwrap_or('0').to_string()
  }
  if hi >= 0x01 {
    out = out + digits[(hi & 0xF).to_int()].to_char().unwrap_or('0').to_string()
  }
  out +
  digits[(lo >> 4).to_int()].to_char().unwrap_or('0').to_string() +
  digits[(lo & 0xF).to_int()].to_char().unwrap_or('0').to_string()
}

///|
/// PSI 收不齐的头：PAT 2 节目、只发节目 1 的 PMT，节目 2 的 PMT 永不到 → ts_walk 不会在 PSI 收齐处停，统计跨多个 64 包读窗
fn tc3_open_head(pmt1 : Bytes) -> Bytes {
  te_psi_packet(0x0000, 0, te_pat2()) +
  te_null() +
  te_null() +
  te_psi_packet(0x0100, 0, pmt1)
}

///|
/// 跨窗多段：era 0 PID 0x110 有效 PCR（开段），之后 changes 次 PMT 换版改 PCR_PID、每个新 PID 一个有效 PCR（各开一段）；
/// 最后 bad_tail 个坏 ext 发在最末 PID 上（给条目封顶后的 untracked 用）
fn tc3_eras(changes : Int32, bad_tail~ : Int32 = 0) -> Bytes {
  let mut pk = tc3_open_head(
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_pcr_pkt(0x0110, 0, 100L)
  let mut v = 1
  while v <= changes {
    let pid = 0x0110 + v
    let pmt = te_pmt(program=1, version=v, pcr_pid=pid, streams=[(0x1B, 0x0101)])
    pk = pk +
      te_psi_packet(0x0100, v % 16, pmt) +
      te_pcr_pkt(pid, 0, 100L + v.to_int64() * 1000L)
    v = v + 1
  }
  let mut b = 0
  while b < bad_tail {
    pk = pk + tc3_bad_ext_pkt(0x0110 + changes, b % 16)
    b = b + 1
  }
  pk + te_pes(0x0101, 0, 90000L)
}

///|
/// C08 跨窗 63 段：62 次换 PID → 63 条标签、63 段，无任何 overflow；pcr_pid_changes 62 在最后一组（0x14E）
async test "C08 跨窗 63 段：63 条标签，无 overflow，pcr_pid_changes 62" {
  let r = @moodiainfo.probe(te_reader(tc3_eras(62)))
  let labels = tc3_pcr_labels(r)
  println(
    "C8：标签数 " +
    labels.length().to_string() +
    "；末条 " +
    labels[labels.length() - 1],
  )
  assert_eq(labels.length(), 63)
  for l in labels {
    assert_false(l.contains("overflow"), msg=l)
    assert_true(l.contains("pcr 1 (first"), msg=l)
  }
  assert_true(labels[62].has_prefix("pcr 0x14E = "), msg=labels[62])
  assert_true(tc3_field(labels[62], "pcr_pid_changes", 62), msg=labels[62])
}

///|
/// C09 跨窗 64 段（恰到上限）：63 次换 PID → 64 条标签、64 段，仍无 overflow；pcr_pid_changes 63 在最后一组（0x14F）
async test "C09 跨窗 64 段：恰到上限，无 overflow，pcr_pid_changes 63" {
  let r = @moodiainfo.probe(te_reader(tc3_eras(63)))
  let labels = tc3_pcr_labels(r)
  println(
    "C9：标签数 " +
    labels.length().to_string() +
    "；末条 " +
    labels[labels.length() - 1],
  )
  assert_eq(labels.length(), 64)
  for l in labels {
    assert_false(l.contains("overflow"), msg=l)
  }
  assert_true(labels[63].has_prefix("pcr 0x14F = "), msg=labels[63])
  assert_true(tc3_field(labels[63], "pcr_pid_changes", 63), msg=labels[63])
}

///|
/// C10 跨窗 65 段（超上限）+ 封顶后坏值：64 次换 PID → 第 65 个 PID（0x150）既进不了段也建不了条目；再在它上面发 2 个坏 ext
/// → 仍是 64 条标签（0x150 没有 entry / 段 → 不出标签）；最后一组（0x14F）标两处 overflow 且 untracked 数如实（段 1、ext_bad 2）；
/// 坏值不串到 0x14F（它没有 pcr_ext_bad 字段）；末段跨度不被污染（0x14F 仍 pcr 1 span 0）
async test "C10 跨窗 65 段：段 / 条目双封顶，坏值不串名、不污染末段" {
  let r = @moodiainfo.probe(te_reader(tc3_eras(64, bad_tail=2)))
  let labels = tc3_pcr_labels(r)
  println(
    "C10：标签数 " +
    labels.length().to_string() +
    "；末条 " +
    labels[labels.length() - 1],
  )
  assert_eq(labels.length(), 64)
  let last = labels[63]
  assert_true(last.has_prefix("pcr 0x14F = "), msg=last)
  assert_true(
    last.contains("pcr 1 (first 63100, last 63100, span 0 tick 90 kHz"),
    msg=last,
  )
  assert_true(
    last.contains(
      "pcr segments overflow 64 (untracked 1; later time bases not spanned)",
    ),
    msg=last,
  )
  assert_true(
    last.contains("pcr_pids overflow 64 (untracked bad 0, ext_bad 2)"),
    msg=last,
  )
  // 坏值没串到任何有 entry 的 PID 上
  for l in labels {
    assert_false(l.contains("pcr_ext_bad"), msg=l)
  }
  assert_true(tc3_field(last, "pcr_pid_changes", 64), msg=last)
  // 0x150 没有标签
  for l in labels {
    assert_false(l.has_prefix("pcr 0x150"), msg=l)
  }
}

///|
/// C11 仅坏值连续跨窗：节目 2 的 PMT 不发（PSI 收不齐），0x110 上 150 个坏值交替（75 ext + 75 reserved，跨 3 个读窗）
/// → 仍恰一条诊断标签，计数 75 / 75 全部计到，无有效读数
async test "C11 仅坏值跨窗：一条诊断标签，75 / 75 全计到" {
  let mut pk = tc3_open_head(
    te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
  )
  let mut i = 0
  while i < 75 {
    pk = pk +
      tc3_bad_ext_pkt(0x0110, i * 2 % 16) +
      tc3_bad_res_pkt(0x0110, (i * 2 + 1) % 16)
    i = i + 1
  }
  pk = pk + te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println("C11：" + labels.join(" || "))
  assert_eq(labels.length(), 1)
  assert_eq(
    labels[0],
    "pcr 0x110 = program 1, pcr 0 (no valid PCR on this pid), pcr_bad 75, pcr_ext_bad 75",
  )
  assert_false(labels[0].contains("first"))
}

///|
/// C12 旧正例夹具（ts_test tst_basic_packets）里的 PES 包带 AF 0x50 + 六个零字节 PCR（reserved 非法）：0x101 是节目 1 的时钟源
/// → 新增恰一条诊断标签 pcr 0x101（program 1、pcr 0、pcr_bad 1、无有效读数），其余标签原顺序不动（原文照录给 ts_test.mbt:319–324 改断言用）
async test "C12 旧正例夹具：恰新增 pcr 0x101 诊断一条，顺序在 ts_packet_stats 之后、pes 之前" {
  let f = tst_basic_packets()
  let r = @moodiainfo.probe(tst_reader(f))
  let keys : Array[String] = []
  for t in r.tags {
    println("C12 tag：" + t.key + " = " + t.value)
    keys.push(t.key)
  }
  assert_eq(keys, [
    "transport_stream_id", "program 1", "program 2", "ts_packet_stats", "pcr 0x101",
    "pes 0x101", "pes 0x102",
  ])
  assert_eq(
    te_tag(r, "pcr 0x101"),
    "program 1, pcr 0 (no valid PCR on this pid), pcr_bad 1",
  )
}

///|
/// C13 条目封顶 + 共用（纠偏复现）：节目 1 先用 64 个仅坏值的不同 PID 填满条目（跨窗：节目 2 的 PMT 最后才到），
/// 再换到与节目 2 共用的有效新 PID 0x300 → 节目 1 的 0x300 只进段、没条目；两节目的 0x300 标签必须 key 可区分、值分开，
/// 节目 1 的合法段不丢；坏值条目 64 条各在自己 PID 上
async test "C13 条目封顶后共用 PID：两节目标签可区分、值分开，合法段不丢" {
  let mut pk = tc3_open_head(
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    tc3_bad_ext_pkt(0x0110, 0)
  // 63 次换 PID，每个新 PID 一个坏 ext → 条目 64 个（0x110..0x14F）全满
  let mut v = 1
  while v <= 63 {
    let pid = 0x0110 + v
    let pmt = te_pmt(program=1, version=v, pcr_pid=pid, streams=[(0x1B, 0x0101)])
    pk = pk + te_psi_packet(0x0100, v % 16, pmt) + tc3_bad_ext_pkt(pid, 0)
    v = v + 1
  }
  // 节目 2 的 PMT 到（PCR_PID 0x300）；节目 1 换到同一个 0x300；两节目各收一个有效 PCR
  let pmt2 = te_pmt(program=2, version=0, pcr_pid=0x300, streams=[
    (0x0F, 0x0202),
  ])
  let pmt1b = te_pmt(program=1, version=64, pcr_pid=0x300, streams=[
    (0x1B, 0x0101),
  ])
  pk = pk +
    te_psi_packet(0x0200, 0, pmt2) +
    te_psi_packet(0x0100, 0, pmt1b) +
    te_pcr_pkt(0x300, 0, 100L) +
    te_pcr_pkt(0x300, 1, 200L) +
    te_pes(0x0101, 0, 90000L) +
    te_pes(0x0202, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println(
    "C13：标签数 " +
    labels.length().to_string() +
    "；末两条 " +
    labels[labels.length() - 2] +
    " || " +
    labels[labels.length() - 1],
  )
  assert_eq(labels.length(), 66)
  // 前 64 条 = 节目 1 的仅坏值诊断，各在自己的 PID 上（PID 顺序 0x110..0x14F；整字段断言 pcr_ext_bad 1，不被 10 误收）
  let mut i = 0
  while i < 64 {
    let l = labels[i]
    assert_true(
      l.has_prefix(
        "pcr 0x" +
        tc3_hex4(0x0110 + i) +
        " = program 1, pcr 0 (no valid PCR on this pid)",
      ),
      msg=l,
    )
    assert_true(tc3_field(l, "pcr_ext_bad", 1), msg=l)
    assert_false(tc3_field(l, "pcr_ext_bad", 10), msg=l)
    assert_false(l.contains("pcr_bad"), msg=l)
    assert_false(l.contains("first"), msg=l)
    i = i + 1
  }
  // 共用的 0x300：两节目 key 可区分、值分开；节目 1 的合法段在（pcr 2 span 100），并带 pcr_pid_changes 64 与条目封顶标记
  let l1 = labels[64]
  let l2 = labels[65]
  assert_true(l1.has_prefix("pcr 0x300 program 1 = "), msg=l1)
  assert_true(
    l1.contains(
      "program 1, pcr 2 (first 100, last 200, span 100 tick 90 kHz; span is not duration), time_base_changes 0",
    ),
    msg=l1,
  )
  assert_true(tc3_field(l1, "pcr_pid_changes", 64), msg=l1)
  assert_true(
    l1.contains("pcr_pids overflow 64 (untracked bad 0, ext_bad 0)"),
    msg=l1,
  )
  assert_false(l1.contains("segments overflow"), msg=l1)
  assert_true(l2.has_prefix("pcr 0x300 program 2 = "), msg=l2)
  assert_true(
    l2.contains(
      "program 2, pcr 2 (first 100, last 200, span 100 tick 90 kHz; span is not duration), time_base_changes 0",
    ),
    msg=l2,
  )
  assert_false(l2.contains("pcr_pid_changes"), msg=l2)
  assert_false(l2.contains("overflow"), msg=l2)
}

///|
/// C07 多次换 PID 有界（PSI 收齐、单窗内）：换 PCR_PID 18 次（4 + 2 + 18 × 3 = 60 包，在 PSI 收齐后的 64 包窗内），每个新 PID 1 个坏 ext + 1 个有效
/// → 每个出现过的 PID 恰一条标签（19 条），每条恰带自己的 pcr_ext_bad 1（整字段断言），key 互不相同，没有 overflow。
/// 64 段 / 64 条目上限在单窗内达不到（每换一次 PID 至少 PMT + PCR 两包）；跨窗触顶见 C08–C11，既有白盒 ts_timing_wbtest「段数封顶」保留。
async test "C07 换 PID 18 次：19 条标签各带自己的异常，key 互不相同，无 overflow" {
  let mut pk = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
  )
  pk = pk + tc3_bad_ext_pkt(0x0110, 0) + te_pcr_pkt(0x0110, 1, 100L)
  let mut v = 1
  while v <= 18 {
    let pid = 0x0110 + v
    let pmt = te_pmt(program=1, version=v, pcr_pid=pid, streams=[(0x1B, 0x0101)])
    pk = pk +
      te_psi_packet(0x0100, v % 16, pmt) +
      tc3_bad_ext_pkt(pid, 0) +
      te_pcr_pkt(pid, 1, 100L + v.to_int64() * 1000L)
    v = v + 1
  }
  pk = pk + te_pes(0x0101, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let labels = tc3_pcr_labels(r)
  println(
    "C7：标签数 " +
    labels.length().to_string() +
    "；末条 " +
    labels[labels.length() - 1],
  )
  assert_eq(labels.length(), 19)
  // 每条恰带自己的 pcr_ext_bad 1（整字段：不会被 10 匹配）；key 互不相同；没有 overflow
  let mut i = 0
  while i < labels.length() {
    let l = labels[i]
    assert_true(tc3_field(l, "pcr_ext_bad", 1), msg=l)
    assert_false(tc3_field(l, "pcr_ext_bad", 10), msg=l)
    assert_false(l.contains("pcr_bad"), msg=l)
    assert_false(l.contains("overflow"), msg=l)
    let key_i : String = l[0:l.find(" = ").unwrap_or(l.length().to_int())].to_owned()
    let mut j = i + 1
    while j < labels.length() {
      let lj = labels[j]
      let key_j : String = lj[0:lj.find(" = ").unwrap_or(lj.length().to_int())].to_owned()
      assert_true(key_j != key_i)
      j = j + 1
    }
    i = i + 1
  }
  // pcr_pid_changes 18 只在首次出现顺序的最后一组（0x122）上
  assert_true(labels[18].has_prefix("pcr 0x122 = "), msg=labels[18])
  assert_true(labels[18].contains("pcr_pid_changes 18"), msg=labels[18])
}
