///|
// mkv_hdr 的白盒：Matroska Video > Colour 下 MaxCLL / MaxFALL / MasteringMetadata（mkvhdr1）。
// 锚点字节全部手排（不经过 mkf_* 编码器），期望值手算；依据与口径见 mkv_hdr.mbt 文件头。
//
// 手排依据：Matroska 元素表（matroska.org/technical/elements.html，revision f93ab02 @ 2026-06-21）：
//   MaxCLL 0x55BC / MaxFALL 0x55BD 是 uint（cd/m²）；MasteringMetadata 0x55D0 是 master，子元素 float：
//   0x55D1 rx、0x55D2 ry、0x55D3 gx、0x55D4 gy、0x55D5 bx、0x55D6 by、0x55D7 wx、0x55D8 wy（CIE-1931，0.0–1.0）、
//   0x55D9 LuminanceMax / 0x55DA LuminanceMin（cd/m²，>= 0.0）。
// EBML（RFC 8794）：§7 整数 / 浮点大端存储；§6.1 空元素：有缺省取缺省、没有缺省按类型取 0；§7.2 无符号零长 = 0；§6.2 尺寸全 1 = 未知。

///|
/// 手排锚点：MaxCLL 1000、MaxFALL 400、MasteringMetadata 十项各不相同（防错位）。
/// 十项：rx 0.25(f32) ry 0.5(f32) gx 0.75(f32) gy 1.0(f32) bx 0.0(f32) by 0.125(f32) wx 0.625(f32) wy 0.375(f32)
///       LuminanceMax 1000.0(f64) LuminanceMin 0.0(f64)。
/// 偏移手算：MaxCLL 元素 0..5（头 3 + 体 2），MaxFALL 5..10，MasteringMetadata 头 10..13、体 13..91；
///   8 个 f32 子元素各 7 字节 → 13..69，LuminanceMax 头 69..72 体 72..80，LuminanceMin 头 80..83 体 83..91；
///   母版体 78 字节 = 0x4E → 单字节尺寸 CE。总长 91。
fn mkhv_anchor_colour() -> Bytes {
  b"\x55\xBC\x82\x03\xE8" +
  b"\x55\xBD\x82\x01\x90" +
  b"\x55\xD0\xCE" +
  b"\x55\xD1\x84\x3E\x80\x00\x00" +
  b"\x55\xD2\x84\x3F\x00\x00\x00" +
  b"\x55\xD3\x84\x3F\x40\x00\x00" +
  b"\x55\xD4\x84\x3F\x80\x00\x00" +
  b"\x55\xD5\x84\x00\x00\x00\x00" +
  b"\x55\xD6\x84\x3E\x00\x00\x00" +
  b"\x55\xD7\x84\x3F\x20\x00\x00" +
  b"\x55\xD8\x84\x3E\xC0\x00\x00" +
  b"\x55\xD9\x88\x40\x8F\x40\x00\x00\x00\x00\x00" +
  b"\x55\xDA\x88\x00\x00\x00\x00\x00\x00\x00\x00"
}

///|
/// 锚点十项的期望原值（槽序：rx ry gx gy bx by wx wy lmax lmin）。
fn mkhv_anchor_values() -> Array[Double] {
  [0.25, 0.5, 0.75, 1.0, 0.0, 0.125, 0.625, 0.375, 1000.0, 0.0]
}

///|
/// 夹具自检（只用原有可编译路径）：每个锚点元素的头长、体长、实际偏移，以及值。
/// 这里过不了，后面的期望都不可信。
test "mkvhdr 夹具自检：手排锚点的元素头 / 体 / 偏移经 mkv_read_header · mkv_child · mkv_uint · mkv_float 逐个对上" {
  let c = mkhv_anchor_colour()
  assert_eq(c.length(), 91)
  // MaxCLL：头 3 字节（ID 2 + 尺寸 1），体 2 字节
  guard mkv_read_header(c, at=0) is Some(h1) else { fail("MaxCLL header") }
  assert_eq((h1.id, h1.size, h1.known, h1.len), (0x55BC, 2L, true, 3))
  guard mkv_child(c, 0, end=91) is Some((id1, bs1, be1, len1, ok1)) else {
    fail("MaxCLL child")
  }
  assert_eq((id1, bs1, be1, len1, ok1), (0x55BC, 3, 5, 3, true))
  assert_eq(mkv_uint(c, bs1, be1), Some(1000L))
  // MaxFALL：偏移 5，头 3，体 2
  guard mkv_child(c, 5, end=91) is Some((id2, bs2, be2, len2, ok2)) else {
    fail("MaxFALL child")
  }
  assert_eq((id2, bs2, be2, len2, ok2), (0x55BD, 8, 10, 3, true))
  assert_eq(mkv_uint(c, bs2, be2), Some(400L))
  // MasteringMetadata：偏移 10，头 3，体 78（0x4E → CE），终 91
  guard mkv_child(c, 10, end=91) is Some((id3, bs3, be3, len3, ok3)) else {
    fail("master child")
  }
  assert_eq((id3, bs3, be3, len3, ok3), (0x55D0, 13, 91, 3, true))
  assert_eq(be3 - bs3, 78)
  // 十个子元素：8 个 f32（7 字节）+ 2 个 f64（11 字节），ID 顺序 0x55D1..0x55DA，值各不相同
  let mut pos = 13
  let mut k = 0
  while pos + 2 <= 91 {
    guard mkv_child(c, pos, end=91) is Some((sid, sbs, sbe, slen, sok)) else {
      fail("sub header")
    }
    assert_eq(sid, 0x55D1 + k)
    assert_eq(sbs, pos + slen)
    assert_eq(sok, true)
    let want = mkhv_anchor_values()[k]
    assert_eq(mkv_float(c, sbs, sbe), Some(want))
    assert_eq(sbe - sbs, if k < 8 { 4 } else { 8 })
    pos = sbe
    k = k + 1
  }
  assert_eq((k, pos), (10, 91))
}

///|
test "mkvhdr 夹具自检：空元素 / 未知尺寸 / 上次错例 55 D0 46 在原有头读取里的真实含义" {
  // 零长 MaxCLL：尺寸 0、头 3、体空、完整（不是「缺失」也不是「截断」）
  let empty = b"\x55\xBC\x80"
  guard mkv_read_header(empty, at=0) is Some(he) else { fail("empty header") }
  assert_eq((he.id, he.size, he.known, he.len), (0x55BC, 0L, true, 3))
  guard mkv_child(empty, 0, end=3) is Some((ide, bse, bee, lene, oke)) else {
    fail("empty child")
  }
  assert_eq((ide, bse, bee, lene, oke), (0x55BC, 3, 3, 3, true))
  // 未知尺寸（尺寸位全 1）：known=false → mkv_child 不返回
  let unk = b"\x55\xBC\xFF\x55\xBD\x82\x01\x90"
  guard mkv_read_header(unk, at=0) is Some(hu) else { fail("unknown header") }
  assert_eq((hu.id, hu.known, hu.len), (0x55BC, false, 3))
  assert_true(mkv_child(unk, 0, end=8) is None)
  // 上次报告的错例：55 D0 46 不是「母版体 70 字节」。46 = 0100 0110 → 前导零 1 个 → 尺寸是 2 字节 vint，
  // 把下一个字节 55 吃进尺寸：值 (0x46 & 0x3F) << 8 | 0x55 = 0x655 = 1621，头长 4，声明终点远超实际 → 不完整
  let wrong = b"\x55\xD0\x46\x55\xD1\x84\x3E\x80\x00\x00"
  guard mkv_read_header(wrong, at=0) is Some(hw) else { fail("wrong header") }
  assert_eq((hw.id, hw.size, hw.known, hw.len), (0x55D0, 0x655L, true, 4))
  guard mkv_child(wrong, 0, end=wrong.length())
    is Some((idw, bsw, bew, lenw, okw)) else {
    fail("wrong child")
  }
  assert_eq((idw, bsw, bew, lenw, okw), (0x55D0, 4, wrong.length(), 4, false))
  // 正确的 70 字节母版体：单字节尺寸应是 0x80 | 0x46 = C06
  let good = b"\x55\xD0\xC6"
  guard mkv_read_header(good, at=0) is Some(hg) else { fail("good header") }
  assert_eq((hg.size, hg.known, hg.len), (70L, true, 3))
}

// ---------- 第二步：实现后的正式用例（真实 Tracks 路径 + 直接解析） ----------

///|
/// 整文件字节 → 私有轨数组：EBML 头 → Segment → Tracks → mkv_parse_tracks。走的是真实解析路径，不经过报告。
fn mkhv_tracks(file : Bytes) -> Array[MkvTrack] raise {
  let out : Array[MkvTrack] = []
  let n = file.length()
  guard mkv_child(file, 0, end=n) is Some((_, _, hdr_end, _, _)) else {
    fail("EBML header")
  }
  guard mkv_child(file, hdr_end, end=n) is Some((sid, sbs, sbe, _, _)) else {
    fail("Segment")
  }
  assert_eq(sid, 0x18538067)
  let mut pos = sbs
  while pos + 2 <= sbe {
    guard mkv_child(file, pos, end=sbe) is Some((cid, cbs, cbe, _, _)) else {
      break
    }
    if cid == 0x1654AE6B {
      mkv_parse_tracks(file, cbs, cbe, out)
    }
    pos = cbe
  }
  out
}

///|
/// 任意元素（体由调用方手排，尺寸由编码器算）。
fn mkhv_el(id : Int32, body : Bytes) -> Bytes {
  mkf_el(id, body)
}

///|
/// Colour 元素（体由调用方手排）。
fn mkhv_colour(body : Bytes) -> Bytes {
  mkf_el(0x55B0, body)
}

///|
/// MasteringMetadata 元素（子元素由调用方手排，尺寸由编码器算）。
fn mkhv_master(children : Bytes) -> Bytes {
  mkf_el(0x55D0, children)
}

///|
fn mkhv_f32(id : Int32, x : Double) -> Bytes {
  mkf_el(id, mkf_f32(Float::from_double(x)))
}

///|
fn mkhv_f64(id : Int32, x : Double) -> Bytes {
  mkf_el(id, mkf_f64(x))
}

///|
fn mkhv_u(id : Int32, v : Int64) -> Bytes {
  mkf_el(id, mkf_uint(v))
}

///|
/// 锚点 2：MaxCLL 65536（3 字节）、MaxFALL 显式 0、母版子元素倒序（DA..D1）、f32 / f64 混用，十项各不相同。
fn mkhv_anchor2_colour() -> Bytes {
  mkhv_u(0x55BC, 65536L) +
  mkhv_u(0x55BD, 0L) +
  mkhv_master(
    mkhv_f64(0x55DA, 0.5) +
    mkhv_f64(0x55D9, 10000.0) +
    mkhv_f32(0x55D8, 0.625) +
    mkhv_f32(0x55D7, 0.375) +
    mkhv_f32(0x55D6, 0.125) +
    mkhv_f32(0x55D5, 0.75) +
    mkhv_f32(0x55D4, 0.25) +
    mkhv_f32(0x55D3, 0.5) +
    mkhv_f32(0x55D2, 0.0) +
    mkhv_f64(0x55D1, 1.0),
  )
}

///|
fn mkhv_anchor2_values() -> Array[Double?] {
  [
    Some(1.0),
    Some(0.0),
    Some(0.5),
    Some(0.25),
    Some(0.75),
    Some(0.125),
    Some(0.375),
    Some(0.625),
    Some(10000.0),
    Some(0.5),
  ]
}

///|
fn mkhv_master_of(t : MkvTrack) -> MkvMastering raise {
  guard t.mastering is Some(m) else { fail("expected mastering") }
  m
}

///|
fn mkhv_all_none_bad(m : MkvMastering) -> Bool {
  let mut ok = true
  for k in 0..<10 {
    ok = ok && m.v[k] is None && m.bad[k]
  }
  ok
}

///|
test "mkvhdr 真实路径：手排锚点经 EBML 头 → Segment → Tracks → TrackEntry → Video → Colour 读出；两轨各不同不串值；没写 Colour 的轨全空；直接解析同一结果" {
  let anchor = mkhv_anchor_colour()
  let anchor2 = mkhv_anchor2_colour()
  let tracks = mkhv_tracks(
    mkf_file(
      mkf_tracks(
        mkf_vtrack_colour(1L, mkhv_colour(anchor)) +
        mkf_vtrack_colour(2L, mkhv_colour(anchor2)) +
        mkf_vtrack(3L, width=Some(1920L), height=Some(1080L)),
      ),
    ),
  )
  assert_eq(tracks.length(), 3)
  let t1 = tracks[0]
  assert_eq(
    (t1.max_cll, t1.max_fall, t1.cll_blocked, t1.fall_blocked),
    (Some(1000L), Some(400L), false, false),
  )
  let m1 = mkhv_master_of(t1)
  let want1 : Array[Double?] = [
    Some(0.25),
    Some(0.5),
    Some(0.75),
    Some(1.0),
    Some(0.0),
    Some(0.125),
    Some(0.625),
    Some(0.375),
    Some(1000.0),
    Some(0.0),
  ]
  assert_eq(m1.v, want1)
  assert_false(m1.bad.contains(true))
  let t2 = tracks[1]
  assert_eq((t2.max_cll, t2.max_fall), (Some(65536L), Some(0L)))
  assert_eq(mkhv_master_of(t2).v, mkhv_anchor2_values())
  let t3 = tracks[2]
  assert_eq((t3.max_cll, t3.max_fall), (None, None))
  assert_true(t3.mastering is None)
  // 既有色彩解析不受影响：两轨都没写矩阵 / 传递 / 原色
  assert_eq(mkv_colour_info(t1), None)
  // 直接把 Colour 体喂给解析器，同一结果
  let d = mkv_parse_colour_direct(anchor)
  assert_eq((d.max_cll, d.max_fall), (Some(1000L), Some(400L)))
  assert_eq(mkhv_master_of(d).v, want1)
}

///|
test "mkvhdr 零长 / 显式零 / 缺失 / 未知尺寸 / 上次错例 55 D0 46——分别核清" {
  // 零长 MaxCLL（RFC 8794 §6.1 / §7.2 → 0）、显式零 MaxFALL、零长坐标、零长亮度；其余槽缺失
  let zero = mkhv_colour(
    b"\x55\xBC\x80" +
    b"\x55\xBD\x81\x00" +
    b"\x55\xD0\x86\x55\xD1\x80\x55\xD9\x80",
  )
  // 未知尺寸：mkv_child 不返回 → 循环停止，后面的 MaxFALL 读不到
  let unknown = mkhv_colour(b"\x55\xBC\xFF\x55\xBD\x82\x01\x90")
  // 上次报告的错例：46 把下一个字节 55 吃进尺寸 → 母版不完整 → 十槽锁死、不捡半截值
  let wrong = mkhv_colour(b"\x55\xD0\x46\x55\xD1\x84\x3E\x80\x00\x00")
  let tracks = mkhv_tracks(
    mkf_file(
      mkf_tracks(
        mkf_vtrack_colour(1L, zero) +
        mkf_vtrack_colour(2L, unknown) +
        mkf_vtrack_colour(3L, wrong) +
        mkf_vtrack_colour(4L, mkhv_colour(mkhv_u(0x55B1, 1L))),
      ),
    ),
  )
  let t1 = tracks[0]
  assert_eq(
    (t1.max_cll, t1.max_fall, t1.cll_blocked, t1.fall_blocked),
    (Some(0L), Some(0L), false, false),
  )
  let m1 = mkhv_master_of(t1)
  assert_eq((m1.v[0], m1.v[8]), (Some(0.0), Some(0.0)))
  for k in [1, 2, 3, 4, 5, 6, 7, 9] {
    assert_true(m1.v[k] is None)
  }
  assert_false(m1.bad.contains(true))
  let t2 = tracks[1]
  assert_eq((t2.max_cll, t2.max_fall, t2.cll_blocked), (None, None, false))
  assert_true(t2.mastering is None)
  let t3 = tracks[2]
  assert_eq((t3.max_cll, t3.max_fall), (None, None))
  assert_true(mkhv_all_none_bad(mkhv_master_of(t3)))
  let t4 = tracks[3]
  assert_eq((t4.max_cll, t4.max_fall), (None, None))
  assert_true(t4.mastering is None)
  // 直接解析同一结果
  let d = mkv_parse_colour_direct(b"\x55\xD0\x46\x55\xD1\x84\x3E\x80\x00\x00")
  assert_true(mkhv_all_none_bad(mkhv_master_of(d)))
}

///|
test "mkvhdr 截断 / 非法长度 / 溢出 / NaN / Inf / 越界：槽 None 且锁死；合法的宽整数与 f64 大亮度照收" {
  // 截断项必须放在 Colour 体末尾（放中间会按声明吃掉下一个元素的头字节，读成 853 那是合法读法，不是截断）
  let body = mkhv_colour(
    mkhv_u(0x55BD, 1L) +
    mkhv_master(
      mkhv_el(0x55D1, b"\x3F\x80\x00") +
      mkhv_f32(0x55D2, 0.0) +
      mkhv_f32(0x55D3, 0.0) +
      mkhv_f32(0x55D4, 0.0) +
      mkhv_f32(0x55D5, 0.0) +
      mkhv_f32(0x55D6, 0.0) +
      mkhv_f32(0x55D7, 0.0) +
      mkhv_f32(0x55D8, 0.0) +
      mkhv_el(0x55D9, b"\x7E\x37\xE4\x3C\x88\x00\x75\x9C") +
      mkhv_el(0x55DA, b"\x42\x02\xA0\x5F\x20\x00\x00\x00"),
    ) +
    b"\x55\xBC\x82\x03",
  )
  let tracks = mkhv_tracks(
    mkf_file(
      mkf_tracks(
        mkf_vtrack_colour(1L, body) +
        mkf_vtrack_colour(2L, mkhv_colour(b"\x55\xBC\x82")),
      ),
    ),
  )
  let t1 = tracks[0]
  // MaxCLL 声明 2 字节只剩 1 字节 → 不当 1 字节合法值读，None 且锁死
  assert_eq((t1.max_cll, t1.cll_blocked), (None, true))
  assert_eq(t1.max_fall, Some(1L))
  let m1 = mkhv_master_of(t1)
  // 坐标 3 字节 → 坏；坐标 0.0 合法；亮度 1e300（f64）与 1e10 照收
  assert_eq((m1.v[0], m1.bad[0]), (None, true))
  assert_eq(m1.v[1], Some(0.0))
  assert_eq(m1.v[8], Some(1.0e300))
  assert_eq(m1.v[9], Some(1.0e10))
  // 声明 2 字节、剩余 0 字节：不是零长元素（零长元素尺寸为 0），是截断 → None 且锁死
  let t2 = tracks[1]
  assert_eq((t2.max_cll, t2.cll_blocked), (None, true))
  assert_true(t2.mastering is None)
}

///|
test "mkvhdr 非法值逐项：uint 9 字节 / 8 字节最高位 / 浮点 NaN / Inf / 坐标 1.5 / 坐标 -0.5 / 亮度 -1 各自只坏一槽；4 字节 0xFFFFFFFF 与 8 字节 65536 合法" {
  let bad = mkhv_colour(
    mkhv_el(0x55BC, b"\xFF\xFF\xFF\xFF") +
    mkhv_el(0x55BD, b"\x01\x02\x03\x04\x05\x06\x07\x08\x09") +
    mkhv_master(
      mkhv_f32(0x55D1, 0.25) +
      mkhv_el(0x55D2, b"\x7F\xC0\x00\x00") +
      mkhv_el(0x55D3, b"\x7F\x80\x00\x00") +
      mkhv_el(0x55D4, b"\x3F\xC0\x00\x00") +
      mkhv_el(0x55D5, b"\xBF\x00\x00\x00") +
      mkhv_f32(0x55D6, 0.5) +
      mkhv_f32(0x55D7, 0.75) +
      mkhv_f32(0x55D8, 0.125) +
      mkhv_el(0x55D9, b"\xBF\x80\x00\x00") +
      mkhv_f32(0x55DA, 0.375),
    ),
  )
  let good = mkhv_colour(
    mkhv_el(0x55BC, b"\x00\x00\x00\x00\x00\x01\x00\x00") +
    mkhv_el(0x55BD, b"\xFF\xFF\xFF\xFF"),
  )
  let tracks = mkhv_tracks(
    mkf_file(
      mkf_tracks(mkf_vtrack_colour(1L, bad) + mkf_vtrack_colour(2L, good)),
    ),
  )
  let t1 = tracks[0]
  // 4 字节 FF FF FF FF 是合法 uint（放得进 Int64，原值 4294967295）；9 字节的 MaxFALL 非法
  assert_eq(
    (t1.max_cll, t1.cll_blocked, t1.max_fall, t1.fall_blocked),
    (Some(4294967295L), false, None, true),
  )
  let m1 = mkhv_master_of(t1)
  // NaN 的比较不等于自身，用 is None / bad 逐槽核
  assert_eq((m1.v[1], m1.bad[1]), (None, true))
  assert_eq((m1.v[2], m1.bad[2]), (None, true))
  assert_eq((m1.v[3], m1.bad[3]), (None, true))
  assert_eq((m1.v[4], m1.bad[4]), (None, true))
  assert_eq((m1.v[8], m1.bad[8]), (None, true))
  assert_eq(
    (m1.v[0], m1.v[5], m1.v[6], m1.v[7], m1.v[9]),
    (Some(0.25), Some(0.5), Some(0.75), Some(0.125), Some(0.375)),
  )
  let t2 = tracks[1]
  assert_eq((t2.max_cll, t2.max_fall), (Some(65536L), Some(4294967295L)))
}

///|
test "mkvhdr 重复：相同保留；不同 → 冲突锁死；完整后坏、坏后不恢复；两个母版元素合并时逐槽同口径" {
  let same = mkhv_colour(mkhv_u(0x55BC, 1000L) + mkhv_u(0x55BC, 1000L))
  let conflict = mkhv_colour(
    mkhv_u(0x55BC, 1000L) + mkhv_u(0x55BC, 400L) + mkhv_u(0x55BC, 1000L),
  )
  // 截断项放第二个 Colour 元素的末尾（同一 Video 里两个 Colour，各自解析、槽共用）
  let good_then_bad = mkhv_colour(mkhv_u(0x55BC, 1000L)) +
    mkhv_colour(b"\x55\xBC\x82\x03") +
    mkhv_colour(mkhv_u(0x55BC, 1000L))
  let bad_then_good = mkhv_colour(b"\x55\xBC\x82\x03") +
    mkhv_colour(mkhv_u(0x55BC, 1000L))
  let two_masters = mkhv_colour(
    mkhv_master(mkhv_f32(0x55D1, 0.25)) +
    mkhv_master(
      mkhv_f32(0x55D1, 0.25) + mkhv_f32(0x55D2, 0.5) + mkhv_f64(0x55D9, 1000.0),
    ) +
    mkhv_master(mkhv_f64(0x55D9, 2000.0)),
  )
  // 母版子项：相同重复保留、2 字节的坏项锁死不补；半截的 D5（声明 4 只剩 2）放母版末尾
  let m_child = mkhv_colour(
    mkhv_master(
      mkhv_f32(0x55D3, 0.75) +
      mkhv_f32(0x55D3, 0.75) +
      mkhv_f32(0x55D4, 0.25) +
      mkhv_el(0x55D4, b"\x3F\x80") +
      mkhv_f32(0x55D4, 0.25) +
      b"\x55\xD5\x84\x3F\x20",
    ),
  )
  let tracks = mkhv_tracks(
    mkf_file(
      mkf_tracks(
        mkf_vtrack_colour(1L, same) +
        mkf_vtrack_colour(2L, conflict) +
        mkf_vtrack_colour(3L, good_then_bad) +
        mkf_vtrack_colour(4L, bad_then_good) +
        mkf_vtrack_colour(5L, two_masters) +
        mkf_vtrack_colour(6L, m_child),
      ),
    ),
  )
  assert_eq((tracks[0].max_cll, tracks[0].cll_blocked), (Some(1000L), false))
  assert_eq((tracks[1].max_cll, tracks[1].cll_blocked), (None, true))
  assert_eq((tracks[2].max_cll, tracks[2].cll_blocked), (None, true))
  assert_eq((tracks[3].max_cll, tracks[3].cll_blocked), (None, true))
  let m5 = mkhv_master_of(tracks[4])
  assert_eq(
    (m5.v[0], m5.v[1], m5.v[8], m5.bad[8]),
    (Some(0.25), Some(0.5), None, true),
  )
  let m6 = mkhv_master_of(tracks[5])
  assert_eq(
    (m6.v[2], m6.v[3], m6.bad[3], m6.v[4], m6.bad[4]),
    (Some(0.75), None, true, None, true),
  )
}

///|
test "mkvhdr 层级 / 乱序 / 未知子项：MaxCLL 放在 Video 下、LuminanceMax 放在 Colour 下、MaxCLL 放在母版里都不认；倒序与夹杂未知 ID 照读" {
  // mkf_video 的 colour~ 参数原样接在 Video 体末尾：直接放 MaxCLL 元素 = Video 的子元素（错误父级）
  let wrong_parent = mkf_track(
    mkf_el(0xD7, mkf_uint(1L)) +
    mkf_el(0x83, mkf_uint(1)) +
    mkf_el(0x86, mkf_s("V_MPEGH/ISO/HEVC")) +
    mkf_video(
      width=Some(1920L),
      height=Some(1080L),
      colour=mkhv_u(0x55BC, 1000L),
    ),
  )
  let luma_in_colour = mkhv_colour(mkhv_el(0x55D9, b"\x3F\x80\x00\x00"))
  let cll_in_master = mkhv_colour(mkhv_master(mkhv_u(0x55BC, 1000L)))
  let reordered = mkhv_colour(
    mkhv_u(0x55BD, 400L) +
    mkhv_master(
      mkhv_f32(0x55DA, 0.0) +
      mkf_el(0x6D7A, b"\x01") +
      mkhv_f32(0x55D1, 0.25) +
      mkhv_f64(0x55D9, 1000.0),
    ) +
    mkhv_u(0x55BC, 1000L),
  )
  let tracks = mkhv_tracks(
    mkf_file(
      mkf_tracks(
        wrong_parent +
        mkf_vtrack_colour(2L, luma_in_colour) +
        mkf_vtrack_colour(3L, cll_in_master) +
        mkf_vtrack_colour(4L, reordered),
      ),
    ),
  )
  assert_eq((tracks[0].max_cll, tracks[0].max_fall), (None, None))
  assert_true(tracks[0].mastering is None)
  assert_eq(tracks[1].max_cll, None)
  assert_true(tracks[1].mastering is None)
  assert_eq(tracks[2].max_cll, None)
  assert_true(tracks[2].mastering is Some(_))
  assert_true(mkhv_all_none_but_not_bad(mkhv_master_of(tracks[2])))
  let t4 = tracks[3]
  assert_eq((t4.max_cll, t4.max_fall), (Some(1000L), Some(400L)))
  let m4 = mkhv_master_of(t4)
  assert_eq((m4.v[0], m4.v[8], m4.v[9]), (Some(0.25), Some(1000.0), Some(0.0)))
  assert_false(m4.bad.contains(true))
}

///|
fn mkhv_all_none_but_not_bad(m : MkvMastering) -> Bool {
  let mut ok = true
  for k in 0..<10 {
    ok = ok && m.v[k] is None && !m.bad[k]
  }
  ok
}

///|
test "mkvhdr 报告与读量不变：带 HDR 子元素的文件与不带的，报告里的轨 / 色彩 / 位深一致、读取次数一致、无越界请求（HDR 只到私有轨，合流前不可见）" {
  // 对照组：同样 91 字节、但是一个认不出的子元素（6D7A + 88 个零）——文件长度相同，读取序列应完全一致；
  //（直接和不带 HDR 的短文件比读取次数没有意义：Tracks 变大、头窗多读是合法的）
  let filler = mkhv_el(0x6D7A, Bytes::make(88, b'\x00'))
  assert_eq(filler.length(), 91)
  let base = mkf_tracks(
    mkf_vtrack_colour(
      1L,
      mkf_colour(
        matrix=Some(9L),
        transfer=Some(16L),
        primaries=Some(9L),
        range=Some(1L),
        bits=Some(10L),
        raw=filler,
      ),
    ) +
    mkf_atrack(2L),
  )
  let with_hdr = mkf_tracks(
    mkf_vtrack_colour(
      1L,
      mkf_colour(
        matrix=Some(9L),
        transfer=Some(16L),
        primaries=Some(9L),
        range=Some(1L),
        bits=Some(10L),
        raw=mkhv_anchor_colour(),
      ),
    ) +
    mkf_atrack(2L),
  )
  let (r0, run0) = mkf_run_bytes(mkf_file(base))
  let (r1, run1) = mkf_run_bytes(mkf_file(with_hdr))
  assert_eq(r1.tracks.length(), r0.tracks.length())
  let v0 = mkf_video_of(r0, 0)
  let v1 = mkf_video_of(r1, 0)
  assert_eq(
    (v1.color, v1.bit_depth, v1.width, v1.height),
    (v0.color, v0.bit_depth, v0.width, v0.height),
  )
  guard v1.color is Some(c1) else { fail("expected color") }
  assert_eq(
    (c1.primaries, c1.transfer, c1.matrix, c1.full_range),
    (Some(9), Some(16), Some(9), Some(false)),
  )
  assert_eq(r1.file_size, r0.file_size)
  assert_eq(run1.reads, run0.reads)
  assert_eq((run0.oob.length(), run1.oob.length()), (0, 0))
  // 私有轨里确实读到了（走同一真实路径）
  let t = mkhv_tracks(mkf_file(with_hdr))[0]
  assert_eq((t.max_cll, t.max_fall), (Some(1000L), Some(400L)))
  assert_eq(mkhv_master_of(t).v[8], Some(1000.0))
}
