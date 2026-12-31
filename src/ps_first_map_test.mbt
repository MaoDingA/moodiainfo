///|
// ps_first_map_test.mbt — 黑盒（公开 probe）：两处此前未实测的入口（判据见交付说明）。
// ① 无表 → 首表：既定口径「无表回退只与 0x02 相容」——pe1 首表 0x02 同型续拼；pe2 首表 0x24 隔断（旧余不拼 / 完整新头可采）。
// ② 跨包形：pe3 MPEG-2 形生效 → MPEG-1 形 pack + 同号 PES（0F / 带 PTS）同型续拼；pe4 三张表 1B→24→1B 两次换版（切表只放 MPEG-2 形 pack 下、
//    中间无同号 PES、末包仍是 MPEG-2 形）旧余不拼 / 完整新头可采；pe5 MPEG-1 形 pack 下 BC 只跳过不改映射（映射仍 v0 0x02、无切换）；
//    pe6 四张表 1B→24→1B→1B 三次换版（v2→v3 同型续列）后接 MPEG-1 形 pack + PES：0F 旧余不拼 / 带 PTS 完整新头可采。
// 每例先打印轨数 / 来源 / 语言 / 尺寸 / 切换冲突 / 读序再断言；小件恰两读 0:16:16 / 0:件长、实收 = 件长 + 16；无声明不造轨；不拿输出倒填。
// 终版号与切换次数按空格切 token 精确取（fm_ver / fm_sw），不靠子串包含。
// 复用同包 MPG 混合回归（fx_track / fx_head / fx_reads / TseShortReader）、切换回归（sw_lang）、MPEG-1/2 形混合回归（pmv_psm / pmv_facts）、
// ps_test（pst_pack / pst_sys / pst_sys_entries_a / pst_hex）、ps_video_test（psv_pes_e0）、ps_mpg_test（pmg_pack1 / pmg_pes1）。

///|
/// 无表底：MPEG-2 形 pack + 系统头 + E0 首 5B（此时无任何 PSM）
fn fm_head5_no_table() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true)
}

///|
/// 终版号 token（`psm=N`；没有表返回 none）——按空格切，不靠子串
fn fm_ver(facts : String) -> String {
  let mut out = "none"
  for part in facts.split(" ") {
    if part.has_prefix("psm=") {
      out = part.to_owned()
    }
  }
  out
}

///|
/// 切换次数 token（`ps_scan=psm_switches N` 的 N；没有切换返回 0）——按空格切，不靠子串
fn fm_sw(facts : String) -> String {
  let parts = facts.split(" ").collect()
  let mut i = 0
  let mut out = "0"
  while i < parts.length() {
    if parts[i].to_owned() == "ps_scan=psm_switches" && i + 1 < parts.length() {
      out = parts[i + 1].to_owned()
    }
    i = i + 1
  }
  out
}

///|
/// 探测 + 打印 + 通用守卫（单轨 / 语言 none / 无 type_conflict / 恰两读且实收 = 件长 + 16）；返回报告
async fn fm_run(f : Bytes, tag : String) -> @moodiainfo.Report {
  let rd : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  let facts = pmv_facts(r)
  println(
    "ET FM " +
    tag +
    " tracks=" +
    r.tracks.length().to_string() +
    " " +
    fx_track(r, 0xE0) +
    " lang=" +
    sw_lang(r, 0xE0) +
    " | " +
    facts +
    " | " +
    fx_reads(rd) +
    " | file_len=" +
    f.length().to_string() +
    " ver=" +
    fm_ver(facts) +
    " sw=" +
    fm_sw(facts),
  )
  assert_eq(
    r.tracks.length(),
    1,
    msg=tag + " 单轨（无声明不造轨）；实得 " + facts,
  )
  assert_eq(sw_lang(r, 0xE0), "none", msg=tag + " 语言 none")
  assert_true(
    !facts.contains("type_conflict"),
    msg=tag + " 无 type_conflict；实得 " + facts,
  )
  assert_eq(rd.log.length(), 2, msg=tag + " 恰两读；实得 " + fx_reads(rd))
  assert_eq(rd.log[0], (0L, 16, 16), msg=tag + " 首读嗅探")
  assert_eq(rd.log[1], (0L, f.length(), f.length()), msg=tag + " 次读整件")
  r
}

///|
async test "pe1）无表给 320×240 首 5B → 首表 v0 列 0x02（相容）→ 旧余 17B → 单轨 mpeg2video 320x240、cid=stream_type 0x02、无切换" {
  let f = fm_head5_no_table() +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(fx_head(320, 240)[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = fm_run(f, "pe1")
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="首表相容 → 同型续拼、保映射来源；实得 " +
      fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_switches"),
    msg="首表无切换；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "0",
    msg="pe1 切换恰 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=0",
    msg="pe1 终版 0；实得 " + pmv_facts(r),
  )
}

///|
async test "pe2a）无表首 5B → 首表 v0 列 0x24（不相容）→ 旧余 17B 不得误拼：单轨 hevc 0x0、cid=stream_type 0x24、无切换" {
  let f = fm_head5_no_table() +
    pmv_psm(version=0, entries=[(0x24, 0xE0)]) +
    psv_pes_e0(fx_head(320, 240)[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = fm_run(f, "pe2a")
  assert_eq(
    fx_track(r, 0xE0),
    "1/hevc 0x0 cid=stream_type 0x24",
    msg="首表不相容 → 隔断，旧余不拼；实得 " +
      fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_switches"),
    msg="首表无切换；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "0",
    msg="pe2a 切换恰 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=0",
    msg="pe2a 终版 0；实得 " + pmv_facts(r),
  )
}

///|
async test "pe2b）无表首 5B → 首表 v0 列 0x24 → 末尾完整 720×576 新头（不给旧余）→ 按实证 720x576、来源 stream_id 0xE0 + sequence_extension identifier 1、无切换" {
  let f = fm_head5_no_table() +
    pmv_psm(version=0, entries=[(0x24, 0xE0)]) +
    psv_pes_e0(fx_head(720, 576), pts_dts=true) +
    pst_hex("000001B9")
  let r = fm_run(f, "pe2b")
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 720x576 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="不相容首表后完整新头按实证；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_switches"),
    msg="pe2b 无切换；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "0",
    msg="pe2b 切换恰 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=0",
    msg="pe2b 终版 0；实得 " + pmv_facts(r),
  )
}

///|
async test "pe3a）MPEG-2 形生效 v0 0x02→E0 首 5B → MPEG-1 形 pack + 0F 形同号 PES 给旧余 → 同型续拼 320x240、cid=stream_type 0x02、无切换" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    pmg_pack1() +
    pmg_pes1("E0", fx_head(320, 240)[5:].to_owned(), ts=0) +
    pst_hex("000001B9")
  let r = fm_run(f, "pe3a")
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="跨包形同型续拼（0F）；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_switches"),
    msg="无切换；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "0",
    msg="pe3a 切换恰 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=0",
    msg="pe3a 终版 0；实得 " + pmv_facts(r),
  )
}

///|
async test "pe3b）同 pe3a 但 MPEG-1 形 PES 带 PTS（ts=3）→ 同型续拼 320x240、cid=stream_type 0x02、无切换" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    pmg_pack1() +
    pmg_pes1("E0", fx_head(320, 240)[5:].to_owned(), ts=3) +
    pst_hex("000001B9")
  let r = fm_run(f, "pe3b")
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="跨包形同型续拼（带 PTS）；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_switches"),
    msg="pe3b 无切换；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "0",
    msg="pe3b 切换恰 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=0",
    msg="pe3b 终版 0；实得 " + pmv_facts(r),
  )
}

///|
/// 三张表 1B→24→1B = 两次换版（切表只放 MPEG-2 形 pack 下、中间无同号 PES；末包仍是 MPEG-2 形）；末包由调用方接旧余 / 完整新头
fn fm_two_switches(last : Bytes) -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
  psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
  pmg_pack1() +
  pst_pack("000103", 0) +
  pmv_psm(version=1, entries=[(0x24, 0xE0)]) +
  pst_pack("000103", 0) +
  pmv_psm(version=2, entries=[(0x1B, 0xE0)]) +
  last +
  pst_hex("000001B9")
}

///|
async test "pe4a）三张表 1B→24→1B 两次换版（末包仍 MPEG-2 形）后旧余 17B 不拼：单轨 h264 0x0、cid=stream_type 0x1B、切换恰 2、终版 2" {
  let r = fm_run(
    fm_two_switches(psv_pes_e0(fx_head(320, 240)[5:].to_owned(), pts_dts=true)),
    "pe4a",
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/h264 0x0 cid=stream_type 0x1B",
    msg="换型后旧余不拼；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    pmv_facts(r).contains("psm_switches 2"),
    msg="两次换版；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "2",
    msg="pe4a 切换恰 2；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=2",
    msg="pe4a 终版 2；实得 " + pmv_facts(r),
  )
}

///|
async test "pe4b）三张表 1B→24→1B 两次换版（末包仍 MPEG-2 形）后完整 720×576 新头可采：实证来源、单轨、切换恰 2、终版 2" {
  let r = fm_run(
    fm_two_switches(psv_pes_e0(fx_head(720, 576), pts_dts=true)),
    "pe4b",
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 720x576 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="换型后完整新头可采；实得 " + fx_track(r, 0xE0),
  )
  assert_true(
    pmv_facts(r).contains("psm_switches 2"),
    msg="两次换版；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "2",
    msg="pe4b 切换恰 2；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=2",
    msg="pe4b 终版 2；实得 " + pmv_facts(r),
  )
}

///|
async test "pe5）对照：MPEG-1 形 pack 下 BC（v1 24→E0 的表字节）只跳过不改映射 → 映射仍 v0 0x02、终版号 0、无切换、旧余续拼 320x240" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
    pmg_pack1() +
    pmv_psm(version=1, entries=[(0x24, 0xE0)]) +
    pmg_pes1("E0", fx_head(320, 240)[5:].to_owned(), ts=3) +
    pst_hex("000001B9")
  let r = fm_run(f, "pe5")
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="MPEG-1 形下 BC 不改映射、同型续拼；实得 " +
      fx_track(r, 0xE0),
  )
  assert_true(
    !pmv_facts(r).contains("psm_switches"),
    msg="无切换；实得 " + pmv_facts(r),
  )
  assert_true(
    pmv_facts(r).contains("psm=0 "),
    msg="终版号仍 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "0",
    msg="pe5 切换恰 0；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=0",
    msg="pe5 终版 0；实得 " + pmv_facts(r),
  )
}

///|
/// 四张表 1B→24→1B→1B（v2→v3 同型续列）= 三次换版；四表都在 MPEG-2 形 pack 下、中间无同号 PES；末表后接 MPEG-1 形 pack + 同号 PES（由调用方给）
fn fm_four_tables_m1(last_pes : Bytes) -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
  psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
  pst_pack("000103", 0) +
  pmv_psm(version=1, entries=[(0x24, 0xE0)]) +
  pst_pack("000103", 0) +
  pmv_psm(version=2, entries=[(0x1B, 0xE0)]) +
  pst_pack("000103", 0) +
  pmv_psm(version=3, entries=[(0x1B, 0xE0)]) +
  pmg_pack1() +
  last_pes +
  pst_hex("000001B9")
}

///|
async test "pe6a）四张表 1B→24→1B→1B 三次换版（全在 MPEG-2 形 pack 下）→ MPEG-1 形 pack + 0F 形旧余 17B 不拼：单轨 h264 0x0、cid=stream_type 0x1B、切换恰 3、终版 3" {
  let r = fm_run(
    fm_four_tables_m1(pmg_pes1("E0", fx_head(320, 240)[5:].to_owned(), ts=0)),
    "pe6a",
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/h264 0x0 cid=stream_type 0x1B",
    msg="三次换版后旧余不拼；实得 " + fx_track(r, 0xE0),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "3",
    msg="pe6a 切换恰 3；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=3",
    msg="pe6a 终版 3；实得 " + pmv_facts(r),
  )
}

///|
async test "pe6b）四张表 1B→24→1B→1B 三次换版 → MPEG-1 形 pack + 带 PTS 完整 720×576 可采：实证来源、单轨、切换恰 3、终版 3" {
  let r = fm_run(
    fm_four_tables_m1(pmg_pes1("E0", fx_head(720, 576), ts=3)),
    "pe6b",
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 720x576 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="三次换版后完整新头按实证；实得 " + fx_track(r, 0xE0),
  )
  assert_eq(
    fm_sw(pmv_facts(r)),
    "3",
    msg="pe6b 切换恰 3；实得 " + pmv_facts(r),
  )
  assert_eq(
    fm_ver(pmv_facts(r)),
    "psm=3",
    msg="pe6b 终版 3；实得 " + pmv_facts(r),
  )
}
