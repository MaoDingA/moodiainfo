///|
// schema_15_facts_wbtest.mbt — schema 1.5 两个新事实的白盒测试：MPEG-1/2 的 VBV 缓冲区大小（序列头 value +
// sequence_extension 的 extension，× 2048 字节）与 AC-3 同步帧头的 bsmod → 服务类型（A/52 表 5.7）。全部按位手排。

///|
/// 逐位写（大端）→ 字节：fields 为 (值, 位宽) 序列，末尾补 0 到字节
fn s15_bits(fields : Array[(Int64, Int32)]) -> Bytes {
  let out : Array[Byte] = []
  let mut acc = 0L
  let mut n = 0
  for (v, w) in fields {
    acc = (acc << w) | v
    n = n + w
    while n >= 8 {
      out.push(((acc >> (n - 8)) & 0xFFL).to_int().to_byte())
      n = n - 8
    }
    acc = acc & ((1L << n) - 1L)
  }
  if n > 0 {
    out.push(((acc << (8 - n)) & 0xFFL).to_int().to_byte())
  }
  Bytes::from_array(out)
}

///|
/// sequence_header：起始码 + 320×240 + aspect 2 + frame_rate 3 + bit_rate 全 1 + marker 1 + vbv value（10 位）+ 两个不装载
fn s15_seq(vbv_val : Int64) -> Bytes {
  s15_bits([
    (0x000001B3L, 32),
    (320L, 12),
    (240L, 12),
    (2L, 4),
    (3L, 4),
    (0x3FFFFL, 18),
    (1L, 1),
    (vbv_val, 10),
    (0L, 1),
    (0L, 1),
    (0L, 1),
  ])
}

///|
/// sequence_extension：identifier 1、profile_and_level 0x4A、逐行 1、chroma 1、尺寸扩展 0、bit_rate 扩展 0、marker 1、
/// vbv extension（8 位）、low_delay 0、帧率扩展 0；ident 可改（非 1 不是 MPEG-2 的扩展）
fn s15_ext(ident~ : Int64 = 1L, vbv_ext~ : Int64 = 0L) -> Bytes {
  s15_bits([
    (0x000001B5L, 32),
    (ident, 4),
    (0x4AL, 8),
    (1L, 1),
    (1L, 2),
    (0L, 2),
    (0L, 2),
    (0L, 12),
    (1L, 1),
    (vbv_ext, 8),
    (0L, 1),
    (0L, 2),
    (0L, 5),
  ])
}

///|
/// 把序列头 + 扩展 + 首个 GOP + 图像起始码补到 ≥ 64 字节（m12_facts 的头窗要求）
fn s15_stream(seq : Bytes, ext : Bytes, tail~ : Bytes = b"") -> Bytes {
  let gop = b"\x00\x00\x01\xB8\x00\x08\x00\x40"
  let pic = b"\x00\x00\x01\x00\x00\x0F\xFF\xF8\x00\x00\x00\x00\x00\x00\x00\x00"
  let all = seq + ext + gop + pic + tail
  if all.length() < 64 {
    all + Bytes::make(64 - all.length(), b'\x00')
  } else {
    all
  }
}

///|
test "1.5 vbv_buffer_size：value 35 + 扩展 0 → 71680；value 3 + 扩展 1 → (1024 + 3) × 2048 = 2103296；上限 255 / 1023 → 536868864；value 0 → None；非 MPEG-2 扩展只按 value" {
  let seq35 = s15_seq(35L)
  let seq3 = s15_seq(3L)
  let seq0 = s15_seq(0L)
  // MPEG-2：value 35、extension 0（ffmpeg 布局，真样片三份）→ 35 × 2048
  assert_eq(mpeg12_vbv_buffer_size(seq35, ext_at=-1), Some(71680L))
  assert_eq(
    mpeg12_vbv_buffer_size(seq35 + s15_ext(), ext_at=seq35.length()),
    Some(71680L),
  )
  // 扩展 1 + value 3：H.262 §6.3.3 的 18 位值 = (extension << 10) | value = 1027 → × 2048 = 2103296
  //（extension 占 bit 10..17，不是 value 的 32 倍；GXF 真样片 value 69、扩展 0 → 141312 同一公式）
  assert_eq(
    mpeg12_vbv_buffer_size(seq3 + s15_ext(vbv_ext=1L), ext_at=seq3.length()),
    Some(2103296L),
  )
  // 上限：extension 255、value 1023 → 262143 × 2048 = 536868864（无溢出、无掩码截断）
  assert_eq(
    mpeg12_vbv_buffer_size(
      s15_seq(1023L) + s15_ext(vbv_ext=255L),
      ext_at=s15_seq(1023L).length(),
    ),
    Some(536868864L),
  )
  // value 与 extension 全 0 → 诚实 None；只有 value 0 而扩展 1 → 1024 × 2048 = 2097152
  assert_true(mpeg12_vbv_buffer_size(seq0, ext_at=-1) is None)
  assert_true(
    mpeg12_vbv_buffer_size(seq0 + s15_ext(), ext_at=seq0.length()) is None,
  )
  assert_eq(
    mpeg12_vbv_buffer_size(seq0 + s15_ext(vbv_ext=1L), ext_at=seq0.length()),
    Some(2097152L),
  )
  // identifier 不是 1（非 MPEG-2 的扩展）→ extension 不读，只按 value
  assert_eq(
    mpeg12_vbv_buffer_size(
      seq3 + s15_ext(ident=2L, vbv_ext=1L),
      ext_at=seq3.length(),
    ),
    Some(6144L),
  )
  // 头不足 12 字节 → None
  assert_true(
    mpeg12_vbv_buffer_size(b"\x00\x00\x01\xB3\x00", ext_at=-1) is None,
  )
}

///|
test "1.5 vbv_buffer_size 透传：m12_facts（裸流 / MXF / GXF 同一入口）与 PS 自有解析都给 71680；MPEG-1 无扩展只按 value" {
  let seq35 = s15_seq(35L)
  let m2 = match m12_facts(s15_stream(seq35, s15_ext())) {
    Some(v) => v
    None => fail("序列头应可解")
  }
  assert_eq(m2.codec, Some("mpeg2video"))
  assert_eq(m2.vbv_buffer_size, Some(71680L))
  let ext3 = match m12_facts(s15_stream(s15_seq(3L), s15_ext(vbv_ext=1L))) {
    Some(v) => v
    None => fail("序列头应可解")
  }
  assert_eq(ext3.vbv_buffer_size, Some(2103296L))
  // MPEG-1：没有 sequence_extension（直接 GOP）→ 只按 value
  let m1 = match m12_facts(s15_stream(seq35, b"")) {
    Some(v) => v
    None => fail("序列头应可解")
  }
  assert_eq(m1.codec, Some("mpeg1video"))
  assert_eq(m1.vbv_buffer_size, Some(71680L))
  // PS：ps_video_parse 同一助手
  let p = ps_video_parse(s15_stream(seq35, s15_ext()))
  assert_eq(p.status, 1)
  assert_eq(p.vbv_buffer_size, Some(71680L))
  // PS：value 0 → None（status 仍 1，其它事实照给）
  let p0 = ps_video_parse(s15_stream(s15_seq(0L), s15_ext()))
  assert_eq(p0.status, 1)
  assert_eq(p0.vbv_buffer_size, None)
}

///|

///|
test "1.5 AC-3 服务类型：bsmod 0..6 → CM / ME / VI / HI / D / C / E；7 按 acmod 分 VO / K；acmod 0 配 7 不给；E-AC-3（-1）不给" {
  assert_eq(ac3_service_kind(0, 2), Some("CM"))
  assert_eq(ac3_service_kind(1, 2), Some("ME"))
  assert_eq(ac3_service_kind(2, 7), Some("VI"))
  assert_eq(ac3_service_kind(3, 0), Some("HI"))
  assert_eq(ac3_service_kind(4, 5), Some("D"))
  assert_eq(ac3_service_kind(5, 1), Some("C"))
  assert_eq(ac3_service_kind(6, 2), Some("E"))
  assert_eq(ac3_service_kind(7, 1), Some("VO"))
  assert_eq(ac3_service_kind(7, 2), Some("K"))
  assert_eq(ac3_service_kind(7, 7), Some("K"))
  assert_true(ac3_service_kind(7, 0) is None)
  assert_true(ac3_service_kind(-1, 2) is None)
  assert_true(ac3_service_kind(8, 2) is None)
}

///|
/// AC-3 同步帧头手排：sync 0B77 / fscod 0（48 k）/ frmsizecod 18（192 k）/ bsid 8 / bsmod / acmod 2 / lfeon 0
fn s15_ac3_head(bsmod : Int32, acmod~ : Int32 = 2) -> Bytes {
  Bytes::from_array([
    0x0B,
    0x77,
    0x00,
    0x00,
    18, // fscod 0 << 6 | frmsizecod 18（Int32 字面量按 Byte 重载）
    ((8 << 3) | bsmod).to_byte(),
    (acmod << 5).to_byte(),
    0x00,
  ]) +
  Bytes::make(8, 0)
}

///|
test "1.5 AC-3 帧头读 bsmod：位置在 bsid 之后、acmod 之前（bit 45–47）；E-AC-3 子流头的 bsmod 为 -1 → 服务类型 None" {
  let h0 = match ac3_parse_ac3_head(s15_ac3_head(0)) {
    Some(h) => h
    None => fail("帧头应可解")
  }
  assert_eq(h0.bsid, 8)
  assert_eq(h0.bsmod, 0)
  assert_eq(h0.acmod, 2)
  assert_eq(ac3_service_kind(h0.bsmod, h0.acmod), Some("CM"))
  let h7 = match ac3_parse_ac3_head(s15_ac3_head(7, acmod=1)) {
    Some(h) => h
    None => fail("帧头应可解")
  }
  assert_eq(h7.bsmod, 7)
  assert_eq(h7.acmod, 1)
  assert_eq(ac3_service_kind(h7.bsmod, h7.acmod), Some("VO"))
  let hk = match ac3_parse_ac3_head(s15_ac3_head(7, acmod=2)) {
    Some(h) => h
    None => fail("帧头应可解")
  }
  assert_eq(ac3_service_kind(hk.bsmod, hk.acmod), Some("K"))
  // E-AC-3：标准帧头没有 bsmod
  // 独立子流头（与 ac3_wbtest 同一手排样本：0B 77 00 FF 34 80 00，补到 16 字节）
  let sub = match
    ac3_parse_eac3_sub(
      Bytes::from_array([
        0x0B, 0x77, 0x00, 0xFF, 0x34, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00,
      ]),
    ) {
    Some(s) => s
    None => fail("E-AC-3 子流头应可解")
  }
  let e = match ac3_frame_info([sub]) {
    Some(h) => h
    None => fail("E-AC-3 帧信息应可合成")
  }
  assert_true(e.e_ac3)
  assert_eq(e.bsmod, -1)
  assert_true(ac3_service_kind(e.bsmod, e.acmod) is None)
}
