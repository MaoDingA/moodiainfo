///|
// ps_mixed_switch_test.mbt — 黑盒（公开 probe）：MPG 残头跨表切换修订的新增回归。
// sw1 同一有效 0x1B 映射内、不同视频 ID E2、720×576 拆 5+余 → 与单包同结果；sw2 拆在扩展内（16+6）→ 320x240；
// sw3 同表重发不隔断；sw4 非当前 / 坏 CRC 表不算有效切换、不隔断；sw5 撤列 / 同版冲突后立即给完整新头 720×576 → 可读；
// sw6 加扰时机（残头被同表加扰撤回后再给完整头仍放弃；相容 0x02 连续换版拆包仍拼）；sw7 跨窗与读量；sw8 含实际语言 ita 的相容 / 冲突 / 撤列再列。
// 每案独立、先打印再断言、逐字段（轨数 / 编码 / 宽高 / 来源 / 语言 / 诊断 / 读序）；不改产品、不按实得倒填。
// 复用同包 MPG 混合回归（fx_track / fx_head / fx_reads / TseShortReader 来自 ts_slot_epoch_test）、MPEG-1/2 形混合回归（pmv_psm / pmv_facts / pmv_reqs）、
// ps_mixed_proof_test（pp_bad_crc）、ps_test（pst_pack / pst_sys / pst_sys_entries_a / pst_pes / pst_hex / pst_reader / pst_psm_not_current）、
// ps_video_test（psv_pes_e0 / psv_pes_vid）、ts_epoch_test（te_section）。

///|
/// 带一条 ES 的 PSM：类型 / 流 ID / 版本 + ISO 639 语言描述符（0x0A len 4 = 三字母 + audio_type 0，描述符 6 字节；沿 pst_psm_lang 的字节布局），CRC 由 te_section 补
fn sw_psm_lang(ver : Int32, stype : Int32, sid : Int32, code : Bytes) -> Bytes {
  let es_len : Int32 = 10
  let len : Int32 = 10 + es_len
  let fields : Array[Int32] = [
    (len >> 8).to_int(),
    (len & 0xFF).to_int(),
    (0xE0 | (ver & 0x1F)).to_int(),
    0xFF,
    0,
    0,
    0,
    es_len.to_int(),
    stype.to_int(),
    sid.to_int(),
    0,
    6,
    0x0A,
    4,
    code[0].to_int(),
    code[1].to_int(),
    code[2].to_int(),
    0,
  ]
  let mut body = pst_hex("000001BC")
  for b in fields {
    body = body + Bytes::from_array([b.to_byte()])
  }
  te_section(body)
}

///|
/// 某视频 ID 的语言（none / 实际三字母）
fn sw_lang(r : @moodiainfo.Report, sid : Int32) -> String {
  let mut out = "unset"
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == sid {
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
fn sw_base(psm : Bytes) -> Bytes {
  pst_pack("000103", 0) + pst_sys(pst_sys_entries_a()) + psm
}

///|
async test "sw1）同一有效 0x1B→E2 表内：720×576 完整头拆 5+余 与单包同结果 → 单 E2 mpeg2video 720x576、来源实证、语言 none" {
  let hdr = fx_head(720, 576)
  let t = pmv_psm(version=0, entries=[(0x1B, 0xE2)])
  let f1 = sw_base(t) + psv_pes_vid("E2", hdr) + pst_hex("000001B9")
  let f2 = sw_base(t) +
    psv_pes_vid("E2", hdr[0:5].to_owned()) +
    psv_pes_vid("E2", hdr[5:].to_owned()) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println(
    "ET SW sw1 single " +
    fx_track(r1, 0xE2) +
    " lang=" +
    sw_lang(r1, 0xE2) +
    " | " +
    pmv_facts(r1),
  )
  println(
    "ET SW sw1 split " +
    fx_track(r2, 0xE2) +
    " lang=" +
    sw_lang(r2, 0xE2) +
    " | " +
    pmv_facts(r2),
  )
  assert_eq(
    fx_track(r1, 0xE2),
    "1/mpeg2video 720x576 cid=stream_id 0xE2, sequence_extension identifier 1",
    msg="单包；实得 " + fx_track(r1, 0xE2),
  )
  assert_eq(
    fx_track(r2, 0xE2),
    "1/mpeg2video 720x576 cid=stream_id 0xE2, sequence_extension identifier 1",
    msg="同表拆包同结果；实得 " + fx_track(r2, 0xE2),
  )
  assert_eq(r2.tracks.length(), 1, msg="单轨")
  assert_eq(sw_lang(r2, 0xE2), "none", msg="冲突声明下语言留空")
}

///|
async test "sw2）0x02→E0 拆在扩展内（序列头 12 + 扩展前 4 | 扩展余 6）→ 320x240、cid 保映射" {
  let hdr = fx_head(320, 240)
  let f = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(hdr[0:16].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[16:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET SW sw2 split-in-ext " + fx_track(r, 0xE0) + " | " + pmv_facts(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="拆在扩展内拼齐；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "sw3）同表重发（v0 0x02→E0 同内容两次，首尾分在两包）→ 不隔断：320x240；无 psm_conflict / psm_switches" {
  let hdr = fx_head(320, 240)
  let t = pmv_psm(version=0, entries=[(0x02, 0xE0)])
  let f = sw_base(t) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    t +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET SW sw3 same-table-resend " + fx_track(r, 0xE0) + " | " + pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="同表重发不隔断；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_conflict") &&
    !pmv_facts(r).contains("psm_switches"),
    msg="无冲突无换版；实得 " + pmv_facts(r),
  )
}

///|
async test "sw4）非当前表 / 坏 CRC 表不算有效切换、不隔断：v0 0x02 首 5B → 非当前表（或坏 CRC 的 v1 0x1B）→ 余 → 320x240；诊断分别 psm_not_current / bad_crc" {
  let hdr = fx_head(320, 240)
  let f1 = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pst_psm_not_current() +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let f2 = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pp_bad_crc(pmv_psm(version=1, entries=[(0x1B, 0xE0)])) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println("ET SW sw4 not-current " + fx_track(r1, 0xE0) + " | " + pmv_facts(r1))
  println("ET SW sw4 bad-crc " + fx_track(r2, 0xE0) + " | " + pmv_facts(r2))
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="非当前表不隔断；实得 " + fx_track(r1, 0xE0),
  )
  assert_true(
    pmv_facts(r1).contains("psm_not_current"),
    msg="非当前诊断；实得 " + pmv_facts(r1),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="坏 CRC 表不隔断；实得 " + fx_track(r2, 0xE0),
  )
  assert_true(
    pmv_facts(r2).contains("bad_crc"),
    msg="坏 CRC 诊断；实得 " + pmv_facts(r2),
  )
}

///|
async test "sw5）撤列（v1 只列 C00）/ 同版冲突作废后立即给完整新头 720×576（v2 0x02 再列）→ 可读 720x576、cid 保映射、单轨" {
  let hdr = fx_head(720, 576)
  let f1 = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x03, 0xC0)]) +
    pmv_psm(version=2, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr, pts_dts=true) +
    pst_hex("000001B9")
  let f2 = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=0, entries=[(0x02, 0xE0), (0x03, 0xC0)]) +
    pmv_psm(version=1, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr, pts_dts=true) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println(
    "ET SW sw5 after-withdraw " + fx_track(r1, 0xE0) + " | " + pmv_facts(r1),
  )
  println(
    "ET SW sw5 after-conflict " + fx_track(r2, 0xE0) + " | " + pmv_facts(r2),
  )
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 720x576 cid=stream_type 0x02",
    msg="撤列后立即完整新头可读；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(r1.tracks.length(), 1, msg="单轨")
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 720x576 cid=stream_type 0x02",
    msg="冲突作废后换版立即完整新头可读；实得 " +
      fx_track(r2, 0xE0),
  )
  assert_true(
    pmv_facts(r2).contains("psm_conflict"),
    msg="冲突诊断仍在；实得 " + pmv_facts(r2),
  )
}

///|
async test "sw6）加扰时机：同表残头被加扰包撤回后再给完整头仍放弃 0x0；相容 0x02 v0→v1 连续换版拆包仍拼 320x240" {
  let hdr = fx_head(320, 240)
  let f1 = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true, scramble=1) +
    psv_pes_e0(hdr, pts_dts=true) +
    pst_hex("000001B9")
  let f2 = sw_base(pmv_psm(version=0, entries=[(0x02, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println(
    "ET SW sw6 scrambled-residual " + fx_track(r1, 0xE0) + " | " + pmv_facts(r1),
  )
  println(
    "ET SW sw6 compatible-switch " + fx_track(r2, 0xE0) + " | " + pmv_facts(r2),
  )
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="加扰撤回后不采；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="相容连续换版仍拼；实得 " + fx_track(r2, 0xE0),
  )
  assert_true(
    pmv_facts(r2).contains("psm_switches 1"),
    msg="换版一次；实得 " + pmv_facts(r2),
  )
}

///|
async test "sw7）跨窗与读量：0x1B 表、前置 600 字节填充 PES 后拆 5+余 → 恰三读以上、实收不越件长、320x240 实证来源" {
  let hdr = fx_head(320, 240)
  let f = sw_base(pmv_psm(version=0, entries=[(0x1B, 0xE0)])) +
    pst_pes("BE", Bytes::make(600, 0xFF)) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let rd : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET SW sw7 len=" +
    f.length().to_string() +
    " " +
    fx_reads(rd) +
    " | " +
    fx_track(r, 0xE0) +
    " | " +
    pmv_facts(r),
  )
  assert_eq(rd.log.length(), 3, msg="恰三读；实得 " + fx_reads(rd))
  assert_eq(
    rd.log[0],
    (0L, 16, 16),
    msg="首读嗅探；实得 " + fx_reads(rd),
  )
  assert_eq(
    rd.log[1],
    (0L, 512, 512),
    msg="首窗 512；实得 " + fx_reads(rd),
  )
  assert_eq(
    rd.log[2],
    (658L, 64, 64),
    msg="第三读 658 起 64 字节（填充按声明跳过）；实得 " +
      fx_reads(rd),
  )
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  assert_eq(total, 592L, msg="实收 592；实得 " + fx_reads(rd))
  for e in rd.log {
    assert_true(
      e.2 <= e.1 && e.0 + e.2.to_int64() <= f.length().to_int64(),
      msg="读不越界；实得 " + fx_reads(rd),
    )
  }
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="跨窗拼齐；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "sw8）含实际语言 ita：相容 0x02（ita）+ 完整头 → cid 保映射、语言 ita；冲突 0x1B（ita）+ 完整头 → 实证来源、语言 none；0x02（ita）残头 → 撤列 → 再列 0x02（ita）→ 完整新头 → 720x576、语言 ita" {
  let f1 = sw_base(sw_psm_lang(0, 0x02, 0xE0, b"ita")) +
    psv_pes_e0(fx_head(320, 240), pts_dts=true) +
    pst_hex("000001B9")
  let f2 = sw_base(sw_psm_lang(0, 0x1B, 0xE0, b"ita")) +
    psv_pes_e0(fx_head(320, 240), pts_dts=true) +
    pst_hex("000001B9")
  let f3 = sw_base(sw_psm_lang(0, 0x02, 0xE0, b"ita")) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    sw_psm_lang(1, 0x03, 0xC0, b"ita") +
    sw_psm_lang(2, 0x02, 0xE0, b"ita") +
    psv_pes_e0(fx_head(720, 576), pts_dts=true) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  let r3 = @moodiainfo.probe(pst_reader(f3))
  println(
    "ET SW sw8 compatible-ita " +
    fx_track(r1, 0xE0) +
    " lang=" +
    sw_lang(r1, 0xE0) +
    " | " +
    pmv_facts(r1),
  )
  println(
    "ET SW sw8 conflict-ita " +
    fx_track(r2, 0xE0) +
    " lang=" +
    sw_lang(r2, 0xE0) +
    " | " +
    pmv_facts(r2),
  )
  println(
    "ET SW sw8 relist-ita " +
    fx_track(r3, 0xE0) +
    " lang=" +
    sw_lang(r3, 0xE0) +
    " | " +
    pmv_facts(r3),
  )
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="相容；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    sw_lang(r1, 0xE0),
    "ita",
    msg="相容保实际语言；实得 " + sw_lang(r1, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="冲突实证优先；实得 " + fx_track(r2, 0xE0),
  )
  assert_eq(
    sw_lang(r2, 0xE0),
    "none",
    msg="冲突下语言留空；实得 " + sw_lang(r2, 0xE0),
  )
  assert_eq(
    fx_track(r3, 0xE0),
    "1/mpeg2video 720x576 cid=stream_type 0x02",
    msg="撤列再列后完整新头；实得 " + fx_track(r3, 0xE0),
  )
  assert_eq(
    sw_lang(r3, 0xE0),
    "ita",
    msg="再列保实际语言；实得 " + sw_lang(r3, 0xE0),
  )
}

///|
async test "sw9）反向路径：v0 1B→E0 给前 5B → v1 只列 C00（撤列，期间无同号 PES）→ v2 1B→E0 给旧余 17B → 只观察到 1B、不得拼出 320x240 → 单轨 h264 0x0" {
  let hdr = fx_head(320, 240)
  let f = sw_base(pmv_psm(version=0, entries=[(0x1B, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x03, 0xC0)]) +
    pmv_psm(version=2, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET SW sw9 reverse-withdraw " + fx_track(r, 0xE0) + " | " + pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/h264 0x0 cid=stream_type 0x1B",
    msg="撤列隔断后旧余不得拼出尺寸；实得 " + fx_track(r, 0xE0),
  )
  assert_eq(r.tracks.length(), 1, msg="单轨")
  assert_true(
    !pmv_facts(r).contains("type_conflict"),
    msg="只观察到 1B、无类型冲突；实得 " + pmv_facts(r),
  )
}

///|
async test "sw10）反向路径：v0 1B→E0 给前 5B → v1 只列 C00 → v2 1B→E0 直接给完整 720×576 新头 → 按实证出新尺寸、来源实证、单轨" {
  let f = sw_base(pmv_psm(version=0, entries=[(0x1B, 0xE0)])) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x03, 0xC0)]) +
    pmv_psm(version=2, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(fx_head(720, 576), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET SW sw10 reverse-new-head " + fx_track(r, 0xE0) + " | " + pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 720x576 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="撤列后完整新头按实证；实得 " + fx_track(r, 0xE0),
  )
  assert_eq(r.tracks.length(), 1, msg="单轨")
}

///|
async test "sw11）正对照：同一 1B→E0 连续续列（v0 → v1 同型、无撤列）拆 5+余 → 必须能拼：mpeg2video 320x240、来源实证、单轨" {
  let hdr = fx_head(320, 240)
  let f = sw_base(pmv_psm(version=0, entries=[(0x1B, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET SW sw11 same-type-relist " + fx_track(r, 0xE0) + " | " + pmv_facts(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="有效同型续列仍拼；实得 " + fx_track(r, 0xE0),
  )
  assert_eq(r.tracks.length(), 1, msg="单轨")
  assert_true(
    pmv_facts(r).contains("psm_switches 1"),
    msg="换版一次；实得 " + pmv_facts(r),
  )
}

///|
/// 口径勘正（复核指出）：两包在不同类型表下各登记 → 类型冲突旧语义必须保留（0 轨），不能以「相容切换仍拼」覆盖它
async test "sw12）1B→02 切换：前 5B 在 1B 表下、余在 02 表下各登记 → 保类型冲突旧语义：0 轨、type_conflict 1" {
  let hdr = fx_head(320, 240)
  let f = sw_base(pmv_psm(version=0, entries=[(0x1B, 0xE0)])) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println(
    "ET SW sw12 type-change-observed " +
    fx_track(r, 0xE0) +
    " | " +
    pmv_facts(r),
  )
  assert_eq(
    r.tracks.length(),
    0,
    msg="两类型都登记 → 类型冲突无轨；实得 " + pmv_facts(r),
  )
  assert_true(
    pmv_facts(r).contains("type_conflict"),
    msg="类型冲突诊断；实得 " + pmv_facts(r),
  )
}
