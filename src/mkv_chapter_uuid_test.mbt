///|
// ChapterSegmentUUID 编号纠正（mkv_chapter_uuid1）：黑盒，公开 probe + JSON + 公开字段；编码器复用 a_*。
// RFC 9559 §5.1.7.1.4.6 ChapterSegmentUUID = 0x6E67 binary length 16（行 3211–3232）；§17.2 Medium Linking（行 4823–）：
// Ordered Chapters 通过 ChapterSegmentUUID 引用别的段的时间范围；§20.2 ChapterAtom（行 5287–）。
// 旧编号 0x63E4 在 RFC 9559 里不存在，按未知字段跳过。
// 库容错（与规范分开、不当规范样例）：等于本段 SegmentUUID 的引用违反 usage notes「MUST NOT」，库按本段登记；全 0 不引用。

///|
let cu_uid : Int32 = 0x6E67

///|
let cu_old : Int32 = 0x63E4

///|
fn cu_atom(start : Int64, title : Bytes, tail~ : Bytes = b"") -> Bytes {
  a_el(0xB6, a_el(0x91, a_u(start)) + a_el(0x80, a_el(0x85, title)) + tail)
}

///|
fn cu_chapters(atoms : Bytes) -> Bytes {
  a_el(0x1043A770, a_el(0x45B9, atoms))
}

///|
fn cu_track() -> Bytes {
  a_el(0x1654AE6B, at_track(1L, b"A_AC3", b""))
}

///|
fn cu_titles(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for c in r.chapters {
    guard c.title is Some(t) else { continue }
    out.push(t)
  }
  out
}

///|
async test "uuid 正确 16 字节外段值：结构上 r.chapters 只有同级 A、JSON 里没有 B 与其子章；子章随父不登记" {
  let ext = Bytes::make(16, b'\x7A')
  let a = cu_atom(0L, b"A")
  let child = cu_atom(2000000L, b"CHILD")
  let b = cu_atom(1000000L, b"B", tail=child + a_el(cu_uid, ext))
  let file = a_file(
    a_info(a_el(0x2AD7B1, a_u(1000000L))) + cu_track() + cu_chapters(a + b),
  )
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(file))
  assert_eq(cu_titles(r), ["A"])
  assert_eq(r.chapters.length(), 1)
  let j = r.to_json_string(indent=0)
  assert_eq(j.contains("\"title\":\"A\""), true, msg=j)
  assert_eq(j.contains("\"B\"") || j.contains("CHILD"), false, msg=j)
  // 轨照常
  assert_eq(r.tracks.length(), 1)
}

///|
async test "uuid 旧编号 0x63E4 按未知字段跳过：同样 16 字节非 0 值放在 0x63E4 下 → 章照登记（0x6E67 下不登记）" {
  let ext = Bytes::make(16, b'\x7A')
  let a = cu_atom(0L, b"A")
  let b_old = cu_atom(1000000L, b"B", tail=a_el(cu_old, ext))
  let r_old = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      a_file(
        a_info(a_el(0x2AD7B1, a_u(1000000L))) +
        cu_track() +
        cu_chapters(a + b_old),
      ),
    ),
  )
  assert_eq(cu_titles(r_old), ["A", "B"])
  let b_new = cu_atom(1000000L, b"B", tail=a_el(cu_uid, ext))
  let r_new = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      a_file(
        a_info(a_el(0x2AD7B1, a_u(1000000L))) +
        cu_track() +
        cu_chapters(a + b_new),
      ),
    ),
  )
  assert_eq(cu_titles(r_new), ["A"])
}

///|
async test "uuid 本段无引用与容错分开：没写 → 登记；全 0 → 登记；等于本段 SegmentUID（违反 RFC 写入要求）→ 库容错登记，不当规范样例" {
  let a = cu_atom(0L, b"A")
  assert_eq(
    cu_titles(
      @moodiainfo.probe(
        @moodiainfo.memory_reader(
          a_file(cu_chapters(a + cu_atom(1000000L, b"B"))),
        ),
      ),
    ),
    ["A", "B"],
  )
  let b_zero = cu_atom(
    1000000L,
    b"B",
    tail=a_el(cu_uid, Bytes::make(16, b'\x00')),
  )
  assert_eq(
    cu_titles(
      @moodiainfo.probe(
        @moodiainfo.memory_reader(a_file(cu_chapters(a + b_zero))),
      ),
    ),
    ["A", "B"],
  )
  let own = Bytes::make(16, b'\x55')
  let info = a_info(a_el(0x2AD7B1, a_u(1000000L)) + a_el(0x73A4, own))
  let b_own = cu_atom(1000000L, b"B", tail=a_el(cu_uid, own))
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      a_file(info + cu_track() + cu_chapters(a + b_own)),
    ),
  )
  assert_eq(cu_titles(r), ["A", "B"])
}
