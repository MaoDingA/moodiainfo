///|
// PS 无 PSM 的 MPEG-2 视频轨回退：按 H.222.0 走包，对无生效 PSM 的 0xE0–0xEF 未加扰 PES 顺序取负载前缀，
// 按 ISO/IEC 13818-2 sequence_header（00 00 01 B3，12 字节 + 可选量化矩阵）紧随 sequence_extension（00 00 01 B5，identifier 0001）取证尺寸；
// 只在 MPEG-2 PS、整文件完整走完（到终止码或恰在文件边界）、无上限 / 预算中断时出一条视频轨（320×240、mpeg2video），其余字段留空。
// 字节按样本 mpeg2_ac3_vob.vob 绝对 55..77（取证记录）：序列头 12 字节 + 扩展 10 字节；本文件夹具与 ps_test.mbt 不共用。

///|
/// sequence_header（13818-2 6.2.2.1；h262_spec1 手算位偏移，正文 64 位）：horizontal 12 / vertical 12 / aspect 4 / frame_rate_code 4 /
/// bit_rate 18 / marker 1 / vbv 10 / constrained 1 / load_intra 1 / load_non_intra 1；marker 在正文第 6 字节 bit 5（掩码 0x20）
fn psv_seq_hdr(
  w : Int32,
  h : Int32,
  marker~ : Int32 = 1,
  load_intra~ : Int32 = 0,
  load_non~ : Int32 = 0,
) -> Bytes {
  let b0 = (w >> 4).to_byte()
  let b1 = (((w & 0xF) << 4) | (h >> 8)).to_byte()
  let b2 = (h & 0xFF).to_byte()
  // bit_rate 全 1（样本 262143 = 可变码率指示）→ 正文第 4–5 字节 FF FF、第 6 字节高 2 位 11；vbv 35 = 高 5 位 00001 / 低 5 位 00011
  let b6 = (0xC0 | (marker << 5) | 0x01).to_byte()
  let b7 = ((0x03 << 3) | (load_intra << 1) | load_non).to_byte()
  pst_hex("000001B3") +
  Bytes::from_array([
    b0,
    b1,
    b2,
    (0x23).to_byte(),
    (0xFF).to_byte(),
    (0xFF).to_byte(),
    b6,
    b7,
  ])
}

///|
/// sequence_extension（正文 48 位）：identifier 0001 + profile 0x48 + progressive 1 + chroma 01 + h_ext / v_ext + bit_rate_ext 0 + marker（第 3 字节 bit 0）
/// + vbv_ext 0 + low_delay 0 + frame_rate_extension 0
fn psv_seq_ext(
  h_ext~ : Int32 = 0,
  v_ext~ : Int32 = 0,
  ident~ : Int32 = 1,
  marker~ : Int32 = 1,
) -> Bytes {
  let byte0 = ((ident << 4) | 0x4).to_byte()
  let byte1 = (0x80 | 0x08 | 0x02 | (h_ext >> 1)).to_byte()
  let byte2 = (((h_ext & 1) << 7) | (v_ext << 5)).to_byte()
  pst_hex("000001B5") +
  Bytes::from_array([
    byte0,
    byte1,
    byte2,
    marker.to_byte(),
    (0x00).to_byte(),
    (0x00).to_byte(),
  ])
}

///|
/// 0xE0 视频 PES：'10' + 可选加扰位（bit 5–4）+ PTS_DTS_flags（'11' 带 PTS+DTS 共 10 字节 / '00' 无）+ 载荷；声明长度 = 3 + 可选头 + 载荷
fn psv_pes_e0(
  payload : Bytes,
  pts_dts~ : Bool = false,
  scramble~ : Int32 = 0,
) -> Bytes {
  let mut hdr = Bytes::from_array([
    (0x80 | (scramble << 4)).to_byte(),
    (if pts_dts { 0xC0 } else { 0x00 }).to_byte(),
    (if pts_dts { 0x0A } else { 0x00 }).to_byte(),
  ])
  if pts_dts {
    // PTS+DTS 同在（Table 2-21）：PTS 前缀 '0011' + marker、DTS 前缀 '0001' + marker，各 5 字节；真实样本 80 C01 0E 31 00 03 7B B1 11 00 03 5F 91 同形
    hdr = hdr + pst_hex("31000100011100010001")
  }
  let body = hdr + payload
  pst_hex("000001E0") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 独立按位写器（规范校核：夹具不复用实现的位偏移假设，只按语法顺序逐位写）：MSB 先行
struct PsvBits {
  out : Array[Byte]
  mut acc : Int32
  mut n : Int32
}

///|
fn psv_bits() -> PsvBits {
  { out: [], acc: 0, n: 0, }
}

///|
fn psv_put(b : PsvBits, value : Int32, width~ : Int32) -> Unit {
  let mut i = width - 1
  while i >= 0 {
    let bit = (value >> i) & 1
    b.acc = (b.acc << 1) | bit
    b.n = b.n + 1
    if b.n == 8 {
      b.out.push(b.acc.to_byte())
      b.acc = 0
      b.n = 0
    }
    i = i - 1
  }
}

///|
/// 补 0 到字节边界
fn psv_pad(b : PsvBits) -> Unit {
  while b.n != 0 {
    psv_put(b, 0, width=1)
  }
}

///|
fn psv_bytes(b : PsvBits) -> Bytes {
  Bytes::from_array(b.out)
}

///|
/// 按语法顺序逐位写 sequence_header：起始码 32 / horizontal 12 / vertical 12 / aspect 4 / frame_rate_code 4 / bit_rate 18 / marker 1 /
/// vbv 10 / constrained 1 / load_intra 1 / [intra 矩阵 64×8] / load_non_intra 1 / [non_intra 矩阵 64×8] → 补到字节
fn psv_seq_bits(w : Int32, h : Int32, intra~ : Bytes, non~ : Bytes) -> Bytes {
  let b = psv_bits()
  psv_put(b, 0x000001B3, width=32)
  psv_put(b, w, width=12)
  psv_put(b, h, width=12)
  psv_put(b, 2, width=4)
  psv_put(b, 3, width=4)
  psv_put(b, 0x3FFFF, width=18)
  psv_put(b, 1, width=1)
  psv_put(b, 35, width=10)
  psv_put(b, 0, width=1)
  if intra.length() == 64 {
    psv_put(b, 1, width=1)
    for x in intra {
      psv_put(b, x.to_int(), width=8)
    }
  } else {
    psv_put(b, 0, width=1)
  }
  if non.length() == 64 {
    psv_put(b, 1, width=1)
    for x in non {
      psv_put(b, x.to_int(), width=8)
    }
  } else {
    psv_put(b, 0, width=1)
  }
  psv_pad(b)
  psv_bytes(b)
}

///|
/// 带「矩阵内伪起始码」的 64 字节矩阵：开头 00 00 01 B5 14 8A 00 01（像序列扩展），第 20 字节起 00 00 01 B3（像序列头），其余 0x33
fn psv_matrix(seed : Int32) -> Bytes {
  pst_hex("000001B5148A0001") +
  Bytes::make(8, seed.to_byte()) +
  pst_hex("000001B3") +
  Bytes::make(44, (seed + 1).to_byte())
}

///|
async fn psv_probe_video(f : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(pst_reader(f))
}

///|
/// 任意视频 stream_id 的 PES（无时间戳、未加扰），用于第二条视频流
fn psv_pes_vid(sid_hex : String, payload : Bytes) -> Bytes {
  let body = pst_hex("800000") + payload
  pst_hex("000001" + sid_hex) +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 0xE0 PES，PES 头第 6 字节直接给固定字节（加扰位独立断言用：0x80 = 00、0x90 = 01、0xA0 = 10、0xB0 = 11），其余 00 00
fn psv_pes_e0_hdr6(hdr6 : Int32, payload : Bytes) -> Bytes {
  let body = Bytes::from_array([hdr6.to_byte(), 0x00, 0x00]) + payload
  pst_hex("000001E0") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 0xBD 音频 PES（只带 PTS；子流 0x80 + AC-3 帧头），本单不建轨
fn psv_pes_bd() -> Bytes {
  let body = pst_hex("8080052100010001") +
    pst_hex("800300010B77FB79") +
    Bytes::make(100, 0x00)
  pst_hex("000001BD") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 0xBE 填充包
fn psv_pes_be(n : Int32) -> Bytes {
  let body = Bytes::make(n, 0xFF)
  pst_hex("000001BE") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// VOB 形态：pack + 系统头（条目 0xE0 / 0xBD）+ 0xE0（PTS+DTS，序列头 + 扩展 + 图像数据）+ 0xBD + pack + 0xE0（图像数据）+ 0xBE；**无 PSM、无终止码**
fn psv_vob(
  seq : Bytes,
  ext : Bytes,
  second_e0~ : Bytes = pst_hex("00000100000FFFF8"),
) -> Bytes {
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  psv_pes_e0(
    seq + ext + pst_hex("000001B8000800400000010000" + "0FFFF800"),
    pts_dts=true,
  ) +
  psv_pes_bd() +
  pst_pack("000103", 0) +
  psv_pes_e0(second_e0) +
  psv_pes_be(20)
}

///|
/// 一条视频轨的 (id, codec, width, height)；不是视频轨 / 没有轨 → fail
fn psv_video(r : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  assert_eq(
    r.tracks.length(),
    1,
    msg="ps_scan=" +
      (match pst_tag(r, "ps_scan") {
        Some(s) => s
        None => "<none>"
      }) +
      " ps_video=" +
      (match pst_tag(r, "ps_video") {
        Some(s) => s
        None => "<none>"
      }),
  )
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("not a video track")
  }
}

///|
async test "ps_video 正例·VOB 形态（MPEG-2 PS、无 PSM、无终止码、首包 PTS+DTS）：出 1 条视频轨 id 0xE0 / mpeg2video / 320×240；序列头帧率 25/1、序列扩展给出 Main@Main、4:2:0、8 位、逐行；码率、时长仍空；0xBD 不建轨；ps_scan 仍记 truncated + unmapped_pes；新标签 ps_video 记依据" {
  let f = psv_vob(psv_seq_hdr(320, 240), psv_seq_ext())
  let rd = pst_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.container, @moodiainfo.Container::MpegPs)
  let v = psv_video(r)
  assert_eq((v.id, v.codec), (0xE0, Some("mpeg2video")))
  assert_eq((v.width, v.height), (320, 240))
  // 序列头 frame_rate_code 3 = 25/1（扩展 n / d 都 0）；序列扩展的事实（ISO/IEC 13818-2 6.2.2.3）：
  // profile_and_level 0x48 = Main@Main、chroma_format 1 = 4:2:0、progressive_sequence 1 = 逐行；Main 档的 4:2:0 按规范是 8 位。
  // 码率 / 时长 / 色彩不读 → 空
  let fps25 = @moodiainfo.Rational::make(num=25, den=1).unwrap()
  assert_eq(v.frame_rate, Some(fps25))
  assert_eq((v.bitrate, v.duration, v.color), (None, None, None))
  assert_eq(v.bit_depth, Some(8))
  assert_eq(v.interlaced, Some(false))
  assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq((v.profile, v.level), (Some("Main"), Some("Main")))
  assert_true(v.codec_id is Some(_))
  // 0xE0 ×2 + 0xBD ×1 计 unmapped（0xBE 填充包无可选头不计）；文件尾无终止码仍按原口径记 truncated
  assert_eq(pst_tag(r, "ps_scan"), Some("truncated, unmapped_pes 3"))
  // pes = 看过的同 ID 视频 PES 数（已得尺寸后只数不读）
  assert_eq(
    pst_tag(r, "ps_video"),
    Some("sequence_header 320x240, sequence_extension 1, pes 2"),
  )
}

///|
async test "ps_video 正例·序列头跨两个 PES（首包负载只 5 字节 00 00 01 B3 14）：同流顺序拼接后取证 320×240" {
  let hdr = psv_seq_hdr(320, 240)
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(hdr[0:5].to_owned()) +
    psv_pes_e0(hdr[5:].to_owned() + psv_seq_ext()) +
    psv_pes_be(10)
  let r = @moodiainfo.probe(pst_reader(f))
  let v = psv_video(r)
  assert_eq((v.width, v.height), (320, 240))
  assert_eq(
    pst_tag(r, "ps_video"),
    Some("sequence_header 320x240, sequence_extension 1, pes 2"),
  )
}

///|
/// 初版错位夹具（勘误记录）：把 64 字节矩阵按字节对齐放在 b[12..76)、扩展放 b[76]——按「矩阵按字节对齐」的错误假设拼的；
/// 按真实位布局（矩阵从 bit 95 起、第二个标志在 b[75] 最低位），这个夹具的 b[75] = 0x11 最低位 1 → 解析器以为还有第二个矩阵 →
/// 等到 b[140] 都没有 → incomplete 不出轨。正确的四种布局见下面的独立按位夹具。
async test "ps_video 勘误记录·初版按字节对齐拼的矩阵夹具现在不出轨（b[75] 最低位 1 被当成 load_non_intra）" {
  // 正文第 7 字节 0x1A = vbv 低 5 位 00011、constrained 0、load_intra 1、b[11] bit 0 = 矩阵首字节的最高位
  let hdr1 = psv_seq_hdr(320, 240, load_intra=1)
  assert_eq(hdr1[11].to_int(), 0x1A)
  let matrix = pst_hex("000001B5148A00010000") + Bytes::make(54, 0x11)
  assert_eq(matrix.length(), 64)
  let r = @moodiainfo.probe(pst_reader(psv_vob(hdr1 + matrix, psv_seq_ext())))
  assert_eq(r.tracks.length(), 0)
  assert_eq(pst_tag(r, "ps_video"), Some("incomplete, pes 2"))
}

///|
async test "ps_video 反例·声明越文件（同一 VOB 截掉最后 100 字节 → 截口落在第二个 PES 的包体里）：无视频轨、ps_scan 记 truncated、ps_video 标签仍在但不出轨" {
  let f = psv_vob(psv_seq_hdr(320, 240), psv_seq_ext())
  let cut = f[0:f.length() - 100].to_owned()
  let r = @moodiainfo.probe(pst_reader(cut))
  assert_eq(r.tracks.length(), 0)
  // 截掉的 100 字节落在 0xBD 包里：走包在第二个 PES 停，unmapped 只计到首包 0xE0
  assert_eq(pst_tag(r, "ps_scan"), Some("truncated, unmapped_pes 1"))
  assert_eq(
    pst_tag(r, "ps_video"),
    Some("sequence_header 320x240, sequence_extension 1, pes 1"),
  )
}

///|
async test "ps_video 反例·坏标志位：序列头 marker 0 → rejected sequence_header_marker；扩展 marker 0 → rejected sequence_extension_marker；都不出轨" {
  let r1 = @moodiainfo.probe(
    pst_reader(psv_vob(psv_seq_hdr(320, 240, marker=0), psv_seq_ext())),
  )
  assert_eq(r1.tracks.length(), 0)
  assert_eq(
    pst_tag(r1, "ps_video"),
    Some("rejected sequence_header_marker, pes 2"),
  )
  let r2 = @moodiainfo.probe(
    pst_reader(psv_vob(psv_seq_hdr(320, 240), psv_seq_ext(marker=0))),
  )
  assert_eq(r2.tracks.length(), 0)
  assert_eq(
    pst_tag(r2, "ps_video"),
    Some("rejected sequence_extension_marker, pes 2"),
  )
}

///|
async test "ps_video 反例·缺字节：视频流只有一个 PES、负载只到序列头 12 字节就结束（后续无包）→ rejected incomplete；负载首字节不是 00 00 01 B3 → rejected no_sequence_header" {
  let short = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240)) +
    psv_pes_be(10)
  let r1 = @moodiainfo.probe(pst_reader(short))
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_video"), Some("incomplete, pes 1"))
  let nostart = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(pst_hex("00000100000FFFF80000001B5148A00010000")) +
    psv_pes_be(10)
  let r2 = @moodiainfo.probe(pst_reader(nostart))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_video"), Some("rejected no_sequence_header, pes 1"))
}

///|
async test "ps_video 反例·加扰：PES_scrambling_control 01（首包）→ rejected scrambled；00 → 照出" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext(), scramble=1) +
    psv_pes_be(10)
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 0)
  assert_eq(pst_tag(r, "ps_video"), Some("rejected scrambled, pes 1"))
}

///|
async test "ps_video 反例·尺寸为零（horizontal 0）→ rejected zero_size；MPEG-1 形（无扩展、直接图像头）→ rejected no_sequence_extension" {
  let r1 = @moodiainfo.probe(
    pst_reader(psv_vob(psv_seq_hdr(0, 240), psv_seq_ext())),
  )
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_video"), Some("rejected zero_size, pes 2"))
  let m1 = psv_vob(psv_seq_hdr(320, 240), pst_hex("000001B800080040"))
  let r2 = @moodiainfo.probe(pst_reader(m1))
  assert_eq(r2.tracks.length(), 0)
  assert_eq(
    pst_tag(r2, "ps_video"),
    Some("rejected no_sequence_extension, pes 2"),
  )
}

///|
async test "ps_video 反例·冲突：0xE0 与 0xE1 两条视频流都出现（无 PSM 分不清主视频）→ rejected ambiguous_video_streams、other_video_streams 1；已得尺寸也撤" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    psv_pes_vid("E1", pst_hex("00000100000FFFF8")) +
    psv_pes_be(10)
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 0)
  assert_eq(
    pst_tag(r, "ps_video"),
    Some("rejected ambiguous_video_streams, pes 1, other_video_streams 1"),
  )
}

///|
async test "ps_video 反例·原有映射优先：有 PSM（0xE0 → 0x02）→ 走映射出轨（codec_id stream_type 0x02）、ps_video 标签不出；PSM 迟到（在视频 PES 之后）→ 同样只按映射出、回退不生效" {
  let early = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    psv_pes_e0(pst_hex("00000100000FFFF8")) +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(early))
  assert_eq(r1.tracks.length(), 2)
  let (k, id, codec, cid, _) = pst_track_summary(r1.tracks[0])
  assert_eq(
    (k, id, codec, cid),
    ("video", 0xE0, Some("mpeg2video"), Some("stream_type 0x02")),
  )
  assert_eq(pst_tag(r1, "ps_video"), None)
  let late = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    pst_psm_a() +
    psv_pes_e0(pst_hex("00000100000FFFF8")) +
    pst_pes_c0() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(late))
  assert_eq(r2.tracks.length(), 2)
  let (k2, id2, codec2, cid2, _) = pst_track_summary(r2.tracks[0])
  assert_eq(
    (k2, id2, codec2, cid2),
    ("video", 0xE0, Some("mpeg2video"), Some("stream_type 0x02")),
  )
  assert_eq(pst_tag(r2, "ps_video"), None)
}

///|
async test "ps_video 反例·MPEG-1 形 pack 头（第 5 字节 '00'）：按原设计 mpeg1_pack_header 停走，不出回退轨" {
  let f = pst_hex("000001BA210004000401" + "000103") +
    Bytes::from_array([0xF8]) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    psv_pes_be(10)
  let r = @moodiainfo.probe(pst_reader(f))
  assert_eq(r.tracks.length(), 0)
  assert_eq(pst_tag(r, "ps_scan"), Some("mpeg1_pack_header"))
  assert_eq(pst_tag(r, "ps_video"), None)
}

///|
async test "ps_video 读量：回退取负载前缀都在已读窗内，读请求数与没有序列头时相同（ps_video 标签不带 extra_reads）；到终止码的文件也出轨且 ps_scan 不记 truncated" {
  let f_with = psv_vob(psv_seq_hdr(320, 240), psv_seq_ext())
  let f_without = psv_vob(
    pst_hex("00000100000FFFF8" + "0000000000000000000000000"),
    psv_seq_ext(),
  )
  let rdw = pst_reader(f_with)
  let rwo = pst_reader(f_without)
  let r1 = @moodiainfo.probe(rdw)
  ignore(@moodiainfo.probe(rwo))
  assert_eq(rdw.calls, rwo.calls)
  assert_false(pst_tag(r1, "ps_video").unwrap().contains("extra_reads"))
  // 带终止码：走包完整、truncated 不记
  let ended = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    psv_pes_bd() +
    pst_hex("000001B9")
  let r2 = @moodiainfo.probe(pst_reader(ended))
  assert_eq(psv_video(r2).width, 320)
  assert_eq(pst_tag(r2, "ps_scan"), Some("unmapped_pes 2"))
}

///|
/// 两处 load 标志「低位相反」用例（规范校核）：load_intra 1 时，真正的 load_non_intra 在 intra 矩阵之后的 1 位 = b[75] 最低位，
/// 不是 b[11] 最低位。独立按位写器只按语法顺序逐位写（不复用实现的位置算术）：① 仅首矩阵（b[11] 最低位是矩阵首字节的高位、b[75] 最低位 0）；
/// ② 两矩阵（b[75] 最低位 1）；③ 仅第二矩阵（b[11] 最低位 1、无首矩阵）；④ 两矩阵内都带伪起始码
async test "ps_video 量化矩阵四种布局（独立按位夹具）：仅首 / 两矩阵 / 仅第二 / 两矩阵带伪起始码 → 都按结构取证 320×240；扩展位置分别 76 / 140 / 76 / 12" {
  let m1 = psv_matrix(0x33)
  let m2 = psv_matrix(0x55)
  let none = b""
  let ext = psv_seq_ext()
  let only_intra = psv_seq_bits(320, 240, intra=m1, non=none)
  let both = psv_seq_bits(320, 240, intra=m1, non=m2)
  let only_non = psv_seq_bits(320, 240, intra=none, non=m2)
  let none_hdr = psv_seq_bits(320, 240, intra=none, non=none)
  // 按位写器算长：94 位 + 1 + 64×8 [+ 1 + 64×8] 补到字节 → 76 / 140；只第二矩阵 94+1+1+512 = 608 → 76；无矩阵 96 位 → 12
  assert_eq(only_intra.length(), 76)
  assert_eq(both.length(), 140)
  assert_eq(only_non.length(), 76)
  assert_eq(none_hdr.length(), 12)
  // 无矩阵布局与样本字节逐字节同（psv_seq_hdr 独立构造）
  assert_true(none_hdr == psv_seq_hdr(320, 240))
  let ra = psv_probe_video(psv_vob(only_intra, ext))
  assert_eq((psv_video(ra).width, psv_video(ra).height), (320, 240))
  let rb = psv_probe_video(psv_vob(both, ext))
  assert_eq((psv_video(rb).width, psv_video(rb).height), (320, 240))
  let rc = psv_probe_video(psv_vob(only_non, ext))
  assert_eq((psv_video(rc).width, psv_video(rc).height), (320, 240))
  // 扩展位置钉住：仅首矩阵的 76 字节后紧跟扩展（替换成图像头就不出）；两矩阵 140 字节后放图像头也不出
  let r_bad = psv_probe_video(psv_vob(only_intra, pst_hex("00000100000FFFF8")))
  assert_eq(r_bad.tracks.length(), 0)
  assert_eq(
    pst_tag(r_bad, "ps_video"),
    Some("rejected no_sequence_extension, pes 2"),
  )
  let r_bad2 = psv_probe_video(psv_vob(both, pst_hex("00000100000FFFF8")))
  assert_eq(r_bad2.tracks.length(), 0)
  assert_eq(
    pst_tag(r_bad2, "ps_video"),
    Some("rejected no_sequence_extension, pes 2"),
  )
}

///|
async test "ps_video 量化矩阵·截在第二个标志之前（load_intra 1、流在 intra 矩阵第 40 字节处结束）→ incomplete 不出轨；两矩阵跨 3 个 PES 拼接 → 320×240、pes 3" {
  let both = psv_seq_bits(
      320,
      240,
      intra=psv_matrix(0x33),
      non=psv_matrix(0x55),
    ) +
    psv_seq_ext()
  let cut = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(both[0:52].to_owned()) +
    psv_pes_be(10)
  let r1 = psv_probe_video(cut)
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_video"), Some("incomplete, pes 1"))
  let split = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(both[0:30].to_owned()) +
    psv_pes_e0(both[30:100].to_owned()) +
    psv_pes_e0(both[100:].to_owned()) +
    psv_pes_be(10)
  let r2 = psv_probe_video(split)
  assert_eq((psv_video(r2).width, psv_video(r2).height), (320, 240))
  assert_eq(
    pst_tag(r2, "ps_video"),
    Some("sequence_header 320x240, sequence_extension 1, pes 3"),
  )
}

///|
/// 加扰三态（规范校核：首包 / 拼接中 / 已得尺寸后，同 ID 再来加扰包都要拒绝；掩码用固定字节）：0x80 = 00 放行；0x90 / 0xA0 / 0xB0 = 01 / 10 / 11 拒
async test "ps_video 加扰掩码与三态：首包 0x90 → scrambled；拼接中第 2 包 0xA0 → scrambled（首包已收 5 字节）；已得尺寸后第 2 包 0xB0 → 仍撤回不出轨；固定字节 0x80 全程放行" {
  let seq = psv_seq_hdr(320, 240)
  let ext = psv_seq_ext()
  // 首包
  let f1 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0_hdr6(0x90, seq + ext) +
    psv_pes_be(10)
  let r1 = psv_probe_video(f1)
  assert_eq(r1.tracks.length(), 0)
  assert_eq(pst_tag(r1, "ps_video"), Some("rejected scrambled, pes 1"))
  // 拼接中：首包 0x80 只带 5 字节，第 2 包 0xA0（pes 计看过的两包）
  let f2 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0_hdr6(0x80, seq[0:5].to_owned()) +
    psv_pes_e0_hdr6(0xA0, seq[5:].to_owned() + ext) +
    psv_pes_be(10)
  let r2 = psv_probe_video(f2)
  assert_eq(r2.tracks.length(), 0)
  assert_eq(pst_tag(r2, "ps_video"), Some("rejected scrambled, pes 2"))
  // 已得尺寸后：首包 0x80 取齐，第 2 包 0xB0 → 已得也撤回
  let f3 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0_hdr6(0x80, seq + ext) +
    psv_pes_e0_hdr6(0xB0, pst_hex("00000100000FFFF8")) +
    psv_pes_be(10)
  let r3 = psv_probe_video(f3)
  assert_eq(r3.tracks.length(), 0)
  assert_eq(pst_tag(r3, "ps_video"), Some("rejected scrambled, pes 2"))
  // 固定字节 0x80 两包都放行
  let f4 = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0_hdr6(0x80, seq + ext) +
    psv_pes_e0_hdr6(0x80, pst_hex("00000100000FFFF8")) +
    psv_pes_be(10)
  let r4 = psv_probe_video(f4)
  assert_eq(psv_video(r4).width, 320)
}
