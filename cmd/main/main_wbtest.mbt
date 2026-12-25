///|
// cmd/main 专用回归：普通模式读文件头的长度边界（白盒，放 cmd/main 目录）。
// 大文件（≥ 2 GiB）没法进仓库，这里用纯函数核「先在 64 位上取 min 再窄化」，
// 并把旧做法（先转 Int32）的回绕值钉住，防止回退。

///|
/// 文件头读取长度 = min(文件长度, count)，文件长度用 64 位比较：
/// 2 GiB / 4 GiB / 4 GiB+ / 16 GiB / Int64 最大值都恰好读 count 字节。
test "readable_count：文件长度 ≥ 2 GiB 时文件头读取长度仍是 count" {
  let count : Int32 = 65536
  assert_eq(@moodiainfo.readable_count(length=0L, at=0, len=count), 0)
  assert_eq(@moodiainfo.readable_count(length=1L, at=0, len=count), 1)
  assert_eq(@moodiainfo.readable_count(length=65535L, at=0, len=count), 65535)
  assert_eq(@moodiainfo.readable_count(length=65536L, at=0, len=count), 65536)
  assert_eq(@moodiainfo.readable_count(length=65537L, at=0, len=count), 65536)
  assert_eq(
    @moodiainfo.readable_count(length=2147483648L, at=0, len=count),
    count,
  )
  assert_eq(
    @moodiainfo.readable_count(length=2147483649L, at=0, len=count),
    count,
  )
  assert_eq(
    @moodiainfo.readable_count(length=4294967296L, at=0, len=count),
    count,
  )
  assert_eq(
    @moodiainfo.readable_count(length=4294967396L, at=0, len=count),
    count,
  )
  assert_eq(
    @moodiainfo.readable_count(length=17179869184L, at=0, len=count),
    count,
  )
  assert_eq(
    @moodiainfo.readable_count(length=9223372036854775807L, at=0, len=count),
    count,
  )
}

///|
/// 为什么不能先转 Int32：2 GiB 变负数、4 GiB 变 0、4 GiB+1 变 1——
/// 这正是旧 read_head 的做法，会让 ≥ 2 GiB 的文件读错长度。
test "Int64::to_int 在 ≥ 2 GiB 的文件长度上回绕" {
  assert_true(2147483648L.to_int() < 0)
  assert_eq(4294967296L.to_int(), 0)
  assert_eq(4294967297L.to_int(), 1)
}
