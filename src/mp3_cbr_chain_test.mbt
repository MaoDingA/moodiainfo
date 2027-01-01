///|
// mp3_cbr_chain_test.mbt — 无 Xing / Info / VBRI 索引的 MPEG 音频：有界帧链（每帧读 4 字节头、按帧长跳）正好收完音频区间 →
// 帧数 × 每帧采样 → 时长 / 采样数；全部帧同一码率索引（严格 CBR 互证）→ 码率 = 帧头声明值；中途变码率（VBR 无索引）→
// 时长照给、码率 = 实测字节 × 8 ÷ 时长；链收不到音频区间末尾（尾部垃圾 / 坏头 / 截断）→ 全部留空；有索引时以索引为准不走链。
// 黑盒经公开 probe；助手复用 mp3_test（mp3_header / mp3_frame / mp3_frame_len_128 / mp3_id3v1 / mp3_probe / wv_audio）。

///|
/// n 帧 CBR 裸流（每帧 = 帧头 + 零），无索引
fn mcb_frames(n : Int32, br_idx~ : Int32 = 9) -> Bytes {
  let mut out = b""
  let body : Int32 = mp3_frame_len_128().to_int() - 4
  for _i in 0..<n {
    out = out + mp3_header(br_idx~) + Bytes::makei(body, fn(_) { 0x00 })
  }
  out
}

///|
async test "MP3 裸 CBR 帧链：78 帧 128 kbps 44.1 kHz 正好收完 → 时长 78×1152/44100、samples 89856、码率 = 帧头声明 128000；容器时长 / 总码率同源；带 ID3v1 尾标时音频区间不含尾标、链正好收尾" {
  let data = mcb_frames(78)
  let report = mp3_probe(data)
  let a = wv_audio(report)
  assert_eq(a.codec, Some("mp3"))
  assert_eq(a.duration, Some({ units: 89856, timescale: 44100, }))
  assert_eq(a.playback_duration, Some({ units: 89856, timescale: 44100, }))
  assert_eq(a.samples, Some(89856L))
  assert_eq(a.bitrate, Some(128000L))
  assert_eq(report.duration, Some({ units: 89856, timescale: 44100, }))
  assert_eq(
    report.bitrate,
    Some(data.length().to_int64() * 8L * 44100L / 89856L),
  )
  // ID3v1 尾标：链正好在尾标前收完
  let with_v1 = data + mp3_id3v1(title=b"cbr", track=0, genre=255)
  let r2 = mp3_probe(with_v1)
  assert_eq(wv_audio(r2).duration, Some({ units: 89856, timescale: 44100, }))
  assert_eq(wv_audio(r2).bitrate, Some(128000L))
  assert_eq(wv_tags(r2), [("ID3v1.TITLE", "cbr")])
  // 两帧也算链（≥ 2）
  let r3 = mp3_probe(mcb_frames(2))
  assert_eq(wv_audio(r3).duration, Some({ units: 2304, timescale: 44100, }))
  assert_eq(wv_audio(r3).samples, Some(2304L))
}

///|
async test "MP3 帧链反例：尾部多 1 字节 / 中途坏头 / 截断末帧 → 时长 / 码率留空（轨照出）；中途变码率（无索引 VBR）→ 时长照给、码率为实测；有 Xing 索引 → 以索引为准（链不走）" {
  let good = mcb_frames(10)
  // 尾部多 1 字节：链收不到区间末尾
  let r1 = mp3_probe(good + b"\x00")
  assert_eq(wv_audio(r1).codec, Some("mp3"))
  assert_true(wv_audio(r1).duration is None)
  assert_true(wv_audio(r1).bitrate is None)
  // 中途坏头：第 5 帧头改成同步字坏
  let cut = mp3_frame_len_128() * 4L
  let bad = good[0:cut.to_int()].to_owned() +
    Bytes::from_array([0x00, 0x00, 0x00, 0x00]) +
    good[(cut + 4L).to_int():good.length()].to_owned()
  let r2 = mp3_probe(bad)
  assert_true(wv_audio(r2).duration is None)
  // 截断：末帧少 10 字节
  let r3 = mp3_probe(good[0:good.length() - 10].to_owned())
  assert_true(wv_audio(r3).duration is None)
  // VBR 无索引：第 3 帧起码率索引 8（112 kbps，帧长 144×112000÷44100 = 365）
  let f112 = mp3_header(br_idx=8) + Bytes::makei(361, fn(_) { 0x00 })
  let vbr = mcb_frames(2) + f112 + f112 + f112 + mcb_frames(3)
  let r4 = mp3_probe(vbr)
  let a4 = wv_audio(r4)
  // 2 + 3 + 3 = 8 帧；码率 = 实测字节 × 8 ÷ 时长
  assert_eq(a4.duration, Some({ units: 8L * 1152L, timescale: 44100, }))
  assert_eq(
    a4.bitrate,
    Some(vbr.length().to_int64() * 8L * 44100L / (8L * 1152L)),
  )
  // 有索引：索引 5 帧 / 2085 字节（与区间一致）→ 索引优先；链不触发（读量与旧一致：头窗 + 第二帧头）。
  // 1.4：Xing = VBR → 码率按音频帧字节（2085 − 索引帧 417）× 8 ÷ 源时长，四舍五入 = 102165
  let indexed = mp3_frame(xing=mp3_xing(frames=5L, bytes=2085L)) + mcb_frames(4)
  let r5 = mp3_probe(indexed)
  assert_eq(
    wv_audio(r5).duration,
    Some({ units: 5L * 1152L, timescale: 44100, }),
  )
  assert_eq(wv_audio(r5).bitrate, Some(102165L))
}
