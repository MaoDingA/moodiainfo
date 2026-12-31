///|
// http_range.mbt — HTTP Range 读取器（RFC 9110 §14）：纯 MoonBit，零 FFI。
//
// 三层：①宿主传输抽象 `RangeTransport`（native HTTP 客户端、js fetch、wasm 宿主各自注入）；
// ②同步纯函数：`Range` 请求头生成、`Content-Range` 严格解析、`206` 响应校验（拒绝 `*` 总长 / 负数 / 溢出 / 越界 /
//  起点不符 / 体过长 / `416` / `4xx` / `5xx` / 大文件误回 `200 OK` 整包）；
// ③`HttpRangeReader`：实现 `@moodiainfo.Reader`，固定分块缓存（默认 64 KiB × 16 块，FIFO 淘汰），
//  相邻小读命中同一块不重复发请求；HEAD 不知道总长时用首块 `206` 的 `Content-Range` 同时拿总长；
//  空文件（HEAD 报 0 或首块 `416 Content-Range: bytes */0`）也能正确处理。

///|
/// 一次 `Range` 请求的响应：HTTP 状态码、`Content-Range` 头原文（没有就 None）、响应体
pub(all) struct HttpRangeResponse {
  status : Int32
  content_range : String?
  body : Bytes
}

///|
/// 宿主传输抽象：native HTTP 客户端、`js` 的 `fetch`、`wasm` 宿主各自实现并注入；库本身不碰网络与 FFI
pub(open) trait RangeTransport {
  /// `HEAD` 报的总长；服务端没给（无 `Content-Length`）就 `None`
  async fn head_length(Self) -> Int64? raise @moodiainfo.ReaderError

  /// 请求 `[start, end_inclusive]`（两端都含）；状态码与头原样返回，由库校验
  async fn fetch_range(Self, start~ : Int64, end_inclusive~ : Int64) -> HttpRangeResponse raise @moodiainfo.ReaderError
}

///|
/// `Content-Range: bytes <first>-<last>/<total>` 解析结果
pub(all) struct ContentRange {
  first : Int64
  last : Int64
  total : Int64
}

///|
fn range_io(message : String) -> @moodiainfo.ReaderError {
  @moodiainfo.ReaderError::Io(source="HTTP Range: \{message}")
}

///|
/// 请求头值 `bytes=<start>-<end>`；起点为负或 `end < start` → `Io`
pub fn range_header(
  start~ : Int64,
  end_inclusive~ : Int64,
) -> String raise @moodiainfo.ReaderError {
  if start < 0 || end_inclusive < start {
    raise range_io("非法区间 \{start}-\{end_inclusive}")
  }
  "bytes=\{start}-\{end_inclusive}"
}

///|
/// 十进制非负整数（逐位手算，`Int64` 溢出 → None）；空串 → None
fn parse_uint64(s : String) -> Int64? {
  if s.length() == 0 || s.length() > 19 {
    return None
  }
  let mut v = 0L
  for ch in s {
    if ch < '0' || ch > '9' {
      return None
    }
    let digit = (ch.to_int() - 48).to_int64()
    if v > (9223372036854775807L - digit) / 10L {
      return None
    }
    v = v * 10L + digit
  }
  Some(v)
}

///|
/// 去掉首尾空白（头值两端允许空白）
fn trim_spaces(s : String) -> String {
  s.trim().to_owned()
}

///|
/// 严格解析 `bytes <first>-<last>/<total>`（大小写不敏感的单位、允许两端空白）。
/// 拒绝：格式不对、总长 `*`（未知）、负数 / 非数字、`Int64` 溢出、`first > last`、`last >= total`。
pub fn parse_content_range(
  header : String,
) -> ContentRange raise @moodiainfo.ReaderError {
  let text = trim_spaces(header)
  let lower = text.to_lower()
  if !lower.has_prefix("bytes") {
    raise range_io("Content-Range 单位不是 bytes：\{text}")
  }
  let after_unit = trim_spaces(text[5:].to_owned())
  let halves = after_unit.split("/").collect()
  if halves.length() != 2 {
    raise range_io("Content-Range 缺总长或多余斜杠：\{text}")
  }
  let range_part = halves[0].to_owned()
  let total_part = halves[1].to_owned()
  if total_part == "*" {
    raise range_io("Content-Range 总长未知（*）：\{text}")
  }
  let total = match parse_uint64(total_part) {
    Some(t) => t
    None => raise range_io("Content-Range 总长非法：\{text}")
  }
  let bounds = range_part.split("-").collect()
  if bounds.length() != 2 {
    raise range_io("Content-Range 缺区间：\{text}")
  }
  let first = match parse_uint64(bounds[0].to_owned()) {
    Some(t) => t
    None => raise range_io("Content-Range 起点非法：\{text}")
  }
  let last = match parse_uint64(bounds[1].to_owned()) {
    Some(t) => t
    None => raise range_io("Content-Range 终点非法：\{text}")
  }
  if first > last {
    raise range_io("Content-Range 起点大于终点：\{text}")
  }
  if last >= total {
    raise range_io("Content-Range 终点不小于总长：\{text}")
  }
  { first, last, total, }
}

///|
/// `416` 的 `Content-Range: bytes */<total>`：只取总长（空文件时为 0）；格式不对 → None
pub fn parse_unsatisfied_total(header : String) -> Int64? {
  let text = trim_spaces(header)
  let lower = text.to_lower()
  if !lower.has_prefix("bytes") {
    return None
  }
  let after_unit = trim_spaces(text[5:].to_owned())
  if !after_unit.has_prefix("*/") {
    return None
  }
  parse_uint64(after_unit[2:].to_owned())
}

///|
/// 校验一次 `206`：状态码必须是 206（`200` 是整包响应、`416` / 其它 `4xx` / `5xx` 一律拒绝），`Content-Range` 必须可解析、
/// 起点等于请求起点、终点不超过请求终点、体长恰等于声明区间长（服务端把终点截到文件尾时按它的声明算）
pub fn check_range_response(
  resp~ : HttpRangeResponse,
  requested_start~ : Int64,
  requested_end~ : Int64,
) -> ContentRange raise @moodiainfo.ReaderError {
  if resp.status == 200 {
    raise range_io(
      "服务端回 200 OK 整包（不支持 Range），拒绝整包下载：体长 \{resp.body.length()}",
    )
  }
  if resp.status == 416 {
    let header = resp.content_range.unwrap_or("")
    raise range_io("416 Range Not Satisfiable：\{header}")
  }
  if resp.status != 206 {
    raise range_io("状态码 \{resp.status}，不是 206 Partial Content")
  }
  guard resp.content_range is Some(header) else {
    raise range_io("206 没有 Content-Range")
  }
  let cr = parse_content_range(header)
  if cr.first != requested_start {
    raise range_io(
      "Content-Range 起点 \{cr.first} 与请求起点 \{requested_start} 不符",
    )
  }
  if cr.last > requested_end {
    raise range_io(
      "Content-Range 终点 \{cr.last} 超过请求终点 \{requested_end}",
    )
  }
  let declared = cr.last - cr.first + 1
  if resp.body.length().to_int64() > declared {
    raise range_io(
      "体长 \{resp.body.length()} 超过声明区间长 \{declared}",
    )
  }
  if resp.body.length().to_int64() != declared {
    raise range_io(
      "体长 \{resp.body.length()} 与声明区间长 \{declared} 不符",
    )
  }
  cr
}

///|
/// HTTP Range 读取器：固定分块缓存 + FIFO 淘汰；实现 `@moodiainfo.Reader`
pub struct HttpRangeReader {
  transport : &RangeTransport
  /// 总长：构造时给定 / `HEAD` 得到 / 首块 `206` 的 `Content-Range` 得到
  mut length : Int64?
  chunk_size : Int64
  max_chunks : Int32
  /// 块序号 → 块字节
  cache : Map[Int64, Bytes]
  /// 入块顺序（FIFO 淘汰）
  order : Array[Int64]
  mut requests_made : Int64
  mut bytes_fetched : Int64
}

///|
/// 构造：`chunk_size` / `max_chunks` 须为正；`length` 已知就直接用，未知时先问一次 `HEAD`，还不知道就等首块 `206`
pub fn HttpRangeReader::new(
  transport~ : &RangeTransport,
  length~ : Int64? = None,
  chunk_size~ : Int32 = 65536,
  max_chunks~ : Int32 = 16,
) -> HttpRangeReader raise @moodiainfo.ReaderError {
  if chunk_size <= 0 {
    raise range_io("chunk_size 须为正：\{chunk_size}")
  }
  if max_chunks <= 0 {
    raise range_io("max_chunks 须为正：\{max_chunks}")
  }
  {
    transport,
    length,
    chunk_size: chunk_size.to_int64(),
    max_chunks,
    cache: Map([]),
    order: [],
    requests_made: 0L,
    bytes_fetched: 0L,
  }
}

///|
/// 发出去的请求数（含 `HEAD` 与每次 `Range`）
pub fn HttpRangeReader::requests_made(self : HttpRangeReader) -> Int64 {
  self.requests_made
}

///|
/// 收到的响应体字节总数
pub fn HttpRangeReader::bytes_fetched(self : HttpRangeReader) -> Int64 {
  self.bytes_fetched
}

///|
/// 总长：已知直接用；未知先 `HEAD`；仍未知由首块 `206` 的 `Content-Range` 给出
async fn range_resolve_length(
  self : HttpRangeReader,
) -> Int64 raise @moodiainfo.ReaderError {
  if self.length is Some(n) {
    return n
  }
  self.requests_made = self.requests_made + 1
  match self.transport.head_length() {
    Some(n) => {
      self.length = Some(n)
      n
    }
    None =>
      // 首块请求同时拿总长
      match range_fetch_chunk(self, 0L) {
        _ =>
          match self.length {
            Some(n) => n
            None => raise range_io("首块 206 没给出总长")
          }
      }
  }
}

///|
/// 取第 `idx` 块（缓存命中不发请求）。总长未知时只允许请求第 0 块（由它揭示总长）
async fn range_fetch_chunk(
  self : HttpRangeReader,
  idx : Int64,
) -> Bytes raise @moodiainfo.ReaderError {
  match self.cache.get(idx) {
    Some(b) => return b
    None => ()
  }
  let start = idx * self.chunk_size
  let known = self.length
  let end = match known {
    Some(n) => {
      let last = start + self.chunk_size - 1
      if last > n - 1 {
        n - 1
      } else {
        last
      }
    }
    None => start + self.chunk_size - 1
  }
  if known is Some(n) && start >= n {
    return b""
  }
  self.requests_made = self.requests_made + 1
  let resp = self.transport.fetch_range(start~, end_inclusive=end)
  self.bytes_fetched = self.bytes_fetched + resp.body.length().to_int64()
  if resp.status == 416 {
    // 空文件：Content-Range: bytes */0
    match resp.content_range {
      Some(header) =>
        match parse_unsatisfied_total(header) {
          Some(total) => {
            self.length = Some(total)
            return b""
          }
          None =>
            raise range_io("416 的 Content-Range 不可解析：\{header}")
        }
      None => raise range_io("416 没有 Content-Range")
    }
  }
  let cr = check_range_response(resp~, requested_start=start, requested_end=end)
  if self.length is None {
    self.length = Some(cr.total)
  }
  if self.order.length() >= self.max_chunks {
    let victim = self.order[0]
    let _ = self.order.remove(0)
    self.cache.remove(victim)
  }
  self.cache[idx] = resp.body
  self.order.push(idx)
  resp.body
}

///|
pub impl @moodiainfo.Reader for HttpRangeReader with fn length(
  self : HttpRangeReader,
) -> Int64 raise @moodiainfo.ReaderError {
  range_resolve_length(self)
}

///|
pub impl @moodiainfo.Reader for HttpRangeReader with fn read(
  self : HttpRangeReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let total = range_resolve_length(self)
  let n = @moodiainfo.readable_count(length=total, at~, len~)
  if n == 0 {
    return b""
  }
  let out : Array[Byte] = []
  let mut pos = at
  let end_at = at + n.to_int64()
  while pos < end_at {
    let idx = pos / self.chunk_size
    let offset = (pos - idx * self.chunk_size).to_int()
    let chunk = range_fetch_chunk(self, idx)
    if chunk.length() == 0 {
      break
    }
    let want = (end_at - pos).to_int()
    let avail = chunk.length() - offset
    let take = if avail < want { avail } else { want }
    if take <= 0 {
      break
    }
    let mut k = offset
    while k < offset + take {
      out.push(chunk[k])
      k += 1
    }
    pos = pos + take.to_int64()
  }
  Bytes::from_array(out)
}

///|
pub extend HttpRangeReader with @moodiainfo.Reader::{length, read}
