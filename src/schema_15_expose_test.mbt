///|
// schema_15_expose_test.mbt — schema 1.5 的黑盒端到端：裸 AC-3 三帧链（bsmod 7 + acmod 2 → K）、JSON 键尾与省略键。

///|
/// 一帧 AC-3（48 kHz / frmsizecod 18 / bsid 8 / bsmod / acmod），零补到帧长（表 4.13 的字数 × 2）
fn s15e_frame(bsmod : Int32, acmod~ : Int32 = 2) -> Bytes {
  let head = ac3x_ac3_head(0, 18, acmod~)
  let words = ac3x_frame_words_18_48k()
  head[0:5].to_owned() +
  Bytes::from_array([((8 << 3) | bsmod).to_byte()]) +
  head[6:].to_owned() +
  Bytes::make(words * 2 - 16, b'\x00')
}

///|
fn ac3x_frame_words_18_48k() -> Int32 {
  960
}

///|
async test "1.5 裸 AC-3：bsmod 7 + acmod 2 → ac3_service_kind K；bsmod 0 → CM；JSON 在 encoder 之后、缺证不写；schema_version 1.5" {
  let (r, _) = ac3x_probe(s15e_frame(7) + s15e_frame(7) + s15e_frame(7))
  guard r.tracks[0] is Audio(a) else { fail("应有一条音频轨") }
  assert_eq(a.codec, Some("ac3"))
  assert_eq(a.ac3_service_kind, Some("K"))
  let j = r.to_json_string(indent=0)
  // 1.1+ 的可选键缺证省略：块对齐 / 编码器都不写，ac3_service_kind 在 samples_per_frame 之后、轨对象末尾
  assert_true(
    j.contains(
      "\"ac3_bsid\":8,\"samples_per_frame\":1536,\"ac3_service_kind\":\"K\"}",
    ),
    msg=j,
  )
  assert_true(j.has_prefix("{\"schema_version\":\"1.5\","), msg=j)
  let (r2, _) = ac3x_probe(s15e_frame(0) + s15e_frame(0) + s15e_frame(0))
  guard r2.tracks[0] is Audio(a2) else { fail("应有一条音频轨") }
  assert_eq(a2.ac3_service_kind, Some("CM"))
}
