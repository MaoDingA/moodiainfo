///|
/// `read_slice` 和 `exact_or_eof` 是 `MemoryReader` 两个 async 方法的本体。
/// 这里用同步测试把同一套边界规则跑一遍，wasm-gc 这种不支持 async 的目标也能验。
/// async 那层（trait 转发、默认方法、泛型参数）在 reader_test.mbt 里验。

///|
test "read_slice：读开头、读中间、短读到末尾、末尾读零个" {
  let data = b"0123456789"
  assert_eq(read_slice(data, at=0, len=4), b"0123")
  assert_eq(read_slice(data, at=6, len=3), b"678")
  assert_eq(read_slice(data, at=8, len=10), b"89")
  assert_eq(read_slice(data, at=10, len=1), b"")
  assert_eq(read_slice(data, at=0, len=0), b"")
}

///|
test "read_slice：越界和负长度抛错，错误里带位置" {
  let data = b"abc"
  try read_slice(data, at=-1, len=1) catch {
    ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="-1 3")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  try read_slice(data, at=4, len=1) catch {
    ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="4 3")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  try read_slice(data, at=0, len=-1) catch {
    ReaderError::NegativeLength(len~) => inspect(len, content="-1")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  // 等于长度是文件末尾，允许；再往后一位就不行
  assert_eq(read_slice(data, at=3, len=5), b"")
}

///|
test "exact_or_eof：够就原样给，不够报 UnexpectedEof" {
  assert_eq(exact_or_eof(b"cdef", at=2, len=4), b"cdef")
  try exact_or_eof(b"gh", at=6, len=4) catch {
    ReaderError::UnexpectedEof(at~, wanted~, got~) =>
      inspect("\{at} \{wanted} \{got}", content="6 4 2")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  assert_eq(exact_or_eof(b"", at=8, len=0), b"")
}

///|
test "空数据：长度 0，只能从 0 读 0 个" {
  let data = b""
  assert_eq(read_slice(data, at=0, len=100), b"")
  assert_eq(exact_or_eof(read_slice(data, at=0, len=0), at=0, len=0), b"")
  try read_slice(data, at=1, len=0) catch {
    ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="1 0")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
}

///|
test "大偏移：Int64 的 at 不会在 Int32 范围内被截断" {
  let data = b"xyz"
  try read_slice(data, at=3000000000L, len=1) catch {
    ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="3000000000 3")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
}
