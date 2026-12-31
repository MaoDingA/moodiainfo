///|
// Tags / Chapters 归属核查（mkv_meta_guard1）：黑盒，只用公开 probe + JSON + 公开字段；编码器复用 a_*。
// 依据 RFC 9559（只读）：§5.1.8 Tags 0x1254C367、§5.1.8.1 Tag 0x7373、§5.1.8.1.1 Targets 0x63C0（行 3381–，UID 子项
// 没写 = 0）；§5.1.7 Chapters 0x1043A770、§5.1.7.1 EditionEntry 0x45B9、§5.1.7.1.4 ChapterAtom 0xB6、
// §5.1.7.1.4.6 ChapterSegmentUUID 0x6E67 binary length 16（行 3211–；MUST NOT 是本段 SegmentUUID；Table 30）。
// 库策略（既有，不改）：Tag 归属不可证实 → 整条不收；ChapterSegmentUID 长度不是 16 / 本段 UID 未知而它非 0 → 按外部，
// 连同子章都不登记。本单只补：**写了却截断（声明 > 0、父体末尾实剩 0）不是没写**——同样按归属不可证处理。

///|
let mt_tag : Int32 = 0x7373

///|
let mt_targets : Int32 = 0x63C0

///|
let mt_track_uid : Int32 = 0x63C5

///|
fn mt_simple(name : Bytes, value : Bytes) -> Bytes {
  a_el(0x67C8, a_el(0x45A3, name) + a_el(0x4487, value))
}

///|
fn mt_tags(inner : Bytes) -> Bytes {
  a_el(0x1254C367, inner)
}

///|
fn mt_track() -> Bytes {
  a_el(0x1654AE6B, at_track(1L, b"A_AC3", b""))
}

///|
async fn mt_probe(tags : Bytes, chapters~ : Bytes = b"") -> @moodiainfo.Report {
  let file = a_file(
    a_info(a_el(0x2AD7B1, a_u(1000000L))) + mt_track() + tags + chapters,
  )
  @moodiainfo.probe(@moodiainfo.memory_reader(file))
}

///|
/// 文件级标签键列表。
fn mt_keys(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    out.push(t.key)
  }
  out
}

///|
async test "tags Targets 声明非零但末尾实剩 0（Tag 自身完整、SimpleTag 在前）→ 原底当文件级收了 NAME；按归属不可证应不收" {
  // Targets：ID 2 字节 + 声明 2 字节 + 无体，正好在 Tag 末尾
  let tag = a_el(
    mt_tag,
    mt_simple(b"NAME", b"v") + a_id(mt_targets) + a_size(2L),
  )
  let r = mt_probe(mt_tags(tag))
  assert_eq(mt_keys(r), [])
}

///|
async test "tags 其它形态对照：声明 2 实剩 1 → 不收；合法零长度 Targets → 收（全 0 = 文件级）；TrackUID=5 → 不收；TrackUID 声明 2 实剩 0 → 不收；Targets 只残 ID 无尺寸 → 不收；没有 Targets → 收" {
  let partial = a_el(
    mt_tag,
    mt_simple(b"NAME", b"v") + a_id(mt_targets) + a_size(2L) + b"\x00",
  )
  assert_eq(mt_keys(mt_probe(mt_tags(partial))), [])
  let zero_len = a_el(mt_tag, mt_simple(b"NAME", b"v") + a_el(mt_targets, b""))
  assert_eq(mt_keys(mt_probe(mt_tags(zero_len))), ["NAME"])
  let uid5 = a_el(
    mt_tag,
    mt_simple(b"NAME", b"v") + a_el(mt_targets, a_el(mt_track_uid, b"\x05")),
  )
  assert_eq(mt_keys(mt_probe(mt_tags(uid5))), [])
  let uid_cut = a_el(
    mt_tag,
    mt_simple(b"NAME", b"v") + a_el(mt_targets, a_id(mt_track_uid) + a_size(2L)),
  )
  assert_eq(mt_keys(mt_probe(mt_tags(uid_cut))), [])
  let hdr_only = a_el(mt_tag, mt_simple(b"NAME", b"v") + a_id(mt_targets))
  assert_eq(mt_keys(mt_probe(mt_tags(hdr_only))), [])
  let none = a_el(mt_tag, mt_simple(b"NAME", b"v"))
  assert_eq(mt_keys(mt_probe(mt_tags(none))), ["NAME"])
}

///|
async test "tags 完整前项不丢、其它同级标签不丢：Tag1 完整文件级 KEY1、Tag2 坏（Targets 声明非零实剩 0）KEY2、Tag3 完整 KEY3 → 收 KEY1、KEY3；JSON 同" {
  let t1 = a_el(mt_tag, mt_simple(b"KEY1", b"1"))
  let t2 = a_el(
    mt_tag,
    mt_simple(b"KEY2", b"2") + a_id(mt_targets) + a_size(2L),
  )
  let t3 = a_el(mt_tag, mt_simple(b"KEY3", b"3"))
  let r = mt_probe(mt_tags(t1 + t2 + t3))
  assert_eq(mt_keys(r), ["KEY1", "KEY3"])
  let j = r.to_json_string(indent=0)
  assert_eq(j.contains("KEY2"), false, msg=j)
}

///|
let mt_chapter_atom : Int32 = 0xB6

///|
/// RFC 9559 §5.1.7.1.4.6 的 ChapterSegmentUUID ID（行 3213 与登记表行 6945 都是 0x6E67）。
let mt_seg_uid : Int32 = 0x6E67

///|
/// 一个 ChapterAtom：起点 ns + 标题，可选追加原始体（放末尾）。
fn mt_atom(start : Int64, title : Bytes, tail~ : Bytes = b"") -> Bytes {
  a_el(
    mt_chapter_atom,
    a_el(0x91, a_u(start)) + a_el(0x80, a_el(0x85, title)) + tail,
  )
}

///|
fn mt_chapters(atoms : Bytes) -> Bytes {
  a_el(0x1043A770, a_el(0x45B9, atoms))
}

///|
/// 章节标题列表。
fn mt_titles(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for c in r.chapters {
    guard c.title is Some(t) else { continue }
    out.push(t)
  }
  out
}

// ---------- 章节归属（RFC 9559 §5.1.7.1.4.6 ChapterSegmentUUID = 0x6E67；mkv_chapter_uuid1 已纠正编号） ----------
// 历史：mkv_meta_guard1 时代码常量是 0x63E4（RFC 里不存在），这四条当时按现行为断言并标【登记缺口】；
// 口径裁定后恢复成独立手排 6E 67 的正确期望。旧编号 0x63E4 按未知字段跳过的证明见 mkv_meta_guard_wbtest /
// mkv_chapter_uuid_wbtest。

///|
async test "chapters ChapterSegmentUUID(6E 67) 声明 16 但 ChapterAtom 末尾实剩 0 → 归属不可证：B 不登记；同级完整的 A 照留" {
  let a = mt_atom(0L, b"A")
  let b = mt_atom(1000000L, b"B", tail=a_id(mt_seg_uid) + a_size(16L))
  let r = mt_probe(b"", chapters=mt_chapters(a + b))
  assert_eq(mt_titles(r), ["A"])
}

///|
async test "chapters ChapterSegmentUUID(6E 67) 声明 16 实剩 10（体内截断）→ 归属不可证：B 不登记" {
  let a = mt_atom(0L, b"A")
  let b = mt_atom(
    1000000L,
    b"B",
    tail=a_id(mt_seg_uid) + a_size(16L) + Bytes::make(10, b'\x11'),
  )
  let r = mt_probe(b"", chapters=mt_chapters(a + b))
  assert_eq(mt_titles(r), ["A"])
}

///|
async test "chapters 对照：完整 16 字节非 0 外段引用 → 不登记；全 0 → 登记；没写 → 登记；等于本段 SegmentUID → 登记（库容错，不当规范样例）" {
  let ext = Bytes::make(16, b'\x22')
  let a = mt_atom(0L, b"A")
  let b_ext = mt_atom(1000000L, b"B", tail=a_el(mt_seg_uid, ext))
  assert_eq(mt_titles(mt_probe(b"", chapters=mt_chapters(a + b_ext))), ["A"])
  let b_zero = mt_atom(
    1000000L,
    b"B",
    tail=a_el(mt_seg_uid, Bytes::make(16, b'\x00')),
  )
  assert_eq(mt_titles(mt_probe(b"", chapters=mt_chapters(a + b_zero))), [
    "A", "B",
  ])
  assert_eq(mt_titles(mt_probe(b"", chapters=mt_chapters(a))), ["A"])
  // 容错政策（与规范分开）：等于本段 SegmentUID 的引用违反 §5.1.7.1.4.6 usage notes（MUST NOT 是本段），
  // 库按本段登记；这不是有效规范样例
  let own = Bytes::make(16, b'\x33')
  let info = a_info(a_el(0x2AD7B1, a_u(1000000L)) + a_el(0x73A4, own))
  let file = a_file(
    info +
    mt_track() +
    mt_chapters(
      mt_atom(0L, b"A") + mt_atom(1000000L, b"B", tail=a_el(mt_seg_uid, own)),
    ),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(mt_titles(r), ["A", "B"])
}

///|
async test "chapters 父章尾部截断外段引用 → 父与子章都不登记；同级完整章照留；不因一个坏项清空全体" {
  let child = mt_atom(2000000L, b"CHILD")
  let parent = mt_atom(
    1000000L,
    b"PARENT",
    tail=child + a_id(mt_seg_uid) + a_size(16L),
  )
  let sibling = mt_atom(3000000L, b"SIB")
  let r = mt_probe(b"", chapters=mt_chapters(sibling + parent))
  assert_eq(mt_titles(r), ["SIB"])
}

///|
async test "tags / chapters 重复与顺序：两条同名 SimpleTag 都留、按文件顺序；章节按开始时间排" {
  let tag = a_el(mt_tag, mt_simple(b"K", b"1") + mt_simple(b"K", b"2"))
  let r = mt_probe(mt_tags(tag))
  assert_eq((r.tags.length(), r.tags[0].value, r.tags[1].value), (2, "1", "2"))
  let ch = mt_chapters(mt_atom(3000000L, b"late") + mt_atom(1000000L, b"early"))
  let rc = mt_probe(b"", chapters=ch)
  assert_eq(mt_titles(rc), ["early", "late"])
}
