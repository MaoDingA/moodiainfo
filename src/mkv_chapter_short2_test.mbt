///|
// mkv_chapter_short2 专项补测·黑盒（裁定 A 落地后；只用公开 probe + JSON + 自带记录型 Reader，复用 ms_* / a_*）。
// 把边界分开核：合法边界 / 未知长度 / 元素头坏 / 体不完整 / 短读 / 外段 UID 截断 / 本地完整对照；
// 多子章在父外段引用前、同级不串、标题内部损坏、JSON / 排序、实回字节请求反证。读窗与预算在白盒件。
// 口径：章自身声明体未收齐且未完整读到 ChapterSegmentUID（RFC 9559 §5.1.7.1.4.6 maxOccurs 1）→ 本章与子章都不登记；
// 已完整读到本段 UID → 归属已定照常登记（含收到的完整子章）；元素头坏 / 未知长度按既有口径不改。

///|
/// 本段 ChapterSegmentUID：16 字节全 0（规范：没写等于 0；显式全 0 = 本段）。
fn cs2_local_uid() -> Bytes {
  a_el(0x6E67, Bytes::make(16, b'\x00'))
}

///|
async test "多子章在父外段引用前：Parent(C01, C02, ext)、短读停在引用起点 → PARENT / C01 / C02 都不登记、A 保留、chapters 恰 1 条、JSON 无父子名" {
  let c1 = ms_atom(2000000L, b"CHILD1")
  let c2 = ms_atom(3000000L, b"CHILD2")
  let parent = ms_atom(1000000L, b"PARENT", tail=c1 + c2 + ms_ext())
  let file = ms_file(ms_a + parent)
  let at = ms_ext_start(file)
  let (r, _) = ms_probe(file, stop_at=at)
  assert_eq((ms_titles(r), r.chapters.length()), (["A"], 1))
  let j = r.to_json_string(indent=0)
  assert_eq(j.contains("PARENT") || j.contains("CHILD"), false, msg=j)
}

///|
async test "父章先写本段 UID（16 字节全 0）再两子章、短读切在第二子章内 → 父章与第一子章登记（各自声明体判定）、第二子章不登记；顺序 = 深度优先；完整对照全在" {
  let c1 = ms_atom(2000000L, b"CHILD1")
  let c2 = ms_atom(3000000L, b"CHILD2")
  let parent = ms_atom(1000000L, b"PARENT", tail=cs2_local_uid() + c1 + c2)
  let file = ms_file(ms_a + parent)
  let c2_start = file.length().to_int64() - c2.length().to_int64()
  let (r, _) = ms_probe(file, stop_at=c2_start + 3L)
  assert_eq(ms_titles(r), ["A", "PARENT", "CHILD1"])
  let (r2, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq(ms_titles(r2), ["A", "PARENT", "CHILD1", "CHILD2"])
}

///|
async test "同级不串：A、B 完整、C 截断（C 自身体未收齐）→ [A, B]；JSON 顺序 = 文件顺序、不含 C" {
  let b = ms_atom(1000000L, b"B")
  let c = ms_atom(2000000L, b"C")
  let file = ms_file(ms_a + b + c)
  let c_start = file.length().to_int64() - c.length().to_int64()
  let (r, _) = ms_probe(file, stop_at=c_start + 4L)
  assert_eq((ms_titles(r), r.chapters.length()), (["A", "B"], 2))
  let j = r.to_json_string(indent=0)
  assert_eq(j.contains("\"C\""), false, msg=j)
  assert_true(j.find("A").unwrap().to_int() < j.find("B").unwrap().to_int())
}

///|
async test "标题内部损坏（章声明体完整）：ChapterDisplay 声明越出章体 → 登记、标题 None、起点可证；第一个 Display 坏、第二个完好 → 取第一个非空（既有口径）" {
  // Display 声明 20 实给 ChapString 3 字节，章体到此为止（章声明体完整）
  let bad_display = a_el(0x80, a_id(0x85) + a_size(20L) + b"abc")
  let atom1 = a_el(0xB6, a_el(0x91, a_u(1000000L)) + bad_display)
  let file1 = ms_file(ms_a + atom1)
  let (r1, _) = ms_probe(file1, stop_at=file1.length().to_int64())
  assert_eq((r1.chapters.length(), r1.chapters[1].title), (2, None))
  assert_eq(
    (r1.chapters[1].start.units, r1.chapters[1].start.timescale),
    (1000000L, 1000000000L),
  )
  let atom2 = a_el(
    0xB6,
    a_el(0x91, a_u(2000000L)) + bad_display + a_el(0x80, a_el(0x85, b"GOOD")),
  )
  let file2 = ms_file(ms_a + atom2)
  let (r2, _) = ms_probe(file2, stop_at=file2.length().to_int64())
  assert_eq((r2.chapters.length(), r2.chapters[1].title), (2, Some("GOOD")))
}

///|
async test "JSON：title 为 null 的章照常序列化；带 ChapterTimeEnd 的章 end 字段 = 终点；顺序与 start / end 单位正确" {
  let b = ms_atom(1000000L, b"B", tail=a_el(0x92, a_u(2500000L)))
  let bad_display = a_el(0x80, a_id(0x85) + a_size(20L) + b"abc")
  let c = a_el(0xB6, a_el(0x91, a_u(3000000L)) + bad_display)
  let file = ms_file(ms_a + b + c)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq(r.chapters.length(), 3)
  assert_eq(
    (r.chapters[1].start.units, r.chapters[1].end.unwrap().units),
    (1000000L, 2500000L),
  )
  // 只在 chapters 片段里比：整份报告里音轨的 title 也是 null，不能拿它当顺序依据
  let j = r.to_json_string(indent=0)
  let ci = j.find("\"chapters\":").unwrap().to_int()
  let cj = j[ci:].to_owned()
  assert_true(cj.contains("\"title\":null"), msg=cj)
  assert_true(
    cj.find("\"B\"").unwrap().to_int() <
    cj.find("\"title\":null").unwrap().to_int(),
    msg=cj,
  )
}

///|
async test "实回字节请求（父子夹具）：短读停在引用起点 → 恰一个请求被截短（实回 < 请求量）、实回 = stop_at − 该请求起点、没有第二次请求落在 stop_at、截短请求的起点 < stop_at ≤ 起点 + 请求量" {
  let (file, at) = ms_parent_file()
  let (_, log) = ms_probe(file, stop_at=at)
  let short = log.filter(fn(e) { e.2 < e.1 })
  assert_eq(short.length(), 1)
  let e = short[0]
  assert_eq(e.2.to_int64(), at - e.0)
  assert_true(e.0 < at && at <= e.0 + e.1.to_int64())
  assert_eq(log.filter(fn(x) { x.0 >= at }).length(), 0)
}

///|
async test "未知长度 ChapterAtom（尺寸 vint 全 1：B6 01 FF×8）：头读不出、EditionEntry 循环中断 → 该章与其后的章都不登记、A 保留（既有口径）" {
  let unk = b"\xB6\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF" +
    a_el(0x91, a_u(1000000L)) +
    a_el(0x80, a_el(0x85, b"U"))
  let after = ms_atom(2000000L, b"AFTER")
  let file = ms_file(ms_a + unk + after)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq((ms_titles(r), r.chapters.length()), (["A"], 1))
}

///|
async test "元素头坏（章声明体完整、TimeStart 之后的子元素头 00）：既有口径——有起点照登记、标题 None、其后子元素不读；A 保留" {
  let atom = a_el(
    0xB6,
    a_el(0x91, a_u(3000000L)) + b"\x00\x00\x00" + a_el(0x80, a_el(0x85, b"T")),
  )
  let file = ms_file(ms_a + atom)
  let (r, _) = ms_probe(file, stop_at=file.length().to_int64())
  assert_eq((r.chapters.length(), r.chapters[1].title), (2, None))
  assert_eq(r.chapters[1].start.units, 3000000L)
}
