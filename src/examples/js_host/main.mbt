///|
// js 宿主示例：同一份内存字节走两条路——① `memory_reader` 直接 probe；② 用内存模拟的 `206` 分片服务端
// （实现 `@http.RangeTransport`）+ `@http.HttpRangeReader` 按 64 字节分块稀疏读取再 probe。
// 两份 JSON 必须逐字节相同，且 HTTP 路径只拉取远小于文件大小的字节。浏览器里的真实 `fetch` 只需把
// `head_length` / `fetch_range` 换成 `fetch(url, { headers: { Range: ... } })`。
//
//   moon run src/examples/js_host --target js

///|
/// 内存模拟的 `206` 分片服务端（与测试里的 MockTransport 同形）
struct MemoryRange {
  data : Bytes
  mut requests : Int64
}

///|
impl @http.RangeTransport for MemoryRange with fn head_length(
  self : MemoryRange,
) -> Int64? {
  Some(self.data.length().to_int64())
}

///|
impl @http.RangeTransport for MemoryRange with fn fetch_range(
  self : MemoryRange,
  start~ : Int64,
  end_inclusive~ : Int64,
) -> @http.HttpRangeResponse {
  self.requests = self.requests + 1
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
extend MemoryRange with @http.RangeTransport::{head_length, fetch_range}

///|
/// 最小 MP4：ftyp + mdat(64 KiB 零) + moov 在末尾（mvhd + 一条视频轨 1920×1080）
fn jh_box(typ : Bytes, body : Bytes) -> Bytes {
  let n = 8 + body.length()
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ]) +
  typ +
  body
}

///|
fn jh_be16(n : Int32) -> Bytes {
  Bytes::from_array([((n >> 8) & 0xFF).to_byte(), (n & 0xFF).to_byte()])
}

///|
fn jh_be32(n : Int32) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFF).to_byte(),
    ((n >> 16) & 0xFF).to_byte(),
    ((n >> 8) & 0xFF).to_byte(),
    (n & 0xFF).to_byte(),
  ])
}

///|
fn jh_zeros(n : Int32) -> Bytes {
  Bytes::make(n, b'\x00')
}

///|
fn jh_mp4() -> Bytes {
  let matrix = Bytes::from_array([
    b'\x00', b'\x01', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x01',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x40', b'\x00', b'\x00', b'\x00',
  ])
  let ftyp = jh_box(b"ftyp", b"isom" + jh_be32(0) + b"isomiso2avc1mp41")
  let mdat = jh_box(b"mdat", jh_zeros(65536))
  let mvhd = jh_box(
    b"mvhd",
    jh_zeros(12) +
    jh_be32(1000) +
    jh_be32(2000) +
    jh_be32(0x00010000) +
    jh_be16(0x0100) +
    jh_be16(0) +
    jh_zeros(8) +
    matrix +
    jh_zeros(24) +
    jh_be32(3),
  )
  let tkhd = jh_box(
    b"tkhd",
    jh_zeros(12) +
    jh_be32(1) +
    jh_zeros(16) +
    jh_zeros(8) +
    jh_zeros(8) +
    matrix +
    jh_be32(1920 << 16) +
    jh_be32(1080 << 16),
  )
  let mdhd = jh_box(
    b"mdhd",
    jh_zeros(12) +
    jh_be32(12800) +
    jh_be32(25600) +
    jh_be16(0x55C4) +
    jh_be16(0),
  )
  let hdlr = jh_box(b"hdlr", jh_zeros(8) + b"vide" + jh_zeros(12) + b"\x00")
  let avc1 = jh_box(
    b"avc1",
    jh_zeros(6) +
    jh_be16(1) +
    jh_zeros(16) +
    jh_be16(1920) +
    jh_be16(1080) +
    jh_be32(0x00480000) +
    jh_be32(0x00480000) +
    jh_zeros(4) +
    jh_be16(1) +
    jh_zeros(32) +
    jh_be16(24) +
    jh_be16(0xFFFF),
  )
  let stsd = jh_box(b"stsd", jh_zeros(4) + jh_be32(1) + avc1)
  let minf = jh_box(b"minf", jh_box(b"stbl", stsd))
  let mdia = jh_box(b"mdia", mdhd + hdlr + minf)
  let moov = jh_box(b"moov", mvhd + jh_box(b"trak", tkhd + mdia))
  ftyp + mdat + moov
}

///|
fn main {
  let data = jh_mp4()
  let direct = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  let transport = MemoryRange::{ data, requests: 0, }
  // 先直接调一次两个传输方法（真实宿主里这两处就是 fetch(url, { headers: { Range: ... } })）
  let head = transport.head_length()
  let first = transport.fetch_range(start=0L, end_inclusive=63L)
  println(
    "head_length: \{head.unwrap_or(-1L)}, first range status: \{first.status}, bytes: \{first.body.length()}",
  )
  let reader = @http.HttpRangeReader::new(
    transport~,
    length=None,
    chunk_size=64,
    max_chunks=8,
  )
  let via_http = @moodiainfo.probe(reader)
  println("file_size: \{data.length()}")
  println(
    "http requests: \{reader.requests_made()}, bytes fetched: \{reader.bytes_fetched()}",
  )
  println(
    "same report: \{direct.to_json_string() == via_http.to_json_string()}",
  )
  println(via_http.to_json_string())
}
