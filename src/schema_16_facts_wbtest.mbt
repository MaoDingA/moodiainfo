///|
// schema_16_facts_wbtest.mbt — schema 1.6 的白盒测试：MPEG-2 图像头 GOP 扫描状态机（流式、按字节喂）。
// 图像头手排：00 00 01 00 + temporal_reference（2 字节，高 10 位）+ picture_coding_type（字节 5 的 bit 5..3）；
// 图像编码扩展手排：00 00 01 B5 + 0x8F（identifier 8）+ 0xFF + 第 3 字节低 2 位 = picture_structure（帧 = 3）+ 0x34。

///|
/// 一帧图像：图像头 + 帧结构的图像编码扩展 + 几字节非零载荷
fn s16_pic(kind : Int32, structure~ : Int32 = 3, payload~ : Int32 = 6) -> Bytes {
  // 图像编码扩展按真样片字节序：8F（identifier 8 + f_code[0][0]=F）/ FF / 第 3 字节（f_code 余 4 位 + intra_dc_precision 3 +
  // 低 2 位 picture_structure）/ 34（其余标志）
  let b2 = 0xFC | (structure & 3)
  Bytes::from_array([
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    (kind << 3).to_int().to_byte(),
    0xFF,
    0xFF,
    0xFF,
    0xFF,
    0x00,
    0x00,
    0x01,
    0xB5,
    0x8F,
    0xFF,
    b2.to_byte(),
    0x34,
  ]) +
  Bytes::make(payload, b'\xA5')
}

///|
/// 序列头 + 扩展 + GOP 头（都该被扫描跳过）
fn s16_prefix() -> Bytes {
  s15_stream(s15_seq(35L), s15_ext())[0:32].to_owned()
}

///|
/// 一次性喂：返回 (length, b_frames)
fn s16_scan(stream : Bytes) -> (Int32?, Bool?) {
  let g = Mpeg2GopScan::new()
  g.feed(stream)
  (g.length(), g.b_frames())
}

///|
test "1.6 GOP 扫描：I P×11 I → (12, false)；I B B P I → (4, true)；序列头 / 扩展 / GOP 头跳过；第二个 I 不计入" {
  let mut ip = s16_prefix() + s16_pic(1)
  for _ in 0..<11 {
    ip = ip + s16_pic(2)
  }
  assert_eq(s16_scan(ip), (None, None)) // 还没收口（只有 1 个 I）→ 诚实 None
  ip = ip + s16_pic(1) + s16_pic(2)
  assert_eq(s16_scan(ip), (Some(12), Some(false)))
  let bbp = s16_prefix() +
    s16_pic(1) +
    s16_pic(3) +
    s16_pic(3) +
    s16_pic(2) +
    s16_pic(1)
  assert_eq(s16_scan(bbp), (Some(4), Some(true)))
  // 起算前的 P / B 不计：P I P I → 2
  assert_eq(
    s16_scan(s16_pic(2) + s16_pic(1) + s16_pic(2) + s16_pic(1)),
    (Some(2), Some(false)),
  )
}

///|
test "1.6 GOP 扫描：按字节喂与一次性喂结果一致；收口后多余的喂入不影响" {
  let stream = s16_prefix() + s16_pic(1) + s16_pic(2) + s16_pic(3) + s16_pic(1)
  let g = Mpeg2GopScan::new()
  for i in 0..<stream.length() {
    g.feed(stream[i:i + 1].to_owned())
  }
  assert_eq((g.length(), g.b_frames()), (Some(3), Some(true)))
  assert_false(g.active())
  g.feed(s16_pic(0))
  assert_eq((g.length(), g.b_frames()), (Some(3), Some(true)))
}

///|
test "1.6 GOP 扫描反例：非法 coding_type（0 / 4）、场图像、只到预算、截断图像头 → (None, None)" {
  // 非法类型在收口前出现 → 坏
  assert_eq(
    s16_scan(s16_prefix() + s16_pic(1) + s16_pic(0) + s16_pic(1)),
    (None, None),
  )
  assert_eq(
    s16_scan(s16_prefix() + s16_pic(1) + s16_pic(4) + s16_pic(1)),
    (None, None),
  )
  // 场图像（顶场 = 1 / 底场 = 2）：上下场各一个图像头 → 边界不是一帧 → 不给
  assert_eq(
    s16_scan(
      s16_prefix() +
      s16_pic(1, structure=1) +
      s16_pic(1, structure=2) +
      s16_pic(2) +
      s16_pic(1),
    ),
    (None, None),
  )
  // 截断：第二个 I 的图像头只剩 1 个字节 → 没收口 → None；只有起始码前缀 → None
  assert_eq(
    s16_scan(s16_prefix() + s16_pic(1) + s16_pic(2) + b"\x00\x00\x01\x00\x00"),
    (None, None),
  )
  assert_eq(s16_scan(s16_prefix() + s16_pic(1) + b"\x00\x00\x01"), (None, None))
  // 空喂 / 全零 → None
  assert_eq(s16_scan(b""), (None, None))
  assert_eq(s16_scan(Bytes::make(300, b'\x00')), (None, None))
}

///|
test "1.6 GOP 扫描预算：图像数超限（4096）→ 坏；(None, None)；m12_facts 的裸流不扫 GOP（512 字节头窗）" {
  let g = Mpeg2GopScan::new()
  g.feed(s16_prefix() + s16_pic(1))
  let mut fed = 0
  while g.active() && fed < mpeg2_gop_max_pictures + 10 {
    g.feed(s16_pic(2))
    fed = fed + 1
  }
  assert_eq(fed >= mpeg2_gop_max_pictures, true)
  assert_eq((g.length(), g.b_frames()), (None, None))
  // 裸流：m12_facts 只看 512 字节头窗，没有第二个 I → 不给
  let m2 = match m12_facts(s15_stream(s15_seq(35L), s15_ext())) {
    Some(v) => v
    None => fail("序列头应可解")
  }
  assert_eq(m2.mpeg2_gop_length, None)
  assert_eq(m2.mpeg2_b_frames, None)
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01\xB3\x00")), true)
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01\x00\x00")), true)
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01\xB5\x14")), true)
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01\xB8\x00")), true)
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01\xB2\x00")), false)
  // 不足 4 字节 → false；4 字节的图像起始码本身就是 MPEG 视频 → true
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01")), false)
  assert_eq(mpeg2_video_head(Some(b"\x00\x00\x01\x00")), true)
  assert_eq(mpeg2_video_head(None), false)
}
