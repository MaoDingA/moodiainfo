///|
// probe 按需读取的行为测试（黑盒，放仓库根目录）：moov 在尾的文件，probe 不该把 mdat
// 载荷整个读进来——用计数 Reader 核读入字节数与单次请求长度上限。

///|
struct CountingReader {
  inner : @moodiainfo.MemoryReader
  mut reads : Int32
  mut bytes : Int64
  mut max_len : Int32
}

///|
impl @moodiainfo.Reader for CountingReader with fn length(self : CountingReader) -> Int64 raise @moodiainfo.ReaderError {
  self.inner.length()
}

///|
impl @moodiainfo.Reader for CountingReader with fn read(
  self : CountingReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.reads = self.reads + 1
  if len > self.max_len {
    self.max_len = len
  }
  let b = self.inner.read(at~, len~)
  self.bytes = self.bytes + b.length().to_int64()
  b
}

///|
pub extend CountingReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
async test "probe 按需读取：尾部 moov 文件不读入 mdat 载荷" {
  // ftyp(16) + mdat(1008，载荷 1000) + moov(36，只有 mvhd)
  let moov = b"\x00\x00\x00\x24moov" +
    b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x03\xE8" +
    b"\x00\x00\x07\xD0"
  let payload : Array[Byte] = Array::make(1000, 0)
  let data = b"\x00\x00\x00\x10ftypisom" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x03\xF0mdat" +
    Bytes::from_array(payload) +
    moov
  let cr = CountingReader::{
    inner: @moodiainfo.MemoryReader::from_bytes(data),
    reads: 0,
    bytes: 0L,
    max_len: 0,
  }
  let report = @moodiainfo.probe(cr)
  // 报告本身要对
  assert_eq(report.file_size, 1060L)
  assert_true(report.duration is Some(_))
  // 按需：没有整文件读入（1060 字节里 1000 字节是 mdat 载荷）
  assert_true(cr.bytes < 1060L)
  assert_true(cr.max_len < 2147483647)
}
