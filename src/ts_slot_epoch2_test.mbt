///|
// TS 换轨两处同根问题 — 黑盒（公开 probe）。
// 一、让位 ≠ 撤回：收集器被让位出槽（ts_es_evict_for）后，下一版 PMT 真撤这个 PID 时也要记「撤回过」——撤回按映射变化本身记，
//    不看收集器是否还在池里；再下一版重列并给有效 PES 不得重采。同版让位后（PID 仍在映射里）给 PES 仍可重采（对照）。
// 二、撤回过的 PID 状态与活槽寿命分开，按 13 位 PID 固定位图记（不随撤回数增长）；第 129 个曾撤回 PID 再列回同样留空、全新 PID 照采；
//    capped 提示边界不变：128 个不同 PID 不标、再有新的（第 129 个）才标，重复撤销同一 PID 不计数；不增加活槽 / 载荷 / 包数 / 读预算。
// 另核：其他节目不受波及、同 PID 仍在另一节目里不算撤回、未参与采集（无收集器）的 PID 撤回也记、让位优先级、188 / 192、短读 / Io。
// 助手复用 ts_slot_epoch_test（tse_pad64 / tse_tag / TseShortReader / TseIoReader）、ts_es_test（tse_psi / tse_split / tse_cat / tse_pes /
// tse_reader / tse_annexb / tst_hex）、ts_ac3reg_test（tar_pat1 / tar_pmt）、ts_epoch_test（te_pat2）、ts_adts_test（tad_payload / tad_sc）、
// ts_test（tst_null_packet / tst_m2ts）、ts_hevc_slot_test（ths_wh）。

///|
fn te2_aac_pes() -> Bytes {
  tse_pes(0xC0, payload=tad_payload(frame_len=80))
}

///|
/// 320×240 的 AVC PES（ts_es1 真实样本 SPS 字节）
fn te2_avc320_pes() -> Bytes {
  tse_pes(
    0xE0,
    payload=tse_annexb([
      b"\x09\x10",
      tst_hex("6742C00DD90141FB011000000300100000030320F142A480"),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(90000L),
  )
}

///|
/// 节目 1（PMT 0x0100、PCR 0x100）的 PMT 包（cc = 版本号）
fn te2_pmt(ver : Int32, streams : Array[(Int32, Int32, Bytes)]) -> Bytes {
  tse_psi(
    0x0100,
    ver & 0x0F,
    tar_pmt(program=1, version=ver, pcr_pid=0x100, streams~),
  )
}

///|
/// AAC 流表条目（PID from..from+n−1）
fn te2_aac_streams(from : Int32, n : Int32) -> Array[(Int32, Int32, Bytes)] {
  let st : Array[(Int32, Int32, Bytes)] = []
  let mut i = 0
  while i < n {
    st.push((0x0F, from + i, b""))
    i = i + 1
  }
  st
}

///|
/// 流表副本再加一条 AVC 0x108
fn te2_plus_avc(
  st : Array[(Int32, Int32, Bytes)],
) -> Array[(Int32, Int32, Bytes)] {
  let out = st.copy()
  out.push((0x1B, 0x108, b""))
  out
}

///|
/// 把一个 PES 切成包追加进 pkts
fn te2_push_pes(
  pkts : Array[Bytes],
  pid : Int32,
  pes : Bytes,
  cc0~ : Int32,
) -> Unit {
  for p in tse_split(pid, pes, cc0~) {
    pkts.push(p)
  }
}

///|
/// 拼 64 包文件（补空包），m2ts 可选
fn te2_file(pkts : Array[Bytes], m2ts~ : Bool = false) -> Bytes raise {
  if m2ts {
    tst_m2ts(tse_pad64(pkts))
  } else {
    tse_pad64(pkts)
  }
}

///|
/// 某音频 PID 的 "采样率/声道"（无轨 absent）；某视频 PID 的 "WxH"
fn te2_a(r : @moodiainfo.Report, pid : Int32) -> String {
  tad_sc(r, pid)
}

///|
fn te2_v(r : @moodiainfo.Report, pid : Int32) -> String {
  let (w, h) = ths_wh(r, pid)
  w.to_string() + "x" + h.to_string()
}

///|
/// 让位场的包前缀：空包 → PAT（节目 1 → 0x0100、节目 2 → 0x0200）→ 节目 2 PMT（AAC 0x210，只列不采）→ 节目 1 PMT v0
/// （AAC 0x110–0x11F 共 16 条 + AVC 0x108）→ 16 条 AAC PES（都已采）→ AVC 0x108 PES（池满 → 让池里最早 AAC 0x110 出槽）；
/// 返回 (pkts, 下一 CC)
fn te2_evict_prefix() -> (Array[Bytes], Int32) {
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, te_pat2()),
    tse_psi(
      0x0200,
      0,
      tar_pmt(program=2, version=0, pcr_pid=0x200, streams=[(0x0F, 0x210, b"")]),
    ),
  ]
  pkts.push(te2_pmt(0, te2_plus_avc(te2_aac_streams(0x110, 16))))
  let mut cc = 1
  let mut pid = 0x110
  while pid < 0x120 {
    te2_push_pes(pkts, pid, te2_aac_pes(), cc0=cc)
    cc = cc + 1
    pid = pid + 1
  }
  te2_push_pes(pkts, 0x108, te2_avc320_pes(), cc0=cc)
  (pkts, cc + 1)
}

///|
/// 按令序列：v1 真撤 0x110（列 0x111–0x11F + 0x108）→ v2 只列 0x108 + 0x110 并给 0x110 有效 PES → 末尾给节目 2 的 0x210 PES
fn te2_evict_order_file(m2ts~ : Bool = false) -> Bytes raise {
  let (pkts, cc) = te2_evict_prefix()
  pkts.push(te2_pmt(1, te2_plus_avc(te2_aac_streams(0x111, 15))))
  pkts.push(te2_pmt(2, [(0x1B, 0x108, b""), (0x0F, 0x110, b"")]))
  te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=cc)
  te2_push_pes(pkts, 0x210, te2_aac_pes(), cc0=cc)
  te2_file(pkts, m2ts~)
}

///|
async test "te2-1）让位 ≠ 撤回（按令序列）：16 AAC 已采，AVC 0x108 让最早 AAC 0x110 出槽 → v1 真撤 0x110 → v2 重列并给有效 PES → 0x110 留空（曾撤回不重采）；0x108 同 PID 跨版本不重采照旧 0x0；节目 2 的 0x210 仍 48000/2；188 / 192" {
  let r188 = @moodiainfo.probe(tse_reader(te2_evict_order_file(m2ts=false)))
  let r192 = @moodiainfo.probe(tse_reader(te2_evict_order_file(m2ts=true)))
  println(
    "ET TE2-1 188: 0x110=\{te2_a(r188, 0x110)} 0x108=\{te2_v(r188, 0x108)} 0x210=\{te2_a(r188, 0x210)} tracks=\{r188.tracks.length()} psi_scan=\{tse_tag(r188, "psi_scan")}",
  )
  println(
    "ET TE2-1 192: 0x110=\{te2_a(r192, 0x110)} 0x108=\{te2_v(r192, 0x108)} 0x210=\{te2_a(r192, 0x210)} tracks=\{r192.tracks.length()}",
  )
  assert_eq(
    r188.tracks.length(),
    3,
    msg="节目 1：0x108 + 0x110；节目 2：0x210",
  )
  assert_eq(
    te2_a(r188, 0x110),
    "none/none",
    msg="曾撤回的 0x110 重列后留空",
  )
  assert_eq(
    te2_v(r188, 0x108),
    "0x0",
    msg="同 PID 跨版本不重采（既有）",
  )
  assert_eq(te2_a(r188, 0x210), "48000/2", msg="另一节目不受波及")
  assert_eq(te2_a(r192, 0x110), "none/none")
  assert_eq(te2_v(r192, 0x108), "0x0")
  assert_eq(te2_a(r192, 0x210), "48000/2")
}

///|
async test "te2-2）同版让位对照：只到 AVC 让位为止（无换版）→ 0x110 出槽字段撤回、其余 15 条 AAC 48000/2、AVC 320x240；同版让位后（v1 只撤 0x111 腾槽、0x110 仍在）给 0x110 PES → 重采 48000/2（让位不是撤回）；v2 真撤 0x110 → v3 重列 + PES → 留空；末尾节目 2 的 0x210 48000/2" {
  let (p0, _) = te2_evict_prefix()
  let r = @moodiainfo.probe(tse_reader(te2_file(p0)))
  let mut ok = 0
  let mut pid = 0x111
  while pid < 0x120 {
    if te2_a(r, pid) == "48000/2" {
      ok = ok + 1
    }
    pid = pid + 1
  }
  println(
    "ET TE2-2 evict-only 0x110=\{te2_a(r, 0x110)} aac_ok=\{ok} 0x108=\{te2_v(r, 0x108)} 0x210=\{te2_a(r, 0x210)} tracks=\{r.tracks.length()}",
  )
  assert_eq(
    te2_a(r, 0x110),
    "none/none",
    msg="让位出槽 → 字段撤回（既有）",
  )
  assert_eq(ok, 15)
  assert_eq(te2_v(r, 0x108), "320x240")
  assert_eq(te2_a(r, 0x210), "none/none", msg="只列不采")
  // 同版让位后重采：v1 撤 0x111（0x110 仍在）→ 0x110 PES
  let (pkts, cc) = te2_evict_prefix()
  let v1 = te2_aac_streams(0x110, 16)
  ignore(v1.remove(1))
  pkts.push(te2_pmt(1, te2_plus_avc(v1)))
  te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=cc)
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pkts)))
  println(
    "ET TE2-2 same-version-resample 0x110=\{te2_a(r1, 0x110)} 0x111=\{te2_a(r1, 0x111)} tracks=\{r1.tracks.length()}",
  )
  assert_eq(
    te2_a(r1, 0x110),
    "48000/2",
    msg="让位不是撤回：同版仍可重采",
  )
  assert_eq(te2_a(r1, 0x111), "absent", msg="0x111 真撤回 → 不出轨")
  // v2 撤 0x110 → v3 重列 + PES → 留空
  pkts.push(te2_pmt(2, te2_plus_avc(te2_aac_streams(0x112, 14))))
  let v3 = te2_aac_streams(0x110, 1)
  for s in te2_aac_streams(0x112, 14) {
    v3.push(s)
  }
  pkts.push(te2_pmt(3, te2_plus_avc(v3)))
  te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=cc)
  te2_push_pes(pkts, 0x210, te2_aac_pes(), cc0=cc)
  let r3 = @moodiainfo.probe(tse_reader(te2_file(pkts)))
  println(
    "ET TE2-2 after-withdraw 0x110=\{te2_a(r3, 0x110)} 0x210=\{te2_a(r3, 0x210)} tracks=\{r3.tracks.length()}",
  )
  assert_eq(
    te2_a(r3, 0x110),
    "none/none",
    msg="真撤回过的 0x110 重列后留空",
  )
  assert_eq(te2_a(r3, 0x210), "48000/2")
}

///|
/// 二）双节目 PAT、节目 2 的 PMT 不发（PSI 不齐、扫到窗尾、注记 truncated）；节目 1 连发 `batches` 版、每版 16 个全新 PID（无 PES、不参与采集），
/// 再一版 `last_n` 个全新 PID，再一版只列 0x190（前一批全撤）；`dup`：先重列早已撤回的 0x200 再下一版移除（重复撤销）；
/// `tail`：0 = 到此为止；1 = 再发整版移除（空流表）；2 = 移除后再一版重列 0x190 + 全新 0x199 并各给有效 PES
fn te2_retire_file(
  batches~ : Int32,
  last_n~ : Int32,
  tail~ : Int32,
  dup~ : Bool = false,
  m2ts~ : Bool = false,
) -> Bytes raise {
  let pkts : Array[Bytes] = [tst_null_packet(), tse_psi(0x0000, 0, te_pat2())]
  let mut ver = 0
  let mut k = 0
  while k < batches {
    pkts.push(te2_pmt(ver, te2_aac_streams(0x200 + 16 * k, 16)))
    ver = ver + 1
    k = k + 1
  }
  pkts.push(te2_pmt(ver, te2_aac_streams(0x300, last_n)))
  ver = ver + 1
  if dup {
    pkts.push(te2_pmt(ver, [(0x0F, 0x200, b"")]))
    ver = ver + 1
    pkts.push(te2_pmt(ver, [(0x0F, 0x190, b"")]))
    ver = ver + 1
  } else {
    pkts.push(te2_pmt(ver, [(0x0F, 0x190, b"")]))
    ver = ver + 1
  }
  if tail >= 1 {
    pkts.push(te2_pmt(ver, []))
    ver = ver + 1
  }
  if tail >= 2 {
    pkts.push(te2_pmt(ver, [(0x1B, 0x190, b""), (0x1B, 0x199, b"")]))
    te2_push_pes(pkts, 0x190, te2_avc320_pes(), cc0=1)
    te2_push_pes(pkts, 0x199, te2_avc320_pes(), cc0=1)
  }
  te2_file(pkts, m2ts~)
}

///|
async test "te2-3）第 129 个曾撤回 PID：7×16 + 16 = 128 个不同 PID 撤回（不标 capped）→ 0x190 列入再整版移除（第 129 个 → capped）→ 重列 0x190 + 全新 0x199 各给 PES → 0x190 留空、0x199 320x240；节目 2 无 PMT 不出轨；188 / 192" {
  let r188 = @moodiainfo.probe(
    tse_reader(te2_retire_file(batches=7, last_n=16, tail=2, m2ts=false)),
  )
  let r192 = @moodiainfo.probe(
    tse_reader(te2_retire_file(batches=7, last_n=16, tail=2, m2ts=true)),
  )
  println(
    "ET TE2-3 188: 0x190=\{te2_v(r188, 0x190)} 0x199=\{te2_v(r188, 0x199)} tracks=\{r188.tracks.length()} psi_scan=\{tse_tag(r188, "psi_scan")} stats=\{tse_tag(r188, "ts_packet_stats")}",
  )
  println(
    "ET TE2-3 192: 0x190=\{te2_v(r192, 0x190)} 0x199=\{te2_v(r192, 0x199)} tracks=\{r192.tracks.length()} psi_scan=\{tse_tag(r192, "psi_scan")}",
  )
  assert_eq(r188.tracks.length(), 2)
  assert_eq(
    te2_v(r188, 0x190),
    "0x0",
    msg="第 129 个曾撤回 PID 重列后留空",
  )
  assert_eq(te2_v(r188, 0x199), "320x240", msg="全新 PID 照采")
  assert_eq(
    tse_tag(r188, "psi_scan"),
    "truncated, capped",
    msg="第 129 个才标 capped（truncated 是 PSI 不齐到文件尾的既有注记）",
  )
  assert_eq(te2_v(r192, 0x190), "0x0")
  assert_eq(te2_v(r192, 0x199), "320x240")
  assert_eq(tse_tag(r192, "psi_scan"), "truncated, capped")
}

///|
async test "te2-4）capped 边界：撤回 127 个（7×16 + 15）或 128 个（7×16 + 16）后只列 0x190 → 不标 capped；重复撤销旧 PID 不计第二次（仍 128 不标）；再整版移除 0x190 才标（truncated, capped，不是 budget_out）" {
  let r127 = @moodiainfo.probe(
    tse_reader(te2_retire_file(batches=7, last_n=15, tail=0)),
  )
  println(
    "ET TE2-4 127: psi_scan=\{tse_tag(r127, "psi_scan")} tracks=\{r127.tracks.length()}",
  )
  assert_eq(tse_tag(r127, "psi_scan"), "truncated", msg="127 个不标")
  let r128 = @moodiainfo.probe(
    tse_reader(te2_retire_file(batches=7, last_n=16, tail=0)),
  )
  println("ET TE2-4 128: psi_scan=\{tse_tag(r128, "psi_scan")}")
  assert_eq(tse_tag(r128, "psi_scan"), "truncated", msg="128 个不标")
  let rdup = @moodiainfo.probe(
    tse_reader(te2_retire_file(batches=7, last_n=16, tail=0, dup=true)),
  )
  println(
    "ET TE2-4 dup: psi_scan=\{tse_tag(rdup, "psi_scan")} tracks=\{rdup.tracks.length()}",
  )
  assert_eq(
    tse_tag(rdup, "psi_scan"),
    "truncated",
    msg="重复撤销不计数：仍 128 不标",
  )
  let r129 = @moodiainfo.probe(
    tse_reader(te2_retire_file(batches=7, last_n=16, tail=1)),
  )
  println(
    "ET TE2-4 129: psi_scan=\{tse_tag(r129, "psi_scan")} tracks=\{r129.tracks.length()}",
  )
  assert_eq(
    tse_tag(r129, "psi_scan"),
    "truncated, capped",
    msg="第 129 个（0x190 移除）才标",
  )
}

///|
async test "te2-5）同 PID 仍在另一节目里不算撤回：节目 1 v0 与节目 2 都列 AAC 0x110（歧义、不采）→ 节目 1 v1 撤 0x110、节目 2 仍列 → 0x110 PES 归节目 2 采到 48000/2（未被记撤回）" {
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, te_pat2()),
    tse_psi(
      0x0200,
      0,
      tar_pmt(program=2, version=0, pcr_pid=0x200, streams=[(0x0F, 0x110, b"")]),
    ),
    te2_pmt(0, [(0x0F, 0x110, b""), (0x0F, 0x111, b"")]),
    te2_pmt(1, [(0x0F, 0x111, b"")]),
  ]
  te2_push_pes(pkts, 0x110, te2_aac_pes(), cc0=1)
  let r = @moodiainfo.probe(tse_reader(te2_file(pkts)))
  println(
    "ET TE2-5 0x110=\{te2_a(r, 0x110)} 0x111=\{te2_a(r, 0x111)} tracks=\{r.tracks.length()} psi_scan=\{tse_tag(r, "psi_scan")}",
  )
  assert_eq(
    te2_a(r, 0x110),
    "48000/2",
    msg="仍在节目 2 的映射里 → 不是撤回 → 可采",
  )
  assert_eq(tse_tag(r, "psi_scan"), "")
}

///|
async test "te2-6）短读与 Io（第 129 件）：短读（每次 ≤1000）PSI 不齐继续按窗读到文件尾、不崩、注记与整读同（truncated, capped）；第三读（376 起）抛 Io → 原样抛 ReaderError::Io" {
  let f = te2_retire_file(batches=7, last_n=16, tail=2, m2ts=false)
  let rs : TseShortReader = { data: f, cap: 1000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rs)
  println(
    "ET TE2-6 short calls=\{rs.calls} third=\{rs.log[2].0}:\{rs.log[2].1}:\{rs.log[2].2} tracks=\{r.tracks.length()} psi_scan=\{tse_tag(r, "psi_scan")}",
  )
  assert_true(rs.calls > 3, msg="短读按窗多次读")
  assert_eq(rs.log[2], (376L, 11656, 1000))
  assert_eq(
    tse_tag(r, "psi_scan"),
    "truncated, capped",
    msg="与整读同一份注记（PSI 不齐到文件尾 + 第 129 个 capped）",
  )
  let rd : TseIoReader = { data: f, fail_from: 376L, calls: 0, }
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "ts_slot_epoch fixture: window io error")
    _ => fail("expected Io")
  }
  assert_eq(rd.calls, 3)
}
