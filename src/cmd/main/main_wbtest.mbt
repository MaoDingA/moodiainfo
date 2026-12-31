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
/// 替身读取器：记录每次请求的 (起点, 长度)，按 Reader 约定办事——起点越界（at > length）
/// 抛 OutOfRange、len 为负抛 NegativeLength、文件尾短读——底层就是 memory_reader 的 read。
/// probe 自己的元数据读取和命令行文本的额外补读都经过这里，用 requests 区分。
struct HeadReader {
  data : Bytes
  requests : Array[(Int64, Int32)]
}

///|
impl @moodiainfo.Reader for HeadReader with fn length(self : HeadReader) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for HeadReader with fn read(
  self : HeadReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.requests.push((at, len))
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
pub extend HeadReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
/// MKV 解析器的最大单次窗口（Tracks），用来核「原始头读之后的全部读取都有界」
let mkt_window_cap : Int32 = 4194304

///|
/// 核一组读取（非空文件）：前两次是头部嗅探（16、512，短文件按文件长截）；之后每次都是解析器或
/// 命令行补读的请求，每条区间 [at, at+len) 必须整个落在文件内（0 ≤ at < size、0 < len ≤ size − at），
/// 长度不超过解析器最大窗口，总请求量不超过 probe 总预算。
fn mkt_reads_bounded(
  reads : Array[(Int64, Int32)],
  size~ : Int64,
) -> Unit raise {
  assert_true(size > 0L)
  assert_true(reads.length() >= 2)
  let head16 = if size < 16L { size } else { 16L }
  let head512 = if size < 512L { size } else { 512L }
  assert_eq(reads[0], (0L, head16.to_int()))
  assert_eq(reads[1], (0L, head512.to_int()))
  let mut total = 0L
  for (at, len) in reads {
    assert_true(at >= 0L)
    assert_true(at < size)
    assert_true(len > 0)
    assert_true(len.to_int64() <= size - at)
    assert_true(len <= mkt_window_cap)
    total = total + len.to_int64()
  }
  assert_true(total <= 67108864L)
}

///|
/// 同一份数据直接走底层 probe，拿到 probe 自己的读取清单（不含命令行的补读）
async fn mkt_probe_reads(data : Bytes) -> Array[(Int64, Int32)] {
  let r = HeadReader::{ data, requests: [], }
  let report = @moodiainfo.probe(r)
  let _ : @moodiainfo.Report = report
  r.requests
}

///|
/// 解析器（文件头两次之后）请求的总字节数：不锁具体拆几次（元素头按 ID / 尺寸分段读、段数随解析器版本变），
/// 只核总读量有上限——多读了会被这里抓住。
fn mkt_parser_bytes(reads : Array[(Int64, Int32)]) -> Int64 {
  let mut total = 0L
  for i, (_, len) in reads {
    if i >= 2 {
      total = total + len.to_int64()
    }
  }
  total
}

///|
/// 核解析器总读量不超过 `cap`
fn mkt_parser_reads_small(
  reads : Array[(Int64, Int32)],
  cap~ : Int64,
) -> Unit raise {
  assert_true(mkt_parser_bytes(reads) <= cap)
}

///|
/// 核载荷 [payload_start, payload_end) 恰被整段读一次（Cluster 体：有界一次读完），此外没有读取与它相交
fn mkt_payload_once(
  reads : Array[(Int64, Int32)],
  payload_start~ : Int64,
  payload_end~ : Int64,
) -> Unit raise {
  let mut whole = 0
  for (at, len) in reads {
    if at == payload_start && at + len.to_int64() == payload_end {
      whole = whole + 1
    } else {
      assert_false(at < payload_end && at + len.to_int64() > payload_start)
    }
  }
  assert_eq(whole, 1)
}

///|
/// 带总读量上限的替身：累计请求字节数超过 `cap` 就抛 I/O 错误——命令行若多读，测试立刻失败。
struct BudgetReader {
  inner : HeadReader
  cap : Int64
  mut used : Int64
}

///|
impl @moodiainfo.Reader for BudgetReader with fn length(self : BudgetReader) -> Int64 {
  self.inner.length()
}

///|
impl @moodiainfo.Reader for BudgetReader with fn read(
  self : BudgetReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.used = self.used + len.to_int64()
  if self.used > self.cap {
    raise @moodiainfo.ReaderError::Io(source="over-read budget")
  }
  self.inner.read(at~, len~)
}

///|
pub extend BudgetReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
/// 命令行文本补读的上限：min(文件长, 64 KiB)
fn mkt_text_reread(
  size : Int64,
) -> (Int64, Int32) raise @moodiainfo.ReaderError {
  let n = @moodiainfo.readable_count(length=size, at=0, len=65536)
  (0L, n)
}

///|
async test "长 EBML 头：仅文本补读晚到或跨界的 WebM DocType，最多 64 KiB；probe 自己的读取有界且 JSON 不加补读" {
  let magic = b"\x1a\x45\xdf\xa3"
  let doc = b"\x42\x82\x84webm"
  // EBML 头内先写 Void，再写 DocType。两份文件的 webm 分别从偏移 524、510 开始。
  let late = magic +
    b"\x42\x0a\xec\x42\x00" +
    Bytes::make(512, 0) +
    doc +
    Bytes::make(65536, 0)
  let across = magic + b"\x41\xfc\xec\x41\xf2" + Bytes::make(498, 0) + doc
  // 解析器的读取顺序（ID 几字节、尺寸几字节、何时停）交 MKV 专测；命令行这里只核：
  // 文件头两次在前、解析器总读量有上限（这两例只有 EBML 头 + 一个元素头，≤ 1 KiB）
  mkt_reads_bounded(mkt_probe_reads(late), size=late.length().to_int64())
  mkt_parser_reads_small(mkt_probe_reads(late), cap=1024L)
  mkt_reads_bounded(mkt_probe_reads(across), size=across.length().to_int64())
  mkt_parser_reads_small(mkt_probe_reads(across), cap=1024L)
  for (data, partial) in [(late, ""), (across, "we??")] {
    let size = data.length().to_int64()
    // 底层 probe：文件头 + MKV 解析器按计划读的元素头，全部有界
    let probe_reads = mkt_probe_reads(data)
    mkt_reads_bounded(probe_reads, size~)
    // JSON：和底层 probe 逐项相同，不加补读；容器仍是只凭 512 字节头识别的
    let json = HeadReader::{ data, requests: [], }
    assert_eq(probe_report(json, json=true).container, Matroska(partial))
    assert_eq(json.requests, probe_reads)
    // 文本：只多一次 (0, min(size, 64 KiB))，补读后 DocType 识别为 webm
    let text = HeadReader::{ data, requests: [], }
    let report = probe_report(text, json=false)
    assert_eq(report.container, Matroska("webm"))
    assert_eq(text.requests, probe_reads + [mkt_text_reread(size)])
  }
}

///|
async test "短文件和已经识别的 WebM 不补读" {
  let header = b"\x1a\x45\xdf\xa3\x87\x42\x82\x84webm"
  let short_data = header[:8].to_owned()
  let size = short_data.length().to_int64()
  // 8 字节文件：文件头两次都只有 8 字节；解析器读元素头短读后停下
  let probe_reads = mkt_probe_reads(short_data)
  mkt_reads_bounded(probe_reads, size~)
  let short = HeadReader::{ data: short_data, requests: [], }
  assert_eq(probe_report(short, json=false).container, Matroska("????"))
  assert_eq(short.requests, probe_reads)
  let short_json = HeadReader::{ data: short_data, requests: [], }
  assert_eq(probe_report(short_json, json=true).container, Matroska("????"))
  assert_eq(short_json.requests, probe_reads)
  // DocType 已在 512 字节头里：文本也不补读
  let known_data = header + Bytes::make(1024, 0)
  // 解析器总读量上限：短文件只读一个 EBML 头（≤ 64 字节），已识别文件读 EBML 头 + Segment 头（≤ 1 KiB）；
  // 具体拆成几次读交 MKV 专测
  mkt_parser_reads_small(mkt_probe_reads(short_data), cap=64L)
  mkt_parser_reads_small(mkt_probe_reads(known_data), cap=1024L)
  let probe_reads = mkt_probe_reads(known_data)
  mkt_reads_bounded(probe_reads, size=known_data.length().to_int64())
  let known = HeadReader::{ data: known_data, requests: [], }
  assert_eq(probe_report(known, json=false).container, Matroska("webm"))
  assert_eq(known.requests, probe_reads)
  let known_json = HeadReader::{ data: known_data, requests: [], }
  assert_eq(probe_report(known_json, json=true).container, Matroska("webm"))
  assert_eq(known_json.requests, probe_reads)
  // 可抓多读的负例：带总读量上限的替身——命令行在已识别文件上的总读量 = 文件头 528 + 解析器 ≤ 1 KiB，
  // 超了就抛 I/O 错误；先证替身自己会抛（上限只给 528 时解析器第一次读就越界）
  let budgeted = BudgetReader::{
    inner: HeadReader::{ data: known_data, requests: [], },
    cap: 528L + 1024L,
    used: 0L,
  }
  assert_eq(probe_report(budgeted, json=false).container, Matroska("webm"))
  let strict = BudgetReader::{
    inner: HeadReader::{ data: known_data, requests: [], },
    cap: 528L,
    used: 0L,
  }
  try probe_report(strict, json=false) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="over-read budget")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("超预算应抛 ReaderError")
  }
}

// ---------- 最小 EBML 编码器（独立于 mkv.mbt，尺寸由编码器算） ----------

///|
fn mkt_size(n : Int64) -> Bytes {
  if n < 0x40L {
    Bytes::makei(1, fn(_) { (0x80 + n.to_int()).to_byte() })
  } else if n < 0x4000L {
    Bytes::makei(2, fn(i) {
      if i == 0 {
        (0x40 + (n >> 8).to_int()).to_byte()
      } else {
        (n & 0xFFL).to_int().to_byte()
      }
    })
  } else {
    Bytes::makei(3, fn(i) {
      if i == 0 {
        (0x20 + (n >> 16).to_int()).to_byte()
      } else if i == 1 {
        ((n >> 8) & 0xFFL).to_int().to_byte()
      } else {
        (n & 0xFFL).to_int().to_byte()
      }
    })
  }
}

///|
fn mkt_el(id : Bytes, body : Bytes) -> Bytes {
  id + mkt_size(body.length().to_int64()) + body
}

///|
fn mkt_uint(n : Int64) -> Bytes {
  let mut w = 1
  let mut limit = 256L
  while n >= limit && w < 8 {
    w = w + 1
    limit = limit * 256L
  }
  Bytes::makei(w, fn(i) {
    ((n >> (8 * (w - 1 - i))) & 0xFFL).to_int().to_byte()
  })
}

///|
fn mkt_f64(x : Double) -> Bytes {
  let bits = x.reinterpret_as_int64()
  Bytes::makei(8, fn(i) { ((bits >> (8 * (7 - i))) & 0xFFL).to_int().to_byte() })
}

///|
/// EBML 头：Void（`pad` 字节）排在 DocType 前面，让 DocType 晚于 512 字节的文件头窗口
fn mkt_ebml_late(doc : Bytes, pad~ : Int32) -> Bytes {
  mkt_el(
    b"\x1A\x45\xDF\xA3",
    mkt_el(b"\x42\x86", mkt_uint(1L)) +
    mkt_el(b"\x42\xF7", mkt_uint(1L)) +
    mkt_el(b"\xEC", Bytes::make(pad, 0)) +
    mkt_el(b"\x42\x82", doc) +
    mkt_el(b"\x42\x87", mkt_uint(2L)) +
    mkt_el(b"\x42\x85", mkt_uint(2L)),
  )
}

///|
async test "有轨道的 WebM（DocType 晚到，短样本）：文本补读后轨不丢、JSON 不补读；probe 自身对 Cluster 体只整段读一次（文本补读 (0,size) 覆盖整文件，含载荷——这是既有行为，下一例把载荷放到 64 KiB 外）" {
  let info = mkt_el(
    b"\x15\x49\xA9\x66",
    mkt_el(b"\x2A\xD7\xB1", mkt_uint(1000000L)) +
    mkt_el(b"\x44\x89", mkt_f64(4000.0)),
  )
  let tracks = mkt_el(
    b"\x16\x54\xAE\x6B",
    mkt_el(
      b"\xAE",
      mkt_el(b"\xD7", mkt_uint(1L)) +
      mkt_el(b"\x83", mkt_uint(1L)) +
      mkt_el(b"\x86", b"V_MPEG4/ISO/AVC") +
      mkt_el(
        b"\xE0",
        mkt_el(b"\xB0", mkt_uint(1920)) + mkt_el(b"\xBA", mkt_uint(1080)),
      ),
    ) +
    mkt_el(
      b"\xAE",
      mkt_el(b"\xD7", mkt_uint(2L)) +
      mkt_el(b"\x83", mkt_uint(2L)) +
      mkt_el(b"\x86", b"A_OPUS") +
      mkt_el(
        b"\xE1",
        mkt_el(b"\xB5", mkt_f64(48000.0)) + mkt_el(b"\x9F", mkt_uint(2L)),
      ),
    ),
  )
  // 已知尺寸的 Cluster，体是 300 字节伪载荷
  let cluster = mkt_el(b"\x1F\x43\xB6\x75", Bytes::make(300, b'\xAB'))
  let ebml = mkt_ebml_late(b"webm", pad=520)
  let seg_body = info + tracks + cluster
  let seg_start = ebml.length().to_int64() +
    4L +
    mkt_size(seg_body.length().to_int64()).length().to_int64()
  let cluster_at = seg_start +
    info.length().to_int64() +
    tracks.length().to_int64()
  let payload_start = cluster_at + 4L + mkt_size(300L).length().to_int64()
  let payload_end = payload_start + 300L
  let data = ebml + mkt_el(b"\x18\x53\x80\x67", seg_body)
  let size = data.length().to_int64()
  // DocType 元素的起点 = EBML 头（ID + 尺寸）+ 版本两元素 + Void；确实在 512 字节之后，否则测不到补读
  let before_doc = mkt_el(b"\x42\x86", mkt_uint(1L)).length() +
    mkt_el(b"\x42\xF7", mkt_uint(1L)).length() +
    mkt_el(b"\xEC", Bytes::make(520, 0)).length()
  let ebml_body = ebml.length() -
    4 -
    mkt_size(ebml.length().to_int64() - 4L).length()
  let doctype_at = 4L +
    mkt_size(ebml_body.to_int64()).length().to_int64() +
    before_doc.to_int64()
  assert_true(doctype_at > 512L)
  // 底层 probe：两条轨、4 s 时长；所有读取有界且不碰 Cluster 载荷
  let base = HeadReader::{ data, requests: [], }
  let base_report = @moodiainfo.probe(base)
  assert_eq(base_report.container, Matroska(""))
  assert_eq(base_report.tracks.length(), 2)
  assert_eq(
    base_report.duration,
    Some({ units: 4000000000L, timescale: 1000000000L, }),
  )
  mkt_reads_bounded(base.requests, size~)
  // 解析器总读量：这个夹具只有 EBML 头、Segment 头、Info、Tracks、Cluster 头，≤ 4 KiB
  mkt_parser_reads_small(base.requests, cap=4096L)
  // 只有 probe 自身（头部嗅探 + 解析器）的读取不碰载荷；逐条按完整区间核
  mkt_payload_once(base.requests, payload_start~, payload_end~)
  // JSON：不加补读，轨和时长都在
  let json = HeadReader::{ data, requests: [], }
  let json_report = probe_report(json, json=true)
  assert_eq(json.requests, base.requests)
  assert_eq(json_report.tracks.length(), 2)
  assert_eq(json_report.container, Matroska(""))
  let json_text = json_report.to_json_string()
  assert_true(json_text.contains("\"kind\": \"video\""))
  assert_true(json_text.contains("\"kind\": \"audio\""))
  assert_false(json_text.contains("\"doctype\": \"webm\""))
  // 文本：只多一次 (0, min(size, 64 KiB))；补读只换容器，轨不丢
  let text = HeadReader::{ data, requests: [], }
  let text_out = probe_report(text, json=false)
  assert_eq(text.requests, base.requests + [mkt_text_reread(size)])
  assert_eq(text_out.container, Matroska("webm"))
  assert_eq(text_out.tracks.length(), 2)
  assert_eq(
    text_out.duration,
    Some({ units: 4000000000L, timescale: 1000000000L, }),
  )
  // 如实：这个短样本不到 64 KiB，文本那一次补读 (0, size) 把整个文件（含 Cluster 载荷）都读了一遍——
  // 是既有的 64 KiB 补读行为，不是误读；这里只核它的区间就是整个文件，不声称「所有读取都没碰载荷」
  let reread = mkt_text_reread(size)
  assert_eq(reread, (0L, size.to_int()))
  assert_true(
    reread.0 < payload_end && reread.0 + reread.1.to_int64() > payload_start,
  )
  let shown = text_report("late.webm", text_out)
  assert_true(shown.contains("容器：WebM"))
  assert_true(shown.contains("视频轨 #1  编码：h264"))
  assert_true(shown.contains("分辨率：1920 × 1080 像素"))
  assert_true(shown.contains("音频轨 #2  编码：opus"))
  assert_true(shown.contains("采样率：48000 Hz"))
}

///|
async test "有轨道的 WebM（DocType 晚到，Cluster 载荷在 64 KiB 外）：文本只多一次 64 KiB 补读、JSON 无补读、轨和时长不丢；probe 对 Cluster 体只整段读一次，文本补读不碰载荷" {
  let info = mkt_el(
    b"\x15\x49\xA9\x66",
    mkt_el(b"\x2A\xD7\xB1", mkt_uint(1000000L)) +
    mkt_el(b"\x44\x89", mkt_f64(4000.0)),
  )
  let tracks = mkt_el(
    b"\x16\x54\xAE\x6B",
    mkt_el(
      b"\xAE",
      mkt_el(b"\xD7", mkt_uint(1L)) +
      mkt_el(b"\x83", mkt_uint(1L)) +
      mkt_el(b"\x86", b"V_MPEG4/ISO/AVC") +
      mkt_el(
        b"\xE0",
        mkt_el(b"\xB0", mkt_uint(1920)) + mkt_el(b"\xBA", mkt_uint(1080)),
      ),
    ) +
    mkt_el(
      b"\xAE",
      mkt_el(b"\xD7", mkt_uint(2L)) +
      mkt_el(b"\x83", mkt_uint(2L)) +
      mkt_el(b"\x86", b"A_OPUS") +
      mkt_el(
        b"\xE1",
        mkt_el(b"\xB5", mkt_f64(48000.0)) + mkt_el(b"\x9F", mkt_uint(2L)),
      ),
    ),
  )
  // 段内：Info、Tracks，然后一个 70000 字节的 Void 把已知尺寸的 Cluster 推到 64 KiB 之外
  let cluster = mkt_el(b"\x1F\x43\xB6\x75", Bytes::make(300, b'\xAB'))
  let ebml = mkt_ebml_late(b"webm", pad=520)
  let seg_body = info +
    tracks +
    mkt_el(b"\xEC", Bytes::make(70000, 0)) +
    cluster
  let seg_start = ebml.length().to_int64() +
    4L +
    mkt_size(seg_body.length().to_int64()).length().to_int64()
  let cluster_at = seg_start +
    info.length().to_int64() +
    tracks.length().to_int64() +
    mkt_el(b"\xEC", Bytes::make(70000, 0)).length().to_int64()
  let payload_start = cluster_at + 4L + mkt_size(300L).length().to_int64()
  let payload_end = payload_start + 300L
  let data = ebml + mkt_el(b"\x18\x53\x80\x67", seg_body)
  let size = data.length().to_int64()
  assert_true(size > 65536L)
  assert_true(payload_start >= 65536L)
  // 底层 probe：两轨、4 s；每条读取按完整区间都不碰载荷
  let base = HeadReader::{ data, requests: [], }
  let base_report = @moodiainfo.probe(base)
  assert_eq(base_report.container, Matroska(""))
  assert_eq(base_report.tracks.length(), 2)
  assert_eq(
    base_report.duration,
    Some({ units: 4000000000L, timescale: 1000000000L, }),
  )
  mkt_reads_bounded(base.requests, size~)
  // 解析器总读量：多了一个 70000 字节的 Void 头和 Cluster 头，仍 ≤ 4 KiB（Void 体按声明跳过不读）
  mkt_parser_reads_small(base.requests, cap=4096L)
  // 所有读取按完整区间都不碰载荷
  mkt_payload_once(base.requests, payload_start~, payload_end~)
  // JSON：不加补读，轨和时长都在
  let json = HeadReader::{ data, requests: [], }
  let json_report = probe_report(json, json=true)
  assert_eq(json.requests, base.requests)
  assert_eq(json_report.container, Matroska(""))
  assert_eq(json_report.tracks.length(), 2)
  assert_eq(
    json_report.duration,
    Some({ units: 4000000000L, timescale: 1000000000L, }),
  )
  // 文本：只多一次 (0, 64 KiB)，到不了载荷；容器换 WebM、轨和时长不丢
  let text = HeadReader::{ data, requests: [], }
  let text_out = probe_report(text, json=false)
  assert_eq(text.requests, base.requests + [(0L, 65536)])
  mkt_reads_bounded(text.requests, size~)
  // 文本补读 (0, 64 KiB) 到不了载荷；载荷仍只被 probe 整段读一次
  mkt_payload_once(text.requests, payload_start~, payload_end~)
  assert_eq(text_out.container, Matroska("webm"))
  assert_eq(text_out.tracks.length(), 2)
  assert_eq(
    text_out.duration,
    Some({ units: 4000000000L, timescale: 1000000000L, }),
  )
  let shown = text_report("late-big.webm", text_out)
  assert_true(shown.contains("容器：WebM"))
  assert_true(shown.contains("视频轨 #1  编码：h264"))
  assert_true(shown.contains("音频轨 #2  编码：opus"))
}

///|
/// 读取出错的替身：第 `fail_at` 次读取抛 I/O 错误
struct FailingReader {
  data : Bytes
  mut reads : Int32
  fail_at : Int32
}

///|
impl @moodiainfo.Reader for FailingReader with fn length(self : FailingReader) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FailingReader with fn read(
  self : FailingReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.reads = self.reads + 1
  if self.reads == self.fail_at {
    raise @moodiainfo.ReaderError::Io(source="virtual read failure")
  }
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
pub extend FailingReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
async test "读取约定不放宽：越界起点抛 OutOfRange、read_exactly 不足抛 UnexpectedEof、I/O 错误原样透传" {
  let data = mkt_ebml_late(b"matroska", pad=8) +
    mkt_el(
      b"\x18\x53\x80\x67",
      mkt_el(b"\x15\x49\xA9\x66", mkt_el(b"\x44\x89", mkt_f64(1.0))),
    )
  let size = data.length().to_int64()
  // 越界起点：Reader 约定是抛错，不是短读
  let r = HeadReader::{ data, requests: [], }
  try r.read(at=size + 1L, len=1) catch {
    @moodiainfo.ReaderError::OutOfRange(at~, length~) => {
      assert_eq(at, size + 1L)
      assert_eq(length, size)
    }
    _ => fail("应抛 OutOfRange")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  // read_exactly 不足：抛 UnexpectedEof
  try r.read_exactly(at=0, len=size.to_int() + 1) catch {
    @moodiainfo.ReaderError::UnexpectedEof(at=_, wanted~, got~) => {
      assert_eq(wanted, size.to_int() + 1)
      assert_eq(got, size.to_int())
    }
    _ => fail("应抛 UnexpectedEof")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  // 文件尾短读：按约定返回剩余字节，不抛
  let tail = r.read(at=size - 2L, len=16)
  assert_eq(tail.length(), 2)
  // I/O 错误：probe 不吞，命令行原样拿到
  let f = FailingReader::{ data, reads: 0, fail_at: 3, }
  try probe_report(f, json=true) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}
