///|
async test "内存读取：读开头、读中间、短读到末尾" {
  let r = @moodiainfo.memory_reader(b"0123456789")
  inspect(r.length(), content="10")
  assert_eq(r.read(at=0, len=4), b"0123")
  assert_eq(r.read(at=6, len=3), b"678")
  assert_eq(r.read(at=8, len=10), b"89")
  assert_eq(r.read(at=10, len=1), b"")
  assert_eq(r.read(at=0, len=0), b"")
}

///|
async test "内存读取：越界和负长度抛错，错误里带位置" {
  let r = @moodiainfo.memory_reader(b"abc")
  try r.read(at=-1, len=1) catch {
    @moodiainfo.ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="-1 3")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  try r.read(at=4, len=1) catch {
    @moodiainfo.ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="4 3")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  try r.read(at=0, len=-1) catch {
    @moodiainfo.ReaderError::NegativeLength(len~) => inspect(len, content="-1")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
}

///|
async test "read_exactly：够就给，不够报 UnexpectedEof" {
  let r = @moodiainfo.memory_reader(b"abcdefgh")
  assert_eq(r.read_exactly(at=2, len=4), b"cdef")
  try r.read_exactly(at=6, len=4) catch {
    @moodiainfo.ReaderError::UnexpectedEof(at~, wanted~, got~) =>
      inspect("\{at} \{wanted} \{got}", content="6 4 2")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  assert_eq(r.read_exactly(at=8, len=0), b"")
}

///|
async test "读取器当参数：泛型和 &Reader 两种传法都行" {
  let r = @moodiainfo.memory_reader(b"hello")
  assert_eq(head_via_bound(r), b"he")
  assert_eq(head_via_ref(r), b"he")
}

///|
async fn[R : @moodiainfo.Reader] head_via_bound(
  r : R,
) -> Bytes raise @moodiainfo.ReaderError {
  r.read(at=0, len=2)
}

///|
async fn head_via_ref(
  r : &@moodiainfo.Reader,
) -> Bytes raise @moodiainfo.ReaderError {
  r.read(at=0, len=2)
}

///|
async test "空数据：长度 0，只能从 0 读 0 个" {
  let r = @moodiainfo.memory_reader(b"")
  inspect(r.length(), content="0")
  assert_eq(r.read(at=0, len=100), b"")
  assert_eq(r.read_exactly(at=0, len=0), b"")
  try r.read(at=1, len=0) catch {
    @moodiainfo.ReaderError::OutOfRange(at~, length~) =>
      inspect("\{at} \{length}", content="1 0")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
}
