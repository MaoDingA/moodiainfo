///|
/// 测试文件写在 `_build/`（moon test 的工作目录是模块根，`_build/` 不入库）。
/// 每次先独占新建一个带时间戳的目录（必须不存在；不预删、不递归删任何已有东西），再在里面独占新建文件；
/// 用完只删本次所建的那一个文件和空目录，删不掉就点名留下。建不成 / 写不成就让测试失败并保留现场。
async fn[T] with_tmp_file(
  name : String,
  content : Bytes,
  f : async (String) -> T,
) -> T {
  let dir = "_build/file_reader_test_" + name + "-" + @async.now().to_string()
  @fs.mkdir(dir, recursive=false, allow_existing=false)
  let path = dir + "/data.bin"
  @fs.write_binary(path, content, create_mode=@fs.CreateMode::CreateNew)
  defer {
    @fs.remove(path) catch {
      _ =>
        eprintln(
          "注意：测试临时文件没删掉，留在 \{path}（可手动删）",
        )
    }
    @fs.remove(dir) catch {
      _ =>
        eprintln(
          "注意：测试临时目录没删掉，留在 \{dir}（可手动删）",
        )
    }
  }
  f(path)
}

///|
async test "文件读取：长度、开头、中间、短读到末尾、末尾读零个" {
  with_tmp_file("basic", b"0123456789", path => {
    let r = @file.FileReader::open(path)
    defer r.close()
    inspect(r.length(), content="10")
    assert_eq(r.read(at=0, len=4), b"0123")
    assert_eq(r.read(at=6, len=3), b"678")
    assert_eq(r.read(at=8, len=10), b"89")
    assert_eq(r.read(at=10, len=1), b"")
    assert_eq(r.read(at=0, len=0), b"")
  })
}

///|
async test "文件读取：定位读互不影响，短读后再读前面还是对" {
  with_tmp_file("positional", b"abcdefghij", path => {
    let r = @file.FileReader::open(path)
    defer r.close()
    assert_eq(r.read(at=5, len=100), b"fghij")
    assert_eq(r.read(at=0, len=3), b"abc")
    assert_eq(r.read_exactly(at=7, len=3), b"hij")
  })
}

///|
async test "文件读取：越界、负长度、读不够的错和内存读取一样" {
  with_tmp_file("errors", b"abc", path => {
    let r = @file.FileReader::open(path)
    defer r.close()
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
      @moodiainfo.ReaderError::NegativeLength(len~) =>
        inspect(len, content="-1")
      _ => fail("wrong error")
    } noraise {
      _ => fail("expected error")
    }
    try r.read_exactly(at=2, len=2) catch {
      @moodiainfo.ReaderError::UnexpectedEof(at~, wanted~, got~) =>
        inspect("\{at} \{wanted} \{got}", content="2 2 1")
      _ => fail("wrong error")
    } noraise {
      _ => fail("expected error")
    }
  })
}

///|
async test "文件读取：打不开抛 Io，关掉再读抛 Io" {
  try
    @file.FileReader::open("_build/file_reader_test_does_not_exist.bin")
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source.length() > 0, content="true")
    _ => fail("wrong error")
  } noraise {
    _ => fail("expected error")
  }
  with_tmp_file("closed", b"xyz", path => {
    let r = @file.FileReader::open(path)
    r.close()
    try r.read(at=0, len=1) catch {
      @moodiainfo.ReaderError::Io(_) => inspect("io", content="io")
      _ => fail("wrong error")
    } noraise {
      _ => fail("expected error")
    }
    inspect(r.length(), content="3")
  })
}

///|
async test "文件读取：目录及带尾斜线的目录都抛 Io" {
  for path in ["src/file", "src/file/"] {
    try @file.FileReader::open(path) catch {
      @moodiainfo.ReaderError::Io(source~) => assert_false(source.is_empty())
      _ => fail("wrong error")
    } noraise {
      reader => {
        reader.close()
        fail("expected directory error")
      }
    }
  }
}

///|
async test "文件读取：零字节普通文件仍可打开" {
  with_tmp_file("empty", b"", path => {
    let r = @file.FileReader::open(path)
    defer r.close()
    assert_eq(r.length(), 0L)
    assert_eq(r.read(at=0, len=1), b"")
  })
}

///|
/// 成功打开后仍能读、能按偏移读，显式关掉后长度还在。
async test "文件读取：打开成功后读得到，显式关掉" {
  with_tmp_file("opened", b"abcdef", path => {
    let r = @file.FileReader::open(path)
    inspect(r.length(), content="6")
    inspect(r.read(at=2L, len=3) == b"cde", content="true")
    r.close()
    inspect(r.length(), content="6")
  })
}

///|
async test "文件读取：当 Reader 用，泛型和 &Reader 两种传法" {
  with_tmp_file("as_reader", b"hello file", path => {
    let r = @file.FileReader::open(path)
    defer r.close()
    assert_eq(head_via_bound(r), b"he")
    assert_eq(head_via_ref(r), b"he")
  })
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
