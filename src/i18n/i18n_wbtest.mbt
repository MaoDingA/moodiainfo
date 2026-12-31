///|
/// 白盒：数值 / 时间格式化的精确值与边界（纯同步）。

///|
fn tr_r(n : Int64, d : Int64) -> @moodiainfo.Rational {
  @moodiainfo.Rational::make(num=n, den=d).unwrap()
}

///|
test "tr_rat_decimal: exact for 2/5 denominators, 6 places otherwise, no trailing zeros, overflow-safe" {
  assert_eq(tr_rat_decimal(tr_r(25, 1)), Some("25"))
  assert_eq(tr_rat_decimal(tr_r(1, 2)), Some("0.5"))
  assert_eq(tr_rat_decimal(tr_r(2402, 1000)), Some("2.402"))
  assert_eq(tr_rat_decimal(tr_r(30000, 1001)), Some("29.97003"))
  assert_eq(tr_rat_decimal(tr_r(1, 3)), Some("0.333333"))
  assert_eq(tr_rat_decimal(tr_r(2, 3)), Some("0.666667"))
  assert_eq(tr_rat_decimal(tr_r(24, 1)), Some("24"))
  assert_eq(tr_rat_decimal(tr_r(0, 7)), Some("0"))
  assert_eq(tr_rat_decimal(tr_r(-1, 4)), Some("-0.25"))
  // 大分子：× 10^9 溢出 Int64 时自动降位，不能出错
  assert_eq(tr_rat_decimal(tr_r(9999999999L, 10000000000L)), Some("1"))
  assert_eq(
    tr_rat_decimal(tr_r(9223372036854775807L, 1)),
    Some("9223372036854775807"),
  )
}

///|
test "tr_rat_ratio / tr_rat_ms / tr_clock: exact values, rounding, negatives" {
  assert_eq(tr_rat_ratio(tr_r(30000, 1001)), "30000/1001")
  assert_eq(tr_rat_ratio(tr_r(5, 1)), "5")
  assert_eq(tr_rat_ms(tr_r(2402, 1000)), Some(2402L))
  assert_eq(tr_rat_ms(tr_r(1, 3)), Some(333L))
  assert_eq(tr_rat_ms(tr_r(2, 3)), Some(667L))
  assert_eq(tr_rat_ms(tr_r(1, 2000)), Some(1L))
  assert_eq(tr_rat_ms(tr_r(9223372036854775807L, 1)), None)
  assert_eq(tr_clock(tr_r(2402, 1000)), Some("00:00:02.402"))
  assert_eq(tr_clock(tr_r(800, 48000)), Some("00:00:00.017"))
  assert_eq(tr_clock(tr_r(3661, 1)), Some("01:01:01.000"))
  assert_eq(tr_clock(tr_r(0, 1)), Some("00:00:00.000"))
  assert_eq(tr_clock(tr_r(-1, 2)), None)
  // 毫秒换算溢出 Int64（num × 1000）→ 取不到值，不显示成 00:00:00.000
  assert_eq(tr_clock(tr_r(9223372036854775807L, 1)), None)
}

///|
test "tr_iso8601: known instants and leap days" {
  assert_eq(tr_iso8601(0L), "1970-01-01T00:00:00Z")
  assert_eq(tr_iso8601(1600000000L), "2020-09-13T12:26:40Z")
  assert_eq(tr_iso8601(951782400L), "2000-02-29T00:00:00Z")
  assert_eq(tr_iso8601(1709164800L), "2024-02-29T00:00:00Z")
}

///|
test "tr_aspect: reduced, zero or negative none" {
  assert_eq(tr_aspect(1920, 1080), Some("16:9"))
  assert_eq(tr_aspect(1440, 1080), Some("4:3"))
  assert_eq(tr_aspect(0, 1080), None)
  assert_eq(tr_aspect(1920, 0), None)
  assert_eq(tr_aspect(-1, 1080), None)
}

///|
test "tr_rat_ms never rounds 0.x ms up into a fake value and tr_clock is deterministic" {
  // 半毫秒进位：1/2000 s = 0.5 ms → 1
  assert_eq(tr_rat_ms(tr_r(1, 2000)), Some(1L))
  // 两次调用相同
  assert_eq(tr_clock(tr_r(3003, 1250)), tr_clock(tr_r(3003, 1250)))
}
