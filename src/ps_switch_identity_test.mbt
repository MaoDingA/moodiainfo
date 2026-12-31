///|
// ps_switch_identity_test.mbt — 黑盒（公开 probe）：反向同型切换矩阵。
// 首表 v0 T→E0 给 320×240 头首 5B → 中间 v1 只把此 SID 改成另一视频类型 M（或撤列只列 C00），期间无同号 PES → 末表 v2 T→E0。
// 阴性：给旧余 17B → 不得拼出尺寸（单轨 codec(T) 0x0、来源 T、无类型冲突）；阳性：末表立即给完整 720×576 → 实证新尺寸；
// 对照：三版同型 T 连续拆 5+余 → 应拼出 320x240。T ∈ {01,02,10,1B,24}，M ∈ 其余四种 ∪ 撤列，全组合。
// 每组先打印读序 / 轨数 / 来源 / 尺寸 / 真实语言 / 切换 / 终版号 / 冲突再断言；统一守卫：单轨、语言 none、两次切换、终版号 2、无 type_conflict、恰两读；
// 组内失配全部收集不遮挡。复用同包 MPG 混合回归（fx_track / fx_head / fx_reads / TseShortReader）、切换回归（sw_lang）、
// MPEG-1/2 形混合回归（pmv_psm / pmv_facts）、PS 夹具（pst_pack / pst_sys / pst_sys_entries_a / pst_hex）、PS 视频夹具（psv_pes_e0）。

///|
/// 五种视频类型（ts_codec 表：01 mpeg1video / 02 mpeg2video / 10 mpeg4video / 1B h264 / 24 hevc）
fn si_types() -> Array[Int32] {
  [0x01, 0x02, 0x10, 0x1B, 0x24]
}

///|
fn si_name(t : Int32) -> String {
  match t {
    0x01 => "mpeg1video"
    0x02 => "mpeg2video"
    0x10 => "mpeg4video"
    0x1B => "h264"
    0x24 => "hevc"
    _ => "other"
  }
}

///|
fn si_hex(t : Int32) -> String {
  match t {
    0x01 => "0x01"
    0x02 => "0x02"
    0x10 => "0x10"
    0x1B => "0x1B"
    0x24 => "0x24"
    _ => "0x??"
  }
}

///|
/// 期望来源：相容（02）保映射；其余实证来源
fn si_source(t : Int32) -> String {
  if t == 0x02 {
    "cid=stream_type 0x02"
  } else {
    "cid=stream_id 0xE0, sequence_extension identifier 1"
  }
}

///|
/// 中间表：m < 0 = 撤列（只列 C00）；否则只把 E0 改成类型 m
fn si_mid(m : Int32) -> Bytes {
  if m < 0 {
    pmv_psm(version=1, entries=[(0x03, 0xC0)])
  } else {
    pmv_psm(version=1, entries=[(m, 0xE0)])
  }
}

///|
fn si_mid_name(m : Int32) -> String {
  if m < 0 {
    "withdraw"
  } else {
    si_hex(m)
  }
}

///|
/// 三表 + 首包 5B + 中间表 + 末表，之后由调用方接末包与 B9
fn si_prefix(t : Int32, m : Int32) -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(t, 0xE0)]) +
  psv_pes_e0(fx_head(320, 240)[0:5].to_owned(), pts_dts=true) +
  si_mid(m) +
  pmv_psm(version=2, entries=[(t, 0xE0)])
}

///|
/// 探测并打印（轨数 / 实得 / 真实语言 / 诊断 / 读序）；返回报告
async fn si_run(f : Bytes, tag : String) -> @moodiainfo.Report {
  let rd : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET SI " +
    tag +
    " tracks=" +
    r.tracks.length().to_string() +
    " " +
    fx_track(r, 0xE0) +
    " lang=" +
    sw_lang(r, 0xE0) +
    " | " +
    pmv_facts(r) +
    " | " +
    fx_reads(rd),
  )
  si_guard(r, rd, f, tag)
  r
}

///|
/// 统一守卫（不 raise，失配直接断言）：单轨 / 语言 none / 两次切换 / 终版号 2 / 无 type_conflict / 恰两读 0:16:16, 0:件长
fn si_guard(
  r : @moodiainfo.Report,
  rd : TseShortReader,
  f : Bytes,
  tag : String,
) -> Unit raise {
  let facts = pmv_facts(r)
  assert_eq(r.tracks.length(), 1, msg=tag + " 应单轨；实得 " + facts)
  assert_eq(sw_lang(r, 0xE0), "none", msg=tag + " 语言应 none")
  assert_true(
    facts.contains("psm_switches 2"),
    msg=tag + " 应两次切换；实得 " + facts,
  )
  assert_true(
    facts.contains("psm=2 "),
    msg=tag + " 终版号应 2；实得 " + facts,
  )
  assert_true(
    !facts.contains("type_conflict"),
    msg=tag + " 不应 type_conflict；实得 " + facts,
  )
  assert_eq(rd.log.length(), 2, msg=tag + " 恰两读；实得 " + fx_reads(rd))
  assert_eq(
    rd.log[0],
    (0L, 16, 16),
    msg=tag + " 首读；实得 " + fx_reads(rd),
  )
  assert_eq(
    rd.log[1],
    (0L, f.length(), f.length()),
    msg=tag + " 次读整件；实得 " + fx_reads(rd),
  )
}

///|
/// 阴性矩阵（T 固定，M 遍历其余四种 + 撤列）：旧余 17B 不得拼出尺寸；失配全部收集
async fn si_neg_matrix(t : Int32) -> String {
  let mut bad = ""
  let expect = "1/" + si_name(t) + " 0x0 cid=stream_type " + si_hex(t)
  let mids : Array[Int32] = [0x01, 0x02, 0x10, 0x1B, 0x24, -1]
  for m in mids {
    if m == t {
      continue
    }
    let f = si_prefix(t, m) +
      psv_pes_e0(fx_head(320, 240)[5:].to_owned(), pts_dts=true) +
      pst_hex("000001B9")
    let tag = "neg T=" + si_hex(t) + " M=" + si_mid_name(m)
    let r = si_run(f, tag)
    let got = fx_track(r, 0xE0)
    if got != expect {
      bad = bad + tag + " 期望 " + expect + " 实得 " + got + "；"
    }
  }
  bad
}

///|
/// 阳性矩阵：末表立即给完整 720×576（不加旧余）→ 实证新尺寸；失配全部收集
async fn si_pos_matrix(t : Int32) -> String {
  let mut bad = ""
  let expect = "1/mpeg2video 720x576 " + si_source(t)
  let mids : Array[Int32] = [0x01, 0x02, 0x10, 0x1B, 0x24, -1]
  for m in mids {
    if m == t {
      continue
    }
    let f = si_prefix(t, m) +
      psv_pes_e0(fx_head(720, 576), pts_dts=true) +
      pst_hex("000001B9")
    let tag = "pos T=" + si_hex(t) + " M=" + si_mid_name(m)
    let r = si_run(f, tag)
    let got = fx_track(r, 0xE0)
    if got != expect {
      bad = bad + tag + " 期望 " + expect + " 实得 " + got + "；"
    }
  }
  bad
}

///|
/// 对照：三版同型 T 连续拆 5+余 → 320x240
async fn si_ctrl(t : Int32) -> String {
  let hdr = fx_head(320, 240)
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(t, 0xE0)]) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=1, entries=[(t, 0xE0)]) +
    pmv_psm(version=2, entries=[(t, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let tag = "ctrl T=" + si_hex(t)
  let r = si_run(f, tag)
  let expect = "1/mpeg2video 320x240 " + si_source(t)
  let got = fx_track(r, 0xE0)
  if got == expect {
    ""
  } else {
    tag + " 期望 " + expect + " 实得 " + got + "；"
  }
}

///|
async test "si-neg-01）T=01 mpeg1video：中间改成 02 / 10 / 1B / 24 或撤列，末表 01 给旧余 → 单轨 mpeg1video 0x0、来源 0x01" {
  let bad = si_neg_matrix(0x01)
  assert_eq(bad, "", msg="T=01 阴性矩阵失配：" + bad)
}

///|
async test "si-neg-02）T=02 mpeg2video：中间改成 01 / 10 / 1B / 24 或撤列 → 单轨 mpeg2video 0x0、来源 0x02" {
  let bad = si_neg_matrix(0x02)
  assert_eq(bad, "", msg="T=02 阴性矩阵失配：" + bad)
}

///|
async test "si-neg-10）T=10 mpeg4video：中间改成 01 / 02 / 1B / 24 或撤列 → 单轨 mpeg4video 0x0、来源 0x10" {
  let bad = si_neg_matrix(0x10)
  assert_eq(bad, "", msg="T=10 阴性矩阵失配：" + bad)
}

///|
async test "si-neg-1B）T=1B h264：中间改成 01 / 02 / 10 / 24 或撤列 → 单轨 h264 0x0、来源 0x1B" {
  let bad = si_neg_matrix(0x1B)
  assert_eq(bad, "", msg="T=1B 阴性矩阵失配：" + bad)
}

///|
async test "si-neg-24）T=24 hevc：中间改成 01 / 02 / 10 / 1B 或撤列 → 单轨 hevc 0x0、来源 0x24" {
  let bad = si_neg_matrix(0x24)
  assert_eq(bad, "", msg="T=24 阴性矩阵失配：" + bad)
}

///|
async test "si-pos-01）T=01：中间任一变更后末表立即给完整 720×576 → 实证 720x576、单轨" {
  let bad = si_pos_matrix(0x01)
  assert_eq(bad, "", msg="T=01 阳性矩阵失配：" + bad)
}

///|
async test "si-pos-02）T=02：末表立即给完整 720×576 → 720x576 保映射来源" {
  let bad = si_pos_matrix(0x02)
  assert_eq(bad, "", msg="T=02 阳性矩阵失配：" + bad)
}

///|
async test "si-pos-10）T=10：末表立即给完整 720×576 → 实证 720x576" {
  let bad = si_pos_matrix(0x10)
  assert_eq(bad, "", msg="T=10 阳性矩阵失配：" + bad)
}

///|
async test "si-pos-1B）T=1B：末表立即给完整 720×576 → 实证 720x576" {
  let bad = si_pos_matrix(0x1B)
  assert_eq(bad, "", msg="T=1B 阳性矩阵失配：" + bad)
}

///|
async test "si-pos-24）T=24：末表立即给完整 720×576 → 实证 720x576" {
  let bad = si_pos_matrix(0x24)
  assert_eq(bad, "", msg="T=24 阳性矩阵失配：" + bad)
}

///|
async test "si-ctrl）五种类型三版同型连续拆 5+余 → 应拼出 320x240" {
  let mut bad = ""
  for t in si_types() {
    bad = bad + si_ctrl(t)
  }
  assert_eq(bad, "", msg="同型连续对照失配：" + bad)
}
