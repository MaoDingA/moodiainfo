///|
// WAV 解析助手的白盒测试：私有函数按合成字节直接核，重点是边界、不可信输入和缺值处理。
// 端到端行为在 wav_test.mbt 走公开的 probe 入口核。

///|
test "wav_u16 / u32 / u64：越界返回 -1；u64 最高字节置位（Int64 放不下）返回 -1；字节序跟着参数" {
  let data = b"\x01\x02\x03\x04\x80\x00\x00\x00\x00\x00\x00\x00"
  assert_eq(wav_u16(data, at=0, be=false), 0x0201)
  assert_eq(wav_u16(data, at=0, be=true), 0x0102)
  assert_eq(wav_u16(data, at=11, be=false), -1)
  assert_eq(wav_u16(data, at=-1, be=false), -1)
  assert_eq(wav_u32(data, at=0, be=false), 0x04030201L)
  assert_eq(wav_u32(data, at=0, be=true), 0x01020304L)
  assert_eq(wav_u32(data, at=9, be=false), -1L)
  // 80 00 00 00 00 00 00 00：小端读是 128（合法），大端读最高字节置位、Int64 放不下
  assert_eq(wav_u64(data, at=4, be=false), 128L)
  assert_eq(wav_u64(data, at=4, be=true), -1L)
  assert_eq(wav_u64(data, at=5, be=false), -1L)
  // 01 02 03 04 80 00 00 00：小端读最高字节是 0，合法；大端读最高字节是 0x01 也合法
  assert_eq(wav_u64(data, at=0, be=false), 549823119873L)
  assert_eq(wav_u64(data, at=0, be=true), 0x0102030480000000L)
  // 末字节 0x80：小端读最高字节置位、Int64 放不下；大端读是 128
  let top = b"\x00\x00\x00\x00\x00\x00\x00\x80"
  assert_eq(wav_u64(top, at=0, be=false), -1L)
  assert_eq(wav_u64(top, at=0, be=true), 128L)
  let small = b"\x01\x00\x00\x00\x00\x00\x00\x00"
  assert_eq(wav_u64(small, at=0, be=false), 1L)
  assert_eq(wav_u64(small, at=0, be=true), 0x0100000000000000L)
}

///|
test "wav_hex_pad / wav_hex / wav_all_zero：补零、每字节两位、全 0 判定" {
  assert_eq(wav_hex_pad(1L, width=4), "0001")
  assert_eq(wav_hex_pad(0xFFFEL, width=4), "fffe")
  assert_eq(wav_hex_pad(255L, width=2), "ff")
  assert_eq(wav_hex_pad(0x12345L, width=2), "12345")
  assert_eq(wav_hex(b"\x01\xff"), "01ff")
  assert_eq(wav_hex(b""), "")
  assert_true(wav_all_zero(b"\x00\x00"))
  assert_true(wav_all_zero(b""))
  assert_false(wav_all_zero(b"\x00\x01"))
}

///|
test "wav_bytes_eq：恰好相等才算，数据不够是 false" {
  assert_true(wav_bytes_eq(b"abcdef", at=2, pattern=b"cd"))
  assert_false(wav_bytes_eq(b"abcdef", at=2, pattern=b"cX"))
  assert_false(wav_bytes_eq(b"abc", at=1, pattern=b"bcde"))
  assert_false(wav_bytes_eq(b"abc", at=-1, pattern=b"a"))
}

///|
test "wav_guid_text：前三个字段按小端读成规范文本；不足 16 字节是 None" {
  let guid = b"\x01\x00\x00\x00\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"
  assert_eq(
    wav_guid_text(guid, at=0),
    Some("00000001-0000-0010-8000-00aa00389b71"),
  )
  assert_eq(wav_guid_text(guid, at=1), None)
  assert_eq(
    wav_guid_text(
      b"\x03\x00\x00\x00\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71",
      at=0,
    ),
    Some("00000003-0000-0010-8000-00aa00389b71"),
  )
}

///|
test "riff_root：RIFF / RF64 / RIFX + WAVE 才是 WAVE；头不足 12 字节、非 RIFF、非 WAVE 窗体都不是" {
  assert_eq(riff_root(b"RIFF\x00\x00\x00\x00WAVE"), (false, false, true))
  assert_eq(riff_root(b"RF64\x00\x00\x00\x00WAVE"), (false, true, true))
  assert_eq(riff_root(b"RIFX\x00\x00\x00\x00WAVE"), (true, false, true))
  assert_eq(riff_root(b"RIFF\x00\x00\x00\x00AVI "), (false, false, false))
  assert_eq(riff_root(b"RIFF\x00\x00\x00\x00WAV"), (false, false, false))
  assert_eq(riff_root(b"RIFX\x00\x00\x00\x00WAV"), (false, false, false))
  assert_eq(
    riff_root(b"OggS\x00\x00\x00\x00\x00\x00\x00\x00"),
    (false, false, false),
  )
}

///|
test "riff_limit：根长度可信就用 8 + size；0xFFFFFFFF、超出文件、小于 4 都到文件尾；RIFX 按大端读" {
  assert_eq(riff_limit(b"RIFF\x10\x00\x00\x00WAVE", size=100L, be=false), 24L)
  assert_eq(riff_limit(b"RIFF\xFF\xFF\xFF\xFFWAVE", size=100L, be=false), 100L)
  assert_eq(riff_limit(b"RIFF\x10\x27\x00\x00WAVE", size=100L, be=false), 100L)
  assert_eq(riff_limit(b"RIFF\x03\x00\x00\x00WAVE", size=100L, be=false), 100L)
  assert_eq(riff_limit(b"RIFX\x00\x00\x00\x10WAVE", size=100L, be=true), 24L)
}

///|
test "wav_chunk_header / wav_body_cap：头不足 8 字节是 None；data 和不认的块不读体" {
  assert_eq(wav_chunk_header(b"fmt \x10\x00", be=false), None)
  assert_eq(
    wav_chunk_header(b"fmt \x10\x00\x00\x00", be=false),
    Some(("fmt ", 16L)),
  )
  assert_eq(
    wav_chunk_header(b"fmt \x00\x00\x00\x10", be=true),
    Some(("fmt ", 16L)),
  )
  assert_eq(wav_body_cap("data"), 0)
  assert_eq(wav_body_cap("JUNK"), 0)
  assert_true(wav_body_cap("fmt ") > 0)
  assert_true(wav_body_cap("bext") > 0)
}

///|
test "wav_parse_fmt：不足 16 字节不认；extensible 的 cbSize 不足 22 时扩展当作没给" {
  assert_true(wav_parse_fmt(b"\x00", be=false) is None)
  let base = b"\xFE\xFF\x02\x00\x80\xBB\x00\x00\x00\xEE\x02\x00\x08\x00\x18\x00"
  let short_ext = base + b"\x15\x00" + b"\x14\x00"
  let f = wav_parse_fmt(short_ext, be=false)
  assert_true(f is Some(_))
  let f = f.unwrap()
  assert_eq(f.tag, 0xFFFE)
  assert_eq(f.valid_bits, None)
  assert_eq(f.sub_tag, None)
  assert_eq(f.channels, 2)
  assert_eq(f.sample_rate, 48000L)
  assert_eq(f.bits, 24)
  assert_eq(f.block_align, 8)
}

///|
test "wav_feed：第一个 fmt 生效、第二个不覆盖；普通 RIFF 里的 ds64 不认；RF64 的 fact 0xFFFFFFFF 不信；data 的 0xFFFFFFFF 在 RIFF 里按截断" {
  let layout = wav_layout_default()
  let good = b"\x01\x00\x02\x00\x80\xBB\x00\x00\x00\xEE\x02\x00\x04\x00\x10\x00"
  wav_feed(
    layout,
    "fmt ",
    Some(good),
    body_start=20L,
    declared=16L,
    file_size=100L,
  )
  let other = b"\x01\x00\x01\x00\x40\x1F\x00\x00\x40\x1F\x00\x00\x02\x00\x10\x00"
  wav_feed(
    layout,
    "fmt ",
    Some(other),
    body_start=60L,
    declared=16L,
    file_size=100L,
  )
  let f = layout.fmt.unwrap()
  assert_eq(f.channels, 2)
  assert_eq(f.sample_rate, 48000L)
  // ds64 在普通 RIFF 里不认
  let ds64 = b"\x00\x01\x00\x00\x00\x00\x00\x00" +
    b"\x40\x06\x00\x00\x00\x00\x00\x00" +
    b"\x90\x01\x00\x00\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00"
  wav_feed(
    layout,
    "ds64",
    Some(ds64),
    body_start=40L,
    declared=28L,
    file_size=100L,
  )
  assert_eq(layout.ds64_data_size, None)
  // data 写 0xFFFFFFFF：普通 RIFF 按截断，不完整
  wav_feed(
    layout,
    "data",
    None,
    body_start=44L,
    declared=0xFFFFFFFFL,
    file_size=100L,
  )
  assert_eq(layout.data_start, 44L)
  assert_eq(layout.data_end, 100L)
  assert_eq(layout.data_complete, false)
  assert_eq(wav_samples(layout), None)
  // RF64：ds64 认，fact 的 0xFFFFFFFF 不信，data 的 0xFFFFFFFF 换 ds64 的长度
  let rf = wav_layout_default()
  rf.rf64 = true
  wav_feed(rf, "ds64", Some(ds64), body_start=20L, declared=28L, file_size=100L)
  assert_eq(rf.ds64_data_size, Some(1600L))
  assert_eq(rf.fact_samples, Some(400L))
  wav_feed(
    rf,
    "fact",
    Some(b"\xFF\xFF\xFF\xFF"),
    body_start=48L,
    declared=4L,
    file_size=100L,
  )
  assert_eq(rf.fact_samples, Some(400L))
  wav_feed(
    rf,
    "data",
    None,
    body_start=60L,
    declared=0xFFFFFFFFL,
    file_size=100L,
  )
  assert_eq(rf.data_end, 100L)
  assert_eq(rf.data_complete, false)
}

///|
test "wav_text：NUL 截断、控制字符换 ?、制表换行回车保留、去尾空白、UTF-8 坏字节换 U+FFFD、BOM 不留、按字符数截断" {
  assert_eq(wav_text(b"abc\x00def", max=100), "abc")
  assert_eq(wav_text(b"a\x1b[31m\x7fb", max=100), "a?[31m?b")
  assert_eq(wav_text(b"a\tb\nc\r", max=100), "a\tb\nc")
  assert_eq(wav_text(b"2024   ", max=100), "2024")
  assert_eq(wav_text(b"  x", max=100), "  x")
  assert_eq(wav_text(b"\xFF", max=100), "\u{FFFD}")
  assert_eq(wav_text(b"\xEF\xBB\xBFx", max=100), "x")
  assert_eq(wav_text(b"\xE4\xB8\xAD\xE6\x96\x87", max=1), "中")
  assert_eq(wav_text(b"\xE2\x80\xAE", max=100), "?")
  assert_eq(wav_text(b"\xC2\x85", max=100), "?")
  assert_eq(wav_text(b"\x00", max=100), "")
}

///|
test "wav_codec / wav_bit_depth：位深 0 的 PCM 认不出；extensible 认不出子格式时 None；有效位深超过容器位深按容器报" {
  let zero_bits = wav_parse_fmt(
    b"\x01\x00\x01\x00\x40\x1F\x00\x00\x40\x1F\x00\x00\x00\x00\x00\x00",
    be=false,
  )
  assert_true(zero_bits is Some(_))
  assert_eq(wav_codec(zero_bits.unwrap(), be=false), None)
  let unknown_ext = wav_parse_fmt(
    b"\xFE\xFF\x01\x00\x40\x1F\x00\x00\x40\x1F\x00\x00\x01\x00\x08\x00" +
    b"\x16\x00" +
    b"\x08\x00" +
    b"\x03\x00\x00\x00" +
    b"\x42\x00\x00\x00\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71",
    be=false,
  )
  assert_true(unknown_ext is Some(_))
  assert_eq(wav_codec(unknown_ext.unwrap(), be=false), None)
  assert_eq(wav_bit_depth(unknown_ext.unwrap()), Some(8))
  let over = wav_parse_fmt(
    b"\xFE\xFF\x01\x00\x40\x1F\x00\x00\x40\x1F\x00\x00\x01\x00\x08\x00" +
    b"\x16\x00" +
    b"\x10\x00" +
    b"\x03\x00\x00\x00" +
    b"\x01\x00\x00\x00\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71",
    be=false,
  )
  assert_eq(wav_bit_depth(over.unwrap()), Some(8))
}
