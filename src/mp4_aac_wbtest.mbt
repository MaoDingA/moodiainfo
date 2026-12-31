///|
// mp4_aac1 白盒：esds → ES_Descriptor → DecoderConfig → DecoderSpecificInfo → AAC-LC AudioSpecificConfig 的严格核验（mp4_aac.mbt）。
// 向量全部按 14496-1 描述符布局与 14496-3 ASC 位序用本地按位写器手排；采样率表复用 adts.mbt。

///|
/// MSB 先行的位写器，补齐到字节
struct AacBits {
  out : Array[Byte]
  mut acc : Int32
  mut n : Int32
}

///|
fn ab_new() -> AacBits {
  { out: [], acc: 0, n: 0, }
}

///|
fn ab_put(b : AacBits, v : Int32, width~ : Int32) -> Unit {
  let mut i = width - 1
  while i >= 0 {
    b.acc = (b.acc << 1) | ((v >> i) & 1)
    b.n = b.n + 1
    if b.n == 8 {
      b.out.push(b.acc.to_byte())
      b.acc = 0
      b.n = 0
    }
    i = i - 1
  }
}

///|
fn ab_bytes(b : AacBits) -> Bytes {
  if b.n > 0 {
    b.out.push((b.acc << (8 - b.n)).to_byte())
    b.acc = 0
    b.n = 0
  }
  Bytes::from_array(b.out)
}

///|
/// AudioSpecificConfig：aot 5 位 / sfi 4 位 / cc 4 位 / GASpecificConfig（frameLengthFlag、dependsOnCoreCoder(+14 位)、extensionFlag）；
/// `tail` 直接接在后面（造尾随字节反例）
fn asc(
  aot : Int32,
  sfi : Int32,
  cc : Int32,
  fl~ : Int32 = 0,
  docc~ : Int32 = 0,
  ext~ : Int32 = 0,
  tail~ : Bytes = b"",
) -> Bytes {
  let b = ab_new()
  ab_put(b, aot, width=5)
  ab_put(b, sfi, width=4)
  ab_put(b, cc, width=4)
  ab_put(b, fl, width=1)
  ab_put(b, docc, width=1)
  if docc != 0 {
    ab_put(b, 0x1234, width=14)
  }
  ab_put(b, ext, width=1)
  ab_bytes(b) + tail
}

///|
/// 描述符 size 的变长编码（每字节低 7 位、高位续；`force` 指定最少字节数——0 用最短）
fn desc_len(n : Int32, force~ : Int32 = 0) -> Bytes {
  let mut nbytes = 1
  let mut tmp = n
  while tmp >= 128 {
    nbytes = nbytes + 1
    tmp = tmp >> 7
  }
  if force > nbytes {
    nbytes = force
  }
  let out : Array[Byte] = []
  let mut i = nbytes - 1
  while i >= 0 {
    let x = (n >> (7 * i)) & 0x7F
    out.push((if i > 0 { 0x80 } else { 0 }) | x.to_byte())
    i = i - 1
  }
  Bytes::from_array(out)
}

///|
fn desc(tag : Int32, body : Bytes, force~ : Int32 = 0) -> Bytes {
  Bytes::from_array([tag.to_byte()]) + desc_len(body.length(), force~) + body
}

///|
/// esds 盒体：version/flags + ES_Descriptor(tag 3)：ES_ID(2) + flags(1) [+ 可选头] + DecoderConfig(4) [+ 其它描述符]；
/// DecoderConfig：oti(1) + streamType 字节(1) + bufferSizeDB(3) + maxBitrate(4) + avgBitrate(4) + DecoderSpecificInfo(5)
fn esds_body(
  dsi : Bytes,
  esflags~ : Int32 = 0,
  oti~ : Int32 = 0x40,
  stype~ : Int32 = 0x15,
  extra_es~ : Bytes = b"",
  extra_dc~ : Bytes = b"",
  ver~ : Int32 = 0,
) -> Bytes {
  let mut opt = b""
  if (esflags & 0x80) != 0 {
    opt = opt + b"\x00\x07"
  }
  if (esflags & 0x20) != 0 {
    opt = opt + b"\x00\x09"
  }
  if (esflags & 0x40) != 0 {
    opt = opt + b"\x01x"
  }
  let dc = desc(
    4,
    Bytes::from_array([oti.to_byte(), stype.to_byte()]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    desc(5, dsi) +
    extra_dc,
  )
  let es = desc(
    3,
    b"\x00\x01" + Bytes::from_array([esflags.to_byte()]) + opt + dc + extra_es,
  )
  Bytes::from_array([ver.to_byte(), 0, 0, 0]) + es
}

///|
test "mp4_aac1 白盒 · 正例：44100/2、48000/1、48000/6、96000/8（cc 7）、22050/2、7350/2、8000/2；frameLengthFlag=1（960）照解；dependsOnCoreCoder（14 位）照解；可选头 streamDependence / OCR 都在照解" {
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 4, 2))), Some((44100, 2)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 3, 1))), Some((48000, 1)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 3, 6))), Some((48000, 6)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 0, 7))), Some((96000, 8)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 7, 2))), Some((22050, 2)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 12, 2))), Some((7350, 2)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 11, 2))), Some((8000, 2)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 3, 2, fl=1))), Some((48000, 2)))
  assert_eq(mp4a_parse_esds(esds_body(asc(2, 3, 2, docc=1))), Some((48000, 2)))
  assert_eq(
    mp4a_parse_esds(esds_body(asc(2, 3, 2), esflags=0x80)),
    Some((48000, 2)),
  )
  assert_eq(
    mp4a_parse_esds(esds_body(asc(2, 3, 2), esflags=0x20)),
    Some((48000, 2)),
  )
  assert_eq(
    mp4a_parse_esds(esds_body(asc(2, 3, 2), esflags=0xA0)),
    Some((48000, 2)),
  )
}

///|
test "mp4_aac1 白盒 · 描述符长度编码：size 用 2 / 3 字节（ES 内挂 200 / 17000 字节的未知描述符 tag 0x62，按声明有界跳过）、非最短编码（2 字节表示 0x25）照解；5 字节仍续 / 声明越过父尾 → None" {
  let pad200 = desc(0x62, Bytes::make(200, 0x00))
  let pad17000 = desc(0x62, Bytes::make(17000, 0x00))
  assert_eq(
    mp4a_parse_esds(esds_body(asc(2, 3, 2), extra_es=pad200)),
    Some((48000, 2)),
  )
  assert_eq(
    mp4a_parse_esds(esds_body(asc(2, 3, 2), extra_es=pad17000)),
    Some((48000, 2)),
  )
  // 非最短：DecoderSpecificInfo 的 size 用 2 字节写成 0x80 0x02
  let dsi = desc(5, asc(2, 3, 2), force=2)
  let dc = desc(
    4,
    Bytes::from_array([0x40, 0x15]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    dsi,
  )
  let es = desc(3, b"\x00\x01\x00" + dc)
  let body = b"\x00\x00\x00\x00" + es
  assert_eq(mp4a_parse_esds(body), Some((48000, 2)))
  // 5 字节仍续：tag 3 后跟 80 80 80 80 00 …
  let bad5 = b"\x00\x00\x00\x00" +
    b"\x03\x80\x80\x80\x80\x00" +
    Bytes::make(8, 0x00)
  assert_true(mp4a_parse_esds(bad5) is None)
  // ES 声明比体多 1
  let good = esds_body(asc(2, 3, 2))
  let over = good[0:good.length() - 1].to_owned()
  assert_true(mp4a_parse_esds(over) is None)
}

///|
test "mp4_aac1 白盒 · 反例：esds version 1；顶层非 tag 3；URL_Flag 置位；oti 非 0x40（0x6B MP3 / 0x69 / 0xA5 AC-3 = 混用）；streamType 非 5（0x11 视觉 / 0x07）；无 DecoderSpecificInfo；重复 DSI / 重复 DecoderConfig / 两个 ES；DSI < 2 字节" {
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), ver=1)) is None)
  assert_true(
    mp4a_parse_esds(
      b"\x00\x00\x00\x00" + desc(4, b"\x00" + Bytes::make(12, 0x00)),
    )
    is None,
  )
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), esflags=0x40)) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), oti=0x6B)) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), oti=0x69)) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), oti=0xA5)) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), stype=0x11)) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 3, 2), stype=0x07)) is None)
  let noDsi = desc(
    4,
    Bytes::from_array([0x40, 0x15]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00",
  )
  assert_true(
    mp4a_parse_esds(b"\x00\x00\x00\x00" + desc(3, b"\x00\x01\x00" + noDsi))
    is None,
  )
  assert_true(
    mp4a_parse_esds(esds_body(asc(2, 3, 2), extra_dc=desc(5, asc(2, 3, 2))))
    is None,
  )
  let dc = desc(
    4,
    Bytes::from_array([0x40, 0x15]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    desc(5, asc(2, 3, 2)),
  )
  assert_true(
    mp4a_parse_esds(b"\x00\x00\x00\x00" + desc(3, b"\x00\x01\x00" + dc + dc))
    is None,
  )
  assert_true(
    mp4a_parse_esds(
      b"\x00\x00\x00\x00" +
      desc(3, b"\x00\x01\x00" + dc) +
      desc(3, b"\x00\x01\x00" + dc),
    )
    is None,
  )
  assert_true(mp4a_parse_esds(esds_body(b"\x12")) is None)
  assert_true(mp4a_parse_esds(esds_body(b"")) is None)
}

///|
test "mp4_aac1 白盒 · 反例 · ASC：AOT 非 2（1 MAIN / 5 SBR / 29 PS / 31 逃逸）；sfi 13 / 14 / 15（保留 / 逃逸）；cc 0（PCE）；extensionFlag=1；尾随 1 字节；dependsOnCoreCoder 后尾随字节" {
  assert_true(mp4a_parse_esds(esds_body(asc(1, 4, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(5, 4, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(29, 4, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(31, 4, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 13, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 14, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 15, 2))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 4, 0))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 4, 2, ext=1))) is None)
  assert_true(mp4a_parse_esds(esds_body(asc(2, 4, 2, tail=b"\x00"))) is None)
  assert_true(
    mp4a_parse_esds(esds_body(asc(2, 4, 2, docc=1, tail=b"\x00"))) is None,
  )
  assert_true(mp4a_parse_asc(b"\x10") is None)
  assert_true(mp4a_parse_asc(b"") is None)
}

///|
test "mp4_aac1 白盒 · 截断：正例 esds 体在每个字节处截断（0..len−1）→ 全部 None；描述符头自身截断（tag 后无 size / size 续到尾）→ None" {
  let good = esds_body(asc(2, 3, 2))
  assert_eq(mp4a_parse_esds(good), Some((48000, 2)))
  for cut in 0..<good.length() {
    let t = good[0:cut].to_owned()
    assert_true(mp4a_parse_esds(t) is None, msg="cut \{cut}")
  }
  assert_true(mp4a_desc_header(b"\x03", 0, 1) is None)
  assert_true(mp4a_desc_header(b"\x03\x80", 0, 2) is None)
  assert_true(mp4a_desc_header(b"\x03\x80\x05", 0, 3) is None)
  assert_eq(mp4a_desc_header(b"\x03\x02\x00\x00", 0, 4), Some((3, 2, 2)))
  // 2 字节编码 0x81 0x00 = 128：声明须装得下（128 字节体）
  let big = b"\x03\x81\x00" + Bytes::make(128, 0x00)
  assert_eq(mp4a_desc_header(big, 0, big.length()), Some((3, 128, 3)))
  assert_true(mp4a_desc_header(b"\x03\x81\x00", 0, 3) is None)
}
