///|
/// reader_limits_test.mbt —— `readable_count` 的边界回归（黑盒，纯函数，不分配数据、不碰文件）。
/// 契约按 reader.mbt 的文档：`at` 越界（at < 0 或 at > length）抛 `OutOfRange(at, length)`；
/// `len < 0` 抛 `NegativeLength(len)`；否则返回实际能读的字节数（到末尾短读，最少 0）。
/// 重点钉「length 取 Int64 最大值、at 贴着末尾」时不能回绕：旧做法先算 at + len 会得到 len 本身。

///|
let i64max : Int64 = 9223372036854775807L

///|
let i32max : Int32 = 2147483647

///|
let i32min : Int32 = -2147483648

///|
fn expect_oor(length_~ : Int64, at_~ : Int64, len_~ : Int32) -> Unit raise {
  try @moodiainfo.readable_count(length=length_, at=at_, len=len_) catch {
    @moodiainfo.ReaderError::OutOfRange(at~, length~) => {
      assert_eq(at, at_)
      assert_eq(length, length_)
    }
    _ => fail("wrong error: want OutOfRange(\{at_}, \{length_})")
  } noraise {
    n => fail("expected OutOfRange(\{at_}, \{length_}), got \{n}")
  }
}

///|
fn expect_neg(length_~ : Int64, at_~ : Int64, len_~ : Int32) -> Unit raise {
  try @moodiainfo.readable_count(length=length_, at=at_, len=len_) catch {
    @moodiainfo.ReaderError::NegativeLength(len~) => assert_eq(len, len_)
    _ => fail("wrong error: want NegativeLength(\{len_})")
  } noraise {
    n => fail("expected NegativeLength(\{len_}), got \{n}")
  }
}

///|
fn expect_count(
  length_~ : Int64,
  at_~ : Int64,
  len_~ : Int32,
  want~ : Int32,
) -> Unit raise {
  assert_eq(@moodiainfo.readable_count(length=length_, at=at_, len=len_), want)
}

// ---------------- length = Int64 最大值：at 在末尾或末尾前几字节，at + len 会超出 Int64 ----------------

///|
test "末尾 at=length len=0 → 0" {
  expect_count(length_=i64max, at_=i64max, len_=0, want=0)
}

///|
test "末尾 at=length len=1 → 0（不能回绕成 1）" {
  expect_count(length_=i64max, at_=i64max, len_=1, want=0)
}

///|
test "末尾 at=length len=Int32max → 0（不能回绕成 Int32max）" {
  expect_count(length_=i64max, at_=i64max, len_=i32max, want=0)
}

///|
test "末尾前 1 at=length-1 len=1 → 1" {
  expect_count(length_=i64max, at_=i64max - 1L, len_=1, want=1)
}

///|
test "末尾前 1 at=length-1 len=2 → 1（短读，不能回绕成 2）" {
  expect_count(length_=i64max, at_=i64max - 1L, len_=2, want=1)
}

///|
test "末尾前 1 at=length-1 len=Int32max → 1（短读，不能回绕成 Int32max）" {
  expect_count(length_=i64max, at_=i64max - 1L, len_=i32max, want=1)
}

///|
test "末尾前 5 at=length-5 len=10 → 5" {
  expect_count(length_=i64max, at_=i64max - 5L, len_=10, want=5)
}

// ---------------- length = Int64 最大值：at + len 不超出 Int64，结果仍是 len ----------------

///|
test "开头 at=0 len=Int32max → Int32max" {
  expect_count(length_=i64max, at_=0L, len_=i32max, want=i32max)
}

///|
test "恰好到末尾 at=length-Int32max len=Int32max → Int32max" {
  expect_count(
    length_=i64max,
    at_=i64max - i32max.to_int64(),
    len_=i32max,
    want=i32max,
  )
}

// ---------------- 越界与负长度（小 length；越界检查先于负长度） ----------------

///|
test "length=10 at=11 → OutOfRange(11, 10)" {
  expect_oor(length_=10L, at_=11L, len_=1)
}

///|
test "length=10 at=-1 → OutOfRange(-1, 10)" {
  expect_oor(length_=10L, at_=-1L, len_=1)
}

///|
test "length=10 at=10 len=1 → 0（at 等于 length 是末尾，合法）" {
  expect_count(length_=10L, at_=10L, len_=1, want=0)
}

///|
test "length=10 at=0 len=-1 → NegativeLength(-1)" {
  expect_neg(length_=10L, at_=0L, len_=-1)
}

///|
test "length=10 at=0 len=Int32min → NegativeLength(Int32min)" {
  expect_neg(length_=10L, at_=0L, len_=i32min)
}

///|
test "length=10 at=10 len=-1 → NegativeLength（at 等于 length 不算越界）" {
  expect_neg(length_=10L, at_=10L, len_=-1)
}

///|
test "length=10 at=11 len=-1 → OutOfRange（越界先于负长度）" {
  expect_oor(length_=10L, at_=11L, len_=-1)
}
