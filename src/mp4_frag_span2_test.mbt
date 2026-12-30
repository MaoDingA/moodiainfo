///|
// mp4_frag_span2_test.mbt — 黑盒（公开 probe）：分片呈现跨度退路的第二批——顶层 / 子盒「声明越过尾」的坐标、
// 结构残缺（残缺 trun / 重复或短 tfhd / 父尾残字节）、moof 读窗恰限 / 超 1、短读、Io 原样中止、请求序列留档。
// 全部自造小内存件（moof 读窗上限那条是一个 1 MiB 的 free 盒，仍是内存件）；复用 mp4_frag_span_test 的 fs_* 手排件。
// 口径：只对「缺总时长时的退路」收紧——任一证据不足 → 容器时长 None；轨时长 / 码率 / 轨数照旧。

///|
/// 在 `data` 里找第 `nth`（0 起）个 `typ` 盒的类型字段偏移（盒起点 = 结果 − 4）；找不到 → −1
fn fs_find_box(data : Bytes, typ : String, nth : Int32) -> Int32 {
  let want = str_bytes(typ)
  let mut found = 0
  let mut i = 0
  let limit = data.length() - 4
  while i <= limit {
    let mut same = true
    let mut k = 0
    while k < 4 {
      if data[i + k].to_int() != want[k].to_int() {
        same = false
      }
      k = k + 1
    }
    if same {
      if found == nth {
        return i
      }
      found = found + 1
    }
    i = i + 1
  }
  -1
}

///|
/// 一段规格：两个 moof，各带视频 + 音频两条 traf（同 fs_positive）
fn fs_two() -> Array[(Int32, Array[FsTraf], Int32, Int32)] {
  [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
    (
      2,
      [fs_traf(1, 1835L, 512, [], n=2), fs_traf(2, 4096L, 1024, [88], size=256)],
      0,
      0,
    ),
  ]
}

///|
/// 把一组规格里第 m 个 moof 的第 i 条 traf 换掉
fn fs_with(
  moofs : Array[(Int32, Array[FsTraf], Int32, Int32)],
  m : Int32,
  i : Int32,
  t : FsTraf,
) -> Array[(Int32, Array[FsTraf], Int32, Int32)] {
  let (seq, trafs, ver, mode) = moofs[m]
  let copy : Array[FsTraf] = []
  let mut k = 0
  while k < trafs.length() {
    copy.push(if k == i { t } else { trafs[k] })
    k = k + 1
  }
  let out : Array[(Int32, Array[FsTraf], Int32, Int32)] = []
  let mut j = 0
  while j < moofs.length() {
    if j == m {
      out.push((seq, copy, ver, mode))
    } else {
      out.push(moofs[j])
    }
    j = j + 1
  }
  out
}

///|
async test "fs10）mdat 声明越过文件尾：载荷完整、只把盒声明 +1（仍小于全文件）→ None；+100 → None；64 位扩展头 +1 → None；扩展头恰好到尾 → 2859/12800；size=0（到文件尾）→ 照给" {
  let base = fs_two()
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, mdat_over=1)).duration,
    None,
    msg="mdat 声明 +1 越尾",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, mdat_over=100)).duration,
    None,
    msg="mdat 声明 +100 越尾",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, mdat_largesize=true, mdat_over=1)).duration,
    None,
    msg="扩展头 +1 越尾",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, mdat_largesize=true)).duration,
    dur(2859, 12800),
    msg="扩展头恰好到尾照给",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, mdat_size0=true)).duration,
    dur(2859, 12800),
    msg="size=0 到文件尾照给",
  )
}

///|
async test "fs11）尾部空闲盒：恰好的 16 字节 free 盒 → 照给；声明 17（多 1 字节，实装 16）→ None；声明 9（少报，剩 7 字节残尾）→ None" {
  let base = fs_two()
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, tail_box=box("free", zeros(8)))).duration,
    dur(2859, 12800),
    msg="恰好 free 盒",
  )
  assert_eq(
    probe_bytes(
      fs_file(fs_moov(), base, tail_box=be32(17) + b"free" + zeros(8)),
    ).duration,
    None,
    msg="free 盒声明越尾 1 字节",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, tail_box=be32(9) + b"free" + zeros(8))).duration,
    None,
    msg="free 盒少报 → 残尾",
  )
}

///|
async test "fs12）子盒 / 父盒声明越过尾：最后一个 moof 末尾音频 traf 的 trun 声明 +1（条目完整、恰到缓冲尾）→ None；不在尾部的视频 traf trun +1 → None（原有钳位路径）；最后一条 traf 声明 +1 越过 moof 尾 → None；moof 父尾 3 字节残字节 → None" {
  let base = fs_two()
  let audio = fs_traf(2, 4096L, 1024, [88], size=256, trun_over=1)
  assert_eq(
    probe_bytes(fs_file(fs_moov(), fs_with(base, 1, 1, audio))).duration,
    None,
    msg="缓冲尾 trun 声明 +1",
  )
  let video = fs_traf(1, 0L, 512, [811, 512, 512], trun_over=1)
  assert_eq(
    probe_bytes(fs_file(fs_moov(), fs_with(base, 0, 0, video))).duration,
    None,
    msg="非尾部 trun 声明 +1",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, last_traf_over=1)).duration,
    None,
    msg="traf 声明 +1 越过 moof 尾",
  )
  assert_eq(
    probe_bytes(fs_file(fs_moov(), base, last_moof_resid=b"\x00\x00\x00")).duration,
    None,
    msg="moof 父尾残字节",
  )
}

///|
async test "fs13）好 trun 后的残缺 trun（只剩 8 字节头、声明 16）：在末尾 traf（钳到缓冲尾）→ None；在非末尾 traf → None" {
  let base = fs_two()
  let audio = fs_traf(2, 4096L, 1024, [88], size=256, trun2_trunc=true)
  assert_eq(
    probe_bytes(fs_file(fs_moov(), fs_with(base, 1, 1, audio))).duration,
    None,
    msg="缓冲尾残缺 trun",
  )
  let video = fs_traf(1, 0L, 512, [811, 512, 512], trun2_trunc=true)
  assert_eq(
    probe_bytes(fs_file(fs_moov(), fs_with(base, 0, 0, video))).duration,
    None,
    msg="非尾部残缺 trun",
  )
}

///|
async test "fs14）tfhd 不恰一个：好 tfhd 后再放一个一样的 → None；前面多一个只有 4 字节体的短 tfhd → None；轨时长照旧（结构坏只收紧退路）" {
  let base = fs_two()
  let dup = fs_traf(1, 0L, 512, [811, 512, 512], tfhd_dup=true)
  assert_eq(
    probe_bytes(fs_file(fs_moov(), fs_with(base, 0, 0, dup))).duration,
    None,
    msg="重复 tfhd",
  )
  let short = fs_traf(1, 0L, 512, [811, 512, 512], tfhd_short=true)
  let r = probe_bytes(fs_file(fs_moov(), fs_with(base, 0, 0, short)))
  assert_eq(r.duration, None, msg="短 tfhd")
  assert_eq(fs_v(r), dur(2859, 12800), msg="轨时长照旧")
  assert_eq(fs_a(r), dur(4184, 44100), msg="轨时长照旧")
}

///|
async test "fs15）moof 读窗上限（1 MiB）：moof 体恰好 1048576（free 盒补齐）→ 照给 1835/12800；体 1048577（超 1）→ None；载荷与轨时长照旧" {
  let one = [
    (
      1,
      [
        fs_traf(1, 0L, 512, [811, 512, 512]),
        fs_traf(2, 0L, 1024, [], size=256, n=4),
      ],
      0,
      0,
    ),
  ]
  let f_ok = fs_file(fs_moov(), one, last_moof_pad_to=1048576L)
  let r_ok = probe_bytes(f_ok)
  assert_eq(r_ok.duration, dur(1835, 12800), msg="moof 体恰 1 MiB 读全")
  assert_eq(fs_v(r_ok), dur(1835, 12800))
  let f_over = fs_file(fs_moov(), one, last_moof_pad_to=1048577L)
  let r_over = probe_bytes(f_over)
  assert_eq(r_over.duration, None, msg="moof 体超 1 MiB → 没读全")
  assert_eq(fs_v(r_over), dur(1835, 12800), msg="轨时长照旧")
  assert_eq(fs_a(r_over), dur(4096, 44100), msg="轨时长照旧")
}

///|
/// 每次读最多给 `cap` 字节的 reader（短读）
struct FsShortReader {
  data : Bytes
  cap : Int32
  mut short_count : Int32
}

///|
impl @moodiainfo.Reader for FsShortReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FsShortReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let want = if len > self.cap { self.cap } else { len }
  if want < len {
    self.short_count = self.short_count + 1
  }
  @moodiainfo.memory_reader(self.data).read(at~, len=want)
}

///|
/// 从 `fail_at` 起的读一律抛 Io（原样中止）
struct FsIoReader {
  data : Bytes
  fail_at : Int64
  mut reads : Int32
}

///|
impl @moodiainfo.Reader for FsIoReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FsIoReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.reads = self.reads + 1
  if at >= self.fail_at {
    raise @moodiainfo.ReaderError::Io(source="disk")
  }
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
/// 记录请求序列的 reader
struct FsLogReader {
  data : Bytes
  calls : Array[(Int64, Int32)]
}

///|
impl @moodiainfo.Reader for FsLogReader with fn length(self) -> Int64 {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for FsLogReader with fn read(
  self,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls.push((at, len))
  @moodiainfo.memory_reader(self.data).read(at~, len~)
}

///|
async test "fs16）短读：每次最多 1000 字节、最后一个 moof 体补到 2000 → 只有它读不全 → None、轨时长照旧；同件每次 4000 → 照给；Io：第二个 moof 盒头读时抛 Io → probe 原样抛同一个错" {
  // 短读只落在最后一个 moof（moov / 第一个 moof 都装得下），轨表完整——退路留空、轨照旧
  let f_pad = fs_file(fs_moov(), fs_two(), last_moof_pad_to=2000L)
  let short : FsShortReader = { data: f_pad, cap: 1000, short_count: 0, }
  let r_short = @moodiainfo.probe(short)
  assert_true(short.short_count > 0, msg="确实发生了短读")
  assert_eq(r_short.duration, None, msg="moof 短读 → 留空")
  assert_eq(fs_v(r_short), dur(2859, 12800), msg="轨时长照旧")
  assert_eq(fs_a(r_short), dur(4184, 44100), msg="轨时长照旧")
  let full : FsShortReader = { data: f_pad, cap: 4000, short_count: 0, }
  assert_eq(
    @moodiainfo.probe(full).duration,
    dur(2859, 12800),
    msg="不短读 → 照给",
  )
  assert_eq(full.short_count, 0)
  // 第二个 moof 盒起点（类型偏移 − 4）：从这里起的读一律 Io（用不补齐的件）
  let f = fs_file(fs_moov(), fs_two())
  let moof2 = fs_find_box(f, "moof", 1)
  assert_true(moof2 > 0, msg="找到第二个 moof")
  let io : FsIoReader = { data: f, fail_at: (moof2 - 4).to_int64(), reads: 0, }
  let mut io_count = 0
  try @moodiainfo.probe(io) catch {
    @moodiainfo.ReaderError::Io(source~) => {
      io_count = io_count + 1
      assert_eq(source, "disk", msg="Io 原样中止（同一个错）")
    }
    _ => fail("wrong reader error")
  } noraise {
    _ => fail("应在第二个 moof 盒头读时抛 Io")
  }
  assert_eq(io_count, 1)
  assert_true(io.reads > 0, msg="抛之前读过")
}

///|
async test "fs17）请求序列留档：正例文件的每次读（at len）打印到 stdout，供与基准逐条比；首个请求是 0 起 16 字节文件头、没有 0 长度请求" {
  let f = fs_file(fs_moov(), fs_two())
  let rd : FsLogReader = { data: f, calls: [], }
  let r = @moodiainfo.probe(rd)
  assert_eq(r.duration, dur(2859, 12800))
  assert_true(rd.calls.length() > 0)
  let mut line = "REQS"
  let mut i = 0
  while i < rd.calls.length() {
    let (at, len) = rd.calls[i]
    assert_true(len > 0, msg="没有 0 长度请求")
    line = line + " \{at}:\{len}"
    i = i + 1
  }
  println(line)
  assert_eq(rd.calls[0], (0L, 16), msg="首请求 = 文件头 16 字节")
}
