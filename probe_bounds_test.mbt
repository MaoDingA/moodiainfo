///|
// probe 按需读取的边界测试（黑盒）：用虚拟 Reader 造 >4GiB 的稀疏文件（不落盘、不整块分配），
// 核读量上限、高位时间码、短读、恶意尺寸、I/O 错误与顶层盒数上限。
// 虚拟文件不是真机大文件：这里只验证探测逻辑在 64 位偏移上的正确性与读量有界。
// 夹具自包含，只用公开接口。

///|
struct VirtualReader {
  length : Int64
  gen : (Int64, Int32) -> Bytes
  mut reads : Int32
  mut bytes : Int64
  mut max_len : Int32
  ats : Array[Int64]
  // 第几次读取时抛 I/O 错误（0 表示从不）
  fail_at_read : Int32
  // 每次最多返回这么多字节（0 表示不限，只在文件尾短读）
  short_cap : Int32
}

///|
impl @moodiainfo.Reader for VirtualReader with fn length(self : VirtualReader) -> Int64 raise @moodiainfo.ReaderError {
  self.length
}

///|
impl @moodiainfo.Reader for VirtualReader with fn read(
  self : VirtualReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.reads = self.reads + 1
  if len > self.max_len {
    self.max_len = len
  }
  self.ats.push(at)
  if self.fail_at_read > 0 && self.reads == self.fail_at_read {
    raise @moodiainfo.ReaderError::Io(source="virtual read failure")
  }
  let n = @moodiainfo.readable_count(length=self.length, at~, len~)
  let n = if self.short_cap > 0 && n > self.short_cap {
    self.short_cap
  } else {
    n
  }
  let out = (self.gen)(at, n)
  self.bytes = self.bytes + out.length().to_int64()
  out
}

///|
/// 程序化内容的虚拟读取器：每个字节由 `byte_at(abs)` 给出
fn vr_procedural(length~ : Int64, byte_at~ : (Int64) -> Byte) -> VirtualReader {
  {
    length,
    gen: fn(at, n) { Bytes::makei(n, fn(i) { byte_at(at + i.to_int64()) }) },
    reads: 0,
    bytes: 0L,
    max_len: 0,
    ats: [],
    fail_at_read: 0,
    short_cap: 0,
  }
}

///|
/// 稀疏内容的虚拟读取器：`chunks` 之外的字节全为 0（按字节查表，不整块分配）
fn vr_sparse(length~ : Int64, chunks~ : Array[(Int64, Bytes)]) -> VirtualReader {
  vr_procedural(length~, byte_at=fn(p) {
    for (off, b) in chunks {
      let i = p - off
      if i >= 0L && i < b.length().to_int64() {
        return b[i.to_int()]
      }
    }
    b'\x00'
  })
}

///|
/// 以一段内存内容为底、每次最多返回 `cap` 字节的虚拟读取器（模拟短读）
fn vr_short(data : Bytes, cap : Int32) -> VirtualReader {
  {
    length: data.length().to_int64(),
    gen: fn(at, n) {
      Bytes::makei(n, fn(i) { data[(at + i.to_int64()).to_int()] })
    },
    reads: 0,
    bytes: 0L,
    max_len: 0,
    ats: [],
    fail_at_read: 0,
    short_cap: cap,
  }
}

///|
/// 以一段内存内容为底、第 `fail_at` 次读取抛 I/O 错误的虚拟读取器
fn vr_fail(data : Bytes, fail_at : Int32) -> VirtualReader {
  {
    length: data.length().to_int64(),
    gen: fn(at, n) {
      Bytes::makei(n, fn(i) { data[(at + i.to_int64()).to_int()] })
    },
    reads: 0,
    bytes: 0L,
    max_len: 0,
    ats: [],
    fail_at_read: fail_at,
    short_cap: 0,
  }
}

///|
/// 取报告里时间码轨的 start_frame；没有时间码轨返回 None
fn tc_start(tracks : Array[@moodiainfo.Track]) -> Int32? {
  for t in tracks {
    match t {
      @moodiainfo.Track::Timecode(tc) => return tc.start_frame
      _ => ()
    }
  }
  None
}

///|
/// tmcd 采样条目：+20 丢帧标志、+24 TimeScale 12800、+28 FrameDuration 512
let bb_tmcd_entry : Bytes = b"\x00\x00\x00\x21tmcd" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x32\x00" +
  b"\x00\x00\x02\x00" +
  b"\x19"

///|
/// mdia(165)：hdlr(tmcd) + minf(stbl(stsd + stsz + co64 + stsc))，`co64_off` 是 8 字节首块偏移
fn bb_tmcd_mdia_co64(co64_off : Bytes) -> Bytes {
  let stsd = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    bb_tmcd_entry
  let stsz = b"\x00\x00\x00\x14stsz" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x04" +
    b"\x00\x00\x00\x01"
  let co64 = b"\x00\x00\x00\x18co64" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    co64_off
  let stsc = b"\x00\x00\x00\x1Cstsc" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01"
  let stbl = b"\x00\x00\x00\x81stbl" + stsd + stsz + co64 + stsc
  let minf = b"\x00\x00\x00\x89minf" + stbl
  let hdlr = b"\x00\x00\x00\x14hdlr" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"tmcd"
  b"\x00\x00\x00\xA5mdia" + hdlr + minf
}

///|
/// 带时间码轨的 moov(249)：mvhd(28，44100/88200) + trak(213 = tkhd 40 + mdia 165，co64)
fn bb_tmcd_moov_co64(co64_off : Bytes) -> Bytes {
  let mvhd = b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\xAC\x44" +
    b"\x00\x01\x58\x88"
  let tkhd = b"\x00\x00\x00\x28tkhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x03" +
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
  let trak = b"\x00\x00\x00\xD5trak" + tkhd + bb_tmcd_mdia_co64(co64_off)
  b"\x00\x00\x00\xF9moov" + mvhd + trak
}

///|
/// 4GiB 的 largesize 盒头：size=1 + 类型 + 64 位尺寸（高 32 位、低 32 位）
fn bb_largesize_box(typ : Bytes, hi : Int32, lo : Int32) -> Bytes {
  fn be32(v : Int32) -> Bytes {
    Bytes::makei(4, fn(i) { ((v >> ((3 - i) * 8)) & 0xFF).to_byte() })
  }
  b"\x00\x00\x00\x01" + typ + be32(hi) + be32(lo)
}

///|
let bb_ftyp : Bytes = b"\x00\x00\x00\x10ftypisom" + b"\x00\x00\x00\x00"

///|
async test "probe：>4GiB 虚拟大载荷跳过不读，尾部 moov 与高位时间码按需读到，读量有界" {
  // 布局：ftyp(16) @0；free（largesize 4GiB）@16；mdat(12，载荷 4 字节) @16+4GiB；
  // moov(249，co64 指向载荷) @16+4GiB+12。
  let gib4 = 4294967296L
  let mdat_at = 16L + gib4
  let payload_at = mdat_at + 8L
  let moov_at = mdat_at + 12L
  // co64 偏移 8 字节大端：payload_at = 0x1_0000_0018
  assert_eq(payload_at, 4294967320L)
  let moov = bb_tmcd_moov_co64(b"\x00\x00\x00\x01\x00\x00\x00\x18")
  assert_eq(moov.length(), 249)
  let vr = vr_sparse(length=moov_at + moov.length().to_int64(), chunks=[
    (0L, bb_ftyp),
    (16L, bb_largesize_box(b"free", 1, 0)),
    (mdat_at, b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"),
    (moov_at, moov),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, moov_at + 249L)
  assert_eq(report.container.label(), "MP4")
  // moov 读到：时长 2 秒；时间码首样本在 4GiB 之外的 mdat 载荷里，读到 90000
  assert_eq(
    report.duration,
    Some(@moodiainfo.Duration::make(units=88200, timescale=44100).unwrap()),
  )
  assert_eq(report.tracks.length(), 1)
  assert_eq(tc_start(report.tracks), Some(90000))
  // 读量有界：没有碰 4GiB 的 free 盒体，总读量几百字节，单次最长是 moov 窗口
  assert_true(vr.bytes < 1024L)
  assert_true(vr.max_len <= 512)
  for at in vr.ats {
    let ok = at == 0L ||
      at == 16L ||
      at == mdat_at ||
      at == moov_at ||
      at == moov_at + 8L ||
      at == payload_at
    assert_true(ok)
  }
  assert_true(vr.ats.contains(payload_at))
  assert_false(vr.ats.contains(32L))
}

///|
async test "probe：moov 声明 2^40 的恶意尺寸只读到文件尾，不超过窗口上限" {
  // ftyp(16) + moov(size=1，largesize=2^40)，其后全是 0：文件实际只有 1MiB
  let total = 1048576L
  let vr = vr_sparse(length=total, chunks=[
    (0L, bb_ftyp),
    (16L, bb_largesize_box(b"moov", 256, 0)),
  ])
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  assert_eq(report.container.label(), "MP4")
  // 全零的 moov 体解析不出任何东西
  assert_true(report.duration is None)
  assert_eq(report.tracks.length(), 0)
  // 窗口按 min(声明, 文件剩余) 读：不超过 moov 上限（16MiB），也不超过文件剩余
  assert_true(vr.max_len <= 16777216)
  assert_true(vr.max_len <= 1048576)
  assert_true(vr.bytes <= 1048576L + 64L)
}

///|
async test "probe：合法 size=0 的 moov 延伸到文件尾，mvhd 照常解析" {
  let mvhd = b"\x00\x00\x00\x1Cmvhd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\xAC\x44" +
    b"\x00\x01\x58\x88"
  let data = bb_ftyp + b"\x00\x00\x00\x00moov" + mvhd
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(
    report.duration,
    Some(@moodiainfo.Duration::make(units=88200, timescale=44100).unwrap()),
  )
  assert_eq(report.tracks.length(), 0)
}

///|
async test "probe：短读的 reader 不崩，按截断报告" {
  // mdat(12) 在前放 90000，moov(249，co64 指向 8) 在后
  let data = b"\x00\x00\x00\x0Cmdat" +
    b"\x00\x01\x5F\x90" +
    bb_tmcd_moov_co64(b"\x00\x00\x00\x00\x00\x00\x00\x08")
  // 每次最多给 20 字节：moov 体只看到前 20 字节，mvhd 装不下 → 时长留空、无轨道
  let vr = vr_short(data, 20)
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, data.length().to_int64())
  assert_eq(report.container.label(), "QuickTime")
  assert_true(report.duration is None)
  assert_eq(report.tracks.length(), 0)
  // 每次最多给 7 字节：连 ftyp 四字都凑不齐 → Unknown，不崩
  let vr2 = vr_short(data, 7)
  let report2 = @moodiainfo.probe(vr2)
  assert_eq(report2.container, @moodiainfo.Container::Unknown)
  assert_eq(report2.tracks.length(), 0)
  // 不限短读：同一文件读全，时间码与时长都对
  let vr3 = vr_short(data, 0)
  let report3 = @moodiainfo.probe(vr3)
  assert_eq(tc_start(report3.tracks), Some(90000))
  assert_eq(
    report3.duration,
    Some(@moodiainfo.Duration::make(units=88200, timescale=44100).unwrap()),
  )
}

///|
async test "probe：reader 的 I/O 错误原样抛出，不伪造空报告" {
  let data = bb_ftyp + bb_tmcd_moov_co64(b"\x00\x00\x00\x00\x00\x00\x00\x00")
  let vr = vr_fail(data, 3)
  try @moodiainfo.probe(vr) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
async test "probe：顶层盒数超上限时停下，读次数有界" {
  // 10 万个 8 字节的 free 盒：盒数超过上限（65536）就停
  let count = 100000
  let total = count.to_int64() * 8L
  let free_box = b"\x00\x00\x00\x08free"
  let vr = vr_procedural(length=total, byte_at=fn(p) {
    free_box[(p % 8L).to_int()]
  })
  let report = @moodiainfo.probe(vr)
  assert_eq(report.file_size, total)
  // 没有 ftyp 的裸 ISOBMFF（free 打头）按既有口径标 QuickTime
  assert_eq(report.container.label(), "QuickTime")
  assert_true(report.duration is None)
  // 头 2 次 + 每盒 1 次读，到上限为止
  assert_true(vr.reads <= 65536 + 4)
  assert_true(vr.bytes <= 65536L * 16L + 1024L)
}

///|
async test "probe：坏 largesize 盒之后的内容不当载荷，时间码留空；多 mdat 与尾段 mdat 照常" {
  // ftyp(16) + mdat(12，载荷 90000) + moov(249，co64 指向 24)：尾段 moov，载荷在前
  let ok_file = bb_ftyp +
    b"\x00\x00\x00\x0Cmdat" +
    b"\x00\x01\x5F\x90" +
    bb_tmcd_moov_co64(b"\x00\x00\x00\x00\x00\x00\x00\x18")
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(ok_file))
  assert_eq(tc_start(r1.tracks), Some(90000))
  // moov 在前、mdat 在后：载荷区间收齐后才读首样本（载荷在 16 + 249 + 8 = 273 = 0x111）
  let ok_file2 = bb_ftyp +
    bb_tmcd_moov_co64(b"\x00\x00\x00\x00\x00\x00\x01\x11") +
    b"\x00\x00\x00\x0Cmdat" +
    b"\x00\x01\x5F\x90"
  assert_eq(ok_file2.length(), 16 + 249 + 12)
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(ok_file2))
  assert_eq(tc_start(r2.tracks), Some(90000))
  // moov 的 co64 指向坏 largesize free 盒之后的 300 处：遍历在坏盒停止，没有可认载荷，不读
  let bad_free = bb_largesize_box(b"free", 0x80000000, 0)
  let moov = bb_tmcd_moov_co64(b"\x00\x00\x00\x00\x00\x00\x01\x2C")
  let filler : Array[Byte] = Array::make(
    300 - 16 - moov.length() - bad_free.length(),
    0,
  )
  let bad_file = bb_ftyp +
    moov +
    bad_free +
    Bytes::from_array(filler) +
    b"\x00\x01\x5F\x90"
  assert_eq(bad_file.length(), 304)
  let vr = vr_short(bad_file, 0)
  let r3 = @moodiainfo.probe(vr)
  assert_eq(tc_start(r3.tracks), None)
  assert_false(vr.ats.contains(300L))
}
