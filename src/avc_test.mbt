///|
/// avc.mbt 经公开 `probe` 的黑盒测试（MKV V_MPEG4/ISO/AVC 的 CodecPrivate → VideoTrack 缺值）。
/// 真字节来自 W/avc1/samples 六份 libx264 文件的 CodecPrivate（logs/12_avcc_bytes.log）；轨里故意不写 Video 元素，
/// 证明值来自配置头而不是容器字段。合成单测，不计 MediaInfo 字段覆盖率。

///|
fn avcb_hex(hex : String) -> Bytes {
  Bytes::makei(hex.length() / 2, fn(i) {
    let hi = hex[2 * i].to_int()
    let lo = hex[2 * i + 1].to_int()
    (((if hi >= 97 { hi - 97 + 10 } else { hi - 48 }) << 4) |
    (if lo >= 97 { lo - 97 + 10 } else { lo - 48 })).to_byte()
  })
}

///|
let avcb_base420 = "0142c00affe1001a6742c00ad90426c05a810100a000000300200000030281e244c901000568cb83cb20"

///|
let avcb_high10 = "016e000affe10019676e000aa6cd94426c05b2000003000200000300281e244b2c01000668ebe3cb22c0fdfafa00"

///|
let avcb_high422 = "017a000affe10018677a000abcd94426c044000003000400000300503c48965801000668ebe3cb22c0fef8f800"

///|
let avcb_high444 = "01f4000affe1001767f4000a919b2884d80880000003008000000a078912cb01000668ebe3c44844fff8f800"

///|
let avcb_crop = "0164000affe100196764000aacd94427965c0440000003004000000503c489658001000668ebe3cb22c0fdf8f800"

///|
/// 只带 CodecPrivate 的 AVC 轨（不写 Video 元素）。
fn avcb_track(n : Int64, cp : Bytes, extra~ : Bytes = b"") -> Bytes {
  mkbt_track(n, 1L, b"V_MPEG4/ISO/AVC", mkbt_codec_private(cp) + extra)
}

///|
fn avcb_chroma(v : @moodiainfo.VideoTrack) -> String {
  match v.chroma_subsampling {
    None => "none"
    Some(@moodiainfo.ChromaFormat::Monochrome) => "mono"
    Some(@moodiainfo.ChromaFormat::Yuv420) => "420"
    Some(@moodiainfo.ChromaFormat::Yuv422) => "422"
    Some(@moodiainfo.ChromaFormat::Yuv444) => "444"
  }
}

///|
async test "probe → JSON：真实 avcC、轨不写 Video 元素 → 尺寸 / 位深 / 色度 / VUI 颜色 / 逐行 从 SPS 补齐；VUI 里没写的留 null" {
  let tracks = avcb_track(1L, avcb_hex(avcb_base420)) +
    avcb_track(2L, avcb_hex(avcb_high10)) +
    avcb_track(3L, avcb_hex(avcb_high422)) +
    avcb_track(4L, avcb_hex(avcb_high444)) +
    avcb_track(5L, avcb_hex(avcb_crop))
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 5)
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.width, v1.height), (64, 64))
  assert_eq(avcb_chroma(v1), "420")
  assert_eq(v1.bit_depth, Some(8))
  // 真文件 VUI 只写了 matrix=BT.709：原色 / 传递是规范值 2（未定义）→ null
  let c1 = v1.color.unwrap()
  assert_eq(c1.matrix, Some(1))
  assert_eq(c1.primaries, None)
  assert_eq(c1.transfer, None)
  assert_eq(c1.full_range, Some(false))
  assert_eq(v1.interlaced, Some(false))
  let v2 = mkbt_video_of(report, 1)
  assert_eq(v2.bit_depth, Some(10))
  assert_eq(v2.color.unwrap().full_range, Some(true))
  let v3 = mkbt_video_of(report, 2)
  assert_eq(avcb_chroma(v3), "422")
  let v4 = mkbt_video_of(report, 3)
  assert_eq(avcb_chroma(v4), "444")
  assert_true(v4.color is None)
  let v5 = mkbt_video_of(report, 4)
  assert_eq((v5.width, v5.height), (56, 56))
  let json = report.to_json_string()
  assert_true(json.contains("\"chroma_subsampling\": \"4:2:2\""))
  assert_true(json.contains("\"primaries\": null"))
  assert_true(json.contains("\"interlaced\": false"))
}

///|
async test "probe → JSON：轨显式值优先（PixelWidth / Colour BitsPerChannel / Range / FlagInterlaced=1 隔行）；FlagInterlaced=0 未指定 → 由 SPS 补成逐行；=2 逐行照记" {
  let cp = avcb_hex(avcb_high10)
  let tracks = mkbt_track(
      1L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_codec_private(cp) +
      mkbt_el(b"\xE0", mkbt_el(b"\xB0", mkbt_uint(100))),
    ) +
    mkbt_track(
      2L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_codec_private(cp) +
      mkbt_el(
        b"\xE0",
        mkbt_el(b"\x55\xB0", mkbt_el(b"\x55\xB2", mkbt_uint(12))) +
        mkbt_el(b"\x55\xB9", mkbt_uint(2)),
      ),
    ) +
    mkbt_track(
      3L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_codec_private(cp) + mkbt_el(b"\xE0", mkbt_el(b"\x9A", mkbt_uint(1L))),
    ) +
    mkbt_track(
      4L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_codec_private(cp) + mkbt_el(b"\xE0", mkbt_el(b"\x9A", mkbt_uint(0L))),
    ) +
    mkbt_track(
      5L,
      1L,
      b"V_MPEG4/ISO/AVC",
      mkbt_codec_private(cp) + mkbt_el(b"\xE0", mkbt_el(b"\x9A", mkbt_uint(2L))),
    )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  let v1 = mkbt_video_of(report, 0)
  assert_eq(v1.width, 100)
  assert_eq(v1.height, 64)
  assert_eq(v1.bit_depth, Some(10))
  let v2 = mkbt_video_of(report, 1)
  assert_eq(v2.bit_depth, Some(12))
  assert_eq(v2.color.unwrap().full_range, Some(true))
  assert_eq(mkbt_video_of(report, 2).interlaced, Some(true))
  // FlagInterlaced=0 是「未指定」，不是逐行：SPS 说只含帧 → 逐行
  assert_eq(mkbt_video_of(report, 3).interlaced, Some(false))
  assert_eq(mkbt_video_of(report, 4).interlaced, Some(false))
}

///|
async test "probe → JSON：坏 avcC 只影响自己这条轨（版本 2 / 保留位 / 截断 / 多 SPS 冲突），相邻好轨照常；MBAFF 的 SPS 不猜隔行" {
  let good = avcb_hex(avcb_base420)
  let bad_version = Bytes::makei(1, fn(_) { b'\x02' }) + good[1:].to_owned()
  let bad_reserved = good[:4].to_owned() + b"\x3F" + good[5:].to_owned()
  let cut = good[:good.length() - 10].to_owned()
  // 两条 SPS 不同尺寸：手工拼 0xE2 + 两条（SPS 在各自 avcC 的 [8..] 起）
  let sps_a = good[8:34].to_owned()
  let sps_b = avcb_hex(
    "0164000affe100196764000aacd94427965c0440000003004000000503c48965801000668ebe3cb22c0fdf8f800",
  )[8:33].to_owned()
  let two = b"\x01\x42\xC0\x0A\xFF\xE2" +
    b"\x00\x1A" +
    sps_a +
    b"\x00\x19" +
    sps_b +
    b"\x01\x00\x05\x68\xCB\x83\xCB\x20"
  let tracks = avcb_track(1L, bad_version) +
    avcb_track(2L, good) +
    avcb_track(3L, bad_reserved) +
    avcb_track(4L, cut) +
    avcb_track(5L, two)
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  assert_eq(report.tracks.length(), 5)
  for i in [0, 2, 3, 4] {
    let v = mkbt_video_of(report, i)
    assert_eq((v.width, v.height), (0, 0))
    assert_true(v.bit_depth is None)
    assert_true(v.chroma_subsampling is None)
    assert_true(v.color is None)
    assert_true(v.interlaced is None)
  }
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.width, v2.height, v2.bit_depth), (64, 64, Some(8)))
}

///|
async test "probe → JSON：>4 GiB 虚拟 MKV，Tracks 带 AVC CodecPrivate 放在空洞之后按 SeekHead 定位读，配置头解析、读量有界、Cluster 不读" {
  let gib4 = 4294967296L
  let info = mkbt_el(mkbt_info_id, mkbt_el(b"\x44\x89", mkbt_f64(6000.0)))
  let tracks = mkbt_el(mkbt_tracks_id, avcb_track(1L, avcb_hex(avcb_crop)))
  let info_rel = gib4 + 1000L
  let tracks_rel = info_rel + info.length().to_int64()
  let seg_len = tracks_rel + tracks.length().to_int64() + 2000L
  let ebml = mkbt_ebml(b"matroska")
  let seg_start = ebml.length().to_int64() + 4L + 8L
  let sh_len = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, 0L, 8) + mkbt_seek(mkbt_tracks_id, 0L, 8),
  ).length()
  let seekhead = mkbt_el(
    b"\x11\x4D\x9B\x74",
    mkbt_seek(mkbt_info_id, info_rel, 8) +
    mkbt_seek(mkbt_tracks_id, tracks_rel, 8),
  )
  assert_eq(seekhead.length(), sh_len)
  let cluster_hdr = b"\x1F\x43\xB6\x75" +
    mkbt_be(info_rel - sh_len.to_int64() - 12L, 7)
  let seg_hdr = b"\x18\x53\x80\x67" + b"\x01" + mkbt_be(seg_len, 7)
  let total = seg_start + seg_len
  let vr = vr_sparse(length=total, chunks=[
    (0L, ebml),
    (ebml.length().to_int64(), seg_hdr),
    (seg_start, seekhead),
    (seg_start + sh_len.to_int64(), cluster_hdr),
    (seg_start + info_rel, info),
    (seg_start + tracks_rel, tracks),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  let v = mkbt_video_of(report, 0)
  assert_eq((v.width, v.height, v.bit_depth), (56, 56, Some(8)))
  // 读量：只有头段 + Info / Tracks 体，Cluster 载荷与空洞一个字节不读
  assert_true(vr.bytes < tracks.length().to_int64() + 2048L)
  assert_true(vr.reads < 64)
  assert_eq(vr.ats.length(), vr.reads.to_int())
}

///|
async test "probe → JSON：短读按既有口径不补读——每次最多 3 / 20 字节时不崩、不报轨（TrackEntry 不完整）；不限短读同一文件读全并从 avcC 补齐" {
  let data = mkbt_min_file(avcb_track(1L, avcb_hex(avcb_high422)))
  for cap in [3, 20] {
    let vr = vr_short(data, cap)
    let report = @moodiainfo.probe(vr)
    assert_eq(report.tracks.length(), 0)
    assert_true(vr.reads < 64)
  }
  let full = @moodiainfo.probe(vr_short(data, 0))
  let v = mkbt_video_of(full, 0)
  assert_eq((v.width, v.height), (64, 64))
  assert_eq(avcb_chroma(v), "422")
}

///|
async test "probe → JSON（avc2 回归）：带缩放列表的高档 SPS 手写字节（67 64 c0 0a ad ff ff 82 11 5a 10 99 00，第 0 列表 16 个 0 差值、第 6 列表 −8 停读）→ 64x64 / 420 / 8 位 / 逐行；截断在列表中间 → 全空" {
  // avcC：01 42 c0 0a ff e1 00 0d + SPS(13) + 01 00 05 + PPS
  let good = avcb_hex(
    "0142c00affe1000d6764c00aadffff82115a10990001000568ebecb22c",
  )
  // SPS 截在 6 字节（缩放列表中间），长度字段同步改 6
  let bad = avcb_hex("0142c00affe100066764c00aadff01000568ebecb22c")
  let tracks = avcb_track(1L, good) + avcb_track(2L, bad)
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(mkbt_min_file(tracks)),
  )
  let v1 = mkbt_video_of(report, 0)
  assert_eq((v1.width, v1.height, v1.bit_depth), (64, 64, Some(8)))
  assert_eq(avcb_chroma(v1), "420")
  assert_eq(v1.interlaced, Some(false))
  assert_true(v1.color is None)
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.width, v2.height), (0, 0))
  assert_true(v2.bit_depth is None)
  assert_true(v2.interlaced is None)
  let json = report.to_json_string()
  assert_true(json.contains("\"bit_depth\": 8"))
  assert_true(json.contains("\"bit_depth\": null"))
}
