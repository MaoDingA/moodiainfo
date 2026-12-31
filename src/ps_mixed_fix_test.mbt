///|
// MPG 混合封装 9 败修订的新增回归 — 黑盒（公开 probe）。
// g1 非 320×240 与不同视频 ID（E2，MPEG-2 形 / MPEG-1 形）；g2 无头 / 不完整头（有头无扩展、有扩展无头）不猜尺寸；
// g3 合法头落在首窗之后（前置 600 字节填充 PES 按声明跳过、不读）：g3a 锁恰三读 0:16:16 / 0:512:512 / 658:45:45、实收 573，再断言完整尺寸；
//    g3b cap 520 > 每次请求 → 足读对照（同三读、完整尺寸）；g3c 仅给到 697 的 Reader（cut 698：第三读 658 要 45 只给 40，扩展末字节在 698 未拿齐）→ 锁前两读、真实短读、
//    后续每次请求与返回上界（可能重试补负载 / 取 B9，不设恰三读）、truncated、不猜尺寸；
// g4 迟到冲突表 + 其后同号 PES 但头不完整（此前实证完整）→ 仍按实证；g5 伪头（序列起始码后字节不合法）与加扰负例。
// 每案独立、先打印再断言、锁轨数 / 来源 / 宽高 / 读量；不按实得倒填。
// 复用同包 MPEG-1/2 形混合回归（pmv_psm / pmv_m2v_first / pmv_facts / pmv_reqs）、漏证补测（pp_tracks）、MPEG-1 夹具（pmg_pack1 / pmg_pes1）、
// ps_test（pst_pack / pst_sys / pst_sys_entries_a / pst_pes / pst_hex / pst_reader / pst_tag）、ps_video_test（psv_pes_e0 / psv_pes_vid / psv_seq_hdr / psv_seq_ext）、
// ts_slot_epoch_test（TseShortReader）。

///|
/// 某视频 ID 的轨：「轨数/编码 宽x高 cid=…」（codec 缺则 none）
fn fx_track(r : @moodiainfo.Report, sid : Int32) -> String {
  let mut n = 0
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == sid {
          n = n + 1
          out = (match v.codec {
              Some(c) => c
              None => "none"
            }) +
            " " +
            v.width.to_string() +
            "x" +
            v.height.to_string() +
            " cid=" +
            (match v.codec_id {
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
fn fx_scan(r : @moodiainfo.Report) -> String {
  match pst_tag(r, "ps_scan") {
    Some(s) => s
    None => ""
  }
}

///|
fn fx_head(w : Int32, h : Int32) -> Bytes {
  psv_seq_hdr(w, h) + psv_seq_ext()
}

///|
/// g3 件：PSM 0x02→E0 + 600 字节填充 PES（按声明跳过）+ E0 完整头 PES + B9（703 字节，E0 在 658）
fn fx_g3_file() -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
  pst_pes("BE", Bytes::make(600, 0xFF)) +
  psv_pes_e0(fx_head(320, 240), pts_dts=true) +
  pst_hex("000001B9")
}

///|
/// 读记录串：三元组、次数、实收总量
fn fx_reads(rd : TseShortReader) -> String {
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  "reqs=" +
  pmv_reqs(rd) +
  " reads=" +
  rd.log.length().to_string() +
  " got_total=" +
  total.to_string()
}

///|
/// 仅在 cut_at 起实际少给的 Reader：at < cut_at 时给 min(可读, cut_at − at)，at ≥ cut_at 给 0；记录 (at, want, got)
struct FxCutReader {
  data : Bytes
  cut_at : Int64
  mut calls : Int32
  log : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for FxCutReader with fn length(self : FxCutReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FxCutReader with fn read(
  self : FxCutReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n = @moodiainfo.readable_count(
    length=self.data.length().to_int64(),
    at~,
    len~,
  )
  let room = if at < self.cut_at { (self.cut_at - at).to_int() } else { 0 }
  let give = if n <= room { n } else { room }
  self.log.push((at, len, give))
  self.data[at.to_int():(at + give.to_int64()).to_int()].to_owned()
}

///|
fn fx_cut_reads(rd : FxCutReader) -> String {
  let mut out = "reqs="
  let mut total = 0L
  for e in rd.log {
    out = out +
      " " +
      e.0.to_string() +
      ":" +
      e.1.to_string() +
      ":" +
      e.2.to_string()
    total = total + e.2.to_int64()
  }
  out +
  " reads=" +
  rd.log.length().to_string() +
  " got_total=" +
  total.to_string()
}

///|
async test "g1a）非 320×240、不同视频 ID E2（MPEG-2 形）：PSM 0x02→E2 + 完整头 720×576 PES → 一条 E2 mpeg2video 720x576，cid 来自映射" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE2)]) +
    psv_pes_vid("E2", fx_head(720, 576)) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX g1a " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(r.tracks.length(), 1, msg="单轨；实得 " + pp_tracks(r))
  assert_eq(
    fx_track(r, 0xE2),
    "1/mpeg2video 720x576 cid=stream_type 0x02",
    msg="E2 按实证 720x576、cid 保留映射；实得 " + fx_track(r, 0xE2),
  )
}

///|
async test "g1b）不同视频 ID E2（MPEG-1 形、无 PSM）：完整头 704×480 → 回退轨 E2 mpeg2video 704x480" {
  let f = pmg_pack1() +
    pmg_pes1("E2", fx_head(704, 480), ts=3) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX g1b " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(r.tracks.length(), 1, msg="单轨；实得 " + pp_tracks(r))
  assert_eq(
    fx_track(r, 0xE2),
    "1/mpeg2video 704x480 cid=stream_id 0xE2, sequence_extension identifier 1",
    msg="回退轨按实证；实得 " + fx_track(r, 0xE2),
  )
}

///|
async test "g2）不完整头不猜尺寸（PSM 0x02→E0）：有头无扩展 / 有扩展无头 → 声明轨 mpeg2video 0x0；完整头 → 320x240" {
  let mk = fn(pay : Bytes) -> Bytes {
    pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(pay, pts_dts=true) +
    pst_hex("000001B9")
  }
  let r1 = @moodiainfo.probe(pst_reader(mk(psv_seq_hdr(320, 240))))
  let r2 = @moodiainfo.probe(pst_reader(mk(psv_seq_ext())))
  let r3 = @moodiainfo.probe(pst_reader(mk(fx_head(320, 240))))
  println("ET FX g2 hdr-only " + pp_tracks(r1) + " | " + pmv_facts(r1))
  println("ET FX g2 ext-only " + pp_tracks(r2) + " | " + pmv_facts(r2))
  println("ET FX g2 full " + pp_tracks(r3) + " | " + pmv_facts(r3))
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="有头无扩展：不猜尺寸；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    fx_track(r2, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="有扩展无头：不猜尺寸；实得 " + fx_track(r2, 0xE0),
  )
  assert_eq(
    fx_track(r3, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="完整头：实证尺寸；实得 " + fx_track(r3, 0xE0),
  )
}

///|
async test "g3a）合法头落在首窗之后（填充 PES 按声明跳过、不读）：恰三读 0:16:16 / 0:512:512 / 658:45:45、实收 573 → 先锁读量，再断言完整尺寸 320x240" {
  let f = fx_g3_file()
  let rd : TseShortReader = { data: f, cap: 1000000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET FX g3a len=" +
    f.length().to_string() +
    " " +
    fx_reads(rd) +
    " | " +
    pp_tracks(r) +
    " | " +
    pmv_facts(r),
  )
  assert_eq(f.length(), 703, msg="件长 703")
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
    (658L, 45, 45),
    msg="第三读 658 起 45 字节（PES 头 + 序列头 + 扩展）；实得 " +
      fx_reads(rd),
  )
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  assert_eq(
    total,
    573L,
    msg="实收 573（填充按声明跳过、不等于件长）；实得 " +
      fx_reads(rd),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="跨窗口补齐头 → 完整尺寸；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "g3b）足读对照：cap 520 大于每次请求（最大 512）→ 无短读，同三读 658:45:45、完整尺寸 320x240、无 truncated" {
  let f = fx_g3_file()
  let rd : TseShortReader = { data: f, cap: 520, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET FX g3b " + fx_reads(rd) + " | " + pp_tracks(r) + " | " + pmv_facts(r),
  )
  assert_eq(rd.log.length(), 3, msg="恰三读；实得 " + fx_reads(rd))
  assert_eq(
    rd.log[2],
    (658L, 45, 45),
    msg="第三读足量；实得 " + fx_reads(rd),
  )
  assert_true(
    !fx_scan(r).contains("truncated"),
    msg="足读无 truncated；实得 " + fx_scan(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="足读 → 完整尺寸；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "g3c）真实短读：仅给到 697（cut 698）→ 先用长度 / B9 / 完整头定位核切点，再锁前两读、真实短读 658:45:40（扩展末字节在 698 未拿齐）、后续每次请求与返回上界、truncated、声明轨不猜尺寸 0x0" {
  let f = fx_g3_file()
  // 切点定位：703 字节、E0 PES 在 658、PES 头 19（6 + 3 + 10）→ 序列头 [677,689)、扩展 [689,699)、B9 [699,703)
  assert_eq(f.length(), 703, msg="件长 703")
  assert_eq(pst_hex("000001E0"), f[658:662].to_owned(), msg="E0 PES 在 658")
  assert_eq(pst_hex("000001B9"), f[699:703].to_owned(), msg="B9 在 [699,703)")
  assert_eq(
    pst_hex("000001B5"),
    f[689:693].to_owned(),
    msg="序列扩展起始码在 689（扩展末字节在 698）",
  )
  let rd : FxCutReader = { data: f, cut_at: 698L, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println(
    "ET FX g3c " +
    fx_cut_reads(rd) +
    " | " +
    pp_tracks(r) +
    " | " +
    pmv_facts(r),
  )
  assert_true(
    rd.log.length() >= 3,
    msg="至少三读；实得 " + fx_cut_reads(rd),
  )
  assert_eq(
    rd.log[0],
    (0L, 16, 16),
    msg="首读嗅探；实得 " + fx_cut_reads(rd),
  )
  assert_eq(
    rd.log[1],
    (0L, 512, 512),
    msg="首窗 512；实得 " + fx_cut_reads(rd),
  )
  assert_eq(
    rd.log[2],
    (658L, 45, 40),
    msg="真实短读：658 要 45 只给 40（658 + 40 = 698 < 699：扩展末字节未拿齐）；实得 " +
      fx_cut_reads(rd),
  )
  // 后续每次请求（可能重试 658 补负载、再从 699 取 B9…）：起点 ≥ 658、实收不超过切点余量、实收 ≤ 请求
  for i in 3..<rd.log.length() {
    let e = rd.log[i]
    assert_true(
      e.0 >= 658L,
      msg="后续读起点 ≥ 658；第 " +
        i.to_string() +
        " 读 " +
        e.0.to_string(),
    )
    let bound = if e.0 < 698L { 698L - e.0 } else { 0L }
    assert_true(
      e.2.to_int64() <= bound && e.2 <= e.1,
      msg="后续读实收 ≤ 切点余量且 ≤ 请求；第 " +
        i.to_string() +
        " 读 " +
        e.0.to_string() +
        ":" +
        e.1.to_string() +
        ":" +
        e.2.to_string(),
    )
  }
  assert_true(
    fx_scan(r).contains("truncated"),
    msg="短读 → truncated；实得 " + fx_scan(r),
  )
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="未拿齐头 + 扩展 → 不猜尺寸；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "g4）前段已证 320x240 → 迟到冲突表 0x1B→E0 + 其后同号 PES 但头不完整 → 仍按实证 mpeg2video 320x240、来源可核、单轨" {
  let f = pmg_pack1() +
    pmg_pes1("E0", fx_head(320, 240), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(pst_hex("0000010000FF1234"), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX g4 " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(r.tracks.length(), 1, msg="单轨；实得 " + pp_tracks(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_id 0xE0, sequence_extension identifier 1",
    msg="冲突声明不得报 h264、实证优先；实得 " +
      fx_track(r, 0xE0),
  )
}

///|
async test "g5a）伪头负例（PSM 0x02→E0，负载以序列起始码开头但字节不合法）→ 不猜尺寸 0x0，不出回退尺寸" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(
      pst_hex("000001B3000000000000000000000000000000000"),
      pts_dts=true,
    ) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX g5a " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="伪头不猜尺寸；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "g5b）加扰负例：有表（0x02→E0，加扰 PES）→ 声明轨 0x0 不猜尺寸；无表加扰 → 不出回退轨" {
  let f1 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(fx_head(320, 240), pts_dts=true, scramble=1) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let f2 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(fx_head(320, 240), pts_dts=true, scramble=1) +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(f2))
  println("ET FX g5b with-map " + pp_tracks(r1) + " | " + pmv_facts(r1))
  println("ET FX g5b no-map " + pp_tracks(r2) + " | " + pmv_facts(r2))
  assert_eq(
    fx_track(r1, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="有表加扰：不猜尺寸；实得 " + fx_track(r1, 0xE0),
  )
  assert_eq(
    r2.tracks.length(),
    0,
    msg="无表加扰：不出回退轨；实得 " + pp_tracks(r2),
  )
}

///|
async test "h1）同一有效表内合法拆两包（0x02→E0：首包给序列头前 5 字节、次包给余下序列头 + 扩展）→ 应得尺寸 320x240" {
  let hdr = fx_head(320, 240)
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX h1 " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 320x240 cid=stream_type 0x02",
    msg="同表合法拆包应拼齐；实得 " + fx_track(r, 0xE0),
  )
}

///|
async test "h2）相同前缀遇不相容表变更不得拼（无表时首包给序列头前 5 字节 → 迟到表 0x1B→E0 → 次包给余下 + 扩展）→ 声明轨 h264 0x0、不拼残头" {
  let hdr = fx_head(320, 240)
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX h2 " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/h264 0x0 cid=stream_type 0x1B",
    msg="不相容表切换后不拼残头、不猜尺寸；实得 " +
      fx_track(r, 0xE0),
  )
}

///|
async test "h3）拼接中加扰不得采（0x02→E0：首包给序列头前 5 字节、次包加扰给余下 + 扩展）→ 声明轨 0x0" {
  let hdr = fx_head(320, 240)
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(hdr[0:5].to_owned(), pts_dts=true) +
    psv_pes_e0(hdr[5:].to_owned(), pts_dts=true, scramble=1) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET FX h3 " + pp_tracks(r) + " | " + pmv_facts(r))
  assert_eq(
    fx_track(r, 0xE0),
    "1/mpeg2video 0x0 cid=stream_type 0x02",
    msg="拼接中加扰不采、不猜尺寸；实得 " + fx_track(r, 0xE0),
  )
}
