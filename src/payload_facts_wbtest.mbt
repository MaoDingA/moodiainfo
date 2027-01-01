///|
test "ts_pts_val_add / ts_pts_cadence（经 ts_timing_stamp 真实路径）：B 帧重排按值升序收、min / max / 锚点 gcd 流式更新；唯一间隔 → 该值；不同间隔 → None；重复值 → 跨度对不上 → None；超过 65 值上限后仍精确（集合溢出不影响）；回绕后 cadence 仍按解回绕值算" {
  let st = tac3_timing(0x1B)
  let g0 = match ts_seg_cur(st) {
    Some(g) => g
    None => fail("应有段")
  }
  // 块序 ≠ 显示序：0、200ms、100ms（90 kHz）→ 升序 0 / 9000 / 18000，唯一间隔 9000
  ts_timing_stamp(st, 0L, is_pts=true)
  ts_timing_stamp(st, 18000L, is_pts=true)
  ts_timing_stamp(st, 9000L, is_pts=true)
  assert_eq(g0.pts_vals, [0L, 9000L, 18000L])
  assert_eq((g0.pts_min, g0.pts_max, g0.pts_gcd), (0L, 18000L, 9000L))
  assert_eq(ts_pts_cadence(g0), Some(9000L))
  // 不同间隔 → None
  ts_timing_stamp(st, 27001L, is_pts=true)
  assert_eq(ts_pts_cadence(g0), None)
  // 新段：重复值 → 个数多于格点数 → 跨度对不上 → None
  ts_seg_end(st, why="remap")
  ts_timing_stamp(st, 0L, is_pts=true)
  ts_timing_stamp(st, 9000L, is_pts=true)
  ts_timing_stamp(st, 9000L, is_pts=true)
  let g1 = match ts_seg_cur(st) {
    Some(g) => g
    None => fail("应有段")
  }
  assert_eq((g1.pts_count, g1.pts_min, g1.pts_max), (3L, 0L, 9000L))
  assert_eq(ts_pts_cadence(g1), None)
  // 新段：66 个不同值（超过精确集合上限）→ 集合溢出，cadence 仍精确
  ts_seg_end(st, why="remap")
  let g2 = match ts_seg_cur(st) {
    Some(g) => g
    None => fail("应有段")
  }
  for i in 0L..<66L {
    ts_timing_stamp(st, i * 3600L, is_pts=true)
  }
  assert_true(g2.pts_vals_overflow)
  assert_eq((g2.pts_count, g2.pts_min, g2.pts_max), (66L, 0L, 65L * 3600L))
  assert_eq(ts_pts_cadence(g2), Some(3600L))
  // 回绕：33 位周期附近两个值 → 解回绕后间隔 3600
  ts_seg_end(st, why="remap")
  let g3 = match ts_seg_cur(st) {
    Some(g) => g
    None => fail("应有段")
  }
  ts_timing_stamp(st, ts_pts_modulus - 1800L, is_pts=true)
  ts_timing_stamp(st, 1800L, is_pts=true)
  assert_eq(
    (g3.wraps, g3.pts_min, g3.pts_max),
    (1L, ts_pts_modulus - 1800L, ts_pts_modulus + 1800L),
  )
  assert_eq(ts_pts_cadence(g3), Some(3600L))
  // 不足两个值 → None
  ts_seg_end(st, why="remap")
  let g4 = match ts_seg_cur(st) {
    Some(g) => g
    None => fail("应有段")
  }
  ts_timing_stamp(st, 5L, is_pts=true)
  assert_eq(ts_pts_cadence(g4), None)
}

///|
test "ps_decode_33：PTS 5 字节（前缀 0010 / marker 全 1）→ 33 位原值；前缀不对 / marker 不对 / 太短 → None" {
  // 0x20 0x00 0x01 0x00 0x01 → 33 位值 0（三段全 0，两个 marker 字节 = 1）
  assert_eq(ps_decode_33(b"\x20\x00\x01\x00\x01", 0), Some(0L))
  // PTS = 90000：33 位按 ISO/IEC 13818-2 2.4.3.7 分 3 段（3 / 15 / 15 位），marker 全 1 → 0x20 0x00 0x05 0xBF 0x21
  assert_eq(ps_decode_33(b"\x20\x00\x05\xBF\x21", 0), Some(90000L))
  // 前缀 0011（PTS_DTS 双戳的 PTS）同样接受
  assert_eq(ps_decode_33(b"\x30\x00\x05\xBF\x21", 0), Some(90000L))
  // marker 位不是 1
  assert_eq(ps_decode_33(b"\x20\x00\x04\xBF\x21", 0), None)
  assert_eq(ps_decode_33(b"\x20\x00\x05\xBF\x20", 0), None)
  // 前缀不是 0010 / 0011 / 0001
  assert_eq(ps_decode_33(b"\x40\x00\x05\xBF\x21", 0), None)
  // 太短
  assert_eq(ps_decode_33(b"\x20\x00\x05\xBF", 0), None)
  // 偏移
  assert_eq(ps_decode_33(b"\xFF\xFF\x20\x00\x05\xBF\x21", 2), Some(90000L))
}

///|
test "ac3_declared_bitrate：AC-3 48 kHz 帧长 1024 B（6 块）→ 256000；帧长 768 → 192000；E-AC-3 / 块数 0 → None" {
  let f = {
    e_ac3: false,
    sample_rate: 48000L,
    acmod: 2,
    lfe: false,
    bsid: 8,
    channels: Some(2),
    frame_len: 1024L,
    blocks: 6,
    substreams: 1,
    code: 0,
    bsmod: 0,
  }
  assert_eq(ac3_declared_bitrate(f), Some(256000L))
  assert_eq(ac3_declared_bitrate({ ..f, frame_len: 768L, }), Some(192000L))
  assert_eq(ac3_declared_bitrate({ ..f, sample_rate: 44100L, }), Some(235200L))
  assert_eq(ac3_declared_bitrate({ ..f, e_ac3: true, }), None)
  assert_eq(ac3_declared_bitrate({ ..f, blocks: 0, }), None)
  assert_eq(ac3_declared_bitrate({ ..f, frame_len: 0L, }), None)
}

///|
test "y4m_frame_bytes：C420 320×240 → 115200；C422 → 153600；C444 → 230400；Cmono → 76800；XDEPTH=10 → ×2；XDEPTH 非十进制 / 缺 C / 缺尺寸 → None" {
  assert_eq(
    y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg\nFRAME\n"),
    Some(115200L),
  )
  assert_eq(
    y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip C422\nFRAME\n"),
    Some(153600L),
  )
  assert_eq(
    y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip C444\nFRAME\n"),
    Some(230400L),
  )
  assert_eq(
    y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip Cmono\nFRAME\n"),
    Some(76800L),
  )
  assert_eq(
    y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg XDEPTH=10\nFRAME\n"),
    Some(230400L),
  )
  assert_eq(
    y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg XDEPTH=8\nFRAME\n"),
    Some(115200L),
  )
  // XDEPTH 不是十进制 → 不认
  assert_eq(
    y4m_frame_bytes(
      b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg XDEPTH=abc\nFRAME\n",
    ),
    None,
  )
  // 没写 C（解析器给 -1）→ None；没有宽高 → None
  assert_eq(y4m_frame_bytes(b"YUV4MPEG2 W320 H240 F25:1 Ip\nFRAME\n"), None)
  assert_eq(y4m_frame_bytes(b"YUV4MPEG2 H240 F25:1 Ip C420\nFRAME\n"), None)
}

///|
test "y4m 溢出防卫：F9223372036854775807:1（解析器封顶、有效位 ≥ 11 → 帧率不可信）→ 时长 / 码率 None；可信 9 位帧率 × 巨尺寸帧字节 → 乘积溢出 → None；n × den 放不下 → None（都不回绕、不崩）" {
  // 1) 巨值帧率（规范写法 Fnum:den）：解析器封顶成 9223372036 且有效位 19 ≥ 11 → y4m_frame_rate_of None，时长 / 码率随之 None
  let huge = b"YUV4MPEG2 W176 H144 F9223372036854775807:1 Ip A1:1 C420jpeg\nFRAME\n"
  assert_true(y4m_frame_rate_of(huge) is None)
  let tracks = y4m_make_tracks(huge)
  let filled = y4m_fill_tracks(
    tracks,
    Some(1L),
    None,
    y4m_frame_rate_of(huge),
    y4m_frame_bytes(huge),
  )
  match filled[0] {
    Track::Video(v) => {
      assert_true(v.bitrate is None)
      assert_true(v.frame_rate is None)
    }
    _ => fail("应是视频轨")
  }
  // 分子为空的写法（F:…:1）同样不崩：解析器给 -1 → None
  assert_true(
    y4m_frame_rate_of(
      b"YUV4MPEG2 W176 H144 F:9223372036854775807:1 Ip C420jpeg\nFRAME\n",
    )
    is None,
  )
  // 2) 可信帧率（9 位，有效位 < 11）但帧字节数巨大：1000000×1000000 mono 16 位 → 2e12 字节；
  //    × 8 × 999999999 ≈ 1.6e22 溢出 → iso_bitrate_of 守卫 → None（不回绕成负值）
  let big = b"YUV4MPEG2 W1000000 H1000000 F999999999:1 Ip Cmono XDEPTH=16\nFRAME\n"
  let fps = y4m_frame_rate_of(big).unwrap()
  let fb = y4m_frame_bytes(big).unwrap()
  assert_eq(fb, 2000000000000L)
  assert_eq((fps.num, fps.den), (999999999L, 1L))
  assert_true(y4m_video_bitrate(fb, fps) is None)
  // 同一帧字节数在正常帧率下照常给出（守卫只拦溢出）
  let normal = y4m_frame_rate_of(
    b"YUV4MPEG2 W1000000 H1000000 F25:1 Ip Cmono XDEPTH=16\nFRAME\n",
  ).unwrap()
  assert_eq(y4m_video_bitrate(fb, normal), Some(fb * 8L * 25L))
  // 3) n × den 先比后乘：4096 × (Int64 最大 ÷ 4095) 放不下 → None；放得下 → 精确有理数
  let f_big = Rational::make(num=1L, den=9223372036854775807L / 4095L).unwrap()
  assert_true(y4m_duration_of(4096L, f_big) is None)
  let f_ok = Rational::make(num=25, den=1).unwrap()
  assert_eq(y4m_duration_of(25L, f_ok), Duration::make(units=25, timescale=25))
  // 0 / 负数 → None
  assert_true(y4m_duration_of(0L, f_ok) is None)
  assert_true(y4m_video_bitrate(0L, f_ok) is None)
}

///|
/// 夹具：AC-3 同步帧头 5 字节（syncword 0x0B77 + CRC1 两字节 + fscod/frmsizecod）。
fn tac3_head(code : Int32, fscod : Int32) -> Bytes {
  Bytes::from_array([0x0B, 0x77, 0x00, 0x00, ((fscod << 6) | code).to_byte()])
}

///|
fn tac3_timing(stream_type : Int32) -> TsPidTiming {
  let t = ts_timing_default()
  ts_timing_pid(t, 0x101, stream_type~)
}

///|
test "ts_ac3_feed：连续流数 AC-3 同步帧（首帧定长、帧头跨包残留、帧体跨包）；链断 / 末帧不全 / 变长 → None" {
  // 48 kHz 256 kbps：frmsizecod 25（语料样本的 0x19）→ 512 个 16 位字 = 1024 字节 / 帧（表 4.13）
  let frame = tac3_head(25, 0) + Bytes::makei(1019, fn(_) { 0x5A })
  assert_eq(frame.length(), 1024)
  let st = tac3_timing(0x81)
  // 两帧整段喂
  ts_ac3_feed(st, frame[0:frame.length()])
  ts_ac3_feed(st, frame[0:frame.length()])
  assert_eq((st.ac3_frames, st.ac3_left, st.ac3_broken), (2L, 0L, false))
  assert_eq(st.ac3_frame_len, 1024L)
  // 第三帧按 7 字节小块喂（帧头跨包：5 字节头被切成 2 + 3）
  let f3 = frame[0:frame.length()]
  let mut i = 0
  while i < f3.length() {
    let j = if i + 7 < f3.length() { i + 7 } else { f3.length() }
    ts_ac3_feed(st, f3[i:j])
    i = j
  }
  assert_eq((st.ac3_frames, st.ac3_left, st.ac3_carry.length()), (3L, 0L, 0))
  // 末帧不全：喂半帧 → left > 0
  ts_ac3_feed(st, frame[0:500])
  assert_eq(st.ac3_frames, 4L)
  assert_eq(st.ac3_left, 524L)
  // 链断：帧边界处不是同步字 → 凑齐 5 字节帧头时判 broken，之后不再计数
  let sb = tac3_timing(0x81)
  ts_ac3_feed(sb, frame[0:frame.length()])
  ts_ac3_feed(sb, b"\x12\x34\x56")
  assert_eq(
    (sb.ac3_frames, sb.ac3_broken, sb.ac3_carry.length()),
    (1L, false, 3),
  )
  ts_ac3_feed(sb, frame[0:frame.length()])
  assert_eq(
    (sb.ac3_frames, sb.ac3_broken, sb.ac3_carry.length()),
    (1L, true, 0),
  )
  ts_ac3_feed(sb, frame[0:frame.length()])
  assert_eq(sb.ac3_frames, 1L)
  // 变长：第二帧 frmsizecod 不同 → 链断
  let sv = tac3_timing(0x81)
  ts_ac3_feed(sv, frame[0:frame.length()])
  ts_ac3_feed(sv, tac3_head(12, 0))
  assert_eq((sv.ac3_frames, sv.ac3_broken), (1L, true))
  // fscod = 3（保留）→ 链断
  let sf = tac3_timing(0x81)
  ts_ac3_feed(sf, tac3_head(25, 3))
  assert_true(sf.ac3_broken)
  // 残留 4 字节后包结束、下一包补齐 → 仍可数
  let sc = tac3_timing(0x81)
  ts_ac3_feed(sc, frame[0:4])
  assert_eq(sc.ac3_carry.length(), 4)
  ts_ac3_feed(sc, frame[4:frame.length()])
  assert_eq((sc.ac3_frames, sc.ac3_carry.length()), (1L, 0))
  // 非 AC-3 流（stream_type 0x0F）调用方不喂：这里直接核默认状态
  let so = tac3_timing(0x0F)
  assert_eq((so.ac3_frames, so.ac3_broken), (0L, false))
}

///|
/// E-AC-3 帧夹具（TS 102 366 4.3.2）：sync 0x0B77、strmtyp 0、substreamid 0、frmsiz（帧长 = (frmsiz+1)×2）、
/// fscod、numblkscod nb（块数 [1, 2, 3, 6][nb]）、acmod 2、lfeon 0、bsid 16
fn teac3_frame(
  nb : Int32,
  frmsiz : Int32,
  fscod~ : Int32 = 0,
  strmtyp~ : Int32 = 0,
  bsid~ : Int32 = 16,
) -> Bytes {
  let len = (frmsiz + 1) * 2
  let head = Bytes::makei(6, fn(k) {
    if k == 0 {
      0x0B
    } else if k == 1 {
      0x77
    } else if k == 2 {
      ((strmtyp << 6) | ((frmsiz >> 8) & 0x07)).to_byte()
    } else if k == 3 {
      (frmsiz & 0xFF).to_byte()
    } else if k == 4 {
      ((fscod << 6) | ((nb & 0x03) << 4)).to_byte()
    } else {
      (bsid << 3).to_byte()
    }
  })
  head + Bytes::makei(len - 6, fn(i) { ((i & 0x3F) + 0xA5).to_byte() })
}

///|
test "ts_ac3_feed E-AC-3（stream_type 0x87）：逐帧 frmsiz 定长（可变）、numblkscod 逐帧块数累计采样；帧头 6 字节跨包残留；strmtyp ≠ 0 / fscod 3 / fscod 中途变 / bsid 不在 11–16 / 同步字坏 → 链断；帧长 < 6 → 断" {
  let st = tac3_timing(0x87)
  // 三种帧长 / 块数：256 B × 6 块、128 B × 1 块、300 B × 3 块 → 采样 6×256 + 256 + 768 = 2560
  let f1 = teac3_frame(3, 127)
  let f2 = teac3_frame(0, 63)
  let f3 = teac3_frame(2, 149)
  ts_ac3_feed(st, f1[0:f1.length()])
  ts_ac3_feed(st, f2[0:f2.length()])
  ts_ac3_feed(st, f3[0:f3.length()])
  assert_eq(
    (st.ac3_frames, st.ac3_samples, st.ac3_left, st.ac3_broken),
    (3L, 2560L, 0L, false),
  )
  // 第四帧按 4 字节小块喂（6 字节头被切成多段：残留 ≤ 5）
  let f4 = teac3_frame(3, 127)
  let mut i = 0
  while i < f4.length() {
    let j = if i + 4 < f4.length() { i + 4 } else { f4.length() }
    ts_ac3_feed(st, f4[i:j])
    i = j
  }
  assert_eq(
    (st.ac3_frames, st.ac3_samples, st.ac3_carry.length()),
    (4L, 4096L, 0),
  )
  // 坏头：strmtyp 1（依赖子流）/ fscod 3 / bsid 8 / 同步字坏 / 帧长 4 字节（frmsiz 1）
  for
    bad in [
      teac3_frame(3, 127, strmtyp=1),
      teac3_frame(3, 127, fscod=3),
      teac3_frame(3, 127, bsid=8),
      Bytes::from_array([0x0B, 0x78, 0x07, 0xF0, 0x30, 0x80]) +
      Bytes::makei(250, fn(_) { 0x00 }),
      teac3_frame(3, 1),
    ] {
    let b = tac3_timing(0x87)
    ts_ac3_feed(b, teac3_frame(3, 127)[0:256])
    ts_ac3_feed(b, bad[0:bad.length()])
    assert_true(b.ac3_broken, msg="应链断")
    assert_eq(b.ac3_frames, 1L)
  }
  // fscod 中途变：首帧 0、次帧 1 → 断
  let c = tac3_timing(0x87)
  ts_ac3_feed(c, teac3_frame(3, 127)[0:256])
  ts_ac3_feed(c, teac3_frame(3, 127, fscod=1)[0:256])
  assert_true(c.ac3_broken)
  // 已断的链不再喂
  let n = c.ac3_frames
  ts_ac3_feed(c, teac3_frame(3, 127)[0:256])
  assert_eq(c.ac3_frames, n)
  // 末帧不完整：帧体只到一半 → left > 0（链未断但没走完）
  let d = tac3_timing(0x87)
  ts_ac3_feed(d, teac3_frame(3, 127)[0:100])
  assert_eq((d.ac3_frames, d.ac3_left, d.ac3_broken), (1L, 156L, false))
}
