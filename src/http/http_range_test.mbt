///|
// http_range_test.mbt — HTTP Range 读取器测试。
// 同步纯函数（四目标含 wasm-gc 全跑）：`Range` 头、`Content-Range` 正反例、`206` 校验（含 `200` 整包拦截、`416`、越界、溢出、`*/0`）。
// 异步端到端（wasm / js / native 跑）：内存模拟 `206` 分片服务端，虚拟大文件（moov 在文件末尾、数 MiB mdat 全未传输）
// 直接喂 `@moodiainfo.probe`，结果与 `MemoryReader` 完全一致，且 `bytes_fetched` 远小于文件、没有请求落进 mdat 载荷中段。

// ---------- 字节助手 ----------

///|
fn hr_be16(n : Int32) -> Bytes {
  Bytes::from_array([((n >> 8) & 0xFF).to_byte(), (n & 0xFF).to_byte()])
}

///|
fn hr_be32(n : Int32) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn hr_box(typ : Bytes, body : Bytes) -> Bytes {
  hr_be32(8 + body.length()) + typ + body
}

///|
fn hr_zeros(n : Int32) -> Bytes {
  Bytes::make(n, b'\x00')
}

///|
fn hr_hex(s : String) -> Bytes raise {
  // 两两十六进制
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < s.length() {
    let hi = hr_hex_val(s[i])
    let lo = hr_hex_val(s[i + 1])
    out.push(((hi << 4) | lo).to_byte())
    i += 2
  }
  Bytes::from_array(out)
}

///|
fn hr_hex_val(c : UInt16) -> Int32 raise {
  let n = c.to_int()
  if n >= 48 && n <= 57 {
    n - 48
  } else if n >= 97 && n <= 102 {
    n - 87
  } else if n >= 65 && n <= 70 {
    n - 55
  } else {
    fail("非十六进制字符")
  }
}

///|
/// 最小 MP4：ftyp + mdat（N 字节零）+ moov（mvhd + 一条视频轨 1920×1080）。moov 在文件末尾
fn hr_mp4(mdat_size : Int32) -> Bytes raise {
  let ftyp = hr_box(b"ftyp", b"isom" + hr_be32(0) + b"isomiso2avc1mp41")
  let mdat = hr_box(b"mdat", hr_zeros(mdat_size))
  let mvhd = hr_box(
    b"mvhd",
    hr_zeros(12) +
    hr_be32(1000) +
    hr_be32(2000) +
    hr_be32(0x00010000) +
    hr_be16(0x0100) +
    hr_be16(0) +
    hr_zeros(8) +
    hr_hex("00010000000000000000000000000000000000000000000040000000") +
    hr_zeros(24) +
    hr_be32(3),
  )
  let tkhd = hr_box(
    b"tkhd",
    hr_zeros(12) +
    hr_be32(1) +
    hr_zeros(16) +
    hr_zeros(8) +
    hr_zeros(8) +
    hr_hex("00010000000000000000000000000000000000000000000040000000") +
    hr_be32(1920 << 16) +
    hr_be32(1080 << 16),
  )
  let mdhd = hr_box(
    b"mdhd",
    hr_zeros(12) +
    hr_be32(12800) +
    hr_be32(25600) +
    hr_be16(0x55C4) +
    hr_be16(0),
  )
  let hdlr = hr_box(b"hdlr", hr_zeros(8) + b"vide" + hr_zeros(12) + b"\x00")
  // avc1 视觉样本条目（78 字节体）：6 保留 + 2 data_ref + 2 + 2 + 12 + width + height + 分辨率 ×2 + 保留 + frame_count + 名字 32 + depth + pre_defined
  let avc1 = hr_box(
    b"avc1",
    hr_zeros(6) +
    hr_be16(1) +
    hr_zeros(16) +
    hr_be16(1920) +
    hr_be16(1080) +
    hr_be32(0x00480000) +
    hr_be32(0x00480000) +
    hr_zeros(4) +
    hr_be16(1) +
    hr_zeros(32) +
    hr_be16(24) +
    hr_be16(0xFFFF),
  )
  let stsd = hr_box(b"stsd", hr_zeros(4) + hr_be32(1) + avc1)
  let stbl = hr_box(b"stbl", stsd)
  let minf = hr_box(b"minf", stbl)
  let mdia = hr_box(b"mdia", mdhd + hdlr + minf)
  let trak = hr_box(b"trak", tkhd + mdia)
  let moov = hr_box(b"moov", mvhd + trak)
  ftyp + mdat + moov
}

///|
/// 最小 WAV（RIFF 全小端；chunk size = 体长：fmt 16、data 1600、RIFF 1636）= 1644 字节：
/// PCM 48 kHz 立体声 16 位，400 帧
fn hr_wav() -> Bytes {
  let fmt_body = hr_le16(1) +
    hr_le16(2) +
    hr_le32(48000) +
    hr_le32(192000) +
    hr_le16(4) +
    hr_le16(16)
  let fmt = b"fmt " + hr_le32(fmt_body.length()) + fmt_body
  let data_body = hr_zeros(1600)
  let data = b"data" + hr_le32(data_body.length()) + data_body
  let riff_body = b"WAVE" + fmt + data
  b"RIFF" + hr_le32(riff_body.length()) + riff_body
}

///|
fn hr_le16(n : Int32) -> Bytes {
  Bytes::from_array([(n & 0xFF).to_byte(), ((n >> 8) & 0xFF).to_byte()])
}

///|
fn hr_le32(n : Int32) -> Bytes {
  Bytes::from_array([
    (n & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 24) & 0xFF).to_byte(),
  ])
}

///|
/// 最小 FLAC：fLaC + STREAMINFO（48 kHz / 2 声道 / 16 位）
fn hr_flac() -> Bytes raise {
  // 块头：last-metadata-block=1、type 0、长度 34
  let header = b"\x80\x00\x00\x22"
  // 34 字节：min/max blocksize 4096、min/max framesize 0、采样率 / 声道 / 位深 / 总采样 0、MD5 0
  let body = hr_be16(4096) +
    hr_be16(4096) +
    b"\x00\x00\x00\x00\x00\x00" +
    hr_hex("BB8002F000000000") +
    hr_zeros(16)
  b"fLaC" + header + body
}

// ---------- 同步纯函数 ----------

///|
test "hr1）Range 请求头：bytes=start-end；负起点 / 终点小于起点 → Io" {
  assert_eq(@http.range_header(start=0L, end_inclusive=65535L), "bytes=0-65535")
  assert_eq(@http.range_header(start=10L, end_inclusive=10L), "bytes=10-10")
  let mut caught = ""
  try @http.range_header(start=-1L, end_inclusive=5L) catch {
    @moodiainfo.ReaderError::Io(source~) => caught = source
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  assert_true(caught.contains("非法区间"), msg=caught)
  try @http.range_header(start=5L, end_inclusive=4L) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("非法区间"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
}

///|
test "hr2）Content-Range 严格解析：正例、大总长、空白；反例一律 Io" {
  let cr = @http.parse_content_range("bytes 0-65535/31457280")
  assert_eq((cr.first, cr.last, cr.total), (0L, 65535L, 31457280L))
  let big = @http.parse_content_range(
    "bytes 9007199254740992-9007199254740993/9223372036854775807",
  )
  assert_eq(big.total, 9223372036854775807L)
  let padded = @http.parse_content_range("  Bytes 5-9/10  ")
  assert_eq((padded.first, padded.last, padded.total), (5L, 9L, 10L))
  let bad = [
    "bytes 0-10/*", "bytes */0", "bytes -1-10/20", "bytes 0-20/20", "bytes 11-10/20",
    "bytes 0-1/9223372036854775808", "items 0-1/2", "bytes 0-1", "bytes a-b/c", "",
  ]
  for h in bad {
    let mut msg = ""
    try @http.parse_content_range(h) catch {
      @moodiainfo.ReaderError::Io(source~) => msg = source
      _ => fail("应为 Io：\{h}")
    } noraise {
      _ => fail("应抛错：\{h}")
    }
    assert_true(msg.has_prefix("HTTP Range:"), msg="\{h} → \{msg}")
  }
  assert_eq(@http.parse_unsatisfied_total("bytes */0"), Some(0L))
  assert_eq(@http.parse_unsatisfied_total("bytes */123"), Some(123L))
  assert_eq(@http.parse_unsatisfied_total("bytes 0-1/3"), None)
}

///|
test "hr3）206 校验：200 整包拦截、416、其它状态码、起点不符、终点超请求、体过长 / 过短" {
  let ok = @http.check_range_response(
    resp={ status: 206, content_range: Some("bytes 0-3/10"), body: b"abcd", },
    requested_start=0L,
    requested_end=3L,
  )
  assert_eq((ok.first, ok.last, ok.total), (0L, 3L, 10L))
  // 服务端截终点（文件尾）
  let clamped = @http.check_range_response(
    resp={ status: 206, content_range: Some("bytes 8-9/10"), body: b"ij", },
    requested_start=8L,
    requested_end=999L,
  )
  assert_eq(clamped.last, 9L)
  let mut msg = ""
  try
    @http.check_range_response(
      resp={ status: 200, content_range: None, body: hr_zeros(100), },
      requested_start=0L,
      requested_end=99L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) => msg = source
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  assert_true(msg.contains("200"), msg~)
  try
    @http.check_range_response(
      resp={ status: 416, content_range: Some("bytes */0"), body: b"", },
      requested_start=0L,
      requested_end=5L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) => assert_true(source.contains("416"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  try
    @http.check_range_response(
      resp={ status: 404, content_range: None, body: b"", },
      requested_start=0L,
      requested_end=5L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) => assert_true(source.contains("404"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  try
    @http.check_range_response(
      resp={ status: 206, content_range: Some("bytes 1-3/10"), body: b"bcd", },
      requested_start=0L,
      requested_end=3L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("起点"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  try
    @http.check_range_response(
      resp={
        status: 206,
        content_range: Some("bytes 0-5/10"),
        body: b"abcdef",
      },
      requested_start=0L,
      requested_end=3L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("超过请求终点"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  try
    @http.check_range_response(
      resp={ status: 206, content_range: Some("bytes 0-3/10"), body: b"abcde", },
      requested_start=0L,
      requested_end=3L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("超过声明"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  try
    @http.check_range_response(
      resp={ status: 206, content_range: Some("bytes 0-3/10"), body: b"ab", },
      requested_start=0L,
      requested_end=3L,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("不符"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
}

///|
test "hr4）构造校验：chunk_size / max_chunks 须为正" {
  let t = MockTransport::{
    data: hr_wav(),
    head: Some(1684L),
    requests: [],
    serve_200: false,
  }
  try
    @http.HttpRangeReader::new(
      transport=t,
      length=None,
      chunk_size=0,
      max_chunks=4,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("chunk_size"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  try
    @http.HttpRangeReader::new(
      transport=t,
      length=None,
      chunk_size=16,
      max_chunks=0,
    )
  catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_true(source.contains("max_chunks"))
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
}

// ---------- 模拟服务端 ----------

///|
/// 内存模拟 `206` 分片服务端：记录每次请求区间；`serve_200` 时整包回 `200`（测拦截）
struct MockTransport {
  data : Bytes
  head : Int64?
  requests : Array[(Int64, Int64)]
  serve_200 : Bool
}

///|
impl @http.RangeTransport for MockTransport with fn head_length(
  self : MockTransport,
) -> Int64? {
  self.requests.push((-1L, -1L))
  self.head
}

///|
impl @http.RangeTransport for MockTransport with fn fetch_range(
  self : MockTransport,
  start~ : Int64,
  end_inclusive~ : Int64,
) -> @http.HttpRangeResponse raise @moodiainfo.ReaderError {
  self.requests.push((start, end_inclusive))
  if self.serve_200 {
    return { status: 200, content_range: None, body: self.data, }
  }
  let len = self.data.length().to_int64()
  if start >= len {
    return { status: 416, content_range: Some("bytes */\{len}"), body: b"", }
  }
  let last = if end_inclusive > len - 1 { len - 1 } else { end_inclusive }
  {
    status: 206,
    content_range: Some("bytes \{start}-\{last}/\{len}"),
    body: self.data[start.to_int():(last + 1L).to_int()].to_owned(),
  }
}

///|
pub extend MockTransport with @http.RangeTransport::{head_length, fetch_range}

///|
fn hr_mp4_width(r : @moodiainfo.Report) -> (Int32, Int32) {
  let mut wh = (0, 0)
  for t in r.tracks {
    if t is @moodiainfo.Video(v) {
      wh = (v.width, v.height)
    }
  }
  wh
}

// ---------- 异步端到端 ----------

///|
async test "hr5）虚拟 MP4（moov 在末尾，3 MiB mdat 不传输）：HTTP 读取器与内存读取器结果一致，请求稀疏" {
  let data = hr_mp4(3 * 1024 * 1024)
  let mem = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = MockTransport::{
    data,
    head: Some(data.length().to_int64()),
    requests: [],
    serve_200: false,
  }
  let reader = @http.HttpRangeReader::new(
    transport=t,
    length=None,
    chunk_size=4096,
    max_chunks=4,
  )
  let via_http = @moodiainfo.probe(reader)
  assert_eq(via_http.to_json_string(), mem.to_json_string())
  assert_eq(via_http.container is @moodiainfo.Isobmff(_), true)
  let (w, h) = hr_mp4_width(via_http)
  assert_eq((w, h), (1920, 1080))
  assert_eq(via_http.file_size, data.length().to_int64())
  // 请求稀疏：总拉取远小于文件；除首块外没有请求落进 mdat 载荷中段
  assert_true(
    reader.bytes_fetched() < 65536L,
    msg="拉取 \{reader.bytes_fetched()} 字节",
  )
  let mdat_start = 32L
  let mdat_end = 32L + 8L + 3L * 1024L * 1024L
  let mut idx = 0
  for (s, e) in t.requests {
    if s < 0L {
      continue
    }
    if idx > 0 {
      // 固定分块下，含 moov 起点的那一块必然连带 mdat 尾部的少量字节；这里只钉「没有一次请求整个落在 mdat 载荷里」
      let inside = s >= mdat_start && e < mdat_end
      assert_false(inside, msg="请求 \{s}-\{e} 整个落进 mdat 载荷")
    }
    idx += 1
  }
  // 块缓存：相邻小读命中同一块 → 请求数远小于读次数
  let r2 = @http.HttpRangeReader::new(
    transport=t,
    length=Some(data.length().to_int64()),
    chunk_size=65536,
    max_chunks=2,
  )
  let a = r2.read(at=0, len=16)
  let b = r2.read(at=16, len=16)
  let c = r2.read(at=32, len=64)
  assert_eq(a.length(), 16)
  assert_eq(b.length(), 16)
  assert_eq(c.length(), 64)
  assert_eq(r2.requests_made(), 1L)
  // 跨块读：第二块须另一次请求；总长仍由构造给定
  let d = r2.read(at=65530, len=16)
  assert_eq(d.length(), 16)
  assert_eq(r2.requests_made(), 2L)
  // FIFO 淘汰（max_chunks 2）：读第三块后第一块被淘汰，再读第一块要重新请求
  let _ = r2.read(at=131072L, len=16)
  assert_eq(r2.requests_made(), 3L)
  let _ = r2.read(at=0, len=16)
  assert_eq(r2.requests_made(), 4L)
}

///|
async test "hr6）HEAD 不知道总长：首块 206 同时拿总长；空文件（HEAD 0 / 首块 416 bytes */0）读回空；200 整包拦截" {
  let data = hr_wav()
  let mem = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let t = MockTransport::{ data, head: None, requests: [], serve_200: false, }
  let reader = @http.HttpRangeReader::new(
    transport=t,
    length=None,
    chunk_size=256,
    max_chunks=8,
  )
  let via_http = @moodiainfo.probe(reader)
  assert_eq(via_http.to_json_string(), mem.to_json_string())
  // 本夹具：RIFF(8) + WAVE(4) + fmt(24) + data(1608) = 1644 字节；总长由首块 206 的 Content-Range 揭示
  assert_eq(reader.length(), 1644L)
  assert_eq(data.length(), 1644)
  // 空文件：HEAD 报 0
  let t0 = MockTransport::{
    data: b"",
    head: Some(0L),
    requests: [],
    serve_200: false,
  }
  let r0 = @http.HttpRangeReader::new(
    transport=t0,
    length=None,
    chunk_size=256,
    max_chunks=8,
  )
  assert_eq(r0.length(), 0L)
  assert_eq(r0.read(at=0, len=16).length(), 0)
  // 空文件：HEAD 不知道、首块 416 bytes */0
  let t0b = MockTransport::{
    data: b"",
    head: None,
    requests: [],
    serve_200: false,
  }
  let r0b = @http.HttpRangeReader::new(
    transport=t0b,
    length=None,
    chunk_size=256,
    max_chunks=8,
  )
  assert_eq(r0b.length(), 0L)
  assert_eq(r0b.read(at=0, len=16).length(), 0)
  // 200 整包 → Io
  let t200 = MockTransport::{
    data: hr_flac(),
    head: Some(42L),
    requests: [],
    serve_200: true,
  }
  let r200 = @http.HttpRangeReader::new(
    transport=t200,
    length=Some(42L),
    chunk_size=256,
    max_chunks=8,
  )
  let mut msg = ""
  try r200.read(at=0, len=16) catch {
    @moodiainfo.ReaderError::Io(source~) => msg = source
    _ => fail("应为 Io")
  } noraise {
    _ => fail("应抛错")
  }
  assert_true(msg.contains("200"), msg~)
  // FLAC / WAV 内存对照
  let flac = hr_flac()
  let tf = MockTransport::{
    data: flac,
    head: Some(flac.length().to_int64()),
    requests: [],
    serve_200: false,
  }
  let rf = @http.HttpRangeReader::new(
    transport=tf,
    length=None,
    chunk_size=64,
    max_chunks=2,
  )
  assert_eq(
    @moodiainfo.probe(rf).to_json_string(),
    @moodiainfo.probe(@moodiainfo.memory_reader(flac)).to_json_string(),
  )
  assert_eq(rf.bytes_fetched() <= 64L, true)
}
