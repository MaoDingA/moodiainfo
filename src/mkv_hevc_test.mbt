///|
/// MKV/WebM H.265（V_MPEGH/ISO/HEVC）经公开 `probe` 的黑盒测试（hevc1）。
/// 证据只有 CodecPrivate 里的 HEVCDecoderConfigurationRecord + SPS（读到 bit_depth_chroma_minus8 为止）。
/// 正例与反例各有一组**手算字节**（逐字节推导写在下面；初稿固定头多了一个 00、P2 长度写成 27、N1 少一位，
/// 复核指出后整段重算，首败日志保留），不依赖白盒造数器。合成单测，不计覆盖率。

///|
/// 手算固定头 H（23 字节，零基偏移）：
/// [0] 01 configurationVersion=1；[1] 01 profile_space 0 / tier 0 / profile_idc 1（Main）；
/// [2..5] 40 00 00 00 兼容标志（bit 1）；[6..11] b0 00 00 00 00 00 约束：progressive 1 / interlaced 0 / non_packed 1 / frame_only 1 + 44 位 0；
/// [12] 1e level_idc 30；[13] f0 高 4 位保留 '1111' + min_spatial_segmentation_idc 高 4 位 0；[14] 00 低 8 位；
/// [15] fc 保留 '111111' + parallelismType 0；[16] fd 保留 + chromaFormat 1（4:2:0）；
/// [17] f8 保留 '11111' + bitDepthLumaMinus8 0；[18] f8 保留 + bitDepthChromaMinus8 0；
/// [19..20] 00 00 avgFrameRate；[21] 0f constantFrameRate 00 / numTemporalLayers 001 / temporalIdNested 1 / lengthSizeMinusOne 11（4 字节；与真样本 x265 同；
/// 初稿写 13 把层数算成 2，真样本对照后改正）；[22] 02 numOfArrays。
fn mkbt_hevc_head(
  chroma~ : Int32 = 1,
  bd_luma~ : Int32 = 0,
  bd_chroma~ : Int32 = 0,
  set~ : Array[(Int32, Byte)] = [],
) -> Bytes {
  // Bytes 不可变：先用 Array[Byte] 组装
  let a : Array[Byte] = []
  a.push(b'\x01')
  a.push(b'\x01')
  a.push(b'\x40')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\xB0')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x1E')
  a.push(b'\xF0')
  a.push(b'\x00')
  a.push(b'\xFC')
  a.push((0xFC | chroma).to_byte())
  a.push((0xF8 | bd_luma).to_byte())
  a.push((0xF8 | bd_chroma).to_byte())
  a.push(b'\x00')
  a.push(b'\x00')
  a.push(b'\x0F')
  a.push(b'\x02')
  for (i, v) in set {
    a[i] = v
  }
  Bytes::from_array(a)
}

///|
/// 手算 SPS NAL（含 2 字节 NAL 头，防竞争字节已插）。RBSP 去防竞争后的字节（r1 起）：
/// r1 01 vps_id 0 / max_sub_layers_minus1 0 / temporal_id_nesting 1（真样本 x265 同；初稿写 0，复核指出两种造数器同错风险，
/// 解析器对 nesting 不核、造数器改正例）；r2 01 profile_space 0 / tier 0 / profile_idc 1；
/// r3..6 40 00 00 00 兼容标志；r7..12 b0 00 00 00 00 00（4 个源标志 + 44 位保留）；r13 1e level_idc 30；
/// 之后 sps_id ue(0)=1、chroma_format_idc ue(1)=010、width / height ue、conf_win、位深 ue(0)、log2_poc ue(0)、
/// ordering_present 1、(max_dec ue(1)=010 / reorder ue(0)=1 / latency ue(0)=1)、min_cb ue(0)、diff_cb ue(3)=00100、
/// min_tb ue(0)、diff_tb ue(3)、depth_inter / intra ue(0)、scaling 0 / amp 1 / sao 1 / pcm 0、num_st_rps ue(0)、lt 0、
/// temporal_mvp 1 / strong_intra 1 / vui 0 / ext 0 / stop 1。
/// P1：width=height=ue(64)=0000001000001、无裁剪 → r14 a0 / r15 20 / r16 81 / r17 05 / r18 eb / r19 92 / r20 4d / r21 ac / r22 80
///     （r21 = sao 1 / pcm 0 / num_st_rps 1 / lt 0 / temporal_mvp 1 / strong 1 / vui 0 / ext 0；初稿抄成 b8，白盒交叉比对抓出）；
///     r3..6 插一处 03（40 00 00 03 00）、r7..13 插两处（b0 00 00 03 00 00 03 00 1e）→ NAL 2+22+3 = **27 字节**。
/// P2：width=height=ue(72)=0000001001001（k = 72+1 = 73；初稿写成 k=72 被解析成 71，logs/08 保留）、conf_win 1、
///     左 ue(2)=011 / 右 ue(1)=010 / 上 ue(1)=010 / 下 ue(0)=1
///     → r14 a0 / r15 24 / r16 81 / r17 26 / r18 d2 / r19 fa / r20 e4 / r21 93 / r22 6b / r23 20；RBSP 23 → NAL **28 字节**。
/// 4:2:0 裁剪单位 2×2：72−(2+1)×2 = 66、72−(1+0)×2 = 70。
fn mkbt_hevc_sps1() -> Bytes {
  // 42 01 | 01 01 | 40 00 00 03 00 | b0 00 00 03 00 00 03 00 1e | a0 20 81 05 eb 92 4d ac 80
  mkt_bytes("420101014000000300b0000003000003001ea0208105eb924dac80")
}

///|
fn mkbt_hevc_sps2() -> Bytes {
  // 42 01 | 01 01 | 40 00 00 03 00 | b0 00 00 03 00 00 03 00 1e | a0 24 81 26 d2 fa e4 93 6b 20
  mkt_bytes("420101014000000300b0000003000003001ea0248126d2fae4936b20")
}

///|
/// 组装：固定头（23）+ SPS 数组（a1 + numNalus 1 + 长度，5 字节）+ PPS 数组（a2 + 1 条 + 3 字节 44 01 80，8 字节，只核长度与头）。
/// 初稿漏了 numNalus 两个字节（解析把 001b 当成 27 条 NAL），靠长度断言 61 != 63 抓出。
fn mkbt_hevc_record(
  sps : Bytes,
  head~ : Bytes = mkbt_hevc_head(),
  arr_hdr~ : Int32 = 0xA1,
) -> Bytes {
  let n = sps.length()
  let sps_arr = Bytes::from_array([
      arr_hdr.to_byte(),
      b'\x00',
      b'\x01',
      (n >> 8).to_byte(),
      (n & 0xFF).to_byte(),
    ]) +
    sps
  head + sps_arr + mkt_bytes("a200010003440180")
}

///|
async test "hevc1 手算字节自检：固定头 23 字节、各字段偏移、SPS 长度 27 / 28、去防竞争后 22 / 23 字节" {
  let h = mkbt_hevc_head()
  assert_eq(h.length(), 23)
  assert_eq(
    (h[0], h[1], h[6], h[12], h[13], h[15], h[16], h[21], h[22]),
    (
      b'\x01', b'\x01', b'\xB0', b'\x1E', b'\xF0', b'\xFC', b'\xFD', b'\x0F', b'\x02',
    ),
  )
  let p1 = mkbt_hevc_sps1()
  let p2 = mkbt_hevc_sps2()
  assert_eq(p1.length(), 27)
  assert_eq(p2.length(), 28)
  // 去防竞争（只给自检用：把 00 00 03 后跟 ≤03 的 03 去掉）
  let r1 = mkbt_hevc_strip(p1)
  let r2 = mkbt_hevc_strip(p2)
  assert_eq(r1.length(), 24) // 2 字节 NAL 头 + 22
  assert_eq(r2.length(), 25) // 2 + 23
  // NAL 头：forbidden 0 / type 33 / layer 0 / tid+1 1；r1 = 01（nesting 1）、r2 = 01（profile Main）、r3 = 40
  assert_eq(
    (r1[0], r1[1], r1[2], r1[3], r1[4]),
    (b'\x42', b'\x01', b'\x01', b'\x01', b'\x40'),
  )
  assert_eq(r1[14], b'\x1E') // 偏移 14 = NAL 头 2 + r13（level_idc）
  let rec = mkbt_hevc_record(p1)
  assert_eq(rec.length(), 23 + 5 + 27 + 8)
  // 偏移：[22] numOfArrays、[23] 数组头、[24..25] numNalus、[26..27] nalUnitLength、[28] NAL 首字节、[55] PPS 数组头、[60] PPS NAL 首字节
  assert_eq(
    (rec[22], rec[23], rec[24], rec[26], rec[28], rec[55], rec[60]),
    (b'\x02', b'\xA1', b'\x00', b'\x00', b'\x42', b'\xA2', b'\x44'),
  )
}

///|
fn mkbt_hevc_strip(nal : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let mut z = 0
  for i in 2..<nal.length() {
    let b = nal[i]
    if z >= 2 && b == b'\x03' {
      z = 0
    } else {
      out.push(b)
      z = if b == b'\x00' { z + 1 } else { 0 }
    }
  }
  let full : Array[Byte] = [nal[0], nal[1]]
  for b in out {
    full.push(b)
  }
  Bytes::from_array(full)
}

///|
async test "hevc1 反例（公开 probe）：手算正例 P1 → hevc / 64×64 / 8 位 / 4:2:0；P2 → 66×70" {
  let data = mkbt_min_file(
    mkbt_hevc_track(1L, mkbt_hevc_record(mkbt_hevc_sps1())) +
    mkbt_hevc_track(2L, mkbt_hevc_record(mkbt_hevc_sps2())),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.tracks.length(), 2)
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.width, v1.height, v1.bit_depth), (64, 64, Some(8)))
  assert_eq(avcb_chroma(v1), "420")
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.width, v2.height, v2.bit_depth), (66, 70, Some(8)))
  assert_eq(avcb_chroma(v2), "420")
  let json = report.to_json_string()
  assert_eq(json.contains("\"codec\": \"hevc\""), true)
  assert_eq(json.contains("\"width\": 64"), true)
  assert_eq(json.contains("\"width\": 66"), true)
  assert_eq(json.contains("\"bit_depth\": 8"), true)
}

///|
/// 手算反例，每个只改 P1 的一个因素；对应正例是 P1 本身（上一条）。
/// N1 配置头 chromaFormat 2 vs SPS 4:2:0；N2 [15] 保留位 011111；N3 lengthSizeMinusOne 2；
/// N4 配置头位深 10 vs SPS 8；N5 SPS forbidden_zero_bit 1；N6 SPS nuh_layer_id 1；N7 SPS 截在尾部；N8 固定头截在 12；
/// N9 数组保留位 1；N10 [13] 保留位写成 c0（高 4 位 1100）。
async test "hevc1：十个手算反例各改一个因素 → 轨照报（codec hevc）但尺寸 / 位深 / 色度全空，不崩" {
  let p1 = mkbt_hevc_sps1()
  let n1 = mkbt_hevc_record(p1, head=mkbt_hevc_head(chroma=2))
  let n2 = mkbt_hevc_record(p1, head=mkbt_hevc_head(set=[(15, b'\x7C')]))
  let n3 = mkbt_hevc_record(p1, head=mkbt_hevc_head(set=[(21, b'\x12')]))
  let n4 = mkbt_hevc_record(p1, head=mkbt_hevc_head(bd_luma=2, bd_chroma=2))
  let n5 = mkbt_hevc_record(
    mkt_bytes("c20101014000000300b0000003000003001ea0208105eb924dac80"),
  ) // 42 → c2
  let n6 = mkbt_hevc_record(
    mkt_bytes("420901014000000300b0000003000003001ea0208105eb924dac80"),
  ) // 01 → 09（layer 1）
  let n7 = mkbt_hevc_record(p1)[:mkbt_hevc_record(p1).length() - 6].to_owned()
  let n8 = mkbt_hevc_record(p1)[:12].to_owned()
  let n9 = mkbt_hevc_record(p1, arr_hdr=0xE1)
  let n10 = mkbt_hevc_record(p1, head=mkbt_hevc_head(set=[(13, b'\xC0')]))
  assert_eq(n1.length(), 63)
  assert_eq(n5.length(), 63)
  assert_eq(n6.length(), 63)
  assert_eq(n7.length(), 57)
  assert_eq(n8.length(), 12)
  let data = mkbt_min_file(
    mkbt_hevc_track(1L, n1) +
    mkbt_hevc_track(2L, n2) +
    mkbt_hevc_track(3L, n3) +
    mkbt_hevc_track(4L, n4) +
    mkbt_hevc_track(5L, n5) +
    mkbt_hevc_track(6L, n6) +
    mkbt_hevc_track(7L, n7) +
    mkbt_hevc_track(8L, n8) +
    mkbt_hevc_track(9L, n9) +
    mkbt_hevc_track(10L, n10) +
    mkbt_hevc_track(11L, mkbt_hevc_record(p1)),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.tracks.length(), 11)
  for i in 0..<10 {
    let v = mkbt_video_of(report, i)
    assert_eq((v.width, v.height, v.bit_depth), (0, 0, None))
    assert_eq(avcb_chroma(v), "none")
  }
  let ok = mkbt_video_of(report, 10)
  assert_eq((ok.width, ok.height, ok.bit_depth), (64, 64, Some(8)))
  assert_eq(report.to_json_string().contains("\"codec\": \"hevc\""), true)
}

///|
async test "hevc1：容器显式值优先（PixelWidth/Height 100×50、Colour > BitsPerChannel 10）+ 合法配置头 → 容器值不动，色度仍由 SPS 补" {
  let data = mkbt_min_file(
    mkbt_hevc_track(
      1L,
      mkbt_hevc_record(mkbt_hevc_sps1()),
      wh=Some((100L, 50L)),
      bpc=Some(10L),
    ) +
    mkbt_hevc_track(2L, mkbt_hevc_record(mkbt_hevc_sps1())),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.width, v1.height, v1.bit_depth), (100, 50, Some(10)))
  assert_eq(avcb_chroma(v1), "420")
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.width, v2.height, v2.bit_depth), (64, 64, Some(8)))
}

///|
async test "hevc1：受限 Reader——短读替身 20 字节不报轨、不限短读与整条一致；I/O 错误在第 3 次读取抛出，不伪造空报告" {
  let data = mkbt_min_file(
    mkbt_hevc_track(1L, mkbt_hevc_record(mkbt_hevc_sps1())),
  )
  let short = @moodiainfo.probe(vr_short(data, 20))
  assert_eq(short.tracks.length(), 0)
  let full = @moodiainfo.probe(vr_short(data, 0))
  assert_eq(
    (mkbt_video_of(full, 0).width, mkbt_video_of(full, 0).bit_depth),
    (64, Some(8)),
  )
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
/// HEVC 视频轨：可选 PixelWidth / PixelHeight / BitsPerChannel（容器显式值）、CodecPrivate。
fn mkbt_hevc_track(
  n : Int64,
  cp : Bytes,
  wh~ : (Int64, Int64)? = None,
  bpc~ : Int64? = None,
) -> Bytes {
  let mut video = b""
  match wh {
    Some((w, h)) =>
      video = video +
        mkbt_el(b"\xB0", mkbt_uint(w)) +
        mkbt_el(b"\xBA", mkbt_uint(h))
    None => ()
  }
  match bpc {
    // 规范路径 Video > Colour（55B0）> BitsPerChannel（55B2），不嵌在 MatrixCoefficients（55B1）里
    Some(b) =>
      video = video + mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(b)))
    None => ()
  }
  mkbt_track(
    n,
    1L,
    b"V_MPEGH/ISO/HEVC",
    mkbt_el(b"\xE0", video) + mkbt_codec_private(cp),
  )
}

///|
/// CodecPrivate 元素尺寸边界（hevc1 补核，复核指出 .mbtx 生成器 vint 多字节错：续字节应是 8 位不是 7 位）。
/// 这里不依赖 mkbt_size：尺寸 vint 逐个手算——126 → fe；127 → 40 7f（1 字节 fe 以外的 127 = ff 是全 1 未知值，必须升 2 字节）；
/// 128 → 40 80；2438 → 49 86（0x0986）；16382 → 7f fe；16383 → 20 3f ff（2 字节 7f ff 是未知值，必须升 3 字节）。
/// 记录体 = 固定头 23 + SPS 数组 5+27 + PPS 数组 8 + SEI 数组（27 0001 + 16 位长度 + NAL：头 4e 01 + 填 ff）= 68 + L，
/// 用 L 把总长凑到 126 / 127 / 128 / 16382 / 16383；2438 直接用真 hvcC。全部走公开 probe 的内存 Reader。
fn mkbt_hevc_sized(total : Int32) -> Bytes {
  let l = total - 68
  let sei = mkt_bytes("270001") +
    Bytes::from_array([(l >> 8).to_byte(), (l & 0xFF).to_byte()]) +
    mkt_bytes("4e01") +
    Bytes::makei(l - 2, fn(_i) { b'\xFF' })
  // 加了 SEI 数组，固定头 numOfArrays 要同步改 3（首跑漏改，解析在第 2 个数组后停、残字节 → None，logs/70 首败）
  mkbt_hevc_record(mkbt_hevc_sps1(), head=mkbt_hevc_head(set=[(22, b'\x03')])) +
  sei
}

///|
async test "hevc1：CodecPrivate 尺寸边界 126 / 127 / 128 / 16382 / 16383（手算 vint）+ 2438 真 hvcC，内存 Reader 都能读到轨并解出 64×64 / 320×240" {
  let cases : Array[(Int32, Bytes, Int32)] = [
    (126, b"\xFE", 64),
    (127, b"\x40\x7F", 64),
    (128, b"\x40\x80", 64),
    (16382, b"\x7F\xFE", 64),
    (16383, b"\x20\x3F\xFF", 64),
  ]
  let mut tracks = b""
  let mut n = 1L
  for (total, size_bytes, _) in cases {
    let rec = mkbt_hevc_sized(total)
    assert_eq(rec.length(), total)
    tracks = tracks +
      mkbt_track(
        n,
        1L,
        b"V_MPEGH/ISO/HEVC",
        mkbt_el(b"\xE0", b"") + b"\x63\xA2" + size_bytes + rec,
      )
    n = n + 1L
  }
  // 2438：真 hvcC，尺寸 49 86
  let real = hevc_real_hvcc()
  tracks = tracks +
    mkbt_track(
      n,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_el(b"\xE0", b"") + b"\x63\xA2" + b"\x49\x86" + real,
    )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 6)
  for i in 0..<5 {
    let v = mkbt_video_of(report, i)
    assert_eq((v.width, v.height, v.bit_depth), (64, 64, Some(8)))
  }
  let v = mkbt_video_of(report, 5)
  assert_eq((v.width, v.height, v.bit_depth), (320, 240, Some(8)))
  // hevc2：助手修好后 16383 经 mkbt_codec_private 编成 20 3f ff（修前 7f ff 是未知尺寸），且公开 probe 经助手造的轨能读到
  //（首败 hevc2/logs/02：修前位深空）。元素 = 63 a2 + 尺寸 + 体。
  assert_eq(
    mkbt_codec_private(mkbt_hevc_sized(126))[2:4].to_owned(),
    b"\x40\x7E",
  )
  assert_eq(
    mkbt_codec_private(mkbt_hevc_sized(127))[2:4].to_owned(),
    b"\x40\x7F",
  )
  assert_eq(
    mkbt_codec_private(mkbt_hevc_sized(2438))[2:4].to_owned(),
    b"\x49\x86",
  )
  assert_eq(
    mkbt_codec_private(mkbt_hevc_sized(16383))[2:5].to_owned(),
    b"\x20\x3F\xFF",
  )
  let via_helper = mkbt_min_file(
    mkbt_track(
      9L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_el(b"\xE0", b"") + mkbt_codec_private(mkbt_hevc_sized(16383)),
    ),
  )
  let rh = @moodiainfo.probe(@moodiainfo.memory_reader(via_helper))
  assert_eq(rh.tracks.length(), 1)
  assert_eq(
    (mkbt_video_of(rh, 0).width, mkbt_video_of(rh, 0).bit_depth),
    (64, Some(8)),
  )
  // 刻意非最短合法编码（126 用 3 字节 20 00 7e）照收；显式未知尺寸（7f ff）按既有口径：轨照报、私有头不读、位深空、不崩
  let non_short = mkbt_min_file(
    mkbt_track(
      10L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_el(b"\xE0", b"") + b"\x63\xA2\x20\x00\x7E" + mkbt_hevc_sized(126),
    ) +
    mkbt_track(
      11L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_el(b"\xE0", b"") + b"\x63\xA2\x7F\xFF" + mkbt_hevc_sized(126),
    ),
  )
  let rx = @moodiainfo.probe(@moodiainfo.memory_reader(non_short))
  assert_eq(rx.tracks.length(), 2)
  assert_eq(
    (mkbt_video_of(rx, 0).width, mkbt_video_of(rx, 0).bit_depth),
    (64, Some(8)),
  )
  let unk = mkbt_video_of(rx, 1)
  assert_eq((unk.width, unk.bit_depth, unk.codec), (0, None, Some("hevc")))
}
