///|
// 章节补充对照（mkv_hdr_joint1 按单补，接 mkv_chapter_short2 的「未做」三项；黑盒，复用 ms_* / a_* 助手）：
// ①EditionEntry 自身被截、里面的 ChapterAtom 都完整 → 完整的章照登记（Edition 的不完整不连坐完整原子）；
// ②ChapterSegmentUUID 显式写成等于本段 Info > SegmentUID（16 字节非 0）→ 本段，照登记（含子章）；
// ③子章在父章体内被短读切在体内 → 父章声明体也未收齐：父章无引用时父子都不登记；父章先完整写了本段 UID 再被切 → 父章登记、子章不登记。

///|
/// 带本段 SegmentUID（Info > SegmentUID 0x73A4）的文件：Info(TimestampScale + SegmentUID) + 轨 + Chapters。
fn cx_file_seg(uid16 : Bytes, atoms : Bytes) -> Bytes {
  a_file(
    a_info(a_el(0x2AD7B1, a_u(1000000L)) + a_el(0x73A4, uid16)) +
    ms_track() +
    ms_chapters(atoms),
  )
}

///|
async test "EditionEntry 截断对照：A、B 完整，其后 100 字节 Void 未收齐（短读停在 Void 起点）→ A、B 照登记，Edition 自身不完整不连坐完整原子" {
  let filler = a_el(0xEC, Bytes::make(100, b'\x00'))
  let atoms = ms_a + ms_atom(1000000L, b"B") + filler
  let file = ms_file(atoms)
  let void_start = file.length().to_int64() - filler.length().to_int64()
  let (r, _) = ms_probe(file, stop_at=void_start)
  assert_eq((ms_titles(r), r.chapters.length()), (["A", "B"], 2))
  // 对照：连 B 也被切掉（停在 B 体内）→ 只剩 A
  let b_start = void_start - ms_atom(1000000L, b"B").length().to_int64()
  let (r2, _) = ms_probe(file, stop_at=b_start + 4L)
  assert_eq((ms_titles(r2), r2.chapters.length()), (["A"], 1))
}

///|
async test "显式等于本段 SegmentUID：Info > SegmentUID = 16 字节非 0，ChapterSegmentUUID 写同一值 → 本段，父章与子章都登记；对照：写别的 16 字节 → 外段不登记" {
  let own = Bytes::makei(16, fn(i) { (0x11 + i).to_byte() })
  let child = ms_atom(2000000L, b"CHILD")
  let parent = ms_atom(1000000L, b"PARENT", tail=a_el(0x6E67, own) + child)
  let file = cx_file_seg(own, ms_a + parent)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq(ms_titles(r), ["A", "PARENT", "CHILD"])
  // 对照：另一个 UID → 外段，父子都不登记
  let other = Bytes::make(16, b'\x22')
  let parent2 = ms_atom(1000000L, b"PARENT", tail=a_el(0x6E67, other) + child)
  let file2 = cx_file_seg(own, ms_a + parent2)
  let (r2, _) = ms_probe(file2, stop_at=file2.length().to_int64())
  assert_eq((ms_titles(r2), r2.chapters.length()), (["A"], 1))
}

///|
async test "子章短读对照：子章在父章体内被短读切在体内 → 父章声明体也未收齐：父章无引用时父子都不登记；父章先完整写了本段 UID（全 0）再被子章截断 → 父章归属已定登记、子章不登记" {
  let child = ms_atom(2000000L, b"CHILD")
  // 父章 = TimeStart + Display + Child；短读停在 Child 体内 → 父章声明体未收齐且无 UID → 不登记
  let parent = ms_atom(1000000L, b"PARENT", tail=child)
  let file = ms_file(ms_a + parent)
  let child_start = file.length().to_int64() - child.length().to_int64()
  let (r, _) = ms_probe(file, stop_at=child_start + 4L)
  assert_eq((ms_titles(r), r.chapters.length()), (["A"], 1))
  // 父章先写本段 UID（全 0）再 Child → 父章归属已定、登记；子章未收齐不登记
  let parent2 = ms_atom(
    1000000L,
    b"PARENT",
    tail=a_el(0x6E67, Bytes::make(16, b'\x00')) + child,
  )
  let file2 = ms_file(ms_a + parent2)
  let child2_start = file2.length().to_int64() - child.length().to_int64()
  let (r2, _) = ms_probe(file2, stop_at=child2_start + 4L)
  assert_eq(ms_titles(r2), ["A", "PARENT"])
}
