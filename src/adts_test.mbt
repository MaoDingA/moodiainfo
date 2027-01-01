///|
// AAC ADTS 的黑盒测试：合成内存夹具和虚拟 reader 走公开的 probe 入口。
// 覆盖：7 字节固定头 + 头部 CRC（有保护）+ 位置表（有保护且多块，在头 CRC 之前；值不校验、只核结构）、
// 13 个采样率索引、声道配置（7 = 8 声道、0 = 未知）、帧长、多数据块、有界帧链（完整才给时长 / 码率）、
// 截断、保留值、ID3 前缀 + ADTS 的容器归属、MP3 与 ADTS 的区分、读量有界、错误透传、短读、
// >4 GiB 虚拟文件、WAV / FLAC / MP3 回归。CRC 字节的夹具值用逐位算法独立算，生产代码不校验它。

///|
/// 逐位 CRC-16（多项式 0x8005、初值 0xFFFF、不高位反转），只作测试对照
fn adts_crc16_bits(data : Bytes, n : Int32) -> Int32 {
  let mut crc = 0xFFFF
  for i in 0..<n {
    let mut b = data[i].to_int()
    for _ in 0..<8 {
      let top = (crc >> 15) & 1
      crc = (crc << 1) & 0xFFFF
      if ((b >> 7) & 1) != top {
        crc = crc ^ 0x8005
      }
      b = (b << 1) & 0xFF
    }
  }
  crc
}

///|
/// ADTS 帧头（7 字节，`crc` 给 Some 时追加 2 字节 CRC 并置 protection_absent = 0；带 CRC 且多块时再追加
/// 2 × (块数 − 1) 字节位置表 `positions`）：profile 0 Main / 1 LC / 2 SSR；sf_idx 0..12；ch 0..7；frame_len 含头；
/// blocks = 数据块数（1..4）；mpeg2 = ID 位。`crc_override` 给了就写它（造坏 CRC）。
fn adts_hdr(
  frame_len~ : Int32 = 200,
  profile~ : Int32 = 1,
  sf_idx~ : Int32 = 4,
  ch~ : Int32 = 2,
  blocks~ : Int32 = 1,
  mpeg2~ : Bool = false,
  crc~ : Bool = false,
  crc_override? : Int32,
  positions~ : Array[Int32] = [],
  raw_b1? : Int32,
) -> Bytes {
  let prot = if crc { 0 } else { 1 }
  let b1 = match raw_b1 {
    Some(v) => v
    None => 0xF0 | (if mpeg2 { 8 } else { 0 }) | prot
  }
  let b2 = (profile << 6) | (sf_idx << 2) | (ch >> 2)
  let b3 = ((ch & 3) << 6) | (frame_len >> 11)
  let b4 = (frame_len >> 3) & 0xFF
  let b5 = ((frame_len & 7) << 5) | (0x7FF >> 6)
  let b6 = ((0x7FF & 0x3F) << 2) | ((blocks - 1) & 3)
  let head = Bytes::from_array([
    b'\xFF',
    b1.to_byte(),
    b2.to_byte(),
    b3.to_byte(),
    b4.to_byte(),
    b5.to_byte(),
    b6.to_byte(),
  ])
  let mut out = head
  if crc && blocks > 1 {
    // 位置表紧跟 7 字节固定头，在头部 CRC 之前
    for p in positions {
      out = out +
        Bytes::from_array([((p >> 8) & 0xFF).to_byte(), (p & 0xFF).to_byte()])
    }
  }
  if crc {
    let c = crc_override.unwrap_or(adts_crc16_bits(head, 7))
    out = out + Bytes::from_array([(c >> 8).to_byte(), (c & 0xFF).to_byte()])
  }
  out
}

///|
/// 一帧：头 + 零到 frame_len
fn adts_frame(hdr : Bytes, frame_len~ : Int32 = 200) -> Bytes {
  hdr + Bytes::make(frame_len - hdr.length(), b'\x00')
}

///|
/// 带保护的多块帧（4 块，头 CRC 可指定、缺省按逐位算法算）：位置表在 7 字节固定头之后、头 CRC 之前
fn adts_prot4(fl : Int32, pos : Array[Int32], crc_override? : Int32) -> Bytes {
  adts_frame(
    adts_hdr(frame_len=fl, crc=true, blocks=4, positions=pos, crc_override?),
    frame_len=fl,
  )
}

///|
async fn adts_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
async test "ADTS 基本帧：两帧一致的 AAC LC 44.1 kHz 立体声——容器 ADTS、一条 aac 轨，时长 / 码率留空" {
  let f = adts_frame(adts_hdr(frame_len=200))
  let data = f + f + Bytes::make(16, b'\x00')
  let report = adts_probe(data)
  assert_eq(report.container.label(), "ADTS")
  let a = wv_audio(report)
  assert_eq(a.id, 1)
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.codec_id, None)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.bit_depth, None)
  assert_eq(a.duration, None)
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  assert_eq(report.tags.length(), 0)
  assert_eq(
    report.to_json_string(indent=0),
    "{\"schema_version\":\"1.6\",\"container\":{\"kind\":\"adts\",\"label\":\"ADTS\"}," +
    "\"file_size\":\{data.length()},\"duration\":null,\"bitrate\":null,\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null,\"tags\":[]," +
    "\"tracks\":[{\"kind\":\"audio\",\"id\":1,\"codec\":\"aac\",\"codec_id\":null,\"title\":null,\"language\":null," +
    "\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":44100,\"bit_depth\":null,\"samples\":null,\"aac_profile\":1,\"samples_per_frame\":1024}],\"chapters\":[]}",
  )
}

///|
async test "ADTS 走公开入口的回归：带 CRC 两帧、普通两帧、MPEG-2 四块、SSR 单声道、ID3 + 尾标都认轨" {
  let h = adts_hdr(frame_len=209, crc=true)
  let f = adts_frame(h, frame_len=209)
  let report = adts_probe(f + f)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 1)
  let plain = adts_frame(adts_hdr(frame_len=200))
  let report = adts_probe(plain + plain + Bytes::make(2000, b'\x00'))
  assert_eq(report.tracks.length(), 1)
  let m2 = adts_frame(
    adts_hdr(frame_len=300, profile=0, sf_idx=0, blocks=4, mpeg2=true),
    frame_len=300,
  )
  let report = adts_probe(m2 + m2)
  assert_eq(report.tracks.length(), 1)
  assert_eq(wv_audio(report).sample_rate, Some(96000))
  let ssr = adts_frame(
    adts_hdr(frame_len=150, profile=2, sf_idx=12, ch=1),
    frame_len=150,
  )
  let report = adts_probe(ssr + ssr)
  assert_eq(report.tracks.length(), 1)
  assert_eq(wv_audio(report).sample_rate, Some(7350))
  let id3 = b"ID3\x03\x00\x00\x00\x00\x00\x22" +
    b"TIT2\x00\x00\x00\x07\x00\x00" +
    b"\x03\xE6\xA0\x87\xE9\xA2\x98" +
    b"TPE1\x00\x00\x00\x07\x00\x00" +
    b"\x00artist"
  let v1 = b"TAG" +
    b"t1" +
    Bytes::make(28, b'\x00') +
    Bytes::make(30, b'\x00') +
    Bytes::make(30, b'\x00') +
    b"2001" +
    Bytes::make(28, b'\x00') +
    b"\x00\x07" +
    b"\xFF"
  let report = adts_probe(id3 + plain + plain + v1)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 1)
  assert_eq(report.tags.length(), 5)
}

///|
async test "ADTS 带 CRC 字段（9 字节头）：只核结构不核值（任意 CRC 值都认，标未验）；MPEG-2 位置；多数据块；ID 位不同不认" {
  let good = adts_frame(adts_hdr(frame_len=209, crc=true), frame_len=209)
  let report = adts_probe(good + good)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("aac"))
  assert_eq(a.codec_id, None)
  assert_eq(a.channels, Some(2))
  // CRC 值不校验：改掉 CRC 字节仍认轨（离线无法核实覆盖范围与算法口径，不按自创校验拒真文件）
  let other = adts_frame(
    adts_hdr(frame_len=209, crc=true, crc_override=0x1234),
    frame_len=209,
  )
  let report = adts_probe(other + good)
  assert_eq(report.tracks.length(), 1)
  // 带 CRC 的帧区间装不下 9 字节头：不认
  let report = adts_probe(good[:8].to_owned() + good)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  // MPEG-2（ID = 1）、4 个数据块、MAIN、96 kHz；声明 300 字节，帧要按 300 造
  let m2 = adts_frame(
    adts_hdr(frame_len=300, profile=0, sf_idx=0, blocks=4, mpeg2=true),
    frame_len=300,
  )
  let report = adts_probe(m2 + m2)
  let a = wv_audio(report)
  assert_eq(a.codec_id, None)
  assert_eq(a.sample_rate, Some(96000))
  // 两帧 MPEG ID 位不同（MPEG-2 → MPEG-4）：不一致，不认轨
  let m4 = adts_frame(
    adts_hdr(frame_len=300, profile=0, sf_idx=0, blocks=4),
    frame_len=300,
  )
  let report = adts_probe(m2 + m4)
  assert_eq(report.tracks.length(), 0)
  // SSR、7350 Hz、单声道
  let ssr = adts_frame(
    adts_hdr(frame_len=150, profile=2, sf_idx=12, ch=1),
    frame_len=150,
  )
  let report = adts_probe(ssr + ssr)
  let a = wv_audio(report)
  assert_eq(a.codec_id, None)
  assert_eq(a.sample_rate, Some(7350))
  assert_eq(a.channels, Some(1))
}

///|
async test "ADTS 帧长等于头长（无数据）不认；无保护多块没有位置表；保护多块 = 7 字节固定头 → 位置表 → 头部 CRC → 各块数据 + 各自 CRC，单块保护只有头部 CRC" {
  // 7 字节头声明帧长 7：没有数据，两帧也不认轨
  let empty = adts_frame(adts_hdr(frame_len=7), frame_len=7)
  let report = adts_probe(empty + empty)
  assert_eq(report.tracks.length(), 0)
  // 带 CRC 的单块：头 9（7 + 头部 CRC），没有每块 CRC；声明 9 没数据不认，10 起认
  let empty9 = adts_frame(adts_hdr(frame_len=9, crc=true), frame_len=9)
  let report = adts_probe(empty9 + empty9)
  assert_eq(report.tracks.length(), 0)
  let one10 = adts_frame(adts_hdr(frame_len=10, crc=true), frame_len=10)
  let report = adts_probe(one10 + one10)
  assert_eq(report.tracks.length(), 1)
  // 无保护 4 块：没有位置表、没有 CRC，帧长 10 < 7 + 4 → 有一块没数据，不认；11 起认
  let u10 = adts_frame(adts_hdr(frame_len=10, blocks=4), frame_len=10)
  let report = adts_probe(u10 + u10)
  assert_eq(report.tracks.length(), 0)
  let u11 = adts_frame(adts_hdr(frame_len=11, blocks=4), frame_len=11)
  let report = adts_probe(u11 + u11)
  assert_eq(report.tracks.length(), 1)
  // 保护 4 块：头区 = 7 + 表 6 + 头 CRC 2 = 15；数据区每块 ≥ 1 字节数据 + 2 字节校验 = 12 → 声明 26 不认，27 起认；
  // 位置相对首个原始块起点：第一块 3（1 数据 + 2 校验）、相邻间距 3、最后一块到尾 3
  let report = adts_probe(adts_prot4(26, [3, 6, 9]) + adts_prot4(26, [3, 6, 9]))
  assert_eq(report.tracks.length(), 0)
  let fit = adts_prot4(27, [3, 6, 9])
  let report = adts_probe(fit + fit)
  assert_eq(report.tracks.length(), 1)
  // 头部 CRC 取极大值 0xFFFF：表在 CRC 之前，照样按表解析、认轨（若把 CRC 当表读就会当成 0xFFFF 拒掉）
  let hot = adts_prot4(27, [3, 6, 9], crc_override=0xFFFF)
  assert_eq(hot[13], b'\xFF')
  assert_eq(hot[14], b'\xFF')
  let report = adts_probe(hot + hot)
  assert_eq(report.tracks.length(), 1)
  // 旧口径（CRC 放在表之前）的帧：表位置读成 CRC 字节 0 → 第一块没数据 → 不认
  let wrong = Bytes::from_array([
      b'\xFF', b'\xF0', b'\x50', b'\x80', b'\x03', b'\x7F', b'\xFF',
    ]) +
    b"\x00\x00" +
    b"\x03\x00\x06\x00\x09\x00" +
    Bytes::make(12, b'\x00')
  let report = adts_probe(wrong + wrong)
  assert_eq(report.tracks.length(), 0)
  // 第一块留不下数据 + 校验（2）、相邻间距不够（3, 4）、最后一块到尾不够（3, 6, 11）、不单调（6, 3, 9）：都不认
  for pos in [[2, 5, 8], [3, 4, 7], [3, 6, 11], [6, 3, 9]] {
    let bad = adts_prot4(27, pos)
    let report = adts_probe(bad + bad)
    assert_eq(report.tracks.length(), 0)
  }
  // 位置表被区间截断（首帧只剩 7 + 3 字节）：头整段读不齐就不认，容器仍按 ADTS；后面接完整帧也不认
  let report = adts_probe(fit[:10].to_owned() + fit)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  let report = adts_probe(fit[:10].to_owned() + fit + fit)
  assert_eq(report.tracks.length(), 0)
  // 声明头区比帧长大（帧长 8 却要 15 字节头）：不认，且不再读表 / CRC（见 SpanGuard 用例）
  let tiny_hdr = adts_prot4(8, [3, 6, 9])
  let report = adts_probe(tiny_hdr + tiny_hdr)
  assert_eq(report.tracks.length(), 0)
}

///|
/// 有效区间外禁止读取的替身：允许文件头两次嗅探和尾标一次（单列），其余读取必须整个落在 [lo, hi) 内
struct SpanGuardReader {
  data : Bytes
  lo : Int64
  hi : Int64
  allow : Array[(Int64, Int32)]
  used_allow : Array[(Int64, Int32)]
  mut hits : Int32
}

///|
impl @moodiainfo.Reader for SpanGuardReader with fn length(
  self : SpanGuardReader,
) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for SpanGuardReader with fn read(
  self : SpanGuardReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let req = (at, len)
  let inside = at >= self.lo && at + len.to_int64() <= self.hi
  let listed = self.allow.contains(req) && !self.used_allow.contains(req)
  if !inside && !listed {
    self.hits = self.hits + 1
    raise @moodiainfo.ReaderError::Io(source="read outside audio span")
  }
  if listed {
    self.used_allow.push(req)
  }
  self.data[at.to_int():(at + len.to_int64()).to_int()].to_owned()
}

///|
pub extend SpanGuardReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
async test "ADTS 有效区间外的第二帧不读：尾标里伪造的帧头不碰；带 ID3 与不带两路；窗口内第二帧照读" {
  let f = adts_frame(adts_hdr(frame_len=200))
  // 128 字节尾标：TAG + 标题 30 + 艺术家 30 + 专辑 30 + 年份 4 + 注释 30 + 流派 255
  let v1 = b"TAG" + b"t1" + Bytes::make(122, b'\x00') + b"\xFF"
  assert_eq(v1.length(), 128)
  // 文件 = 帧 200 + 尾标 128 = 328：第二帧起点 200 落在尾标里（有效区间只有 200），替身会抓到越界读；
  // 头窗口第二次读按文件长截成 328
  let data = f + v1
  let sg = SpanGuardReader::{
    data,
    lo: 0L,
    hi: 200L,
    allow: [(0L, 16), (0L, 328), (200L, 128)],
    used_allow: [],
    hits: 0,
  }
  let report = @moodiainfo.probe(sg)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  assert_eq(sg.hits, 0)
  // 尾标 128 字节在头窗口里（200 + 128 = 328），不经 reader：只用了两次头嗅探
  assert_eq(sg.used_allow.length(), 2)
  // 带 ID3v2 前缀：有效区间 [44, 244)，第二帧起点 244 在尾标里
  let id3 = b"ID3\x03\x00\x00\x00\x00\x00\x22" +
    b"TIT2\x00\x00\x00\x07\x00\x00" +
    b"\x03\xE6\xA0\x87\xE9\xA2\x98" +
    b"TPE1\x00\x00\x00\x07\x00\x00" +
    b"\x00artist"
  let data = id3 + f + v1
  let sg = SpanGuardReader::{
    data,
    lo: 44L,
    hi: 244L,
    allow: [(0L, 16), (0L, 372), (244L, 128)],
    used_allow: [],
    hits: 0,
  }
  let report = @moodiainfo.probe(sg)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  assert_eq(sg.hits, 0)
  assert_eq(report.tags.length(), 3)
  // 对照：两帧都在区间内，第二帧头读在 [200, 209)，替身放行，认轨
  let data = f + f + v1
  let sg = SpanGuardReader::{
    data,
    lo: 0L,
    hi: 400L,
    allow: [(0L, 16), (0L, 512), (400L, 128)],
    used_allow: [],
    hits: 0,
  }
  let report = @moodiainfo.probe(sg)
  assert_eq(report.tracks.length(), 1)
  assert_eq(sg.hits, 0)
  // 声明头区比帧长大（第二帧帧长 8 却要 15 字节头）：读完 7 字节固定头就停，不再读位置表 / CRC——
  // 第二帧头在头窗口外（600），替身只放行 [600, 608)，多读一个字节都会抛
  let f600 = adts_frame(adts_hdr(frame_len=600), frame_len=600)
  let bad8 = Bytes::from_array([
      b'\xFF', b'\xF0', b'\x50', b'\x80', b'\x00', b'\x4F', b'\xFF',
    ]) +
    Bytes::make(1, b'\x00')
  let data = f600 + bad8 + Bytes::make(100, b'\x00')
  let sg = SpanGuardReader::{
    data,
    lo: 600L,
    hi: 608L,
    allow: [(0L, 16), (0L, 512), (580L, 128)],
    used_allow: [],
    hits: 0,
  }
  let report = @moodiainfo.probe(sg)
  assert_eq(sg.hits, 0)
  assert_eq(report.tracks.length(), 0)
  // 自证替身：直接在区间外读会抛
  let sg = SpanGuardReader::{
    data,
    lo: 0L,
    hi: 400L,
    allow: [],
    used_allow: [],
    hits: 0,
  }
  try sg.read(at=500L, len=4) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="read outside audio span")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("区间外应抛")
  }
}

///|
async test "ADTS 采样率表 13 项；声道配置 7 = 8 声道、0 = 未知（PCE 在码流里，不读）" {
  let rates : Array[Int64] = [
    96000L, 88200L, 64000L, 48000L, 44100L, 32000L, 24000L, 22050L, 16000L, 12000L,
    11025L, 8000L, 7350L,
  ]
  for i, want in rates {
    let idx = i.to_int()
    let f = adts_frame(adts_hdr(sf_idx=idx))
    let report = adts_probe(f + f)
    let a = wv_audio(report)
    assert_eq(a.sample_rate, Some(want.to_int()))
  }
  let eight = adts_frame(adts_hdr(ch=7))
  assert_eq(wv_audio(adts_probe(eight + eight)).channels, Some(8))
  let pce = adts_frame(adts_hdr(ch=0))
  let report = adts_probe(pce + pce)
  assert_eq(report.tracks.length(), 1)
  assert_eq(wv_audio(report).channels, None)
}

///|
async test "ADTS 保留值与坏头：profile 3、采样率索引 13..15、帧长 < 头、帧长超限、同步字不对、层位非 00——都不认 ADTS 轨" {
  let bads : Array[Bytes] = [
    adts_hdr(profile=3),
    adts_hdr(sf_idx=13),
    adts_hdr(sf_idx=15),
    adts_hdr(frame_len=6),
    adts_hdr(frame_len=8193),
    adts_hdr(crc=true, frame_len=8), // 9 字节头却声明 8
  ]
  for h in bads {
    let f = adts_frame(h, frame_len=h.length() + 50)
    let report = adts_probe(f + f)
    assert_eq(report.container.label(), "ADTS")
    assert_eq(report.tracks.length(), 0)
  }
  // 同步字不对：连容器都不是 ADTS
  let notsync = b"\xFE\xF1\x50\x80\x00\x1F\xFC" + Bytes::make(193, b'\x00')
  let report = adts_probe(notsync + notsync)
  assert_false(report.container.label() == "ADTS")
  // 层位 10 = MP2 形状：走 MPEG 音频（MP2），不是 ADTS；Layer II 索引 9 = 160 kbps，帧长 522
  let mp2 = b"\xFF\xF5\x90\x40" + Bytes::make(518, b'\x00')
  let report = adts_probe(mp2 + mp2)
  assert_eq(report.container.label(), "MP3")
  assert_eq(wv_audio(report).codec, Some("mp2"))
}

///|
async test "ADTS 截断与两帧一致：只给头 / 第二帧头不足 / 第二帧参数不同——不认轨；首帧不完整也不认" {
  let f = adts_frame(adts_hdr(frame_len=200))
  // 只有一个头
  let report = adts_probe(adts_hdr())
  assert_eq(report.tracks.length(), 0)
  // 第二帧只剩 3 字节
  let report = adts_probe(f + b"\xFF\xF1\x50")
  assert_eq(report.tracks.length(), 0)
  // 首帧只给 100 字节（声明 200）：不认
  let report = adts_probe(f[:100].to_owned() + f)
  assert_eq(report.tracks.length(), 0)
  // 第二帧采样率不同：不一致
  let other = adts_frame(adts_hdr(sf_idx=3))
  let report = adts_probe(f + other)
  assert_eq(report.tracks.length(), 0)
  // 第二帧声道不同：不一致
  let report = adts_probe(f + adts_frame(adts_hdr(ch=1)))
  assert_eq(report.tracks.length(), 0)
  // 第二帧帧长不同（VBR）：仍一致
  let report = adts_probe(
    f + adts_frame(adts_hdr(frame_len=180), frame_len=180),
  )
  assert_eq(wv_audio(report).channels, Some(2))
  // 帧长不同但第二帧越界：不认
  let report = adts_probe(f + adts_hdr(frame_len=5000)[:7].to_owned())
  assert_eq(report.tracks.length(), 0)
}

///|
async test "ID3v2 前缀 + ADTS：嗅探给了 MP3，但音频起点是 ADTS 形状——容器按 ADTS 报，标签照收；尾标独立" {
  // ID3v2.3：两帧各 17 字节，标签体 34
  let id3 = b"ID3\x03\x00\x00\x00\x00\x00\x22" +
    b"TIT2\x00\x00\x00\x07\x00\x00" +
    b"\x03\xE6\xA0\x87\xE9\xA2\x98" +
    b"TPE1\x00\x00\x00\x07\x00\x00" +
    b"\x00artist"
  let f = adts_frame(adts_hdr(frame_len=200))
  let v1 = b"TAG" +
    b"t1" +
    Bytes::make(28, b'\x00') +
    Bytes::make(30, b'\x00') +
    Bytes::make(30, b'\x00') +
    b"2001" +
    Bytes::make(28, b'\x00') +
    b"\x00\x07" +
    b"\xFF"
  let data = id3 + f + f + v1
  let report = adts_probe(data)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(wv_audio(report).codec, Some("aac"))
  assert_eq(wv_audio(report).sample_rate, Some(44100))
  assert_eq(wv_tags(report), [
    ("TIT2", "标题"),
    ("TPE1", "artist"),
    ("ID3v1.TITLE", "t1"),
    ("ID3v1.YEAR", "2001"),
    ("ID3v1.TRACK", "7"),
  ])
  // 第二帧落在尾标里：不算
  let data = id3 + f[:150].to_owned() + v1
  let report = adts_probe(data)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  assert_eq(wv_tags(report).length(), 5)
  // ID3 后不是 ADTS 也不是 MP3：容器仍按嗅探（MP3），无轨
  let report = adts_probe(id3 + b"\x00\x01\x02\x03" + Bytes::make(16, b'\x00'))
  assert_eq(report.container.label(), "MP3")
  assert_eq(report.tracks.length(), 0)
}

///|
async test "ADTS 有界帧链：帧长合计正好铺满有效区间的完整一致链才给源时长（块数 × 1024 采样）和轨码率；截断 / 参数变化 / 超上限 / 单帧 / 尾部不明都不给，不按一帧外推" {
  let f = adts_frame(adts_hdr(frame_len=200))
  // 3 帧正好铺满：3072 采样 / 44100，轨码率 = 600 字节 × 8 ÷ 时长；总时长同；播放时长无信令留空
  let report = adts_probe(f + f + f)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 3072, timescale: 44100, }))
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, Some(600L * 8L * 44100L / 3072L))
  assert_eq(report.duration, Some({ units: 3072, timescale: 44100, }))
  assert_eq(report.bitrate, Some(600L * 8L * 44100L / 3072L))
  // 尾部多 10 字节不明数据：链铺不满，有轨（两帧一致）但时长 / 码率留空
  let report = adts_probe(f + f + f + Bytes::make(10, b'\x00'))
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  // 最后一帧截断（150 / 200）：不猜
  let report = adts_probe(f + f + f[:150].to_owned())
  assert_eq(wv_audio(report).channels, Some(2))
  assert_eq(wv_audio(report).duration, None)
  // 第三帧采样率变了（参数变化）：链断在第三帧，有轨无时长
  let report = adts_probe(f + f + adts_frame(adts_hdr(sf_idx=3)))
  assert_eq(wv_audio(report).duration, None)
  // 第三帧 ID 位不同：同上
  let report = adts_probe(f + f + adts_frame(adts_hdr(mpeg2=true)))
  assert_eq(wv_audio(report).duration, None)
  // 单帧铺满整个文件：两帧一致的口径不够，不认轨、不给时长（不按一帧外推）
  let report = adts_probe(f)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.duration, None)
  // 两帧都是 2 块：采样 = 2 帧 × 2 块 × 1024
  let mb = adts_frame(adts_hdr(frame_len=40, blocks=2), frame_len=40)
  let report = adts_probe(mb + mb)
  assert_eq(wv_audio(report).duration, Some({ units: 4096, timescale: 44100, }))
  // SSR 的每块采样数依据未核实：有轨，不给时长
  let ssr = adts_frame(adts_hdr(frame_len=40, profile=2), frame_len=40)
  let report = adts_probe(ssr + ssr)
  assert_eq(report.tracks.length(), 1)
  assert_eq(wv_audio(report).duration, None)
  // 上限边界：64 帧正好铺满 → 给；65 帧 → 走到上限还没铺满 → 不给
  let cap_frames = 64
  let mut data : Bytes = b""
  for _ in 0..<cap_frames {
    data = data + f
  }
  let report = adts_probe(data)
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 65536, timescale: 44100, }),
  )
  let report = adts_probe(data + f)
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).channels, Some(2))
  // ID3 前缀 + 尾标：链按去掉标签的区间铺满
  let id3 = b"ID3\x03\x00\x00\x00\x00\x00\x22" +
    b"TIT2\x00\x00\x00\x07\x00\x00" +
    b"\x03\xE6\xA0\x87\xE9\xA2\x98" +
    b"TPE1\x00\x00\x00\x07\x00\x00" +
    b"\x00artist"
  let v1 = b"TAG" + b"t1" + Bytes::make(122, b'\x00') + b"\xFF"
  let report = adts_probe(id3 + f + f + f + v1)
  assert_eq(report.container.label(), "ADTS")
  assert_eq(wv_audio(report).duration, Some({ units: 3072, timescale: 44100, }))
  assert_eq(report.duration, Some({ units: 3072, timescale: 44100, }))
  assert_eq(wv_tags(report).length(), 3)
  // 跨帧边界：第二帧起点比声明帧长短 1 字节（帧头落在载荷中间）：链断，不认轨
  let shifted = f + f[1:].to_owned()
  let report = adts_probe(shifted)
  assert_eq(report.tracks.length(), 0)
}

///|
async test "ADTS 读量有界：头窗口 + 尾标，不扫载荷；>4 GiB 虚拟文件也只读这几处" {
  let f = adts_frame(adts_hdr(frame_len=4000), frame_len=4000)
  let data = f + f + Bytes::make(1000000, b'\x00')
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(wv_audio(report).channels, Some(2))
  // 头窗口 528 + 第二帧头 7（帧长 4000 超出头窗口；无 CRC 只读 7）+ 第三帧头 7（读到全零不是帧头，链断）+
  // 尾标 128（这里没有 TAG，但 128 字节照读）；载荷一字节没读
  assert_eq(cr.bytes, 528L + 7L + 7L + 128L)
  assert_true(cr.max_len <= 512)
  assert_eq(wv_audio(report).duration, None)
  let gib4 = 4294967296L
  let total = gib4 + 128L
  let vr = vr_sparse(length=total, chunks=[
    (0L, f + f),
    (total - 128L, b"TAGbig" + Bytes::make(121, b'\x00') + b"\xFF"),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  assert_eq(wv_audio(report).sample_rate, Some(44100))
  assert_eq(wv_tags(report), [("ID3v1.TITLE", "big")])
  // 头 528 + 第二帧头 7 + 第三帧头 7（链断）+ 尾标 128；4 GiB 的载荷空洞一字节没读
  assert_eq(vr.bytes, 528L + 7L + 7L + 128L)
  assert_true(vr.reads <= 5)
}

///|
async test "ADTS 帧链读量：只按帧长跳读帧头，窗口外每帧 7 字节；走满上限（64 帧）就停，第 65 帧不读" {
  let f = adts_frame(adts_hdr(frame_len=200))
  // 10 帧 = 2000 字节：头窗口 512 覆盖前 3 个帧头（0 / 200 / 400），第 4–10 帧头经 reader 各 7 字节；尾标 128
  let mut data : Bytes = b""
  for _ in 0..<10 {
    data = data + f
  }
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 10240, timescale: 44100, }),
  )
  assert_eq(cr.bytes, 528L + 7L * 7L + 128L)
  assert_eq(cr.max_len, 512)
  // 65 帧 = 13000 字节：前 64 帧走满上限（第 4–64 帧头经 reader：61 × 7），第 65 帧头不读；链没铺满 → 无时长
  let mut data : Bytes = b""
  for _ in 0..<65 {
    data = data + f
  }
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(wv_audio(report).duration, None)
  assert_eq(cr.bytes, 528L + 7L * 61L + 128L)
}

///|
async test "ADTS I/O 错误原样透传；短读不崩" {
  let f = adts_frame(adts_hdr(frame_len=200))
  // 文件要超过头窗口：尾标（独立事实）在读尾时经 reader 第 3 次读，让它抛 I/O
  let data = f + f + Bytes::make(2000, b'\x00')
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  // 短读（每次只给 20 字节）：头窗口读不全，容器照认、无轨
  let vr = vr_short(data, 20)
  let report = @moodiainfo.probe(vr)
  assert_eq(report.container.label(), "ADTS")
}

///|
async test "ADTS 不影响既有格式：WAV / FLAC / MP3 回归" {
  let wav = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  assert_eq(wv_audio(adts_probe(wav)).codec, Some("pcm_s16le"))
  let flac = b"fLaC" +
    b"\x80\x00\x00\x22" +
    b"\x10\x00\x10\x00\x00\x00\x00\x00\x00\x00\x0B\xB8\x02\xF0\x00\x02\x32\x80" +
    Bytes::make(16, b'\x00')
  assert_eq(wv_audio(adts_probe(flac)).codec, Some("flac"))
  let mp3 = b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00') +
    b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00')
  let report = adts_probe(mp3)
  assert_eq(report.container.label(), "MP3")
  assert_eq(wv_audio(report).codec, Some("mp3"))
}
