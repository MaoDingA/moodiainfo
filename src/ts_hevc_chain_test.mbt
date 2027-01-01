///|
// ts_hevc_chain_test.mbt — TS 视频轨（HEVC 0x24 / AVC 同路径）的时长 / 帧率 / 码率来自 PES PTS 链：
// (1) 首 PCR 带 discontinuity 标志（ffmpeg 复用器常见写法）会让时序按 time_base 分段，之后 PTS 链在 90 kHz 时基上连续 →
//     两段合并后仍是完美格点 → 时长照给；(2) 长流（> 65 个 PTS，超出精确集合上限）→ 锚点 gcd 格点证明仍精确；
// (3) PTS 真复位（段 2 的时间戳落回不相关的位置）→ 留空。黑盒经公开 probe；助手复用 ts_eac3_test / ts_ac3reg_test。

///|
/// 一条视频 PES（stream_id 0xE0、PTS-only 头、有界长度）装进一包（载荷 100 字节）
fn thc_pes_packet(pid : Int32, cc : Int32, pts : Int64) -> Bytes raise {
  // 33 位 PTS：'0010' + PTS[32..30] + marker，PTS[29..22]，marker + PTS[21..15]（高 7 位），PTS[14..7]，marker + PTS[6..0]
  let b = Bytes::makei(5, fn(k) {
    if k == 0 {
      (0x21L | (((pts >> 30) & 7L) << 1)).to_byte()
    } else if k == 1 {
      ((pts >> 22) & 0xFFL).to_byte()
    } else if k == 2 {
      ((((pts >> 15) & 0x7FL) << 1) | 1L).to_byte()
    } else if k == 3 {
      ((pts >> 7) & 0xFFL).to_byte()
    } else {
      (((pts & 0x7FL) << 1) | 1L).to_byte()
    }
  })
  let body = Bytes::from_array([0x80, 0x80, 0x05]) + b
  // 载荷装满整包（4 头 + 14 PES 头 + 170 载荷 = 188），有界 PES 长度精确闭合
  let payload = Bytes::makei(170, fn(i) { (i & 0x7F).to_byte() })
  let plen = body.length() + payload.length()
  let pes = Bytes::from_array([0x00, 0x00, 0x01, 0xE0]) +
    Bytes::from_array([((plen >> 8) & 0xFF).to_byte(), (plen & 0xFF).to_byte()]) +
    body +
    payload
  let flags : Int32 = 0x40
  let hdr = Bytes::from_array([
    0x47,
    (flags | ((pid >> 8) & 0x1F)).to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | (cc & 0x0F)).to_byte(),
  ])
  let pad = 184 - pes.length()
  if pad != 0 {
    fail("PES 应恰好装满整包")
  }
  hdr + pes
}

///|
/// 一条 PCR 包（afc = 11：适配字段带 PCR；disc = discontinuity_indicator），只适配字段无载荷
fn thc_pcr_packet(pid : Int32, cc : Int32, base : Int64, disc~ : Bool) -> Bytes {
  // PCR_base 33 位占前 5 字节（高 33 位），第 6 字节高 1 位 = base 最低位、低 7 位 reserved + ext（这里 0）
  let pcr = Bytes::makei(6, fn(k) {
    if k < 5 {
      ((base >> ((4 - k) * 8)) & 0xFFL).to_byte()
    } else {
      ((base & 1L) << 7).to_byte()
    }
  })
  let flags : Int32 = if disc { 0x90 } else { 0x10 }
  let afl : Int32 = 183
  let af_head = Bytes::from_array([afl.to_byte(), flags.to_byte()])
  let stuffing = Bytes::makei(176, fn(_) { 0xFF })
  let af = af_head + pcr + stuffing
  let head = Bytes::from_array([
    0x47,
    ((pid >> 8) & 0x1F).to_byte(),
    (pid & 0xFF).to_byte(),
    (0x20 | (cc & 0x0F)).to_byte(),
  ])
  head + af
}

///|
/// N 个视频 PES（PTS = start + i × 3600），第 `pcr_after` 个 PES 之后放一个带 discontinuity 的 PCR、再隔 8 个 PES 放第二个 PCR；
/// pcr_after = 0 表示不放 PCR。pts_reset：段 2（第二个 PCR 之后）的 PTS 改为另一段无关的值
fn thc_stream(
  n : Int32,
  pcr_after~ : Int32,
  pts_reset~ : Bool = false,
) -> Bytes raise {
  // ES / PCR 在 0x101（PMT 自己占 0x0100，不能复用）
  let pid = 0x101
  let streams : Array[(Int32, Int32, Bytes)] = [(0x24, pid, b"")]
  // 两个空包打头：PAT / PMT 落到第 3 / 4 包（头窗 528 字节收不齐 PSI，扫描会继续读——与真实复用器一致）
  let mut out = tar_null() +
    tar_null() +
    tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=pid, streams~),
    )
  let mut cc = 0
  let mut i = 0
  let pcr2_at = if pcr_after > 0 { pcr_after + 8 } else { -1 }
  while i < n {
    let mut pts = 133200L + i.to_int64() * 3600L
    if pts_reset && pcr2_at >= 0 && i >= pcr2_at {
      // 段 2 的 PTS 落回 1000 起的另一段（与段 1 不连续、与格点不对齐）
      pts = 1000L + (i - pcr2_at).to_int64() * 3600L
    }
    out = out + thc_pes_packet(pid, cc, pts)
    cc = (cc + 1) & 0x0F
    i = i + 1
    if i == pcr_after {
      out = out + thc_pcr_packet(pid, cc, 70200L, disc=true)
      cc = (cc + 1) & 0x0F
    }
    if i == pcr2_at {
      out = out + thc_pcr_packet(pid, cc, 73800L, disc=false)
      cc = (cc + 1) & 0x0F
    }
  }
  out + tar_null()
}

///|
/// 帧率 = 90000 / 3600（约分后 25/1）
fn thc_frame_rate_25(fr : @moodiainfo.Rational?) -> Unit raise {
  match fr {
    Some(r) => assert_eq((r.num, r.den), (25L, 1L))
    None => fail("帧率应为 25/1")
  }
}

///|
fn thc_video(r : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) => return v
      _ => ()
    }
  }
  fail("没有视频轨")
}

///|
async test "TS HEVC（0x24）50 个 PES、首 PCR 带 discontinuity → 时序分两段，PTS 链连续且合并后为完美格点 → 时长 50×3600/90000 = 2 s、帧率 90000/3600 = 25、码率 = 闭合 PES 字节 × 8 ÷ 2 s；单段 > 65 个 PTS（150 帧）同样精确 6 s" {
  let f = thc_stream(50, pcr_after=2)
  let r = cp_probe(f)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  let v = thc_video(r)
  assert_eq(v.codec, Some("hevc"))
  assert_eq(v.duration, Some({ units: 180000, timescale: 90000, }))
  thc_frame_rate_25(v.frame_rate)
  // 码率：50 × 170 字节 × 8 ÷ 2 s
  assert_eq(v.bitrate, Some(34000L))
  // 150 帧（> 65 个 PTS）：单段、锚点 gcd 证明 → 6 s
  let r2 = cp_probe(thc_stream(150, pcr_after=0))
  let v2 = thc_video(r2)
  assert_eq(v2.duration, Some({ units: 540000, timescale: 90000, }))
  thc_frame_rate_25(v2.frame_rate)
  // 10 帧：短链（两个 PCR 都不在）照给
  let v3 = thc_video(cp_probe(thc_stream(10, pcr_after=0)))
  assert_eq(v3.duration, Some({ units: 36000, timescale: 90000, }))
}

///|
async test "TS 视频 PTS 链反例：time_base 分段后段 2 的 PTS 复位到无关位置（边界非正 / 格点不成立）→ 时长 / 帧率留空，轨照出；码率留空" {
  let r = cp_probe(thc_stream(50, pcr_after=2, pts_reset=true))
  let v = thc_video(r)
  assert_eq(v.codec, Some("hevc"))
  assert_true(v.duration is None)
  assert_true(v.frame_rate is None)
  assert_true(v.bitrate is None)
}
