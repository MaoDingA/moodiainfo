///|
// Audio 子元素截断不得误报（mkv_audio_trunc1）：黑盒，只用公开 probe + 公开字段 + JSON；编码器复用本包 mkv_apps_test.mbt 的 a_*。
// 依据 RFC 9559（X/验证记录/spec，只读）：§5.1.4.1.29.1 SamplingFrequency 0xB5 float 默认 8000、range > 0；
// §5.1.4.1.29.2 OutputSamplingFrequency 0x78B5 float；§5.1.4.1.29.3 Channels 0x9F uinteger 默认 1、range not 0；
// §5.1.4.1.29.4 BitDepth 0x6264 uinteger；§4.4（行 411–418）非零缺省的元素禁写空体＝写入端约束。
// 读取口径：截断（声明 > 0、体没读全）= 写了但坏（不当缺省、不当值）；完整空体（声明 0）既有语义不动
//（RFC 8794 §6.1 空元素取缺省）；显式 0 / 越界值 = 非法；没写 = 缺省。四种情形分别核。

///|
/// f32 常量：44100.0 = 47 2C 44 00；48000.0 = 47 3B 80 00（初版误写 47 BB 80 00 = 96000）；f64 44100.0 = 40 E5 88 80 00 00 00 00。
let at_f32_44100 : Bytes = b"\x47\x2C\x44\x00"

///|
let at_f32_48000 : Bytes = b"\x47\x3B\x80\x00"

///|
let at_f64_44100 : Bytes = b"\x40\xE5\x88\x80\x00\x00\x00\x00"

///|
/// 一条音频轨：TrackType 2 + CodecID + Audio(0xE1) 体由调用方给。
fn at_track(n : Int64, codec : Bytes, audio_body : Bytes) -> Bytes {
  a_el(
    0xAE,
    a_el(0xD7, a_u(n)) +
    a_el(0x83, a_u(2L)) +
    a_el(0x86, codec) +
    a_el(0xE1, audio_body),
  )
}

///|
fn at_file(tracks : Bytes) -> Bytes {
  a_file(a_info(a_el(0x2AD7B1, a_u(1000000L))) + a_el(0x1654AE6B, tracks))
}

///|
async fn at_probe(tracks : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(at_file(tracks)))
}

///|
/// 第 n 条轨的公开音频字段 (channels, sample_rate, bit_depth, codec)；不是音频轨就 fail。
fn at_audio(
  r : @moodiainfo.Report,
  n : Int32,
) -> (Int32?, Int32?, Int32?, String?) raise {
  guard r.tracks[n] is @moodiainfo.Track::Audio(a) else { fail("not audio") }
  (a.channels, a.sample_rate, a.bit_depth, a.codec)
}

///|
/// JSON 里第 n 条轨对象（从 {"kind":"audio" 起、到它的 "bit_depth":…} 止）——按轨切，不吃下一条轨的值。
fn at_track_json(json : String, nth~ : Int32 = 0) -> String raise {
  let mut from = 0
  for k = 0; k <= nth; k = k + 1 {
    guard json[from:].find("{\"kind\":\"audio\"") is Some(off) else {
      fail("no audio track")
    }
    from = from + off
    if k < nth {
      from = from + 16
    }
  }
  let rest = json[from:].to_owned()
  guard rest.find("\"bit_depth\":") is Some(bd) else { fail("no bit_depth") }
  let tail = rest[bd:].to_owned()
  guard tail.find("}") is Some(close) else { fail("no close") }
  rest[:bd + close + 1].to_owned()
}

///|
async test "audio trunc Channels：截断剩 1 / 剩 0 → null（不是 2、不是缺省 1）；显式 0 → null；没写 → 缺省 1；完整空体 → 既有语义 1" {
  let base = a_el(0xB5, at_f32_44100)
  let cut = at_probe(at_track(1L, b"A_AC3", base + b"\x9F\x82\x02"))
  assert_eq(at_audio(cut, 0).0, None)
  let cut0 = at_probe(at_track(1L, b"A_AC3", base + b"\x9F\x82"))
  assert_eq(at_audio(cut0, 0).0, None)
  let zero = at_probe(at_track(1L, b"A_AC3", base + b"\x9F\x81\x00"))
  assert_eq(at_audio(zero, 0).0, None)
  let full = at_probe(at_track(1L, b"A_AC3", base + b"\x9F\x81\x02"))
  assert_eq(at_audio(full, 0).0, Some(2))
  let absent = at_probe(at_track(1L, b"A_AC3", base))
  assert_eq(at_audio(absent, 0).0, Some(1))
  // 完整空体（声明 0）：既有语义 = 空元素取缺省 1（RFC 8794 §6.1）；RFC 9559 §4.4 禁写只是写入端约束
  let empty = at_probe(at_track(1L, b"A_AC3", base + b"\x9F\x80"))
  assert_eq(at_audio(empty, 0).0, Some(1))
  // JSON：截断轨的对象串精确到轨
  let j = cut.to_json_string(indent=0)
  assert_eq(
    at_track_json(j).contains(
      "\"channels\":null,\"sample_rate\":44100,\"bit_depth\":null,\"samples\":null}",
    ),
    true,
    msg=at_track_json(j),
  )
}

///|
async test "audio trunc BitDepth：PCM 轨截断剩 1 → bit_depth null、codec 不从坏值派生；完整 10 → 16 / pcm_s16le；没写 → null" {
  let base = a_el(0xB5, at_f32_44100) + a_el(0x9F, a_u(2L))
  let cut = at_probe(at_track(1L, b"A_PCM/INT/LIT", base + b"\x62\x64\x82\x10"))
  assert_eq((at_audio(cut, 0).2, at_audio(cut, 0).3), (None, None))
  let full = at_probe(
    at_track(1L, b"A_PCM/INT/LIT", base + b"\x62\x64\x81\x10"),
  )
  assert_eq(
    (at_audio(full, 0).2, at_audio(full, 0).3),
    (Some(16), Some("pcm_s16le")),
  )
  let absent = at_probe(at_track(1L, b"A_PCM/INT/LIT", base))
  assert_eq((at_audio(absent, 0).2, at_audio(absent, 0).3), (None, None))
}

///|
async test "audio trunc SamplingFrequency：截断剩 4（合法正 f32≈7.17）→ null（不是 7、不是缺省 8000）；剩 0 → null；显式 0 → null；没写 → 8000；完整空体 → 既有语义 8000；完整 f32 / f64 → 44100" {
  let cut = at_probe(at_track(1L, b"A_AC3", b"\xB5\x88\x40\xE5\x88\x80"))
  assert_eq(at_audio(cut, 0).1, None)
  let cut0 = at_probe(at_track(1L, b"A_AC3", b"\xB5\x88"))
  assert_eq(at_audio(cut0, 0).1, None)
  let zero = at_probe(at_track(1L, b"A_AC3", b"\xB5\x84\x00\x00\x00\x00"))
  assert_eq(at_audio(zero, 0).1, None)
  let absent = at_probe(at_track(1L, b"A_AC3", b""))
  assert_eq(at_audio(absent, 0).1, Some(8000))
  let empty = at_probe(at_track(1L, b"A_AC3", b"\xB5\x80"))
  assert_eq(at_audio(empty, 0).1, Some(8000))
  let f32 = at_probe(at_track(1L, b"A_AC3", a_el(0xB5, at_f32_44100)))
  assert_eq(at_audio(f32, 0).1, Some(44100))
  let f64 = at_probe(at_track(1L, b"A_AC3", a_el(0xB5, at_f64_44100)))
  assert_eq(at_audio(f64, 0).1, Some(44100))
}

///|
async test "audio trunc OutputSamplingFrequency：截断 → 不采信。来源核清：Sampling 完整 44100 → 44100（来自 Sampling）；Sampling 没写 → 8000（来自 Sampling 的规范缺省，Output 坏不给值）；完整 Output 48000 → 48000（输出优先）" {
  let with_sampling = at_probe(
    at_track(
      1L,
      b"A_AC3",
      a_el(0xB5, at_f32_44100) + b"\x78\xB5\x88\x40\xE5\x88\x80",
    ),
  )
  assert_eq(at_audio(with_sampling, 0).1, Some(44100))
  let only_out_bad = at_probe(
    at_track(1L, b"A_AC3", b"\x78\xB5\x88\x40\xE5\x88\x80"),
  )
  // 来源：SamplingFrequency 没写 → 规范缺省 8000；OutputSamplingFrequency 截断不采信（不是残值 7）
  assert_eq(at_audio(only_out_bad, 0).1, Some(8000))
  let out_ok = at_probe(
    at_track(
      1L,
      b"A_AC3",
      a_el(0xB5, at_f32_44100) + a_el(0x78B5, at_f32_48000),
    ),
  )
  assert_eq(at_audio(out_ok, 0).1, Some(48000))
}

///|
async test "audio trunc 两轨不同值分别验：轨 1 44100 + 声道截断，轨 2 48000 / 2 声道 → 公开字段与按轨切出的 JSON 各是各的" {
  let two = at_track(1L, b"A_AC3", a_el(0xB5, at_f32_44100) + b"\x9F\x82\x02") +
    at_track(2L, b"A_AC3", a_el(0xB5, at_f32_48000) + a_el(0x9F, a_u(2L)))
  let r = at_probe(two)
  assert_eq((at_audio(r, 0).0, at_audio(r, 0).1), (None, Some(44100)))
  assert_eq((at_audio(r, 1).0, at_audio(r, 1).1), (Some(2), Some(48000)))
  let j = r.to_json_string(indent=0)
  let j1 = at_track_json(j)
  let j2 = at_track_json(j, nth=1)
  assert_eq(j1.contains("\"id\":1,"), true, msg=j1)
  assert_eq(
    j1.contains(
      "\"channels\":null,\"sample_rate\":44100,\"bit_depth\":null,\"samples\":null}",
    ),
    true,
    msg=j1,
  )
  assert_eq(j2.contains("\"id\":2,"), true, msg=j2)
  assert_eq(
    j2.contains(
      "\"channels\":2,\"sample_rate\":48000,\"bit_depth\":null,\"samples\":null}",
    ),
    true,
    msg=j2,
  )
}

///|
async test "audio trunc 前值保留：Channels 完整 02 后截断重复 → 2；SamplingFrequency 完整 44100 后截断重复 → 44100" {
  let ch = at_probe(
    at_track(1L, b"A_AC3", a_el(0x9F, a_u(2L)) + b"\x9F\x82\x02"),
  )
  assert_eq(at_audio(ch, 0).0, Some(2))
  let hz = at_probe(
    at_track(
      1L,
      b"A_AC3",
      a_el(0xB5, at_f32_44100) + b"\xB5\x88\x40\xE5\x88\x80",
    ),
  )
  assert_eq(at_audio(hz, 0).1, Some(44100))
}

///|
/// 越界不收 / 完整会收：完整可报的轨（轨号 / 类型 / 编码 / 音频）作对照 → 收；同一轨但 TrackEntry 声明体比父体（Tracks）
/// 剩余多 1 字节 → TrackEntry 不完整、整条不收（既有口径）。
/// 原误例留证：初版用 AE 82 9F 81 02 00 当「整轨截断」——实际 TrackEntry 声明 2 已满、且没有轨号，空轨是缺轨号造成的，
/// 不能证明截断。
async test "audio trunc 整轨越界：TrackEntry 声明体比父体剩余多 1 → 不收；完整对照 → 收" {
  let good = at_track(
    1L,
    b"A_AC3",
    a_el(0xB5, at_f32_44100) + a_el(0x9F, a_u(2L)),
  )
  let ok = at_probe(good)
  assert_eq((ok.tracks.length(), at_audio(ok, 0).0), (1, Some(2)))
  // 越界：把 TrackEntry 的尺寸字节 +1（体不变），让声明比父体剩余多 1 字节
  // Bytes 没有下标赋值，用 makei 造一份「尺寸字节 +1」的副本
  let over = Bytes::makei(good.length(), fn(i) {
    if i == 1 {
      (good[1].to_int() + 1).to_byte()
    } else {
      good[i]
    }
  })
  let bad = at_probe(over)
  assert_eq(bad.tracks.length(), 0)
  let jb = bad.to_json_string(indent=0)
  assert_eq(jb.contains("\"tracks\":[]"), true, msg=jb)
}
