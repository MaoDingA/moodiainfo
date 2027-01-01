///|
// schema_17_facts_wbtest.mbt — schema 1.7 三个新事实的白盒测试：AVC/HEVC 编码尺寸（只在 ≠ 显示尺寸时给）、
// MXF 本质封装（Essence UL 精确匹配）、MPEG-PS 首包序（不同 stream_id 首次出现的顺序）。

///|
test "1.7 编码尺寸：AVC 无裁剪 → stored == 显示 → 不给；裁剪 4:2:0 (4,4,4,4) → 64×64 vs 48×48；avc_same 看编码尺寸" {
  let plain = match avc_parse_sps(avcw_nal(avcw_sps())) {
    Some(v) => v
    None => fail("SPS 应可解")
  }
  assert_eq((plain.width, plain.height), (64, 64))
  assert_eq((plain.stored_width, plain.stored_height), (64, 64))
  assert_eq(
    vc_stored_dims(
      plain.stored_width,
      plain.stored_height,
      plain.width,
      plain.height,
    ),
    (None, None),
  )
  let cropped = match
    avc_parse_sps(avcw_nal(avcw_sps(crop=Some((4L, 4L, 4L, 4L))))) {
    Some(v) => v
    None => fail("SPS 应可解")
  }
  // 4:2:0：裁剪单位 x=2、y=2（帧）→ 64 − 2×(4+4) = 48
  assert_eq((cropped.width, cropped.height), (48, 48))
  assert_eq((cropped.stored_width, cropped.stored_height), (64, 64))
  assert_eq(
    vc_stored_dims(
      cropped.stored_width,
      cropped.stored_height,
      cropped.width,
      cropped.height,
    ),
    (Some(64), Some(64)),
  )
  // 编码尺寸不同即视为不同 SPS（多条 SPS 一致性）
  assert_false(avc_same(plain, cropped))
  // 只有一维不同也给一对
  let half = match
    avc_parse_sps(avcw_nal(avcw_sps(crop=Some((4L, 0L, 0L, 0L))))) {
    Some(v) => v
    None => fail("SPS 应可解")
  }
  assert_eq((half.width, half.height), (56, 64))
  assert_eq(
    vc_stored_dims(
      half.stored_width,
      half.stored_height,
      half.width,
      half.height,
    ),
    (Some(64), Some(64)),
  )
}

///|
test "1.7 编码尺寸：HEVC 无 conformance window → 不给；底裁 8 个 4:2:0 单元 → 64×64 vs 64×48" {
  let plain = match hevc_parse_sps(hevcw_sps()) {
    Some(v) => v
    None => fail("SPS 应可解")
  }
  assert_eq(
    (plain.coded_width, plain.coded_height, plain.width, plain.height),
    (64, 64, 64, 64),
  )
  assert_eq(
    vc_stored_dims(
      plain.coded_width,
      plain.coded_height,
      plain.width,
      plain.height,
    ),
    (None, None),
  )
  let cropped = match hevc_parse_sps(hevcw_sps(crop=Some((0L, 0L, 0L, 8L)))) {
    Some(v) => v
    None => fail("SPS 应可解")
  }
  assert_eq((cropped.coded_width, cropped.coded_height), (64, 64))
  assert_eq((cropped.width, cropped.height), (64, 48))
  assert_eq(
    vc_stored_dims(
      cropped.coded_width,
      cropped.coded_height,
      cropped.width,
      cropped.height,
    ),
    (Some(64), Some(64)),
  )
}

///|
test "1.7 MXF 本质封装：两条已知 UL 精确匹配 → frame / frame_aes；差一字节 / clip / 空 / None → None" {
  assert_eq(mxf_wrapping_of(Some(mxf_ul_essence_d10_frame)), Some("frame"))
  assert_eq(mxf_wrapping_of(Some(mxf_ul_essence_aes3_frame)), Some("frame_aes"))
  // 差最后一字节（版本 / 产品）→ 不给（不按前缀通配）
  let near : Bytes = b"\x06\x0E\x2B\x34\x04\x01\x01\x02\x0D\x01\x03\x01\x02\x04\x60\x02"
  assert_true(mxf_wrapping_of(Some(near)) is None)
  assert_true(mxf_wrapping_of(Some(mxf_ul_picture_coding)) is None)
  assert_true(mxf_wrapping_of(Some(b"")) is None)
  assert_true(mxf_wrapping_of(None) is None)
}

///|
test "1.7 PS 首包序：按不同 stream_id 首次出现计（同流连续多包不多占）；视频 0xE0 → 0、私有流 0xBD → 1、后到的 0xC0 → 2；没见过 → None" {
  let l = ps_layout_default()
  ps_observe(0xE0, l)
  ps_observe(0xE0, l)
  ps_observe(0xE0, l)
  ps_observe(0xBD, l)
  ps_observe(0xE0, l)
  ps_observe(0xBD, l)
  ps_observe(0xC0, l)
  assert_eq(l.order_sids.length(), 3)
  assert_eq(ps_first_order(l, 0xE0), Some(0))
  assert_eq(ps_first_order(l, 0xBD), Some(1))
  assert_eq(ps_first_order(l, 0xC0), Some(2))
  assert_true(ps_first_order(l, 0xE1) is None)
  assert_true(ps_first_order(ps_layout_default(), 0xE0) is None)
}
