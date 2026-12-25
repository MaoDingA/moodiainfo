///|
// CLI 经 FileReader 按需读文件。保留原有的文件头读取长度边界回归。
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
/// 如果先窄化再取最小值，会让 ≥ 2 GiB 的文件读错长度。
test "Int64::to_int 在 ≥ 2 GiB 的文件长度上回绕" {
  assert_true(2147483648L.to_int() < 0)
  assert_eq(4294967296L.to_int(), 0)
  assert_eq(4294967297L.to_int(), 1)
}

///|
/// 记录实际请求长度，越过文件尾的请求直接让测试失败。
struct HeadReader {
  data : Bytes
  requests : Array[Int32]
}

///|
impl @moodiainfo.Reader for HeadReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for HeadReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.requests.push(len)
  @moodiainfo.memory_reader(self.data).read_exactly(at~, len~)
}

///|
async test "长 EBML 头：仅文本补读晚到或跨界的 WebM DocType，最多 64 KiB" {
  let magic = b"\x1a\x45\xdf\xa3"
  let doc = b"\x42\x82\x84webm"
  // EBML 头内先写 Void，再写 DocType。两份文件的 webm 分别从偏移 524、510 开始。
  let late = magic +
    b"\x42\x0a\xec\x42\x00" +
    Bytes::make(512, 0) +
    doc +
    Bytes::make(65536, 0)
  let across = magic + b"\x41\xfc\xec\x41\xf2" + Bytes::make(498, 0) + doc
  for (data, partial, limit) in [(late, "", 65536), (across, "we??", 514)] {
    let json = HeadReader::{ data, requests: [], }
    assert_eq(probe_report(json, json=true).container, Matroska(partial))
    assert_eq(json.requests, [16, 512])
    let text = HeadReader::{ data, requests: [], }
    assert_eq(probe_report(text, json=false).container, Matroska("webm"))
    assert_eq(text.requests, [16, 512, limit])
  }
}

///|
async test "短文件和已经识别的 WebM 不补读" {
  let header = b"\x1a\x45\xdf\xa3\x87\x42\x82\x84webm"
  let short = HeadReader::{ data: header[:8].to_owned(), requests: [], }
  assert_eq(probe_report(short, json=false).container, Matroska("????"))
  assert_eq(short.requests, [8, 8])
  let known = HeadReader::{ data: header + Bytes::make(1024, 0), requests: [], }
  assert_eq(probe_report(known, json=false).container, Matroska("webm"))
  assert_eq(known.requests, [16, 512])
}
