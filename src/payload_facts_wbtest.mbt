///|
test "ts_pts_val_add / ts_pts_interval：B 帧重排按值升序收、不同间隔 → None、唯一 → 该值、超上限 → 溢出不给" {
  let g : TsTsSeg = {
    stream_type: 0x1B,
    why: "start",
    pts_count: 0L,
    dts_count: 0L,
    pts_first: 0L,
    pts_last: 0L,
    dts_first: 0L,
    dts_last: 0L,
    wraps: 0L,
    pts_reorder: 0L,
    dts_reorder: 0L,
    pts_before_dts: 0L,
    pts_vals: [],
    pts_vals_overflow: false,
  }
  assert_eq(ts_pts_interval(g), None)
  // 块序 ≠ 显示序：0、200ms、100ms（90 kHz）→ 升序 0 / 9000 / 18000，唯一间隔 9000
  ts_pts_val_add(g, 0L)
  ts_pts_val_add(g, 18000L)
  ts_pts_val_add(g, 9000L)
  assert_eq(g.pts_vals, [0L, 9000L, 18000L])
  assert_eq(ts_pts_interval(g), Some(9000L))
  // 重复值不收
  ts_pts_val_add(g, 9000L)
  assert_eq(g.pts_vals.length(), 3)
  // 间隔不唯一 → None
  ts_pts_val_add(g, 27001L)
  assert_eq(ts_pts_interval(g), None)
  // 不同值超上限 → 溢出
  let o : TsTsSeg = { ..g, pts_vals: [], pts_vals_overflow: false, }
  for i in 0L..<(ts_pts_vals_cap.to_int64() + 1L) {
    ts_pts_val_add(o, i)
  }
  assert_true(o.pts_vals_overflow)
  assert_eq(ts_pts_interval(o), None)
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
    channels: Some(2),
    frame_len: 1024L,
    blocks: 6,
    substreams: 1,
    code: 0,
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
