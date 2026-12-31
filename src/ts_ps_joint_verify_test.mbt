///|
// TS 换表终态 × PS 首表修复合流后的独立对照 — 黑盒（公开 probe）。
// ① 同一有效 0x1B 表：完整 MPEG-2 实证单包 vs 拆 5+余 → 同样纠错；0x02 同表拆包与相容换版拆包仍拼。
// ② 0x02→0x1B→0x02 中间无同号 PES：阳性 / 阴性 / 完整对照各自独立（阳性 = 首 5B → 1B 表 → 02 表 → 立即完整 720×576 新头 → 唯一 B9；
//    阴性 = 首 5B → 1B 表 → 02 表 → 仅旧余 17B → B9；完整对照 = 首 22B → … → 余 17B → B9 保 320）；小件 ≤ 512 通常只有两读，核实际件长、三元组、psm_switches。
//    撤列再列、同版冲突后换版同理不得拼残头。加扰：j2f 为对照（切回 02 后才送加扰包、1B 表下无 PES → 两次换表、单轨 02 无尺寸、无类型冲突）；
//    j2f2 两份明确顺序（v0 02 表、首包 5 / 22、v1 1B 表、同号加扰 PES、v2 02 表、正常余 17、B9）→ 均应 psm_switches 2、type_conflict 1、0 轨；跨 ID 不得借头；保类型冲突旧语义。
// ③ TS（ts_es.mbt：双映射 510 最初从不建槽，唯一映射 + 新 PES 才 48000/2，全撤则 absent；换版节目的旧槽因版本不符留池、新 PES 不复采 none/none；ts_report 逐节目推轨 → 共享时同 PID 两条声明均空）：
//    已齐旧表两节目共享 510 + 旧 PES → 新 tsid 三节 PAT ver=1 按 sec=2,0,1（每节 last=2、cc 1,2,3）：齐后新 tsid 生效、新流新 PID 710 独立阳性、新流 510 空且不借旧参数；
//    缺最后一节 / 实际切掉最后一节所在包关键字节 → 只沿用完整旧表（110 / 310 保参、两条 510 均空）、truncated、核真实读序；188 与 192 同序；同版三节（ver=0）作反对照（bad_sections、不换表，见 tv2）。
//    PMT 换版撤列三步快照：基线（共享两条 510 均空）→ 一方撤后无新 PES → 补合法新 PES（510 唯一映射恢复 48000/2；换版的 310 / 110 版本不符 none/none）；全撤 → 510 absent。
// 每案独立、先打印再断言、失败各自独立；不改产品、按实得照报。
// 复用同包 MPG 混合回归（fx_track / fx_head / fx_reads / FxCutReader / fx_cut_reads）、MPEG-1/2 形混合回归（pmv_psm / pmv_facts）、
// ps_test（pst_pack / pst_sys / pst_sys_entries_a / pst_hex / pst_reader）、ps_video_test（psv_pes_e0 / psv_pes_vid）、
// PAT 换版归属用例（epoch4）（e4_pat）、epoch4 复核（ev4_pmts / ev4_core）、多节 PAT 换版用例（epoch3）（tp3_a）、epoch5 共享音轨补测（sv_tracks）、
// ts_slot_epoch_test（tse_reader / TseShortReader / tse_tag）、ts_test（tst_m2ts）、ts_es_test（tse_cat）。

///|
/// E0 轨的语言（none / 实际）
fn jv_lang(r : @moodiainfo.Report) -> String {
  let mut out = "unset"
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0xE0 {
          out = match v.language {
            Some(l) => l
            None => "none"
          }
        }
      _ => ()
    }
  }
  out
}

///|
/// 小件（≤ 512）读量：恰两读 0:16:16 与 0:件长:件长
fn jv_two_reads(rd : TseShortReader, flen : Int32) -> Unit raise {
  assert_true(flen <= 512, msg="小件前提；件长 " + flen.to_string())
  assert_eq(rd.log.length(), 2, msg="恰两读；实得 " + fx_reads(rd))
  assert_eq(
    rd.log[0],
    (0L, 16, 16),
    msg="首读嗅探；实得 " + fx_reads(rd),
  )
  assert_eq(
    rd.log[1],
    (0L, flen, flen),
    msg="次读整件；实得 " + fx_reads(rd),
  )
}

///|
/// 某音频 PID 的全部轨参数（逐轨 "采样率/声道" 用 | 连；无轨则 absent）
fn jv_pid_params(r : @moodiainfo.Report, pid : Int32) -> String {
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(v) =>
        if v.id == pid {
          let a = match v.sample_rate {
            Some(x) => x.to_string()
            None => "none"
          }
          let b = match v.channels {
            Some(x) => x.to_string()
            None => "none"
          }
          out = out + (if out == "" { "" } else { "|" }) + a + "/" + b
        }
      _ => ()
    }
  }
  if out == "" {
    "absent"
  } else {
    out
  }
}

///|
/// PS 底：pack + sys + PSM v0（0x02→E0）
fn jv_base() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(0x02, 0xE0)])
}

///|
/// 两次换表：v1（0x1B→E0）→ v2（0x02→E0）
fn jv_two_switches(f : Bytes) -> Bytes {
  f +
  pmv_psm(version=1, entries=[(0x1B, 0xE0)]) +
  pmv_psm(version=2, entries=[(0x02, 0xE0)])
}

///|
async test "j1a）同一有效 0x1B→E0：完整 MPEG-2 实证单包 vs 拆 5+余 → 同样纠错：单 E0 mpeg2video 320x240、来源实证、不报 h264、语言 none" {
  let hdr = fx_head(320, 240)
  let base = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)])
  let f1 = base + psv_pes_e0(hdr, pts_dts=true) + pst_hex("000001B9")
  let f2 = base +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let rd1 : TseShortReader = { data: f1, cap: 1000000, calls: 0, log: [], }
  let rd2 : TseShortReader = { data: f2, cap: 1000000, calls: 0, log: [], }
  let r1 = @moodiainfo.probe(rd1)
  let r2 = @moodiainfo.probe(rd2)
  println(
    "ET JV j1a single len=" +
    f1.length().to_string() +
    " " +
    fx_track(r1, 0xE0) +
    " lang=" +
    jv_lang(r1) +
    " " +
    fx_reads(rd1) +
    " | " +
    pmv_facts(r1),
  )
  println(
    "ET JV j1a split len=" +
    f2.length().to_string() +
    " " +
    fx_track(r2, 0xE0) +
    " lang=" +
    jv_lang(r2) +
    " " +
    fx_reads(rd2) +
    " | " +
    pmv_facts(r2),
  )
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="单包实证纠错；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="拆包同样纠错；实得 " + fx_track(r2, 0xE0),
  )
  assert_eq(jv_lang(r1), "none", msg="冲突声明下语言留空")
  assert_eq(jv_lang(r2), "none", msg="冲突声明下语言留空")
  assert_true(
    !pmv_facts(r1).contains("h264") && !pmv_facts(r2).contains("h264"),
    msg="不得报 h264",
  )
  jv_two_reads(rd1, f1.length())
  jv_two_reads(rd2, f2.length())
}

///|
async test "j1b）0x02 同表拆 5+余、相容换版（v0 0x02 → v1 0x02）拆 5+余 → 仍拼齐：mpeg2video 320x240、cid 保映射 stream_type 0x02" {
  let hdr = fx_head(320, 240)
  let f1 = jv_base() +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let f2 = jv_base() +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println("ET JV j1b same-table " + fx_track(r1, 0xE0) + " | " + pmv_facts(r1))
  println(
    "ET JV j1b version-switch " + fx_track(r2, 0xE0) + " | " + pmv_facts(r2),
  )
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="同表拆包拼齐；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="相容换版拆包拼齐；实得 " + fx_track(r2, 0xE0),
  )
  assert_true(
    pmv_facts(r2).contains("psm_switches 1"),
    msg="换版一次；实得 " + pmv_facts(r2),
  )
}

///|
async test "j2a）阳性：首 5B（0x02 下）→ 1B 表 → 02 表 → 立即完整 720×576 新头 → 唯一 B9 → 必须 720×576；两读、psm_switches 2、无 type_conflict" {
  let hdr = fx_head(320, 240)
  let f = jv_two_switches(
      jv_base() + psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true),
    ) +
    psv_pes_e0(fx_head(720, 576), pts_dts=true) +
    pst_hex("000001B9")
  let rd : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET JV j2a positive len=" +
    f.length().to_string() +
    " " +
    fx_track(r, 0xE0) +
    " " +
    fx_reads(rd) +
    " | " +
    pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 720x576 cid=stream_type 0x02",
    msg="阳性必须得 720×576；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    pmv_facts(r).contains("psm_switches 2"),
    msg="两次切换；实得 " + pmv_facts(r),
  )
  assert_true(
    !pmv_facts(r).contains("type_conflict"),
    msg="只登记 0x02、无类型冲突；实得 " + pmv_facts(r),
  )
  jv_two_reads(rd, f.length())
}

///|
async test "j2b）阴性：首 5B（0x02 下）→ 1B 表 → 02 表 → 仅旧余 17B → B9 → 不得误拼 0x0；两读、psm_switches 2、无 type_conflict" {
  let hdr = fx_head(320, 240)
  let f = jv_two_switches(
      jv_base() + psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true),
    ) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let rd : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET JV j2b negative len=" +
    f.length().to_string() +
    " " +
    fx_track(r, 0xE0) +
    " " +
    fx_reads(rd) +
    " | " +
    pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="跨不相容切换的首尾不得拼出尺寸；实得 " +
      fx_track(r, 0xE0),
  )
  assert_true(
    pmv_facts(r).contains("psm_switches 2"),
    msg="两次切换；实得 " + pmv_facts(r),
  )
  assert_true(
    !pmv_facts(r).contains("type_conflict"),
    msg="只登记 0x02、无类型冲突；实得 " + pmv_facts(r),
  )
  jv_two_reads(rd, f.length())
}

///|
async test "j2c）完整对照：首 22B（0x02 下已齐）→ 1B 表 → 02 表 → 余 17B → B9 → 保 320x240；psm_switches 2" {
  let hdr = fx_head(320, 240)
  let f = jv_two_switches(jv_base() + psv_pes_e0(hdr, pts_dts=true)) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET JV j2c full-control " + fx_track(r, 0xE0) + " | " + pmv_facts(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="齐前完整头保留 320；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    pmv_facts(r).contains("psm_switches 2"),
    msg="两次切换；实得 " + pmv_facts(r),
  )
}

///|
async test "j2d）撤列再列（v0 0x02→E0，v1 只列 C00，v2 再列 0x02→E0），中间无 PES：首 5B + 末表下余 → 不得拼出尺寸 → 0x0" {
  let hdr = fx_head(320, 240)
  let f = jv_base() +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x03, 0xC0)]) +
    pmv_psm(version=2, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET JV j2d withdraw-relist " + fx_track(r, 0xE0) + " | " + pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="撤列再列后不得拼残头；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "j2e）同版冲突后换版（v0 0x02→E0；v0 不同内容 → 冲突作废；v1 0x02→E0），中间无 PES：首 5B + 末表下余 → 不得拼出尺寸 → 0x0、psm_conflict 诊断" {
  let hdr = fx_head(320, 240)
  let f = jv_base() +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=0, entries=[(0x02, 0xE0), (0x03, 0xC0)]) +
    pmv_psm(version=1, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET JV j2e conflict-then-switch " + fx_track(r, 0xE0) + " | " + pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="同版冲突后换版不得拼残头；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    pmv_facts(r).contains("psm_conflict"),
    msg="同版冲突有诊断；实得 " + pmv_facts(r),
  )
}

///|
/// 对照（按实得口径登记）：首 5B / 首 22B（0x02 下）→ 1B 表 → 02 表（1B 表下无 PES）→ 加扰余 17B → 两次换表、单轨 02 无尺寸、无类型冲突
async test "j2f）对照：切回 02 后才送加扰包、1B 表下无 PES → psm_switches 2、单轨 0x02 无尺寸 0x0、无 type_conflict" {
  let hdr = fx_head(320, 240)
  let mk = fn(head : Bytes) -> Bytes {
    jv_two_switches(jv_base() + psv_pes_e0(head, pts_dts=true)) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true, scramble=1) +
    pst_hex("000001B9")
  }
  let r5 = @moodiainfo.probe(pst_reader(mk(hdr[0:5].to_owned())))
  let r22 = @moodiainfo.probe(pst_reader(mk(hdr)))
  println(
    "ET JV j2f scrambled-after-switch head5 " +
    fx_track(r5, 0xE0) +
    " | " +
    pmv_facts(r5),
  )
  println(
    "ET JV j2f scrambled-after-switch head22 " +
    fx_track(r22, 0xE0) +
    " | " +
    pmv_facts(r22),
  )
  assert_eq(
    fx_track(r5, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="head5 对照；实得 " + fx_track(r5, 0xE0),
  )
  assert_eq(
    fx_track(r22, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="head22 对照（已得尺寸被加扰撤回）；实得 " +
      fx_track(r22, 0xE0),
  )
  assert_true(
    pmv_facts(r5).contains("psm_switches 2") &&
    pmv_facts(r22).contains("psm_switches 2"),
    msg="两次切换",
  )
  assert_true(
    !pmv_facts(r5).contains("type_conflict") &&
    !pmv_facts(r22).contains("type_conflict"),
    msg="无类型冲突",
  )
}

///|
async test "j2f2）明确顺序两份：v0 02 表、首包 5 / 22、v1 1B 表、同号加扰 PES、v2 02 表、正常余 17、B9 → 均 psm_switches 2、type_conflict 1、0 轨" {
  let hdr = fx_head(320, 240)
  let mk = fn(head : Bytes) -> Bytes {
    jv_base() +
    psv_pes_e0(head, pts_dts=true) +
    pmv_psm(version=1, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true, scramble=1) +
    pmv_psm(version=2, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  }
  let r5 = @moodiainfo.probe(pst_reader(mk(hdr[0:5].to_owned())))
  let r22 = @moodiainfo.probe(pst_reader(mk(hdr)))
  println("ET JV j2f2 head5 " + fx_track(r5, 0xE0) + " | " + pmv_facts(r5))
  println("ET JV j2f2 head22 " + fx_track(r22, 0xE0) + " | " + pmv_facts(r22))
  assert_true(
    pmv_facts(r5).contains("psm_switches 2"),
    msg="head5 两次切换；实得 " + pmv_facts(r5),
  )
  assert_true(
    pmv_facts(r5).contains("type_conflict 1"),
    msg="head5 类型冲突 1；实得 " + pmv_facts(r5),
  )
  assert_eq(
    r5.tracks.length(),
    0,
    msg="head5 类型冲突无轨；实得 " + pmv_facts(r5),
  )
  assert_true(
    pmv_facts(r22).contains("psm_switches 2"),
    msg="head22 两次切换；实得 " + pmv_facts(r22),
  )
  assert_true(
    pmv_facts(r22).contains("type_conflict 1"),
    msg="head22 类型冲突 1；实得 " + pmv_facts(r22),
  )
  assert_eq(
    r22.tracks.length(),
    0,
    msg="head22 类型冲突无轨；实得 " + pmv_facts(r22),
  )
}

///|
async test "j2g）跨 ID 不得借头（E0 给 5 字节、E2 给余，同表 0x02）→ E0 / E2 都 0x0；拼接中同表加扰 → 0x0" {
  let hdr = fx_head(320, 240)
  let f1 = jv_base() +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true, scramble=1) +
    pst_hex("000001B9")
  let f2 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0), (0x02, 0xE2)]) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_vid("E2", hdr[5:].to_owned()) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println(
    "ET JV j2g scrambled-tail " + fx_track(r1, 0xE0) + " | " + pmv_facts(r1),
  )
  println(
    "ET JV j2g cross-id " +
    fx_track(r2, 0xE0) +
    " / " +
    fx_track(r2, 0xE2) +
    " | " +
    pmv_facts(r2),
  )
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="拼接中加扰不采；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="E0 不借 E2 的余；实得 " + fx_track(r2, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE2),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="E2 不借 E0 的头；实得 " + fx_track(r2, 0xE2),
  )
}

///|
async test "j2h）保类型冲突旧语义：同一 E0 在两版下各见 PES（v0 0x02 完整头、v1 0x1B 普通 PES）→ 类型多变不出轨、type_conflict 诊断" {
  let f = jv_base() +
    psv_pes_e0(fx_head(320, 240), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(pst_hex("0000010000FF1234"), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET JV j2h type-conflict " + fx_track(r, 0xE0) + " | " + pmv_facts(r))
  assert_eq(
    r.tracks.length(),
    0,
    msg="类型多变不出轨；实得 " + pmv_facts(r),
  )
  assert_true(
    pmv_facts(r).contains("type_conflict"),
    msg="类型冲突诊断；实得 " + pmv_facts(r),
  )
}

///|
/// TS 旧表底：PAT v0 tsid 4660 [(1,100),(3,300)] + PMT(1)=[110,510] + PMT(3)=[310,510] + PES 110 / 310 / 510（cc 0）
fn jv_ts_old() -> Array[Bytes] {
  let pk : Array[Bytes] = [
    e4_pat(ver=0, sec=0, last=0, entries=[(1, 0x100), (3, 0x300)], cc=0),
    ev4_pmts(1, 0x100, 0, [0x110, 0x510], cc=0),
    ev4_pmts(3, 0x300, 0, [0x310, 0x510], cc=0),
  ]
  tvx_pes(pk, 0x110, cc=0)
  tvx_pes(pk, 0x310, cc=0)
  tvx_pes(pk, 0x510, cc=0)
  pk
}

///|
/// 新 tsid 三节 PAT（ver 由调用方给）：sec=2,0,1（每节 last=2、cc 顺增 1,2,3）→ 包序：sec2、sec0、sec1 在末
fn jv_ts_new_pat(pk : Array[Bytes], ver : Int32, with_last : Bool) -> Unit {
  pk.push(e4_pat(ver~, sec=2, last=2, entries=[(3, 0x300)], cc=1, tsid=0x5678))
  pk.push(e4_pat(ver~, sec=0, last=2, entries=[(1, 0x100)], cc=2, tsid=0x5678))
  if with_last {
    pk.push(
      e4_pat(ver~, sec=1, last=2, entries=[(2, 0x200)], cc=3, tsid=0x5678),
    )
  }
}

///|
/// 新流（tsid 22136）的 PMT（ver=1）与新 PID：PMT(1,100)=[710] + PES 710；PMT(3,300)=[510]（无新 PES）
fn jv_ts_new_streams(pk : Array[Bytes]) -> Unit {
  pk.push(ev4_pmts(1, 0x100, 1, [0x710], cc=1))
  pk.push(ev4_pmts(3, 0x300, 1, [0x510], cc=1))
  tvx_pes(pk, 0x710, cc=0)
}

///|
async test "j3a）三节目混合换址：v1 撤 3、1 改址 400 → 110 / 310 撤回、210 保 48000/2、新 410 可读；tsid 4660" {
  let pk : Array[Bytes] = [
    e4_pat(
      ver=0,
      sec=0,
      last=0,
      entries=[(1, 0x100), (2, 0x200), (3, 0x300)],
      cc=0,
    ),
    ev4_pmts(1, 0x100, 0, [0x110], cc=0),
    ev4_pmts(2, 0x200, 0, [0x210], cc=0),
    ev4_pmts(3, 0x300, 0, [0x310], cc=0),
  ]
  tvx_pes(pk, 0x110, cc=0)
  tvx_pes(pk, 0x210, cc=0)
  tvx_pes(pk, 0x310, cc=0)
  pk.push(e4_pat(ver=1, sec=0, last=0, entries=[(1, 0x400), (2, 0x200)], cc=1))
  pk.push(ev4_pmts(1, 0x400, 0, [0x410], cc=0))
  tvx_pes(pk, 0x410, cc=0)
  let r = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET JV j3a " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x210, 0x310, 0x410]),
  )
  assert_eq(
    r.tracks.length(),
    2,
    msg="恰两轨（210 + 410）；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg="1 改址 → 110 撤回；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x310),
    "absent",
    msg="3 撤列 → 310 撤回；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x210),
    "48000/2",
    msg="相邻 210 不受影响；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x410),
    "48000/2",
    msg="改址后的 410 可读、不借 110 参数；实得 " + sv_tracks(r),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660")
}

///|
async test "j3b）三步快照：基线（共享 510 两条声明均空）→ PMT(3) 换版撤 510、无新 PES → 补合法新 PES（310 cc1、510 cc1）→ 510 唯一映射恢复 48000/2、310 版本不符 none/none、110 保 48000/2" {
  let pk = jv_ts_old()
  let r0 = @moodiainfo.probe(tse_reader(te2_file(pk.copy())))
  println(
    "ET JV j3b step0-shared " +
    sv_tracks(r0) +
    " | " +
    ev4_core(r0, [0x110, 0x310, 0x510]),
  )
  pk.push(ev4_pmts(3, 0x300, 1, [0x310], cc=1))
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pk.copy())))
  println(
    "ET JV j3b step1-one-withdrawn-no-pes " +
    sv_tracks(r1) +
    " | " +
    ev4_core(r1, [0x110, 0x310, 0x510]),
  )
  tvx_pes(pk, 0x310, cc=1)
  tvx_pes(pk, 0x510, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET JV j3b step2-new-pes " +
    sv_tracks(r2) +
    " | " +
    ev4_core(r2, [0x110, 0x310, 0x510]),
  )
  assert_eq(tp3_a(r0, 0x110), "48000/2", msg="基线 110")
  assert_eq(tp3_a(r0, 0x310), "48000/2", msg="基线 310")
  assert_eq(
    jv_pid_params(r0, 0x510),
    "none/none|none/none",
    msg="基线：共享时同 PID 两条声明均空；实得 " +
      jv_pid_params(r0, 0x510),
  )
  assert_eq(
    jv_pid_params(r1, 0x510),
    "none/none",
    msg="一方撤后无新 PES：只剩一条声明、仍空；实得 " +
      jv_pid_params(r1, 0x510),
  )
  assert_eq(
    tp3_a(r1, 0x310),
    "none/none",
    msg="一方撤后：310 旧槽因 3 换版失效、无新 PES → 空；实得 " +
      sv_tracks(r1),
  )
  assert_eq(
    tp3_a(r2, 0x510),
    "48000/2",
    msg="唯一映射 + 新 PES → 510 恢复 48000/2（非永久禁采）；实得 " +
      sv_tracks(r2),
  )
  assert_eq(
    tp3_a(r2, 0x310),
    "none/none",
    msg="310 换版后新 PES 也不复采（版本不符留池）；实得 " +
      sv_tracks(r2),
  )
  assert_eq(
    tp3_a(r2, 0x110),
    "48000/2",
    msg="110 未换版、保参；实得 " + sv_tracks(r2),
  )
}

///|
async test "j3c）全撤：PMT(3)、PMT(1) 都换版撤 510、无新 PES → 510 absent（全撤则 absent）；补 PES 510（无持有者）→ 仍 absent；110 / 310 换版后新 PES 仍 none/none" {
  let pk = jv_ts_old()
  pk.push(ev4_pmts(3, 0x300, 1, [0x310], cc=1))
  pk.push(ev4_pmts(1, 0x100, 1, [0x110], cc=1))
  let r1 = @moodiainfo.probe(tse_reader(te2_file(pk.copy())))
  println(
    "ET JV j3c step1-all-withdrawn-no-pes " +
    sv_tracks(r1) +
    " | " +
    ev4_core(r1, [0x110, 0x310, 0x510]),
  )
  tvx_pes(pk, 0x110, cc=1)
  tvx_pes(pk, 0x310, cc=1)
  tvx_pes(pk, 0x510, cc=1)
  let r2 = @moodiainfo.probe(tse_reader(te2_file(pk)))
  println(
    "ET JV j3c step2-new-pes " +
    sv_tracks(r2) +
    " | " +
    ev4_core(r2, [0x110, 0x310, 0x510]),
  )
  assert_eq(
    jv_pid_params(r1, 0x510),
    "absent",
    msg="全撤后无新 PES：无任何持有者声明 → 510 absent（口径：全撤则 absent；初版误写一条声明空，31a 留档）；实得 " +
      jv_pid_params(r1, 0x510),
  )
  assert_eq(
    tp3_a(r2, 0x510),
    "absent",
    msg="全撤 + 无持有者的 PES → 510 absent、不借参数；实得 " +
      sv_tracks(r2),
  )
  assert_eq(
    tp3_a(r2, 0x110),
    "none/none",
    msg="110 换版后新 PES 仍不复采；实得 " + sv_tracks(r2),
  )
  assert_eq(
    tp3_a(r2, 0x310),
    "none/none",
    msg="310 换版后新 PES 仍不复采；实得 " + sv_tracks(r2),
  )
}

///|
/// 三节 PAT（ver=1）齐：188 与 192 → 新 tsid 22136 生效、新流新 PID 710 独立阳性、新流 510 空且不借旧共享参数、旧 110 / 310 不再出
async fn jv_three_section_complete(stride192 : Bool, tag : String) -> Unit {
  let pk = jv_ts_old()
  jv_ts_new_pat(pk, 1, true)
  jv_ts_new_streams(pk)
  let f = if stride192 {
    tst_m2ts(tse_cat(pk.copy()))
  } else {
    tse_cat(pk.copy())
  }
  let r = @moodiainfo.probe(tse_reader(f))
  println(
    "ET JV " +
    tag +
    " len=" +
    f.length().to_string() +
    " " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x310, 0x510, 0x710]),
  )
  assert_eq(
    tse_tag(r, "transport_stream_id"),
    "22136",
    msg=tag + " 新 tsid 生效；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x710),
    "48000/2",
    msg=tag + " 新流新 PID 710 独立阳性；实得 " + sv_tracks(r),
  )
  assert_eq(
    jv_pid_params(r, 0x510),
    "none/none",
    msg=tag +
      " 新流列 510 无新 PES → 空、不借旧流；实得 " +
      jv_pid_params(r, 0x510),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "absent",
    msg=tag + " 旧流 110 不再出；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x310),
    "absent",
    msg=tag + " 旧流 310 不再出；实得 " + sv_tracks(r),
  )
}

///|
async test "j3d）三节 PAT 齐（ver=1）→ 新 tsid 生效：188 形" {
  jv_three_section_complete(false, "j3d-188")
}

///|
async test "j3e）三节 PAT 齐（ver=1）→ 新 tsid 生效：192 形（同序）" {
  jv_three_section_complete(true, "j3e-192")
}

///|
/// 缺最后一节 / 切掉最后一节所在包关键字节（ver=1）：只沿用完整旧表（tsid 4660、110 / 310 保参、两条 510 均空）、锁 truncated；188 与 192
async fn jv_three_section_incomplete(
  stride192 : Bool,
  cut : Bool,
  tag : String,
) -> Unit {
  let pk = jv_ts_old()
  // cut=true：最后一节（sec=1）在第 9 包（旧表 6 包 + sec2 + sec0 之后），切在该包负载内；cut=false：最后一节根本没到
  jv_ts_new_pat(pk, 1, cut)
  let stride = if stride192 { 192 } else { 188 }
  let f = if stride192 {
    tst_m2ts(tse_cat(pk.copy()))
  } else {
    tse_cat(pk.copy())
  }
  let cut_at = if cut { 8 * stride + 100 } else { f.length() }
  let rd : FxCutReader = {
    data: f,
    cut_at: cut_at.to_int64(),
    calls: 0,
    log: [],
  }
  let r = @moodiainfo.probe(rd)
  println(
    "ET JV " +
    tag +
    " len=" +
    f.length().to_string() +
    " cut_at=" +
    cut_at.to_string() +
    " " +
    fx_cut_reads(rd) +
    " | " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x310, 0x510]),
  )
  assert_eq(
    tse_tag(r, "transport_stream_id"),
    "4660",
    msg=tag + " 只沿用完整旧表 tsid；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x110),
    "48000/2",
    msg=tag + " 旧 110 保参；实得 " + sv_tracks(r),
  )
  assert_eq(
    tp3_a(r, 0x310),
    "48000/2",
    msg=tag + " 旧 310 保参；实得 " + sv_tracks(r),
  )
  assert_eq(
    jv_pid_params(r, 0x510),
    "none/none|none/none",
    msg=tag + " 两条 510 均空；实得 " + jv_pid_params(r, 0x510),
  )
  assert_true(
    tse_tag(r, "psi_scan").contains("truncated"),
    msg=tag + " 锁 truncated；实得 scan=" + tse_tag(r, "psi_scan"),
  )
  if cut {
    // 真实读序：最后一次读实际少给，且 at + got == cut_at
    let last = rd.log[rd.log.length() - 1]
    assert_true(
      last.2 < last.1,
      msg=tag + " 末读实际少给；实得 " + fx_cut_reads(rd),
    )
    assert_eq(
      last.0 + last.2.to_int64(),
      cut_at.to_int64(),
      msg=tag + " 末读止于切点；实得 " + fx_cut_reads(rd),
    )
  }
}

///|
async test "j3f）缺最后一节：只沿用完整旧表、truncated；188 形" {
  jv_three_section_incomplete(false, false, "j3f-188")
}

///|
async test "j3g）缺最后一节：只沿用完整旧表、truncated；192 形" {
  jv_three_section_incomplete(true, false, "j3g-192")
}

///|
async test "j3h）切掉最后一节所在包关键字节：只沿用完整旧表、truncated、末读实际少给止于切点；188 形" {
  jv_three_section_incomplete(false, true, "j3h-188")
}

///|
async test "j3i）切掉最后一节所在包关键字节：只沿用完整旧表、truncated、末读实际少给止于切点；192 形" {
  jv_three_section_incomplete(true, true, "j3i-192")
}

///|
async test "j3k）反对照：三节 PAT 与旧表同版（ver=0）不同内容 → 按旧约定 bad_sections、不换表：tsid 4660、110 / 310 保参、两条 510 均；188 形" {
  let pk = jv_ts_old()
  jv_ts_new_pat(pk, 0, true)
  let r = @moodiainfo.probe(tse_reader(tse_cat(pk.copy())))
  println(
    "ET JV j3k same-version " +
    sv_tracks(r) +
    " | " +
    ev4_core(r, [0x110, 0x310, 0x510]),
  )
  assert_true(
    tse_tag(r, "psi_scan").contains("bad_sections"),
    msg="同版不同内容 → bad_sections；实得 scan=" +
      tse_tag(r, "psi_scan"),
  )
  assert_eq(tse_tag(r, "transport_stream_id"), "4660", msg="不换表")
  assert_eq(tp3_a(r, 0x110), "48000/2", msg="110 保参")
  assert_eq(tp3_a(r, 0x310), "48000/2", msg="310 保参")
  assert_eq(
    jv_pid_params(r, 0x510),
    "none/none|none/none",
    msg="两条 510 均空；实得 " + jv_pid_params(r, 0x510),
  )
}
