///|
// tags_test.mbt — 统一标签解析的黑盒测试（纯同步，四目标含 wasm-gc 全跑；纯内存合成 + ffmpeg 造的真实样本 hex 快照，不读写磁盘）。
// 每种格式：正常完整解析 + 截断 / 坏魔数 / 坏 syncsafe / 超上限 / 非法编码 / 零长度 / 尾部垃圾反例；JSON 用 @json.parse 验良构。

///|
/// 十六进制文本 → Bytes（夹具用）
fn tgx_hex(s : String) -> Bytes {
  let out : Array[Byte] = []
  let clean = s.replace_all(old=" ", new="")
  let mut i = 0
  while i + 1 < clean.length() {
    let hi = tgx_nib(clean[i].to_int())
    let lo = tgx_nib(clean[i + 1].to_int())
    out.push(((hi << 4) | lo).to_byte())
    i += 2
  }
  Bytes::from_array(out)
}

///|
fn tgx_nib(c : Int32) -> Int32 {
  if c >= 0x30 && c <= 0x39 {
    c - 0x30
  } else if c >= 0x61 && c <= 0x66 {
    c - 0x61 + 10
  } else {
    c - 0x41 + 10
  }
}

///|
fn tgx_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
fn tgx_le16(v : Int64) -> Bytes {
  Bytes::from_array([(v & 0xFF).to_byte(), ((v >> 8) & 0xFF).to_byte()])
}

///|
fn tgx_be24(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    (v & 0xFF).to_byte(),
  ])
}

///|
fn tgx_le32b(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFF).to_byte(),
    ((v >> 8) & 0xFF).to_byte(),
    ((v >> 16) & 0xFF).to_byte(),
    ((v >> 24) & 0xFF).to_byte(),
  ])
}

///|
fn tgx_syncsafe(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 21) & 0x7F).to_byte(),
    ((v >> 14) & 0x7F).to_byte(),
    ((v >> 7) & 0x7F).to_byte(),
    (v & 0x7F).to_byte(),
  ])
}

///|
fn tgx_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for c in s {
    out.push((c.to_int() & 0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
fn tgx_pad(s : String, n : Int32) -> Bytes {
  tgx_bytes(s) + Bytes::make(n - s.length(), 0)
}

///|
fn tgx_keys(b : @tags.TagBlock?) -> Array[String] {
  match b {
    None => []
    Some(blk) => blk.entries.map(fn(e) { e.key })
  }
}

///|
fn tgx_get(b : @tags.TagBlock?, key : String) -> String? {
  match b {
    None => None
    Some(blk) => {
      for e in blk.entries {
        if e.key == key {
          return Some(e.value)
        }
      }
      None
    }
  }
}

// ---------- ID3v1 ----------

///|
fn tgx_id3v1(
  title~ : String = "Song",
  artist~ : String = "Singer",
  album~ : String = "Disc",
  year~ : String = "2001",
  comment~ : String = "Note",
  track~ : Int32 = -1,
  genre~ : Int32 = 17,
) -> Bytes {
  let body = tgx_pad(title, 30) +
    tgx_pad(artist, 30) +
    tgx_pad(album, 30) +
    tgx_bytes(year) +
    (if track >= 0 {
      tgx_pad(comment, 28) + Bytes::from_array([0, track.to_byte()])
    } else {
      tgx_pad(comment, 30)
    }) +
    Bytes::from_array([genre.to_byte()])
  b"TAG" + body
}

///|
test "id3v1: full fields, genre names from the 148-entry table, empty fields omitted" {
  let b = @tags.parse_id3v1(tgx_id3v1())
  assert_eq(b.map(fn(x) { x.kind }), Some("id3v1"))
  assert_eq(tgx_get(b, "TITLE"), Some("Song"))
  assert_eq(tgx_get(b, "ARTIST"), Some("Singer"))
  assert_eq(tgx_get(b, "ALBUM"), Some("Disc"))
  assert_eq(tgx_get(b, "YEAR"), Some("2001"))
  assert_eq(tgx_get(b, "COMMENT"), Some("Note"))
  assert_eq(tgx_get(b, "GENRE"), Some("Rock"))
  // v1：没有曲目号
  assert_eq(tgx_get(b, "TRACK"), None)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.version, 1)
  assert_eq(blk.size, 128L)
  assert_false(blk.truncated)
  assert_eq(blk.stop_reason, None)
  // v1.1：曲目号 + 注释截到 28
  let b11 = @tags.parse_id3v1(tgx_id3v1(track=7, genre=0))
  assert_eq(tgx_get(b11, "TRACK"), Some("7"))
  assert_eq(tgx_get(b11, "GENRE"), Some("Blues"))
  guard b11 is Some(blk11) else { fail("应解析") }
  assert_eq(blk11.version, 11)
  // 空字段不收
  let be = @tags.parse_id3v1(
    tgx_id3v1(title="", artist="", album="", year="", comment="", genre=255),
  )
  assert_eq(tgx_keys(be), [])
  // genre 表端点：147 Synthpop、80 Folk、79 Musical、148 → 不收
  assert_eq(@tags.id3v1_genre_name(147), Some("Synthpop"))
  assert_eq(@tags.id3v1_genre_name(80), Some("Folk"))
  assert_eq(@tags.id3v1_genre_name(81), Some("Folk-Rock"))
  assert_eq(@tags.id3v1_genre_name(79), Some("Hard Rock"))
  assert_eq(@tags.id3v1_genre_name(78), Some("Rock & Roll"))
  assert_eq(@tags.id3v1_genre_name(77), Some("Musical"))
  assert_eq(@tags.id3v1_genre_name(0), Some("Blues"))
  assert_eq(@tags.id3v1_genre_name(148), None)
  assert_eq(@tags.id3v1_genre_name(255), None)
  assert_eq(@tags.id3v1_genre_name(-1), None)
  assert_eq(
    tgx_get(@tags.parse_id3v1(tgx_id3v1(genre=147)), "GENRE"),
    Some("Synthpop"),
  )
  // 表与 FFmpeg 逐条一致（抽几处易错位）
  assert_eq(@tags.id3v1_genre_name(1), Some("Classic Rock"))
  assert_eq(@tags.id3v1_genre_name(17), Some("Rock"))
  assert_eq(@tags.id3v1_genre_name(40), Some("AlternRock"))
  assert_eq(@tags.id3v1_genre_name(76), Some("Retro"))
  assert_eq(@tags.id3v1_genre_name(52), Some("Electronic"))
  assert_eq(@tags.id3v1_genre_name(75), Some("Polka"))
  assert_eq(@tags.id3v1_genre_name(141), Some("Christian Rock"))
  assert_eq(@tags.id3v1_genre_name(81), Some("Folk-Rock"))
  assert_eq(@tags.id3v1_genre_name(132), Some("BritPop"))
  assert_eq(@tags.id3v1_genre_name(133), Some("Negerpunk"))
  assert_eq(@tags.id3v1_genre_name(146), Some("Jpop"))
}

///|
test "id3v1: bad magic / short / trailing garbage → None or ignored" {
  assert_true(@tags.parse_id3v1(b"TAG" + Bytes::make(100, 0)) is None)
  assert_true(@tags.parse_id3v1(b"TA" + Bytes::make(126, 0)) is None)
  assert_true(@tags.parse_id3v1(b"tag" + tgx_id3v1()[3:].to_owned()) is None)
  assert_true(@tags.parse_id3v1(Bytes::make(128, 0)) is None)
  // 超过 128：只看前 128
  let b = @tags.parse_id3v1(tgx_id3v1() + b"garbage")
  assert_eq(tgx_get(b, "TITLE"), Some("Song"))
  // Latin-1 高位字节按码点解码
  let hi = b"TAG" +
    tgx_bytes("\u{E9}\u{E8}") +
    Bytes::make(28, 0) +
    Bytes::make(95, 0) +
    Bytes::from_array([0xFF])
  assert_eq(tgx_get(@tags.parse_id3v1(hi), "TITLE"), Some("\u{E9}\u{E8}"))
}

// ---------- ID3v2 ----------

///|
fn tgx_id3v2_header(major~ : Int32, flags~ : Int32, size~ : Int64) -> Bytes {
  b"ID3" +
  Bytes::from_array([major.to_byte(), 0, flags.to_byte()]) +
  tgx_syncsafe(size)
}

///|
fn tgx_frame_v3(id : String, body : Bytes) -> Bytes {
  tgx_bytes(id) + tgx_be32(body.length().to_int64()) + b"\x00\x00" + body
}

///|
fn tgx_frame_v4(id : String, body : Bytes) -> Bytes {
  tgx_bytes(id) + tgx_syncsafe(body.length().to_int64()) + b"\x00\x00" + body
}

///|
fn tgx_frame_v2(id : String, body : Bytes) -> Bytes {
  tgx_bytes(id) + tgx_be24(body.length().to_int64()) + body
}

///|
fn tgx_wrap_v3(body : Bytes, flags~ : Int32 = 0) -> Bytes {
  let padded = body + Bytes::make(16, 0)
  tgx_id3v2_header(major=3, flags~, size=padded.length().to_int64()) + padded
}

///|
test "id3v2.3: text frames, COMM, TXXX, padding stop, ISO-8859-1 / UTF-16 BOM / UTF-8 encodings" {
  let tit2 = tgx_frame_v3("TIT2", b"\x00Title33")
  let tpe1 = tgx_frame_v3(
    "TPE1",
    b"\x01\xFF\xFE" + tgx_le16(0x41) + tgx_le16(0xE9) + tgx_le16(0),
  )
  let talb = tgx_frame_v3(
    "TALB",
    b"\x03" + tgx_bytes("Al\u{C3}\u{B9}m") + b"\x00",
  )
  let tcom = tgx_frame_v3("TCOM", b"\x02\x00\x41\x00\x42\x00\x00")
  let comm = tgx_frame_v3("COMM", b"\x00eng" + b"desc\x00" + b"hello")
  let txxx = tgx_frame_v3("TXXX", b"\x00MyDesc\x00" + b"val")
  let apic = tgx_frame_v3(
    "APIC",
    b"\x00image/jpeg\x00\x03cover\x00" + Bytes::make(8, 1),
  )
  let tag = tgx_wrap_v3(tit2 + tpe1 + talb + tcom + comm + txxx + apic)
  let b = @tags.parse_id3v2(tag)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.kind, "id3v2.3")
  assert_eq(blk.version, 3)
  assert_eq(blk.size, tag.length().to_int64())
  assert_eq(tgx_get(b, "TIT2"), Some("Title33"))
  assert_eq(tgx_get(b, "TPE1"), Some("A\u{E9}"))
  assert_eq(tgx_get(b, "TALB"), Some("Al\u{F9}m"))
  assert_eq(tgx_get(b, "TCOM"), Some("AB"))
  assert_eq(tgx_get(b, "COMM:eng:desc"), Some("hello"))
  assert_eq(tgx_get(b, "TXXX:MyDesc"), Some("val"))
  assert_eq(blk.skipped, 1)
  assert_false(blk.truncated)
  assert_eq(blk.entries.length(), 6)
  // COMM 无描述
  let comm2 = tgx_wrap_v3(tgx_frame_v3("COMM", b"\x00ger\x00" + b"plain"))
  assert_eq(tgx_get(@tags.parse_id3v2(comm2), "COMM:ger"), Some("plain"))
  // USLT
  let uslt = tgx_wrap_v3(tgx_frame_v3("USLT", b"\x00engLyrics\x00" + b"la la"))
  assert_eq(tgx_get(@tags.parse_id3v2(uslt), "USLT:eng:Lyrics"), Some("la la"))
  // v2.2 ULT 键保留原文
  let ult = tgx_id3v2_header(major=2, flags=0, size=0) // 占位
  ignore(ult)
  let ult22 = tgx_frame_v2("ULT", b"\x00eng" + b"L\x00" + b"u22") +
    Bytes::make(6, 0)
  let ult_tag = tgx_id3v2_header(
      major=2,
      flags=0,
      size=ult22.length().to_int64(),
    ) +
    ult22
  assert_eq(tgx_get(@tags.parse_id3v2(ult_tag), "ULT:eng:L"), Some("u22"))
}

///|
test "id3v2.4: multi-value split, frame data-length indicator, frame-level unsync, syncsafe sizes" {
  // TPE1 多值 A\0B\0C → 三条
  let tpe1 = tgx_frame_v4("TPE1", b"\x00A\x00B\x00C")
  // TDRC 帧级数据长度指示：4 字节长度前缀
  let tdrc_body = tgx_be32(4) + b"\x002001"
  let tdrc = Bytes::from_array([0x54, 0x44, 0x52, 0x43]) +
    tgx_syncsafe(tdrc_body.length().to_int64()) +
    b"\x00\x01" +
    tdrc_body
  // TIT2 帧级反同步：体里 FF 00 代表 FF
  let tit2_body = b"\x00" + Bytes::from_array([0xFF, 0x00, 0x41])
  let tit2 = Bytes::from_array([0x54, 0x49, 0x54, 0x32]) +
    tgx_syncsafe(tit2_body.length().to_int64()) +
    b"\x00\x02" +
    tit2_body
  let body = tpe1 + tdrc + tit2 + Bytes::make(8, 0)
  let tag = tgx_id3v2_header(major=4, flags=0, size=body.length().to_int64()) +
    body
  let b = @tags.parse_id3v2(tag)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.kind, "id3v2.4")
  assert_eq(blk.entries.length(), 5)
  assert_eq(blk.entries[0].value, "A")
  assert_eq(blk.entries[1].value, "B")
  assert_eq(blk.entries[2].value, "C")
  assert_eq(tgx_get(b, "TDRC"), Some("2001"))
  assert_eq(tgx_get(b, "TIT2"), Some("\u{FF}A"))
  // v2.4 坏 syncsafe（字节 > 0x7F）→ invalid
  // 头声明 18 字节体且字节齐全，帧 size 的 syncsafe 非法 → invalid
  let bad = tgx_id3v2_header(major=4, flags=0, size=18) +
    b"TIT2" +
    b"\xFF\x00\x00\x00" +
    b"\x00\x00" +
    b"\x00x" +
    Bytes::make(6, 0)
  let bb = @tags.parse_id3v2(bad)
  assert_true(bb is Some(_))
  guard bb is Some(blk2) else { fail("") }
  assert_true(blk2.truncated)
  assert_eq(blk2.stop_reason, Some("invalid"))
}

///|
test "id3v2.3: global unsync and extended header; v2.2 compression flag → None; bad header → None" {
  // 全局反同步：体里 FF 00 代表 FF
  let tit2 = tgx_frame_v3(
    "TIT2",
    b"\x00" + Bytes::from_array([0xFF, 0x00, 0x42]),
  )
  let unsynced = tgx_wrap_v3(tit2, flags=0x80)
  assert_eq(tgx_get(@tags.parse_id3v2(unsynced), "TIT2"), Some("\u{FF}B"))
  // 扩展头：长度 6（不含自身）+ 6 字节
  let ext = tgx_be32(6) + Bytes::make(6, 0xAB)
  let body = ext + tgx_frame_v3("TIT2", b"\x00AfterExt") + Bytes::make(4, 0)
  let with_ext = tgx_id3v2_header(
      major=3,
      flags=0x40,
      size=body.length().to_int64(),
    ) +
    body
  assert_eq(tgx_get(@tags.parse_id3v2(with_ext), "TIT2"), Some("AfterExt"))
  // v2.4 扩展头：长度 syncsafe 且含自身
  let ext4 = tgx_syncsafe(10) + Bytes::make(6, 0xCD)
  let body4 = ext4 + tgx_frame_v4("TIT2", b"\x00V4Ext") + Bytes::make(4, 0)
  let with_ext4 = tgx_id3v2_header(
      major=4,
      flags=0x40,
      size=body4.length().to_int64(),
    ) +
    body4
  assert_eq(tgx_get(@tags.parse_id3v2(with_ext4), "TIT2"), Some("V4Ext"))
  // 扩展头长度越过体 → invalid
  let bad_ext = tgx_id3v2_header(major=3, flags=0x40, size=8) +
    tgx_be32(100) +
    Bytes::make(4, 0)
  let bx = @tags.parse_id3v2(bad_ext)
  guard bx is Some(blk) else { fail("") }
  assert_eq(blk.stop_reason, Some("invalid"))
  // v2.2 压缩标志 → None
  assert_true(
    @tags.parse_id3v2(
      tgx_id3v2_header(major=2, flags=0x40, size=10) + Bytes::make(10, 0),
    )
    is None,
  )
  // 坏魔数 / 版本 / size
  assert_true(
    @tags.parse_id3v2(
      b"ID2" +
      tgx_id3v2_header(major=3, flags=0, size=10)[3:].to_owned() +
      Bytes::make(10, 0),
    )
    is None,
  )
  assert_true(
    @tags.parse_id3v2(
      tgx_id3v2_header(major=5, flags=0, size=10) + Bytes::make(10, 0),
    )
    is None,
  )
  // 只有头没有体：声明 10 字节体不在文件里 → 如实标 truncated_input
  let head_only = @tags.parse_id3v2(tgx_id3v2_header(major=3, flags=0, size=10))
  guard head_only is Some(blk_h) else { fail("头本身合法，应返回块") }
  assert_eq(blk_h.size, 10L)
  assert_eq(blk_h.stop_reason, Some("truncated_input"))
  assert_true(@tags.parse_id3v2(Bytes::make(9, 0)) is None)
  // size 字节 > 0x7F → None
  assert_true(
    @tags.parse_id3v2(b"ID3\x03\x00\x00\x00\x00\x00\xFF" + Bytes::make(20, 0))
    is None,
  )
}

///|
test "id3v2.2: 3-byte frame IDs (TT2 / TP1 / TAL / COM), 3-byte sizes; padding" {
  let tt2 = tgx_frame_v2("TT2", b"\x00Title22")
  let tp1 = tgx_frame_v2("TP1", b"\x00Artist22")
  let tal = tgx_frame_v2("TAL", b"\x00Album22")
  let com = tgx_frame_v2("COM", b"\x00eng" + b"d\x00" + b"c22")
  let body = tt2 + tp1 + tal + com + Bytes::make(10, 0)
  let tag = tgx_id3v2_header(major=2, flags=0, size=body.length().to_int64()) +
    body
  let b = @tags.parse_id3v2(tag)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.kind, "id3v2.2")
  assert_eq(blk.version, 2)
  assert_eq(tgx_get(b, "TT2"), Some("Title22"))
  assert_eq(tgx_get(b, "TP1"), Some("Artist22"))
  assert_eq(tgx_get(b, "TAL"), Some("Album22"))
  assert_eq(tgx_get(b, "COM:eng:d"), Some("c22"))
  assert_eq(tgx_keys(b), ["TT2", "TP1", "TAL", "COM:eng:d"])
  assert_false(blk.truncated)
}

///|
test "id3v2: truncated tag body → truncated_input with partial entries; bad BOM / invalid UTF-8 / bad encoding byte → skipped" {
  let tit2 = tgx_frame_v3("TIT2", b"\x00First")
  let tpe1 = tgx_frame_v3("TPE1", b"\x00Sec")
  let full = tgx_wrap_v3(tit2 + tpe1)
  // 截掉后半个帧：第一条仍解析出
  let cut = full[0:10 + tit2.length() + 6].to_owned()
  let b = @tags.parse_id3v2(cut)
  guard b is Some(blk) else { fail("") }
  assert_eq(tgx_get(b, "TIT2"), Some("First"))
  assert_true(blk.truncated)
  assert_eq(blk.stop_reason, Some("truncated_input"))
  // 坏 BOM（FE FE）→ skipped
  let badbom = tgx_wrap_v3(
    tgx_frame_v3("TIT2", b"\x01\xFE\xFE" + Bytes::make(4, 0)),
  )
  guard @tags.parse_id3v2(badbom) is Some(bb) else { fail("") }
  assert_eq(bb.entries.length(), 0)
  assert_eq(bb.skipped, 1)
  // 非法 UTF-8 → skipped
  let badutf = tgx_wrap_v3(
    tgx_frame_v3("TIT2", b"\x03" + Bytes::from_array([0xC3, 0x28]) + b"\x00"),
  )
  guard @tags.parse_id3v2(badutf) is Some(bu) else { fail("") }
  assert_eq(bu.entries.length(), 0)
  assert_eq(bu.skipped, 1)
  // 非法编码字节 4 → skipped
  let badenc = tgx_wrap_v3(tgx_frame_v3("TIT2", b"\x04x"))
  guard @tags.parse_id3v2(badenc) is Some(be) else { fail("") }
  assert_eq(be.entries.length(), 0)
  assert_eq(be.skipped, 1)
  // 零长度文本值不收
  let empty = tgx_wrap_v3(tgx_frame_v3("TIT2", b"\x00"))
  assert_eq(tgx_keys(@tags.parse_id3v2(empty)), [])
}

// ---------- APEv2 ----------

///|
fn tgx_ape_item(key : String, value : Bytes, flags~ : Int64 = 0L) -> Bytes {
  tgx_le32b(value.length().to_int64()) +
  tgx_le32b(flags) +
  tgx_bytes(key) +
  b"\x00" +
  value
}

///|
fn tgx_ape_wrap(
  items : Bytes,
  flags~ : Int64 = 0L,
  version~ : Int64 = 2000L,
  with_header~ : Bool = false,
) -> Bytes {
  let items_size = items.length().to_int64() + 32L
  let count = tgx_ape_count(items)
  let footer = b"APETAGEX" +
    tgx_le32b(version) +
    tgx_le32b(items_size) +
    tgx_le32b(count) +
    tgx_le32b(flags) +
    Bytes::make(8, 0)
  (if with_header { footer } else { b"" }) + items + footer
}

///|
fn tgx_ape_count(items : Bytes) -> Int64 {
  let mut n = 0L
  let mut p = 0
  while p + 8 <= items.length() {
    let vsize = items[p].to_int64() |
      (items[p + 1].to_int64() << 8) |
      (items[p + 2].to_int64() << 16) |
      (items[p + 3].to_int64() << 24)
    p += 8
    while p < items.length() && items[p] != 0 {
      p += 1
    }
    p += 1 + vsize.to_int()
    n += 1
  }
  n
}

///|
test "apev2: text and binary items, footer with header, version 2000 / 1000, empty value" {
  let items = tgx_ape_item("Title", tgx_bytes("ApeTitle")) +
    tgx_ape_item("Artist", tgx_bytes("ApeArtist")) +
    tgx_ape_item(
      "Cover Art (Front)",
      b"cover.jpg\x00" + Bytes::make(8, 1),
      flags=0x2L,
    ) +
    tgx_ape_item("Empty", b"")
  // 无页头
  let tail = tgx_ape_wrap(items)
  let b = @tags.parse_apev2(tail)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.kind, "apev2")
  assert_eq(blk.version, 2000)
  assert_eq(blk.size, tail.length().to_int64())
  assert_eq(blk.offset, 0L)
  assert_eq(tgx_get(b, "Title"), Some("ApeTitle"))
  assert_eq(tgx_get(b, "Artist"), Some("ApeArtist"))
  // 二进制项：binary=true、value 是字节数
  let cover = blk.entries[2]
  assert_eq(cover.key, "Cover Art (Front)")
  assert_true(cover.binary)
  assert_eq(cover.value, "18")
  // 空值照收（事实）
  assert_eq(blk.entries[3].key, "Empty")
  assert_eq(blk.entries[3].value, "")
  assert_false(blk.truncated)
  assert_eq(blk.skipped, 0)
  // 含页头（flags bit31）
  let with_h = tgx_ape_wrap(items, flags=1L << 31, with_header=true)
  let bh = @tags.parse_apev2(with_h)
  guard bh is Some(blkh) else { fail("") }
  assert_eq(tgx_get(bh, "Title"), Some("ApeTitle"))
  assert_eq(blkh.offset, 0L)
  assert_eq(blkh.size, with_h.length().to_int64())
  assert_eq((blkh.flags >> 31) & 1L, 1L)
  // version 1000
  let v1000 = tgx_ape_wrap(items, version=1000L)
  guard @tags.parse_apev2(v1000) is Some(b1000) else { fail("") }
  assert_eq(b1000.version, 1000)
  // 前面有音频字节：offset 非零
  let with_audio = Bytes::make(100, 0x5A) + tail
  let ba = @tags.parse_apev2(with_audio)
  guard ba is Some(blka) else { fail("") }
  assert_eq(blka.offset, 100L)
}

///|
test "apev2: bad magic / version 3000 / footer marked as header / oversize / truncated item / bad key → None or truncated" {
  let items = tgx_ape_item("Title", tgx_bytes("x"))
  let tail = tgx_ape_wrap(items)
  assert_true(@tags.parse_apev2(Bytes::make(31, 0)) is None)
  assert_true(@tags.parse_apev2(Bytes::make(32, 0)) is None)
  // 页脚位置的魔数坏了 → None（前面加垃圾不影响识别，所以要在页脚处破坏）
  let bad_magic = tail[0:tail.length() - 32].to_owned() +
    b"APETAGFX" +
    tail[tail.length() - 24:].to_owned()
  assert_true(@tags.parse_apev2(bad_magic) is None)
  // version 3000
  let v3000 = tail[0:tail.length() - 24].to_owned() +
    tgx_le32b(3000) +
    tail[tail.length() - 20:].to_owned()
  assert_true(@tags.parse_apev2(v3000) is None)
  // 页脚标成页头
  let fh = tail[0:tail.length() - 12].to_owned() +
    tgx_le32b(1L << 29) +
    tail[tail.length() - 8:].to_owned()
  assert_true(@tags.parse_apev2(fh) is None)
  // size 超 16 MiB
  let big = tail[0:tail.length() - 20].to_owned() +
    tgx_le32b(0x2000000L) +
    tail[tail.length() - 16:].to_owned()
  assert_true(@tags.parse_apev2(big) is None)
  // 项数超 65536
  let many = tail[0:tail.length() - 16].to_owned() +
    tgx_le32b(70000) +
    tail[tail.length() - 12:].to_owned()
  assert_true(@tags.parse_apev2(many) is None)
  // 项体越过项区 → truncated_input
  let bad_item = tgx_le32b(100) + tgx_le32b(0) + b"K\x00" + b"v"
  let t2 = tgx_ape_wrap(bad_item)
  let bt = @tags.parse_apev2(t2)
  guard bt is Some(blk) else { fail("") }
  assert_true(blk.truncated)
  assert_eq(blk.stop_reason, Some("truncated_input"))
  // 键含非法字符 → invalid
  let bad_key = tgx_le32b(1) + tgx_le32b(0) + b"K\x01y\x00" + b"v"
  let bk = @tags.parse_apev2(tgx_ape_wrap(bad_key))
  guard bk is Some(blkk) else { fail("") }
  assert_eq(blkk.stop_reason, Some("invalid"))
  // 非法 UTF-8 文本项 → skipped
  let bad_utf = tgx_ape_item("K", Bytes::from_array([0xC3, 0x28]))
  let bu = @tags.parse_apev2(tgx_ape_wrap(bad_utf))
  guard bu is Some(blku) else { fail("") }
  assert_eq(blku.skipped, 1)
  assert_eq(blku.entries.length(), 0)
}

// ---------- Lyrics3 ----------

///|
fn tgx_lyr_field(id : String, text : String) -> Bytes {
  let body = tgx_bytes(text)
  let n = body.length()
  tgx_bytes(id) + tgx_bytes(n.to_string().pad_start(5, '0')) + body
}

///|
fn tgx_lyrics3_wrap(fields : Bytes, with_v1~ : Bool = false) -> Bytes {
  let inner = b"LYRICSBEGIN" + fields + b"LYRICS200"
  let size = inner.length().to_string().pad_start(6, '0')
  let tag = inner + tgx_bytes(size)
  if with_v1 {
    tag + tgx_id3v1()
  } else {
    tag
  }
}

///|
test "lyrics3v2: fields, size footer, ID3v1 after it; v1 fallback; bad size / start → None" {
  let fields = tgx_lyr_field("IND", "yesyes") +
    tgx_lyr_field("AUT", "Writer") +
    tgx_lyr_field("ETT", "ExtTitle") +
    tgx_lyr_field("LYR", "[00:01.00]Line one\n[00:02.00]Line two\n") +
    tgx_lyr_field("ZZZ", "unknown id kept")
  let tail = Bytes::make(50, 0x5A) + tgx_lyrics3_wrap(fields, with_v1=true)
  let b = @tags.parse_lyrics3(tail)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.kind, "lyrics3v2")
  assert_eq(blk.version, 2)
  assert_eq(tgx_get(b, "AUT"), Some("Writer"))
  assert_eq(tgx_get(b, "ETT"), Some("ExtTitle"))
  assert_eq(tgx_get(b, "IND"), Some("yesyes"))
  assert_eq(tgx_get(b, "ZZZ"), Some("unknown id kept"))
  assert_eq(tgx_get(b, "LYR"), Some("[00:01.00]Line one\n[00:02.00]Line two\n"))
  assert_eq(blk.offset, 50L)
  assert_eq(blk.size, (tail.length() - 50 - 128).to_int64())
  assert_false(blk.truncated)
  // 无 ID3v1
  let b2 = @tags.parse_lyrics3(tgx_lyrics3_wrap(fields))
  assert_eq(tgx_get(b2, "AUT"), Some("Writer"))
  // 坏 size（非数字）
  let inner = b"LYRICSBEGIN" + tgx_lyr_field("AUT", "x") + b"LYRICS200"
  assert_true(@tags.parse_lyrics3(inner + b"0000x1") is None)
  // size 指向的不是 LYRICSBEGIN
  let bad = b"LYRICSBEGIN" +
    tgx_lyr_field("AUT", "x") +
    b"LYRICS200" +
    b"000099"
  assert_true(@tags.parse_lyrics3(bad) is None)
  // 字段长度越过块 → truncated_input
  let badf = b"LYRICSBEGIN" + b"AUT" + b"00050" + b"short" + b"LYRICS200"
  let badf_tag = badf + tgx_bytes(badf.length().to_string().pad_start(6, '0'))
  let bf = @tags.parse_lyrics3(badf_tag)
  guard bf is Some(blkf) else { fail("") }
  assert_true(blkf.truncated)
  // 字段数超 4096 → limit
  let one = tgx_lyr_field("INF", "x")
  let mut many = b""
  for _ in 0..<4100 {
    many = many + one
  }
  let many_inner = b"LYRICSBEGIN" + many + b"LYRICS200"
  let many_tag = many_inner +
    tgx_bytes(many_inner.length().to_string().pad_start(6, '0'))
  let bm = @tags.parse_lyrics3(many_tag)
  guard bm is Some(blkm) else { fail("") }
  assert_eq(blkm.stop_reason, Some("limit"))
  assert_eq(blkm.entries.length(), 4096)
  // v1：LYRICSBEGIN + 文本 + LYRICSEND
  let v1 = Bytes::make(20, 0x5A) +
    b"LYRICSBEGIN" +
    b"[00:01]v1 text" +
    b"LYRICSEND"
  let bv = @tags.parse_lyrics3(v1)
  guard bv is Some(blkv) else { fail("") }
  assert_eq(blkv.kind, "lyrics3v1")
  assert_eq(tgx_get(bv, "LYRICS"), Some("[00:01]v1 text"))
  // 什么都没有
  assert_true(@tags.parse_lyrics3(Bytes::make(64, 0)) is None)
  assert_true(@tags.parse_lyrics3(b"LYRICS200000000") is None)
}

// ---------- VorbisComment ----------

///|
fn tgx_vc(vendor : String, comments : Array[String]) -> Bytes {
  let v = tgx_bytes(vendor)
  let mut all = tgx_le32b(v.length().to_int64()) +
    v +
    tgx_le32b(comments.length().to_int64())
  for c in comments {
    let cb = tgx_bytes(c)
    all = all + tgx_le32b(cb.length().to_int64()) + cb
  }
  all
}

///|
test "vorbis comment: vendor, KEY=VALUE list, duplicate keys kept, no '=' skipped, invalid UTF-8 skipped" {
  let body = tgx_vc("Lavf63.1.102", [
    "TITLE=VorbTitle", "ARTIST=VorbArtist", "TRACKNUMBER=9", "COMMENT=vorb comment",
    "ARTIST=Second", "NOEQUALS", "EMPTY=", "BAD=\u{C3}(",
  ])
  let b = @tags.parse_vorbis_comment(body)
  guard b is Some(blk) else { fail("应解析") }
  assert_eq(blk.kind, "vorbis")
  assert_eq(tgx_get(b, "vendor"), Some("Lavf63.1.102"))
  assert_eq(tgx_get(b, "TITLE"), Some("VorbTitle"))
  assert_eq(tgx_get(b, "TRACKNUMBER"), Some("9"))
  assert_eq(tgx_get(b, "COMMENT"), Some("vorb comment"))
  // 同键两条都保留
  let artists = blk.entries
    .filter(fn(e) { e.key == "ARTIST" })
    .map(fn(e) { e.value })
  assert_eq(artists, ["VorbArtist", "Second"])
  // NOEQUALS / EMPTY= / 非法 UTF-8 → skipped
  assert_eq(blk.skipped, 3)
  assert_eq(blk.entries.length(), 6)
  assert_false(blk.truncated)
  // 键大小写原样
  let lower = tgx_vc("v", ["title=lower"])
  assert_eq(tgx_keys(@tags.parse_vorbis_comment(lower)), ["vendor", "title"])
  // 空 vendor、零条目
  let empty = tgx_vc("", [])
  let be = @tags.parse_vorbis_comment(empty)
  assert_eq(tgx_keys(be), ["vendor"])
  // 太短 → None
  assert_true(@tags.parse_vorbis_comment(Bytes::make(7, 0)) is None)
}

///|
test "vorbis comment: truncated vendor / comments, oversize counts → truncated or limit" {
  // vendor 长度越过块 → truncated_input
  let tv = tgx_le32b(100) + b"short"
  let bv = @tags.parse_vorbis_comment(tv)
  guard bv is Some(blk) else { fail("") }
  assert_true(blk.truncated)
  assert_eq(blk.stop_reason, Some("truncated_input"))
  // 条目数超 65536 → limit
  let tc = tgx_le32b(0) + tgx_le32b(70000)
  let bc = @tags.parse_vorbis_comment(tc)
  guard bc is Some(blkc) else { fail("") }
  assert_eq(blkc.stop_reason, Some("limit"))
  // 条目长度越过块 → truncated_input
  let te = tgx_le32b(0) + tgx_le32b(1) + tgx_le32b(50) + b"A=b"
  let bte = @tags.parse_vorbis_comment(te)
  guard bte is Some(blkte) else { fail("") }
  assert_true(blkte.truncated)
  // vendor 长度超 16 MiB → None
  assert_true(
    @tags.parse_vorbis_comment(tgx_le32b(0x2000000) + Bytes::make(4, 0)) is None,
  )
}

// ---------- 渲染 ----------

///|
test "render: text layout and escapes, JSON key order / well-formed / int64 exact, deterministic" {
  let blocks = [
    @tags.parse_id3v1(tgx_id3v1(track=7, genre=0)).unwrap(),
    @tags.parse_apev2(
      tgx_ape_wrap(
        tgx_ape_item("T", tgx_bytes("x")) +
        tgx_ape_item("B", b"n\x00" + Bytes::make(3, 1), flags=0x2L),
      ),
    ).unwrap(),
  ]
  let text = @tags.tags_to_text(blocks)
  assert_true(
    text.has_prefix("[id3v1] offset=0 size=128 version=11 entries=7\n"),
  )
  assert_true(text.contains("  GENRE: Blues\n"))
  assert_true(text.contains("  TRACK: 7\n"))
  assert_true(text.contains("[apev2] offset=0 size="))
  assert_true(text.contains("  T: x\n"))
  assert_true(text.contains("  B: <binary 5 bytes>\n"))
  // 控制字符转义
  let ctrl = @tags.parse_id3v1(b"TAG" + b"a\x01b" + Bytes::make(125, 0)).unwrap()
  assert_true(@tags.tags_to_text([ctrl]).contains("  TITLE: a\\u{1}b\n"))
  // truncated / skipped / flags 行
  let bad = @tags.parse_id3v2(
    tgx_id3v2_header(major=3, flags=0x40, size=8) +
    tgx_be32(100) +
    Bytes::make(4, 0),
  ).unwrap()
  let tb = @tags.tags_to_text([bad])
  assert_true(tb.contains(" flags=64 truncated=true reason=invalid"))
  // JSON：良构、键序、Int64 原样、幂等
  let json = @tags.tags_to_json_string(blocks)
  guard @json.parse(json) is Object(obj) else { fail("应为 JSON 对象") }
  assert_eq(obj.get("schema_version"), Some(@json.Json::string("1.0")))
  guard obj.get("blocks") is Some(Array(arr)) else {
    fail("blocks 应是数组")
  }
  assert_eq(arr.length(), 2)
  guard arr[0] is Object(first) else { fail("") }
  assert_eq(first.get("kind"), Some(@json.Json::string("id3v1")))
  assert_eq(first.get("size"), Some(@json.Json::number(128.0, repr="128")))
  assert_eq(first.get("stop_reason"), Some(@json.Json::null()))
  guard first.get("entries") is Some(Array(ents)) else { fail("") }
  guard ents[0] is Object(e0) else { fail("") }
  assert_eq(e0.get("binary"), Some(@json.Json::boolean(false)))
  assert_true(json.contains("\"kind\": \"id3v1\""))
  assert_true(json.contains("\"truncated\": false"))
  assert_eq(@tags.tags_to_json_string(blocks), json)
  assert_eq(@tags.tags_to_text(blocks), text)
  // 空数组
  assert_eq(@tags.tags_to_text([]), "")
  assert_eq(
    @tags.tags_to_json_string([]),
    "{\n  \"schema_version\": \"1.0\",\n  \"blocks\": []\n}",
  )
}

// ---------- 真实样本快照（ffmpeg 9.0.2 造，hex 字面量；对照 ffprobe 事实）----------

///|
test "real snapshots: mp3 id3v2.3 + id3v1, id3v2.4 + id3v1, wavpack apev2, flac vorbis comment (facts match ffprobe)" {
  // v33_v1.mp3（ffmpeg -id3v2_version 3 -write_id3v1 1；快照取自真实文件）
  let v33v2 = tgx_hex(
    "4944330300000000013654495432000000090000005469746c65333300545045310000000a00000041727469737433330054414c4200000009000000416c62756d3333005452434b00000003000000330054434f4e000000060000004a617a7a0054594552000000060000003230303300545858580000000d000000636f6d6d656e74004333330054434f4d0000000c000000436f6d706f736572333300545353450000000e0000004c61766636332e312e3130320000000000000000000000",
  )
  let b33 = @tags.parse_id3v2(v33v2)
  guard b33 is Some(blk33) else { fail("") }
  assert_eq(tgx_get(b33, "TIT2"), Some("Title33"))
  assert_eq(tgx_get(b33, "TPE1"), Some("Artist33"))
  assert_eq(tgx_get(b33, "TALB"), Some("Album33"))
  assert_eq(tgx_get(b33, "TCOM"), Some("Composer33"))
  // ffmpeg 把 comment 写成 TXXX:comment；编码器在 TSSE
  assert_eq(tgx_get(b33, "TXXX:comment"), Some("C33"))
  assert_eq(tgx_get(b33, "TRCK"), Some("3"))
  assert_eq(tgx_get(b33, "TCON"), Some("Jazz"))
  assert_eq(tgx_get(b33, "TYER"), Some("2003"))
  assert_eq(tgx_get(b33, "TSSE"), Some("Lavf63.1.102"))
  assert_eq(blk33.entries.length(), 9)
  assert_eq(blk33.skipped, 0)
  assert_eq(blk33.kind, "id3v2.3")
  assert_eq(blk33.flags, 0L)
  assert_eq(blk33.size, v33v2.length().to_int64())
  assert_false(blk33.truncated)
  let v33v1 = tgx_hex(
    "5441475469746c6533330000000000000000000000000000000000000000000000417274697374333300000000000000000000000000000000000000000000416c62756d333300000000000000000000000000000000000000000000003230303343333300000000000000000000000000000000000000000000000000000308",
  )
  let b33v1 = @tags.parse_id3v1(v33v1)
  assert_eq(tgx_get(b33v1, "TITLE"), Some("Title33"))
  assert_eq(tgx_get(b33v1, "ARTIST"), Some("Artist33"))
  assert_eq(tgx_get(b33v1, "ALBUM"), Some("Album33"))
  assert_eq(tgx_get(b33v1, "YEAR"), Some("2003"))
  assert_eq(tgx_get(b33v1, "COMMENT"), Some("C33"))
  assert_eq(tgx_get(b33v1, "TRACK"), Some("3"))
  assert_eq(tgx_get(b33v1, "GENRE"), Some("Jazz"))
  guard b33v1 is Some(blk33v1) else { fail("") }
  assert_eq(blk33v1.version, 11)
  // v44_v1.mp3（-id3v2_version 4；v2.4 帧 size 为 syncsafe）
  let v44v2 = tgx_hex(
    "4944330400000000012054495432000000090000035469746c65343400545045310000000a00000341727469737434340054414c4200000009000003416c62756d3434005452434b00000003000003340054434f4e00000006000003526f636b0054445243000000060000033230303400545858580000000d000003636f6d6d656e740043343400545353450000000e0000034c61766636332e312e3130320000000000000000000000",
  )
  let b44 = @tags.parse_id3v2(v44v2)
  assert_eq(tgx_get(b44, "TIT2"), Some("Title44"))
  assert_eq(tgx_get(b44, "TPE1"), Some("Artist44"))
  assert_eq(tgx_get(b44, "TALB"), Some("Album44"))
  assert_eq(tgx_get(b44, "TXXX:comment"), Some("C44"))
  assert_eq(tgx_get(b44, "TRCK"), Some("4"))
  assert_eq(tgx_get(b44, "TCON"), Some("Rock"))
  assert_eq(tgx_get(b44, "TDRC"), Some("2004"))
  assert_eq(tgx_get(b44, "TSSE"), Some("Lavf63.1.102"))
  guard b44 is Some(blk44) else { fail("") }
  assert_eq(blk44.entries.length(), 8)
  assert_eq(blk44.skipped, 0)
  assert_eq(blk44.kind, "id3v2.4")
  assert_false(blk44.truncated)
  let v44v1 = tgx_hex(
    "5441475469746c6534340000000000000000000000000000000000000000000000417274697374343400000000000000000000000000000000000000000000416c62756d343400000000000000000000000000000000000000000000003230303443343400000000000000000000000000000000000000000000000000000411",
  )
  let b44v1 = @tags.parse_id3v1(v44v1)
  assert_eq(tgx_get(b44v1, "TITLE"), Some("Title44"))
  assert_eq(tgx_get(b44v1, "TRACK"), Some("4"))
  assert_eq(tgx_get(b44v1, "GENRE"), Some("Rock"))
  // ape.wv（WavPack muxer，APEv2 含页头，4 项）
  let ape_full = tgx_hex(
    "4150455441474558d00700008000000004000000000000a0000000000000000008000000000000007469746c65004170655469746c650900000000000000617274697374004170654172746973740800000000000000616c62756d00417065416c62756d0c00000000000000656e636f646572004c61766636332e312e3130324150455441474558d00700008000000004000000000000800000000000000000",
  )
  let bape = @tags.parse_apev2(ape_full)
  // ffmpeg 的 WavPack muxer 写的是小写键
  assert_eq(tgx_get(bape, "title"), Some("ApeTitle"))
  assert_eq(tgx_get(bape, "artist"), Some("ApeArtist"))
  assert_eq(tgx_get(bape, "album"), Some("ApeAlbum"))
  assert_eq(tgx_get(bape, "encoder"), Some("Lavf63.1.102"))
  guard bape is Some(blkape) else { fail("") }
  assert_eq(blkape.entries.length(), 4)
  assert_eq(blkape.version, 2000)
  assert_eq((blkape.flags >> 31) & 1L, 1L)
  // vorb.flac 的 VORBIS_COMMENT 块体
  let vorb = tgx_hex(
    "0c0000004c61766636332e312e313032050000000f0000007469746c653d566f72625469746c65110000006172746973743d566f72624172746973740d000000545241434b4e554d4245523d39180000004445534352495054494f4e3d766f726220636f6d6d656e7414000000656e636f6465723d4c61766636332e312e313032",
  )
  let bv = @tags.parse_vorbis_comment(vorb)
  assert_eq(tgx_get(bv, "vendor"), Some("Lavf63.1.102"))
  // 键按文件原样：ffmpeg 9 的 FLAC muxer 对 title / artist / encoder 写小写，TRACKNUMBER 原样，
  // COMMENT 被 ffmpeg 转写成 DESCRIPTION（ffprobe 显示 comment=vorb comment 是它的映射）
  assert_eq(tgx_get(bv, "title"), Some("VorbTitle"))
  assert_eq(tgx_get(bv, "artist"), Some("VorbArtist"))
  assert_eq(tgx_get(bv, "TRACKNUMBER"), Some("9"))
  assert_eq(tgx_get(bv, "DESCRIPTION"), Some("vorb comment"))
  assert_eq(tgx_get(bv, "encoder"), Some("Lavf63.1.102"))
  guard bv is Some(blkv) else { fail("") }
  assert_eq(blkv.entries.length(), 6)
  assert_eq(blkv.skipped, 0)
}
