///|
test "Rational：约分、符号、相等" {
  assert_eq(
    @moodiainfo.Rational::make(num=60000, den=2002),
    Some({ num: 30000, den: 1001, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=25, den=1),
    Some({ num: 25, den: 1, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=0, den=99),
    Some({ num: 0, den: 1, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=7, den=-14),
    Some({ num: -1, den: 2, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=-7, den=-14),
    Some({ num: 1, den: 2, }),
  )
  assert_eq(@moodiainfo.Rational::make(num=1, den=0), None)
  assert_eq(
    @moodiainfo.Rational::make(num=60000, den=2002),
    @moodiainfo.Rational::make(num=30000, den=1001),
  )
}

///|
test "Rational：Int64 的极值也不崩" {
  let min = -9223372036854775808L
  let max = 9223372036854775807L
  // -2^63 / 2^62 = -2/1；|min| 要当无符号算才不溢出
  assert_eq(
    @moodiainfo.Rational::make(num=min, den=max / 2 + 1),
    Some({ num: -2, den: 1, }),
  )
  // 2^63 不在 Int64 里：分母是 min 时约分后是 -1/2^62
  assert_eq(
    @moodiainfo.Rational::make(num=2, den=min),
    Some({ num: -1, den: 4611686018427387904L, }),
  )
  // min / -1 = +2^63，放不进 Int64：返回 None，不给错值
  assert_eq(@moodiainfo.Rational::make(num=min, den=-1), None)
  // 没法约分的 min/3 原样表示得下
  assert_eq(
    @moodiainfo.Rational::make(num=min, den=3),
    Some({ num: min, den: 3, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=max, den=max),
    Some({ num: 1, den: 1, }),
  )
}

///|
test "Rational：分母是 Int64 最小值——分母恒正，放不进 Int64 就 None" {
  let min = -9223372036854775808L
  let half = 4611686018427387904L // 2^62
  // 1/min、3/min、-1/min：约分后分母 2^63 放不进 Int64 → None（同 min/-1 的口径）
  assert_eq(@moodiainfo.Rational::make(num=1, den=min), None)
  assert_eq(@moodiainfo.Rational::make(num=3, den=min), None)
  assert_eq(@moodiainfo.Rational::make(num=-1, den=min), None)
  assert_eq(@moodiainfo.Rational::make(num=7, den=min), None)
  // 能约掉的照常：2/min = -1/2^62、-2/min = 1/2^62、4/min = -1/2^61
  assert_eq(
    @moodiainfo.Rational::make(num=2, den=min),
    Some({ num: -1, den: half, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=-2, den=min),
    Some({ num: 1, den: half, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=4, den=min),
    Some({ num: -1, den: half / 2L, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=-6, den=min),
    Some({ num: 3, den: half, }),
  )
  // min/min = 1/1；min/-1 = +2^63 放不进；min/1 原样；0/min = 0/1
  assert_eq(
    @moodiainfo.Rational::make(num=min, den=min),
    Some({ num: 1, den: 1, }),
  )
  assert_eq(@moodiainfo.Rational::make(num=min, den=-1), None)
  assert_eq(
    @moodiainfo.Rational::make(num=min, den=1),
    Some({ num: min, den: 1, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=0, den=min),
    Some({ num: 0, den: 1, }),
  )
  // 零分母、普通负数不受影响
  assert_eq(@moodiainfo.Rational::make(num=5, den=0), None)
  assert_eq(@moodiainfo.Rational::make(num=0, den=0), None)
  assert_eq(
    @moodiainfo.Rational::make(num=0, den=-7),
    Some({ num: 0, den: 1, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=-6, den=-4),
    Some({ num: 3, den: 2, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=6, den=-4),
    Some({ num: -3, den: 2, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=-30000, den=-1001),
    Some({ num: 30000, den: 1001, }),
  )
  assert_eq(
    @moodiainfo.Rational::make(num=30000, den=-1001),
    Some({ num: -30000, den: 1001, }),
  )
  // 不变量：凡是 Some，分母为正且值不变（交叉相乘；两边是同一个乘积，溢出也一致）
  for num in [min, -7L, -2L, -1L, 0L, 1L, 2L, 7L] {
    for den in [min, min + 1L, -half, -3L, -1L, 1L, 3L, half] {
      match @moodiainfo.Rational::make(num~, den~) {
        Some({ num: n, den: d, }) => {
          assert_true(d > 0L)
          if num != 0L {
            assert_eq(n * den, num * d)
          }
        }
        None => ()
      }
    }
  }
}

///|
test "Rational：极值附近的文本和 JSON 序列化" {
  let min = -9223372036854775808L
  let r_min = @moodiainfo.Rational::make(num=min, den=3).unwrap()
  assert_eq(r_min.to_string(), "-9223372036854775808/3")
  assert_eq(
    r_min.to_json().stringify(),
    "{\"num\":-9223372036854775808,\"den\":3}",
  )
  let r_half = @moodiainfo.Rational::make(num=2, den=min).unwrap()
  assert_eq(r_half.to_string(), "-1/4611686018427387904")
  assert_eq(
    r_half.to_json().stringify(),
    "{\"num\":-1,\"den\":4611686018427387904}",
  )
  let r_zero = @moodiainfo.Rational::make(num=0, den=min).unwrap()
  assert_eq(r_zero.to_string(), "0/1")
  assert_eq(r_zero.to_json().stringify(), "{\"num\":0,\"den\":1}")
  let r_neg = @moodiainfo.Rational::make(num=-30000, den=-1001).unwrap()
  assert_eq(r_neg.to_string(), "30000/1001")
  // 放不进的构造本来就没有值，不进入序列化
  assert_true(@moodiainfo.Rational::make(num=1, den=min) is None)
}

///|
test "Rational：文本形式和 of_int、is_zero" {
  let r = @moodiainfo.Rational::make(num=30000, den=1001).unwrap()
  assert_eq(r.to_string(), "30000/1001")
  assert_eq(@moodiainfo.Rational::of_int(25).to_string(), "25/1")
  assert_false(r.is_zero())
  assert_true(@moodiainfo.Rational::of_int(0).is_zero())
}

///|
test "Duration：make 拒绝非正 timescale，seconds 给有理数" {
  assert_eq(@moodiainfo.Duration::make(units=5, timescale=0), None)
  assert_eq(@moodiainfo.Duration::make(units=5, timescale=-3), None)
  let d = @moodiainfo.Duration::make(units=150000, timescale=30000).unwrap()
  assert_eq(d.seconds(), Some({ num: 5, den: 1, }))
  assert_eq(d.to_string(), "150000/30000 s")
  let ntsc = @moodiainfo.Duration::make(units=1001, timescale=30000).unwrap()
  assert_eq(ntsc.seconds(), Some({ num: 1001, den: 30000, }))
}
