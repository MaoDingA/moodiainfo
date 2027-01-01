///|
// WAV / BWF 的黑盒测试：全部用合成内存夹具走公开的 probe 入口，不碰文件系统、不读样本。
// 覆盖：PCM / IEEE float / extensible / RF64 ds64 / RIFX 大端、fact 与 data 的样本数、截断、
// 畸形尺寸、奇数填充、未知块、顺序变化、INFO / bext / iXML 标签、AVI 不当 WAV、读量有界。

///|
/// 小端 16 位
fn wv_le16(v : Int32) -> Bytes {
  Bytes::from_array([v.to_byte(), (v / 256).to_byte()])
}

///|
/// 小端 32 位（值 0..2^32-1）
fn wv_le32(v : Int64) -> Bytes {
  let mut out : Bytes = b""
  let mut x = v
  for _ in 0..<4 {
    out = out + Bytes::from_array([(x % 256L).to_int().to_byte()])
    x = x / 256L
  }
  out
}

///|
/// 按 `be` 选字节序的 16 / 32 位
fn wv_i16(v : Int32, be~ : Bool) -> Bytes {
  let le = wv_le16(v)
  if be {
    Bytes::from_array([le[1], le[0]])
  } else {
    le
  }
}

///|
fn wv_i32(v : Int64, be~ : Bool) -> Bytes {
  let le = wv_le32(v)
  if be {
    Bytes::from_array([le[3], le[2], le[1], le[0]])
  } else {
    le
  }
}

///|
/// 小端 64 位
fn wv_le64(v : Int64) -> Bytes {
  let mut out : Bytes = b""
  let mut x = v
  for _ in 0..<8 {
    out = out + Bytes::from_array([(x % 256L).to_int().to_byte()])
    x = x / 256L
  }
  out
}

///|
/// 一个 chunk：id + 长度 + 体 + 奇数填充（RIFF 的块是 id 在前、长度在后）
fn wv_chunk(id : Bytes, body : Bytes, be~ : Bool = false) -> Bytes {
  let padded = if body.length() % 2 == 1 { body + b"\x00" } else { body }
  id + wv_i32(body.length().to_int64(), be~) + padded
}

///|
/// RIFF 根：种类 + 长度 + WAVE + 体。`size` 不给就按实际长度算。
fn wv_wave(
  body : Bytes,
  kind~ : Bytes = b"RIFF",
  be~ : Bool = false,
  size? : Int64,
) -> Bytes {
  let n = size.unwrap_or((body.length() + 4).to_int64())
  kind + wv_i32(n, be~) + b"WAVE" + body
}

///|
/// fmt 体（WAVEFORMATEX，16 字节）：按格式 tag、声道、采样率、位深填，帧长 = 声道 × 位深 ÷ 8。
fn wv_fmt(
  tag~ : Int32,
  channels~ : Int32 = 2,
  rate~ : Int64 = 48000L,
  bits~ : Int32 = 16,
  be~ : Bool = false,
) -> Bytes {
  let align = channels * bits / 8
  wv_i16(tag, be~) +
  wv_i16(channels, be~) +
  wv_i32(rate, be~) +
  wv_i32(rate * align.to_int64(), be~) +
  wv_i16(align, be~) +
  wv_i16(bits, be~)
}

///|
/// extensible 的 fmt 体（40 字节）：cbSize 22 + 有效位深 + 声道掩码 + 16 字节 GUID。
fn wv_ext_fmt(
  valid~ : Int32,
  guid~ : Bytes,
  channels~ : Int32 = 2,
  rate~ : Int64 = 48000L,
  bits~ : Int32 = 24,
  be~ : Bool = false,
) -> Bytes {
  wv_fmt(tag=0xFFFE, channels~, rate~, bits~, be~) +
  wv_i16(22, be~) +
  wv_i16(valid, be~) +
  wv_i32(3, be~) +
  guid
}

///|
/// KSDATAFORMAT 标准子格式 GUID：`01` 是 PCM，`03` 是 IEEE float。
fn wv_ks_guid(sub : Byte) -> Bytes {
  Bytes::from_array([sub, b'\x00']) +
  b"\x00\x00\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"
}

///|
/// n 个 0
fn wv_zeros(n : Int32) -> Bytes {
  Bytes::make(n, b'\x00')
}

///|
/// 定宽文本字段：文本后补 0 到 `width`
fn wv_field(text : Bytes, width~ : Int32) -> Bytes {
  text + wv_zeros(width - text.length())
}

///|
/// LIST/INFO：一组 (id, 文本) 小块
fn wv_info(subs : Array[(Bytes, Bytes)], be~ : Bool = false) -> Bytes {
  let mut body : Bytes = b"INFO"
  for (id, text) in subs {
    body = body + wv_chunk(id, text, be~)
  }
  wv_chunk(b"LIST", body, be~)
}

///|
/// bext 体：固定 602 字节 + CodingHistory
fn wv_bext(
  description~ : Bytes = b"Scene 1 take 2",
  originator~ : Bytes = b"Sound Dept",
  reference~ : Bytes = b"REF001",
  date~ : Bytes = b"2024-01-15",
  time~ : Bytes = b"10:20:30",
  time_ref_low~ : Int64 = 16L,
  time_ref_high~ : Int64 = 1L,
  version~ : Int32 = 1,
  umid~ : Bytes = b"\x01",
  history~ : Bytes = b"A=PCM,F=48000\r\nB=L\r\n\x00",
) -> Bytes {
  wv_field(description, width=256) +
  wv_field(originator, width=32) +
  wv_field(reference, width=32) +
  wv_field(date, width=10) +
  wv_field(time, width=8) +
  wv_le32(time_ref_low) +
  wv_le32(time_ref_high) +
  wv_le16(version) +
  wv_field(umid, width=64) +
  // 响度五项各 2 字节（解析不读）+ 保留 180 字节
  wv_zeros(10) +
  wv_zeros(180) +
  history
}

///|
async fn wv_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
/// 取报告里唯一的音频轨
fn wv_audio(report : @moodiainfo.Report) -> @moodiainfo.AudioTrack raise {
  assert_eq(report.tracks.length(), 1)
  match report.tracks[0] {
    @moodiainfo.Track::Audio(a) => a
    _ => fail("不是音频轨")
  }
}

///|
/// 报告里的标签对
fn wv_tags(report : @moodiainfo.Report) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for t in report.tags {
    out.push((t.key, t.value))
  }
  out
}

///|
async test "WAV PCM16：容器、轨道事实、时长按 data ÷ 帧长、码率、JSON" {
  // 400 帧 × 4 字节 = 1600 字节载荷
  let payload = Bytes::make(1600, b'\x00')
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) + wv_chunk(b"data", payload),
  )
  let report = wv_probe(data)
  assert_true(report.container == @moodiainfo.Container::Riff("WAVE"))
  assert_eq(report.container.label(), "WAV")
  assert_eq(report.file_size, data.length().to_int64())
  let a = wv_audio(report)
  assert_eq(a.id, 1)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.codec_id, Some("0001"))
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
  assert_eq(a.playback_duration, Some({ units: 400, timescale: 48000, }))
  assert_eq(a.bitrate, Some(1536000L))
  assert_eq(a.title, None)
  assert_eq(a.language, None)
  assert_eq(report.duration, Some({ units: 400, timescale: 48000, }))
  // 1.3：PCM 的 stream_size = 采样数 × 块对齐；块对齐恒定 → bitrate_mode cbr（轨级与容器级）
  assert_eq(a.stream_size, Some(1600L))
  assert_eq(a.bitrate_mode, Some("cbr"))
  assert_eq(report.bitrate_mode, Some("cbr"))
  // 总码率：整个文件 × 8 ÷ 时长
  let total = data.length().to_int64()
  assert_eq(report.bitrate, Some(total * 8L * 120L))
  assert_eq(report.tags, [])
  assert_eq(report.chapters, [])
  assert_eq(
    report.to_json_string(indent=0),
    "{\"schema_version\":\"1.7\",\"container\":{\"kind\":\"riff\",\"label\":\"WAV\",\"form_type\":\"WAVE\"}," +
    "\"file_size\":1644,\"duration\":{\"units\":400,\"timescale\":48000},\"bitrate\":1578240,\"profile\":null,\"is_streamable\":null,\"created\":null,\"modified\":null,\"tags\":[]," +
    "\"tracks\":[{\"kind\":\"audio\",\"id\":1,\"codec\":\"pcm_s16le\",\"codec_id\":\"0001\",\"title\":null," +
    "\"language\":null,\"duration\":{\"units\":400,\"timescale\":48000},\"playback_duration\":{\"units\":400,\"timescale\":48000}," +
    "\"bitrate\":1536000,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":48000,\"bit_depth\":16,\"samples\":400,\"block_align\":4,\"stream_size\":1600,\"bitrate_mode\":\"cbr\"}],\"chapters\":[],\"bitrate_mode\":\"cbr\"}",
  )
}

///|
async test "编码名：PCM / IEEE float 按位深和端序，A-law / ADPCM / MP3 / AAC 用常见名，认不出是 None" {
  let cases : Array[(Int32, Int32, String?, String)] = [
    (1, 8, Some("pcm_u8"), "0001"),
    (1, 16, Some("pcm_s16le"), "0001"),
    (1, 24, Some("pcm_s24le"), "0001"),
    (1, 32, Some("pcm_s32le"), "0001"),
    (3, 32, Some("pcm_f32le"), "0003"),
    (3, 64, Some("pcm_f64le"), "0003"),
    (6, 8, Some("pcm_alaw"), "0006"),
    (7, 8, Some("pcm_mulaw"), "0007"),
    (2, 4, Some("adpcm_ms"), "0002"),
    (0x11, 4, Some("adpcm_ima_wav"), "0011"),
    (0x55, 0, Some("mp3"), "0055"),
    (0xFF, 0, Some("aac"), "00ff"),
    (0x42, 16, None, "0042"),
  ]
  for (tag, bits, codec, codec_id) in cases {
    let data = wv_wave(
      wv_chunk(b"fmt ", wv_fmt(tag~, bits~)) +
      wv_chunk(b"data", Bytes::make(64, b'\x00')),
    )
    let a = wv_audio(wv_probe(data))
    assert_eq(a.codec, codec)
    assert_eq(a.codec_id, Some(codec_id))
    assert_eq(a.channels, Some(2))
    assert_eq(a.sample_rate, Some(48000))
  }
}

///|
async test "RIFX 大端：字段按大端读，编码名带 be，codec_id 不变" {
  let payload = Bytes::make(1600, b'\x00')
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1, be=true), be=true) +
    wv_chunk(b"data", payload, be=true),
    kind=b"RIFX",
    be=true,
  )
  let report = wv_probe(data)
  assert_eq(report.container.label(), "WAV")
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16be"))
  assert_eq(a.codec_id, Some("0001"))
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
}

///|
async test "样本数：PCM 以 data 为准（fact 不一致也不听 fact）；压缩格式只认 fact" {
  // PCM：data 400 帧，fact 写 100 → 400
  let pcm = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"fact", wv_le32(100L)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a = wv_audio(wv_probe(pcm))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
  // A-law 8 kHz：data 1000 字节（帧长 1），fact 1000 → 1000；data 对压缩格式不证样本数
  let alaw = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=6, channels=1, rate=8000L, bits=8)) +
    wv_chunk(b"fact", wv_le32(1000L)) +
    wv_chunk(b"data", Bytes::make(1000, b'\x55')),
  )
  let a = wv_audio(wv_probe(alaw))
  assert_eq(a.duration, Some({ units: 1000, timescale: 8000, }))
  assert_eq(a.playback_duration, Some({ units: 1000, timescale: 8000, }))
  assert_eq(a.bitrate, Some(64000L))
  // 没有 fact 的压缩格式：时长、码率都留空，其他事实照报
  let nofact = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=6, channels=1, rate=8000L, bits=8)) +
    wv_chunk(b"data", Bytes::make(1000, b'\x55')),
  )
  let report = wv_probe(nofact)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_alaw"))
  assert_eq(a.duration, None)
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // 压缩格式 data 截断但 fact 在：时长按 fact，码率留空
  let cut = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=6, channels=1, rate=8000L, bits=8)) +
    wv_chunk(b"fact", wv_le32(1000L)) +
    b"data" +
    wv_le32(4000L) +
    Bytes::make(1000, b'\x55'),
    size=0xFFFFFFFFL,
  )
  let a = wv_audio(wv_probe(cut))
  assert_eq(a.duration, Some({ units: 1000, timescale: 8000, }))
  assert_eq(a.bitrate, None)
}

///|
async test "截断：data 声明 4000 字节只有 1600 → 时长、码率留空；格式事实照报" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(4000L) +
    Bytes::make(1600, b'\x00'),
    size=0xFFFFFFFFL,
  )
  let report = wv_probe(data)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.channels, Some(2))
  assert_eq(a.duration, None)
  assert_eq(a.playback_duration, None)
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // 声明恰好等于剩余：完整，400 帧
  let exact = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(1600L) +
    Bytes::make(1600, b'\x00'),
    size=0xFFFFFFFFL,
  )
  assert_eq(
    wv_audio(wv_probe(exact)).duration,
    Some({ units: 400, timescale: 48000, }),
  )
  // 载荷多出半个帧（1602 字节）：按整帧算 400
  let partial = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1602, b'\x00')),
  )
  assert_eq(
    wv_audio(wv_probe(partial)).duration,
    Some({ units: 400, timescale: 48000, }),
  )
}

///|
async test "顺序变化与坏 fmt：10 字节 fmt 不认、后面的好 fmt 生效；fmt / fact 在 data 之后也读；第二个 fmt 不覆盖" {
  let bad_fmt = wv_chunk(b"fmt ", wv_fmt(tag=1)[:10].to_owned())
  let good = wv_chunk(b"fmt ", wv_fmt(tag=1))
  let later = wv_chunk(b"fmt ", wv_fmt(tag=1, bits=8))
  let data = wv_wave(
    bad_fmt +
    good +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')) +
    wv_chunk(b"fact", wv_le32(7L)) +
    later,
  )
  let a = wv_audio(wv_probe(data))
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.bit_depth, Some(16))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
  // 只有坏 fmt：没有轨
  let only_bad = wv_wave(bad_fmt + wv_chunk(b"data", Bytes::make(16, b'\x00')))
  let report = wv_probe(only_bad)
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.duration, None)
  // 完全没有 fmt，只有 data：没有轨
  let none = wv_wave(wv_chunk(b"data", Bytes::make(16, b'\x00')))
  assert_eq(wv_probe(none).tracks.length(), 0)
}

///|
async test "奇数块、未知块、多余块：填充字节跳过，fmt 在它们之后照常读；LIST 不是 INFO 的不收" {
  let data = wv_wave(
    wv_chunk(b"junk", b"abc") +
    wv_chunk(b"LIST", b"adtl" + wv_chunk(b"labl", b"\x01\x00\x00\x00x")) +
    wv_chunk(b"cue ", wv_zeros(24)) +
    wv_chunk(b"pcm ", wv_zeros(0)) +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"bext", b"short") +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')) +
    wv_chunk(b"pad ", b"z") +
    wv_chunk(b"fact", wv_le32(1L)),
  )
  let report = wv_probe(data)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
  assert_eq(report.tags.length(), 0)
}

///|
async test "WAVE_FORMAT_EXTENSIBLE：标准 GUID 认 PCM / float，有效位深优先；非标准 GUID 编码 None 但 GUID 进 codec_id" {
  let pcm = wv_wave(
    wv_chunk(b"fmt ", wv_ext_fmt(valid=20, guid=wv_ks_guid(b'\x01'))) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a = wv_audio(wv_probe(pcm))
  assert_eq(a.codec, Some("pcm_s24le"))
  assert_eq(a.bit_depth, Some(20))
  assert_eq(a.channels, Some(2))
  assert_eq(a.codec_id, Some("00000001-0000-0010-8000-00aa00389b71"))
  // 24 位双声道帧长 6：1600 ÷ 6 = 266 帧
  assert_eq(a.duration, Some({ units: 266, timescale: 48000, }))
  // float 64 位
  let flt = wv_wave(
    wv_chunk(b"fmt ", wv_ext_fmt(valid=64, guid=wv_ks_guid(b'\x03'), bits=64)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a = wv_audio(wv_probe(flt))
  assert_eq(a.codec, Some("pcm_f64le"))
  assert_eq(a.bit_depth, Some(64))
  assert_eq(a.codec_id, Some("00000003-0000-0010-8000-00aa00389b71"))
  // 有效位深大于容器位深：不合理，按容器位深报
  let odd = wv_wave(
    wv_chunk(b"fmt ", wv_ext_fmt(valid=32, guid=wv_ks_guid(b'\x01'))) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  assert_eq(wv_audio(wv_probe(odd)).bit_depth, Some(24))
  // 非标准 GUID 尾部：编码认不出，codec_id 是 GUID 文本，位深等事实照报
  let nonstd = Bytes::from_array([b'\x01', b'\x00']) +
    b"\x00\x00\xFF\xFF\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"
  let weird = wv_wave(
    wv_chunk(b"fmt ", wv_ext_fmt(valid=24, guid=nonstd)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a = wv_audio(wv_probe(weird))
  assert_eq(a.codec, None)
  assert_eq(a.codec_id, Some("00000001-ffff-0010-8000-00aa00389b71"))
  assert_eq(a.bit_depth, Some(24))
  assert_eq(a.channels, Some(2))
  // extensible 但扩展不足 22 字节：按没扩展处理，tag 是 0xfffe、编码认不出
  let short = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=0xFFFE) + wv_le16(10)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')),
  )
  let a = wv_audio(wv_probe(short))
  assert_eq(a.codec, None)
  assert_eq(a.codec_id, Some("fffe"))
  assert_eq(a.bit_depth, Some(16))
}

///|
async test "RF64：data 的 0xFFFFFFFF 用 ds64 的 64 位长度；fact 的 0xFFFFFFFF 不信；ds64 的样本数给压缩格式" {
  let ds64 = wv_chunk(
    b"ds64",
    wv_le64(1632L) + wv_le64(1600L) + wv_le64(400L) + wv_le32(0L),
  )
  let data = wv_wave(
    ds64 +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"fact", wv_le32(0xFFFFFFFFL)) +
    b"data" +
    wv_le32(0xFFFFFFFFL) +
    Bytes::make(1600, b'\x00'),
    kind=b"RF64",
    size=0xFFFFFFFFL,
  )
  let a = wv_audio(wv_probe(data))
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.duration, Some({ units: 400, timescale: 48000, }))
  assert_eq(a.bitrate, Some(1536000L))
  // 压缩格式：ds64 的样本数 1234 当 fact 用
  let ds64b = wv_chunk(
    b"ds64",
    wv_le64(1000L) + wv_le64(1234L) + wv_le64(1234L) + wv_le32(0L),
  )
  let alaw = wv_wave(
    ds64b +
    wv_chunk(b"fmt ", wv_fmt(tag=6, channels=1, rate=8000L, bits=8)) +
    b"data" +
    wv_le32(0xFFFFFFFFL) +
    Bytes::make(1234, b'\x55'),
    kind=b"RF64",
    size=0xFFFFFFFFL,
  )
  let a = wv_audio(wv_probe(alaw))
  assert_eq(a.duration, Some({ units: 1234, timescale: 8000, }))
  assert_eq(a.bitrate, Some(64000L))
  // ds64 声明的长度超出文件：按截断，data 不证样本数；但 ds64 的样本数（5000）当 fact 用
  let ds64c = wv_chunk(
    b"ds64",
    wv_le64(1000L) + wv_le64(5000L) + wv_le64(5000L) + wv_le32(0L),
  )
  let over = wv_wave(
    ds64c +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(0xFFFFFFFFL) +
    Bytes::make(1600, b'\x00'),
    kind=b"RF64",
    size=0xFFFFFFFFL,
  )
  let a = wv_audio(wv_probe(over))
  assert_eq(a.duration, Some({ units: 5000, timescale: 48000, }))
  assert_eq(a.bitrate, None)
  // ds64 的长度和样本数最高字节置位（Int64 放不下）：当不可信，不用
  let ds64d = wv_chunk(
    b"ds64",
    wv_le64(1000L) +
    (wv_zeros(7) + b"\x80") +
    (wv_zeros(7) + b"\x80") +
    wv_le32(0L),
  )
  let bad64 = wv_wave(
    ds64d +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(0xFFFFFFFFL) +
    Bytes::make(1600, b'\x00'),
    kind=b"RF64",
    size=0xFFFFFFFFL,
  )
  let a = wv_audio(wv_probe(bad64))
  assert_eq(a.duration, None)
  // 普通 RIFF 里出现 ds64：不认，data 的 0xFFFFFFFF 仍按截断
  let plain = wv_wave(
    ds64 +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    b"data" +
    wv_le32(0xFFFFFFFFL) +
    Bytes::make(1600, b'\x00'),
    size=0xFFFFFFFFL,
  )
  assert_eq(wv_audio(wv_probe(plain)).duration, None)
}

///|
async test "LIST/INFO 标签：顺序照文件；NUL 截断、去尾空白、控制字符和双向符换 ?、UTF-8 保留、空值不收、奇数小块填充" {
  let data = wv_wave(
    wv_info([
      (b"INAM", b"\xE6\xA0\x87\xE9\xA2\x98\xE4\xB8\x80"), // 标题一
      (b"IART", b"Artist\x00pad"),
      (b"ICRD", b"2024   "),
      (b"IGNR", b"red\x1b[31m"),
      (b"ISFT", b"\xE2\x80\xAE"),
      (b"ICMT", b""),
      (b"ZZZZ", b"odd"),
      (b"IPRD", b"P"),
    ]) +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(16, b'\x00')),
  )
  let report = wv_probe(data)
  assert_eq(wv_tags(report), [
    ("INAM", "标题一"),
    ("IART", "Artist"),
    ("ICRD", "2024"),
    ("IGNR", "red?[31m"),
    ("ISFT", "?"),
    ("ZZZZ", "odd"),
    ("IPRD", "P"),
  ])
  // 小块长度超出 LIST 体：截到已读部分，后面的不读
  let truncated = wv_wave(
    wv_chunk(b"LIST", b"INFO" + b"INAM" + wv_le32(100L) + b"abc") +
    wv_chunk(b"fmt ", wv_fmt(tag=1)),
  )
  assert_eq(wv_tags(wv_probe(truncated)), [("INAM", "abc")])
}

///|
async test "标签上限：INFO 小块再多也只收 256 条；单值超长截到 4096 字符" {
  let subs : Array[(Bytes, Bytes)] = []
  for i in 0..<300 {
    subs.push((b"INAM", b"v" + Bytes::from_array([(48 + i % 10).to_byte()])))
  }
  let many = wv_wave(wv_info(subs) + wv_chunk(b"fmt ", wv_fmt(tag=1)))
  let report = wv_probe(many)
  assert_eq(report.tags.length(), 256)
  assert_eq(report.tags[255].value, "v5")
  let long = wv_wave(
    wv_info([(b"ICMT", Bytes::make(10000, b'a'))]) +
    wv_chunk(b"fmt ", wv_fmt(tag=1)),
  )
  let report = wv_probe(long)
  assert_eq(report.tags.length(), 1)
  assert_eq(report.tags[0].value.length(), 4096)
}

///|
async test "bext：文本字段、时间参考、版本、UMID 十六进制、CodingHistory；空字段和全 0 UMID 不收；不足 602 字节不读" {
  let data = wv_wave(wv_chunk(b"bext", wv_bext()))
  let report = wv_probe(data)
  assert_eq(wv_tags(report), [
    ("bext.Description", "Scene 1 take 2"),
    ("bext.Originator", "Sound Dept"),
    ("bext.OriginatorReference", "REF001"),
    ("bext.OriginationDate", "2024-01-15"),
    ("bext.OriginationTime", "10:20:30"),
    ("bext.TimeReference", "4294967312"),
    ("bext.Version", "1"),
    ("bext.UMID", "01" + "00".repeat(63)),
    ("bext.CodingHistory", "A=PCM,F=48000\r\nB=L"),
  ])
  assert_eq(report.tracks.length(), 0)
  // 空字段、全 0 UMID、没有 CodingHistory
  let empty = wv_wave(
    wv_chunk(
      b"bext",
      wv_bext(
        description=b"",
        originator=b"",
        reference=b"",
        date=b"",
        time=b"",
        time_ref_low=0L,
        time_ref_high=0L,
        umid=b"\x00",
        history=b"",
      )[:602].to_owned(),
    ),
  )
  assert_eq(wv_tags(wv_probe(empty)), [
    ("bext.TimeReference", "0"),
    ("bext.Version", "1"),
  ])
  // 不足 602 字节
  let short = wv_wave(wv_chunk(b"bext", wv_bext()[:600].to_owned()))
  assert_eq(wv_tags(wv_probe(short)), [])
}

///|
async test "iXML：整段文本进一条 iXML 标签，换行保留、控制字符换 ?" {
  let xml = b"<BWFXML><PROJECT>\xE4\xB8\xAD\xE6\x96\x87</PROJECT>\x07</BWFXML>\x00"
  let report = wv_probe(wv_wave(wv_chunk(b"iXML", xml)))
  assert_eq(wv_tags(report), [
    ("iXML", "<BWFXML><PROJECT>中文</PROJECT>?</BWFXML>"),
  ])
}

///|
async test "AVI 不是 WAV：RIFF/AVI 只报容器，没有轨、标签，不进 WAV 遍历" {
  let hdrl = wv_chunk(b"LIST", b"hdrl" + wv_chunk(b"avih", wv_zeros(56)))
  let data = b"RIFF" +
    wv_le32((hdrl.length() + 4).to_int64()) +
    b"AVI " +
    hdrl +
    wv_zeros(200)
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(report.container.label(), "AVI")
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.tags.length(), 0)
  assert_eq(report.duration, None)
  assert_eq(report.bitrate, None)
  // 只读了文件头（16 + 512 以内），没有按 chunk 遍历
  assert_true(cr.reads <= 2)
  assert_true(cr.bytes <= 528L)
}

///|
async test "读量有界：1 MiB data 只读文件头和 chunk 头；单次读 ≤ 512" {
  let data = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1048576, b'\x00')),
  )
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 262144, timescale: 48000, }))
  assert_true(cr.bytes <= 528L)
  assert_true(cr.max_len <= 512)
  assert_true(cr.reads <= 2)
}

///|
async test "文件头窗口之外的 chunk 头从 reader 读：300 个空块之后的 fmt 照常读到" {
  let mut body : Bytes = b""
  for _ in 0..<300 {
    body = body + wv_chunk(b"junk", b"")
  }
  body = body +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00'))
  let data = wv_wave(body)
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(wv_audio(report).duration, Some({ units: 400, timescale: 48000, }))
  // 文件头 528 + 窗口外每个 chunk 头 8 字节 + fmt 体 16
  assert_true(cr.bytes < 4096L)
  assert_true(cr.max_len <= 512)
}

///|
async test "chunk 数上限：5000 个空块之后的 fmt 不再读，没有轨；读量有界" {
  let mut body : Bytes = b""
  for _ in 0..<5000 {
    body = body + wv_chunk(b"junk", b"")
  }
  body = body +
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00'))
  let data = wv_wave(body)
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  assert_eq(report.tracks.length(), 0)
  // 文件头 528 + 最多 4096 个 chunk 头 × 8
  assert_true(cr.bytes <= 528L + 4096L * 8L)
}

///|
async test "畸形尺寸：块长 0xFFFFFFF0 停在文件尾；RIFF 根长度 4 不遍历；根长度 0xFFFFFFFF 到文件尾" {
  let fmt = wv_chunk(b"fmt ", wv_fmt(tag=1))
  // 块长超大：之后的内容不解析
  let huge = wv_wave(
    b"junk" + wv_le32(0xFFFFFFF0L) + wv_zeros(16) + fmt,
    size=0xFFFFFFFFL,
  )
  assert_eq(wv_probe(huge).tracks.length(), 0)
  // RIFF 根长度只到 WAVE：后面有 fmt 也不当 chunk
  let tiny_root = wv_wave(fmt, size=4L)
  assert_eq(wv_probe(tiny_root).tracks.length(), 0)
  // 根长度 0xFFFFFFFF：按到文件尾遍历
  let big_root = wv_wave(
    fmt + wv_chunk(b"data", Bytes::make(1600, b'\x00')),
    size=0xFFFFFFFFL,
  )
  assert_eq(wv_audio(wv_probe(big_root)).codec, Some("pcm_s16le"))
  // 根长度小于 4：不可信，到文件尾
  let zero_root = wv_wave(
    fmt + wv_chunk(b"data", Bytes::make(1600, b'\x00')),
    size=0L,
  )
  assert_eq(wv_audio(wv_probe(zero_root)).codec, Some("pcm_s16le"))
}

///|
async test "小文件与边界：空文件、只有 RIFF、只有根头、没有 data、data 为空" {
  assert_true(wv_probe(b"").container == @moodiainfo.Container::Unknown)
  let riff_only = wv_probe(b"RIFF")
  assert_eq(riff_only.container.label(), "????")
  assert_eq(riff_only.tracks.length(), 0)
  let head_only = wv_probe(b"RIFF" + wv_le32(4L) + b"WAVE")
  assert_eq(head_only.container.label(), "WAV")
  assert_eq(head_only.tracks.length(), 0)
  // 有 fmt 没有 data：轨道照报，时长留空
  let no_data = wv_probe(wv_wave(wv_chunk(b"fmt ", wv_fmt(tag=1))))
  let a = wv_audio(no_data)
  assert_eq(a.codec, Some("pcm_s16le"))
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
  // data 为空：时长 0，码率留空
  let empty_data = wv_probe(
    wv_wave(wv_chunk(b"fmt ", wv_fmt(tag=1)) + wv_chunk(b"data", b"")),
  )
  let report = empty_data
  let a = wv_audio(report)
  assert_eq(a.duration, Some({ units: 0, timescale: 48000, }))
  assert_eq(a.bitrate, None)
  assert_eq(report.duration, Some({ units: 0, timescale: 48000, }))
  assert_eq(report.bitrate, None)
}

///|
async test "没有 fmt 但有标签：没有轨，标签照收" {
  let report = wv_probe(
    wv_wave(wv_info([(b"INAM", b"only tags")]) + wv_chunk(b"data", b"\x00\x00")),
  )
  assert_eq(report.tracks.length(), 0)
  assert_eq(wv_tags(report), [("INAM", "only tags")])
}

///|
async test "压缩格式没有 fact：时长、码率留空，格式事实照报（mp3 位深 0 当没给）" {
  let report = wv_probe(
    wv_wave(
      wv_chunk(b"fmt ", wv_fmt(tag=0x55, channels=2, rate=44100L, bits=0)) +
      wv_chunk(b"data", Bytes::make(418, b'\xFF')),
    ),
  )
  let a = wv_audio(report)
  assert_eq(a.codec, Some("mp3"))
  assert_eq(a.codec_id, Some("0055"))
  assert_eq(a.channels, Some(2))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.bit_depth, None)
  assert_eq(a.duration, None)
  assert_eq(a.bitrate, None)
}

///|
async test "第二个 data 不覆盖第一个；fmt 在 RIFX 下 extensible 的 GUID 仍按小端读" {
  let two = wv_wave(
    wv_chunk(b"fmt ", wv_fmt(tag=1)) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00')) +
    wv_chunk(b"data", Bytes::make(8000, b'\x00')),
  )
  assert_eq(
    wv_audio(wv_probe(two)).duration,
    Some({ units: 400, timescale: 48000, }),
  )
  let rifx = wv_wave(
    wv_chunk(
      b"fmt ",
      wv_ext_fmt(valid=20, guid=wv_ks_guid(b'\x01'), be=true),
      be=true,
    ) +
    wv_chunk(b"data", Bytes::make(1600, b'\x00'), be=true),
    kind=b"RIFX",
    be=true,
  )
  let a = wv_audio(wv_probe(rifx))
  assert_eq(a.codec, Some("pcm_s24be"))
  assert_eq(a.bit_depth, Some(20))
  assert_eq(a.codec_id, Some("00000001-0000-0010-8000-00aa00389b71"))
}
