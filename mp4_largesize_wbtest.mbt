///|
/// 合法扩展长度 4GiB+16 落在只有几十字节的缓冲里：按 64 位比较后截到数据尾，其后的 moov
/// 不可达——iso_parse 无时长、零轨道。与「最高位为 1 的非法尺寸」是两个用例，分开成立。
test "iso_box_range：合法 largesize 超出 Int32 时仍按 64 位比较并截到数据尾，moov 不可达" {
  let moov = b"\x00\x00\x00\x24moov" +
    b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x03\xE8" +
    b"\x00\x00\x07\xD0"
  // free：size=1，largesize = 0x1_0000_0010（4GiB+16），低 32 位恰是 16
  let data = b"\x00\x00\x00\x01free" +
    b"\x00\x00\x00\x01\x00\x00\x00\x10" +
    moov
  guard iso_box_range(data, 0) is Some((bs, be)) else { fail("坏盒") }
  assert_eq(bs, 16)
  assert_eq(be, data.length())
  let (dur, tracks) = iso_parse(data)
  assert_true(dur is None)
  assert_eq(tracks.length(), 0)
  // 低 32 位落在 [8, 数据长) 之外也不该走停成负数：2^31 + 8 应截到数据尾
  let data2 = b"\x00\x00\x00\x01free" +
    b"\x00\x00\x00\x00\x80\x00\x00\x08" +
    moov
  guard iso_box_range(data2, 0) is Some((_, be2)) else { fail("坏盒 2") }
  assert_eq(be2, data2.length())
}

///|
/// 补充反例：largesize 高 32 位置位（≥ 2^63）是非法尺寸，整盒不认、其后内容不解析；
/// 与合法 size=0（延伸到末尾）分开；合法大盒跳过与截断边界照旧。
test "iso_box_span：largesize 高位置位按坏盒处理，不把其后的 moov/mdat 当有效内容" {
  let moov = b"\x00\x00\x00\x24moov" +
    b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x03\xE8" +
    b"\x00\x00\x00\x07\xD0"
  // 高位置位的 free：坏盒（None），不是延伸到末尾；moov 不可达
  let bad_free = b"\x00\x00\x00\x01free" +
    b"\x80\x00\x00\x00\x00\x00\x00\x00" +
    moov
  assert_true(
    iso_box_span(bad_free, 0, length=bad_free.length().to_int64()) is None,
  )
  assert_true(iso_box_range(bad_free, 0) is None)
  let (d1, t1) = iso_parse(bad_free)
  assert_true(d1 is None)
  assert_eq(t1.length(), 0)
  // 高位置位的 mdat：同样坏盒；其后的伪 moov 不解析、不记载荷
  let bad_mdat = b"\x00\x00\x00\x01mdat" +
    b"\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF" +
    moov
  assert_true(
    iso_box_span(bad_mdat, 0, length=bad_mdat.length().to_int64()) is None,
  )
  let (d2, t2) = iso_parse(bad_mdat)
  assert_true(d2 is None)
  assert_eq(t2.length(), 0)
  // 合法 size=0 的 free：延伸到数据尾（合法），moov 同样不可达但语义不同
  let zero_free = b"\x00\x00\x00\x00free" + moov
  guard iso_box_span(zero_free, 0, length=zero_free.length().to_int64())
    is Some((bs, be)) else {
    fail("size=0 的 free 应合法")
  }
  assert_eq(bs, 8L)
  assert_eq(be, zero_free.length().to_int64())
  let (d3, _) = iso_parse(zero_free)
  assert_true(d3 is None)
  // 合法 size=0 的 mdat：载荷到数据尾（既有语义保留）
  let zero_mdat = b"\x00\x00\x00\x00mdat" + b"\x00\x01\x5F\x90"
  guard iso_box_span(zero_mdat, 0, length=zero_mdat.length().to_int64())
    is Some((bs2, be2)) else {
    fail("size=0 的 mdat 应合法")
  }
  assert_eq(bs2, 8L)
  assert_eq(be2, 12L)
  // 合法 largesize（4GiB+16）落在只有几十字节的缓冲里：截到数据尾，moov 不可达
  let big_free = b"\x00\x00\x00\x01free" +
    b"\x00\x00\x00\x01\x00\x00\x00\x10" +
    moov
  guard iso_box_span(big_free, 0, length=big_free.length().to_int64())
    is Some((_, be3)) else {
    fail("合法 largesize 应可解析")
  }
  assert_eq(be3, big_free.length().to_int64())
  // largesize 头被截断（只剩 12 字节）：坏盒
  let cut = b"\x00\x00\x00\x01free" + b"\x00\x00\x00\x01\x00\x00"
  assert_true(iso_box_span(cut, 0, length=cut.length().to_int64()) is None)
  // 合法 largesize 但小于头长（16 字节盒声明 8）：坏盒
  let tiny = b"\x00\x00\x00\x01free" + b"\x00\x00\x00\x00\x00\x00\x00\x08"
  assert_true(iso_box_span(tiny, 0, length=tiny.length().to_int64()) is None)
}

///|
/// 补充反例：faststart moov 的 tmcd 首样本偏移落在高位置位坏盒之后——遍历在坏盒停止、
/// 没有可认的 mdat 载荷，不读时间码；游标不绕回（坏盒不会被当成 0 字节继续往后扫）。
test "iso_parse：坏 largesize 盒后的内容不当载荷，tmcd 首样本留空" {
  // ftyp(16) + moov(tmcd 轨，stco 指向 300) + 坏 free + 300 处的 4 字节
  let moov = wb_tmcd_file(b"", b"", b"\x00\x00\x01\x2C") // 300
  let prefix = b"\x00\x00\x00\x10ftypisom" + b"\x00\x00\x00\x00"
  let bad_free = b"\x00\x00\x00\x01free" + b"\x80\x00\x00\x00\x00\x00\x00\x00"
  let filler : Array[Byte] = Array::make(
    300 - prefix.length() - moov.length() - bad_free.length(),
    0,
  )
  let data = prefix +
    moov +
    bad_free +
    Bytes::from_array(filler) +
    b"\x00\x01\x5F\x90"
  assert_eq(data.length(), 304)
  let (dur, tracks) = iso_parse(data)
  assert_eq(tracks.length(), 1)
  match tracks[0] {
    Track::Timecode(t) => {
      assert_eq(t.start_frame, None)
      assert_eq(t.timescale, Some(12800L))
    }
    _ => fail("应有时间码轨")
  }
  assert_true(dur is Some(_))
}
