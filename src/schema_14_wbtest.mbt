///|
// schema_14_wbtest.mbt — schema 1.4 新外露事实的白盒测试：MPEG-1/2 首个 GOP 头（time_code / closed_gop）、
// QuickTime 风格 mp4a 条目的 wave > esds 走查、带索引 MPEG 音频的码率口径。全部按字节手排，先红后绿。

///|
/// 盒：size(4) + type(4) + body
fn s14_box(typ : Bytes, body : Bytes) -> Bytes {
  let sz = (body.length() + 8).to_int64()
  Bytes::from_array([
    (sz >> 24).to_byte(),
    (sz >> 16).to_byte(),
    (sz >> 8).to_byte(),
    sz.to_byte(),
  ]) +
  typ +
  body
}

///|
/// MPEG-1/2 首 GOP：默认 `00 08 00 40` → 00:00:00:00 / Closed；`-timecode 01:02:03:04` 的 `04 28 62 40` → 01:02:03:04 / Closed；
/// marker=0 / 时越界 / 字节不足 / 图像先于 GOP / 窗口无 GOP → None；扩展与 user_data 之后也能找到
test "1.4 mpeg12_first_gop：正例两种字节、marker 错、越界、截断、无 GOP" {
  let g0 = b"\x00\x00\x01\xB8\x00\x08\x00\x40"
  let g1 = b"\x00\x00\x01\xB8\x04\x28\x62\x40"
  assert_eq(mpeg12_first_gop(g0, from=0, end=8), Some(("00:00:00:00", true)))
  assert_eq(mpeg12_first_gop(g1, from=0, end=8), Some(("01:02:03:04", true)))
  // closed_gop=0 → false（末 GOP 形状：bit25 = 0；帧号 bit19–24，`06 00` 的低 6 位在 bit19–24 里是 12）
  assert_eq(
    mpeg12_first_gop(b"\x00\x00\x01\xB8\x00\x08\x06\x00", from=0, end=8),
    Some(("00:00:00:12", false)),
  )
  // marker 位（bit 12）为 0 → None
  assert_true(
    mpeg12_first_gop(b"\x00\x00\x01\xB8\x00\x00\x00\x40", from=0, end=8) is None,
  )
  // 时 > 23 → None
  assert_true(
    mpeg12_first_gop(b"\x00\x00\x01\xB8\x7E\x08\x40\x00", from=0, end=8) is None,
  )
  // 分 > 59（bits6-11 = 111111）→ None
  assert_true(
    mpeg12_first_gop(b"\x00\x00\x01\xB8\x00\x07\xC8\x40", from=0, end=8) is None,
  )
  // 字节不足：GOP 起始码后只有 3 字节
  assert_true(
    mpeg12_first_gop(b"\x00\x00\x01\xB8\x00\x08\x00", from=0, end=7) is None,
  )
  // 图像起始码先于 GOP → None
  assert_true(
    mpeg12_first_gop(b"\x00\x00\x01\x00\x00\x0F\xFF\xF8" + g0, from=0, end=16)
    is None,
  )
  // 序列结束码先于 GOP → None
  assert_true(
    mpeg12_first_gop(b"\x00\x00\x01\xB7" + g0, from=0, end=11) is None,
  )
  // 扩展（B5）与 user_data（B2）夹在前面：跳过后找到
  let pre = b"\x00\x00\x01\xB5\x14\x8A\x00\x01\x00\x00\x00\x00" +
    b"\x00\x00\x01\xB2" +
    b"\x00\x00\x00\x00\x00\x00\x00\x00"
  let full = pre + g1 + b"\x00\x00\x01\x00\x00\x0F\xFF\xF8"
  assert_eq(
    mpeg12_first_gop(full, from=0, end=full.length()),
    Some(("01:02:03:04", true)),
  )
  // 从窗口尾起 → None
  assert_true(
    mpeg12_first_gop(full, from=full.length(), end=full.length()) is None,
  )
}

///|
/// m12_facts 把首 GOP 透传到 VideoTrack：序列头 + 扩展 + GOP + 图像 → 两键有值；去掉 GOP → 两键 None，其它事实不变
test "1.4 m12_facts：首 GOP 两键透传；没有 GOP 不影响其它事实" {
  let (seq, _) = wlv_seq_bits(intra=false, non=false)
  let ext = wl_hex("000001B5148A00010000")
  let pic = wl_hex("00000100000FFFF80000000001B6000000000000000000000")
  let g0 = b"\x00\x00\x01\xB8\x00\x08\x00\x40"
  let with_gop = seq + ext + g0 + pic
  let with_gop = if with_gop.length() < 64 {
    with_gop + Bytes::make(64 - with_gop.length(), b'\x00')
  } else {
    with_gop
  }
  let v = match m12_facts(with_gop) {
    Some(v) => v
    None => fail("序列头应可解")
  }
  assert_eq(v.mpeg2_gop_timecode, Some("00:00:00:00"))
  assert_eq(v.mpeg2_first_gop_closed, Some(true))
  assert_eq(v.codec, Some("mpeg2video"))
  let no_gop = seq + ext + pic
  let no_gop = if no_gop.length() < 64 {
    no_gop + Bytes::make(64 - no_gop.length(), b'\x00')
  } else {
    no_gop
  }
  let v2 = match m12_facts(no_gop) {
    Some(v) => v
    None => fail("序列头应可解")
  }
  assert_eq(v2.mpeg2_gop_timecode, None)
  assert_eq(v2.mpeg2_first_gop_closed, None)
  assert_eq(
    (v2.width, v2.height, v2.matrix_default),
    (v.width, v.height, v.matrix_default),
  )
}

///|
/// esds 走查遇 wave 进体内：一张 esds 在 wave 里 → 借；两张（内外 / 都在内）→ 不借；wave 声明越界 / 内链不齐 / 三层 wave → 不借
test "1.4 esds 走查：wave 内一张 esds 借；重复 / 越界 / 不齐 / 深度 3 不借" {
  let asc = b"\x12\x08"
  let es = s14_esds(asc)
  let frma = s14_box(b"frma", b"mp4a")
  let sub = s14_box(b"mp4a", Bytes::make(8, b'\x00'))
  let term = s14_box(Bytes::make(4, b'\x00'), b"")
  // 正例：wave( frma + mp4a + esds + 终止盒 )
  let wave = s14_box(b"wave", frma + sub + es + term)
  let entry = wave
  let info = iso_default_mdia()
  iso_parse_entry_esds(entry, 0, entry.length(), info)
  assert_eq(
    (
      info.esds_bad,
      info.esds_seen,
      info.aac_rate,
      info.aac_channels,
      info.mp4a_aot,
    ),
    (false, true, 44100, 1, 2),
  )
  // 两张都在 wave 里 → 不借
  let wave2 = s14_box(b"wave", frma + es + es + term)
  let info2 = iso_default_mdia()
  iso_parse_entry_esds(wave2, 0, wave2.length(), info2)
  // 第一张已解析过（aac_rate 可能留值），但 esds_bad 置位后组装处一律不借
  assert_true(info2.esds_bad)
  // 外层一张 + wave 里一张 → 不借
  let info3 = iso_default_mdia()
  let both = es + s14_box(b"wave", frma + es + term)
  iso_parse_entry_esds(both, 0, both.length(), info3)
  assert_true(info3.esds_bad)
  // wave 声明长度越过条目尾 → 不借
  let bad_wave = s14_box(b"wave", frma + es + term)
  let info4 = iso_default_mdia()
  iso_parse_entry_esds(bad_wave, 0, bad_wave.length() - 1, info4)
  assert_eq((info4.esds_bad, info4.aac_rate), (true, -1))
  // wave 内链不齐（少 2 字节终止盒）→ 不借
  let info5 = iso_default_mdia()
  let inner = frma + es + term
  let short_wave = s14_box(b"wave", inner[0:inner.length() - 2].to_owned())
  iso_parse_entry_esds(short_wave, 0, short_wave.length(), info5)
  // wave 内的 esds 已解析（aac_rate 留值）但内链不齐 → esds_bad，组装处不借
  assert_true(info5.esds_bad)
  // 三层 wave：第三层不进 → 没有可见 esds、链齐 → 不借但不坏（与「没读到」同口径）
  let info6 = iso_default_mdia()
  let w3 = s14_box(b"wave", s14_box(b"wave", s14_box(b"wave", es)))
  iso_parse_entry_esds(w3, 0, w3.length(), info6)
  assert_eq(
    (info6.esds_bad, info6.esds_seen, info6.aac_rate),
    (false, false, -1),
  )
}

///|
/// esds 盒（4 字节 version/flags + ES 描述符；与黑盒夹具同形）
fn s14_esds(dsi : Bytes) -> Bytes {
  let dsi_desc = Bytes::from_array([
      0x05,
      0x80,
      0x80,
      0x80,
      dsi.length().to_byte(),
    ]) +
    dsi
  let dc = Bytes::from_array([
      0x04,
      0x80,
      0x80,
      0x80,
      (dsi_desc.length() + 13).to_byte(),
    ]) +
    b"\x40\x15" +
    b"\x00\x00\x00" +
    b"\x00\x01\x10\x66" +
    b"\x00\x01\x10\x66" +
    dsi_desc
  let es = Bytes::from_array([
      0x03,
      0x80,
      0x80,
      0x80,
      (dc.length() + 3).to_byte(),
    ]) +
    b"\x00\x01\x00" +
    dc
  s14_box(b"esds", b"\x00\x00\x00\x00" + es)
}

///|
/// 带索引的 MPEG 音频码率：Info → 首帧头声明码率；Xing / VBRI → (索引字节 − 首帧长) × 8 ÷ 源时长 四舍五入；字节 ≤ 0 → None
test "1.4 mp3_indexed_bitrate：Info 声明 128000；Xing 公式 36444；音频帧字节 0 → None" {
  let f128 = match mp3_parse_header(b"\xFF\xFB\x90\x00") {
    Some(f) => f
    None => fail("帧头应可解")
  }
  assert_eq((f128.bitrate, f128.frame_len), (128000L, 417L))
  // mp3_vbr 真样本的首帧（Xing 帧）帧头是 56 kbps：帧长 182
  let f56 = match mp3_parse_header(b"\xFF\xFB\x40\x00") {
    Some(f) => f
    None => fail("帧头应可解")
  }
  assert_eq((f56.bitrate, f56.frame_len), (56000L, 182L))
  let base = mp3_layout_default()
  // mp3_vbr 真样本：40 帧 / 4942 字节 / 46080 采样 @44100 → (4942 − 182) × 8 ÷ (46080/44100) = 36443.75 → 36444
  let vbr = { ..base, indexed: true, index_is_info: false, index_bytes: 4942L, }
  assert_eq(
    mp3_indexed_bitrate(vbr, f56, Some({ units: 46080, timescale: 44100, })),
    Some(36444L),
  )
  // mp3_cbr 真样本：Info → 声明码率（不是 17135 × 8 ÷ 时长 的 127997）
  let cbr = { ..base, indexed: true, index_is_info: true, index_bytes: 17135L, }
  assert_eq(
    mp3_indexed_bitrate(cbr, f128, Some({ units: 46080, timescale: 44100, })),
    Some(128000L),
  )
  // 截断口径核对：同一数据 iso_bitrate_of 给 36443（证明四舍五入生效）
  assert_eq(
    iso_bitrate_of(4760L, Some({ units: 46080, timescale: 44100, })),
    Some(36443L),
  )
  // 音频帧字节 ≤ 0 → None；时长缺 → None
  assert_eq(
    mp3_indexed_bitrate(
      { ..vbr, index_bytes: 182L, },
      f56,
      Some({ units: 46080, timescale: 44100, }),
    ),
    None,
  )
  assert_eq(mp3_indexed_bitrate(vbr, f56, None), None)
}
