///|
// FLAC 解析助手的白盒测试：私有函数按合成字节直接核，重点是位域、块头、边界和坏输入的缺值处理。
// 端到端行为在 flac_test.mbt 走公开的 probe 入口核。

///|
/// 小端 32 位（白盒测试包里没有 wav_test 的助手，自己写一个）
fn fl_le32(v : Int64) -> Bytes {
  let mut out : Bytes = b""
  let mut x = v
  for _ in 0..<4 {
    out = out + Bytes::from_array([(x % 256L).to_int().to_byte()])
    x = x / 256L
  }
  out
}

///|
/// 一条 Vorbis Comment：小端长度（按实际字节数算）+ KEY=value
fn fl_entry(entry : Bytes) -> Bytes {
  fl_le32(entry.length().to_int64()) + entry
}

///|
fn tags_to_pairs(tags : Array[Tag]) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for t in tags {
    out.push((t.key, t.value))
  }
  out
}

///|
/// 找第一个 = 的下标（与 flac_parse_entry 同样的循环），给对照用
fn flac_eq(entry : BytesView) -> Int32 {
  let mut eq = -1
  let mut i = 0
  while i < entry.length() {
    match entry.get(i) {
      Some(b'=') => {
        eq = i
        i = entry.length()
      }
      _ => i = i + 1
    }
  }
  eq
}

///|
test "flac_block_header：末块标记、7 位类型、24 位长度；头不足 4 字节是 None" {
  assert_eq(flac_block_header(b"\x00\x00\x00\x22"), Some((false, 0, 34L)))
  assert_eq(flac_block_header(b"\x84\x00\x00\x4C"), Some((true, 4, 76L)))
  assert_eq(
    flac_block_header(b"\x7F\xFF\xFF\xFF"),
    Some((false, 127, 16777215L)),
  )
  assert_eq(flac_block_header(b"\x80\x00\x00\x00"), Some((true, 0, 0L)))
  assert_eq(flac_block_header(b"\x00\x00\x00"), None)
}

///|
test "flac_parse_streaminfo：20 位采样率、3 位声道、5 位位深、36 位总采样数；不足 34 字节是 None" {
  // 48 kHz / 2 ch / 16 bit / 144000：位域 0B B8 02 F0 00 02 32 80（低 32 位 0x00023280）
  let si = flac_parse_streaminfo(
    b"\x10\x00\x10\x00" +
    b"\x00\x00\x00\x00\x00\x00" +
    b"\x0B\xB8\x02\xF0" +
    b"\x00\x02\x32\x80" +
    Bytes::make(16, b'\x00'),
  )
  assert_true(si is Some(_))
  let s = si.unwrap()
  assert_eq(s.sample_rate, 48000)
  assert_eq(s.channels, 2)
  assert_eq(s.bits, 16)
  assert_eq(s.total_samples, 144000L)
  // 最大值：采样率 20 位全 1、8 声道、32 位、总采样 36 位全 1
  let mx = flac_parse_streaminfo(
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" +
    b"\xFF\xFF\xFF" +
    b"\xFF\xFF\xFF\xFF\xFF" +
    Bytes::make(16, b'\x00'),
  )
  let m = mx.unwrap()
  assert_eq(m.sample_rate, 1048575)
  assert_eq(m.channels, 8)
  assert_eq(m.bits, 32)
  assert_eq(m.total_samples, 68719476735L)
  // 0：采样率未知、1 声道、1 位、总采样未知
  let zero = flac_parse_streaminfo(Bytes::make(34, b'\x00')).unwrap()
  assert_eq(zero.sample_rate, 0)
  assert_eq(zero.channels, 1)
  assert_eq(zero.bits, 1)
  assert_eq(zero.total_samples, 0L)
  assert_true(flac_parse_streaminfo(Bytes::make(33, b'\x00')) is None)
}

///|
test "flac_parse_comment：vendor 收成 vendor 键；条目按顺序、同键多值都留；NUL 截断、控制符换 ?" {
  let tags : Array[Tag] = []
  flac_parse_comment(
    fl_le32(13L) +
    b"libFLAC 1.4.3" +
    fl_le32(3L) +
    fl_entry(b"ARTIST=y") +
    fl_entry(b"ARTIST=z") +
    fl_entry(b"A\x1bB=c"),
    tags,
  )
  assert_eq(tags_to_pairs(tags), [
    ("vendor", "libFLAC 1.4.3"),
    ("ARTIST", "y"),
    ("ARTIST", "z"),
    ("A?B", "c"),
  ])
}

///|
test "flac_parse_comment：计数 0xFFFFFFFF 按体长有界；长度越界停；没有 = / 空值 / 图片键丢；vendor 截断按已读收" {
  let tags : Array[Tag] = []
  flac_parse_comment(
    fl_le32(5L) +
    b"vends" +
    fl_le32(0xFFFFFFFFL) +
    fl_entry(b"ARTIST=y") +
    fl_entry(b"novalue") +
    fl_entry(b"EMPTY=") +
    fl_entry(b"A\x1bB=c") +
    fl_entry(b"ok=zz") +
    fl_le32(1000000L) +
    b"HUGE=v",
    tags,
  )
  assert_eq(tags_to_pairs(tags), [
    ("vendor", "vends"),
    ("ARTIST", "y"),
    ("A?B", "c"),
    ("ok", "zz"),
  ])
  // vendor 长度超出体：按已读部分收 vendor，条目读不了
  let t2 : Array[Tag] = []
  flac_parse_comment(fl_le32(100L) + b"short", t2)
  assert_eq(tags_to_pairs(t2), [("vendor", "short")])
  // vendor 长度字段本身读不到：什么都不收
  let t3 : Array[Tag] = []
  flac_parse_comment(b"\x05\x00", t3)
  assert_eq(t3.length(), 0)
  // 图片键不分大小写都丢
  let t4 : Array[Tag] = []
  flac_parse_comment(
    fl_le32(0L) +
    fl_le32(2L) +
    fl_entry(b"Metadata_Block_Picture=AAAA") +
    fl_entry(b"TITLE=x"),
    t4,
  )
  assert_eq(tags_to_pairs(t4), [("TITLE", "x")])
}

///|
test "flac_parse_entry：有 = 的收，没有 = / 空值 / 图片键丢；长度字段少 1 会把值切掉（夹具曾写错，记录在此）" {
  let tags : Array[Tag] = []
  flac_parse_entry(b"ARTIST=y", tags)
  flac_parse_entry(b"novalue", tags)
  flac_parse_entry(b"EMPTY=", tags)
  flac_parse_entry(b"METADATA_BLOCK_PICTURE=AAAA", tags)
  assert_eq(tags_to_pairs(tags), [("ARTIST", "y")])
  // 从大 Bytes 切出的子视图同样能收：长度字段 8、数据 8 字节
  let body = fl_le32(8L) + b"ARTIST=y" + b"tail"
  let entry = body[4:12]
  assert_eq(entry.length(), 8)
  assert_eq(flac_eq(entry), 6)
  let t2 : Array[Tag] = []
  flac_parse_entry(entry, t2)
  assert_eq(tags_to_pairs(t2), [("ARTIST", "y")])
  // 长度字段写 7：切片只剩 ARTIST=，值空 → 丢（实现按长度字段切，不替文件猜）
  let short = body[4:11]
  assert_eq(short.length(), 7)
  let t3 : Array[Tag] = []
  flac_parse_entry(short, t3)
  assert_eq(t3.length(), 0)
}

///|
test "flac_feed：STREAMINFO 只认首块且长度恰 34；VORBIS_COMMENT 只认第一个" {
  let layout = flac_layout_default()
  let si = b"\x10\x00\x10\x00" +
    b"\x00\x00\x00\x00\x00\x00" +
    b"\x0B\xB8\x02\xF0" +
    b"\x00\x02\x32\x80" +
    Bytes::make(16, b'\x00')
  // 首块不是 STREAMINFO（blocks 已 1）：不认
  layout.blocks = 1
  flac_feed(layout, typ=0, len=34L, Some(si))
  assert_true(layout.streaminfo is None)
  layout.blocks = 0
  // 长度不是 34：不认
  flac_feed(layout, typ=0, len=33L, Some(si))
  assert_true(layout.streaminfo is None)
  // 首块、34 字节：认
  flac_feed(layout, typ=0, len=34L, Some(si))
  assert_eq(layout.streaminfo.unwrap().sample_rate, 48000)
  // 注释块两次：第二次不收
  let first = fl_le32(0L) + fl_le32(1L) + fl_entry(b"FIRST=x")
  let second = fl_le32(0L) + fl_le32(1L) + fl_entry(b"SECOND=y")
  flac_feed(layout, typ=4, len=first.length().to_int64(), Some(first))
  flac_feed(layout, typ=4, len=second.length().to_int64(), Some(second))
  assert_eq(tags_to_pairs(layout.tags), [("FIRST", "x")])
  // 其他类型不看体
  flac_feed(layout, typ=127, len=0L, None)
  assert_eq(tags_to_pairs(layout.tags), [("FIRST", "x")])
}

///|
/// 夹具：FLAC 文件 = fLaC + STREAMINFO 块（48 kHz / 2 ch / 16 bit / 48000 采样 = 1 s，末块标记由参数给）；音频帧字节由调用处拼。
fn flw_streaminfo(last~ : Bool) -> Bytes {
  let si = b"\x10\x00\x10\x00" +
    b"\x00\x00\x00\x00\x00\x00" +
    b"\x0B\xB8\x02\xF0" +
    b"\x00\x00\xBB\x80" +
    Bytes::make(16, b'\x00')
  // 块头：末块标记 | 类型 0 | 24 位长度 34
  let hdr = Bytes::from_array([if last { 0x80 } else { 0x00 }, 0x00, 0x00, 0x22])
  hdr + si
}

///|
async fn flw_probe(data : Bytes) -> Report {
  probe(memory_reader(data))
}

///|
async test "flac 音频帧区：末块之后的字节全是音频帧 → 轨码率 = 该区字节 × 8 ÷ 时长（语料样本口径 16970 B / 1 s → 135760）" {
  let audio = Bytes::makei(16970, fn(_) { 0xF8 })
  let data = b"fLaC" + flw_streaminfo(last=true) + audio
  let r = flw_probe(data)
  match r.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.duration, Duration::make(units=48000, timescale=48000))
      assert_eq(a.samples, Some(48000L))
      assert_eq(a.bitrate, Some(135760L))
    }
    _ => fail("应是音频轨")
  }
  // 末块之前有填充块（非末块）：填充也是元数据块，不计入音频帧区
  let pad = b"\x01\x00\x00\x10" + Bytes::makei(16, fn(_) { 0x00 })
  let data2 = b"fLaC" +
    flw_streaminfo(last=false) +
    pad +
    b"\x84\x00\x00\x04" +
    Bytes::makei(4, fn(_) { 0x00 }) +
    audio
  let r2 = flw_probe(data2)
  match r2.tracks[0] {
    Track::Audio(a) => assert_eq(a.bitrate, Some(135760L))
    _ => fail("应是音频轨")
  }
  // 末块声明长度越过文件尾（截断）：没有音频帧区 → 码率 None；时长 / 采样数照常
  let data3 = b"fLaC" + flw_streaminfo(last=false) + b"\x01\x00\x10\x00"
  let r3 = flw_probe(data3)
  match r3.tracks[0] {
    Track::Audio(a) => {
      assert_eq(a.bitrate, None)
      assert_eq(a.duration, Duration::make(units=48000, timescale=48000))
    }
    _ => fail("应是音频轨")
  }
  // 没有末块（块数到上限 / 文件在 STREAMINFO 后结束）：起点 -1 → None
  let data4 = b"fLaC" + flw_streaminfo(last=false)
  let r4 = flw_probe(data4)
  match r4.tracks[0] {
    Track::Audio(a) => assert_eq(a.bitrate, None)
    _ => fail("应是音频轨")
  }
}
