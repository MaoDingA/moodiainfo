# http：HTTP Range 读取器（RFC 9110 §14）

让 `probe` 通过 HTTP 按需读远端媒体文件的元数据区，而不是下载整部文件。纯 MoonBit、零 FFI：宿主只实现一个传输接口
`RangeTransport`（native HTTP 客户端、`js` 的 `fetch`、wasm 宿主各自注入），库本身不碰网络。

```moonbit
try {
  let reader = @http.HttpRangeReader::new(transport~)   // 长度未知时先问一次 HEAD；失败抛 ReaderError
  let report = @moodiainfo.probe(reader)                 // 实现 @moodiainfo.Reader
  println("requests=\{reader.requests_made()} bytes=\{reader.bytes_fetched()}")
} catch {
  _ => ()   // 处理读取错误（网络 / 状态码 / Content-Range 不合法都归一为 ReaderError::Io）
}

## 公开 API（`pkg.generated.mbti`）

| API | 说明 |
|---|---|
| `trait RangeTransport { head_length() -> Int64?; fetch_range(start~, end_inclusive~) -> HttpRangeResponse }`（`pub(open)`） | 宿主实现并注入；两方法都 `async` 且可抛 `ReaderError`。`head_length` 返回 `None` 表示 HEAD 不知道总长 |
| `struct HttpRangeResponse { status : Int32; content_range : String?; body : Bytes }` | 一次 `Range` 请求的响应 |
| `HttpRangeReader::new(transport~, length? : Int64?, chunk_size? : Int32 = 65536, max_chunks? : Int32 = 16) -> Self raise ReaderError` | 同步构造；`chunk_size` / `max_chunks` 须为正；`length` 已知直接用，未知时先问 `HEAD`，还不知道就等首块 `206` 的 `Content-Range` 拿总长 |
| `HttpRangeReader::length() -> Int64`（async）/ `read(at~, len~) -> Bytes`（async） | 实现 `@moodiainfo.Reader` |
| `HttpRangeReader::requests_made() -> Int64` / `bytes_fetched() -> Int64` | 实际发出的请求数与取回的字节数（事实统计） |
| `range_header(start~, end_inclusive~) -> String raise ReaderError` | `bytes=start-end`；负起点或终点小于起点抛错 |
| `parse_content_range(String) -> ContentRange raise ReaderError` | 严格解析 `bytes <first>-<last>/<total>`；`*` 总长 / 负数 / 溢出 / 越界一律抛错 |
| `check_range_response(resp~, requested_start~, requested_end~) -> ContentRange` | `206` 校验：拒绝 `*` 总长、负数、溢出、越界、起点不符、体过长 / 过短、`416`、其它 `4xx` / `5xx`，以及大文件误回 `200 OK` 整包 |
| `parse_unsatisfied_total(String) -> Int64?` | `416` 的 `Content-Range: bytes */<total>` 里取总长 |
| `struct ContentRange { first; last; total }`（`pub(all)`） | 解析结果 |

## 读取策略

固定分块缓存（默认 64 KiB × 16 块，FIFO 淘汰）：相邻的小读命中同一块不重复发请求；`probe` 只读头尾元数据区时请求稀疏
（虚拟 MP4：moov 在末尾、3 MiB mdat 不传输的用例见测试）。空文件（HEAD 报 0 或首块 `416 bytes */0`）能正确处理。

## 边界（如实）

不做重试、不做并发预取、不缓存到磁盘；传输层的 TLS / 代理 / 超时全部由宿主实现。服务器不支持 `Range`（回 `200` 整包）时直接拒绝，
不退化成整包下载。

## 依赖与测试

只依赖根包；测试态引入 `core/async`。`http_range_test.mbt` 6 条（4 同步：请求头、`Content-Range` 解析正反例、`206` 校验、构造校验；
2 async：虚拟 MP4 与内存读取器结果一致且请求稀疏、HEAD 未知总长与空文件）。
