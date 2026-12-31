// mkv_chapter_uuid1 白盒：①章节元素计数上限（mkv_max_chapter_elems = 65536）把 ChapterAtom 的子元素循环截停在
// ChapterSegmentUUID 之前——引用落在边界后时，这一章（含子章）的归属证明不了，不得算本段；同级完整章照留；
// ②Chapters 16 MiB 读窗跨界：引用在窗尾之后 → 不登记；③真实短读止于引用之前 → 不登记。
// 编号依据 RFC 9559 §5.1.7.1.4.6 ChapterSegmentUUID = 0x6E67（行 3213；登记表行 6945）。

///|
/// ChapterAtom（mkf）：起点 + 标题 + 尾。
fn cu_atom(start : Int64, title : String, tail~ : Bytes = b"") -> Bytes {
  mkf_el(0xB6, mkf_el(0x91, mkf_uint(start)) + mkf_display(title) + tail)
}

///|
fn cu_titles(r : Report) -> Array[String] {
  let out : Array[String] = []
  for c in r.chapters {
    guard c.title is Some(t) else { continue }
    out.push(t)
  }
  out
}

///|
fn cu_file(atoms : Bytes) -> Bytes {
  mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1043A770, mkf_el(0x45B9, atoms)),
  )
}

///|
/// 驱动计划到结束，但在喂任何体之前把章节元素计数预设成 limit - pre（模拟前面已经数了 65536 - pre 个元素）。
fn cu_drive_budget(data : Bytes, pre~ : Int32) -> Report {
  let plan = mkv_plan_new(data.length().to_int64())
  plan.chapter_elems = mkv_max_chapter_elems - pre
  let mut more = true
  while more {
    match mkv_next_read(plan) {
      None => more = false
      Some((at, want)) => {
        let n = data.length().to_int64()
        let to = if at + want.to_int64() > n { n } else { at + want.to_int64() }
        let got = if at >= to {
          b""
        } else {
          data[at.to_int():to.to_int()].to_owned()
        }
        mkv_feed(plan, got)
      }
    }
  }
  mkv_report(plan, Matroska("matroska"), 1000L)
}

///|
test "uuid 元素计数边界：外段引用（6E 67，16 字节非 0）在 B 的第 3 个子元素；预算在它之前用完 → B 不登记（归属证明不了）；预算恰好覆盖 A 时 A 照留；A 自己被截掉（无起点）时不登记是既有口径" {
  assert_eq(mkv_max_chapter_elems, 65536)
  let ext = mkf_el(0x6E67, Bytes::make(16, b'\x22'))
  let a = cu_atom(0L, "A")
  // B：TimeStart、Display 之后才是引用（第 3 个子元素）
  let b = cu_atom(1000000L, "B", tail=ext)
  for pre in [2, 3, 4, 5, 8, 1000] {
    let r = cu_drive_budget(cu_file(a + b), pre~)
    assert_eq((pre, cu_titles(r).contains("B")), (pre, false))
  }
  // 预算覆盖到 A 的 TimeStart 之后：A 照留（pre=2 时 A 自己被截掉、无起点 → 不登记，既有口径）
  for pre in [4, 5, 8, 1000] {
    let r = cu_drive_budget(cu_file(a + b), pre~)
    assert_eq((pre, cu_titles(r)), (pre, ["A"]))
  }
  // 原底（修复前）：pre=2 → []、pre=9 → PARENT 被登记（见 logs/10）
}

///|
test "uuid 元素计数边界：引用在边界后的父章连同子章都不登记；同级 SIB 在预算覆盖到时照留；预算充足时同样" {
  let ext = mkf_el(0x6E67, Bytes::make(16, b'\x22'))
  let sib = cu_atom(3000000L, "SIB")
  let parent = cu_atom(
    1000000L,
    "PARENT",
    tail=cu_atom(2000000L, "CHILD") + ext,
  )
  for pre in [2, 3, 4, 5, 6, 9, 1000] {
    let r = cu_drive_budget(cu_file(sib + parent), pre~)
    let t = cu_titles(r)
    assert_eq((pre, t.contains("PARENT") || t.contains("CHILD")), (pre, false))
  }
  for pre in [5, 6, 9, 1000] {
    let r = cu_drive_budget(cu_file(sib + parent), pre~)
    assert_eq((pre, cu_titles(r)), (pre, ["SIB"]))
  }
}

///|
test "uuid 读窗 16 MiB：外段引用的终点 = cap−1 / cap → 读到、不登记；cap+1 → 引用跨界、章不登记（归属不可证）；同级 A 都照留" {
  let cap = mkv_chapters_cap
  let ext = mkf_el(0x6E67, Bytes::make(16, b'\x22'))
  let b_atom = cu_atom(1000000L, "B", tail=ext)
  let a = cu_atom(0L, "A")
  for over in [-1L, 0L, 1L] {
    // Chapters 体（= EditionEntry 元素）= 填充 + A + B；让 B 的终点 = cap + over
    let edition_head = 6L
    let filler_total = cap.to_int64() +
      over -
      a.length().to_int64() -
      b_atom.length().to_int64() -
      edition_head
    let filler = mkf_el(
      0x1254C367,
      Bytes::make((filler_total - 8L).to_int(), b'\x00'),
    )
    let body = mkf_el(0x45B9, filler + a + b_atom)
    let (plan, _) = {
      let p = mkv_plan_new(1L)
      mkv_parse_chapters(body, 0, cap, p)
      let log : Array[(Int64, Int32)] = []
      (p, log)
    }
    let r = mkv_report(plan, Matroska("matroska"), 1000L)
    assert_eq((over, cu_titles(r)), (over, ["A"]))
  }
}

///|
async fn cu_probe_short(file : Bytes, stop_at~ : Int64) -> Report {
  let r : AtShortReader = { data: file, stop_at, log: [], }
  probe(r)
}

///|
async test "uuid 真实短读：本地章 B 被整段截掉 → 只登记 A（对照不短读 A、B）；外段引用的 B 不短读 → 不登记；短读恰止于 ChapterSegmentUUID 之前 / 只收到 6E → 裁定 A：B 声明体未收齐不登记，两个切点（1115 / 1116）只剩 A" {
  let vd = mkf_el(0xEC, Bytes::make(1024, b'\x00'))
  let info = mkf_info(scale=Some(1000000L), duration=None)
  let a = cu_atom(0L, "A")
  let b_local = cu_atom(1000000L, "B")
  let file1 = mkf_file(
    vd + info + mkf_el(0x1043A770, mkf_el(0x45B9, a + b_local)),
  )
  let body_at1 = cu_body_at(file1, vd, info)
  let b_start = body_at1 + 3L + a.length().to_int64()
  assert_eq(
    cu_titles(cu_probe_short(file1, stop_at=file1.length().to_int64())),
    ["A", "B"],
  )
  assert_eq(cu_titles(cu_probe_short(file1, stop_at=b_start)), ["A"])
  let ext = mkf_el(0x6E67, Bytes::make(16, b'\x22'))
  let b_ext = cu_atom(1000000L, "B", tail=ext)
  let file2 = mkf_file(
    vd + info + mkf_el(0x1043A770, mkf_el(0x45B9, a + b_ext)),
  )
  let body_at2 = cu_body_at(file2, vd, info)
  // B 的 ChapterSegmentUUID 元素起点 = 体起点 + EditionEntry 头 3 + A + B 的头 3 + TimeStart + Display
  let uid_at = body_at2 +
    3L +
    a.length().to_int64() +
    3L +
    mkf_el(0x91, mkf_uint(1000000L)).length().to_int64() +
    mkf_display("B").length().to_int64()
  assert_eq(
    cu_titles(cu_probe_short(file2, stop_at=file2.length().to_int64())),
    ["A"],
  )
  // 短读恰好止于引用元素之前 / 只收到引用首字节：收到的字节里没有完整的 ChapterSegmentUUID，而 B 的声明体未收齐——
  // 第 38→39 次修订（mkv_chapter_short2，裁定 A）：声明体未收齐且未完整读到 ChapterSegmentUUID → 本章与子章都不登记。
  // 引用起点独立算：文件尾 − 引用编码实长（ID 2 + 尺寸 1 + 体 16 = 19）= 1115，核该处字节 6E 67 90 与末尾 16 字节 0x22；
  // 上面的 uid_at 式把 B 头 2 字节按 3 算得多 1（= 1116），两个切点都保留，结果都只剩 A。
  let ext_start = file2.length().to_int64() - ext.length().to_int64()
  assert_eq(ext_start, 1115L)
  assert_eq(
    (
      file2[ext_start.to_int()].to_int(),
      file2[ext_start.to_int() + 1].to_int(),
      file2[ext_start.to_int() + 2].to_int(),
    ),
    (0x6E, 0x67, 0x90),
  )
  assert_eq(file2[file2.length() - 16:].to_owned(), Bytes::make(16, b'\x22'))
  assert_eq(uid_at, 1116L)
  assert_eq(cu_titles(cu_probe_short(file2, stop_at=ext_start)), ["A"])
  assert_eq(cu_titles(cu_probe_short(file2, stop_at=uid_at)), ["A"])
}

///|
/// Chapters 体起点（绝对）：EBML 头 + Segment 头 + Void + Info + Chapters 头（ID 4 + 尺寸 1）。
fn cu_body_at(file : Bytes, vd : Bytes, info : Bytes) -> Int64 {
  let ebml = mkf_ebml("matroska").length().to_int64()
  ebml +
  4L +
  mkf_size(file.length().to_int64() - ebml).length().to_int64() +
  vd.length().to_int64() +
  info.length().to_int64() +
  5L
}
