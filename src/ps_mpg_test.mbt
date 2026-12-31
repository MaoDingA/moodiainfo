///|
// ps_mpg_test.mbt — 黑盒（公开 probe）：MPEG-1 系统层（ISO/IEC 11172-1 pack / packet layer）。
// 位布局按授权样片 mpeg2_ac3_ps.mpg 字节实证 + 判据澄清（ISO 原文本地没有，不宣称已核原文）：
//   pack 12 字节：偏移 4 高半字节 '0010'、SCR[32..30]+marker、SCR[29..15]+marker、SCR[14..0]+marker、偏移 9 最高位 marker、22 位 mux_rate、尾 bit0 marker；
//   样片 A1 9D BD → ((0xA1&0x7F)<<15)|(0x9D<<7)|(0xBD>>1) = 1101534，与系统头 rate_bound 同字节；bit1 是速率最低位、不是保留位。
//   PES：6 字节起始后先有界跳 0xFF stuffing（≤ 7）、可选 STD 字段（首字节高两位 '01'，2 字节）、再只认 '0010' PTS（5）/ '0011' PTS+DTS（10）或完整 0x0F；
//   样片实证：E0 首包 31 00 03 7B B1 11 00 03 5F 91 后接 00 00 01 B3 14 00 F0 23（320×240）、BD 包 21 00 03 77 F1 后接 80 03 00 01 0B 77、
//   无 PTS 的 E0 包首字节 0F。裸负载 / 非法首字节 / 截断 / 跨声明边界都不是阳性。
// 阳性：视频 320x240 mpeg2video + 0xBD/0x80 AC-3 48000/2 两帧 3072 采样，B9 结尾与恰到 EOF 都识别；注记与「同 ES 的 MPEG-2 形」对照一致（unmapped_pes 等）。
// 反例：pack 任一不合规 → 旧口径「mpeg1_pack_header」不出轨（ps_test:356 原负例口径保留）；PES 头不合规 → bad_pes；声明越文件 → truncated；
// 0xBC 在 MPEG-1 系统层不当 PSM；Io 原样抛；稀疏大文件不崩。MPEG-2 形与 VOB 行为由旧测全部与实样对照保证。
// 复用 ps_test（pst_hex / pst_pack / pst_sys / pst_sys_entries_a / pst_psm_a / pst_reader / pst_sparse / pst_tag）、
// ps_video_test（psv_seq_hdr / psv_seq_ext / psv_pes_e0）、ps_audio_test（psa_frame / psa_pes_bd / psa_video / psa_audio_track）。

///|
/// MPEG-1 形 pack（12 字节）：SCR 0；rate 默认样片值 1101534。marker_bad：1 = byte4 bit0、2 = byte6 bit0、3 = byte8 bit0、4 = 偏移 9 bit7、5 = 尾 bit0；
/// nibble_bad：偏移 4 高半字节写成 '0011'
fn pmg_pack1(
  rate~ : Int32 = 1101534,
  marker_bad~ : Int32 = 0,
  nibble_bad~ : Bool = false,
) -> Bytes {
  let b4 = (if nibble_bad { 0x30 } else { 0x20 }) |
    (if marker_bad == 1 { 0 } else { 1 })
  let b6 = if marker_bad == 2 { 0x00 } else { 0x01 }
  let b8 = if marker_bad == 3 { 0x00 } else { 0x01 }
  let b9 = (if marker_bad == 4 { 0x00 } else { 0x80 }) | ((rate >> 15) & 0x7F)
  let b11 = ((rate & 0x7F) << 1) | (if marker_bad == 5 { 0 } else { 1 })
  pst_hex("000001BA") +
  Bytes::from_array([
    b4.to_byte(),
    0x00,
    b6.to_byte(),
    0x00,
    b8.to_byte(),
    b9.to_byte(),
    ((rate >> 7) & 0xFF).to_byte(),
    b11.to_byte(),
  ])
}

///|
/// MPEG-1 形 PES：6 字节起始 + [stuffing 个 0xFF] + [可选 STD '01' 两字节] + [ts 头] + 负载；
/// ts：0 = 完整 0x0F 无时间戳指示 / 1 = 无头直接裸负载（反例）/ 2 = '0010' PTS / 3 = '0011' PTS+DTS；std01：整字节 0x01 的旧误写（反例）；
/// bad：1 = PTS marker 0，2 = DTS 前缀 '0010'
fn pmg_pes1(
  sid : String,
  payload : Bytes,
  ts~ : Int32 = 0,
  std~ : Bool = false,
  std01~ : Bool = false,
  stuffing~ : Int32 = 0,
  bad~ : Int32 = 0,
) -> Bytes {
  let mut body = b""
  let mut k = 0
  while k < stuffing {
    body = body + b"\xFF"
    k = k + 1
  }
  if std {
    // 首字节高两位 '01'：scale 0、size 0 → 40 00
    body = body + pst_hex("4000")
  }
  if std01 {
    body = body + pst_hex("01")
  }
  if ts == 2 {
    body = body + pst_hex(if bad == 1 { "20000377F1" } else { "21000377F1" })
  } else if ts == 3 {
    body = body +
      pst_hex(
        if bad == 1 {
          "3000037BB11100035F91"
        } else if bad == 2 {
          "3100037BB12100035F91"
        } else {
          "3100037BB11100035F91"
        },
      )
  } else if ts == 0 {
    body = body + b"\x0F"
  }
  body = body + payload
  pst_hex("000001" + sid) +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 视频 PES（E0）：首包带序列头 + 扩展（pts_dts），再两条 0x0F 形续包
fn pmg_video(first_ts~ : Int32 = 3, first_stuffing~ : Int32 = 0) -> Bytes {
  pmg_pes1(
    "E0",
    psv_seq_hdr(320, 240) + psv_seq_ext(),
    ts=first_ts,
    stuffing=first_stuffing,
  ) +
  pmg_pes1("E0", pst_hex("0000010000FF1234"), ts=0) +
  pmg_pes1("E0", pst_hex("00000100FFFF"), ts=0)
}

///|
/// 音频 PES（BD/0x80）：一条包两帧（prefix 80 02 00 01 + 两帧 768 字节）
fn pmg_audio(
  ts~ : Int32 = 2,
  std~ : Bool = false,
  stuffing~ : Int32 = 0,
) -> Bytes {
  pmg_pes1(
    "BD",
    pst_hex("80020001") + psa_frame() + psa_frame(),
    ts~,
    std~,
    stuffing~,
  )
}

///|
/// MPEG-1 系统层文件：pack + 系统头（语法同 MPEG-2）+ 视频 + 音频 + 可选尾
fn pmg_file(
  end~ : Bool = true,
  video_ts~ : Int32 = 3,
  audio_ts~ : Int32 = 2,
  audio_std~ : Bool = false,
  audio_stuffing~ : Int32 = 0,
  extra~ : Bytes = b"",
) -> Bytes {
  let mut f = pmg_pack1() +
    pst_sys(pst_sys_entries_a()) +
    pmg_video(first_ts=video_ts) +
    pmg_audio(ts=audio_ts, std=audio_std, stuffing=audio_stuffing) +
    extra
  if end {
    f = f + pst_hex("000001B9")
  }
  f
}

///|
/// 同 ES 的 MPEG-2 形对照件（4 个 PES：视频首包 PTS+DTS + 两条续包 + 音频 80 00 00 无时间戳头）——注记应与 MPEG-1 形逐字同
fn pmg_m2_file(end~ : Bool = true) -> Bytes {
  let mut f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext(), pts_dts=true) +
    psv_pes_e0(pst_hex("0000010000FF1234")) +
    psv_pes_e0(pst_hex("00000100FFFF")) +
    psa_pes_bd(0x80, pst_hex("80020001"), psa_frame() + psa_frame())
  if end {
    f = f + pst_hex("000001B9")
  }
  f
}

///|
/// 一场的结果字串：轨数 / 视频尺寸+编码 / 音频采样率/声道/采样数+编码 / ps_scan
fn pmg_facts(r : @moodiainfo.Report) -> String raise {
  let mut out = "tracks " + r.tracks.length().to_string()
  if r.tracks.length() >= 2 {
    let v = psa_video(r)
    let a = psa_audio_track(r)
    out = out +
      " v=" +
      v.width.to_string() +
      "x" +
      v.height.to_string() +
      "/" +
      (match v.codec {
        Some(c) => c
        None => "none"
      }) +
      " a=" +
      (match a.sample_rate {
        Some(x) => x.to_string()
        None => "none"
      }) +
      "/" +
      (match a.channels {
        Some(x) => x.to_string()
        None => "none"
      }) +
      "/" +
      (match a.samples {
        Some(x) => x.to_string()
        None => "none"
      }) +
      "/" +
      (match a.codec {
        Some(c) => c
        None => "none"
      })
  }
  out +
  " scan=" +
  (match pst_tag(r, "ps_scan") {
    Some(s) => s
    None => "-"
  })
}

///|
async test "mpg1）MPEG-1 系统层阳性（样片 pack 字面量 + 助手）× {B9 结尾, 恰到 EOF} → 视频 320x240 mpeg2video + AC-3 48000/2 两帧 3072 采样；注记与同 ES 的 MPEG-2 形对照逐字同（unmapped_pes 4 / 恰到 EOF 的 truncated 诊断照旧出轨）" {
  let a = @moodiainfo.probe(pst_reader(pmg_file(end=true)))
  let b = @moodiainfo.probe(pst_reader(pmg_file(end=false)))
  let lit = pst_hex("000001BA2100010001A19DBD") +
    pst_sys(pst_sys_entries_a()) +
    pmg_video() +
    pmg_audio() +
    pst_hex("000001B9")
  let l = @moodiainfo.probe(pst_reader(lit))
  let m2 = @moodiainfo.probe(pst_reader(pmg_m2_file(end=true)))
  let m2e = @moodiainfo.probe(pst_reader(pmg_m2_file(end=false)))
  println("ET MPG1 end " + pmg_facts(a))
  println("ET MPG1 eof " + pmg_facts(b))
  println("ET MPG1 literal-pack " + pmg_facts(l))
  println("ET MPG1 mpeg2-same-es " + pmg_facts(m2))
  println("ET MPG1 mpeg2-same-es-eof " + pmg_facts(m2e))
  assert_eq(a.container, @moodiainfo.Container::MpegPs)
  assert_eq(
    pmg_facts(a),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
  )
  assert_eq(
    pmg_facts(b),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=truncated, unmapped_pes 4",
    msg="恰到 EOF 照出轨，truncated 是尾部探测既有诊断",
  )
  assert_eq(pmg_facts(l), pmg_facts(a), msg="样片字面量 pack 与助手同")
  assert_eq(
    pmg_facts(m2),
    pmg_facts(a),
    msg="注记对照：同 ES 的 MPEG-2 形逐字同",
  )
  assert_eq(pmg_facts(m2e), pmg_facts(b))
  assert_eq(pst_tag(a, "system_header") is Some(_), true)
  // 样片 pack 的 mux_rate 与系统头 rate_bound 同字节 A1 9D BD（xxd 实证 1101534）；本夹具的系统头是 pst_sys 固定值（rate_bound 64），速率不在这里断言
}

///|
async test "mpg2）PES 头各形：视频首包 '0010' PTS；音频 STD 字段（高两位 '01'）+ '0010' PTS；音频 '0011' PTS+DTS；0xFF stuffing ×2 后 PTS；首包即 0x0F 形带序列头 → 都识别" {
  let a = @moodiainfo.probe(
    pst_reader(pmg_file(end=true, video_ts=2, audio_ts=2, audio_std=true)),
  )
  let b = @moodiainfo.probe(
    pst_reader(pmg_file(end=true, video_ts=2, audio_ts=3)),
  )
  let c = @moodiainfo.probe(
    pst_reader(pmg_file(end=true, audio_ts=2, audio_stuffing=2)),
  )
  let d = @moodiainfo.probe(pst_reader(pmg_file(end=true, video_ts=0)))
  println("ET MPG2 std+pts " + pmg_facts(a))
  println("ET MPG2 pts+dts " + pmg_facts(b))
  println("ET MPG2 stuffing+pts " + pmg_facts(c))
  println("ET MPG2 0x0F-first " + pmg_facts(d))
  assert_eq(
    pmg_facts(a),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
  )
  assert_eq(
    pmg_facts(b),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
  )
  assert_eq(
    pmg_facts(c),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
  )
  assert_eq(
    pmg_facts(d),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
    msg="首包 0x0F 跳 1 字节后序列头在负载起点",
  )
}

///|
async test "mpg3）pack 反例（独立字面量）：偏移 4 高半字节非 '0010' / 偏移 9 marker 缺失 / 零速率 / 尾 bit0 为 0 / SCR marker 0 → 都拒：mpeg1_pack_header、不出轨" {
  let sys = pst_sys(pst_sys_entries_a())
  let body = pmg_video() + pmg_audio() + pst_hex("000001B9")
  let good = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2100010001A19DBD") + sys + body),
  )
  println("ET MPG3 literal-good " + pmg_facts(good))
  assert_eq(
    pmg_facts(good),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
  )
  let n1 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA3100010001A19DBD") + sys + body),
  )
  let n2 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2100010001219DBD") + sys + body),
  )
  let n3 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2100010001800001") + sys + body),
  )
  let n4 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2100010001A19DBC") + sys + body),
  )
  let n5 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2000010001A19DBD") + sys + body),
  )
  let n6 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2100020001A19DBD") + sys + body),
  )
  let n7 = @moodiainfo.probe(
    pst_reader(pst_hex("000001BA2100010002A19DBD") + sys + body),
  )
  println(
    "ET MPG3 nibble " +
    pmg_facts(n1) +
    " | b9-marker " +
    pmg_facts(n2) +
    " | rate0 " +
    pmg_facts(n3),
  )
  println(
    "ET MPG3 tail0 " +
    pmg_facts(n4) +
    " | scr4 " +
    pmg_facts(n5) +
    " | scr6 " +
    pmg_facts(n6) +
    " | scr8 " +
    pmg_facts(n7),
  )
  assert_eq(
    pmg_facts(n1),
    "tracks 0 scan=mpeg1_pack_header",
    msg="偏移 4 高半字节 '0011'",
  )
  assert_eq(
    pmg_facts(n2),
    "tracks 0 scan=mpeg1_pack_header",
    msg="偏移 9 最高位 marker 缺失",
  )
  assert_eq(pmg_facts(n3), "tracks 0 scan=mpeg1_pack_header", msg="零速率")
  assert_eq(
    pmg_facts(n4),
    "tracks 0 scan=mpeg1_pack_header",
    msg="尾 bit0 = 0",
  )
  assert_eq(pmg_facts(n5), "tracks 0 scan=mpeg1_pack_header")
  assert_eq(pmg_facts(n6), "tracks 0 scan=mpeg1_pack_header")
  assert_eq(pmg_facts(n7), "tracks 0 scan=mpeg1_pack_header")
}

///|
async test "mpg4）PES 反例：PTS marker 0 / DTS 前缀错 / 长度 0 / 头吞尽声明长度 / 无头裸负载 / 非法首字节 / 整字节 0x01 的旧 STD 误写 / stuffing 超 7 → bad_pes 停走不出轨；声明越文件 → truncated；旧负例 ps_test:356 口径（marker 0 的 MPEG-1 pack）照旧" {
  let sys = pst_sys(pst_sys_entries_a())
  let mk = fn(video : Bytes, audio : Bytes) -> Bytes {
    pmg_pack1() + sys + video + audio + pst_hex("000001B9")
  }
  let b1 = @moodiainfo.probe(
    pst_reader(
      mk(
        pmg_pes1("E0", psv_seq_hdr(320, 240) + psv_seq_ext(), ts=3, bad=1),
        pmg_audio(),
      ),
    ),
  )
  println("ET MPG4 pts-marker " + pmg_facts(b1))
  assert_eq(pmg_facts(b1), "tracks 0 scan=bad_pes 1")
  let b2 = @moodiainfo.probe(
    pst_reader(
      mk(
        pmg_pes1("E0", psv_seq_hdr(320, 240) + psv_seq_ext(), ts=3, bad=2),
        pmg_audio(),
      ),
    ),
  )
  assert_eq(
    pmg_facts(b2),
    "tracks 0 scan=bad_pes 1",
    msg="DTS 前缀非 '0001'",
  )
  let b3 = @moodiainfo.probe(
    pst_reader(mk(pst_hex("000001E0") + pst_hex("0000"), pmg_audio())),
  )
  println("ET MPG4 len0 " + pmg_facts(b3))
  assert_eq(pmg_facts(b3), "tracks 0 scan=bad_pes 1")
  let swallow = pst_hex("000001E0") +
    pst_hex("000A") +
    pst_hex("3100037BB11100035F91") +
    pmg_audio()
  let b4 = @moodiainfo.probe(pst_reader(mk(swallow, b"")))
  assert_eq(
    pmg_facts(b4),
    "tracks 0 scan=bad_pes 1",
    msg="头吞尽声明长度",
  )
  let raw = pmg_pes1("E0", psv_seq_hdr(320, 240) + psv_seq_ext(), ts=1) +
    pmg_audio()
  let b5 = @moodiainfo.probe(pst_reader(mk(raw, b"")))
  println("ET MPG4 raw-payload " + pmg_facts(b5))
  assert_eq(
    pmg_facts(b5),
    "tracks 0 scan=bad_pes 1",
    msg="无头直接裸负载不算阳性",
  )
  let nib1 = pst_hex("000001E0") +
    pst_hex("0010") +
    pst_hex("1F00037BB11100035F91") +
    pmg_audio()
  let b6 = @moodiainfo.probe(pst_reader(mk(nib1, b"")))
  assert_eq(pmg_facts(b6), "tracks 0 scan=bad_pes 1", msg="首半字节 '0001'")
  let nib4 = pst_hex("000001E0") +
    pst_hex("0010") +
    pst_hex("4000037BB11100035F91") +
    pmg_audio()
  let b7 = @moodiainfo.probe(pst_reader(mk(nib4, b"")))
  assert_eq(
    pmg_facts(b7),
    "tracks 0 scan=bad_pes 1",
    msg="首半字节 '0100' 但 STD 后字节 00 非法",
  )
  let std01 = pmg_pes1(
      "E0",
      pst_hex("21000377F1") + psv_seq_hdr(320, 240) + psv_seq_ext(),
      ts=1,
      std01=true,
    ) +
    pmg_audio()
  let b8 = @moodiainfo.probe(pst_reader(mk(std01, b"")))
  println("ET MPG4 std-as-0x01 " + pmg_facts(b8))
  assert_eq(
    pmg_facts(b8),
    "tracks 0 scan=bad_pes 1",
    msg="整字节 0x01 不是 STD 字段：其后 0x21 按裸负载拒",
  )
  let stuff8 = mk(pmg_video(first_stuffing=8), pmg_audio())
  let b9 = @moodiainfo.probe(pst_reader(stuff8))
  assert_eq(pmg_facts(b9), "tracks 0 scan=bad_pes 1", msg="stuffing 超 7")
  let over = pmg_pack1() +
    sys +
    pmg_video() +
    pst_hex("000001BD") +
    pst_hex("7FFF") +
    pst_hex("21000377F180")
  let t1 = @moodiainfo.probe(pst_reader(over))
  println("ET MPG4 over-file " + pmg_facts(t1))
  assert_eq(pmg_facts(t1), "tracks 0 scan=truncated, unmapped_pes 3")
  // 旧负例口径：ps_test:356 的 marker 0 MPEG-1 pack 仍 mpeg1_pack_header 不出轨（这里只核前半，原件不动）
  let old = @moodiainfo.probe(
    pst_reader(
      pst_hex("000001BA210004000401000103F8") +
      pst_psm_a() +
      pst_pes_e0_pts() +
      pst_hex("000001B9"),
    ),
  )
  assert_eq(pmg_facts(old), "tracks 0 scan=mpeg1_pack_header")
}

///|
async test "mpg5）MPEG-1 系统层里的 0xBC 不当 PSM（11172-1 系统层无 PSM）：按声明长度跳过、不建映射，回退轨照出、无 program_stream_map_version" {
  let r = @moodiainfo.probe(pst_reader(pmg_file(end=true, extra=pst_psm_a())))
  println("ET MPG5 with 0xBC " + pmg_facts(r))
  assert_eq(
    pmg_facts(r),
    "tracks 2 v=320x240/mpeg2video a=48000/2/3072/ac3 scan=unmapped_pes 4",
  )
  assert_eq(pst_tag(r, "program_stream_map_version"), None)
}

///|
async test "mpg6）Io 原样抛、稀疏大文件不崩：读请求即抛 ReaderError::Io → 原样抛；1 TiB 稀疏 Reader 只给前缀 → 不越界不崩、读窗不超上限；请求数有界" {
  let f = pmg_file(end=true)
  let rd = pst_reader(f)
  rd.fail_from = 0L
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "pst fixture: io error")
    _ => fail("expected Io")
  }
  let sp = pst_sparse(f)
  let r = @moodiainfo.probe(sp)
  println(
    "ET MPG6 sparse " +
    pmg_facts(r) +
    " calls=" +
    sp.calls.to_string() +
    " max_len=" +
    sp.max_len.to_string(),
  )
  assert_true(sp.max_len <= 4096, msg="读窗不超上限")
  assert_true(r.tracks.length() <= 2)
  let rd2 = pst_reader(f)
  ignore(@moodiainfo.probe(rd2))
  let rd3 = pst_reader(pmg_m2_file(end=true))
  ignore(@moodiainfo.probe(rd3))
  println(
    "ET MPG6 mpeg1 calls=" +
    rd2.calls.to_string() +
    " bytes=" +
    rd2.bytes.to_string() +
    " | mpeg2-same-es calls=" +
    rd3.calls.to_string() +
    " bytes=" +
    rd3.bytes.to_string(),
  )
  assert_true(
    rd2.calls <= rd3.calls + 2,
    msg="MPEG-1 形走包请求数不比同 ES 的 MPEG-2 形多出 2 次以上",
  )
}
