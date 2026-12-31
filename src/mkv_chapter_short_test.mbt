///|
// 真实短读与外段引用的边界（mkv_chapter_short1，只补测、产品不动）：黑盒，公开 probe + JSON + 自带记录型 Reader。
// 验收口径（库的保守选择，不冒称 RFC 硬性）：章节自身声明体未收齐且可能还有外段引用时，不将该章或其子章
// 认定为本段；此前完整同级章必须保留；完整的上层章仅内部标题字段受损，仍按既有口径保留可证起点。
// 引用起点独立算：文件尾 − 引用完整编码长度（ID 2 + 尺寸 1 + 体 16 = 19），再核该处字节 6E 67 90 与末尾 16 字节。
// 当前产品（U = mkv_chapter_uuid1）在「恰停在引用起点 / 只收 6E / 收齐 6E 67 无长度」三种情形下把外段章登记成本段
// ——这些用例按口径写成正式红例（不改成现行为凑绿），红例单列交裁定。

///|
/// 记录型短读 Reader：只给到 stop_at，记录每个请求 (at, len) 与实回字节数。
pub(all) struct MsShortReader {
  data : Bytes
  stop_at : Int64
  log : Array[(Int64, Int32, Int32)]
}

///|
pub impl @moodiainfo.Reader for MsShortReader with fn length(
  self : MsShortReader,
) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl @moodiainfo.Reader for MsShortReader with fn read(
  self : MsShortReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = self.data.length().to_int64()
  let full = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  let to = if full > self.stop_at { self.stop_at } else { full }
  let got = if at >= to {
    b""
  } else {
    self.data[at.to_int():to.to_int()].to_owned()
  }
  self.log.push((at, len, got.length()))
  got
}

///|
pub extend MsShortReader with @moodiainfo.Reader::{length, read, read_exactly}

///|
fn ms_atom(start : Int64, title : Bytes, tail~ : Bytes = b"") -> Bytes {
  a_el(0xB6, a_el(0x91, a_u(start)) + a_el(0x80, a_el(0x85, title)) + tail)
}

///|
fn ms_ext() -> Bytes {
  a_el(0x6E67, Bytes::make(16, b'\x22'))
}

///|
fn ms_chapters(atoms : Bytes) -> Bytes {
  a_el(0x1043A770, a_el(0x45B9, atoms))
}

///|
fn ms_track() -> Bytes {
  a_el(0x1654AE6B, at_track(1L, b"A_AC3", b""))
}

///|
/// 文件 = Void(1 KiB，让文件超过 512 头窗，Chapters 体才走单独请求) + Info + 轨 + Chapters(atoms)。
fn ms_file(atoms : Bytes) -> Bytes {
  a_file(
    a_el(0xEC, Bytes::make(1024, b'\x00')) +
    a_info(a_el(0x2AD7B1, a_u(1000000L))) +
    ms_track() +
    ms_chapters(atoms),
  )
}

///|
fn ms_titles(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for c in r.chapters {
    guard c.title is Some(t) else { continue }
    out.push(t)
  }
  out
}

///|
async fn ms_probe(
  file : Bytes,
  stop_at~ : Int64,
) -> (@moodiainfo.Report, Array[(Int64, Int32, Int32)]) {
  let r : MsShortReader = { data: file, stop_at, log: [], }
  let report = @moodiainfo.probe(r)
  (report, r.log)
}

///|
let ms_a : Bytes = ms_atom(0L, b"A")

///|
let ms_b_ext : Bytes = ms_atom(1000000L, b"B", tail=ms_ext())

///|
/// 外段引用元素在文件里的起点（独立算：文件尾 − 引用编码长度）。
fn ms_ext_start(file : Bytes) -> Int64 {
  file.length().to_int64() - ms_ext().length().to_int64()
}

///|
async test "short 事实（a_* 夹具）：引用起点 = 文件尾 − 19；该处字节 6E 67 90；末尾 16 字节全是 0x22；文件长 1156（mkf 同构夹具的 1115/1116 核对在白盒）" {
  let file = ms_file(ms_a + ms_b_ext)
  assert_eq(file.length(), 1156)
  let at = ms_ext_start(file)
  assert_eq(at, 1156L - 19L)
  assert_eq(
    (
      file[at.to_int()].to_int(),
      file[at.to_int() + 1].to_int(),
      file[at.to_int() + 2].to_int(),
    ),
    (0x6E, 0x67, 0x90),
  )
  let last16 = file[file.length() - 16:].to_owned()
  assert_eq(last16, Bytes::make(16, b'\x22'))
}

///|
async test "short 事实：请求日志——恰有一个请求被截短（实回 < 请求量），实回 = stop_at − 该请求起点、且 stop_at 落在它请求的范围内；没有第二次请求落在 stop_at（不续读）；累计实回 = 各段之和" {
  let file = ms_file(ms_a + ms_b_ext)
  let stop = ms_ext_start(file) + 1L
  let (_, log) = ms_probe(file, stop_at=stop)
  let cut = log.filter(fn(e : (Int64, Int32, Int32)) -> Bool { e.2 < e.1 })
  assert_eq(cut.length(), 1)
  let (at, want, got) = cut[0]
  assert_eq(at + got.to_int64(), stop)
  assert_true(at < stop && stop <= at + want.to_int64())
  // 没有请求从 stop_at 起再要（计划对短读不续读）
  let cont = log.filter(fn(e : (Int64, Int32, Int32)) -> Bool { e.0 == stop })
  assert_eq(cont.length(), 0)
  let mut given = 0
  for e in log {
    given = given + e.2
  }
  assert_true(given > 0)
  // 实际收到的最后一字节下标 = stop − 1 = 引用起点（即 0x6E）
  assert_eq(stop - 1L, ms_ext_start(file))
}

///|
async test "short 事实：结构与 JSON——完整文件：A 登记为章、B（外段）不在 chapters、JSON 无 B" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq((r.chapters.length(), ms_titles(r)), (1, ["A"]))
  let j = r.to_json_string(indent=0)
  assert_eq(j.contains("\"title\":\"A\""), true, msg=j)
  assert_eq(j.contains("\"B\""), false, msg=j)
}

///|
async test "short 红例·恰停在引用起点（stop = 1115）：口径要求 B 不算本段 → 期望 [A]；当前产品登记了 B" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=ms_ext_start(file))
  assert_eq(ms_titles(r), ["A"])
}

///|
async test "short 红例·只收到 6E（stop = 1116）：口径要求 B 不算本段 → 期望 [A]；当前产品登记了 B" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=ms_ext_start(file) + 1L)
  assert_eq(ms_titles(r), ["A"])
}

///|
async test "short 红例·收齐 6E 67 无长度（stop = 1117）：口径要求 B 不算本段 → 期望 [A]；当前产品登记了 B" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=ms_ext_start(file) + 2L)
  assert_eq(ms_titles(r), ["A"])
}

///|
async test "short 绿例·长度已到体剩 0（stop = 1118）：引用头齐、体一个没剩 → 归属不可证 → [A]；JSON 无 B" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=ms_ext_start(file) + 3L)
  assert_eq(ms_titles(r), ["A"])
  assert_eq(r.to_json_string(indent=0).contains("\"B\""), false)
}

///|
async test "short 绿例·体剩 15（stop = 1133）：引用体截断 → 归属不可证 → [A]" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=ms_ext_start(file) + 18L)
  assert_eq(ms_titles(r), ["A"])
}

///|
async test "short 绿例·完整外段引用 → [A]；本地无引用对照：B 完整 → [A,B]、B 整段截掉 → [A]" {
  let file = ms_file(ms_a + ms_b_ext)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq(ms_titles(r), ["A"])
  let b_local = ms_atom(1000000L, b"B")
  let f2 = ms_file(ms_a + b_local)
  let (r2, _) = ms_probe(f2, stop_at=f2.length().to_int64())
  assert_eq(ms_titles(r2), ["A", "B"])
  let b_start = f2.length().to_int64() - b_local.length().to_int64()
  let (r3, _) = ms_probe(f2, stop_at=b_start)
  assert_eq(ms_titles(r3), ["A"])
}

///|
/// 父子夹具：A + Parent(Child + 外段引用)。返回 (file, 父章里引用的起点)。
fn ms_parent_file() -> (Bytes, Int64) {
  let child = ms_atom(2000000L, b"CHILD")
  let parent = ms_atom(1000000L, b"PARENT", tail=child + ms_ext())
  let file = ms_file(ms_a + parent)
  (file, ms_ext_start(file))
}

///|
async test "short 红例·父章：引用恰在父章末尾、短读停在引用起点 → 口径要求父章不算本段；当前产品登记了 PARENT" {
  let (file, at) = ms_parent_file()
  let (r, _) = ms_probe(file, stop_at=at)
  assert_eq(ms_titles(r).contains("PARENT"), false)
}

///|
async test "short 红例·子章：父章里的完整子章位于外段引用之前、短读停在引用起点 → 口径要求子章随父不算本段；当前产品登记了 CHILD" {
  let (file, at) = ms_parent_file()
  let (r, _) = ms_probe(file, stop_at=at)
  assert_eq(ms_titles(r).contains("CHILD"), false)
}

///|
async test "short 绿例·同级：同一短读下，父章之前的完整同级 A 必须保留" {
  let (file, at) = ms_parent_file()
  let (r, _) = ms_probe(file, stop_at=at)
  assert_eq(ms_titles(r).contains("A"), true)
  assert_eq(r.chapters.length() >= 1, true)
}

///|
async test "short 绿例·完整上层章仅内部标题受损：父章声明体收齐、ChapterDisplay 里的 ChapString 半截 → 仍登记、有起点、标题 None" {
  // ChapString 声明 10 只给 3 字节，仍在父章声明体内
  let bad_display = a_el(0x80, a_id(0x85) + a_size(10L) + b"abc")
  let parent = a_el(0xB6, a_el(0x91, a_u(1000000L)) + bad_display)
  let file = ms_file(ms_a + parent)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq(r.chapters.length(), 2)
  assert_eq(r.chapters[1].title, None)
  // 可证起点：1 s（纳秒 1e6 → units 1000000 / timescale 1e9）
  assert_eq(
    (r.chapters[1].start.units, r.chapters[1].start.timescale),
    (1000000L, 1000000000L),
  )
}
