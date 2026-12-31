///|
// mp4_avc_scan2 白盒 · 两 SPS「除 frame_only 外解析事实相同」的硬证（复核）：
// 字节照抄 src/mp4_scan_sps_test.mbt 打印的 s2_sps（hmu 5 frame-only / hmu 2 frame-field，fixed=0），
// 用共享解析器 avc_parse_sps / avc_parse_config（不改）：两份各自可解、SPS 自身 frame_rate 皆 None、其余字段逐一相同；
// 解析器口径：frame_mbs_only_flag=1 → frame_only Some(true)，=0 → None（可能 MBAFF / PAFF，不猜；08 轮初版误写成 Some(false)，留档）；
// avcC（头 01 64 C00 0A 与 SPS profile 一致）单份 → Some（frame_only Some(true) / None）；两份混合双序 → None；同值双份 → Some。

///|
fn s2w_sps_fo() -> Bytes {
  tsew_hex("6764C00AACB421B420000000200000028080")
}

///|
fn s2w_sps_ff() -> Bytes {
  tsew_hex("6764C00AACB42328400000004000000501")
}

///|
fn s2w_len16(n : Int32) -> Bytes {
  Bytes::from_array([(n >> 8).to_byte(), (n & 0xFF).to_byte()])
}

///|
/// avcC 记录体（无盒头）：头 01 64 C00 0A FF Ex + SPS 列表 + PPS 68 EB EC B2 2C
fn s2w_avcc(sps_list : Array[Bytes]) -> Bytes {
  let mut b = Bytes::from_array([
    0x01,
    0x64,
    0xC0,
    0x0A,
    0xFF,
    (0xE0 | sps_list.length()).to_byte(),
  ])
  for s in sps_list {
    b = b + s2w_len16(s.length()) + s
  }
  b + b"\x01\x00\x05\x68\xEB\xEC\xB2\x2C"
}

///|
fn s2w_same_except_fo(a : AvcInfo, b : AvcInfo) -> String {
  let mut bad = ""
  if a.width != b.width {
    bad = bad + "width "
  }
  if a.height != b.height {
    bad = bad + "height "
  }
  if a.chroma != b.chroma {
    bad = bad + "chroma "
  }
  if a.bit_depth != b.bit_depth {
    bad = bad + "bit_depth "
  }
  if a.primaries != b.primaries {
    bad = bad + "primaries "
  }
  if a.transfer != b.transfer {
    bad = bad + "transfer "
  }
  if a.matrix != b.matrix {
    bad = bad + "matrix "
  }
  if a.full_range != b.full_range {
    bad = bad + "full_range "
  }
  if a.chroma_bit_depth != b.chroma_bit_depth {
    bad = bad + "chroma_bit_depth "
  }
  if a.frame_rate != b.frame_rate {
    bad = bad + "frame_rate "
  }
  bad
}

///|
test "mp4_avc_scan2 白盒 · 两 SPS 各自可解：frame-only hmu 5 → 64×96、frame_only Some(true)；frame-field hmu 2 → 64×96、frame_only None（解析器对 =0 不猜）；两份 SPS 自身 frame_rate 皆 None（fixed=0）；除 frame_only 外其余解析事实逐一相同" {
  let a = match avc_parse_sps(s2w_sps_fo()) {
    Some(x) => x
    None => fail("frame-only SPS 解不出")
  }
  let b = match avc_parse_sps(s2w_sps_ff()) {
    Some(x) => x
    None => fail("frame-field SPS 解不出")
  }
  println(
    "WB fo: w=\{a.width} h=\{a.height} fo=\{a.frame_only is Some(true)} fr_none=\{a.frame_rate is None} bd=\{a.bit_depth} cs=\{a.chroma}",
  )
  println(
    "WB ff: w=\{b.width} h=\{b.height} fo_none=\{b.frame_only is None} fr_none=\{b.frame_rate is None} bd=\{b.bit_depth} cs=\{b.chroma}",
  )
  assert_eq((a.width, a.height), (64, 96))
  assert_eq((b.width, b.height), (64, 96))
  // 解析器口径：frame_mbs_only_flag=1 → Some(true)；=0 → None（可能 MBAFF / PAFF，不猜）
  assert_eq(a.frame_only, Some(true))
  assert_eq(b.frame_only, None)
  assert_true(a.frame_rate is None, msg="frame-only fixed=0 不该有帧率")
  assert_true(b.frame_rate is None, msg="frame-field 不该有帧率")
  let diff = s2w_same_except_fo(a, b)
  println("WB diff_except_fo: \{diff}")
  assert_eq(diff, "")
}

///|
test "mp4_avc_scan2 白盒 · avcC（头 profile 0x64 与 SPS 一致）：单份 → Some（frame_only true / false）；两份混合双序 → None（avc_same 判不同、整体回 None）；同值双份 → Some（各自 frame_only）；三份两同一异 → None" {
  let fo = s2w_sps_fo()
  let ff = s2w_sps_ff()
  let one = match avc_parse_config(s2w_avcc([fo])) {
    Some(x) => x
    None => fail("单份 frame-only 解不出")
  }
  assert_eq((one.frame_only, one.width, one.height), (Some(true), 64, 96))
  let onef = match avc_parse_config(s2w_avcc([ff])) {
    Some(x) => x
    None => fail("单份 frame-field 解不出")
  }
  assert_eq((onef.frame_only, onef.width, onef.height), (None, 64, 96))
  assert_true(avc_parse_config(s2w_avcc([fo, ff])) is None)
  assert_true(avc_parse_config(s2w_avcc([ff, fo])) is None)
  assert_true(avc_parse_config(s2w_avcc([fo, fo, ff])) is None)
  let bothFo = match avc_parse_config(s2w_avcc([fo, fo])) {
    Some(x) => x
    None => fail("两份 frame-only 应解出")
  }
  assert_eq(bothFo.frame_only, Some(true))
  let bothFf = match avc_parse_config(s2w_avcc([ff, ff])) {
    Some(x) => x
    None => fail("两份 frame-field 应解出")
  }
  assert_eq(bothFf.frame_only, None)
}
