///|
// TS 共享音轨未证项补测 — 黑盒（公开 probe，只测不改）。
// 判据：一、共享音轨续列（e4_keep_two(share=true)：1 与 3 都列 0x510）→ v2 只留 3 / 1 改 400 → PMT(3,[510]) + 新 PES → 唯一 510 AAC 轨 48000/2；
//   反转旧保护对登记顺序须交换 v1 完整 PAT 的 entries 次序（登记顺序 = ts.mbt 外层 for fp in layout.programs；换 v0 的 PMT 到达顺序或只换 v2 都不改）——先锁两组 v1 输入顺序确实相反；
//   v2 两节同一 PMT(3) 只移位置（节间 vs 齐后）× 188 / 192：只比最终轨道与参数，读量 / 诊断分别记录不强求相等；s4 两节目都续列只是阳性对照，另补 1 号改 400、3 号仍在的四案（预期 510 有参数）。
//   二、对照一（v2 保留 1、3 → PMT(3) 列 510 可读）；对照二（v2 只留 3 → PMT(3,v1) 只列 310 → 510 absent；PMT(3,v2) 重列 510 + 610 → 510 挂轨参数空 none/none、610 48000/2）。
//   三、ev2b 原三段字节与 CC 独立复刻：r0 / r1 / r2 各自独立用例。
// 510 声明组一律锁 sv_510 = "1/510:aac"（表仍声明 AAC、tvx_hex 无 0x 前缀；参数空否由 tp3_a 另判）。每案先打印再断言、每条独立、保留首败、无轨 absent 与挂轨 none/none 分清。
// 复用 PAT 换版归属用例（epoch4）（e4_keep_two / e4_pat）、epoch4 复核（ev4_pmts / ev4_complete_base / ev4_core）、多节 PAT 换版用例（epoch3）（tp3_a）、
// epoch3 换流补测（tvx_pes / tvx_reqs / tvx_hex）、ts_es_test（tse_reader / tse_cat）、换轨用例（epoch2）（te2_file）、ts_test（tst_null_packet / tst_m2ts）、
// ts_slot_epoch_test（tse_tag）。

///|
/// 逐轨清单：kind/id:codec 宽x高 或 采样率/声道（只比轨道与参数用）
fn sv_tracks(r : @moodiainfo.Report) -> String {
  let mut out = "tracks " + r.tracks.length().to_string()
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        out = out +
          " | v/" +
          tvx_hex(v.id) +
          ":" +
          (match v.codec {
            Some(c) => c
            None => "none"
          }) +
          " " +
          v.width.to_string() +
          "x" +
          v.height.to_string()
      @moodiainfo.Track::Audio(a) =>
        out = out +
          " | a/" +
          tvx_hex(a.id) +
          ":" +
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
          })
      _ => out = out + " | other"
    }
  }
  out
}

///|
/// 0x510 的音频轨：「轨数/510:编码标签」（标签按声明来自 stream_type 0x0F → aac；参数空否由 tp3_a 判）
fn sv_510(r : @moodiainfo.Report) -> String {
  let mut n = 0
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) =>
        if a.id == 0x510 {
          n = n + 1
          out = tvx_hex(a.id) +
            ":" +
            (match a.codec {
              Some(c) => c
              None => "none"
            })
        }
      _ => ()
    }
  }
  n.to_string() + "/" + out
}

///|
/// 读量 + 诊断（分别记录，不参与相等比较）
fn sv_reqs_scan(rd : TseReader, r : @moodiainfo.Report) -> String {
  "reqs=" +
  tvx_reqs(rd) +
  " scan=" +
  tse_tag(r, "psi_scan") +
  " remap=" +
  tse_tag(r, "ts_packet_stats")
}

///|
async test "s1）e4_keep_two(share=true) 底 → 同流 v2 单节只留 3→300 → PMT(3,300,[510]) + 新 PES 510 → 唯一 510 AAC 轨 48000/2，110 无轨，tsid 4660" {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET SV s1 " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x510]) +
    " | " +
    sv_reqs_scan(rd, r),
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
    msg="510 AAC 48000/2；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="110 无轨；实得 " + sv_tracks(r),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "s2）同底 → v2 单节 1 改到 400 且 3→300 → PMT(3,300,[510]) + 新 PES 510 → 唯一 510 AAC 轨 48000/2；110 无轨（1 号换 PID 未重发 PMT）" {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x400), (3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET SV s2 " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x510]) +
    " | " +
    sv_reqs_scan(rd, r),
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
    msg="510 AAC 48000/2；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="110 无轨；实得 " + sv_tracks(r),
  )
}

///|
/// 首表 PMT(3) 先到、PMT(1) 后到（登记顺序由 layout.programs 决定、与此无关——阳性对照）；CC 仍连续
fn sv_keep_two_v0_swapped() -> Array[Bytes] {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    e4_pat(ver=0, sec=0, last=1, entries=[(1, 0x100), (3, 0x300)], cc=0),
    ev4_pmts(3, 0x300, 0, [0x510], cc=0),
    ev4_pmts(1, 0x100, 0, [0x110, 0x510], cc=0),
  ]
  tvx_pes(pk, 0x110)
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=1))
  pk
}

///|
async test "s3）v0 的 PMT(3)/PMT(1) 到达顺序对调（登记顺序不变，阳性对照）→ v2 只留 3 → PMT(3,[510]) + 新 PES 510 → 唯一 510 AAC 轨 48000/2" {
  let pk = sv_keep_two_v0_swapped()
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET SV s3 " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x510]) +
    " | " +
    sv_reqs_scan(rd, r),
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
    msg="510 AAC 48000/2；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="110 无轨；实得 " + sv_tracks(r),
  )
}

///|
/// 反转旧保护对登记顺序：只替换底件最后一包 v1 PAT，entries 改为 [3→300, 1→100]（v0 其余包、PMT 顺序、CC 一致）
fn sv_keep_two_v1_reversed() -> Array[Bytes] {
  let pk = e4_keep_two(share=true)
  ignore(pk.pop())
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(3, 0x300), (1, 0x100)], cc=1))
  pk
}

///|
async test "s3b）反转旧保护对登记顺序（v1 完整 PAT entries [3→300, 1→100]）→ v2 只留 3 → PMT(3,[510]) + 新 PES 510 → 唯一 510 AAC 轨 48000/2；先锁两组 v1 输入顺序相反" {
  let pat_a = e4_pat(
    ver=1,
    sec=0,
    last=0,
    entries=[(1, 0x100), (3, 0x300)],
    cc=1,
  )
  let pat_b = e4_pat(
    ver=1,
    sec=0,
    last=0,
    entries=[(3, 0x300), (1, 0x100)],
    cc=1,
  )
  // TS 头 4 + 指针 1 + 节头 8 → 第一个节目号在 [13..14]、第二个在 [17..18]（24a 首版把第二个节目号错看到 [17]，按夹具布局改正）
  assert_true(pat_a != pat_b, msg="两组 v1 PAT 字节须不同")
  assert_eq(pat_a[14], 1, msg="原序：第一个节目号 1")
  assert_eq(pat_a[18], 3, msg="原序：第二个节目号 3")
  assert_eq(pat_b[14], 3, msg="反序：第一个节目号 3")
  assert_eq(pat_b[18], 1, msg="反序：第二个节目号 1")
  println(
    "ET SV s3b v1 原序首节目=" +
    pat_a[14].to_string() +
    " 次节目=" +
    pat_a[18].to_string() +
    "；反序首节目=" +
    pat_b[14].to_string() +
    " 次节目=" +
    pat_b[18].to_string(),
  )
  let pk = sv_keep_two_v1_reversed()
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET SV s3b " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x510]) +
    " | " +
    sv_reqs_scan(rd, r),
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
    msg="510 AAC 48000/2；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="110 无轨；实得 " + sv_tracks(r),
  )
}

///|
/// v2 两节（s0 → 空包 → s1）且同一 PMT(3,[510]) 只移位置：节间 / 齐后；v2_entries 为两节的节目表
fn sv_two_section(
  v2_s0 : Array[(Int32, Int32)],
  v2_s1 : Array[(Int32, Int32)],
  pmt_between : Bool,
) -> Array[Bytes] {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=1, entries=v2_s0, cc=2))
  pk.push(tst_null_packet())
  if pmt_between {
    pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  }
  pk.push(e4_pat(ver=2, sec=1, last=1, entries=v2_s1, cc=3))
  if !pmt_between {
    pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  }
  tvx_pes(pk, 0x510, cc=0)
  pk
}

///|
async test "s4）阳性对照：v2 两节两节目都续列（s0 只留 3、s1 留 1），PMT(3) 节间 vs 齐后 × 188 / 192 → 四者最终轨道与参数逐字段同，510 48000/2；读量 / 诊断分别记录" {
  let s0 : Array[(Int32, Int32)] = [(3, 0x300)]
  let s1 : Array[(Int32, Int32)] = [(1, 0x100)]
  let b188 = @moodiainfo.probe(
    tse_reader(tse_cat(sv_two_section(s0, s1, true))),
  )
  let b192 = @moodiainfo.probe(
    tse_reader(tst_m2ts(tse_cat(sv_two_section(s0, s1, true)))),
  )
  let a188 = @moodiainfo.probe(
    tse_reader(tse_cat(sv_two_section(s0, s1, false))),
  )
  let a192 = @moodiainfo.probe(
    tse_reader(tst_m2ts(tse_cat(sv_two_section(s0, s1, false)))),
  )
  println(
    "ET SV s4 between-188 " +
    sv_tracks(b188) +
    " | " +
    ev4_core(b188, [0x110, 0x510]),
  )
  println(
    "ET SV s4 between-192 " +
    sv_tracks(b192) +
    " | " +
    ev4_core(b192, [0x110, 0x510]),
  )
  println(
    "ET SV s4 after-188 " +
    sv_tracks(a188) +
    " | " +
    ev4_core(a188, [0x110, 0x510]),
  )
  println(
    "ET SV s4 after-192 " +
    sv_tracks(a192) +
    " | " +
    ev4_core(a192, [0x110, 0x510]),
  )
  assert_eq(
    sv_tracks(b192),
    sv_tracks(b188),
    msg="节间 188 / 192 轨道参数同",
  )
  assert_eq(
    sv_tracks(a192),
    sv_tracks(a188),
    msg="齐后 188 / 192 轨道参数同",
  )
  assert_eq(
    sv_tracks(a188),
    sv_tracks(b188),
    msg="PMT(3) 节间 vs 齐后轨道参数同；节间 " +
      sv_tracks(b188) +
      " 齐后 " +
      sv_tracks(a188),
  )
  assert_eq(
    sv_510(b188),
    "1/510:aac",
    msg="510 恰一轨、声明 AAC；实得 " + sv_tracks(b188),
  )
  assert_eq(
    tp3_a(b188, 0x510),
    "48000/2",
    msg="510 AAC 48000/2；实得 " + sv_tracks(b188),
  )
}

///|
async test "s5）1 号改到 400、3 号仍在（v2 两节：s0 只留 3、s1 留 1→400），PMT(3) 节间 vs 齐后 × 188 / 192 → 预期 510 有参数 48000/2（四案先打印再断言）" {
  let s0 : Array[(Int32, Int32)] = [(3, 0x300)]
  let s1 : Array[(Int32, Int32)] = [(1, 0x400)]
  let b188 = @moodiainfo.probe(
    tse_reader(tse_cat(sv_two_section(s0, s1, true))),
  )
  let b192 = @moodiainfo.probe(
    tse_reader(tst_m2ts(tse_cat(sv_two_section(s0, s1, true)))),
  )
  let a188 = @moodiainfo.probe(
    tse_reader(tse_cat(sv_two_section(s0, s1, false))),
  )
  let a192 = @moodiainfo.probe(
    tse_reader(tst_m2ts(tse_cat(sv_two_section(s0, s1, false)))),
  )
  println(
    "ET SV s5 between-188 " +
    sv_tracks(b188) +
    " | " +
    ev4_core(b188, [0x110, 0x510]),
  )
  println(
    "ET SV s5 between-192 " +
    sv_tracks(b192) +
    " | " +
    ev4_core(b192, [0x110, 0x510]),
  )
  println(
    "ET SV s5 after-188 " +
    sv_tracks(a188) +
    " | " +
    ev4_core(a188, [0x110, 0x510]),
  )
  println(
    "ET SV s5 after-192 " +
    sv_tracks(a192) +
    " | " +
    ev4_core(a192, [0x110, 0x510]),
  )
  assert_eq(
    sv_tracks(b192),
    sv_tracks(b188),
    msg="节间 188 / 192 轨道参数同",
  )
  assert_eq(
    sv_tracks(a192),
    sv_tracks(a188),
    msg="齐后 188 / 192 轨道参数同",
  )
  assert_eq(
    sv_tracks(a188),
    sv_tracks(b188),
    msg="PMT(3) 节间 vs 齐后轨道参数同；节间 " +
      sv_tracks(b188) +
      " 齐后 " +
      sv_tracks(a188),
  )
  assert_eq(
    sv_510(b188),
    "1/510:aac",
    msg="510 恰一轨、声明 AAC；实得 " + sv_tracks(b188),
  )
  assert_eq(
    tp3_a(b188, 0x510),
    "48000/2",
    msg="1 号换 PID 后 3 号仍续列：510 应有参数 48000/2；实得 " +
      sv_tracks(b188),
  )
}

///|
async test "c1）对照一：v2 单节保留 1→100、3→300 原映射 → PMT(3,300,[510]) + PES 510 → 510 可读 48000/2；110 不重采（无新 PMT）" {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 0, [0x510], cc=1))
  tvx_pes(pk, 0x510, cc=0)
  let rd = tse_reader(te2_file(pk))
  let r = @moodiainfo.probe(rd)
  println(
    "ET SV c1 " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x510]) +
    " | " +
    sv_reqs_scan(rd, r),
  )
  assert_eq(
    sv_510(r),
    "1/510:aac",
    msg="510 恰一轨、声明 AAC；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x510),
    "48000/2",
    msg="510 可读；实得 " + sv_tracks(r),
  )
  assert_true(
    tp3_a(r, 0x110) != "48000/2",
    msg="110 没有新 PMT 不得重采；实得 " + sv_tracks(r),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "c2）对照二：v2 只留 3 → PMT(3,v1) 明确仅列 310 → 510 无轨（absent）；再 PMT(3,v2) 重列 510 + 新 610 + 两路 PES → 510 挂轨但 none/none（声明 AAC）、610 48000/2" {
  let pk = e4_keep_two(share=true)
  pk.push(e4_pat(ver=2, sec=0, last=0, entries=[(3, 0x300)], cc=2))
  pk.push(ev4_pmts(3, 0x300, 1, [0x310], cc=1))
  let r0 = @moodiainfo.probe(tse_reader(te2_file(pk.copy())))
  println(
    "ET SV c2 r0 " + sv_tracks(r0) + " | " + ev4_core(r0, [0x110, 0x310, 0x510]),
  )
  pk.push(ev4_pmts(3, 0x300, 2, [0x510, 0x610], cc=2))
  tvx_pes(pk, 0x510, cc=0)
  tvx_pes(pk, 0x610, cc=0)
  let rd = tse_reader(te2_file(pk))
  let r1 = @moodiainfo.probe(rd)
  println(
    "ET SV c2 r1 " +
    sv_tracks(r1) +
    " | " +
    ev4_core(r1, [0x110, 0x310, 0x510, 0x610]) +
    " | " +
    sv_reqs_scan(rd, r1),
  )
  assert_eq(
    tp3_a(r0, 0x510),
    "absent",
    msg="r0：PMT(3,v1) 只列 310 → 510 无轨；实得 " + sv_tracks(r0),
  )
  assert_eq(
    sv_510(r1),
    "1/510:aac",
    msg="r1：510 恰一轨、仍声明 AAC；实得 " + sv_tracks(r1),
  )
  assert_eq(
    tp3_a(r1, 0x510),
    "none/none",
    msg="r1：真撤回后重列的 510 挂轨但参数空；实得 " +
      sv_tracks(r1),
  )
  assert_eq(
    tp3_a(r1, 0x610),
    "48000/2",
    msg="r1：610 48000/2；实得 " + sv_tracks(r1),
  )
  assert_eq(tse_tag(r1, "transport_stream_id"), "4660")
}

///|
/// ev2b 原三段字节与 CC 独立复刻：完整旧表 + v1 s0（只留 3）+ 节间 PMT(7,0x100,[910]) + PES 910 → r0；+ v1 s1（7→100）→ r1；+ 重发 PMT(7) + PES 910 → r2
fn sv_ev2b_prefix() -> Array[Bytes] {
  let pre = ev4_complete_base(with_510=false)
  pre.push(e4_pat(ver=1, sec=0, last=1, entries=[(3, 0x300)], cc=1))
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=1))
  tvx_pes(pre, 0x910, cc=0)
  pre
}

///|
async test "e-r0）ev2b 复刻 r0（节间已发 PMT(7)，未到齐）：旧 110 有效 48000/2、310 48000/2、910 无轨、tsid 4660、truncated" {
  let pre = sv_ev2b_prefix()
  let r = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET SV e-r0 " + sv_tracks(r) + " | " + ev4_core(r, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg="r0 旧 110 有效；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x310),
    "48000/2",
    msg="r0 310 有效；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x910),
    "absent",
    msg="r0 910 无轨；实得 " + sv_tracks(r),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "e-r1）ev2b 复刻 r1（s1 到齐，声明接回，未重发 PMT）：110 无、910 一轨参数空（none/none）、310 仍在、tsid 4660" {
  let pre = sv_ev2b_prefix()
  pre.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  let r = @moodiainfo.probe(tse_reader(te2_file(pre)))
  println(
    "ET SV e-r1 " + sv_tracks(r) + " | " + ev4_core(r, [0x110, 0x310, 0x910]),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="r1 节目号 1 消失 → 110 无轨；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x910),
    "none/none",
    msg="r1 声明到齐 → 910 一轨参数空；实得 " + sv_tracks(r),
  )
  assert_eq(
    r.tracks.length(),
    2,
    msg="r1 恰两轨（310 + 910）；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x310),
    "48000/2",
    msg="r1 310 仍在；实得 " + sv_tracks(r),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "e-r2）ev2b 复刻 r2（r1 之后直接重发 PMT(7) 再给 PES 910 cc=1，中间不塞 PES）：910 48000/2、310 仍在、110 无" {
  let pre = sv_ev2b_prefix()
  pre.push(e4_pat(ver=1, sec=1, last=1, entries=[(7, 0x100)], cc=2))
  pre.push(ev4_pmts(7, 0x100, 0, [0x910], cc=2))
  tvx_pes(pre, 0x910, cc=1)
  let rd = tse_reader(te2_file(pre))
  let r = @moodiainfo.probe(rd)
  println(
    "ET SV e-r2 " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x310, 0x910]) +
    " | " +
    sv_reqs_scan(rd, r),
  )
  assert_eq(
    tp3_a(r, 0x910),
    "48000/2",
    msg="r2 重发 PMT + PES → 910 48000/2；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x310),
    "48000/2",
    msg="r2 310 仍在；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="r2 110 无；实得 " + sv_tracks(r),
  )
}
