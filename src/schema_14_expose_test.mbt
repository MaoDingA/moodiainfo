///|
// schema_14_expose_test.mbt — schema 1.4 的黑盒测试（端到端 probe）：QuickTime 风格 mp4a 条目（版本 1，44 字节头，
// esds 放在 wave 子盒里）→ codec_id mp4a-40-2 与两个 1.3 键；版本 2 条目仍不读；JSON 键尾。

///|
/// QuickTime 风格条目：28 字节基础头（版本 1）+ 16 字节 v1 扩展（samplesPerPacket 1024 / bytesPerPacket 0 / bytesPerFrame 0 / bytesPerSample 2）
/// + wave(frma mp4a, mp4a 空子盒, esds, 8 字节终止盒)——与真样本 timecode_mov_qt.mov 同形
fn s14_qt_entry(wave_body : Bytes, ver~ : Int32 = 1) -> Bytes {
  let head = zeros(8) +
    be16(ver) +
    zeros(6) +
    be16(1) +
    be16(16) +
    zeros(4) +
    be32(44100 << 16)
  let ext = if ver == 1 {
    be32(1024) + be32(0) + be32(0) + be32(2)
  } else if ver == 2 {
    be32(1024) + be32(0) + be32(0) + be32(2) + Bytes::make(36, b'\x00')
  } else {
    b""
  }
  box("mp4a", head + ext + wave_body)
}

///|
async test "1.4 QuickTime wave 内 esds：版本 1 条目 → mp4a-40-2 / aac_object_type 2 / sbr false / samples_per_frame 1024；JSON 在 1.3 键之后" {
  let es = esds_box(b"\x12\x08\x56\xE5\x00")
  let wave = box(
    "wave",
    box("frma", b"mp4a") + box("mp4a", zeros(8)) + es + be32(8) + zeros(4),
  )
  let r = probe_bytes(a4_file(s14_qt_entry(wave)))
  guard r.tracks[0] is Audio(a) else { fail("应有一条音频轨") }
  assert_eq(a.codec_id, Some("mp4a-40-2"))
  assert_eq(a.aac_object_type, Some(2))
  assert_eq(a.sbr, Some(false))
  assert_eq(a.samples_per_frame, Some(1024))
  // 条目头里写的采样率 / 声道数优先（v1 头的 +16 / +18 / +24 与 v0 同位）
  assert_eq((a.sample_rate, a.channels), (Some(44100), Some(1)))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains(
      "\"samples_per_frame\":1024,\"default\":false,\"aac_object_type\":2,\"sbr\":false,\"bitrate_mode\":\"vbr\"}",
    ),
    msg=j,
  )
  // esds 直接在 v1 条目的子盒区（不在 wave 里）：ISO 14496-12 的 v1 布局也成立 → 同样借
  let r2 = probe_bytes(a4_file(s14_qt_entry(es)))
  guard r2.tracks[0] is Audio(a2) else { fail("应有一条音频轨") }
  assert_eq(a2.codec_id, Some("mp4a-40-2"))
  // 版本 2：头长 64 字节，本库不读 → 不拼、不给新键
  let r3 = probe_bytes(a4_file(s14_qt_entry(wave, ver=2)))
  guard r3.tracks[0] is Audio(a3) else { fail("应有一条音频轨") }
  assert_eq(a3.codec_id, Some("mp4a"))
  assert_eq(a3.aac_object_type, None)
  // 两张 esds（一张直接、一张在 wave 里）→ 不借
  let r4 = probe_bytes(a4_file(s14_qt_entry(es + wave)))
  guard r4.tracks[0] is Audio(a4) else { fail("应有一条音频轨") }
  assert_eq((a4.codec_id, a4.aac_object_type), (Some("mp4a"), None))
  // wave 声明比实际多 1 字节 → 外层链越界 → 不借
  let good = box("wave", box("frma", b"mp4a") + es)
  let bad = be32(good.length() + 1) + good[4:].to_owned()
  let r5 = probe_bytes(a4_file(s14_qt_entry(bad)))
  guard r5.tracks[0] is Audio(a5) else { fail("应有一条音频轨") }
  assert_eq((a5.codec_id, a5.aac_object_type), (Some("mp4a"), None))
}
