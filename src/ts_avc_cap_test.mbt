///|
// ts_avc_cap_test.mbt — 黑盒（公开 probe + JSON）：H.264 分包漏读（ts_avc_cap1）。
// 口径：同一 H.264 PES 负载 4101 字节（PES 头 14 字节）、首个完整可信 SPS 在负载 4088 处闭合（下一起始码 00 00 01 落在 4088–4090，
// 全在 4096 单流上限之内），不管 TS 分包切在哪里（默认 184 字节 / 恰切在负载 4096 处）、188 或 192、PES 声明长度正确或视频 len=0，
// 重组字节相同，就该读到同一份事实：64×64、色彩 1/1/1 有限范围、帧率 10/1；不读窗外字节——SPS 闭合落在上限前（4088）是阳性，
// 闭合恰在上限（起始码跨 4096 / 整个在窗外）或之后、以及截断未闭合都是阴性。4096 恰满与早闭合保留阳性。
// 助手复用 ts_avc_color_test（tvc_bt709_limited：64×64 / 8 bit / 420 / 帧率 10/1 / 1/1/1 有限范围）、ts_es_test（tse_pes / tse_split /
// tse_psi / tse_cat / tse_reader / tse_annexb / tse_video）、ts_hevc2_test（tz_split_at / tz_reassemble）、ts_ac3reg_test（tar_pat1 / tar_pmt）、
// ts_test（tst_null_packet / tst_m2ts）、ts_slot_epoch_test（TseShortReader / TseIoReader / tse_tag）。

///|
/// 负载：AUD(5) → filler NAL(00 00 01 0C + FF…) → SPS（00 00 01 + sps，sps 自带 NAL 头 67），SPS 的下一个起始码恰从 close_at 开始
/// （closed = false：SPS 后只剩 FF，没有下一起始码 = 截断未闭合）；总长 total
fn tac_payload(
  close_at~ : Int32,
  total~ : Int32,
  closed~ : Bool = true,
) -> Bytes raise {
  let sps = tvc_bt709_limited()
  assert_eq(sps[0].to_int() & 0x1F, 7, msg="sps 自带 NAL 头 67")
  let sps_start = close_at - 3 - sps.length()
  assert_true(sps_start >= 9, msg="filler 区不够")
  let mut p = b"\x00\x00\x01\x09\x10"
  p = p + b"\x00\x00\x01\x0C"
  let mut k = p.length()
  while k < sps_start {
    p = p + b"\xFF"
    k = k + 1
  }
  assert_eq(p.length(), sps_start)
  p = p + b"\x00\x00\x01" + sps
  assert_eq(p.length(), close_at, msg="SPS 恰在 close_at 闭合")
  if closed {
    if total >= close_at + 15 {
      p = p +
        b"\x00\x00\x01\x68\xCE\x38\x80" +
        b"\x00\x00\x01\x65\x88\x84\x00\x21"
    } else {
      p = p + b"\x00\x00\x01\x65\x88"
    }
  }
  while p.length() < total {
    p = p + b"\xFF"
  }
  assert_eq(p.length(), total)
  p
}

///|
/// PES：视频 stream_id 0xE0、PTS 在（头 14 字节）；bounded = 声明长度正确，否则视频 len=0
fn tac_pes(payload : Bytes, bounded~ : Bool) -> Bytes {
  tse_pes(0xE0, payload~, len=if bounded { -1 } else { 0 }, pts=Some(90000L))
}

///|
/// 文件包列表（不含补空包）：空包 → PAT → PMT（AVC 0x101）→ PES 切包（cut：恰在负载 4096 处切；否则默认 184）
fn tac_pkts(pes : Bytes, cut~ : Bool) -> (Array[Bytes], Array[Bytes]) raise {
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[(0x1B, 0x101, b"")]),
    ),
  ]
  let es_pkts = if cut && pes.length() > 14 + 4096 {
    tz_split_at(pes, [14 + 4096], cc0=3, pid=0x101).0
  } else {
    tse_split(0x101, pes, cc0=3)
  }
  let all = head.copy()
  for p in es_pkts {
    all.push(p)
  }
  (all, es_pkts)
}

///|
/// 补空包到恰 64 包（读窗 = 文件尾）再拼；m2ts 可选
fn tac_file(pkts : Array[Bytes], m2ts~ : Bool = false) -> Bytes raise {
  let all = pkts.copy()
  while all.length() < 64 {
    all.push(tst_null_packet())
  }
  assert_eq(all.length(), 64)
  let out = tse_cat(all)
  if m2ts {
    tst_m2ts(out)
  } else {
    out
  }
}

///|
/// 0x101 视频轨事实字串："WxH color=p/t/m/r fr=num/den"
fn tac_facts(r : @moodiainfo.Report) -> String raise {
  let v = tse_video(r, 0x101)
  let c = match v.color {
    Some(x) => {
      let p = match x.primaries {
        Some(n) => n.to_string()
        None => "none"
      }
      let t = match x.transfer {
        Some(n) => n.to_string()
        None => "none"
      }
      let m = match x.matrix {
        Some(n) => n.to_string()
        None => "none"
      }
      let fr = match x.full_range {
        Some(b) => b.to_string()
        None => "none"
      }
      p + "/" + t + "/" + m + "/" + fr
    }
    None => "absent"
  }
  let fr = match v.frame_rate {
    Some(x) => x.num.to_string() + "/" + x.den.to_string()
    None => "none"
  }
  v.width.to_string() + "x" + v.height.to_string() + " color=" + c + " fr=" + fr
}

///|
/// 一场的完整检查：重组字节同原 PES、轨 1 条、无 psi_scan、cc_jump 0、请求 3 次（0:16 → 0:512 → 376:11656）、事实字串
async fn tac_scene(
  close_at~ : Int32,
  total~ : Int32,
  closed~ : Bool = true,
  cut~ : Bool,
  m2ts~ : Bool,
  bounded~ : Bool,
) -> String {
  let pes = tac_pes(tac_payload(close_at~, total~, closed~), bounded~)
  let (pkts, es) = tac_pkts(pes, cut~)
  let n = es.length()
  // 只重组 PES 的那 n 个包（头部空包 / PAT / PMT 不算）
  let re = tz_reassemble(es)
  // tse_split 给末包补 0xFF 填充（afc=1），重组 = 原 PES + 填充；只核前 pes.length() 字节逐字同
  assert_true(
    re.length() >= pes.length(),
    msg="重组长度 re=\{re.length()} pes=\{pes.length()} pkts=\{n}",
  )
  let mut same = true
  let mut i = 0
  while i < pes.length() {
    if re[i] != pes[i] {
      same = false
    }
    i = i + 1
  }
  assert_true(same, msg="重组字节与原 PES 逐字同")
  let f = tac_file(pkts, m2ts~)
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 1, msg="AVC 一条轨")
  assert_eq(tse_tag(r, "psi_scan"), "", msg="PSI 完整、无扫描注记")
  let st = tse_tag(r, "ts_packet_stats")
  assert_true(st.contains("cc_jump 0"), msg=st)
  assert_eq(rd.log.length(), 3, msg="头 16 + 首窗 512 + 其余到文件尾")
  assert_eq(rd.log[0], (0L, 16, 16))
  assert_eq(rd.log[1], (0L, 512, 512))
  if !m2ts {
    assert_eq(
      rd.log[2],
      (376L, 11656, 11656),
      msg="188：其余 62 包一次读全",
    )
  }
  let facts = tac_facts(r)
  println(
    "ET TAC close=\{close_at} total=\{total} closed=\{closed} cut=\{cut} m2ts=\{m2ts} bounded=\{bounded} pkts=\{n} bytes=\{f.length()} \{facts} stats=\{st}",
  )
  facts
}

///|
async test "tac1）主例四对：负载 4101 / 头 14 / SPS 闭合 4088 × {188, 192} × {声明长度正确, 视频 len=0} × {默认 184 分包, 恰切在负载 4096} → 全部 64x64 color=1/1/1/false fr=10/1；重组逐字同；JSON 同" {
  let variants : Array[(Bool, Bool, Bool)] = [
    (false, false, false),
    (false, false, true),
    (false, true, false),
    (false, true, true),
    (true, false, false),
    (true, false, true),
    (true, true, false),
    (true, true, true),
  ]
  let mut k = 0
  let got : Array[String] = []
  let jsons : Array[String] = []
  while k < variants.length() {
    let (m2ts, bounded, cut) = variants[k]
    got.push(tac_scene(close_at=4088, total=4101, cut~, m2ts~, bounded~))
    let pes = tac_pes(tac_payload(close_at=4088, total=4101), bounded~)
    let (pkts, _) = tac_pkts(pes, cut~)
    let r = @moodiainfo.probe(tse_reader(tac_file(pkts, m2ts~)))
    jsons.push(r.to_json().stringify())
    k = k + 1
  }
  let mut all = "ET TAC1 all variants:"
  k = 0
  while k < got.length() {
    all = all + " [" + k.to_string() + "] " + got[k]
    k = k + 1
  }
  println(all)
  k = 0
  while k < variants.length() {
    assert_eq(got[k], "64x64 color=1/1/1/false fr=10/1", msg="variant \{k}")
    let j = jsons[k]
    assert_true(
      j.contains("\"width\": 64") || j.contains("\"width\":64"),
      msg=j,
    )
    assert_true(
      j.contains("\"height\": 64") || j.contains("\"height\":64"),
      msg=j,
    )
    assert_true(
      j.contains("\"primaries\": 1") || j.contains("\"primaries\":1"),
      msg=j,
    )
    assert_true(
      j.contains("\"full_range\": false") || j.contains("\"full_range\":false"),
      msg=j,
    )
    k = k + 1
  }
}

///|
async test "tac2）保留阳性：4096 恰满（负载 4096、SPS 闭合 4088）与早闭合（闭合 100、负载 4101）→ 两种切法都 64x64 color=1/1/1/false fr=10/1" {
  let a1 = tac_scene(
    close_at=4088,
    total=4096,
    cut=false,
    m2ts=false,
    bounded=false,
  )
  assert_eq(
    a1,
    "64x64 color=1/1/1/false fr=10/1",
    msg="4096 恰满 · 默认 184",
  )
  let a2 = tac_scene(
    close_at=4088,
    total=4096,
    cut=true,
    m2ts=false,
    bounded=true,
  )
  assert_eq(
    a2,
    "64x64 color=1/1/1/false fr=10/1",
    msg="4096 恰满 · 恰切 4096",
  )
  let b1 = tac_scene(
    close_at=100,
    total=4101,
    cut=false,
    m2ts=false,
    bounded=false,
  )
  assert_eq(
    b1,
    "64x64 color=1/1/1/false fr=10/1",
    msg="早闭合 · 默认 184",
  )
  let b2 = tac_scene(
    close_at=100,
    total=4101,
    cut=true,
    m2ts=true,
    bounded=true,
  )
  assert_eq(
    b2,
    "64x64 color=1/1/1/false fr=10/1",
    msg="早闭合 · 恰切 4096 / 192 / 有界",
  )
}

///|
async test "tac3）阴性不借窗外字节：闭合起始码跨上限（4094，第三字节在窗外）、整个在窗外（4096）、更后（4200）、截断未闭合 → 两种切法都 0x0 color=absent fr=none（轨在、重组仍逐字同）" {
  let c1 = tac_scene(
    close_at=4094,
    total=4101,
    cut=false,
    m2ts=false,
    bounded=false,
  )
  assert_eq(c1, "0x0 color=absent fr=none", msg="闭合跨上限 · 默认 184")
  let c2 = tac_scene(
    close_at=4094,
    total=4101,
    cut=true,
    m2ts=false,
    bounded=false,
  )
  assert_eq(
    c2,
    "0x0 color=absent fr=none",
    msg="闭合跨上限 · 恰切 4096",
  )
  let d1 = tac_scene(
    close_at=4096,
    total=4110,
    cut=false,
    m2ts=false,
    bounded=false,
  )
  assert_eq(d1, "0x0 color=absent fr=none", msg="闭合整个在窗外 4096")
  let d2 = tac_scene(
    close_at=4096,
    total=4110,
    cut=true,
    m2ts=false,
    bounded=false,
  )
  assert_eq(
    d2,
    "0x0 color=absent fr=none",
    msg="闭合整个在窗外 4096 · 恰切",
  )
  let e1 = tac_scene(
    close_at=4200,
    total=4220,
    cut=false,
    m2ts=false,
    bounded=false,
  )
  assert_eq(e1, "0x0 color=absent fr=none", msg="闭合在 4200")
  let f1 = tac_scene(
    close_at=4088,
    total=4101,
    closed=false,
    cut=false,
    m2ts=false,
    bounded=false,
  )
  assert_eq(f1, "0x0 color=absent fr=none", msg="截断未闭合")
  let f2 = tac_scene(
    close_at=4088,
    total=4101,
    closed=false,
    cut=true,
    m2ts=false,
    bounded=false,
  )
  assert_eq(f2, "0x0 color=absent fr=none", msg="截断未闭合 · 恰切")
}

///|
async test "tac4）短读与 Io：短读（每次 ≤1000）第三窗只得 1000 → PSI 齐后仍读到尾、事实照常出；第三读（376 起）抛 Io → probe 原样抛 ReaderError::Io" {
  let pes = tac_pes(tac_payload(close_at=4088, total=4101), bounded=false)
  let (pkts, _) = tac_pkts(pes, cut=false)
  let f = tac_file(pkts, m2ts=false)
  let rs : TseShortReader = { data: f, cap: 1000, calls: 0, log: [], }
  let r = @moodiainfo.probe(rs)
  println(
    "ET TAC4 short calls=\{rs.calls} third=\{rs.log[2].0}:\{rs.log[2].1}:\{rs.log[2].2} tracks=\{r.tracks.length()} \{tac_facts(r)}",
  )
  // PSI 齐后仍有本质流要统计载荷 → 短读 reader 每次只得 1000、按整包前进 940，读到文件尾（15 次）；轨在、不崩
  assert_eq(rs.log.length(), 15)
  assert_eq(rs.log[2], (376L, 11656, 1000))
  assert_eq(rs.log[14].0 + rs.log[14].2.to_int64(), f.length().to_int64())
  assert_eq(r.tracks.length(), 1)
  // 读到尾 → PES 在文件尾闭合，SPS 完整 → 尺寸 / 色彩 / 帧率照常出
  assert_eq(tac_facts(r), "64x64 color=1/1/1/false fr=10/1")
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
