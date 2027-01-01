///|
// MP3 / ID3 的黑盒测试：合成内存夹具和虚拟 reader 走公开的 probe 入口，不碰文件系统、不读样本。
// 覆盖：MPEG 帧头（版本 / 层 / 码率 / 采样率 / 帧长）、CBR/VBR 区分（Info / Xing / VBRI 索引）、
// 时长只由索引证出、无索引留空、随机同步字 / 保留值 / 截断不误识、ID3v2.3 / v2.4 文本帧四种字符集、
// 多值、COMM / TXXX、扩展头、footer、全局与帧级反同步、压缩加密帧跳过、封面不读体、ID3v1、
// 读取有界与 >4 GiB 虚拟文件、WAV / FLAC 回归。夹具复用 wav_test.mbt 的小端整数和「取唯一音频轨」助手。

///|
/// 32 位大端
fn mp3_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_int().to_byte(),
    ((v >> 16) & 0xFF).to_int().to_byte(),
    ((v >> 8) & 0xFF).to_int().to_byte(),
    (v & 0xFF).to_int().to_byte(),
  ])
}

///|
/// 16 位大端
fn mp3_be16(v : Int32) -> Bytes {
  Bytes::from_array([((v >> 8) & 0xFF).to_byte(), (v & 0xFF).to_byte()])
}

///|
/// ID3 syncsafe 32 位（每字节 ≤ 0x7F）
fn mp3_syncsafe(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 21) & 0x7F).to_int().to_byte(),
    ((v >> 14) & 0x7F).to_int().to_byte(),
    ((v >> 7) & 0x7F).to_int().to_byte(),
    (v & 0x7F).to_int().to_byte(),
  ])
}

///|
/// MPEG 音频帧头 4 字节：版本 1 / 2 / 25（MPEG1 / MPEG2 / MPEG2.5）、层 3 / 2 / 1、码率索引（1..14）、
/// 采样率索引（0..2）、填充、是否单声道；保护位 1 = 无 CRC，original=1，emphasis 0
fn mp3_header(
  version~ : Int32 = 1,
  layer~ : Int32 = 3,
  br_idx~ : Int32 = 9,
  sr_idx~ : Int32 = 0,
  pad~ : Int32 = 0,
  mono~ : Bool = false,
  raw_second~ : Int32? = None,
) -> Bytes {
  let vb = match version {
    1 => 3
    2 => 2
    _ => 0
  }
  let lb = match layer {
    1 => 3
    2 => 2
    _ => 1
  }
  let b1 = match raw_second {
    Some(v) => v
    None => 0xE0 | (vb << 3) | (lb << 1) | 1
  }
  let b2 = (br_idx << 4) | (sr_idx << 2) | (pad << 1)
  let b3 = (if mono { 0xC0 } else { 0 }) | 0x40
  Bytes::from_array([b'\xFF', b1.to_byte(), b2.to_byte(), b3.to_byte()])
}

///|
/// MPEG1 Layer III 128 kbps 44.1 kHz 的帧长：144 × 128000 ÷ 44100 = 417
fn mp3_frame_len_128() -> Int64 {
  417L
}

///|
/// Xing / Info 索引体：标签 + flags + 帧数 + 字节数（+ 100 字节 TOC）
fn mp3_xing(
  tag~ : Bytes = b"Xing",
  frames~ : Int64,
  bytes~ : Int64,
  toc~ : Bool = false,
) -> Bytes {
  let flags = if toc { 7L } else { 3L }
  tag +
  mp3_be32(flags) +
  mp3_be32(frames) +
  mp3_be32(bytes) +
  (if toc { Bytes::make(100, b'\x00') } else { b"" })
}

///|
/// VBRI 索引体（放在帧起点 +32）：标签 + 版本 1 + delay + quality + 字节数 + 帧数
fn mp3_vbri(frames~ : Int64, bytes~ : Int64, version~ : Int32 = 1) -> Bytes {
  b"VBRI" +
  mp3_be16(version) +
  mp3_be16(0) +
  mp3_be16(0) +
  mp3_be32(bytes) +
  mp3_be32(frames)
}

///|
/// 一帧 417 字节的 MPEG1 Layer III 128k/44.1k：头 + 零，`xing` 放在边信息后（立体声 36），
/// `vbri` 放在帧起点 +36（4 字节帧头 + 32，按 Fraunhofer / FFmpeg mp3dec.c 的 `4 + 32` 口径，与实现常量分开写）
fn mp3_frame(
  xing~ : Bytes = b"",
  vbri~ : Bytes = b"",
  mono~ : Bool = false,
) -> Bytes {
  let mut body = Bytes::make(mp3_frame_len_128().to_int(), b'\x00')
  body = mp3_header(mono~) + body[4:].to_owned()
  if xing.length() > 0 {
    let at = if mono { 21 } else { 36 }
    body = body[:at].to_owned() + xing + body[at + xing.length():].to_owned()
  }
  if vbri.length() > 0 {
    body = body[:36].to_owned() + vbri + body[36 + vbri.length():].to_owned()
  }
  body
}

///|
/// 连续 `frames` 帧 CBR 流：第一帧用 `first`（带索引），其余是「头 + 零」的同长帧
fn mp3_stream(first : Bytes, frames~ : Int64) -> Bytes {
  let mut out = first
  let plain = mp3_header() +
    Bytes::make(mp3_frame_len_128().to_int() - 4, b'\x00')
  let mut n = 1L
  while n < frames {
    out = out + plain
    n = n + 1
  }
  out
}

///|
/// ID3v2 标签：ID3 + 主版本 + 修订 0 + flags + syncsafe(size)；`body` 已含扩展头和帧
fn mp3_id3v2(
  major~ : Int32 = 3,
  body~ : Bytes,
  unsync~ : Bool = false,
  footer~ : Bool = false,
  ext_header~ : Bool = false,
  size_override? : Int64,
) -> Bytes {
  let flags = (if unsync { 0x80 } else { 0 }) |
    (if footer { 0x10 } else { 0 }) |
    (if ext_header { 0x40 } else { 0 })
  b"ID3" +
  Bytes::from_array([major.to_byte(), b'\x00', flags.to_byte()]) +
  mp3_syncsafe(size_override.unwrap_or(body.length().to_int64())) +
  body
}

///|
/// 一个 ID3v2.3 / v2.4 帧：ID(4) + 大小（v2.3 普通大端 / v2.4 syncsafe）+ flags(2) + 体
fn mp3_id3_frame(
  id : Bytes,
  body : Bytes,
  major~ : Int32 = 3,
  flags~ : Int32 = 0,
  size_override? : Int64,
) -> Bytes {
  let n = size_override.unwrap_or(body.length().to_int64())
  id +
  (if major == 3 { mp3_be32(n) } else { mp3_syncsafe(n) }) +
  mp3_be16(flags) +
  body
}

///|
/// 文本帧体：字符集 + 原文
fn mp3_text(enc~ : Int32, text : Bytes) -> Bytes {
  Bytes::from_array([enc.to_byte()]) + text
}

///|
/// 反同步：每个 FF 后面补一个 00
fn mp3_unsync(data : Bytes) -> Bytes {
  let out : Array[Byte] = []
  for b in data {
    out.push(b)
    if b == b'\xFF' {
      out.push(b'\x00')
    }
  }
  Bytes::from_array(out)
}

///|
/// ID3v1 尾标 128 字节
fn mp3_id3v1(
  title~ : Bytes = b"",
  artist~ : Bytes = b"",
  album~ : Bytes = b"",
  year~ : Bytes = b"",
  comment~ : Bytes = b"",
  track? : Int32,
  genre~ : Int32 = 255,
) -> Bytes {
  let pad = fn(s : Bytes, n : Int32) {
    s + Bytes::make(n - s.length(), b'\x00')
  }
  let (c28, tail) = match track {
    Some(t) => (pad(comment, 28), Bytes::from_array([b'\x00', t.to_byte()]))
    None => (pad(comment, 30), b"")
  }
  b"TAG" +
  pad(title, 30) +
  pad(artist, 30) +
  pad(album, 30) +
  pad(year, 4) +
  c28 +
  tail +
  Bytes::from_array([genre.to_byte()])
}

///|
async fn mp3_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
async test "MP3 CBR 带 Info 索引：索引帧数 / 字节数与音频区间自洽，时长和码率由索引证出" {
  // 100 帧 × 417 字节 = 41700：索引字节数恰好等于音频区间，帧数能装下
  let info = mp3_xing(tag=b"Info", frames=100L, bytes=41700L)
  let data = mp3_stream(mp3_frame(xing=info), frames=100L)
  let report = mp3_probe(data)
  assert_eq(report.container.label(), "MP3")
  assert_eq(data.length(), 41700)
  let a = wv_audio(report)
  assert_eq(a.id, 1)
  assert_eq(a.codec, Some("mp3"))
  assert_eq(a.codec_id, None)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.bit_depth, None)
  assert_eq(a.duration, Some({ units: 115200, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 115200, timescale: 44100, }))
  // 1.4 码率：Info 索引 = CBR 带 → 首帧头声明码率（不是索引字节 ÷ 时长的 127706）；容器码率 = 轨码率
  assert_eq(a.bitrate, Some(128000L))
  assert_eq(report.bitrate, Some(128000L))
  assert_eq(report.duration, Some({ units: 115200, timescale: 44100, }))
  // 1.4：单轨带索引 → 容器码率 = 轨码率（声明值），不再按整文件 × 8 ÷ 时长
  assert_eq(report.bitrate, Some(128000L))
  assert_eq(report.tags.length(), 0)
  assert_eq(report.tracks.length(), 1)
  assert_eq(
    report.to_json_string(indent=0),
    "{\"schema_version\":\"1.4\",\"container\":{\"kind\":\"mpeg_audio\",\"label\":\"MP3\"}," +
    "\"file_size\":\{data.length()}," +
    "\"duration\":{\"units\":115200,\"timescale\":44100},\"bitrate\":128000," +
    "\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null," +
    "\"tags\":[],\"tracks\":[{\"kind\":\"audio\",\"id\":1,\"codec\":\"mp3\",\"codec_id\":null,\"title\":null,\"language\":null," +
    "\"duration\":{\"units\":115200,\"timescale\":44100},\"playback_duration\":{\"units\":115200,\"timescale\":44100}," +
    "\"bitrate\":128000,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":44100,\"bit_depth\":null,\"samples\":115200,\"mp3_version\":1,\"mp3_layer\":3,\"samples_per_frame\":1152,\"bitrate_mode\":\"cbr\"}],\"chapters\":[],\"bitrate_mode\":\"cbr\"}",
  )
}

///|
async test "矛盾索引不采信：593 字节文件里的 Info 100 帧 / 41700 字节——有轨（第二帧一致）；索引不用，帧链正好收完时按链给时长 / 码率，收不完留空；各种越界 / 截断 / 错位同" {
  // 真实首败（M/验证记录/25）：ID3 44 + 帧 417 + 第二帧头 4 + ID3v1 128 = 593，音频区间只有 421 字节
  let info = mp3_xing(tag=b"Info", frames=100L, bytes=41700L)
  let v2 = mp3_id3v2(
    major=3,
    body=mp3_id3_frame(b"TIT2", mp3_text(enc=3, b"\xE6\xA0\x87\xE9\xA2\x98")) +
      mp3_id3_frame(b"TPE1", mp3_text(enc=0, b"artist")),
  )
  let data = v2 +
    mp3_frame(xing=info) +
    mp3_header() +
    mp3_id3v1(title=b"title1", track=7, genre=17)
  assert_eq(data.length(), 593)
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.duration, None)
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // 独立标签照收
  assert_eq(wv_tags(report), [
    ("TIT2", "标题"),
    ("TPE1", "artist"),
    ("ID3v1.TITLE", "title1"),
    ("ID3v1.TRACK", "7"),
    ("ID3v1.GENRE", "17"),
  ])
  // 字节数超出音频区间（无 v1）
  let big = mp3_xing(frames=100L, bytes=41700L)
  let report = mp3_probe(
    mp3_frame(xing=big) + mp3_header() + Bytes::make(16, b'\x00'),
  )
  assert_eq(wv_audio(report).duration, None)
  assert_eq(wv_audio(report).bitrate, None)
  // 只给帧数不给字节数：帧数装不进区间（100 × 最小帧长 104 = 10400 > 437）
  let frames_only = mp3_xing(frames=100L, bytes=0L)
  let report = mp3_probe(
    mp3_frame(xing=frames_only) + mp3_header() + Bytes::make(16, b'\x00'),
  )
  assert_eq(wv_audio(report).duration, None)
  // 帧数与字节数互相矛盾：100 帧至少 10400 字节，却只说 2000（文件够大也不认）
  let contradiction = mp3_xing(frames=100L, bytes=2000L)
  let report = mp3_probe(mp3_stream(mp3_frame(xing=contradiction), frames=100L))
  // 索引不采信 → 无索引口径：有界帧链正好收完 100 帧 → 时长 100 × 1152、码率 = 帧头声明（全部帧同一码率索引）
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 115200, timescale: 44100, }),
  )
  assert_eq(wv_audio(report).bitrate, Some(128000L))
  // 字节数大于帧数能装下的上限：2 帧最多 2090，却说 4000（文件够大也不认）
  let too_many_bytes = mp3_xing(frames=2L, bytes=4000L)
  let report = mp3_probe(mp3_stream(mp3_frame(xing=too_many_bytes), frames=10L))
  // 索引不采信 → 帧链正好收完 10 帧
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 11520, timescale: 44100, }),
  )
  // Layer II 帧里没有 Xing 索引这回事：不认
  let l2 = mp3_header(layer=2) +
    Bytes::make(32, b'\x00') +
    mp3_xing(frames=100L, bytes=52200L) +
    Bytes::make(522 - 4 - 32 - 16, b'\x00')
  let report = mp3_probe(l2 + l2)
  assert_eq(wv_audio(report).codec, Some("mp2"))
  // Layer II 没有 Xing 索引这回事 → 无索引口径：帧链正好收完 2 帧（Layer II 每帧 1152 采样）、码率 = 帧头声明 160000
  assert_eq(wv_audio(report).duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(wv_audio(report).bitrate, Some(160000L))
  // VBRI 放在帧起点 +32（旧错位）：找不到索引
  let misplaced = mp3_header() +
    Bytes::make(28, b'\x00') +
    mp3_vbri(frames=100L, bytes=41700L) +
    Bytes::make(417 - 4 - 28 - 18, b'\x00')
  let report = mp3_probe(mp3_stream(misplaced, frames=100L))
  // VBRI 错位找不到索引 → 帧链正好收完 100 帧
  assert_eq(
    wv_audio(report).duration,
    Some({ units: 115200, timescale: 44100, }),
  )
  // 第二帧采样率不同：不一致；没有可信索引就不认轨
  let report = mp3_probe(
    mp3_frame() + mp3_header(sr_idx=1) + Bytes::make(16, b'\x00'),
  )
  assert_eq(report.tracks.length(), 0)
  // 第二帧码率不同（VBR）：仍一致
  let report = mp3_probe(
    mp3_frame() + mp3_header(br_idx=5) + Bytes::make(16, b'\x00'),
  )
  assert_eq(wv_audio(report).channels, Some(2))
}

///|
async test "MP3 VBR 带 Xing 索引（含 TOC）；VBRI 索引在帧起点 +36；单声道 Xing 位置不同；索引窗口不越首帧" {
  // 200 帧 × 417 = 83400
  let xing = mp3_xing(frames=200L, bytes=83400L, toc=true)
  let data = mp3_stream(mp3_frame(xing~), frames=200L)
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 230400, timescale: 44100, }))
  // 1.4 码率（Xing = VBR）：音频帧字节（索引字节数 − 索引帧 417）× 8 ÷ 源时长，四舍五入 = 127068
  assert_eq(a.bitrate, Some(127068L))
  assert_eq(report.bitrate, Some(127068L))
  // VBRI：300 帧 × 417 = 125100
  let vbri = mp3_vbri(frames=300L, bytes=125100L)
  let data = mp3_stream(mp3_frame(vbri~), frames=300L)
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 345600, timescale: 44100, }))
  // 1.4：VBRI = VBR → (125100 − 417) × 8 × 44100 ÷ 345600 四舍五入 = 127281
  assert_eq(a.bitrate, Some(127281L))
  // 单声道：边信息 17 字节，Xing 在 21；50 帧 × 417 = 20850
  let data = mp3_stream(
    mp3_frame(xing=mp3_xing(frames=50L, bytes=20850L), mono=true),
    frames=50L,
  )
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.channels, Some(1))
  assert_eq(a.duration, Some({ units: 57600, timescale: 44100, }))
  assert_eq(a.bitrate, Some(125152L)) // 1.4：VBR 公式（20850 − 417）
  // 索引窗口不越过首帧：第二帧里放一个「Xing」不算首帧索引
  let second_xing = mp3_header() +
    Bytes::make(32, b'\x00') +
    mp3_xing(frames=100L, bytes=41700L) +
    Bytes::make(417 - 4 - 32 - 16, b'\x00')
  let report = mp3_probe(mp3_frame() + second_xing + second_xing)
  // 索引不采信 → 帧链正好收完 3 帧 → 时长 3 × 1152、码率 = 帧头声明
  assert_eq(wv_audio(report).duration, Some({ units: 3456, timescale: 44100, }))
  assert_eq(wv_audio(report).bitrate, Some(128000L))
}

///|
async test "MP3 无索引的裸 CBR：两帧一致有轨，时长 / 码率留空（不拿首帧推整段）；MPEG2 / Layer II 编码名" {
  let data = mp3_frame() + mp3_frame() + Bytes::make(16, b'\x00')
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("mp3"))
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.duration, None)
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // MPEG2 Layer III：64 kbps（索引 8）24000 Hz（索引 1）：帧长 72 × 64000 ÷ 24000 = 192，每帧 576 采样
  let h = mp3_header(version=2, br_idx=8, sr_idx=1)
  let f = h + Bytes::make(188, b'\x00')
  let report = mp3_probe(f + f + Bytes::make(8, b'\x00'))
  assert_eq(report.container.label(), "MP3")
  assert_eq(report.tracks.length(), 1)
  let a = wv_audio(report)
  assert_eq(a.sample_rate, Some(24000))
  assert_eq(a.duration, None)
  // MPEG1 Layer II：帧头仍是 MPEG 音频帧，编码名 mp2；码率索引 9 在 Layer II 表里是 160 kbps，
  // 帧长 144 × 160000 ÷ 44100 = 522
  let h = mp3_header(layer=2)
  let f = h + Bytes::make(518, b'\x00')
  let report = mp3_probe(f + f + Bytes::make(8, b'\x00'))
  assert_eq(report.container.label(), "MP3")
  assert_eq(report.tracks.length(), 1)
  assert_eq(wv_audio(report).codec, Some("mp2"))
}

///|
async test "ID3v2.3 文本帧：ISO-8859-1 / UTF-16 BOM LE+BE / UTF-16BE / UTF-8、COMM、TXXX、顺序保留；APIC 不读体" {
  let frames = mp3_id3_frame(b"TPE1", mp3_text(enc=0, b"caf\xE9 artist")) +
    mp3_id3_frame(b"TIT2", mp3_text(enc=1, b"\xFF\xFE\x61\x00\x62\x00")) +
    mp3_id3_frame(b"TALB", mp3_text(enc=1, b"\xFE\xFF\x00\x63\x00\x64")) +
    mp3_id3_frame(b"TCON", mp3_text(enc=2, b"\x00\x65\x00\x66")) +
    mp3_id3_frame(
      b"TENC",
      mp3_text(enc=3, b"\xE4\xBD\xA0\xE5\xA5\xBD\xE7\x89\x88\x00junk"),
    ) +
    mp3_id3_frame(b"COMM", b"\x00eng\x00Hello\x00world") +
    mp3_id3_frame(b"TXXX", b"\x00MusicBrainz Album Id\x00abc-123") +
    mp3_id3_frame(b"TYER", mp3_text(enc=0, b"red\x1b[31m")) +
    // 封面：体 2000 字节，不该读
    mp3_id3_frame(b"APIC", Bytes::make(2000, b'\x33'))
  let data = mp3_id3v2(major=3, body=frames) +
    mp3_frame() +
    mp3_header() +
    Bytes::make(16, b'\x00')
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(report.container.label(), "MP3")
  assert_eq(wv_audio(report).channels, Some(2))
  assert_eq(wv_tags(report), [
    ("TPE1", "café artist"),
    ("TIT2", "ab"),
    ("TALB", "cd"),
    ("TCON", "ef"),
    ("TENC", "你好版"),
    ("COMM", "Hello"),
    ("TXXX:MusicBrainz Album Id", "abc-123"),
    ("TYER", "red?[31m"),
  ])
  // 文件头 528 + 窗口外读的文本帧体 + 帧头 + 第二帧头；封面体（2000）没读
  assert_true(cr.bytes < 528L + 2600L)
  assert_true(cr.max_len <= 512)
}

///|
async test "ID3v2.4：多值、扩展头、footer、帧级反同步、压缩 / 加密帧跳过；多值同键按顺序都留" {
  let ext = mp3_syncsafe(6L) + Bytes::make(2, b'\x00') // v2.4 扩展头尺寸含自身
  // 多值：UTF-8 用 0 分隔；UTF-16 用 0000 分隔
  let frames = mp3_id3_frame(b"TPE1", mp3_text(enc=3, b"a\x00b"), major=4) +
    mp3_id3_frame(
      b"TPE1",
      mp3_text(enc=1, b"\xFF\xFE\x31\x00\x00\x00\x32\x00"),
      major=4,
    ) +
    // 帧级反同步：逻辑体 01 FE FF 00 FF 00 62（BE：ÿ = 00 FF，b = 00 62），存储时每个 FF 后插 00
    mp3_id3_frame(
      b"TIT2",
      b"\x01\xFE\xFF\x00\x00\xFF\x00\x00\x62",
      major=4,
      flags=0x02,
    ) +
    mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"compressed"), major=4, flags=0x08) +
    mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"encrypted"), major=4, flags=0x04) +
    mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"grouped"), major=4, flags=0x40) +
    mp3_id3_frame(
      b"TALB",
      mp3_text(enc=3, b"\xE4\xb8\x93\xe8\xbe\x91\x00second"),
    )
  let body = ext + frames
  let data = mp3_id3v2(major=4, body~, footer=true, ext_header=true) +
    Bytes::make(10, b'\x00') +
    mp3_frame() +
    mp3_header() +
    Bytes::make(16, b'\x00')
  let report = mp3_probe(data)
  assert_eq(report.container.label(), "MP3")
  assert_eq(wv_audio(report).channels, Some(2))
  assert_eq(wv_tags(report), [
    ("TPE1", "a"),
    ("TPE1", "b"),
    ("TPE1", "1"),
    ("TPE1", "2"),
    ("TIT2", "ÿb"),
    ("TALB", "专辑"),
    ("TALB", "second"),
  ])
}

///|
async test "ID3 边界：v2.4 数据长度指示（体首 4 字节跳过）、v2.3 分组帧跳过、footer / 扩展头不当文本、头尾不当帧" {
  // v2.4 数据长度指示：flags2 bit0，体首是 4 字节 syncsafe 长度，文本从第 5 字节起
  let dli = mp3_id3_frame(
      b"TIT2",
      b"\x00\x00\x00\x05" + mp3_text(enc=0, b"song"),
      major=4,
      flags=0x01,
    ) +
    mp3_id3_frame(b"TPE1", mp3_text(enc=0, b"artist"), major=4)
  let data = mp3_id3v2(major=4, body=dli) + mp3_frame() + mp3_header()
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [("TIT2", "song"), ("TPE1", "artist")])
  assert_eq(wv_audio(report).channels, Some(2))
  // 数据长度指示但体不足 4 字节：丢
  let dli_bad = mp3_id3_frame(b"TIT2", b"\x00\x00\x00", major=4, flags=0x01)
  let report = mp3_probe(
    mp3_id3v2(major=4, body=dli_bad) + mp3_frame() + mp3_header(),
  )
  assert_eq(report.tags.length(), 0)
  // v2.3 分组帧（flags2 0x40）：整帧跳过
  let grouped = mp3_id3_frame(
      b"TIT2",
      mp3_text(enc=0, b"grouped"),
      major=3,
      flags=0x40,
    ) +
    mp3_id3_frame(b"TALB", mp3_text(enc=0, b"al"))
  let report = mp3_probe(
    mp3_id3v2(major=3, body=grouped) + mp3_frame() + mp3_header(),
  )
  assert_eq(wv_tags(report), [("TALB", "al")])
  // footer：布局是 头(10) + 帧(17) + footer(10) + 音频；帧只解析到 footer 之前，footer 的 "3DI" 不当帧、不当文本
  let one = mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"x"))
  let footer_bytes = b"3DI\x04\x00\x10\x00\x00\x00\x11"
  let data = mp3_id3v2(major=4, body=one, footer=true) +
    footer_bytes +
    mp3_frame() +
    mp3_header()
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [("TIT2", "x")])
  assert_eq(wv_audio(report).channels, Some(2))
  // 扩展头尺寸超出标签：一帧都不解析，音频起点仍按标签尺寸
  let ext_bad = mp3_syncsafe(1000L) + Bytes::make(2, b'\x00') + one
  let report = mp3_probe(
    mp3_id3v2(major=4, body=ext_bad, ext_header=true) +
    mp3_frame() +
    mp3_header(),
  )
  assert_eq(report.tags.length(), 0)
  assert_eq(wv_audio(report).channels, Some(2))
}

///|
async test "ID3v2.3 全局反同步：整个标签体解回后解析；ID3v2.2 安全跳过；坏尺寸（>0x7F）不当标签" {
  let raw = mp3_id3_frame(b"TIT2", mp3_text(enc=1, b"\xFE\xFF\x00\xFF\x00\x62")) +
    mp3_id3_frame(b"TPE1", mp3_text(enc=0, b"artist"))
  let body = mp3_unsync(raw)
  let data = mp3_id3v2(major=3, body~, unsync=true) +
    mp3_frame() +
    mp3_header() +
    Bytes::make(16, b'\x00')
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [("TIT2", "ÿb"), ("TPE1", "artist")])
  assert_eq(wv_audio(report).channels, Some(2))
  // v2.2：按尺寸跳过，不解析帧（体 9 字节：TT2 + 3 字节尺寸 + abc）
  let v22 = b"ID3" +
    b"\x02\x00\x00" +
    mp3_syncsafe(9L) +
    b"TT2\x00\x00\x03abc" +
    mp3_frame() +
    mp3_header()
  let report = mp3_probe(v22)
  assert_eq(report.tags.length(), 0)
  assert_eq(wv_audio(report).channels, Some(2))
  // 坏尺寸：syncsafe 字节 > 0x7F → 不认标签，也找不到音频 → 无轨
  let bad = b"ID3" +
    b"\x03\x00\x00" +
    b"\xFF\x00\x00\x00" +
    mp3_frame() +
    mp3_header()
  let report = mp3_probe(bad)
  assert_eq(report.container.label(), "MP3")
  assert_eq(report.tracks.length(), 0)
}

///|
async test "ID3v1 尾标：与 v2 并存时 v2 在前 v1 在后；只有 v1 也能读；空字段不收；曲目号和流派" {
  let v2 = mp3_id3v2(
    major=3,
    body=mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"two")),
  )
  let v1 = mp3_id3v1(
    title=b"one title",
    artist=b"one artist",
    comment=b"cmt",
    track=7,
    genre=17,
  )
  let data = v2 + mp3_frame() + mp3_header() + v1
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [
    ("TIT2", "two"),
    ("ID3v1.TITLE", "one title"),
    ("ID3v1.ARTIST", "one artist"),
    ("ID3v1.COMMENT", "cmt"),
    ("ID3v1.TRACK", "7"),
    ("ID3v1.GENRE", "17"),
  ])
  assert_eq(wv_audio(report).channels, Some(2))
  // 只有 v1
  let data = mp3_frame() + mp3_header() + mp3_id3v1(album=b"al", year=b"1999")
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [("ID3v1.ALBUM", "al"), ("ID3v1.YEAR", "1999")])
  // 文件尾不是 TAG：不收
  let data = mp3_frame() + mp3_header() + Bytes::make(128, b'\x41')
  let report = mp3_probe(data)
  assert_eq(report.tags.length(), 0)
}

///|
async test "坏帧头：保留版本 / 层、码率 0 / 15、采样率 3、帧长超限、随机同步字无第二帧、ID3 后无音频——都无轨" {
  let cases : Array[Bytes] = [
    mp3_header(raw_second=Some(0xF4)), // 版本 01 保留
    mp3_header(br_idx=0),
    mp3_header(br_idx=15),
    mp3_header(sr_idx=3),
  ]
  for h in cases {
    let f = h + Bytes::make(413, b'\x00')
    let report = mp3_probe(f + f)
    assert_eq(report.container.label(), "MP3")
    assert_eq(report.tracks.length(), 0)
  }
  // 层位 00 的同步字本来就是 ADTS 的形状：嗅探层归 ADTS，不走 MP3
  let report = mp3_probe(
    mp3_header(raw_second=Some(0xF8)) + Bytes::make(413, b'\x00'),
  )
  assert_eq(report.container.label(), "ADTS")
  assert_eq(report.tracks.length(), 0)
  // 随机同步字：只有一个像样的帧头，后面不是帧 → 无轨
  let junk = mp3_header() + Bytes::make(413, b'\x7F')
  let report = mp3_probe(junk + Bytes::make(100, b'\x7F'))
  assert_eq(report.tracks.length(), 0)
  // 第二帧版本不同 → 不一致 → 无轨（无索引）
  let f = mp3_frame()
  let report = mp3_probe(f + mp3_header(version=2) + Bytes::make(16, b'\x00'))
  assert_eq(report.tracks.length(), 0)
  // ID3 后没有音频：标签照收，无轨
  let data = mp3_id3v2(
    major=3,
    body=mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"x")),
  )
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [("TIT2", "x")])
  assert_eq(report.tracks.length(), 0)
  // 同步字后层位 00 的是 ADTS，走 Adts 分支，不当 MP3
  let report = mp3_probe(b"\xFF\xF1\x50\x80\x00\x00\x00\x00")
  assert_eq(report.container.label(), "ADTS")
}

///|
async test "截断：帧头不足 4、ID3 尺寸超文件、索引被截、ID3v1 不足 128——留空不猜" {
  let report = mp3_probe(mp3_header()[:3].to_owned())
  assert_eq(report.tracks.length(), 0)
  // 帧头完整但只到帧头（无法核第二帧、无索引）→ 无轨
  let report = mp3_probe(mp3_header())
  assert_eq(report.tracks.length(), 0)
  // ID3 尺寸超出文件：找不到音频 → 无轨、v2 标签也读不到；但文件尾的 v1 是独立事实，照收
  let data = mp3_id3v2(major=3, body=b"", size_override=1000L) +
    mp3_frame() +
    mp3_header() +
    mp3_id3v1(title=b"t")
  let report = mp3_probe(data)
  assert_eq(report.tracks.length(), 0)
  assert_eq(wv_tags(report), [("ID3v1.TITLE", "t")])
  // 索引截断（Xing 只剩标签）：有索引形但帧数读不到 → 当无索引，仍凭两帧有轨，时长留空
  let f = mp3_frame()[:40].to_owned() + Bytes::make(417 - 40, b'\x00')
  let report = mp3_probe(f + mp3_header() + Bytes::make(16, b'\x00'))
  let a = wv_audio(report)
  assert_eq(a.duration, None)
  // 文件尾不足 128：不读 v1
  let report = mp3_probe(mp3_frame() + mp3_header() + Bytes::make(100, b'\x41'))
  assert_eq(report.tags.length(), 0)
}

///|
async test ">4 GiB 虚拟 MP3：音频在文件头、ID3v1 在文件尾；读取只碰头窗口和尾标，不扫载荷" {
  let gib4 = 4294967296L
  let head = mp3_frame(xing=mp3_xing(frames=1000000L, bytes=417000000L)) +
    mp3_header()
  let total = gib4 + 128L
  let vr = vr_sparse(length=total, chunks=[
    (0L, head),
    (total - 128L, mp3_id3v1(title=b"big", track=1, genre=3)),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 1152000000L, timescale: 44100, }))
  assert_eq(a.bitrate, Some(417000000L * 8L * 44100L / 1152000000L))
  assert_eq(wv_tags(report), [
    ("ID3v1.TITLE", "big"),
    ("ID3v1.TRACK", "1"),
    ("ID3v1.GENRE", "3"),
  ])
  // 头 528 + 尾标 128；第二帧头在头窗口内
  assert_true(vr.bytes <= 528L + 128L)
  assert_true(vr.reads <= 3)
}

///|
/// MPEG2.5 8 kHz 8 kbps（索引 1）Layer III 帧长 72（72 × 8000 ÷ 8000），边信息 17，Xing 在 21
fn mp3_tiny_frame(xing~ : Bytes = b"", tail~ : Bytes = b"") -> Bytes raise {
  let h = mp3_header(version=25, br_idx=1, sr_idx=2)
  let mut body = h + Bytes::make(17, b'\x00') + xing
  let pad = 72 - 4 - 17 - xing.length() - tail.length()
  body = body + Bytes::make(pad, b'\x00') + tail
  assert_eq(body.length(), 72)
  body
}

///|
/// Xing / Info 体，flags 可指定（1 帧、2 字节、4 TOC、8 quality）
fn mp3_xing_flags(
  flags~ : Int64,
  frames~ : Int64 = 0L,
  bytes~ : Int64 = 0L,
  with_toc~ : Bool = false,
  with_quality~ : Bool = false,
) -> Bytes {
  let mut out = b"Xing" + mp3_be32(flags)
  if (flags & 1L) != 0L {
    out = out + mp3_be32(frames)
  }
  if (flags & 2L) != 0L {
    out = out + mp3_be32(bytes)
  }
  if with_toc {
    out = out + Bytes::make(100, b'\x11')
  }
  if with_quality {
    out = out + mp3_be32(0L)
  }
  out
}

///|
/// 72 字节小帧的 N 帧流（首帧带索引）
fn mp3_tiny_stream(first : Bytes, frames~ : Int64) -> Bytes {
  let plain = mp3_header(version=25, br_idx=1, sr_idx=2) +
    Bytes::make(68, b'\x00')
  let mut out = first
  let mut n = 1L
  while n < frames {
    out = out + plain
    n = n + 1
  }
  out
}

///|
async test "有效音频区间：尾标里伪造的第二帧头、首帧没装下时伪造的小索引，都不作证；两帧头可证的仍认轨" {
  // 500 字节文件：首帧 417 字节，尾标从 372 起（首帧后 45 字节落在尾标里），尾标 artist 字段里塞一个帧头在 417
  let v1 = mp3_id3v1(
    title=b"t1",
    artist=Bytes::make(12, b'\x00') + b"\xFF\xFB\x90\x40tail",
    year=b"2001",
    track=7,
  )
  let data = mp3_frame()[:372].to_owned() + v1
  assert_eq(data.length(), 500)
  assert_eq(data[417:421].to_owned(), mp3_header())
  let report = mp3_probe(data)
  // 首帧 417 > 音频区间 372：没装下，不认轨；尾标里的帧头不算第二帧；尾标自身的三个字段照收
  assert_eq(report.tracks.length(), 0)
  assert_eq(wv_tags(report), [
    ("ID3v1.TITLE", "t1"),
    ("ID3v1.YEAR", "2001"),
    ("ID3v1.TRACK", "7"),
  ])
  // 首帧只给 300 字节 + 尾标，却在首 256 字节里塞了 Info（1 帧 / 417 字节）：首帧不完整，索引不作证
  let info = mp3_xing(tag=b"Info", frames=1L, bytes=417L)
  let data = mp3_frame(xing=info)[:300].to_owned() + mp3_id3v1(title=b"t")
  let report = mp3_probe(data)
  assert_eq(report.tracks.length(), 0)
  assert_eq(wv_tags(report), [("ID3v1.TITLE", "t")])
  // 对照：首帧完整 + 第二帧头在音频区间里 + 尾标：认轨，标签独立
  let data = mp3_frame() + mp3_header() + mp3_id3v1(title=b"ok")
  let report = mp3_probe(data)
  assert_eq(wv_audio(report).channels, Some(2))
  assert_eq(wv_tags(report), [("ID3v1.TITLE", "ok")])
}

///|
async test "Xing 可选字段：按 flags 必须整段落在首帧内（TOC 截断不采信）；显式 0 字节与未给字节数不同；quality 字段" {
  // 72 字节小帧：Xing 在 21，帧里只装得下 51 字节索引；flags 7（帧、字节、TOC）要 137 字节 → 按帧边界截断，不采信
  let toc_cut = mp3_xing_flags(flags=7L, frames=50L, bytes=3600L, with_toc=true)[:51].to_owned()
  let data = mp3_tiny_stream(mp3_tiny_frame(xing=toc_cut), frames=50L)
  let report = mp3_probe(data)
  assert_eq(wv_audio(report).channels, Some(2))
  // TOC 截断不采信 → 帧链正好收完 50 × 72 字节 → 时长 50 × 576 / 8000、码率 = 帧头声明 8000
  assert_eq(wv_audio(report).duration, Some({ units: 28800, timescale: 8000, }))
  assert_eq(wv_audio(report).bitrate, Some(8000L))
  // flags 3（帧、字节）37 字节 ≤ 72：采信；50 × 72 = 3600 = 音频区间
  let ok = mp3_xing_flags(flags=3L, frames=50L, bytes=3600L)
  let data = mp3_tiny_stream(mp3_tiny_frame(xing=ok), frames=50L)
  let report = mp3_probe(data)
  assert_eq(wv_audio(report).sample_rate, Some(8000))
  assert_eq(wv_audio(report).duration, Some({ units: 28800, timescale: 8000, }))
  // 1.4：音频帧字节 = 3600 − 72（索引帧）→ 3528 × 8 × 8000 ÷ 28800 = 7840
  assert_eq(wv_audio(report).bitrate, Some(7840L))
  // 显式 0 字节（flags 3、bytes 0）是矛盾：不采信；未给字节数（flags 1）只核帧数容量：采信，码率留空
  let zero = mp3_xing_flags(flags=3L, frames=50L, bytes=0L)
  let report = mp3_probe(mp3_tiny_stream(mp3_tiny_frame(xing=zero), frames=50L))
  // 显式 0 字节矛盾：索引不采信 → 帧链正好收完 50 帧（时长同、码率按帧头声明）
  assert_eq(wv_audio(report).duration, Some({ units: 28800, timescale: 8000, }))
  assert_eq(wv_audio(report).bitrate, Some(8000L))
  let none = mp3_xing_flags(flags=1L, frames=50L)
  let report = mp3_probe(mp3_tiny_stream(mp3_tiny_frame(xing=none), frames=50L))
  assert_eq(wv_audio(report).duration, Some({ units: 28800, timescale: 8000, }))
  assert_eq(wv_audio(report).bitrate, None)
  // quality 字段（flags 11 = 帧、字节、quality）41 字节：采信；flags 9 = 帧、quality：采信、码率留空
  let q = mp3_xing_flags(flags=11L, frames=50L, bytes=3600L, with_quality=true)
  let report = mp3_probe(mp3_tiny_stream(mp3_tiny_frame(xing=q), frames=50L))
  // 3600 字节 × 8 ÷ 3.6 秒 = 8000 bit/s
  assert_eq(wv_audio(report).bitrate, Some(7840)) // 1.4：VBR 公式（3600 − 72）
  let q2 = mp3_xing_flags(flags=9L, frames=50L, with_quality=true)
  let report = mp3_probe(mp3_tiny_stream(mp3_tiny_frame(xing=q2), frames=50L))
  assert_eq(wv_audio(report).duration, Some({ units: 28800, timescale: 8000, }))
  assert_eq(wv_audio(report).bitrate, None)
  // TOC 截断：用 128 字节帧（MPEG2.5 16 kbps 索引 5：72 × 16000 ÷ 8000 = 144；Xing 21 + 8 + 8 + 100 = 137 ≤ 144 才装得下）
  // 索引 3（24 kbps）帧长 216：flags 7 全装下 → 采信
  let h = mp3_header(version=25, br_idx=3, sr_idx=2)
  let xing = mp3_xing_flags(flags=7L, frames=10L, bytes=2160L, with_toc=true)
  let frame = h + Bytes::make(17, b'\x00') + xing
  let plain = mp3_header(version=25, br_idx=3, sr_idx=2) +
    Bytes::make(212, b'\x00')
  let mut data = frame + Bytes::make(216 - frame.length(), b'\x00')
  let mut n = 1
  while n < 10 {
    data = data + plain
    n = n + 1
  }
  let report = mp3_probe(data)
  assert_eq(wv_audio(report).duration, Some({ units: 5760, timescale: 8000, }))
}

///|
/// 把逻辑帧体按存储口径反同步（每个 FF 后补 00）
fn mp3_unsync_body(logical : Bytes) -> Bytes {
  mp3_unsync(logical)
}

///|
async test "ID3v2.4 全局 + 帧级反同步同时置位：按存储尺寸推进、每帧只解回一次，DLI 与帧边界保留，下一帧不丢" {
  // 第一帧 TIT2：enc 1、BOM FE FF（大端）、"ÿa"（00 FF 00 61）→ 存储：每个 FF 后插 00
  let tit2_logical = b"\x01\xFE\xFF\x00\xFF\x00\x61"
  let tit2_stored = mp3_unsync_body(tit2_logical)
  assert_eq(tit2_stored.length(), 9)
  // 第二帧 TPE1 带 DLI：逻辑 = DLI(syncsafe 7) + enc 0 "artist"；帧级反同步但无 FF，存储 = 逻辑
  let pe1 = b"\x00\x00\x00\x07" + mp3_text(enc=0, b"artist")
  let frames = mp3_id3_frame(b"TIT2", tit2_stored, major=4, flags=0x02) +
    mp3_id3_frame(b"TPE1", pe1, major=4, flags=0x03) +
    mp3_id3_frame(b"TALB", mp3_text(enc=0, b"al"), major=4)
  // 标签头同时置全局反同步（0x80）：v2.4 不得整体预先解回
  let data = mp3_id3v2(major=4, body=frames, unsync=true) +
    mp3_frame() +
    mp3_header()
  let report = mp3_probe(data)
  assert_eq(wv_tags(report), [
    ("TIT2", "ÿa"),
    ("TPE1", "artist"),
    ("TALB", "al"),
  ])
  assert_eq(wv_audio(report).channels, Some(2))
  // 公开 JSON 里值逐字正确
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("{\"key\":\"TIT2\",\"value\":\"ÿa\"}"))
  assert_true(json.contains("{\"key\":\"TPE1\",\"value\":\"artist\"}"))
  // 读取范围：全部在文件头窗口内完成（标签 10 + 三帧 < 512）
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(wv_tags(report).length(), 3)
  assert_true(cr.bytes <= 528L)
}

///|
async test "扩展头不足 4 字节：不读出标签边界，一帧不解析，音频起点仍按标签尺寸" {
  // 标签尺寸 2、扩展头标志置位、体只有 2 字节；后面直接是音频
  let data = mp3_id3v2(major=4, body=b"\x00\x00", ext_header=true) +
    mp3_frame() +
    mp3_header()
  let report = mp3_probe(data)
  assert_eq(report.tags.length(), 0)
  assert_eq(wv_audio(report).channels, Some(2))
  // v2.3 同理
  let data = mp3_id3v2(major=3, body=b"\x00\x00", ext_header=true) +
    mp3_frame() +
    mp3_header()
  let report = mp3_probe(data)
  assert_eq(report.tags.length(), 0)
  assert_eq(wv_audio(report).channels, Some(2))
}

///|
/// LAME 扩展（Xing / Info 各字段之后紧跟的 120 字节）：编码器串 9、版本 / VBR 方法 1、低通 1、峰值 4、
/// 两路增益 4、标志 1、ABR 1、延迟 12 位 + 填充 12 位（LAME 标准打包：`d>>4, (d&15)<<4|p>>8, p&255`），零补到 120。
fn mp3_lame(
  encoder~ : Bytes = b"Lavc63.1.",
  delay~ : Int32 = 576,
  padding~ : Int32 = 1404,
) -> Bytes raise {
  assert_eq(encoder.length(), 9)
  let d = delay
  let p = padding
  assert_true(d >= 0 && d < 4096 && p >= 0 && p < 4096)
  encoder +
  Bytes::from_array([
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    ((d >> 4) & 0xFF).to_byte(),
    (((d & 0xF) << 4) | ((p >> 8) & 0xF)).to_byte(),
    (p & 0xFF).to_byte(),
  ]) +
  Bytes::make(96, b'\x00')
}

///|
/// Info（真样本形状：flags 0x0F = 帧 / 字节 / TOC / quality）+ LAME 扩展
fn mp3_info_lame(frames~ : Int64, bytes~ : Int64, lame~ : Bytes) -> Bytes {
  b"Info" +
  mp3_be32(15L) +
  mp3_be32(frames) +
  mp3_be32(bytes) +
  Bytes::make(100, b'\x00') +
  mp3_be32(0) +
  lame
}

///|
async test "LAME 扩展的编码器延迟 / 填充：只认已知编码器前缀且自洽——源时长不变、播放时长扣延迟 + 填充、码率按源时长算；总时长按契约仍是源时长" {
  // 真样本形状缩成 2 帧：Info 2 帧 / 834 字节（= 两帧 417，索引要和音频区间自洽），Lavc63.1.，
  // 延迟 576 + 填充 1404 = 1980 → 2304 − 1980 = 324 个采样
  let info = mp3_info_lame(frames=2L, bytes=834L, lame=mp3_lame())
  let data = mp3_frame(xing=info, mono=true) +
    mp3_frame(mono=true) +
    mp3_id3v1(title=b"t")
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 324, timescale: 44100, }))
  // 1.4：Info 索引 → 声明码率 128000（源时长不变；延迟 / 填充只影响播放时长）
  assert_eq(a.bitrate, Some(128000L))
  // 总时长（容器层）按契约不变 = 源时长
  assert_eq(report.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(wv_tags(report), [("ID3v1.TITLE", "t")])
  let json = report.to_json_string(indent=0)
  assert_true(
    json.contains(
      "\"duration\":{\"units\":2304,\"timescale\":44100},\"playback_duration\":{\"units\":324,\"timescale\":44100}",
    ),
  )
  // 立体声：Xing 在 36，LAME 跟在后面；LAME 的另一种常见拆法 1105 + 875 同样合计 1980
  let info = mp3_info_lame(
    frames=2L,
    bytes=834L,
    lame=mp3_lame(delay=1105, padding=875),
  )
  let report = mp3_probe(mp3_frame(xing=info) + mp3_frame())
  assert_eq(
    wv_audio(report).playback_duration,
    Some({ units: 324, timescale: 44100, }),
  )
  // 已知前缀 LAME / Lavf 也认；只有 4 字节前缀参与判定，后面版本串随便
  let report = mp3_probe(
    mp3_frame(
      xing=mp3_info_lame(
        frames=2L,
        bytes=834L,
        lame=mp3_lame(encoder=b"LAME3.100"),
      ),
    ) +
    mp3_frame(),
  )
  assert_eq(
    wv_audio(report).playback_duration,
    Some({ units: 324, timescale: 44100, }),
  )
  let report = mp3_probe(
    mp3_frame(
      xing=mp3_info_lame(
        frames=2L,
        bytes=834L,
        lame=mp3_lame(encoder=b"Lavf59.27"),
      ),
    ) +
    mp3_frame(),
  )
  assert_eq(
    wv_audio(report).playback_duration,
    Some({ units: 324, timescale: 44100, }),
  )
  // 延迟 / 填充都为 0：有效，播放时长 = 源时长
  let report = mp3_probe(
    mp3_frame(
      xing=mp3_info_lame(
        frames=2L,
        bytes=834L,
        lame=mp3_lame(delay=0, padding=0),
      ),
    ) +
    mp3_frame(),
  )
  assert_eq(
    wv_audio(report).playback_duration,
    Some({ units: 2304, timescale: 44100, }),
  )
  // ID3v2 前缀 + 尾标：音频区间算对了照样采信
  let id3 = mp3_id3v2(
    major=3,
    body=mp3_id3_frame(b"TIT2", mp3_text(enc=0, b"ti"), major=3),
  )
  let report = mp3_probe(
    id3 + mp3_frame(xing=info) + mp3_frame() + mp3_id3v1(title=b"t"),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 324, timescale: 44100, }))
  assert_eq(wv_tags(report), [("TIT2", "ti"), ("ID3v1.TITLE", "t")])
  // 真样本 VBR 形状：首帧是 56 kbps 单声道（182 字节），Xing 141 字节 + LAME 只有前 24 字节（到延迟 / 填充）
  // 落在首帧内，扩展后半本来就压在第二帧上——只要求用到的 24 字节在首帧内，采信
  let vbr_head = mp3_header(br_idx=4, mono=true)
  // 真样本的 Xing 是 flags 0x0F（帧 / 字节 / TOC / quality）
  let vbr_xing = b"Xing" +
    mp3_be32(15L) +
    mp3_be32(2L) +
    mp3_be32(364L) +
    Bytes::make(100, b'\x00') +
    mp3_be32(0) +
    mp3_lame()[:24].to_owned()
  let vbr_f1 = vbr_head +
    Bytes::make(17, b'\x00') +
    vbr_xing +
    Bytes::make(182 - 4 - 17 - vbr_xing.length(), b'\x00')
  assert_eq(vbr_f1.length(), 182)
  let vbr_f2 = vbr_head + Bytes::make(178, b'\x00')
  let report = mp3_probe(vbr_f1 + vbr_f2)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 324, timescale: 44100, }))
}

///|
async test "LAME 扩展不采信的情形：缺失（无编码器前缀）、未知编码器、合计 ≥ 帧数 × 每帧采样（边界）、首帧装不下、无索引、索引矛盾——播放时长都退回源时长或留空" {
  // 缺失：LAME 位置全零 → 播放时长 = 源时长
  let report = mp3_probe(
    mp3_frame(
      xing=mp3_info_lame(frames=2L, bytes=834L, lame=Bytes::make(120, b'\x00')),
    ) +
    mp3_frame(),
  )
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 2304, timescale: 44100, }))
  // 未知编码器前缀（含大小写不对的 lame）：不采信
  for
    enc in [
      b"XXXX63.1.", b"lame3.100", b"Mp3  v3.9", b"\x00\x00\x00\x00\x00\x00\x00\x00\x00",
    ] {
    let report = mp3_probe(
      mp3_frame(
        xing=mp3_info_lame(frames=2L, bytes=834L, lame=mp3_lame(encoder=enc)),
      ) +
      mp3_frame(),
    )
    assert_eq(
      wv_audio(report).playback_duration,
      Some({ units: 2304, timescale: 44100, }),
    )
  }
  // 损坏：编码器前缀对、但延迟 + 填充 ≥ 帧数 × 每帧采样（2 帧 × 1152 = 2304；1152 + 1152 = 2304 相等）→ 不采信
  let report = mp3_probe(
    mp3_frame(
      xing=mp3_info_lame(
        frames=2L,
        bytes=834L,
        lame=mp3_lame(delay=1152, padding=1152),
      ),
    ) +
    mp3_frame(),
  )
  assert_eq(
    wv_audio(report).playback_duration,
    Some({ units: 2304, timescale: 44100, }),
  )
  // 边界：合计 2303 → 播放时长 1 个采样
  let report = mp3_probe(
    mp3_frame(
      xing=mp3_info_lame(
        frames=2L,
        bytes=834L,
        lame=mp3_lame(delay=1152, padding=1151),
      ),
    ) +
    mp3_frame(),
  )
  assert_eq(
    wv_audio(report).playback_duration,
    Some({ units: 1, timescale: 44100, }),
  )
  // 72 字节小帧里塞 Info（flags 3）+ LAME 开头：用到的 24 字节（37 + 24 = 61）落在首帧内，延迟 / 填充读到
  // 首帧里的零 0 / 0 → 有效、播放 = 源时长（「装不下」的真反例见下面 52 字节帧）
  let tiny = mp3_tiny_frame(
    xing=(b"Info" +
    mp3_be32(3L) +
    mp3_be32(50L) +
    mp3_be32(3600L) +
    b"Lavc63.1.")[:51].to_owned(),
  )
  let report = mp3_probe(mp3_tiny_stream(tiny, frames=50L))
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 28800, timescale: 8000, }))
  assert_eq(a.playback_duration, Some({ units: 28800, timescale: 8000, }))
  // 无索引：首帧里只有 LAME 字节、没有 Xing / Info → LAME 延迟 / 填充不采信；帧链正好收完 2 帧 → 时长 = 播放时长 = 2 × 1152
  let lame_only = mp3_frame(xing=mp3_lame())
  let report = mp3_probe(lame_only + mp3_frame())
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 2304, timescale: 44100, }))
  // 索引矛盾（显式 0 字节）：索引不采信 → LAME 也不单独采信
  let bad = mp3_xing(tag=b"Info", frames=2L, bytes=0L) + mp3_lame()
  let report = mp3_probe(mp3_frame(xing=bad) + mp3_frame())
  let a = wv_audio(report)
  // 索引不采信 → LAME 不单独采信；帧链正好收完 2 帧：播放时长 = 源时长（延迟 / 填充无依据）
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 2304, timescale: 44100, }))
  // 首帧装不下用到的 24 字节：MPEG2 22.05 kHz 16 kbps 立体声帧只有 52 字节（边信息 17 → Info 在 21，
  // flags 3 共 16 字节 → LAME 在 37），编码器串 9 字节放得下、延迟 / 填充在帧外 → 不采信
  let h52 = mp3_header(version=2, br_idx=2, sr_idx=0)
  let info52 = b"Info" + mp3_be32(3L) + mp3_be32(2L) + mp3_be32(104L)
  let f52 = h52 +
    Bytes::make(17, b'\x00') +
    info52 +
    b"Lavc63.1." +
    Bytes::make(52 - 4 - 17 - info52.length() - 9, b'\x00')
  assert_eq(f52.length(), 52)
  let report = mp3_probe(f52 + (h52 + Bytes::make(48, b'\x00')))
  let a = wv_audio(report)
  // MPEG2 每帧 576 个采样：2 帧 1152
  assert_eq(a.duration, Some({ units: 1152, timescale: 22050, }))
  assert_eq(a.playback_duration, Some({ units: 1152, timescale: 22050, }))
  // 截断的扩展（Info 之后只剩 10 字节，首帧其余是零）：编码器前缀对、延迟 / 填充读到 0 / 0 → 播放 = 源时长
  let cut = mp3_xing(tag=b"Info", frames=2L, bytes=834L) + b"Lavc63.1."
  let report = mp3_probe(mp3_frame(xing=cut) + mp3_frame())
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 2304, timescale: 44100, }))
}

///|
async test "读量有界：1 MiB 文件 + 大 ID3 封面，只读头窗口和文本帧体；标签上限 256 条；WAV / FLAC 回归" {
  let cover = mp3_id3_frame(b"APIC", Bytes::make(900000, b'\x33'))
  let report = mp3_probe(
    mp3_id3v2(major=3, body=cover) +
    mp3_frame() +
    mp3_header() +
    Bytes::make(1000000, b'\x00'),
  )
  assert_eq(report.tags.length(), 0)
  assert_eq(wv_audio(report).channels, Some(2))
  // 300 个文本帧只收 256
  let mut many : Bytes = b""
  for i in 0..<300 {
    many = many +
      mp3_id3_frame(
        b"TPE1",
        mp3_text(enc=0, b"v" + Bytes::from_array([(48 + i % 10).to_byte()])),
      )
  }
  let report = mp3_probe(
    mp3_id3v2(major=3, body=many) + mp3_frame() + mp3_header(),
  )
  assert_eq(report.tags.length(), 256)
  // WAV / FLAC 回归：原有分派不受影响
  let wav = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  assert_eq(wv_audio(mp3_probe(wav)).codec, Some("pcm_s16le"))
  let flac = b"fLaC" +
    b"\x80\x00\x00\x22" +
    b"\x10\x00\x10\x00\x00\x00\x00\x00\x00\x00\x0B\xB8\x02\xF0\x00\x02\x32\x80" +
    Bytes::make(16, b'\x00')
  assert_eq(wv_audio(mp3_probe(flac)).codec, Some("flac"))
}
