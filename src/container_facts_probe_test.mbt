///|
// container_facts_probe_test.mbt — 14 类容器元数据解析的黑盒测试（期望值先手算写定再跑；四目标含 wasm-gc 全跑）。
// 每族：合成正例 + 截断 / 越界 / 坏 CRC 反例。只走公开 `probe` + `memory_reader`。

// ---------- 字节助手 ----------

///|
fn cp_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
fn cp_le32(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 24) & 0xFF).to_byte(),
  ])
}

///|
fn cp_le16(v : Int32) -> Bytes {
  Bytes::from_array([(v & 0xFF).to_byte(), ((v >> 8) & 0xFF).to_byte()])
}

///|
fn cp_be16(v : Int32) -> Bytes {
  Bytes::from_array([((v >> 8) & 0xFF).to_byte(), (v & 0xFF).to_byte()])
}

///|
async fn cp_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
fn cp_audio(r : @moodiainfo.Report, i : Int32) -> @moodiainfo.AudioTrack raise {
  if i >= r.tracks.length() {
    fail("只有 \{r.tracks.length()} 条轨，取不到第 \{i} 条音频轨")
  }
  match r.tracks[i.to_int()] {
    @moodiainfo.Audio(a) => a
    _ => fail("第 \{i} 条不是音频轨")
  }
}

///|
fn cp_video(r : @moodiainfo.Report, i : Int32) -> @moodiainfo.VideoTrack raise {
  if i >= r.tracks.length() {
    fail("只有 \{r.tracks.length()} 条轨，取不到第 \{i} 条视频轨")
  }
  match r.tracks[i.to_int()] {
    @moodiainfo.Video(v) => v
    _ => fail("第 \{i} 条不是视频轨")
  }
}

///|
fn cp_dur(
  d : @moodiainfo.Duration?,
  units~ : Int64,
  timescale~ : Int64,
) -> Unit raise {
  assert_eq(
    d,
    @moodiainfo.Duration::make(units~, timescale~),
    msg="时长应 \{units}/\{timescale}",
  )
}

///|
fn cp_rate(
  fr : @moodiainfo.Rational?,
  num~ : Int64,
  den~ : Int64,
) -> Unit raise {
  assert_eq(
    fr,
    @moodiainfo.Rational::make(num~, den~),
    msg="帧率应 \{num}/\{den}",
  )
}

// ---------- AU ----------

///|
async test "cp1）AU：pcm_s16be 44100/2 声道、数据闭合 → samples 4、时长 4/44100、码率 1411200；comment 标签；G.722 无位深；未知长度无采样数" {
  let info = @utf8.encode("hello") + b"\x00"
  let ok = b".snd" +
    cp_be32(24L + info.length().to_int64()) +
    cp_be32(16L) +
    cp_be32(3L) +
    cp_be32(44100L) +
    cp_be32(2L) +
    info +
    Bytes::make(16, b'\x01')
  let r = cp_probe(ok)
  assert_eq(r.container, @moodiainfo.Au)
  assert_eq(r.tracks.length(), 1)
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("pcm_s16be"))
  assert_eq(a.codec_id, Some("3"))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.channels, Some(2))
  assert_eq(a.bit_depth, Some(16))
  // 每帧 16×2/8 = 4 字节 → 16/4 = 4 采样；时长 4/44100；码率 44100×4×8 = 1411200
  assert_eq(a.samples, Some(4L))
  cp_dur(a.duration, units=4L, timescale=44100L)
  assert_eq(a.bitrate, Some(1411200L))
  cp_dur(r.duration, units=4L, timescale=44100L)
  assert_eq(r.bitrate, Some(1411200L))
  assert_eq(r.tags.length(), 1)
  assert_eq((r.tags[0].key, r.tags[0].value), ("comment", "hello"))
  // G.722（24）：只出编码，位深 / 采样数 None
  let g722 = b".snd" +
    cp_be32(24L) +
    cp_be32(16L) +
    cp_be32(24L) +
    cp_be32(16000L) +
    cp_be32(1L) +
    Bytes::make(16, b'\x00')
  let b = cp_audio(cp_probe(g722), 0)
  assert_eq(b.codec, Some("g722"))
  assert_eq(b.bit_depth, None)
  assert_eq(b.samples, None)
  assert_eq(b.duration, None)
  // 数据长度未知（0xFFFFFFFF）：不给采样数
  let unk = b".snd" +
    cp_be32(24L) +
    cp_be32(0xFFFFFFFFL) +
    cp_be32(3L) +
    cp_be32(48000L) +
    cp_be32(2L) +
    Bytes::make(16, b'\x00')
  let c = cp_audio(cp_probe(unk), 0)
  assert_eq(c.samples, None)
  assert_eq(c.duration, None)
  // 声明超出文件（header 24 + data 1000 > 40）：不给采样数
  let over = b".snd" +
    cp_be32(24L) +
    cp_be32(1000L) +
    cp_be32(3L) +
    cp_be32(48000L) +
    cp_be32(2L) +
    Bytes::make(16, b'\x00')
  assert_eq(cp_audio(cp_probe(over), 0).samples, None)
  // 截断头（20 字节）：零轨
  assert_eq(cp_probe(ok[0:20].to_owned()).tracks.length(), 0)
}

// ---------- IVF ----------

///|
fn cp_ivf(
  fourcc : Bytes,
  w : Int32,
  h : Int32,
  rate : Int64,
  scale : Int64,
  frames : Int64,
  body : Int32,
) -> Bytes {
  b"DKIF" +
  cp_le16(0) +
  cp_le16(32) +
  fourcc +
  cp_le16(w) +
  cp_le16(h) +
  cp_le32(rate) +
  cp_le32(scale) +
  cp_le32(frames) +
  Bytes::make(body, b'\x00')
}

///|
async test "cp2）IVF：VP90 640×360、30000/1001、2 帧 → 时长 2002/30000；帧数声明 0 无时长；32 字节空壳 sniff 不认；版本非 0 / 宽 0 / 未知四字符码 → 零轨" {
  let r = cp_probe(cp_ivf(b"VP90", 640, 360, 30000L, 1001L, 2L, 24))
  assert_eq(r.container, @moodiainfo.Ivf)
  assert_eq(r.tracks.length(), 1)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("vp9"))
  assert_eq(v.codec_id, Some("VP90"))
  assert_eq((v.width, v.height), (640, 360))
  cp_rate(v.frame_rate, num=30000L, den=1001L)
  // 2 × 1001 = 2002 / 30000
  cp_dur(v.duration, units=2002L, timescale=30000L)
  cp_dur(r.duration, units=2002L, timescale=30000L)
  // 帧数声明 0（未写）：有时长留空、帧率仍给；只有 32 字节空壳头 sniff 即不认（Unknown 零轨）
  let empty = cp_video(
    cp_probe(cp_ivf(b"AV01", 1920, 1080, 24L, 1L, 0L, 12)),
    0,
  )
  assert_eq(empty.codec, Some("av1"))
  assert_eq(empty.duration, None)
  cp_rate(empty.frame_rate, num=24L, den=1L)
  assert_eq(
    cp_probe(cp_ivf(b"VP80", 320, 240, 30L, 1L, 1L, 0)).tracks.length(),
    0,
  )
  assert_eq(
    cp_probe(cp_ivf(b"XXXX", 320, 240, 30L, 1L, 1L, 12)).tracks.length(),
    0,
  )
  // 版本 1
  let bad = Bytes::makei(cp_ivf(b"VP80", 320, 240, 30L, 1L, 1L, 12).length(), fn(
    i,
  ) {
    if i == 4 {
      b'\x01'
    } else {
      cp_ivf(b"VP80", 320, 240, 30L, 1L, 1L, 12)[i]
    }
  })
  assert_eq(cp_probe(bad).tracks.length(), 0)
  // 宽 0
  assert_eq(
    cp_probe(cp_ivf(b"VP80", 0, 240, 30L, 1L, 1L, 12)).tracks.length(),
    0,
  )
  // 截断（31 字节）
  let cut = cp_ivf(b"VP80", 320, 240, 30L, 1L, 1L, 12)
  assert_eq(cp_probe(cut[0:31].to_owned()).tracks.length(), 0)
}

// ---------- DPX ----------

///|
fn cp_dpx(
  big : Bool,
  w : Int32,
  h : Int32,
  depth : Int32,
  elements : Int32,
) -> Bytes {
  let b = CrBuf::new(2048)
  b.copy_at(0, if big { b"SDPX" } else { b"XPDS" })
  let put16 = fn(at : Int32, v : Int32) -> Unit {
    b.copy_at(at, if big { cp_be16(v) } else { cp_le16(v) })
  }
  let put32 = fn(at : Int32, v : Int32) -> Unit {
    b.copy_at(
      at,
      if big {
        cp_be32(v.to_int64())
      } else {
        cp_le32(v.to_int64())
      },
    )
  }
  put32(4, 2048)
  put16(770, elements)
  put32(772, w)
  put32(776, h)
  put16(782, depth)
  b.copy_at(36, @utf8.encode("frame0001.dpx"))
  b.bytes()
}

///|
async test "cp3）DPX：大端 1920×1080 10 位 → dpx 轨 + file_name 标签；小端同；元素 0 / 宽 0 / 位深 7 → 零轨；截断 1000 字节 → 零轨" {
  let r = cp_probe(cp_dpx(true, 1920, 1080, 10, 1))
  assert_eq(r.container, @moodiainfo.Dpx)
  assert_eq(r.tracks.length(), 1)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("dpx"))
  assert_eq(v.codec_id, Some("SDPX"))
  assert_eq((v.width, v.height), (1920, 1080))
  assert_eq(v.bit_depth, Some(10))
  assert_eq(v.duration, None)
  assert_eq(r.duration, None)
  assert_eq(r.tags.length(), 1)
  assert_eq(r.tags[0].key, "file_name")
  assert_eq(r.tags[0].value, "frame0001.dpx")
  let le = cp_video(cp_probe(cp_dpx(false, 720, 576, 8, 2)), 0)
  assert_eq(le.codec_id, Some("XPDS"))
  assert_eq((le.width, le.height, le.bit_depth), (720, 576, Some(8)))
  assert_eq(cp_probe(cp_dpx(true, 1920, 1080, 10, 0)).tracks.length(), 0)
  assert_eq(cp_probe(cp_dpx(true, 0, 1080, 10, 1)).tracks.length(), 0)
  assert_eq(cp_probe(cp_dpx(true, 1920, 1080, 7, 1)).tracks.length(), 0)
  // 截断在图像信息节内（800 字节 < 806，位深字段读不到）→ 零轨；截到 1000 字节时头部事实完整 → 仍出轨（头是自描述的）
  let cut = cp_dpx(true, 1920, 1080, 10, 1)
  assert_eq(cp_probe(cut[0:800].to_owned()).tracks.length(), 0)
  assert_eq(cp_probe(cut[0:1000].to_owned()).tracks.length(), 1)
}

// ---------- WebP ----------

///|
fn cp_riff(form : Bytes, chunks : Bytes) -> Bytes {
  b"RIFF" + cp_le32(4L + chunks.length().to_int64()) + form + chunks
}

///|
fn cp_chunk(id : Bytes, body : Bytes) -> Bytes {
  id + cp_le32(body.length().to_int64()) + body
}

///|
async test "cp4）WebP：VP8L 单帧 400×200；VP8X 画布 100×50 + 2 帧 ANMF（40 ms + 60 ms）→ 时长 100/1000、帧率 20/1；VP8 有损 320×240；截断块无时长" {
  // VP8L：0x2F + 14 位 (w−1=399) | (h−1=199)<<14 → 0x0031_8F8F? 手算：399 = 0x18F；199<<14 = 0x318000 → 0x31818F
  let bits = 399L | (199L << 14)
  let vp8l = cp_riff(b"WEBP", cp_chunk(b"VP8L", b"\x2F" + cp_le32(bits)))
  let r1 = cp_probe(vp8l)
  assert_eq(r1.container, @moodiainfo.Riff("WEBP"))
  assert_eq(r1.tracks.length(), 1)
  let v1 = cp_video(r1, 0)
  assert_eq(v1.codec, Some("webp"))
  assert_eq(v1.codec_id, Some("VP8L"))
  assert_eq((v1.width, v1.height), (400, 200))
  assert_eq(v1.duration, None)
  // VP8X：flags 0x02 动画；画布 (99, 49) 24 位；ANMF 帧头 16 字节：时长−1 @12（39、59）
  let canvas = b"\x02\x00\x00\x00" +
    Bytes::from_array([(99 & 0xFF).to_byte(), 0, 0]) +
    Bytes::from_array([(49 & 0xFF).to_byte(), 0, 0])
  // ANMF 帧头 16 字节：x(3) y(3) w−1(3) h−1(3) 时长−1(3, 毫秒) 标志(1)
  let anmf = fn(dur_minus1 : Int32) -> Bytes {
    Bytes::make(12, b'\x00') +
    Bytes::from_array([
      (dur_minus1 & 0xFF).to_byte(),
      ((dur_minus1 >> 8) & 0xFF).to_byte(),
      0,
    ]) +
    b"\x00"
  }
  let anim = cp_riff(
    b"WEBP",
    cp_chunk(b"VP8X", canvas) +
    cp_chunk(b"ANMF", anmf(39)) +
    cp_chunk(b"ANMF", anmf(59)),
  )
  let v2 = cp_video(cp_probe(anim), 0)
  assert_eq(v2.codec_id, Some("VP8X"))
  assert_eq((v2.width, v2.height), (100, 50))
  cp_dur(v2.duration, units=100L, timescale=1000L)
  // 2 帧 × 1000 ms / 100 ms = 20/1
  cp_rate(v2.frame_rate, num=2000L, den=100L)
  // 截断：第二个 ANMF 块声明 16 字节但只给 8 字节 → 无时长，画布仍对
  let cut = cp_riff(
    b"WEBP",
    cp_chunk(b"VP8X", canvas) +
    cp_chunk(b"ANMF", anmf(39)) +
    b"ANMF" +
    cp_le32(16L) +
    Bytes::make(8, b'\x00'),
  )
  let cut_full = cut + Bytes::make(8, b'\x00')
  let v3 = cp_video(cp_probe(cut_full), 0)
  assert_eq((v3.width, v3.height), (100, 50))
  assert_eq(v3.duration, None)
  assert_eq(v3.frame_rate, None)
  // VP8 有损：帧标签 3 字节 + 9D 01 2A + 宽 320（0x140）高 240（0x0F0）各 14 位
  let vp8 = cp_riff(
    b"WEBP",
    cp_chunk(
      b"VP8 ",
      b"\x10\x02\x00" +
      b"\x9D\x01\x2A" +
      cp_le16(320) +
      cp_le16(240) +
      Bytes::make(4, b'\x00'),
    ),
  )
  let v4 = cp_video(cp_probe(vp8), 0)
  assert_eq(v4.codec, Some("vp8"))
  assert_eq(v4.codec_id, Some("VP8 "))
  assert_eq((v4.width, v4.height), (320, 240))
  // 同步码错 → 零轨
  let bad = cp_riff(
    b"WEBP",
    cp_chunk(
      b"VP8 ",
      b"\x10\x02\x00" + b"\x9D\x01\x2B" + cp_le16(320) + cp_le16(240),
    ),
  )
  assert_eq(cp_probe(bad).tracks.length(), 0)
}

// ---------- MPEG-1/2 与 MPEG-4 Visual ----------

///|
async test "cp5）MPEG-1 序列头：720×576、25/1、码率全 1 不给；序列扩展 → mpeg2video、4:2:0、非隔行；MPEG-4 VOL：320×240、4:2:0、非隔行、无固定帧率" {
  let m1 = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEE\xF0" +
    b"\x00\x00\x01\x00\x00\x07\xFF\xF8" +
    Bytes::make(64, b'\x00')
  let r1 = cp_probe(m1)
  assert_eq(r1.container, @moodiainfo.Mpeg12Video)
  assert_eq(r1.tracks.length(), 1)
  let v1 = cp_video(r1, 0)
  assert_eq(v1.codec, Some("mpeg1video"))
  assert_eq((v1.width, v1.height), (720, 576))
  cp_rate(v1.frame_rate, num=25L, den=1L)
  // 18 位码率 FF FF E0 → 全 1 = 未指定
  assert_eq(v1.bitrate, None)
  assert_eq(r1.bitrate, None)
  // 序列扩展（identifier 1、profile 0x48、progressive 1、chroma 01）
  let m2 = b"\x00\x00\x01\xB3\x2D\x02\x40\x13\xFF\xFF\xEE\xF0" +
    b"\x00\x00\x01\xB5\x14\x8A\x00\x01\x00\x00\x80" +
    b"\x00\x00\x01\x00\x00\x07\xFF\xF8" +
    Bytes::make(64, b'\x00')
  let v2 = cp_video(cp_probe(m2), 0)
  assert_eq(v2.codec, Some("mpeg2video"))
  assert_eq(v2.chroma_subsampling, Some(@moodiainfo.Yuv420))
  assert_eq(v2.interlaced, Some(false))
  assert_eq((v2.width, v2.height), (720, 576))
  // MPEG-4 Visual：VOL（320×240、时基 30、fixed_vop 0）
  let m4 = b"\x00\x00\x01\xB0\x01" +
    b"\x00\x00\x01\x00" +
    b"\x00\x00\x01\x20\x00\x84\x40\x07\xA8\x50\x20\xF0\x80" +
    b"\x00\x00\x01\xB6\x10\xC0" +
    Bytes::make(16, b'\x00')
  let r4 = cp_probe(m4)
  assert_eq(r4.container, @moodiainfo.Mpeg4Visual)
  assert_eq(r4.tracks.length(), 1)
  let v4 = cp_video(r4, 0)
  assert_eq(v4.codec, Some("mpeg4"))
  assert_eq((v4.width, v4.height), (320, 240))
  assert_eq(v4.interlaced, Some(false))
  assert_eq(v4.chroma_subsampling, Some(@moodiainfo.Yuv420))
  assert_eq(v4.frame_rate, None)
}

// ---------- DTS ----------

///|
struct CpBits {
  out : Array[Byte]
  mut acc : Int32
  mut n : Int32
}

///|
fn CpBits::put(self : CpBits, v : Int32, k : Int32) -> Unit {
  for i = k - 1; i >= 0; i = i - 1 {
    self.acc = (self.acc << 1) | ((v >> i) & 1)
    self.n += 1
    if self.n == 8 {
      self.out.push(self.acc.to_byte())
      self.acc = 0
      self.n = 0
    }
  }
}

///|
/// 一帧 DTS（CPF 0）：nblks 15 → 16×32 = 512 采样；fsize = frame_len − 1；amode 2（2 声道）、sfreq 13（48 kHz）、pcmr 0（16 位）
fn cp_dts_frame(frame_len : Int32, nblks : Int32, amode : Int32) -> Bytes {
  let w = CpBits::{ out: [], acc: 0, n: 0, }
  w.put(0x7FFE8001, 32)
  w.put(1, 1)
  w.put(31, 5)
  w.put(0, 1)
  w.put(nblks, 7)
  w.put(frame_len - 1, 14)
  w.put(amode, 6)
  w.put(13, 4)
  w.put(18, 5)
  w.put(0, 1)
  w.put(0, 1)
  w.put(0, 1)
  w.put(0, 1)
  w.put(0, 1)
  w.put(0, 3)
  w.put(0, 1)
  w.put(0, 1)
  w.put(0, 2)
  w.put(0, 1)
  // FILTS 1、VERNUM 4、CHIST 2、PCMR 3、SUMF 1、SUMS 1、DIALNORM 4
  w.put(0, 1)
  w.put(0, 4)
  w.put(0, 2)
  w.put(0, 3)
  w.put(0, 1)
  w.put(0, 1)
  w.put(0, 4)
  let head = Bytes::from_array(w.out)
  head + Bytes::make(frame_len - head.length(), b'\x00')
}

///|
async test "cp6）DTS：两帧闭合（512 + 1024 采样 @ 48 kHz）→ 时长 1536/48000、码率整除才给；尾不闭合 / 参数变 → 无时长；单帧头坏 → 零轨" {
  let f1 = cp_dts_frame(200, 15, 2)
  let f2 = cp_dts_frame(300, 31, 2)
  let r = cp_probe(f1 + f2)
  assert_eq(r.container, @moodiainfo.Dts)
  assert_eq(r.tracks.length(), 1)
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("dts"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  assert_eq(a.bit_depth, Some(16))
  // (15+1)×32 + (31+1)×32 = 512 + 1024 = 1536 采样 → 1536/48000；码率 = 500×8×48000/1536 = 125000（整除）
  assert_eq(a.samples, Some(1536L))
  cp_dur(a.duration, units=1536L, timescale=48000L)
  assert_eq(a.bitrate, Some(125000L))
  cp_dur(r.duration, units=1536L, timescale=48000L)
  assert_eq(r.bitrate, Some(125000L))
  // 尾不闭合（多 1 字节）：时长 / 采样数 / 码率 None，参数保留
  let open = cp_audio(cp_probe(f1 + f2 + b"\x00"), 0)
  assert_eq(open.sample_rate, Some(48000))
  assert_eq(open.samples, None)
  assert_eq(open.duration, None)
  assert_eq(open.bitrate, None)
  // ID3v1 尾标：恰在 size−128 闭合 → 仍给时长
  let tail = cp_audio(cp_probe(f1 + f2 + Bytes::make(128, b'\x00')), 0)
  assert_eq(tail.samples, Some(1536L))
  // 参数变（第二帧 3 声道 amode 11）→ 停，不闭合
  let mixed = cp_audio(cp_probe(f1 + cp_dts_frame(300, 31, 11)), 0)
  assert_eq(mixed.duration, None)
  // 坏帧头：零轨
  assert_eq(
    cp_probe(b"\x00\x00\x00\x00" + Bytes::make(100, b'\x00')).tracks.length(),
    0,
  )
}

// ---------- TrueHD ----------

///|
async test "cp7）TrueHD major sync（识别夹具，按位序：rate_bits = head[8] 高 4 位 = 0 → 48000；主呈现 5 位声道图 = head[9] 低 4 位 1111 + head[10] 最高位 1 = 11111 → LR+C+LFE+LRs+LRvh = 8）；CRC 不过 → 零轨" {
  let r = cp_probe(cr2_thd_c())
  assert_eq(r.container, @moodiainfo.Truehd)
  assert_eq(r.tracks.length(), 1)
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("truehd"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(8))
  assert_eq(r.duration, None)
  // CRC 坏（改 major[8] 签名字节 B7 → B8）：sniff 即不认 → Unknown 零轨（签名字节在 head[12]，与 rate_bits 的 head[8] 无关）
  let bad = Bytes::makei(32, fn(i) {
    if i == 12 {
      b'\xB8'
    } else {
      cr2_thd_c()[i]
    }
  })
  assert_eq(cp_probe(bad).tracks.length(), 0)
}

// ---------- Ogg ----------

///|
/// 独立实现的 Ogg CRC-32（测试用；与实现分别书写，互为对照）
fn cp_ogg_crc(page : Bytes) -> Int32 {
  let mut crc = 0
  let table : Array[Int32] = []
  for i = 0; i < 256; i = i + 1 {
    let mut c = i << 24
    for _k = 0; _k < 8; _k = _k + 1 {
      c = if (c & 0x80000000) != 0 { (c << 1) ^ 0x04C11DB7 } else { c << 1 }
    }
    table.push(c & 0xFFFFFFFF)
  }
  for i = 0; i < page.length(); i = i + 1 {
    let b = if i >= 22 && i < 26 { 0 } else { page[i].to_int() & 0xFF }
    crc = ((crc << 8) & 0xFFFFFFFF) ^ table[((crc >> 24) ^ b) & 0xFF]
  }
  crc
}

///|
fn cp_ogg_page(
  ptype~ : Int32,
  granule~ : Int64,
  serial~ : Int32,
  seq~ : Int32,
  packets~ : Array[Bytes],
) -> Bytes {
  let lacing : Array[Byte] = []
  let mut body = b""
  for p in packets {
    let mut n = p.length()
    while n >= 255 {
      lacing.push(b'\xFF')
      n -= 255
    }
    lacing.push(n.to_byte())
    body = body + p
  }
  let header = b"OggS" +
    b"\x00" +
    Bytes::from_array([ptype.to_byte()]) +
    cp_le32(granule & 0xFFFFFFFFL) +
    cp_le32(granule >> 32) +
    cp_le32(serial.to_int64()) +
    cp_le32(seq.to_int64()) +
    b"\x00\x00\x00\x00" +
    Bytes::from_array([lacing.length().to_byte()]) +
    Bytes::from_array(lacing)
  let page = header + body
  let crc = cp_ogg_crc(page)
  page[0:22].to_owned() + cp_le32(crc.to_int64()) + page[26:].to_owned()
}

///|
/// Vorbis 识别头：\x01vorbis + version 0 + channels 2 + rate 48000 + bitrate_max 0 / nominal 128000 / min 0 + blocksize + framing
fn cp_vorbis_id() -> Bytes {
  b"\x01vorbis" +
  cp_le32(0L) +
  b"\x02" +
  cp_le32(48000L) +
  cp_le32(0L) +
  cp_le32(128000L) +
  cp_le32(0L) +
  b"\xB8\x01"
}

///|
async test "cp8）Ogg：Vorbis 流（48000/2、标称 128000）+ 尾页 granule 96000 → 时长 2 秒、samples 96000；CRC 坏的尾页不取；注释包入标签" {
  let serial = 0x1234
  let bos = cp_ogg_page(ptype=0x02, granule=0L, serial~, seq=0, packets=[
    cp_vorbis_id(),
  ])
  // Vorbis 注释包：\x03vorbis + Vorbis comment（vendor 长度 4「Xiph」、1 条：长度 10「TITLE=Song」）+ framing 1
  let comment = b"\x03vorbis" +
    cp_le32(4L) +
    b"Xiph" +
    cp_le32(1L) +
    cp_le32(10L) +
    b"TITLE=Song" +
    b"\x01"
  let second = cp_ogg_page(ptype=0, granule=0L, serial~, seq=1, packets=[
    comment,
  ])
  let mid = cp_ogg_page(ptype=0, granule=48000L, serial~, seq=2, packets=[
    Bytes::make(16, b'\x55'),
  ])
  let last = cp_ogg_page(ptype=0x04, granule=96000L, serial~, seq=3, packets=[
    Bytes::make(8, b'\x55'),
  ])
  let r = cp_probe(bos + second + mid + last)
  assert_eq(r.container, @moodiainfo.Ogg)
  assert_eq(r.tracks.length(), 1)
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("vorbis"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  assert_eq(a.bitrate, Some(128000L))
  assert_eq(a.samples, Some(96000L))
  cp_dur(a.duration, units=96000L, timescale=48000L)
  cp_dur(r.duration, units=96000L, timescale=48000L)
  assert_eq(r.tags.length(), 2)
  assert_eq((r.tags[0].key, r.tags[0].value), ("vendor", "Xiph"))
  assert_eq((r.tags[1].key, r.tags[1].value), ("TITLE", "Song"))
  // 尾页 CRC 坏 → 不取 granule（中页 granule 48000 也不取？中页 CRC 通过 → 96000 丢了但 48000 取到）
  let bad_last = last[0:22].to_owned() + cp_le32(0L) + last[26:].to_owned()
  let a2 = cp_audio(cp_probe(bos + second + mid + bad_last), 0)
  assert_eq(a2.samples, Some(48000L))
  // 没有 CRC 通过的 granule 页 → 无时长
  let bad_mid = mid[0:22].to_owned() + cp_le32(0L) + mid[26:].to_owned()
  let a3 = cp_audio(cp_probe(bos + second + bad_mid + bad_last), 0)
  assert_eq(a3.duration, None)
  // 截断（只有 BOS 页的前 20 字节）→ Unknown / 零轨
  assert_eq(cp_probe(bos[0:20].to_owned()).tracks.length(), 0)
}

///|
async test "cp9）Ogg Opus：OpusHead（pre_skip 312）+ granule 96000 → samples 95688、48000 固定；Speex 头：16000 / 1；FLAC-in-Ogg：复用 STREAMINFO（44100/2/16）" {
  let opus_head = b"OpusHead" +
    b"\x01\x02" +
    cp_le16(312) +
    cp_le32(48000L) +
    cp_le16(0) +
    b"\x00"
  let s1 = 7
  let r = cp_probe(
    cp_ogg_page(ptype=0x02, granule=0L, serial=s1, seq=0, packets=[opus_head]) +
    cp_ogg_page(ptype=0x04, granule=96000L, serial=s1, seq=1, packets=[
      b"\x01\x00\x00",
    ]),
  )
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("opus"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  // 96000 − 312 = 95688
  assert_eq(a.samples, Some(95688L))
  cp_dur(a.duration, units=95688L, timescale=48000L)
  // Speex：魔数 8 + 版本串 20 + version_id 4 + header_size 4 + rate 4 + mode 4 + bitstream_version 4 + nb_channels 4
  let speex = b"Speex   " +
    Bytes::make(20, b'\x00') +
    cp_le32(1L) +
    cp_le32(80L) +
    cp_le32(16000L) +
    cp_le32(0L) +
    cp_le32(4L) +
    cp_le32(1L)
  let s2 = 9
  let b = cp_audio(
    cp_probe(
      cp_ogg_page(ptype=0x02, granule=0L, serial=s2, seq=0, packets=[speex]),
    ),
    0,
  )
  assert_eq(b.codec, Some("speex"))
  assert_eq(b.sample_rate, Some(16000))
  assert_eq(b.channels, Some(1))
  // FLAC-in-Ogg：\x7fFLAC + major 1 + minor 0 + 头包数 2（BE）+ "fLaC" + STREAMINFO 块头（last=1,type 0,len 34）+ 34 字节体
  let sib = CrBuf::new(34)
  // STREAMINFO @10 起（大端位域，按 flac_parse_streaminfo 的读法反推）：rate = b10<<12 | b11<<4 | b12>>4 → 44100 = 0x0AC44 → b10 = 0A、b11 = C04、b12 高 4 位 = 4；
  // channels = ((b12>>1)&7)+1 = 2 → b12 位 1..3 = 001；bits = (((b12&1)<<4) | b13>>4)+1 = 16 → b12 位 0 = 0、b13 高 4 位 = F → b12 = 0x42、b13 = 0xF0；总采样 0
  sib.set(10, b'\x0A')
  sib.set(11, b'\xC4')
  sib.set(12, b'\x42')
  sib.set(13, b'\xF0')
  let si = sib.bytes()
  let flac = b"\x7fFLAC\x01\x00" +
    cp_be16(2) +
    b"fLaC" +
    b"\x80\x00\x00\x22" +
    si
  let s3 = 11
  let c = cp_audio(
    cp_probe(
      cp_ogg_page(ptype=0x02, granule=0L, serial=s3, seq=0, packets=[flac]),
    ),
    0,
  )
  assert_eq(c.codec, Some("flac"))
  assert_eq(c.sample_rate, Some(44100))
  assert_eq(c.channels, Some(2))
  assert_eq(c.bit_depth, Some(16))
}

// ---------- FLV ----------

///|
fn cp_flv_tag(ttype : Int32, ts : Int64, data : Bytes) -> Bytes {
  let size = data.length()
  Bytes::from_array([ttype.to_byte()]) +
  Bytes::from_array([
    ((size >> 16) & 0xFF).to_byte(),
    ((size >> 8) & 0xFF).to_byte(),
    (size & 0xFF).to_byte(),
  ]) +
  Bytes::from_array([
    ((ts >> 16) & 0xFF).to_byte(),
    ((ts >> 8) & 0xFF).to_byte(),
    (ts & 0xFF).to_byte(),
    ((ts >> 24) & 0xFF).to_byte(),
  ]) +
  b"\x00\x00\x00" +
  data +
  cp_be32(11L + size.to_int64())
}

///|
fn cp_amf_str(s : String) -> Bytes {
  b"\x02" + cp_be16(s.length()) + @utf8.encode(s)
}

///|
fn cp_amf_num(v : Double) -> Bytes {
  let bits = v.reinterpret_as_int64()
  b"\x00" + cp_be32((bits >> 32) & 0xFFFFFFFFL) + cp_be32(bits & 0xFFFFFFFFL)
}

///|
async test "cp10）FLV：onMetaData 整数宽高 320×240、音频 AAC 序列头 ASC 12 10 → 44100/2；末 Tag 时间戳 1500 ms → 时长 1500/1000；宽高非整数不取" {
  // ECMA 数组（0x08）的条目：key = u16 长度 + 原文（不带 AMF 类型字节）+ 值（带类型）
  let script = cp_amf_str("onMetaData") +
    b"\x08" +
    cp_be32(3L) +
    cp_be16(5) +
    b"width" +
    cp_amf_num(320.0) +
    cp_be16(6) +
    b"height" +
    cp_amf_num(240.0) +
    cp_be16(5) +
    b"title" +
    cp_amf_str("Clip") +
    b"\x00\x00\x09"
  let audio = b"\xAF" + b"\x00" + b"\x12\x10"
  let video = b"\x12\x00\x00\x00\x00" + Bytes::make(4, b'\x00')
  let flv = b"FLV\x01\x05" +
    cp_be32(9L) +
    cp_flv_tag(18, 0L, script) +
    cp_flv_tag(9, 0L, video) +
    cp_flv_tag(8, 1500L, audio)
  let r = cp_probe(flv)
  assert_eq(r.container, @moodiainfo.Flv)
  assert_eq(r.tracks.length(), 2)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("flv1"))
  assert_eq((v.width, v.height), (320, 240))
  let a = cp_audio(r, 1)
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.channels, Some(2))
  cp_dur(r.duration, units=1500L, timescale=1000L)
  assert_eq(r.tags.length(), 1)
  assert_eq((r.tags[0].key, r.tags[0].value), ("title", "Clip"))
  // 宽高非整数：不取
  let script2 = cp_amf_str("onMetaData") +
    b"\x08" +
    cp_be32(1L) +
    cp_be16(5) +
    b"width" +
    cp_amf_num(319.5) +
    b"\x00\x00\x09"
  let v2 = cp_video(
    cp_probe(
      b"FLV\x01\x01" +
      cp_be32(9L) +
      cp_flv_tag(18, 0L, script2) +
      cp_flv_tag(9, 0L, video),
    ),
    0,
  )
  assert_eq(v2.width, 0)
  // 末 Tag 不闭合（PreviousTagSize 与 Tag 头不符）→ 无时长
  let broken = flv[0:flv.length() - 4].to_owned() + cp_be32(999L)
  assert_eq(cp_probe(broken).duration, None)
  // 非整数时长字段不读；头部不足 9 字节 → 零轨
  assert_eq(cp_probe(b"FLV\x01\x05").tracks.length(), 0)
}

// ---------- ASF ----------

///|
fn cp_guid(g : Array[Int32]) -> Bytes {
  let out : Array[Byte] = []
  for x in g {
    out.push(x.to_byte())
  }
  Bytes::from_array(out)
}

///|
fn cp_asf_obj(g : Array[Int32], body : Bytes) -> Bytes {
  // 对象头：GUID 16 + 对象大小 8（小端，含自身 24 字节头）+ 体
  cp_guid(g) + cp_le32(24L + body.length().to_int64()) + cp_le32(0L) + body
}

///|
async test "cp11）ASF：File Properties（play 10⁷ − preroll 0 = 1 秒；max 640000）；音频 wmav2 44100/2/16；视频 WMV3 320×240；标题 UTF-16 入标签" {
  let hdr_guid = [
    0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00,
    0x62, 0xCE, 0x6C,
  ]
  let fp_guid = [
    0xA1, 0xDC, 0xAB, 0x8C, 0x47, 0xA9, 0xCF, 0x11, 0x8E, 0xE4, 0x00, 0xC0, 0x0C,
    0x20, 0x53, 0x65,
  ]
  let sp_guid = [
    0x91, 0x07, 0xDC, 0xB7, 0xB7, 0xA9, 0xCF, 0x11, 0x8E, 0xE6, 0x00, 0xC0, 0x0C,
    0x20, 0x53, 0x65,
  ]
  let cd_guid = [
    0x33, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00,
    0x62, 0xCE, 0x6C,
  ]
  let fp = Bytes::make(16, b'\x01') +
    cp_le64v(1234L) +
    cp_le64v(0L) +
    cp_le64v(0L) +
    cp_le64v(10000000L) +
    cp_le64v(10000000L) +
    cp_le64v(0L) +
    cp_le32(0L) +
    cp_le32(0L) +
    cp_le32(0L) +
    cp_le32(640000L)
  let audio_type = [
    0x40, 0x9E, 0x69, 0xF8, 0x92, 0xB4, 0x11, 0xCF, 0x8F, 0xD3, 0x11, 0x22, 0xD1,
    0x11, 0x00, 0x00,
  ]
  let wma = cp_le16(0x0161) +
    cp_le16(2) +
    cp_le32(44100L) +
    cp_le32(16000L) +
    cp_le16(4) +
    cp_le16(16)
  let sp_a = cp_guid(audio_type) +
    Bytes::make(16, b'\x00') +
    cp_le64v(0L) +
    cp_le32(16L) +
    cp_le32(0L) +
    b"\x00\x00" +
    Bytes::make(4, b'\x00') +
    wma
  let video_type = [
    0xC0, 0xEF, 0x19, 0xBC, 0x4D, 0x5B, 0xCF, 0x11, 0xA8, 0xFD, 0x00, 0x80, 0x5F,
    0x5C, 0x44, 0x2B,
  ]
  // BITMAPINFOHEADER 40 字节：biSize 40、biWidth 320、biHeight 240、planes 1、bitcount 24、biCompression WMV3、其后 20 字节
  let bih = cp_le32(40L) +
    cp_le32(320L) +
    cp_le32(240L) +
    cp_le16(1) +
    cp_le16(24) +
    b"WMV3" +
    Bytes::make(20, b'\x00')
  // 视频流专用数据：11 字节封装头（wWidth / wHeight / 7 字节）+ BIH 40 = 51
  let sp_v = cp_guid(video_type) +
    Bytes::make(16, b'\x00') +
    cp_le64v(0L) +
    cp_le32(51L) +
    cp_le32(0L) +
    b"\x00\x00" +
    Bytes::make(4, b'\x00') +
    cp_le16(320) +
    cp_le16(240) +
    Bytes::make(7, b'\x00') +
    bih
  // Content Description：五个长度 u16（标题 8 字节 UTF-16LE = 4 码元「Clip」，无 NUL）+ 字符串
  let cd = cp_le16(8) +
    cp_le16(0) +
    cp_le16(0) +
    cp_le16(0) +
    cp_le16(0) +
    b"C\x00l\x00i\x00p\x00"
  let objects = cp_asf_obj(fp_guid, fp) +
    cp_asf_obj(sp_guid, sp_a) +
    cp_asf_obj(sp_guid, sp_v) +
    cp_asf_obj(cd_guid, cd)
  // ASF_Header_Object：GUID 16、对象大小 8（含自身 30 字节头）、对象数 4、保留 2 → 子对象 @30
  let hdr = cp_guid(hdr_guid) +
    cp_le32(30L + objects.length().to_int64()) +
    cp_le32(0L) +
    cp_le32(4L) +
    b"\x01\x02" +
    objects +
    Bytes::make(16, b'\x00')
  let r = cp_probe(hdr)
  assert_eq(r.container, @moodiainfo.Asf)
  cp_dur(r.duration, units=10000000L, timescale=10000000L)
  // 总码率 = 整个文件 × 8 ÷ 1 s；File Properties 的 max_bitrate 声明进标签
  assert_eq(r.bitrate, Some(hdr.length().to_int64() * 8L))
  assert_eq(r.tags.length(), 2)
  assert_eq((r.tags[1].key, r.tags[1].value), ("asf_max_bitrate", "640000"))
  assert_eq(r.tracks.length(), 2)
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("wmav2"))
  assert_eq(a.sample_rate, Some(44100))
  // WAVEFORMATEX 偏移 8 的 nAvgBytesPerSec = 16000 → 128000 bit/s（声明码率；仅 > 0 时给）
  assert_eq(a.bitrate, Some(128000L))
  assert_eq(a.channels, Some(2))
  assert_eq(a.bit_depth, Some(16))
  cp_dur(a.duration, units=10000000L, timescale=10000000L)
  let v = cp_video(r, 1)
  assert_eq(v.codec, Some("wmv3"))
  assert_eq((v.width, v.height), (320, 240))
  assert_eq((r.tags[0].key, r.tags[0].value), ("title", "Clip"))
  // 头对象声明超上限 → 零轨
  let bad = hdr[0:16].to_owned() + cp_le32(0x7FFFFFFFL) + hdr[24:].to_owned()
  assert_eq(cp_probe(bad).tracks.length(), 0)
}

///|
/// ASF 真实复用器布局（ffmpeg）：Stream Properties 固定 78 字节后先 WAVEFORMATEX（Type-Specific Data，28 字节）、
/// 再 8 字节 Error Correction Data，两者之和与对象大小对账；File Properties flags bit 1 = seekable（不是直播）→ 时长照给。
async test "cp11c）ASF：专用数据在前 + EC 在后 + seekable 位 → 音频轨恢复、时长 2.08 s（play 5.18 − preroll 3.1）、视频轨；对账不上（EC 长度与对象大小不符）→ 该轨不出；broadcast 位 → 时长留空但轨照出" {
  let hdr_guid = [
    0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00,
    0x62, 0xCE, 0x6C,
  ]
  let fp_guid = [
    0xA1, 0xDC, 0xAB, 0x8C, 0x47, 0xA9, 0xCF, 0x11, 0x8E, 0xE4, 0x00, 0xC0, 0x0C,
    0x20, 0x53, 0x65,
  ]
  let sp_guid = [
    0x91, 0x07, 0xDC, 0xB7, 0xB7, 0xA9, 0xCF, 0x11, 0x8E, 0xE6, 0x00, 0xC0, 0x0C,
    0x20, 0x53, 0x65,
  ]
  let audio_type = [
    0x40, 0x9E, 0x69, 0xF8, 0x4D, 0x5B, 0xCF, 0x11, 0xA8, 0xFD, 0x00, 0x80, 0x5F,
    0x5C, 0x44, 0x2B,
  ]
  let spread_ec = [
    0x50, 0xCD, 0xC3, 0xBF, 0x8F, 0x61, 0xCF, 0x11, 0x8B, 0xB2, 0x00, 0xAA, 0x00,
    0xB4, 0xE2, 0x20,
  ]
  // play 5.18 s、send 0、preroll 3100 ms、flags 0x02（seekable）、max_bitrate 128000
  let mk_fp = fn(flags : Int64) -> Bytes {
    Bytes::make(16, b'\x00') +
    cp_le64v(112940L) +
    cp_le64v(0L) +
    cp_le64v(35L) +
    cp_le64v(51800000L) +
    cp_le64v(0L) +
    cp_le64v(3100L) +
    cp_le32(flags) +
    cp_le32(0L) +
    cp_le32(0L) +
    cp_le32(128000L)
  }
  // WAVEFORMATEX 28 字节：wmav2 0x0161、1 声道、48000、16000 B/s、块对齐 682、16 位、cbSize 10 + 10 字节附加
  let wfx = cp_le16(0x0161) +
    cp_le16(1) +
    cp_le32(48000L) +
    cp_le32(16000L) +
    cp_le16(682) +
    cp_le16(16) +
    cp_le16(10) +
    Bytes::make(10, b'\x00')
  // 对象大小 = 24 + 16 + 16 + 8 + 4 + 4 + 2 + 4 + 28 + 8 = 114；ec_len 参数可改以造对账失败
  let mk_sp = fn(ec_len : Int64) -> Bytes {
    cp_guid(audio_type) +
    cp_guid(spread_ec) +
    cp_le64v(0L) +
    cp_le32(28L) +
    cp_le32(ec_len) +
    b"\x02\x00" +
    Bytes::make(4, b'\x00') +
    wfx +
    Bytes::make(8, b'\x01')
  }
  let mk = fn(flags : Int64, ec_len : Int64) -> Bytes {
    let objects = cp_asf_obj(fp_guid, mk_fp(flags)) +
      cp_asf_obj(sp_guid, mk_sp(ec_len))
    cp_guid(hdr_guid) +
    cp_le32(30L + objects.length().to_int64()) +
    cp_le32(0L) +
    cp_le32(2L) +
    b"\x01\x02" +
    objects +
    Bytes::make(16, b'\x00')
  }
  // seekable 位：时长 = 5.18 − 3.1 = 2.08 s；音频 wmav2 轨带同一时长
  let r = cp_probe(mk(0x02L, 8L))
  cp_dur(r.duration, units=20800000L, timescale=10000000L)
  assert_eq(r.tracks.length(), 1)
  let a = cp_audio(r, 0)
  assert_eq(a.codec, Some("wmav2"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(1))
  cp_dur(a.duration, units=20800000L, timescale=10000000L)
  // 对账失败：EC 长度写成 0（对象大小仍含 8 字节）→ 78 + 28 + 0 ≠ 114 → 轨不出，时长照给
  let bad = cp_probe(mk(0x02L, 0L))
  assert_eq(bad.tracks.length(), 0)
  cp_dur(bad.duration, units=20800000L, timescale=10000000L)
  // broadcast 位（bit 0）：时长留空、轨照出
  let live = cp_probe(mk(0x03L, 8L))
  assert_true(live.duration is None)
  assert_eq(live.tracks.length(), 1)
}

///|
async test "cp11b）ASF File Properties 的 preroll 守卫：读成负数 / 超 2^32−1 的畸形 preroll 不参与时长（× 10000 不回绕 Int64、不产出伪时长）；u32 上限与合法毫秒值照减" {
  let hdr_guid = [
    0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00,
    0x62, 0xCE, 0x6C,
  ]
  let fp_guid = [
    0xA1, 0xDC, 0xAB, 0x8C, 0x47, 0xA9, 0xCF, 0x11, 0x8E, 0xE4, 0x00, 0xC0, 0x0C,
    0x20, 0x53, 0x65,
  ]
  // 只带 File Properties 的 ASF 头：Play / Preroll 可配，flags 0（非直播）
  let mk = fn(play : Int64, preroll : Int64) -> Bytes {
    let fp = Bytes::make(16, b'\x01') +
      cp_le64v(1234L) +
      cp_le64v(0L) +
      cp_le64v(0L) +
      cp_le64v(play) +
      cp_le64v(play) +
      cp_le64v(preroll) +
      cp_le32(0L) +
      cp_le32(0L) +
      cp_le32(0L) +
      cp_le32(640000L)
    cp_guid(hdr_guid) +
    cp_le32(30L + 24L + fp.length().to_int64()) +
    cp_le32(0L) +
    cp_le32(1L) +
    b"\x01\x02" +
    cp_asf_obj(fp_guid, fp) +
    Bytes::make(16, b'\x00')
  }
  // 对照：合法 preroll 500 毫秒 → 2 秒 − 0.5 秒 = 1.5 秒（守卫不误伤）
  cp_dur(
    cp_probe(mk(20000000L, 500L)).duration,
    units=15000000L,
    timescale=10000000L,
  )
  // u32 上限本身可表示：play = 0xFFFFFFFF × 10000 + 10⁷ → 减去后剩 1 秒
  cp_dur(
    cp_probe(mk(4294967295L * 10000L + 10000000L, 4294967295L)).duration,
    units=10000000L,
    timescale=10000000L,
  )
  // 2^32：超 u32 一格 → 不参与（同一 play 下若仍参与会得到 1 秒）
  assert_eq(
    cp_probe(mk(4294967296L * 10000L + 10000000L, 4294967296L)).duration,
    None,
  )
  // 2^60：× 10000 回绕成 0 → 不守卫时 play ≥ 0 成立、得到 play 本身的伪时长
  assert_eq(cp_probe(mk(20000000L, 0x1000000000000000L)).duration, None)
  // 0x8000000000000000：读成负数 → × 10000 同样回绕成 0 → 伪时长
  assert_eq(cp_probe(mk(20000000L, 0x8000000000000000L)).duration, None)
}

///|
async test "cp11c）ASF Content Description 的 UTF-16LE 守卫：合法代理对合并成码点；高代理后不是低代理 / 孤立低代理 / 高代理到尾 各按 U+FFFD 记且不吞相邻字符" {
  let hdr_guid = [
    0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00,
    0x62, 0xCE, 0x6C,
  ]
  let cd_guid = [
    0x33, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA, 0x00,
    0x62, 0xCE, 0x6C,
  ]
  // 标题：😀（D83D DE00）+ 孤立高代理 D800 + 'A'（非低代理，须保留）+ 孤立低代理 DC00 + 到尾的高代理 D9BF
  let title = cp_le16(0xD83D) +
    cp_le16(0xDE00) +
    cp_le16(0xD800) +
    b"A\x00" +
    cp_le16(0xDC00) +
    cp_le16(0xD9BF)
  let cd = cp_le16(title.length()) +
    cp_le16(0) +
    cp_le16(0) +
    cp_le16(0) +
    cp_le16(0) +
    title
  let hdr = cp_guid(hdr_guid) +
    cp_le32(30L + 24L + cd.length().to_int64()) +
    cp_le32(0L) +
    cp_le32(1L) +
    b"\x01\x02" +
    cp_asf_obj(cd_guid, cd) +
    Bytes::make(16, b'\x00')
  let r = cp_probe(hdr)
  assert_eq(r.container, @moodiainfo.Asf)
  assert_eq(r.tags.length(), 1)
  assert_eq(r.tags[0].key, "title")
  assert_eq(r.tags[0].value, "\u{1F600}\u{FFFD}A\u{FFFD}\u{FFFD}")
}

///|
fn cp_le64v(v : Int64) -> Bytes {
  cp_le32(v & 0xFFFFFFFFL) + cp_le32((v >> 32) & 0xFFFFFFFFL)
}

// ---------- RealMedia ----------

///|
fn cp_rm_chunk(id : Bytes, version : Int32, body : Bytes) -> Bytes {
  id + cp_be32(10L + body.length().to_int64()) + cp_be16(version) + body
}

///|
async test "cp12）RealMedia：PROP 1000 ms（声明码率入标签；总码率 = 文件 × 8 ÷ 时长）；MDPR 的 start / preroll / 时长 @36 / 流名 @40；视频专用数据 [长][VIDO][RV40][320×240][fps 16.16]；.ra v5 cook 44100/16/2；CONT 标题；遇 DATA 止" {
  let rmf = cp_rm_chunk(b".RMF", 0, cp_be32(0L) + cp_be32(4L))
  let prop = cp_rm_chunk(
    b"PROP",
    0,
    cp_be32(128000L) +
    cp_be32(128000L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(1000L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be16(2) +
    cp_be16(0),
  )
  // 视频专用数据：[u32 长][VIDO][RV40][宽 320][高 240][u16][u32][fps 16.16 = 25]
  let vido_body = b"VIDO" +
    b"RV40" +
    cp_be16(320) +
    cp_be16(240) +
    cp_be16(0) +
    cp_be32(0L) +
    cp_be32(0x190000L)
  let vido = cp_be32(vido_body.length().to_int64()) + vido_body
  let mdpr_v = cp_rm_chunk(
    b"MDPR",
    0,
    cp_be16(0) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(1000L) +
    b"\x00" +
    b"\x14" +
    @utf8.encode("video/x-pn-realvideo") +
    cp_be32(vido.length().to_int64()) +
    vido,
  )
  let ra = b".ra\xfd" +
    cp_be16(5) +
    cp_be16(0) +
    cp_be32(0L) +
    cp_be16(0) +
    cp_be16(0) +
    cp_be32(0L) +
    cp_be16(0) +
    cp_be16(0) +
    b"cook" +
    cp_be16(16) +
    cp_be16(44100) +
    cp_be16(2) +
    cp_be32(64000L)
  // MDPR：@10 流号、@12 max_bitrate、@16 avg_bitrate、@20 / @24 包长、@28 start、@32 preroll、@36 时长（毫秒）→ @40 流名长
  let mdpr_a = cp_rm_chunk(
    b"MDPR",
    0,
    cp_be16(1) +
    cp_be32(64000L) +
    cp_be32(64000L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(1000L) +
    b"\x00" +
    b"\x14" +
    @utf8.encode("audio/x-pn-realaudio") +
    cp_be32(ra.length().to_int64()) +
    ra,
  )
  let cont = cp_rm_chunk(
    b"CONT",
    0,
    cp_be16(4) + cp_be16(0) + cp_be16(0) + cp_be16(0) + @utf8.encode("Clip"),
  )
  let data = cp_rm_chunk(b"DATA", 0, Bytes::make(8, b'\x00'))
  let rm_all = rmf + prop + mdpr_v + mdpr_a + cont + data
  let r = cp_probe(rm_all)
  assert_eq(r.container, @moodiainfo.RealMedia)
  cp_dur(r.duration, units=1000L, timescale=1000L)
  // 总码率 = 整个文件 × 8 ÷ 1 s；PROP 的声明码率进标签
  assert_eq(r.bitrate, Some(rm_all.length().to_int64() * 8L))
  assert_eq(r.tracks.length(), 2)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("rv40"))
  assert_eq((v.width, v.height), (320, 240))
  assert_eq(v.frame_rate, Some({ num: 25L, den: 1L, }))
  cp_dur(v.duration, units=1000L, timescale=1000L)
  let a = cp_audio(r, 1)
  assert_eq(a.codec, Some("cook"))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.channels, Some(2))
  // 码率取 MDPR 的 avg_bitrate（@16）：音频 64000；视频 MDPR 写 0 → 不给
  assert_eq(a.bitrate, Some(64000L))
  assert_eq(v.bitrate, None)
  assert_eq(r.tags.length(), 3)
  assert_eq((r.tags[0].key, r.tags[0].value), ("rm_bitrate_max", "128000"))
  assert_eq((r.tags[1].key, r.tags[1].value), ("rm_bitrate_avg", "128000"))
  assert_eq((r.tags[2].key, r.tags[2].value), ("title", "Clip"))
  // chunk 长度越界 → 零轨
  let bad = rmf + (prop[0:4].to_owned() + cp_be32(99999L) + prop[8:].to_owned())
  assert_eq(cp_probe(bad).tracks.length(), 0)
}

// ---------- DVD-Video VTS IFO ----------

///|
fn cp_vts_ifo(
  video_b0 : Int32,
  video_b1 : Int32,
  audio_attrs : Array[Bytes],
  sub_langs : Array[Bytes],
) -> Bytes {
  let b = CrBuf::new(2048)
  b.copy_at(0, b"DVDVIDEO-VTS")
  b.set(32, b'\x01')
  b.set(0x200, video_b0.to_byte())
  b.set(0x201, video_b1.to_byte())
  b.set(0x202, audio_attrs.length().to_byte())
  for i, a in audio_attrs {
    b.copy_at(0x204 + i * 8, a)
  }
  b.set(0x254, sub_langs.length().to_byte())
  for i, l in sub_langs {
    b.copy_at(0x256 + i * 4 + 2, l)
  }
  b.bytes() + Bytes::make(2048, b'\x00')
}

///|
async test "cp13）DVD VTS IFO：mpeg2 PAL 720×576 25/1；音频 ac3 48 kHz 立体声 16 位 'en'、dts 'de'；字幕 dvd_subtitle 'fr'；VMG 零轨；NTSC 30000/1001 720×480" {
  let ac3 = b"\x00\x04" + b"en" + Bytes::make(4, b'\x00')
  let dts = b"\xA0\x04" + b"de" + Bytes::make(4, b'\x00')
  let r = cp_probe(cp_vts_ifo(0x50, 0x00, [ac3, dts], [b"fr"]))
  assert_eq(r.container, @moodiainfo.DvdVideo)
  assert_eq(r.tracks.length(), 4)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("mpeg2video"))
  assert_eq((v.width, v.height), (720, 576))
  cp_rate(v.frame_rate, num=25L, den=1L)
  let a1 = cp_audio(r, 1)
  assert_eq(a1.codec, Some("ac3"))
  assert_eq(a1.sample_rate, Some(48000))
  assert_eq(a1.channels, Some(2))
  assert_eq(a1.bit_depth, Some(16))
  assert_eq(a1.language, Some("en"))
  let a2 = cp_audio(r, 2)
  assert_eq(a2.codec, Some("dts"))
  assert_eq(a2.language, Some("de"))
  let s = match r.tracks[3] {
    @moodiainfo.Subtitle(x) => x
    _ => fail("第 4 条不是字幕轨")
  }
  assert_eq(s.codec, Some("dvd_subtitle"))
  assert_eq(s.language, Some("fr"))
  // NTSC mpeg1 704×480 30000/1001：b0 = 0x00（mpeg1、NTSC）；b1 = 0x10（宽 704：bits5-4 = 01；全高：bits3-2 = 00 → 480）
  let ntsc = cp_video(cp_probe(cp_vts_ifo(0x00, 0x10, [], [])), 0)
  assert_eq(ntsc.codec, Some("mpeg1video"))
  assert_eq((ntsc.width, ntsc.height), (704, 480))
  cp_rate(ntsc.frame_rate, num=30000L, den=1001L)
  // VMG 管理表：不伪造轨。识别门槛：@12 末扇区 ≥ @28 IFO 末扇区（都置 1 → (1+1)×2048 = 4096 ≤ 文件）、@196 TT_SRPT 指针非零且 ≤ IFO 末扇区
  let vmgb = CrBuf::new(2048)
  vmgb.copy_at(0, b"DVDVIDEO-VMG")
  vmgb.set(15, b'\x01')
  vmgb.set(31, b'\x01')
  vmgb.set(32, b'\x01')
  vmgb.set(199, b'\x01')
  let rv = cp_probe(vmgb.bytes() + Bytes::make(2048, b'\x00'))
  assert_eq(rv.container, @moodiainfo.DvdVideo)
  assert_eq(rv.tracks.length(), 0)
  // 不足 2048 字节：sniff 不认 → Unknown 零轨
  assert_eq(
    cp_probe(cp_vts_ifo(0x50, 0x00, [ac3], [])[0:1500].to_owned()).tracks.length(),
    0,
  )
}

// ---------- BDMV CLPI / MPLS ----------

///|
fn cp_hdmv(
  type_indicator : Bytes,
  version : Bytes,
  start_addrs : Array[Int64],
) -> Bytes {
  let b = CrBuf::new(2048)
  b.copy_at(0, type_indicator)
  b.copy_at(4, version)
  for k, a in start_addrs {
    b.copy_at(8 + k * 4, cp_be32(a))
  }
  b.bytes()
}

///|
async test "cp14）BDMV CLPI：流表 h264 1920×1080 24000/1001 'eng'、ac3 48 kHz 2ch 'jpn'、PG 字幕 'und'；MPLS：IN..OUT 45 kHz 时长 2 秒 + 2 章节；INDX 零轨" {
  // CLPI：program_info_start_addr = 32（@12；@8 sequence_info 0、@16 CPI 0）；节：长度 u32、保留 8、流数 u8 @+12、条目 @+13
  // 视频编码信息 [0]：分辨率 3（1080）<<6 | 帧率码 0（24000/1001）<<4 → 0xC0；音频 [0]：布局 1（双声道）<<4 | 采样率码 0（48 kHz）→ 0x10
  let b = cp_hdmv(b"HDMV", b"0200", [0L, 32L, 0L])
  let entries = b"\x1B\x00\x11" +
    b"\xC0\x00\x00\x00\x00" +
    b"eng" +
    b"\x00" +
    b"\x81\x00\x12" +
    b"\x10\x00\x00" +
    b"jpn" +
    b"\x90\x00\x13" +
    b"\x00\x00\x00\x00" +
    b"und"
  let section = cp_be32(4L + 8L + 1L + entries.length().to_int64()) +
    Bytes::make(8, b'\x00') +
    b"\x03" +
    entries
  let clpi = b[0:32].to_owned() +
    section +
    Bytes::make(2048 - 32 - section.length(), b'\x00')
  let r = cp_probe(clpi)
  assert_eq(r.container, @moodiainfo.Bdmv)
  assert_eq(r.tracks.length(), 3)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("h264"))
  assert_eq((v.width, v.height), (1920, 1080))
  cp_rate(v.frame_rate, num=24000L, den=1001L)
  assert_eq(v.language, Some("eng"))
  let a = cp_audio(r, 1)
  assert_eq(a.codec, Some("ac3"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  assert_eq(a.language, Some("jpn"))
  let s = match r.tracks[2] {
    @moodiainfo.Subtitle(x) => x
    _ => fail("第 3 条不是字幕轨")
  }
  assert_eq(s.codec, Some("hdmv_pgs_subtitle"))
  assert_eq(s.language, Some("und"))
  // MPLS：@8 playlist 32、@12 marks 200；PlayList：length、保留 2、number_of_items 1 @+6、sub_paths 0 @+8、PlayItem @+10（IN 0、OUT 90000）
  let m = cp_hdmv(b"MPLS", b"0200", [32L, 200L, 0L])
  // PlayItem 30 字节：Clip_ID 5「00000」、Clip_codec_identifier 1「M」、flags 2、IN_time 4（@+8）、OUT_time 4（@+12）、其余 14 字节
  let item = b"00000" +
    b"M" +
    b"\x00\x00" +
    cp_be32(0L) +
    cp_be32(90000L) +
    Bytes::make(14, b'\x00')
  let stn = cp_be32(40L) +
    b"\x00\x00" +
    b"\x01\x00\x00\x00" +
    Bytes::make(4, b'\x00') +
    b"\x1B\x00\x11" +
    b"\xC0\x00\x00\x00\x00" +
    b"eng" +
    b"\x00"
  let playlist = cp_be32(
      8L + 2L + 2L + 2L + item.length().to_int64() + stn.length().to_int64(),
    ) +
    cp_be16(0) +
    cp_be16(1) +
    cp_be16(0) +
    item +
    stn
  // PlayListMark：length、保留 2、number_of_playlist_marks 2 @+6、两条标记 @+8（type 1 = 章节；时间 0、45000）
  let mark = cp_be32(8L + 2L * 14L) +
    cp_be16(0) +
    cp_be16(2) +
    b"\x00\x01\x00\x00" +
    cp_be32(0L) +
    b"\x00\x00" +
    cp_be32(0L) +
    b"\x01\x01\x00\x00" +
    cp_be32(45000L) +
    b"\x00\x00" +
    cp_be32(0L)
  let mpls = m[0:32].to_owned() +
    playlist +
    Bytes::make(200 - 32 - playlist.length(), b'\x00') +
    mark +
    Bytes::make(2048, b'\x00')
  let rm = cp_probe(mpls)
  assert_eq(rm.container, @moodiainfo.Bdmv)
  cp_dur(rm.duration, units=90000L, timescale=45000L)
  assert_eq(rm.tracks.length(), 1)
  assert_eq(cp_video(rm, 0).codec, Some("h264"))
  assert_eq(rm.chapters.length(), 2)
  cp_dur(Some(rm.chapters[0].start), units=0L, timescale=45000L)
  cp_dur(rm.chapters[0].end, units=45000L, timescale=45000L)
  cp_dur(rm.chapters[1].end, units=90000L, timescale=45000L)
  // INDX：零轨
  let indx = cp_hdmv(b"INDX", b"0100", [0L, 0L, 0L])
  let ib = indx[0:40].to_owned() +
    Bytes::make(4, b'\x00') +
    cp_be32(34L) +
    Bytes::make(2048 - 48, b'\x00')
  // INDX 识别要第 0 对象 @40 length>0 且 offsets_ok（本夹具不满足则 Unknown，仍零轨）
  let ri = cp_probe(ib + Bytes::make(2048, b'\x00'))
  assert_eq(ri.tracks.length(), 0)
}

///|
/// 规范起点夹具：9 字节头 + 4 字节 PreviousTagSize0 + 若干 Tag（cp_flv_tag 自带后继 PreviousTagSize）
fn cp_flv_file_spec(tags : Bytes) -> Bytes {
  b"FLV\x01\x05" + cp_be32(9L) + cp_be32(0L) + tags
}

///|
async test "cp10c）FLV 规范布局：DataOffset 处 PreviousTagSize0 → 首个 Tag 在 +4；onMetaData 整数 framerate 25 → 视频帧 Tag 数 / 时长 / CFR 间隔；AAC 包类型 1 的 Tag 数 × 1024 → 采样数 / 时长；码率 = 帧 Tag 字节 × 8 ÷ 时长；容器时长取最长轨；末 Tag 截断 → 轨时长 / 采样数留空" {
  let script = cp_amf_str("onMetaData") +
    b"\x08" +
    cp_be32(3L) +
    cp_be16(5) +
    b"width" +
    cp_amf_num(320.0) +
    cp_be16(6) +
    b"height" +
    cp_amf_num(240.0) +
    cp_be16(9) +
    b"framerate" +
    cp_amf_num(25.0) +
    b"\x00\x00\x09"
  // flv1（codec 2）：帧类型 1 关键帧 / 2 间隔帧，Tag 体 1 + 4 字节
  let kf = b"\x12\x00\x00\x00\x00" + Bytes::make(4, b'\x11')
  let inter = b"\x22\x00\x00\x00\x00" + Bytes::make(4, b'\x22')
  let aseq = b"\xAF\x00\x12\x10"
  let af = b"\xAF\x01" + Bytes::make(4, b'\x33')
  let file = cp_flv_file_spec(
    cp_flv_tag(18, 0L, script) +
    cp_flv_tag(9, 0L, kf) +
    cp_flv_tag(8, 0L, aseq) +
    cp_flv_tag(9, 40L, inter) +
    cp_flv_tag(8, 23L, af) +
    cp_flv_tag(8, 46L, af),
  )
  let r = cp_probe(file)
  assert_eq(r.container, @moodiainfo.Flv)
  assert_eq(r.tracks.length(), 2)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("flv1"))
  assert_eq((v.width, v.height), (320, 240))
  assert_eq(v.frame_rate, Some({ num: 25L, den: 1L, }))
  cp_dur(v.duration, units=2L, timescale=25L)
  guard v.sampling is Some(s) else { fail("视频无采样计时") }
  assert_eq(s.samples, Some(2L))
  assert_eq(s.constant_interval, Some(true))
  cp_dur(s.last_interval, units=1L, timescale=25L)
  // 帧 Tag 体 = 9 + 9 = 18 字节 → 144 bit ÷ (2/25 s) = 1800
  assert_eq(v.bitrate, Some(1800L))
  let a = cp_audio(r, 1)
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.samples, Some(2048L))
  cp_dur(a.duration, units=2048L, timescale=44100L)
  // 帧 Tag 字节 = 6 + 6 → 96 bit ÷ (2048/44100 s) = 2067
  assert_eq(a.bitrate, Some(2067L))
  // 容器时长 = 最长轨 = 视频 2/25 s（音频 2048/44100 s 更短）；总码率 = 文件 × 8 ÷ 容器时长
  cp_dur(r.duration, units=2L, timescale=25L)
  assert_eq(r.bitrate, Some(file.length().to_int64() * 8L * 25L / 2L))
  // 末 Tag 截断 3 字节：走查不完整 → 帧数 / 时长 / 采样数留空，码率留空；容器时长退回末 Tag 时间戳（这里核不出 → None）
  let cut = file[0:file.length() - 3].to_owned()
  let rc = cp_probe(cut)
  let vc = cp_video(rc, 0)
  assert_true(vc.duration is None && vc.sampling is None && vc.bitrate is None)
  let ac = cp_audio(rc, 1)
  assert_true(ac.duration is None && ac.samples is None && ac.bitrate is None)
  assert_eq(a.codec, Some("aac"))
  // 没写 PreviousTagSize0 而直接是合法 Tag 头的文件：也接（起点 0）
  let nospec = b"FLV\x01\x05" + cp_be32(9L) + cp_flv_tag(9, 0L, kf)
  assert_eq(cp_probe(nospec).tracks.length(), 1)
}

///|
/// RealMedia 解复用器实测布局（复用器输出）：音频 .ra\xfd version 4（bytes_per_minute 720000 → 96000、48000 Hz、1 声道、
/// 两个串 "Int0" / "dnet"）、视频 RV20 fps 16.16 = 25 → 帧率 25/1；MDPR 时长 2000 / 2016 ms → 轨时长；总码率 = 文件 × 8 ÷ 2016 ms。
async test "cp12c）RealMedia 真实布局：.ra v4 AC-3（dnet）码率按 bytes_per_minute、VIDO 定点帧率、MDPR 流时长；v4 串长度越界 → 不出该轨；fps 0 → 帧率留空" {
  let rmf = cp_rm_chunk(b".RMF", 0, cp_be32(0L) + cp_be32(4L))
  let prop = cp_rm_chunk(
    b"PROP",
    0,
    cp_be32(296000L) +
    cp_be32(296000L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(2016L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be16(2) +
    cp_be16(0),
  )
  let vido_body = b"VIDO" +
    b"RV20" +
    cp_be16(320) +
    cp_be16(240) +
    cp_be16(25) +
    cp_be32(0L) +
    cp_be32(0x190000L) +
    b"\x00\x00\x00\x08\x20\x10\x30\x01"
  let vido = cp_be32(vido_body.length().to_int64()) + vido_body
  let mdpr_v = cp_rm_chunk(
    b"MDPR",
    0,
    cp_be16(0) +
    cp_be32(200000L) +
    cp_be32(200000L) +
    cp_be32(11246L) +
    cp_be32(2416L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(2000L) +
    b"\x10" +
    @utf8.encode("The Video Stream") +
    b"\x14" +
    @utf8.encode("video/x-pn-realvideo") +
    cp_be32(vido.length().to_int64()) +
    vido,
  )
  // .ra\xfd v4：@4 version、@6 unused、@8 .ra4、@12 data size、@16 version2、@18 header size、@22 flavor、@24 coded_framesize、
  // @28 ?、@32 bytes_per_minute 720000、@36 ?、@40 sub_packet_h、@42 block_align、@44 sub_packet_size、@46 ?、@48 48000、@50 u32、@54 1 声道
  // → @56 "Int0"（len 4）、"dnet"（len 4）
  let ra = b".ra\xfd" +
    cp_be16(4) +
    cp_be16(0) +
    b".ra4" +
    cp_be32(28366640L) +
    cp_be16(4) +
    cp_be32(57L) +
    cp_be16(1) +
    cp_be32(384L) +
    cp_be32(333120L) +
    cp_be32(720000L) +
    cp_be32(720000L) +
    cp_be16(1) +
    cp_be16(384) +
    cp_be16(0) +
    cp_be16(0) +
    cp_be16(48000) +
    cp_be32(16L) +
    cp_be16(1) +
    b"\x04Int0" +
    b"\x04dnet" +
    Bytes::make(8, b'\x00')
  let mdpr_a = cp_rm_chunk(
    b"MDPR",
    0,
    cp_be16(1) +
    cp_be32(96000L) +
    cp_be32(96000L) +
    cp_be32(1024L) +
    cp_be32(384L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(2016L) +
    b"\x10" +
    @utf8.encode("The Audio Stream") +
    b"\x14" +
    @utf8.encode("audio/x-pn-realaudio") +
    cp_be32(ra.length().to_int64()) +
    ra,
  )
  let data = cp_rm_chunk(b"DATA", 0, Bytes::make(8, b'\x00'))
  let rm_all = rmf + prop + mdpr_v + mdpr_a + data
  let r = cp_probe(rm_all)
  cp_dur(r.duration, units=2016L, timescale=1000L)
  assert_eq(r.bitrate, Some(rm_all.length().to_int64() * 8000L / 2016L))
  assert_eq(r.tracks.length(), 2)
  let v = cp_video(r, 0)
  assert_eq(v.codec, Some("rv20"))
  assert_eq((v.width, v.height), (320, 240))
  assert_eq(v.frame_rate, Some({ num: 25L, den: 1L, }))
  cp_dur(v.duration, units=2000L, timescale=1000L)
  assert_eq(v.bitrate, Some(200000L))
  let a = cp_audio(r, 1)
  assert_eq(a.codec, Some("ac3"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(1))
  assert_true(a.bit_depth is None)
  // 码率 = bytes_per_minute × 8 ÷ 60 = 96000（MDPR avg_bitrate 也是 96000；改成 0 也仍是 96000 证明取自 bytes_per_minute）
  cp_dur(a.duration, units=2016L, timescale=1000L)
  assert_eq(a.bitrate, Some(96000L))
  // v4 串长度越界（第一个串的长度超过专用数据）→ 音频轨不出
  let ra_bad = ra[0:56].to_owned() + b"\x7f" + ra[57:].to_owned()
  let mdpr_a_bad = cp_rm_chunk(
    b"MDPR",
    0,
    cp_be16(1) +
    cp_be32(96000L) +
    cp_be32(96000L) +
    cp_be32(1024L) +
    cp_be32(384L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(2016L) +
    b"\x10" +
    @utf8.encode("The Audio Stream") +
    b"\x14" +
    @utf8.encode("audio/x-pn-realaudio") +
    cp_be32(ra_bad.length().to_int64()) +
    ra_bad,
  )
  let r_bad = cp_probe(rmf + prop + mdpr_v + mdpr_a_bad + data)
  assert_eq(r_bad.tracks.length(), 1)
  // fps 16.16 定点 = 0 → 帧率留空，其它照给
  let vido0_body = b"VIDO" +
    b"RV20" +
    cp_be16(320) +
    cp_be16(240) +
    cp_be16(25) +
    cp_be32(0L) +
    cp_be32(0L)
  let vido0 = cp_be32(vido0_body.length().to_int64()) + vido0_body
  let mdpr_v0 = cp_rm_chunk(
    b"MDPR",
    0,
    cp_be16(0) +
    cp_be32(200000L) +
    cp_be32(200000L) +
    cp_be32(11246L) +
    cp_be32(2416L) +
    cp_be32(0L) +
    cp_be32(0L) +
    cp_be32(2000L) +
    b"\x10" +
    @utf8.encode("The Video Stream") +
    b"\x14" +
    @utf8.encode("video/x-pn-realvideo") +
    cp_be32(vido0.length().to_int64()) +
    vido0,
  )
  let r0 = cp_probe(rmf + prop + mdpr_v0 + mdpr_a + data)
  assert_true(cp_video(r0, 0).frame_rate is None)
}
