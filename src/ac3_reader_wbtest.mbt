// AC-3 遍历的预算 / 停因 / 帧数上限 / 大偏移白盒（ac3wire1；直接调 ac3_walk，ProbeBudget 可控，黑盒测不到）。
// 夹具独立手排（AC-3 48k 码 16 = 512 字节；E-AC-3 独立 frmsiz 7 = 16 字节），与 ac3_wbtest.mbt 不共用。
// 读表口径（逐项解释）：预算 left ≤ 0 时 probe_read_window 直接给空、不发请求；读窗长度被预算截到 left；
// AC-3 帧头一次读 16 字节、≥ 8 字节即可解析；链不完整且 span ≥ 128 时遍历末尾再探一次尾标（span − 128 处 128 字节）。
// 帧上限：每帧在 at+16 读 16 字节，16k+32 ≤ 512（k ≤ 30）的 31 次由头窗供给不请求；末帧 at+16 = span 直接收尾不读。

///|
struct Ac3rReader {
  data : Bytes
  log : Array[(Int64, Int32, Int32)]
  length_claim : Int64
  fail : Bool
}

///|
impl Reader for Ac3rReader with fn length(self : Ac3rReader) -> Int64 raise ReaderError {
  if self.fail {
    raise ReaderError::Io(source="ac3r fixture: io error")
  }
  self.length_claim
}

///|
impl Reader for Ac3rReader with fn read(
  self : Ac3rReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  if self.fail {
    raise ReaderError::Io(source="ac3r fixture: io error")
  }
  let n = self.data.length().to_int64()
  let give = if at >= n {
    0
  } else if at + len.to_int64() > n {
    (n - at).to_int()
  } else {
    len
  }
  self.log.push((at, len, give))
  if give == 0 {
    return b""
  }
  self.data[at.to_int():(at + give.to_int64()).to_int()].to_owned()
}

///|
fn ac3r_ac3_frame(code : Int32, frame_len : Int32) -> Bytes {
  Bytes::from_array([0x0B, 0x77, 0x00, 0x00, code.to_byte(), 0x40, 0x40, 0x00]) +
  Bytes::make(frame_len - 8, 0)
}

///|
/// E-AC-3 独立子流一帧 16 字节：frmsiz 7 → (7 + 1) × 2；fscod 0、numblkscod 3、acmod 2、bsid 16
fn ac3r_eac3_frame16() -> Bytes {
  Bytes::from_array([0x0B, 0x77, 0x00, 0x07, 0x34, 0x80, 0x00]) +
  Bytes::make(9, 0)
}

///|
async fn ac3r_walk(
  data : Bytes,
  size~ : Int64 = -1L,
  left~ : Int64 = 67108864L,
) -> (Ac3Layout, Ac3rReader) {
  let span = if size < 0L { data.length().to_int64() } else { size }
  let win = if span < 512L { span.to_int() } else { 512 }
  let head = if data.length().to_int() < win {
    data
  } else {
    data[0:win].to_owned()
  }
  let rd = Ac3rReader::{ data, log: [], length_claim: span, fail: false, }
  (ac3_walk(rd, span, head, { left, }), rd)
}

///|
/// 全部请求（这里 head 直接给 ac3_walk，log 里都是遍历请求）
fn ac3r_reads(rd : Ac3rReader) -> Array[(Int64, Int32, Int32)] {
  let out : Array[(Int64, Int32, Int32)] = []
  for e in rd.log {
    out.push(e)
  }
  out
}

///|
async test "预算 0：第 1 帧从头窗喂、512 处读窗被预算短路（不发请求）→ 停 6（预算耗尽，不当坏头不当截断）；第 1 帧保留" {
  let f = ac3r_ac3_frame(16, 512) + ac3r_ac3_frame(16, 512)
  let (layout, rd) = ac3r_walk(f, left=0L)
  let chain = layout.chain.unwrap()
  assert_eq((chain.stop, chain.frames), (ac3_stop_budget, 1L))
  assert_eq(ac3r_reads(rd), [])
}

///|
async test "预算 16：512 处读满 16 字节（第 2 帧入链）、1024 处预算已尽短路不发请求 → 停 6；两帧入链、不完整" {
  let f = ac3r_ac3_frame(16, 512) +
    ac3r_ac3_frame(16, 512) +
    ac3r_ac3_frame(16, 512)
  let (layout, rd) = ac3r_walk(f, left=16L)
  let chain = layout.chain.unwrap()
  assert_eq((chain.stop, chain.frames), (ac3_stop_budget, 2L))
  assert_eq(ac3r_reads(rd), [(512L, 16, 16)])
}

///|
async test "预算 7：读窗长度被截到 7、拿到 7 字节（不足 8 解析不了）、预算归零 → 停 6（分类按预算、不按长度）；第 1 帧保留" {
  let f = ac3r_ac3_frame(16, 512) + ac3r_ac3_frame(16, 512)
  let (l7, rd7) = ac3r_walk(f, left=7L)
  assert_eq(
    (l7.chain.unwrap().stop, l7.chain.unwrap().frames),
    (ac3_stop_budget, 1L),
  )
  assert_eq(ac3r_reads(rd7), [(512L, 7, 7)])
}

///|
async test "预算 8、两帧恰完整（1024）：8 字节够解析第 2 帧、第 2 帧正好到文件末 → 完整（停 1），不再需要第三个头" {
  let f = ac3r_ac3_frame(16, 512) + ac3r_ac3_frame(16, 512)
  let (l, rd) = ac3r_walk(f, left=8L)
  assert_eq(
    (l.chain.unwrap().stop, l.chain.unwrap().frames),
    (ac3_stop_complete, 2L),
  )
  assert_eq(ac3r_reads(rd), [(512L, 8, 8)])
}

///|
async test "预算 8、三帧（1536）：第 2 帧入链后还需要第三个头、预算已尽短路不发请求 → 停 6；两帧入链" {
  let f = ac3r_ac3_frame(16, 512) +
    ac3r_ac3_frame(16, 512) +
    ac3r_ac3_frame(16, 512)
  let (l, rd) = ac3r_walk(f, left=8L)
  assert_eq(
    (l.chain.unwrap().stop, l.chain.unwrap().frames),
    (ac3_stop_budget, 2L),
  )
  assert_eq(ac3r_reads(rd), [(512L, 8, 8)])
}

///|
async test "短读 7 字节但预算未尽 → 停 4（文件尾短读）；空读预算未尽 → 停 4；链不完整 → 报告时长 / 码率 null" {
  let f = ac3r_ac3_frame(16, 512) + ac3r_ac3_frame(16, 512)[0:7].to_owned()
  let (l, rd) = ac3r_walk(f)
  assert_eq(
    (l.chain.unwrap().stop, l.chain.unwrap().frames),
    (ac3_stop_truncated, 1L),
  )
  assert_eq(ac3r_reads(rd), [(512L, 7, 7), (391L, 128, 128)])
  let g = ac3r_ac3_frame(16, 512)
  let (l2, rd2) = ac3r_walk(g, size=2048L)
  assert_eq(
    (l2.chain.unwrap().stop, l2.chain.unwrap().frames),
    (ac3_stop_truncated, 1L),
  )
  assert_eq(ac3r_reads(rd2), [(512L, 16, 0), (1920L, 128, 0)])
  let r = ac3_report(container=Container::Ac3, file_size=2048L, layout=l2)
  assert_true(r.duration is None)
  assert_true(r.bitrate is None)
}

///|
async test "大偏移：声明 2^40、数据只到 512 → 512 处空读、尾标探读也空、预算未尽 → 停 4、第 1 帧保留；只发 2 次请求" {
  let (l, rd) = ac3r_walk(ac3r_ac3_frame(16, 512), size=1099511627776L)
  assert_eq(
    (l.chain.unwrap().stop, l.chain.unwrap().frames),
    (ac3_stop_truncated, 1L),
  )
  assert_eq(ac3r_reads(rd), [(512L, 16, 0), (1099511627648L, 128, 0)])
}

///|
/// n 帧 16 字节 E-AC-3
fn ac3r_eac3_frames(n : Int32) -> Bytes {
  let one = ac3r_eac3_frame16()
  let out : Array[Byte] = []
  for _ in 0..<n {
    for b in one {
      out.push(b)
    }
  }
  Bytes::from_array(out)
}

///|
async test "帧上限恰 65536 帧（16 字节帧，1048576 字节）：第 65536 帧正好到文件末 → 完整（停 1）、head_reads 65536；请求 = 65535 次 − 头窗内 31 次 = 65504，无尾标探读" {
  let f = ac3r_eac3_frames(65536)
  assert_eq(f.length(), 65536 * 16)
  let (l, rd) = ac3r_walk(f)
  let chain = l.chain.unwrap()
  assert_eq((chain.stop, chain.frames), (ac3_stop_complete, 65536L))
  assert_eq(chain.head_reads, 65536L)
  assert_eq(rd.log.length(), 65504)
}

///|
async test "帧上限对照 65537 帧（16 字节帧，1048592 字节）：走满 65536 帧仍有数据 → 停 5（不是完整）、head_reads 65536；请求 = 65536 次 − 头窗内 31 次 = 65505，再探一次尾标 = 65506" {
  let f = ac3r_eac3_frames(65537)
  assert_eq(f.length(), 65537 * 16)
  let (l, rd) = ac3r_walk(f)
  let chain = l.chain.unwrap()
  assert_eq((chain.stop, chain.frames), (ac3_stop_frame_cap, 65536L))
  assert_eq(chain.head_reads, 65536L)
  assert_eq(rd.log.length(), 65506)
  assert_eq(rd.log[rd.log.length() - 1], (1048464L, 128, 128))
}

///|
async test "I/O 错误原样抛（ac3_walk 不吞）" {
  let rd = Ac3rReader::{
    data: ac3r_ac3_frame(16, 512),
    log: [],
    length_claim: 2048L,
    fail: true,
  }
  let mut raised = false
  ignore(ac3_walk(rd, 2048L, ac3r_ac3_frame(16, 512), { left: 1024L, })) catch {
    ReaderError::Io(source~) => {
      assert_eq(source, "ac3r fixture: io error")
      raised = true
    }
    _ => fail("expected Io")
  }
  assert_true(raised)
}
