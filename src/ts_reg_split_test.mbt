///|
// TS / M2TS：AC-3 注册描述符（05 04 41 43 2D 33）跨包组合测试（只加测试，产品零改动）。
// 黑盒经公开 probe + JSON；期望按 ISO/IEC 13818-1 的拼节 / 连续计数规则与本单口径独立推导，不由产品现行为生成。
// 夹具复用本包：ts_ac3reg_test.mbt（tar_pmt / tar_reg_ac3 / tar_crc32 / tar_reader / tar_track_brief / tar_kind_name）、
// ts_reg_boundary_test.mbt（trb_pat_to / trb_expect_audio / trb_expect_data / trb_program_tag）、
// ts_test.mbt（tst_hex / tst_packet / tst_psi_packet / tst_m2ts / tst_pat_s0 / tst_pat_s1）、report_test.mbt（json_fields / json_kind）。
// 本单口径：0x81 + 结构完整的唯一 AC-3 注册 → 音频轨 codec ac3；0x06 / 0x87 + 同注册 → 数据轨（现有保守协议，不据此声称所有广播规范如此）。
// 合规切法：首包 pointer 0 + 整 183 字节节（无填充），续包带余下字节 + 0xFF 填充（2.4.4.3：填充只能在最后一个节之后）；
//   要让切点落在注册的第 k 字节后，就把节目级填充描述符调到 pad = 183 − k − 17（注册起 R = 12 + pad + 5）。
//   首跑（验证记录/10_machine/53）用的是「首包没装满 + 填充夹在半节后面」的非合规切法，产品把填充吞进了节缓冲（CRC 错）——
//   那是测试侧夹具错，不是产品缺陷；此处只保留合规切法，非合规输入的行为记在交接里不作结论。
// 读量按 ts_walk 推导（不硬套 528）：头窗 (0,16)+(0,min(512,size))；之后每次从最后一个整包边界读 min(64 包, 文件尾 − pos)；PSI 收齐即停。
//   TS 3 包 564：(0,16)(0,512)(376,188)=716；4 包 752：(376,376)=904；5 包 940：(376,564)=1092；2 包 376：(0,16)(0,376)=392。
//   M2TS 3 包 576：(0,16)(0,512)(384,192)=720。每条都核：次数 == 计划长度、逐项 (at,len,实回)、总量（不只比首差）。
// 解析后 JSON 的 tracks 数组逐轨核 kind / id / codec / codec_id（不只 contains）。

///|
/// 节目级填充描述符：tag 0x80 + len(n−2) + 零 = n 字节（n ≥ 2），只用来把 ES 环推到指定偏移；PMT 解析按长度跳过节目级描述符
fn trs_pad(n : Int32) -> Bytes {
  Bytes::from_array([0x80, (n - 2).to_byte()]) + Bytes::make(n - 2, 0)
}

///|
/// PMT 节目 1 / PCR 0x100：节目级填充 pad 字节（0 = 不带）+ 给定 ES；第一条 ES 的描述符在节内偏移 R = 12 + pad + 5
fn trs_pmt(pad~ : Int32, streams~ : Array[(Int32, Int32, Bytes)]) -> Bytes {
  let fill = if pad == 0 { b"" } else { trs_pad(pad) }
  tar_pmt(program=1, version=0, pcr_pid=0x100, prog_desc=fill, streams~)
}

///|
/// 切点自检：节在 R 处恰好是 05 04 41 43 2D 33
fn trs_expect_reg_at(sec : Bytes, r : Int32) -> Unit raise {
  assert_eq(sec[r].to_int(), 0x05, msg="R 处 tag")
  assert_eq(sec[r + 1].to_int(), 0x04, msg="R 处 len")
  assert_eq(sec[r + 2].to_int(), 0x41, msg="R 处 A")
  assert_eq(sec[r + 3].to_int(), 0x43, msg="R 处 C")
  assert_eq(sec[r + 4].to_int(), 0x2D, msg="R 处 -")
  assert_eq(sec[r + 5].to_int(), 0x33, msg="R 处 3")
}

///|
/// 合规两包切开：A = PUSI、pointer 0、sec[0:cut]（0xFF 填到 184）；B = 无 PUSI、sec[cut:]（0xFF 填充）；cc = cc0 / cc0+1
fn trs_pair(
  pid : Int32,
  sec : Bytes,
  cut : Int32,
  cc0~ : Int32 = 0,
) -> Bytes raise {
  assert_true(cut <= 183, msg="首包最多装 183 字节节")
  tst_psi_packet(pid, cc0, sec[0:cut].to_owned()) +
  tst_packet(pid, false, cc0 + 1, sec[cut:].to_owned())
}

///|
/// 只有适配字段的包（afc 10，不计数）：afl + flags + 零，再 0xFF 到 188
fn trs_af_only(pid : Int32, cc : Int32, afl~ : Int32, flags~ : Int32) -> Bytes {
  let b1 = (pid >> 8) & 0x1F
  // 【勘误·ts_timing_joint2】h222 2.4.3.5：afl 183 只有 afc=10 才合法、afc=11 只许 0..182——
  // 初版这里一律写 0x30（afc 11），afl 0xB7 的包其实是结构不合规的坏包；按 afl 选 afc
  let b3 = if afl >= 183 { 0x20 | (cc & 0x0F) } else { 0x30 | (cc & 0x0F) }
  let head = Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    b3.to_byte(),
  ])
  let af = Bytes::from_array([afl.to_byte(), flags.to_byte()]) +
    Bytes::make(afl - 1, 0)
  head + af + Bytes::make(188 - 4 - af.length(), 0xFF)
}

///|
/// 同计数异内容、无 PUSI 的整包垃圾（负载 184 个 0x5A）
fn trs_junk(pid : Int32, cc : Int32) -> Bytes {
  tst_packet(pid, false, cc, Bytes::make(184, 0x5A))
}

///|
/// 读量精确核：首差为空、实际次数 == 计划长度、逐项 (at, len, 实回) == (at, len, len)、总量
fn trs_expect_reads(
  rd : TarReader,
  plan : Array[(Int64, Int32)],
  total~ : Int64,
) -> Unit raise {
  assert_eq(rd.first_diff, None, msg=rd.first_diff.unwrap_or(""))
  assert_eq(
    rd.log.length(),
    plan.length(),
    msg="读次数 实际 \{rd.log.length()} / 计划 \{plan.length()}",
  )
  for i, p in plan {
    let (pa, pl) = p
    let (ga, gl, gg) = rd.log[i]
    assert_eq(
      (ga, gl, gg),
      (pa, pl, pl),
      msg="第 \{i + 1} 次请求 实际 (\{ga},\{gl},\{gg}) 期望 (\{pa},\{pl},\{pl})",
    )
  }
  assert_eq(
    rd.bytes,
    total,
    msg="实读总量 实际 \{rd.bytes} / 期望 \{total}",
  )
}

///|
/// 读量计划：TS 3 包（PAT + 起始 + 续包）
fn trs_plan3() -> Array[(Int64, Int32)] {
  [(0L, 16), (0L, 512), (376L, 188)]
}

///|
/// 读量计划：TS 4 包
fn trs_plan4() -> Array[(Int64, Int32)] {
  [(0L, 16), (0L, 512), (376L, 376)]
}

///|
/// 读量计划：M2TS 3 包
fn trs_plan_m3() -> Array[(Int64, Int32)] {
  [(0L, 16), (0L, 512), (384L, 192)]
}

///|
/// 解析后 JSON 的 tracks 数组
fn trs_json_tracks(r : @moodiainfo.Report) -> Array[@json.Json] raise {
  guard json_fields(r.to_json_string(indent=0)).get("tracks")
    is Some(@json.Json::Array(tracks)) else {
    fail("JSON 缺 tracks 数组")
  }
  tracks
}

///|
/// 一条 JSON 轨的 (kind, id, codec, codec_id)；null → None
fn trs_json_brief(t : @json.Json) -> (String, Int64, String?, String?) raise {
  guard t is @json.Json::Object(f) else { fail("轨不是对象") }
  let kind = json_kind(t)
  guard f.get("id") is Some(@json.Json::Number(v, repr=_)) else {
    fail("轨缺 id")
  }
  let codec = match f.get("codec") {
    Some(@json.Json::String(s)) => Some(s)
    Some(@json.Json::Null) => None
    _ => fail("轨缺 codec")
  }
  let cid = match f.get("codec_id") {
    Some(@json.Json::String(s)) => Some(s)
    Some(@json.Json::Null) => None
    _ => fail("轨缺 codec_id")
  }
  (kind, v.to_int64(), codec, cid)
}

///|
/// 结构级核：轨数 + 逐轨 (kind, id, codec, codec_id)，公开 Report 与解析后 JSON 两边都对
fn trs_expect_json(
  r : @moodiainfo.Report,
  want : Array[(String, Int64, String?, String?)],
) -> Unit raise {
  let jt = trs_json_tracks(r)
  assert_eq(
    r.tracks.length(),
    want.length(),
    msg="Report 轨数 \{r.tracks.length()}",
  )
  assert_eq(
    jt.length(),
    want.length(),
    msg="JSON tracks 数组长度 \{jt.length()}",
  )
  for i, w in want {
    let (wk, wid, wc, wcid) = w
    assert_eq(
      trs_json_brief(jt[i]),
      (wk, wid, wc, wcid),
      msg="JSON 第 \{i} 轨",
    )
    let (rid, rc, rcid, _) = tar_track_brief(r.tracks[i])
    let rk = tar_kind_name(r.tracks[i])
    assert_eq(
      (rk, rid.to_int64(), rc, rcid),
      (wk, wid, wc, wcid),
      msg="Report 第 \{i} 轨",
    )
  }
}

///|
/// 断言：恰一条轨、是 0x101 的 AC-3 音频
fn trs_one_audio(r : @moodiainfo.Report, m2ts~ : Bool = false) -> Unit raise {
  assert_eq(r.container, @moodiainfo.Container::MpegTs(m2ts))
  assert_eq(r.tracks.length(), 1, msg="轨数 \{r.tracks.length()}")
  trb_expect_audio(r.tracks[0], 0x101)
  trs_expect_json(r, [
    ("audio", 257L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  ])
}

///|
/// 断言：零轨 + psi_scan 以 truncated 起头（到文件尾 PSI 没收齐）
fn trs_none_truncated(r : @moodiainfo.Report) -> Unit raise {
  assert_eq(r.tracks.length(), 0, msg="轨数 \{r.tracks.length()}")
  assert_eq(trs_json_tracks(r).length(), 0, msg="JSON tracks 应为空数组")
  let mut scan = ""
  for t in r.tags {
    if t.key == "psi_scan" {
      scan = t.value
    }
  }
  assert_true(scan.has_prefix("truncated"), msg="psi_scan 实际 \{scan}")
}

// ───── 一、注册描述符六个字节在五个内部间隙切开（TS 188，首包装满 183 字节）─────

///|
async test "trs 跨包·TS 间隙 1：05 | 04 41 43 2D 33（pad 165，切点 183）→ 拼回整节、0x81 音频轨 codec ac3、codec_id 原始事实；读量 (0,16)(0,512)(376,188) 共 716" {
  let sec = trs_pmt(pad=165, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec.length(), 192)
  trs_expect_reg_at(sec, 182)
  assert_eq(sec[183], 0x04, msg="切点后第一个字节是注册第 2 字节")
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_one_audio(r)
}

///|
async test "trs 跨包·TS 间隙 2：05 04 | 41 43 2D 33（pad 164，切点 183）→ 拼回音频；读量 716" {
  let sec = trs_pmt(pad=164, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 181)
  assert_eq(sec[183], 0x41)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_one_audio(r)
}

///|
async test "trs 跨包·TS 间隙 3：05 04 41 | 43 2D 33（pad 163，切点 183）→ 拼回音频；读量 716" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 180)
  assert_eq(sec[183], 0x43)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_one_audio(r)
}

///|
async test "trs 跨包·TS 间隙 4：05 04 41 43 | 2D 33（pad 162，切点 183）→ 拼回音频；读量 716" {
  let sec = trs_pmt(pad=162, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 179)
  assert_eq(sec[183], 0x2D)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_one_audio(r)
}

///|
async test "trs 跨包·TS 间隙 5：05 04 41 43 2D | 33（pad 161，切点 183）→ 拼回音频；读量 716" {
  let sec = trs_pmt(pad=161, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 178)
  assert_eq(sec[183], 0x33)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_one_audio(r)
}

///|
async test "trs 对照·TS 注册整段在前包：注册在节偏移 17（首包内），切点 183 落在后一条 ES 的私有描述符里 → 音频 0x101 + 视频 0x100 按序；读量 716" {
  let sec = trs_pmt(pad=0, streams=[
    (0x81, 0x101, tar_reg_ac3()),
    (0x1B, 0x100, trs_pad(170)),
  ])
  assert_eq(sec.length(), 202)
  trs_expect_reg_at(sec, 17)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_expect_json(r, [
    ("audio", 257L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
    ("video", 256L, Some("h264"), Some("stream_type 0x1B")),
  ])
}

///|
async test "trs 对照·TS 注册整段在后包：pad 176 → 注册在偏移 193（切点 183 之后）→ 拼回后音频；读量 716" {
  let sec = trs_pmt(pad=176, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec.length(), 203)
  trs_expect_reg_at(sec, 193)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_one_audio(r)
}

// ───── 二、0x06 / 0x87、相邻 ES、冲突注册（同值 / 异值两种顺序）、残缺描述符 vs 整节未收全 ─────

///|
async test "trs 跨包·0x06 + AC-3 注册切在间隙 3 → 仍是数据轨 codec_id「stream_type 0x06, registration AC-3」（现有保守协议）" {
  let sec = trs_pmt(pad=163, streams=[(0x06, 0x101, tar_reg_ac3())])
  assert_eq(sec[183], 0x43)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_expect_json(r, [
    ("data", 257L, None, Some("stream_type 0x06, registration AC-3")),
  ])
}

///|
async test "trs 跨包·0x87 + AC-3 注册切在间隙 3 → 仍是数据轨 codec_id「stream_type 0x87, registration AC-3」（现有保守协议，不外推广播规范）" {
  let sec = trs_pmt(pad=163, streams=[(0x87, 0x101, tar_reg_ac3())])
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_expect_json(r, [
    ("data", 257L, None, Some("stream_type 0x87, registration AC-3")),
  ])
}

///|
async test "trs 跨包·相邻 ES 不串：AVC 0x100 / 0x81 0x101 注册切在间隙 3 / 0x81 0x102 无注册 → 视频、音频、数据各归各" {
  let sec = trs_pmt(pad=158, streams=[
    (0x1B, 0x100, b""),
    (0x81, 0x101, tar_reg_ac3()),
    (0x81, 0x102, b""),
  ])
  // 第二条 ES 的描述符起 = 12 + 158 + 5 + 5 = 180；切点 183 = 注册第 3 字节后
  trs_expect_reg_at(sec, 180)
  assert_eq(sec[183], 0x43)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_expect_json(r, [
    ("video", 256L, Some("h264"), Some("stream_type 0x1B")),
    ("audio", 257L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
    ("data", 258L, None, Some("stream_type 0x81")),
  ])
}

///|
async test "trs 跨包·同值重复注册（两个 05 04 AC-3）第二个描述符被切开 → 只证重复：数据轨 codec_id 记注册原文" {
  let sec = trs_pmt(pad=158, streams=[
    (0x81, 0x101, tar_reg_ac3() + tar_reg_ac3()),
  ])
  // 第一个注册在 175、第二个在 181；切点 183 = 第二个描述符第 2 字节后
  trs_expect_reg_at(sec, 175)
  trs_expect_reg_at(sec, 181)
  assert_eq(sec.length(), 191)
  assert_eq(
    (sec[183], sec[184]),
    (0x41, 0x43),
    msg="切点后是第二个注册的 A C",
  )
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_expect_json(r, [
    ("data", 257L, None, Some("stream_type 0x81, registration AC-3")),
  ])
}

///|
async test "trs 跨包·异值冲突注册 AC-3 在前、DTS 空格在后且被切开 → 数据轨、codec_id 记先到的 AC-3（多注册不提升）" {
  let sec = trs_pmt(pad=158, streams=[
    (0x81, 0x101, tar_reg_ac3() + tst_hex("050444545320")),
  ])
  trs_expect_reg_at(sec, 175)
  assert_eq(
    (sec[181], sec[182], sec[183], sec[184]),
    (0x05, 0x04, 0x44, 0x54),
    msg="切点后是 DTS 注册的 D T",
  )
  assert_eq(sec.length(), 191)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_expect_json(r, [
    ("data", 257L, None, Some("stream_type 0x81, registration AC-3")),
  ])
}

///|
async test "trs 跨包·异值冲突注册 DTS 空格在前、AC-3 在后且被切开（顺序互换）→ 数据轨、codec_id 记先到的 DTS 空格；AC-3 不提升为音频" {
  let sec = trs_pmt(pad=158, streams=[
    (0x81, 0x101, tst_hex("050444545320") + tar_reg_ac3()),
  ])
  assert_eq(
    (sec[175], sec[176], sec[177]),
    (0x05, 0x04, 0x44),
    msg="第一个注册是 DTS 空格",
  )
  trs_expect_reg_at(sec, 181)
  assert_eq(
    (sec[183], sec[184]),
    (0x41, 0x43),
    msg="切点后是 AC-3 注册的 A C",
  )
  assert_eq(sec.length(), 191)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_expect_json(r, [
    ("data", 257L, None, Some("stream_type 0x81, registration DTS ")),
  ])
}

///|
async test "trs 分开·残缺描述符：ES_info_length 5、注册只剩 05 04 41 43 2D，切点 183 落在第 2 字节后 → 节合法拼回、该 ES 数据轨、codec_id 不写注册" {
  let sec = trs_pmt(pad=164, streams=[(0x81, 0x101, tst_hex("050441432D"))])
  // 残缺注册在 181；切点 183 = 05 04 之后
  assert_eq(
    (sec[181], sec[182], sec[183]),
    (0x05, 0x04, 0x41),
    msg="切点后是残缺注册的第 3 字节 41",
  )
  assert_eq(sec.length(), 190)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    trs_pair(0x1000, sec, 183)
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  trs_expect_json(r, [("data", 257L, None, Some("stream_type 0x81"))])
}

///|
async test "trs 分开·整节未收全：只有起始包（切点 183）、续包永远不来 → 零轨、psi_scan truncated；读量按 2 包 376 推导 = (0,16)(0,376) 共 392" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned())
  assert_eq(f.length(), 376)
  let plan : Array[(Int64, Int32)] = [(0L, 16), (0L, 376)]
  let rd = tar_reader(f, plan)
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, plan, total=392L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_none_truncated(r)
}

// ───── 三、原样重复 / 同计数异内容无 PUSI / 计数跳变 / 适配字段中断 / 新起点恢复（分开验证；切点都在间隙 3）─────

///|
async test "trs 重复·续包原样重发（同 cc 1、同负载，拼完之后）→ 整包丢掉不断链，拼回音频；读量按 4 包 752 = (0,16)(0,512)(376,376) 共 904" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let b = tst_packet(0x1000, false, 1, sec[183:].to_owned())
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned()) +
    b +
    b
  let rd = tar_reader(f, trs_plan4())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan4(), total=904L)
  trs_one_audio(r)
}

///|
async test "trs 重复·首包原样重发在续包之前（起始 cc0 → 同 cc 0 同负载的起始包 → 续包 cc1）→ 在途的半节不断链，拼回音频；读量 904" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let a = tst_psi_packet(0x1000, 0, sec[0:183].to_owned())
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    a +
    a +
    tst_packet(0x1000, false, 1, sec[183:].to_owned())
  assert_eq(f.length(), 752)
  let rd = tar_reader(f, trs_plan4())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan4(), total=904L)
  trs_one_audio(r)
}

///|
async test "trs 断流·同计数异内容且无 PUSI（起始 cc0 → 垃圾 cc0 无 PUSI → 真续包 cc1）→ 旧片段作废、续包负载丢弃 → 零轨 truncated（不当真重复）" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned()) +
    trs_junk(0x1000, 0) +
    tst_packet(0x1000, false, 1, sec[183:].to_owned())
  let rd = tar_reader(f, trs_plan4())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan4(), total=904L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_none_truncated(r)
}

///|
async test "trs 断流·计数跳变（起始 cc0 → 续包 cc2）→ 续拼节作废、续包丢弃 → 零轨 truncated；读量 716" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned()) +
    tst_packet(0x1000, false, 2, sec[183:].to_owned())
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_none_truncated(r)
}

///|
async test "trs 断流·适配字段中断（起始 cc0 → afc 10、afl 1、discontinuity 置位、cc 7 → 真续包 cc1）→ 旧片段不沿用 → 零轨 truncated；读量 904" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let af = trs_af_only(0x1000, 7, afl=1, flags=0x80)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned()) +
    af +
    tst_packet(0x1000, false, 1, sec[183:].to_owned())
  let rd = tar_reader(f, trs_plan4())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan4(), total=904L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_none_truncated(r)
}

///|
async test "trs 不断链·只有适配字段且 afl 0xB7 占满、flags 0（不计数、无 discontinuity）夹在中间 → 续拼照常、拼回音频；读量 904" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  let af = trs_af_only(0x1000, 7, afl=0xB7, flags=0x00)
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned()) +
    af +
    tst_packet(0x1000, false, 1, sec[183:].to_owned())
  let rd = tar_reader(f, trs_plan4())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan4(), total=904L)
  trs_one_audio(r)
}

///|
async test "trs 恢复·旧片段作废后从新起点重开（垃圾 cc0 无 PUSI → 同 cc0 带负载起始、pointer 1 的新起点装满 184 → 续包 cc1，注册切在间隙 3）→ 拼回音频；读量按 5 包 940 = (0,16)(0,512)(376,564) 共 1092" {
  // pointer 1 占 2 字节 → 首包装 182 字节节 → pad 162 → 注册在 179 → 切点 182 = 注册第 3 字节后
  let sec = trs_pmt(pad=162, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 179)
  assert_eq(sec[182], 0x43)
  let restart = tst_packet(0x1000, true, 0, b"\x01\x00" + sec[0:182].to_owned())
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) +
    tst_psi_packet(0x1000, 0, sec[0:183].to_owned()) +
    trs_junk(0x1000, 0) +
    restart +
    tst_packet(0x1000, false, 1, sec[182:].to_owned())
  assert_eq(f.length(), 940)
  let plan : Array[(Int64, Int32)] = [(0L, 16), (0L, 512), (376L, 564)]
  let rd = tar_reader(f, plan)
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, plan, total=1092L)
  trs_one_audio(r)
}

// ───── 四、M2TS 192：五个间隙 + 整段在前包 / 后包对照 ─────

///|
async test "trs 跨包·M2TS 192 间隙 1：TP 头 4 字节 + 188 包，注册切在第 1 字节后 → 拼回音频、容器 m2ts=true；读量按 3 包 576 = (0,16)(0,512)(384,192) 共 720" {
  let sec = trs_pmt(pad=165, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 182)
  assert_eq(sec[183], 0x04)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  assert_eq(f.length(), 576)
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  trs_one_audio(r, m2ts=true)
}

///|
async test "trs 跨包·M2TS 192 间隙 2：注册切在第 2 字节后 → 拼回音频；读量 720" {
  let sec = trs_pmt(pad=164, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec[183], 0x41)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  trs_one_audio(r, m2ts=true)
}

///|
async test "trs 跨包·M2TS 192 间隙 3：注册切在第 3 字节后 → 拼回音频、容器 m2ts=true；读量 720" {
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec[183], 0x43)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  trs_one_audio(r, m2ts=true)
}

///|
async test "trs 跨包·M2TS 192 间隙 4：注册切在第 4 字节后 → 拼回音频；读量 720" {
  let sec = trs_pmt(pad=162, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec[183], 0x2D)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  trs_one_audio(r, m2ts=true)
}

///|
async test "trs 跨包·M2TS 192 间隙 5：注册切在第 5 字节后 → 拼回音频；读量 720" {
  let sec = trs_pmt(pad=161, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec[183], 0x33)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  trs_one_audio(r, m2ts=true)
}

///|
async test "trs 对照·M2TS 注册整段在前包：注册在偏移 17，切点 183 落在后一条 ES 的私有描述符里 → 音频 0x101 + 视频 0x100；读量 720" {
  let sec = trs_pmt(pad=0, streams=[
    (0x81, 0x101, tar_reg_ac3()),
    (0x1B, 0x100, trs_pad(170)),
  ])
  trs_expect_reg_at(sec, 17)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(true))
  trs_expect_json(r, [
    ("audio", 257L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
    ("video", 256L, Some("h264"), Some("stream_type 0x1B")),
  ])
}

///|
async test "trs 对照·M2TS 注册整段在后包（pad 176，切点 183）→ 拼回音频；读量 720" {
  let sec = trs_pmt(pad=176, streams=[(0x81, 0x101, tar_reg_ac3())])
  trs_expect_reg_at(sec, 193)
  let f = tst_m2ts(
    tst_psi_packet(0x0000, 0, trb_pat_to(0x1000)) + trs_pair(0x1000, sec, 183),
  )
  let rd = tar_reader(f, trs_plan_m3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan_m3(), total=720L)
  trs_one_audio(r, m2ts=true)
}

// ───── 五、多节目：同节目号两个 PMT PID、只有 PAT 授权的那个能出；多节 PAT 第二节目跨包 ─────

///|
/// 授权 PMT：节目 1 在 PID 0x100，ES 0x81 0x101 + AC-3（整节一包）
fn trs_authorized() -> Bytes {
  tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x81, 0x101, tar_reg_ac3()),
  ])
}

///|
/// 未授权 PMT：同节目号 1 却在 PAT 没列的 PID 0x200，ES 0x81 0x201 + AC-3
fn trs_unauthorized() -> Bytes {
  tar_pmt(program=1, version=0, pcr_pid=0x200, streams=[
    (0x81, 0x201, tar_reg_ac3()),
  ])
}

///|
async test "trs 多节目·未授权 PMT 在 PAT 之后到（PAT → 0x200 同号 PMT → 0x100 授权 PMT）→ 只出授权的 0x101 音频，0x201 不串入；读量 716" {
  let f = tst_psi_packet(0x0000, 0, trb_pat_to(0x100)) +
    tst_psi_packet(0x0200, 0, trs_unauthorized()) +
    tst_psi_packet(0x0100, 0, trs_authorized())
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_expect_json(r, [
    ("audio", 257L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  ])
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x100"))
  assert_eq(
    trb_program_tag(r, 2),
    None,
    msg="未授权的 0x200 不得成节目 2",
  )
}

///|
async test "trs 多节目·未授权 PMT 在 PAT 之前到（0x200 同号 PMT → PAT → 0x100 授权 PMT）→ 先攒着的同号异 PID 不被接回，仍只出 0x101；读量 716" {
  let f = tst_psi_packet(0x0200, 0, trs_unauthorized()) +
    tst_psi_packet(0x0000, 0, trb_pat_to(0x100)) +
    tst_psi_packet(0x0100, 0, trs_authorized())
  let rd = tar_reader(f, trs_plan3())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan3(), total=716L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_expect_json(r, [
    ("audio", 257L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  ])
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x100"))
  assert_eq(
    trb_program_tag(r, 2),
    None,
    msg="未授权的 0x200 不得成节目 2",
  )
}

///|
async test "trs 多节 PAT·第二节目的 PMT 跨包（PAT 节 0 / 节 1 同包 → PMT1 整包 → PMT2 起始 → PMT2 续包，注册切在间隙 3）→ 两个节目都出：0x100 视频 + 0x201 音频；读量按 4 包 752 = (0,16)(0,512)(376,376) 共 904" {
  let pmt2 = tar_pmt(
    program=2,
    version=0,
    pcr_pid=0x200,
    prog_desc=trs_pad(163),
    streams=[(0x81, 0x201, tar_reg_ac3())],
  )
  trs_expect_reg_at(pmt2, 180)
  let f = tst_packet(0x0000, true, 0, b"\x00" + tst_pat_s0() + tst_pat_s1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[(0x1B, 0x100, b"")]),
    ) +
    trs_pair(0x0200, pmt2, 183)
  assert_eq(f.length(), 752)
  let rd = tar_reader(f, trs_plan4())
  let r = @moodiainfo.probe(rd)
  trs_expect_reads(rd, trs_plan4(), total=904L)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  trs_expect_json(r, [
    ("video", 256L, Some("h264"), Some("stream_type 0x1B")),
    ("audio", 513L, Some("ac3"), Some("stream_type 0x81, registration AC-3")),
  ])
  assert_eq(trb_program_tag(r, 1), Some("pmt_pid 0x100, pcr_pid 0x100"))
  assert_eq(trb_program_tag(r, 2), Some("pmt_pid 0x200, pcr_pid 0x200"))
}

///|
async test "trs 夹具自检：填充描述符长度、注册偏移、整节 CRC 余 0、两包负载拼回等于整节（首包装满、填充只在续包尾）、适配字段包 188 字节、多节 PAT 两节各自 CRC 余 0、DTS 注册字节" {
  assert_eq(trs_pad(159).length(), 159)
  assert_eq(trs_pad(159)[1].to_int(), 157)
  let sec = trs_pmt(pad=163, streams=[(0x81, 0x101, tar_reg_ac3())])
  assert_eq(sec.length(), 190, msg="12 + 163 + (5 + 6) + 4")
  assert_eq(tar_crc32(sec), 0L)
  trs_expect_reg_at(sec, 180)
  // A = 47 b1 b2 b3 | 00 | sec[0:183]（装满 184）；B = 47 b1 b2 b3 | sec[183:] | 0xFF 填充
  let a = tst_psi_packet(0x1000, 0, sec[0:183].to_owned())
  let b = tst_packet(0x1000, false, 1, sec[183:].to_owned())
  assert_eq(a.length(), 188)
  assert_eq(a[4], 0x00)
  assert_eq(a[5:188].to_owned(), sec[0:183].to_owned())
  assert_eq(b[4:11].to_owned(), sec[183:].to_owned())
  assert_eq(b[11], 0xFF)
  assert_eq(
    a[5:188].to_owned() + b[4:11].to_owned(),
    sec,
    msg="两包负载拼回 = 整节",
  )
  assert_eq(trs_af_only(0x1000, 7, afl=1, flags=0x80).length(), 188)
  assert_eq(trs_af_only(0x1000, 7, afl=0xB7, flags=0x00).length(), 188)
  assert_eq(tar_crc32(tst_pat_s0()), 0L)
  assert_eq(tar_crc32(tst_pat_s1()), 0L)
  assert_eq(tar_crc32(trs_unauthorized()), 0L)
  assert_eq(
    trs_pmt(pad=0, streams=[(0x1B, 0x100, b"")]).length(),
    12 + 0 + 5 + 4,
    msg="pad 0 不带节目级描述符",
  )
  assert_eq(
    tst_hex("050444545320"),
    Bytes::from_array([0x05, 0x04, 0x44, 0x54, 0x53, 0x20]),
    msg="DTS 空格注册",
  )
}
