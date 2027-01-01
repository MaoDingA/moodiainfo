///|
// schema_13_expose_test.mbt — schema 1.3 新外露字段的黑盒测试（端到端 probe）：MP4 的 AAC 经 5 字节 ASC（显式 SBR 否定）
// → codec_id mp4a-40-2 / aac_object_type / sbr / samples_per_frame / bitrate_mode；MPEG 音频的 LAME 编码器串与索引类型 → 码率模式；
// JSON 键序与省略键。

///|
/// 真样本形状的 AAC：mp4a 条目 + esds（oti 0x40、max ≠ avg）+ 5 字节 DSI `12 08 56 E5 00`
async test "1.3 MP4 AAC 显式 SBR 否定：codec_id mp4a-40-2、aac_object_type 2、sbr false、samples_per_frame 1024、bitrate_mode vbr；JSON 在 1.2 键之后" {
  let r = probe_bytes(
    a4_file(a4_entry(0, 0, esds_box(b"\x12\x08\x56\xE5\x00"))),
  )
  guard r.tracks[0] is Audio(a) else { fail("应有一条音频轨") }
  assert_eq(a.codec_id, Some("mp4a-40-2"))
  assert_eq(a.aac_object_type, Some(2))
  assert_eq(a.sbr, Some(false))
  assert_eq(a.samples_per_frame, Some(1024))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.channels, Some(1))
  // 夹具 esds 的 maxBitrate 0x00010000 ≠ avgBitrate 0x00008000 → vbr；容器级由唯一音轨合成 → vbr
  assert_eq(a.bitrate_mode, Some("vbr"))
  assert_eq(r.bitrate_mode, Some("vbr"))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains(
      "\"samples_per_frame\":1024,\"default\":false,\"aac_object_type\":2,\"sbr\":false,\"bitrate_mode\":\"vbr\"}",
    ),
    msg=j,
  )
  // Report 级：四个 1.2 尺寸键（本夹具 stream_size = 文件大小）之后是容器级 bitrate_mode，键尾
  assert_true(
    j.contains("\"chapters\":[],\"stream_size\":528,\"bitrate_mode\":\"vbr\"}"),
    msg=j,
  )
  assert_false(j.contains("\"encoder\""), msg=j)
  assert_false(j.contains("\"container_version\""), msg=j)
  assert_true(j.has_prefix("{\"schema_version\":\"1.3\","), msg=j)
  // 没有 esds：asc 不解析成功就不拼、不给 aac_object_type / sbr / samples_per_frame，码率模式也不判
  let r2 = probe_bytes(a4_file(a4_entry(0, 0, b"")))
  guard r2.tracks[0] is Audio(a2) else { fail("应有一条音频轨") }
  assert_eq(a2.codec_id, Some("mp4a"))
  assert_eq(a2.aac_object_type, None)
  assert_eq(a2.sbr, None)
  assert_eq(a2.samples_per_frame, None)
  assert_eq(a2.bitrate_mode, None)
  assert_eq(r2.bitrate_mode, None)
}

///|
/// MPEG 音频：Info 索引 + LAME 扩展（Lavc63.1.）→ encoder "Lavc63.1."、bitrate_mode cbr；无索引、两帧不同码率 → vbr；容器级随音轨
async test "1.3 MP3 LAME 编码器串与码率模式：Info → cbr + encoder；帧链码率不同 → vbr；无 LAME → encoder None" {
  let info = mp3_info_lame(frames=2L, bytes=834L, lame=mp3_lame())
  let r = mp3_probe(
    mp3_frame(xing=info, mono=true) +
    mp3_frame(mono=true) +
    mp3_id3v1(title=b"t"),
  )
  let a = wv_audio(r)
  assert_eq(a.encoder, Some("Lavc63.1."))
  assert_eq(a.bitrate_mode, Some("cbr"))
  assert_eq(r.bitrate_mode, Some("cbr"))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"bitrate_mode\":\"cbr\",\"encoder\":\"Lavc63.1.\"}"),
    msg=j,
  )
  // Xing 索引（VBR）且无 LAME 扩展 → bitrate_mode vbr、encoder None（键省略）；容器级随音轨
  let xing = mp3_xing(frames=2L, bytes=834L)
  let r2 = mp3_probe(
    mp3_frame(xing~, mono=true) + mp3_frame(mono=true) + mp3_id3v1(title=b"t"),
  )
  let a2 = wv_audio(r2)
  assert_eq(a2.encoder, None)
  assert_eq(a2.bitrate_mode, Some("vbr"))
  assert_eq(r2.bitrate_mode, Some("vbr"))
  let j2 = r2.to_json_string(indent=0)
  assert_true(j2.contains("\"bitrate_mode\":\"vbr\"}"), msg=j2)
  assert_false(j2.contains("\"encoder\""), msg=j2)
}
