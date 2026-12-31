///|
// lxf_probe_wbtest.mbt — LXF 解析的白盒测试：合成包头 / 头数据 / 包序列（纯内存），覆盖正常、校验和、帧率判定、
// 以及坏魔数 / 坏版本 / 坏长度 / 首包类型错 / 日期非法 / 走查遇坏包 / 截断。同步纯函数四目标全跑；端到端 probe 用 async。

///|
/// 小端 u32 写入
fn lxt_le32(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 24) & 0xFF).to_byte(),
  ])
}

///|
fn lxt_le16(v : Int64) -> Bytes {
  Bytes::from_array([(v & 0xFF).to_byte(), ((v >> 8) & 0xFF).to_byte()])
}

///|
/// 组一个包头：前 `header_size - 4` 字节给定（已含 LEITCH、version、header_size、packet_type 与类型字段），
/// 末 4 字节按校验和为零补齐；中间不足处补零。`fix_checksum=false` 时刻意留错。
fn lxt_header(
  version : Int64,
  header_size : Int32,
  body : Bytes,
  fix_checksum~ : Bool = true,
) -> Bytes {
  let arr : Array[Byte] = Array::make(header_size, b'\x00')
  let ident = b"LEITCH\x00\x00"
  for i in 0..<8 {
    arr[i] = ident[i]
  }
  let v = lxt_le32(version)
  let h = lxt_le32(header_size.to_int64())
  for i in 0..<4 {
    arr[8 + i] = v[i]
    arr[12 + i] = h[i]
  }
  for i in 0..<body.length() {
    if 16 + i < header_size - 4 {
      arr[16 + i] = body[i]
    }
  }
  let buf = Bytes::from_array(arr)
  if fix_checksum {
    // 末 u32 = 负的其余 u32 之和
    let mut sum = 0L
    let mut p = 0
    while p + 4 <= header_size - 4 {
      sum = (sum + (cf_le32(buf, at=p) & 0xFFFFFFFFL)) & 0xFFFFFFFFL
      p += 4
    }
    let fix = (0x100000000L - sum) & 0xFFFFFFFFL
    let f = lxt_le32(fix)
    for i in 0..<4 {
      arr[header_size - 4 + i] = f[i]
    }
    Bytes::from_array(arr)
  } else {
    buf
  }
}

///|
/// 首包（other 类型）类型字段：tmp u32 = 0、载荷 u32 = 120、（tmp==1 时 extended u32）
fn lxt_first_body(extended~ : Int64 = 0L, payload~ : Int64 = 120L) -> Bytes {
  // +16 packet_type（other：取 2）、+20..31 保留、+32 tmp、+36 载荷、+40 extended（tmp==1 时有效）
  lxt_le32(2L) +
  Bytes::make(12, b'\x00') +
  lxt_le32(if extended > 0L { 1L } else { 0L }) +
  lxt_le32(payload) +
  lxt_le32(extended)
}

///|
/// 120 字节头数据
fn lxt_header_data(
  frames~ : Int64 = 250L,
  mbps~ : Int64 = 8L,
  tag~ : Int64 = 2L,
  vbi~ : Bool = false,
  record~ : Int64 = 124L | (5L << 7) | (21L << 11),
  expiration~ : Int64 = 124L | (6L << 7) | (1L << 11),
  channels_shift~ : Int64 = 1L,
) -> Bytes {
  let arr : Array[Byte] = Array::make(120, b'\x00')
  let put = fn(at : Int32, b : Bytes) -> Unit {
    for i in 0..<b.length() {
      arr[at + i] = b[i]
    }
  }
  put(32, lxt_le32(frames))
  let vp = (mbps << 14) | (if vbi { 1L << 22 } else { 0L }) | tag
  put(40, lxt_le32(vp))
  put(56, lxt_le16(record))
  put(58, lxt_le16(expiration))
  put(116, lxt_le32(channels_shift << 4))
  Bytes::from_array(arr)
}

///|
/// 音频包（packet_type 1）：v0 时类型字段从 +32 起、先 8 字节保留；audio_format / 声道掩码 / track_size
fn lxt_audio_body(
  audio_format~ : Int64,
  mask~ : Int64,
  track_size~ : Int64,
  reserved~ : Int32 = 12,
) -> Bytes {
  // body 从 +16 起：packet_type、保留（v0 12 / v1 20）、再 8 保留，然后 audio_format / 声道掩码 / track_size
  lxt_le32(1L) +
  Bytes::make(reserved, b'\x00') +
  Bytes::make(8, b'\x00') +
  lxt_le32(audio_format) +
  lxt_le32(mask) +
  lxt_le32(track_size)
}

///|
/// 视频包（packet_type 0）：format / size / (base+8 零) vbi / meta
fn lxt_video_body(
  format~ : Int64,
  size~ : Int64,
  vbi~ : Int64,
  meta~ : Int64,
) -> Bytes {
  lxt_le32(0L) +
  Bytes::make(12, b'\x00') +
  lxt_le32(format) +
  lxt_le32(size) +
  Bytes::make(4, b'\x00') +
  lxt_le32(vbi) +
  Bytes::make(4, b'\x00') +
  lxt_le32(meta)
}

///|
/// 完整 PAL 样本：首包 + 头数据 + 音频包（1920 样本 → 25 fps）+ 视频包
fn lxt_pal_file(audio_track~ : Int64 = 3840L) -> Bytes {
  let first = lxt_header(0L, 60, lxt_first_body())
  let audio = lxt_header(
    0L,
    60,
    lxt_audio_body(
      audio_format=(16L << 6) | 16L,
      mask=15L,
      track_size=audio_track,
    ),
  )
  let payload = lxf_popcount32(15L) * audio_track
  let video = lxt_header(
    0L,
    60,
    lxt_video_body(format=2L, size=1000L, vbi=0L, meta=0L),
  )
  first +
  lxt_header_data() +
  audio +
  Bytes::make(payload.to_int(), b'\x7F') +
  video +
  Bytes::make(1000, b'\x5A')
}

///|
test "lxf: sniff 对坏魔数 / 坏版本 / 坏头长 / 短头不认" {
  assert_eq(sniff(lxt_pal_file()[:]), Container::Lxf)
  assert_eq(
    sniff(b"LEITCJ\x00\x00" + lxt_pal_file()[8:].to_owned()),
    Container::Unknown,
  )
  assert_eq(sniff(lxt_header(2L, 60, lxt_first_body())[:]), Container::Unknown)
  // header_size 56（< 60）、64 但不对齐 4 的 62、300（> 256）都不认
  assert_eq(sniff(lxt_header(0L, 56, lxt_first_body())[:]), Container::Unknown)
  assert_eq(sniff(lxt_header(0L, 62, lxt_first_body())[:]), Container::Unknown)
  assert_eq(sniff(lxt_header(0L, 300, lxt_first_body())[:]), Container::Unknown)
  // v1 头长 60 < 72 不认；72 认
  assert_eq(sniff(lxt_header(1L, 60, lxt_first_body())[:]), Container::Unknown)
  assert_eq(sniff(lxt_header(1L, 72, lxt_first_body())[:]), Container::Lxf)
  // 只有 16 字节：头没整个在读窗里，不认
  assert_eq(sniff(lxt_pal_file()[0:16]), Container::Unknown)
}

///|
test "lxf_parse_header: 字段、校验和与三种包类型的载荷" {
  let h = lxt_header(0L, 60, lxt_first_body())
  let p = lxf_parse_header(h, h.length()).unwrap()
  assert_eq(p.version, 0L)
  assert_eq(p.header_size, 60L)
  assert_eq(p.packet_type, 2L)
  assert_eq(p.payload, Some(120L))
  assert_eq(p.extended_size, 0L)
  assert_true(p.checksum_ok)
  assert_true(lxf_checksum_ok(h, 60))
  // 校验和错：包头仍解析（解码器只警告），标记 error
  let bad = lxt_header(0L, 60, lxt_first_body(), fix_checksum=false)
  assert_false(lxf_checksum_ok(bad, 60))
  assert_false(lxf_parse_header(bad, 60).unwrap().checksum_ok)
  // tmp == 1 → extended_size
  let ext = lxt_header(0L, 64, lxt_first_body(extended=8L))
  let pe = lxf_parse_header(ext, 64).unwrap()
  assert_eq(pe.extended_size, 8L)
  assert_eq(pe.payload, Some(120L))
  // 音频包：载荷 = popcount(掩码) × track_size
  let a = lxt_header(
    0L,
    60,
    lxt_audio_body(
      audio_format=(16L << 6) | 16L,
      mask=0b0101L,
      track_size=3840L,
    ),
  )
  let pa = lxf_parse_header(a, 60).unwrap()
  assert_eq(pa.packet_type, 1L)
  assert_eq(pa.payload, Some(2L * 3840L))
  // v1 音频包：类型字段从 +40 起，再 8 字节保留
  let a1b = lxt_header(
    1L,
    72,
    lxt_audio_body(
      audio_format=(16L << 6) | 16L,
      mask=3L,
      track_size=100L,
      reserved=20,
    ),
  )
  let pa1 = lxf_parse_header(a1b, 72).unwrap()
  assert_eq(pa1.packet_type, 1L)
  assert_eq(pa1.payload, Some(200L))
  // 视频包：载荷 = size + vbi + meta
  let v = lxt_header(
    0L,
    60,
    lxt_video_body(format=2L, size=1000L, vbi=4L, meta=16L),
  )
  let pv = lxf_parse_header(v, 60).unwrap()
  assert_eq(pv.packet_type, 0L)
  assert_eq(pv.payload, Some(1020L))
  // 坏魔数 / 版本 > 1 / 头长不合法 → None
  assert_true(lxf_parse_header(Bytes::make(60, b'\x00'), 60) is None)
  assert_true(
    lxf_parse_header(lxt_header(3L, 60, lxt_first_body()), 60) is None,
  )
  assert_true(lxf_parse_header(lxt_pal_file(), 10) is None)
}

///|
test "lxf 辅助表：视频格式 tag / PCM 位深与编码 / 打包日期" {
  assert_eq(lxf_video_codec(0L), Some("mjpeg"))
  assert_eq(lxf_video_codec(1L), Some("mpeg1video"))
  assert_eq(lxf_video_codec(2L), Some("mpeg2video"))
  assert_eq(lxf_video_codec(9L), Some("mpeg2video"))
  assert_eq(lxf_video_codec(4L), Some("dvvideo"))
  assert_eq(lxf_video_codec(7L), Some("rawvideo"))
  assert_eq(lxf_video_codec(15L), None)
  assert_eq(lxf_audio_bits((16L << 6) | 16L), Some(16))
  assert_eq(lxf_audio_bits((20L << 6) | 20L), Some(20))
  assert_eq(lxf_audio_bits((24L << 6) | 24L), Some(24))
  assert_eq(lxf_audio_bits((32L << 6) | 32L), Some(32))
  // 非紧密打包（容器位深 ≠ 有效位深）→ None；其它位深 → None
  assert_eq(lxf_audio_bits((20L << 6) | 24L), None)
  assert_eq(lxf_audio_bits((8L << 6) | 8L), None)
  assert_eq(lxf_pcm_codec(16), Some("pcm_s16le"))
  assert_eq(lxf_pcm_codec(20), Some("pcm_lxf"))
  assert_eq(lxf_pcm_codec(24), Some("pcm_s24le"))
  assert_eq(lxf_pcm_codec(32), Some("pcm_s32le"))
  assert_eq(lxf_pcm_codec(8), None)
  assert_eq(lxf_packed_date(124L | (5L << 7) | (21L << 11)), Some("2024-05-21"))
  assert_eq(lxf_packed_date(0L | (1L << 7) | (1L << 11)), Some("1900-01-01"))
  assert_eq(
    lxf_packed_date(127L | (12L << 7) | (31L << 11)),
    Some("2027-12-31"),
  )
  assert_eq(lxf_packed_date(124L | (0L << 7) | (1L << 11)), None)
  assert_eq(lxf_packed_date(124L | (13L << 7) | (1L << 11)), None)
  assert_eq(lxf_packed_date(124L | (5L << 7) | (32L << 11)), None)
  assert_eq(lxf_packed_date(124L | (5L << 7) | (0L << 11)), None)
  assert_eq(lxf_add3(1L, 2L, 3L), Some(6L))
  assert_eq(lxf_add3(-1L, 2L, 3L), None)
  assert_eq(lxf_add3(9223372036854775807L, 1L, 0L), None)
  assert_eq(lxf_add3(9223372036854775807L, 0L, 1L), None)
  assert_eq(lxf_popcount32(15L), 4L)
  assert_eq(lxf_popcount32(0b0101L), 2L)
}

///|
async test "lxf: PAL 样本完整报告——轨、帧率、时长、码率、标签" {
  let data = lxt_pal_file()
  let report = probe(MemoryReader::from_bytes(data))
  assert_eq(report.container, Container::Lxf)
  assert_eq(report.file_size, data.length().to_int64())
  let tag = fn(key : String) -> String? {
    for t in report.tags {
      if t.key == key {
        return Some(t.value)
      }
    }
    None
  }
  assert_eq(tag("lxf.version"), Some("0"))
  assert_eq(tag("lxf.header_size"), Some("60"))
  assert_eq(tag("lxf.header_checksum"), Some("ok"))
  assert_eq(tag("lxf.video_format_tag"), Some("2"))
  assert_eq(tag("lxf.record_date"), Some("2024-05-21"))
  assert_eq(tag("lxf.expiration_date"), Some("2024-06-01"))
  assert_eq(tag("lxf.audio_track_size"), Some("3840"))
  assert_eq(tag("lxf.vbi"), None)
  assert_eq(tag("lxf.extended_size"), None)
  assert_eq(report.tracks.length(), 2)
  guard report.tracks[0] is Video(v) else { fail("首轨应为视频") }
  assert_eq(v.codec, Some("mpeg2video"))
  assert_eq(v.codec_id, Some("2"))
  assert_eq(v.bitrate, Some(8000000L))
  assert_eq(v.width, 0)
  assert_eq(v.height, 0)
  guard v.frame_rate is Some(fr) else { fail("帧率应已知") }
  assert_eq(fr.num, 25L)
  assert_eq(fr.den, 1L)
  guard v.duration is Some(vd) else { fail("视频时长应已知") }
  let vs = vd.seconds().unwrap()
  assert_eq(vs.num, vs.den * 10L)
  guard report.tracks[1] is Audio(a) else { fail("次轨应为音频") }
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.codec_id, Some("16"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(4))
  assert_eq(a.bit_depth, Some(16))
  guard report.duration is Some(d) else { fail("容器时长应已知") }
  // 10 秒：num / den == 10（不假设是否约分）
  let sec = d.seconds().unwrap()
  assert_eq(sec.num, 10L * sec.den)
  assert_eq(report.bitrate, Some(data.length().to_int64() * 8L / 10L))
}

///|
async test "lxf: NTSC 判定（8008 样本 → 30000/1001）、非整秒时长与 VBI 标签" {
  // track_size 使 samples = track × 8 / 16 = 8008 → track = 16016
  let data = lxt_pal_file(audio_track=16016L)
  let report = probe(MemoryReader::from_bytes(data))
  guard report.tracks[0] is Video(v) else { fail("首轨应为视频") }
  guard v.frame_rate is Some(fr) else { fail("帧率应已知") }
  assert_eq(fr.num, 30000L)
  assert_eq(fr.den, 1001L)
  // 时长 = 250 帧 ÷ (30000/1001) = 250 × 1001 / 30000 秒
  guard report.duration is Some(d) else { fail("时长应已知") }
  assert_eq(d.units, 250L * 1001L)
  assert_eq(d.timescale, 30000L)
  guard report.bitrate is Some(br) else { fail("码率应已知") }
  assert_true(br > 0L)
}

///|
async test "lxf: 未知样本数不给帧率、无音频包不给音频轨、校验和错只打标、首包类型错只报包头" {
  // samples = 3000：既非 8008 也非 1920 → 帧率与时长留空，音频轨仍在
  let odd = probe(MemoryReader::from_bytes(lxt_pal_file(audio_track=6000L)))
  guard odd.tracks[0] is Video(v1) else { fail("首轨应为视频") }
  assert_eq(v1.frame_rate, None)
  assert_eq(v1.duration, None)
  assert_eq(odd.duration, None)
  assert_eq(odd.bitrate, None)
  assert_eq(odd.tracks.length(), 2)
  // 没有音频包：首包 + 头数据 + 一个视频包
  let noaudio = lxt_header(0L, 60, lxt_first_body()) +
    lxt_header_data() +
    lxt_header(0L, 60, lxt_video_body(format=2L, size=100L, vbi=0L, meta=0L)) +
    Bytes::make(100, b'\x00')
  let r2 = probe(MemoryReader::from_bytes(noaudio))
  assert_eq(r2.tracks.length(), 1)
  guard r2.tracks[0] is Video(v2) else { fail("应为视频") }
  assert_eq(v2.frame_rate, None)
  // 走查遇坏包（第二包魔数错）→ 停，无音频轨
  let broken = lxt_header(0L, 60, lxt_first_body()) +
    lxt_header_data() +
    Bytes::make(60, b'\x00')
  let r3 = probe(MemoryReader::from_bytes(broken))
  assert_eq(r3.tracks.length(), 1)
  // 校验和错：解码器只警告，报告照常但标 error
  let badcs = lxt_header(0L, 60, lxt_first_body(), fix_checksum=false) +
    lxt_header_data() +
    lxt_header(
      0L,
      60,
      lxt_audio_body(audio_format=(16L << 6) | 16L, mask=15L, track_size=3840L),
    ) +
    Bytes::make(15360, b'\x00')
  let r4 = probe(MemoryReader::from_bytes(badcs))
  let mut saw = false
  for t in r4.tags {
    if t.key == "lxf.header_checksum" {
      saw = true
      assert_eq(t.value, "error")
    }
  }
  assert_true(saw)
  assert_eq(r4.tracks.length(), 2)
  // 首包类型是视频（不是 other）：头数据不可信，只报包头事实
  let wrongtype = lxt_header(
      0L,
      60,
      lxt_video_body(format=2L, size=120L, vbi=0L, meta=0L),
    ) +
    lxt_header_data() +
    Bytes::make(120, b'\x00')
  let r5 = probe(MemoryReader::from_bytes(wrongtype))
  assert_eq(r5.tracks.length(), 0)
  let mut saw2 = false
  for t in r5.tags {
    if t.key == "lxf.header_packet_type" {
      saw2 = true
      assert_eq(t.value, "video")
    }
  }
  assert_true(saw2)
  // 首包载荷不是 120：同样只报包头
  let wronglen = lxt_header(0L, 60, lxt_first_body(payload=100L)) +
    lxt_header_data()
  let r6 = probe(MemoryReader::from_bytes(wronglen))
  assert_eq(r6.tracks.length(), 0)
}

///|
async test "lxf: 截断 / 非法日期 / 声道档位 / VBI" {
  // 头数据不足 120 字节：只报包头标签
  let cut = lxt_header(0L, 60, lxt_first_body()) + Bytes::make(100, b'\x00')
  let r = probe(MemoryReader::from_bytes(cut))
  assert_eq(r.tracks.length(), 0)
  // 日期非法：没有 record_date 标签；VBI 置位：有 lxf.vbi；声道档位 3 → 16 声道
  let data = lxt_header(0L, 60, lxt_first_body()) +
    lxt_header_data(
      record=124L | (0L << 7) | (1L << 11),
      vbi=true,
      channels_shift=3L,
    ) +
    lxt_header(
      0L,
      60,
      lxt_audio_body(audio_format=(24L << 6) | 24L, mask=255L, track_size=240L),
    ) +
    Bytes::make((8L * 240L).to_int(), b'\x00')
  let r2 = probe(MemoryReader::from_bytes(data))
  let tag = fn(key : String) -> String? {
    for t in r2.tags {
      if t.key == key {
        return Some(t.value)
      }
    }
    None
  }
  assert_eq(tag("lxf.record_date"), None)
  assert_eq(tag("lxf.expiration_date"), Some("2024-06-01"))
  assert_eq(tag("lxf.vbi"), Some("present"))
  guard r2.tracks[1] is Audio(a) else { fail("次轨应为音频") }
  assert_eq(a.channels, Some(16))
  assert_eq(a.bit_depth, Some(24))
  assert_eq(a.codec, Some("pcm_s24le"))
}
