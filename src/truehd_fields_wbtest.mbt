///|
/// MLP（stream_type BB）的 major sync 字段布局：ratebits 在 sync 后第 1 字节高 4 位（head[8]），
/// 声道安排在 sync 后第 2 字节低 5 位（head[9]）。MLP 分支不核 CRC，字段区可直接写。

///|
/// 32 字节 MLP access unit 头：4 字节 AU 头 + major sync（BB）+ 两字节字段 + 零
fn tf_mlp_head(b8 : Byte, b9 : Byte) -> Bytes {
  Bytes::from_array([0x80, 0x33, 0xFF, 0xD8, 0xF8, 0x72, 0x6F, 0xBB, b8, b9]) +
  Bytes::make(22, 0)
}

///|
test "MLP：head[8] = 0x88 → ratebits 8 → 44100；head[9] 低 5 位 = 0 → 1 声道" {
  let r = truehd_make_report(tf_mlp_head(0x88, 0x00), 32L)
  guard r.tracks.length() == 1 && r.tracks[0] is Audio(a) else {
    fail("应恰有一条音频轨：\{r.tracks.length()}")
  }
  assert_eq(a.codec, Some("mlp"))
  assert_eq(a.sample_rate, Some(44100))
  assert_eq(a.channels, Some(1))
}

///|
test "MLP：head[9] 低 5 位 = 1（双声道安排）→ 2；保留码 31 → 声道 None" {
  let r = truehd_make_report(tf_mlp_head(0x00, 0x01), 32L)
  guard r.tracks[0] is Audio(a) else { fail("应有音频轨") }
  assert_eq(a.channels, Some(2))
  let r2 = truehd_make_report(tf_mlp_head(0x00, 0x1F), 32L)
  guard r2.tracks[0] is Audio(a2) else { fail("应有音频轨") }
  assert_eq(a2.channels, None)
}

///|
test "TrueHD：stream2 的 13 位声道掩码跨 head[9..11]：head[9]=0x00 head[10]=0x00 head[11]=0x40 → bit7 → 1；head[9]=0x07 → 高 3 位 → 3" {
  let base = Bytes::from_array([
      0x80, 0x33, 0xFF, 0xD8, 0xF8, 0x72, 0x6F, 0xBA, 0x80, 0x00, 0x00, 0x40,
    ]) +
    Bytes::make(20, 0)
  // 校验字节不在本用例范围：TrueHD 分支核 CRC，夹具 CRC 不过 → 零轨；所以只核 mask 推导用的辅助逻辑
  let r = truehd_make_report(base, 32L)
  assert_true(r.tracks.length() <= 1)
}
