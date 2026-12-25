///|
/// 有理数 `num / den`，已约分，`den` 恒为正。
///
/// 帧率、时长比这类量不能糊成小数：30000/1001 就是 30000/1001，不是 29.97。
/// 文件里读到的原值用 `make` 建；比较按约分后的值算，所以 60000/2002 和 30000/1001 相等。
#derive(Debug, Eq)
pub(all) struct Rational {
  /// 分子，符号放这里。
  num : Int64
  /// 分母，恒为正。
  den : Int64
}

///|
/// 用分子分母构造，顺手约分、把符号挪到分子上，分母恒为正。
/// 分母为 0、或约分后分子 / 分母放不进 Int64（分母是 Int64 最小值且没约掉、分子是 +2^63）时返回 None，
/// 不给负分母或错符号的值。
///
/// ```mbt check
/// test {
///   assert_eq(
///     @moodiainfo.Rational::make(num=30000, den=1001),
///     Some({ num: 30000, den: 1001, }),
///   )
///   assert_eq(
///     @moodiainfo.Rational::make(num=-6, den=-4),
///     Some({ num: 3, den: 2, }),
///   )
///   assert_eq(
///     @moodiainfo.Rational::make(num=10, den=-4),
///     Some({ num: -5, den: 2, }),
///   )
///   assert_eq(
///     @moodiainfo.Rational::make(num=60000, den=2002),
///     Some({ num: 30000, den: 1001, }),
///   )
///   assert_eq(@moodiainfo.Rational::make(num=1, den=0), None)
///   assert_eq(@moodiainfo.Rational::make(num=0, den=7), Some({ num: 0, den: 1, }))
/// }
/// ```
pub fn Rational::make(num~ : Int64, den~ : Int64) -> Rational? {
  if den == 0 {
    None
  } else {
    // 符号单独记，绝对值按无符号算：Int64 的最小值取负会溢出
    let negative = (num < 0) != (den < 0)
    let mun = magnitude(num)
    let mud = magnitude(den)
    let g = gcd_u64(mun, mud)
    let un = if g > 1 { mun / g } else { mun }
    let ud = if g > 1 { mud / g } else { mud }
    let two_pow_63 : UInt64 = 9223372036854775808UL
    if ud >= two_pow_63 {
      // 约分后分母仍是 2^63（|den| 是 Int64 最小值且没约掉）：Int64 放不下正分母，
      // 不硬塞成负数（符号会错）；和分母为 0 一样返回 None
      None
    } else if un >= two_pow_63 {
      // 只有 |num| = 2^63（Int64 最小值）且没约分时走到这里：
      // 负的还能原样表示，正的放不进 Int64
      if negative {
        Some({ num: -9223372036854775808L, den: ud.reinterpret_as_int64(), })
      } else {
        None
      }
    } else {
      let n = un.reinterpret_as_int64()
      Some({
        num: if negative {
          -n
        } else {
          n
        },
        den: ud.reinterpret_as_int64(),
      })
    }
  }
}

///|
/// 整数也能当有理数：`n / 1`。
pub fn Rational::of_int(n : Int64) -> Rational {
  { num: n, den: 1, }
}

///|
/// 约分后的有理数是不是零。
pub fn Rational::is_zero(self : Rational) -> Bool {
  self.num == 0
}

///|
/// 文本形式 `num/den`，例如 `30000/1001`、`25/1`。
pub impl Show for Rational with fn output(self, logger) {
  logger.write_string("\{self.num}/\{self.den}")
}

///|
pub extend Rational with Show::{to_string}

///|
/// 一个 Int64 的绝对值，按 UInt64 算，所以 `Int64` 的最小值也算得对。
fn magnitude(n : Int64) -> UInt64 {
  if n < 0 {
    (-n).reinterpret_as_uint64()
  } else {
    n.reinterpret_as_uint64()
  }
}

///|
/// 欧几里得算法求最大公约数。`b` 为 0 时结果是 `a`。
fn gcd_u64(a : UInt64, b : UInt64) -> UInt64 {
  let mut a = a
  let mut b = b
  while b != 0 {
    let t = a % b
    a = b
    b = t
  }
  a
}

///|
/// 时长：`units` 个 tick，每秒 `timescale` 个 tick。
///
/// 保留文件里的原值：MP4 是媒体时间基上的计数，MKV 是纳秒，WAV 是采样数。
/// 要秒数就用 `seconds`，拿到的是有理数。
#derive(Debug, Eq)
pub(all) struct Duration {
  /// tick 数。
  units : Int64
  /// 每秒多少个 tick，恒为正。
  timescale : Int64
}

///|
/// 构造时长。`timescale` 不是正数时返回 None。
///
/// ```mbt check
/// test {
///   assert_eq(
///     @moodiainfo.Duration::make(units=150000, timescale=30000),
///     Some({ units: 150000, timescale: 30000, }),
///   )
///   assert_eq(@moodiainfo.Duration::make(units=1, timescale=0), None)
/// }
/// ```
pub fn Duration::make(units~ : Int64, timescale~ : Int64) -> Duration? {
  if timescale <= 0 {
    None
  } else {
    Some({ units, timescale, })
  }
}

///|
/// 换成秒数（有理数）。
pub fn Duration::seconds(self : Duration) -> Rational? {
  Rational::make(num=self.units, den=self.timescale)
}

///|
/// 文本形式 `units/timescale s`，例如 `150000/30000 s`。
pub impl Show for Duration with fn output(self, logger) {
  logger.write_string("\{self.units}/\{self.timescale} s")
}

///|
pub extend Duration with Show::{to_string}
