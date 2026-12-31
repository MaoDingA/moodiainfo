///|
// MP4/MOV 影片级 QuickTime mdta 文本标签（mp4mdta1，v2）黑盒：只走公开 probe。v1 夹具留 验证记录/31_fixture_mp4_mdta_test_v1.mbt.txt。
// 依据（本实现 验证记录/22–25 原文）：Apple「QuickTime File Format」Metadata atoms and types
// （developer.apple.com/documentation/quicktime-file-format，DocC 数据端点，Copyright 2026 Apple Inc.）：
//   · meta 盒字段序 = Size / Type / Metadata handler atom('hdlr') / Metadata header atom('mhdr'，可选) / keys / ilst —— 没有 ver/flags 四字节（普通盒）；
//   · 位置：moov / trak / mdia，每处只许一个 meta（trak / mdia 内不算影片标签）；
//   · hdlr 页：reader should confirm the handler type is 'mdta' before interpreting any other structures；
//   · keys 页：FullBox；entry_count 后逐条 key_size(含自身 8 字节) / key_namespace / key_value[key_size−8]；indexes are 1-based, 0 is reserved；
//   · item 页：条目盒类型 = keys 的索引；data 页：type(4) + locale(4) + 值；QuickTime metadata keys 页：mdta 文本值 = UTF-8 (value type 1)。
// MP4RA 登记（验证记录/26b / 26e）：meta = "Metadata container"（规范归属 ISO）；键命名空间 mdta = "Reverse DNS naming convention"（规范归属 QT）。
// FullBox 形 meta 与 moov/udta/meta 位置只有既有真文件字节可依（mp4tags1：ffmpeg / iTunes 的 mdir 布局），不当 Apple 正例，用例里标明。
// 助手 box / be32 / zeros / ftyp / mvhd / tkhd / mdhd / hdlr / c1_big_box / tg_* 在 trex_bitrate_test.mbt / mp4_colr_test.mbt / mp4_tags_test.mbt。

///|
/// keys 条目：key_size(4，含自身 8 字节；size 可改以核损坏长度) + key_namespace(4) + key_value
fn md_key(ns : Bytes, name : Bytes, size~ : Int32 = -1) -> Bytes {
  let n = if size < 0 { 8 + name.length() } else { size }
  be32(n) + ns + name
}

///|
/// keys 盒（FullBox：ver 1 字节 + flags 3 字节 + entry_count(4) + 条目）；count 由调用方声明（核声明与实际 / 尾随残片）
fn md_keys(entries : Bytes, count~ : Int32, ver~ : Int32 = 0) -> Bytes {
  box("keys", be32(ver << 24) + be32(count) + entries)
}

///|
/// Apple 图的 meta：普通盒，Size/Type 后直接是 children（children 须以 hdlr 开头；无 ver/flags）
fn md_meta_plain(children : Bytes) -> Bytes {
  box("meta", children)
}

///|
/// FullBox 形 meta（ISO 登记 / 既有 ffmpeg 真文件形；非 Apple 正例）：ver(1) + flags(3) 后 children
fn md_meta_full(children : Bytes, ver~ : Int32 = 0) -> Bytes {
  box("meta", be32(ver << 24) + children)
}

///|
/// ilst 条目：盒类型 = 4 字节大端键索引
fn md_item(index : Int32, datas : Bytes) -> Bytes {
  be32(8 + datas.length()) + be32(index) + datas
}

///|
fn md_ilst(items : Bytes) -> Bytes {
  box("ilst", items)
}

///|
/// 标准两键表：1 = com.apple.quicktime.title，2 = com.apple.quicktime.author
fn md_keys_two() -> Bytes {
  md_keys(
    md_key(b"mdta", b"com.apple.quicktime.title") +
    md_key(b"mdta", b"com.apple.quicktime.author"),
    count=2,
  )
}

///|
/// mdta 的 hdlr（FullBox ver 0，handler_type mdta）
fn md_hdlr(ver~ : Int32 = 0) -> Bytes {
  tg_hdlr(b"mdta", ver~)
}

///|
async test "mp4mdta1 Apple 正例：moov/meta 普通盒直接布局（Size/Type 后直接 hdlr，无 ver/flags）/keys(2 条)/ilst/[1]=Title A、[2]=Author B → 两条，键为 keys 原名、按 ilst 出现序；JSON 键值原样；轨数 / 时长不受影响；可选 mhdr 夹在 hdlr 与 keys 之间、free 盒在 ilst 之后 → 照解" {
  let kids = md_hdlr() +
    md_keys_two() +
    md_ilst(
      md_item(1, tg_data(1, b"Title A")) + md_item(2, tg_data(1, b"Author B")),
    )
  let a = probe_bytes(tg_file(md_meta_plain(kids)))
  assert_eq(tg_tags(a).length(), 2)
  assert_eq(tg_kv(a, 0), ("com.apple.quicktime.title", "Title A"))
  assert_eq(tg_kv(a, 1), ("com.apple.quicktime.author", "Author B"))
  let ja = a.to_json_string(indent=0)
  assert_true(ja.contains("com.apple.quicktime.title"))
  assert_true(ja.contains("Author B"))
  let base = probe_bytes(tg_file(b""))
  assert_eq((a.tracks.length(), base.tracks.length()), (1, 1))
  assert_eq(vc2_vc(a, 0).duration, vc2_vc(base, 0).duration)
  // 可选 mhdr（图里虚线）在 hdlr 之后、keys 之前；free 在 ilst 之后
  let kids2 = md_hdlr() +
    box("mhdr", zeros(16)) +
    md_keys_two() +
    md_ilst(md_item(1, tg_data(1, b"mhdr"))) +
    box("free", zeros(4))
  let b = probe_bytes(tg_file(md_meta_plain(kids2)))
  assert_eq(tg_kv(b, 0), ("com.apple.quicktime.title", "mhdr"))
  assert_eq(tg_tags(b).length(), 1)
}

///|
async test "mp4mdta1 FullBox 形 meta（ISO 登记 / 既有 ffmpeg 真文件形；非 Apple 正例）：moov/meta(ver 0) 与 moov/udta/meta(ver 0)（ffmpeg 位置延伸，非 Apple 正例）→ 同样解；meta 版本 1 → 不解" {
  let kids = md_hdlr() +
    md_keys_two() +
    md_ilst(md_item(1, tg_data(1, b"full")) + md_item(2, tg_data(1, b"box")))
  let a = probe_bytes(tg_file(md_meta_full(kids)))
  assert_eq(tg_tags(a).length(), 2)
  assert_eq(tg_kv(a, 0), ("com.apple.quicktime.title", "full"))
  assert_eq(tg_kv(a, 1), ("com.apple.quicktime.author", "box"))
  let b = probe_bytes(tg_file(box("udta", md_meta_full(kids))))
  assert_eq(tg_tags(b).length(), 2)
  assert_eq(tg_kv(b, 1), ("com.apple.quicktime.author", "box"))
  assert_eq(
    tg_tags(probe_bytes(tg_file(md_meta_full(kids, ver=1)))).length(),
    0,
  )
}

///|
async test "mp4mdta1 盒形判定不回退：普通盒但首子盒不是 hdlr（keys 先）→ 不解；FullBox 版本 1 → 不解；首子盒 hdlr 声明越过 meta 尾 → 不解；体首字节非 0 又不是 hdlr 形 → 不解" {
  let keys = md_keys_two()
  let ilst = md_ilst(md_item(1, tg_data(1, b"x")))
  // 普通盒、keys 在 hdlr 之前（首子盒 keys）
  let keys_first = md_meta_plain(keys + md_hdlr() + ilst)
  // FullBox 版本 1
  let ver1 = md_meta_full(md_hdlr() + keys + ilst, ver=1)
  // 首子盒 hdlr 声明 999 字节，越过 meta 尾
  let bad_hdlr = be32(999) + b"hdlr" + zeros(40)
  let inflated = md_meta_plain(bad_hdlr + keys + ilst)
  // 体首字节非 0、+4 也不是 hdlr：free 盒开头（size 字段首字节 0）→ 当 FullBox 看，版本 0，子盒从 +4 起解不出 hdlr → 不解
  let free_first = md_meta_plain(
    box("free", zeros(12)) + md_hdlr() + keys + ilst,
  )
  let cases : Array[Bytes] = [keys_first, ver1, inflated, free_first]
  for c in cases {
    let r = probe_bytes(tg_file(c))
    if tg_tags(r).length() != 0 {
      fail("应不解：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  // 对照：首子盒 hdlr 的普通盒 → 解
  assert_eq(
    tg_tags(probe_bytes(tg_file(md_meta_plain(md_hdlr() + keys + ilst)))).length(),
    1,
  )
}

///|
async test "mp4mdta1 顺序与唯一：keys 在 ilst 后 → 不解；两个 keys / 两个 ilst → 不解；mdta 无 keys（旧反例仍拒）/ 无 ilst → 不解；两个 hdlr 都 mdta → 不解；meta 版本 1 → 不解；hdlr 版本 1 → 不解" {
  let keys = md_keys_two()
  let ilst = md_ilst(md_item(1, tg_data(1, b"x")))
  let cases : Array[Bytes] = [
    md_meta_plain(md_hdlr() + ilst + keys),
    md_meta_plain(md_hdlr() + keys + keys + ilst),
    md_meta_plain(md_hdlr() + keys + ilst + ilst),
    md_meta_plain(md_hdlr() + ilst),
    md_meta_plain(md_hdlr() + keys),
    md_meta_plain(md_hdlr() + keys + md_hdlr() + ilst),
    md_meta_full(md_hdlr() + keys + ilst, ver=1),
    md_meta_plain(md_hdlr(ver=1) + keys + ilst),
  ]
  for c in cases {
    let r = probe_bytes(tg_file(c))
    if tg_tags(r).length() != 0 {
      fail("应不解：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  assert_eq(
    tg_tags(probe_bytes(tg_file(md_meta_plain(md_hdlr() + keys + ilst)))).length(),
    1,
  )
}

///|
async test "mp4mdta1 遍历须走到 meta 尾：合法 hdlr/keys/ilst 之后追加截断的重复 keys（声明越过 meta 尾）/ 截断的 hdlr / 尾随 1–7 字节残片 → mdta 不解（不当唯一表）；对照：mdir FullBox meta 的合法 hdlr/ilst 之后追加截断盒 → 旧行为仍记 ilst" {
  let keys = md_keys_two()
  let ilst = md_ilst(md_item(1, tg_data(1, b"x")))
  // 截断的重复 keys：盒头声明 400 字节，但 meta 已到尾
  let dup_keys = be32(400) + b"keys" + zeros(8)
  let dup_hdlr = be32(400) + b"hdlr" + zeros(8)
  let cases : Array[Bytes] = [
    md_meta_plain(md_hdlr() + keys + ilst + dup_keys),
    md_meta_plain(md_hdlr() + keys + ilst + dup_hdlr),
    md_meta_plain(md_hdlr() + keys + ilst + zeros(1)),
    md_meta_plain(md_hdlr() + keys + ilst + zeros(7)),
    md_meta_full(be32(0) + md_hdlr() + keys + ilst + dup_keys),
  ]
  for c in cases {
    let r = probe_bytes(tg_file(c))
    if tg_tags(r).length() != 0 {
      fail("应不解：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  // 对照：无残片 → 解
  assert_eq(
    tg_tags(probe_bytes(tg_file(md_meta_plain(md_hdlr() + keys + ilst)))).length(),
    1,
  )
  // 对照：mdir（FullBox）旧行为——合法 hdlr/ilst 后跟截断盒，仍记 ilst
  let mdir_meta = box(
    "meta",
    be32(0) +
    tg_hdlr(b"mdir") +
    box("ilst", tg_item(b"\xA9nam", tg_data(1, b"nm"))) +
    dup_keys,
  )
  let r2 = probe_bytes(tg_file(box("udta", mdir_meta)))
  assert_eq(tg_tags(r2).length(), 1)
  assert_eq(tg_kv(r2, 0), ("\u{00A9}nam", "nm"))
  // 对照：mdir 普通盒形（无依据）→ 照旧不解
  let mdir_plain = md_meta_plain(
    tg_hdlr(b"mdir") + box("ilst", tg_item(b"\xA9nam", tg_data(1, b"nm"))),
  )
  assert_eq(tg_tags(probe_bytes(tg_file(box("udta", mdir_plain)))).length(), 0)
}

///|
async test "mp4mdta1 keys 表结束位置：声明条数恰等于实际条数、但尾随 1 字节 / 7 字节残片 → 不解；无残片对照 → 1 条；残片在 FullBox 形下同样不解" {
  let good = md_key(b"mdta", b"com.apple.quicktime.title")
  let ilst = md_ilst(md_item(1, tg_data(1, b"v")))
  let tail1 = box("keys", be32(0) + be32(1) + good + zeros(1))
  let tail7 = box("keys", be32(0) + be32(1) + good + zeros(7))
  let bads : Array[Bytes] = [
    md_meta_plain(md_hdlr() + tail1 + ilst),
    md_meta_plain(md_hdlr() + tail7 + ilst),
    md_meta_full(md_hdlr() + tail7 + ilst),
  ]
  for bad in bads {
    let r = probe_bytes(tg_file(bad))
    if tg_tags(r).length() != 0 {
      fail("应不解：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  let ok = box("keys", be32(0) + be32(1) + good)
  assert_eq(
    tg_tags(probe_bytes(tg_file(md_meta_plain(md_hdlr() + ok + ilst)))).length(),
    1,
  )
}

///|
async test "mp4mdta1 逆序 / 多值 / 重复键 / 混合旧标签：ilst 先 [2] 再 [1]（两个 data）再 [2] → 按出现序四条；moov/udta 里的 QuickTime ©swr 与 moov/meta 普通盒 mdta（不同位置）→ ©swr 在前、mdta 条目在后" {
  let ilst = md_ilst(
    md_item(2, tg_data(1, b"Author B")) +
    md_item(1, tg_data(1, b"Title A") + tg_data(1, b"Title A2")) +
    md_item(2, tg_data(1, b"Author B2")),
  )
  let r = probe_bytes(tg_file(md_meta_plain(md_hdlr() + md_keys_two() + ilst)))
  assert_eq(tg_tags(r).length(), 4)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.author", "Author B"))
  assert_eq(tg_kv(r, 1), ("com.apple.quicktime.title", "Title A"))
  assert_eq(tg_kv(r, 2), ("com.apple.quicktime.title", "Title A2"))
  assert_eq(tg_kv(r, 3), ("com.apple.quicktime.author", "Author B2"))
  let mixed = probe_bytes(
    tg_file(
      box("udta", tg_qt(b"\xA9swr", b"Lavf63.1.102")) +
      md_meta_plain(
        md_hdlr() + md_keys_two() + md_ilst(md_item(1, tg_data(1, b"T"))),
      ),
    ),
  )
  assert_eq(tg_tags(mixed).length(), 2)
  assert_eq(tg_kv(mixed, 0), ("\u{00A9}swr", "Lavf63.1.102"))
  assert_eq(tg_kv(mixed, 1), ("com.apple.quicktime.title", "T"))
}

///|
async test "mp4mdta1 非目标命名空间占位不致错位：keys 1 = 'udta'/@cpy（占位）、2 = mdta title、3 = mdta 但名字非法 UTF-8（占位）、4 = mdta author、5 = 'MDTA' 大写（占位）；ilst 1/3/5 的值不报、2/4 照报，索引不串位" {
  let keys = md_keys(
    md_key(b"udta", b"@cpy") +
    md_key(b"mdta", b"com.apple.quicktime.title") +
    md_key(b"mdta", b"\xFF\xFE") +
    md_key(b"mdta", b"com.apple.quicktime.author") +
    md_key(b"MDTA", b"com.apple.quicktime.title"),
    count=5,
  )
  let ilst = md_ilst(
    md_item(1, tg_data(1, b"cpy")) +
    md_item(2, tg_data(1, b"title")) +
    md_item(3, tg_data(1, b"bad")) +
    md_item(4, tg_data(1, b"author")) +
    md_item(5, tg_data(1, b"upper")),
  )
  let r = probe_bytes(tg_file(md_meta_plain(md_hdlr() + keys + ilst)))
  assert_eq(tg_tags(r).length(), 2)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.title", "title"))
  assert_eq(tg_kv(r, 1), ("com.apple.quicktime.author", "author"))
}

///|
async test "mp4mdta1 0 / 越界 / 溢出索引：ilst 条目索引 0（保留）、3（表只有 2）、0xFFFFFFFF → 都不报；夹在中间的合法索引 2 照报" {
  let ilst = md_ilst(
    md_item(0, tg_data(1, b"zero")) +
    md_item(3, tg_data(1, b"over")) +
    md_item(2, tg_data(1, b"ok")) +
    md_item(-1, tg_data(1, b"max")),
  )
  let r = probe_bytes(tg_file(md_meta_plain(md_hdlr() + md_keys_two() + ilst)))
  assert_eq(tg_tags(r).length(), 1)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.author", "ok"))
}

///|
async test "mp4mdta1 损坏长度 / 截断 / largesize：keys 第二条 key_size 7 → 表不解；key_size 0 → 不解；首条 key_size 越过 keys 尾 → 不解；keys 体不足 8 字节 → 不解；ilst 条目原始 size=0 → 停在该条（前面照记）；largesize 头的 keys 照读" {
  let good = md_key(b"mdta", b"com.apple.quicktime.title")
  let ilst = md_ilst(md_item(1, tg_data(1, b"v")))
  let bads : Array[Bytes] = [
    md_meta_plain(
      md_hdlr() + md_keys(good + md_key(b"mdta", b"j", size=7), count=2) + ilst,
    ),
    md_meta_plain(
      md_hdlr() + md_keys(good + md_key(b"mdta", b"j", size=0), count=2) + ilst,
    ),
    md_meta_plain(
      md_hdlr() +
      md_keys(md_key(b"mdta", b"title", size=100) + good, count=2) +
      ilst,
    ),
    md_meta_plain(md_hdlr() + box("keys", zeros(4)) + ilst),
  ]
  for bad in bads {
    let r = probe_bytes(tg_file(bad))
    if tg_tags(r).length() != 0 {
      fail("应不解：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  // ilst 第二条原始 size=0 → 停在它：只记第一条
  let zero_item = be32(0) + be32(2) + tg_data(1, b"z")
  let r2 = probe_bytes(
    tg_file(
      md_meta_plain(
        md_hdlr() +
        md_keys_two() +
        md_ilst(
          md_item(1, tg_data(1, b"first")) +
          zero_item +
          md_item(2, tg_data(1, b"after")),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r2).length(), 1)
  assert_eq(tg_kv(r2, 0), ("com.apple.quicktime.title", "first"))
  // largesize 头的 keys
  let big = c1_big_box(b"keys", be32(0) + be32(1) + good)
  let r3 = probe_bytes(tg_file(md_meta_plain(md_hdlr() + big + ilst)))
  assert_eq(tg_tags(r3).length(), 1)
  assert_eq(tg_kv(r3, 0), ("com.apple.quicktime.title", "v"))
}

///|
async test "mp4mdta1 二进制 / 非法文本 / UTF-16 / 限额：type 13 跳过、type 1 非法 UTF-8 不报、type 2 带 BOM 照报、单值 4097 不报 / 4096 照报、129 条只记 128、keys 2000 条只认前 1024（第 1024 认、第 1025 不认）、键名 257 字节占位 / 256 字节照认" {
  let one = md_keys_two()
  let art = b"\xFE\xFF" + be16(0x827A) + be16(0x672F) + be16(0x5BB6)
  let ilst = md_ilst(
    md_item(1, tg_data(13, b"\xFF\xD8\xFF")) +
    md_item(1, tg_data(1, b"\xC3\x28")) +
    md_item(1, tg_data(2, art)) +
    md_item(2, tg_data(1, Bytes::makei(4097, fn(_) { b'a' }))) +
    md_item(2, tg_data(1, Bytes::makei(4096, fn(_) { b'b' }))),
  )
  let r = probe_bytes(tg_file(md_meta_plain(md_hdlr() + one + ilst)))
  assert_eq(tg_tags(r).length(), 2)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.title", "艺术家"))
  assert_eq(
    (r.tags[1].key, r.tags[1].value.length()),
    ("com.apple.quicktime.author", 4096),
  )
  // 129 条 → 128
  let mut many = b""
  for i in 0..<129 {
    many = many + md_item(1, tg_data(1, @utf8.encode(i.to_string() + "-")))
  }
  let r2 = probe_bytes(tg_file(md_meta_plain(md_hdlr() + one + md_ilst(many))))
  assert_eq(tg_tags(r2).length(), 128)
  assert_eq(r2.tags[127].value, "127-")
  // keys 2000 条 → 只认前 1024
  let mut entries = b""
  for i in 1..<2001 {
    entries = entries + md_key(b"mdta", @utf8.encode("k" + i.to_string()))
  }
  let many_keys = md_keys(entries, count=2000)
  let r3 = probe_bytes(
    tg_file(
      md_meta_plain(
        md_hdlr() +
        many_keys +
        md_ilst(
          md_item(1024, tg_data(1, b"a")) + md_item(1025, tg_data(1, b"b")),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r3).length(), 1)
  assert_eq(tg_kv(r3, 0), ("k1024", "a"))
  // 键名 257 字节 → 占位（索引仍占位）；256 字节 → 照认
  let long_name = Bytes::makei(257, fn(_) { b'n' })
  let ok_name = Bytes::makei(256, fn(_) { b'm' })
  let keys = md_keys(
    md_key(b"mdta", long_name) +
    md_key(b"mdta", ok_name) +
    md_key(b"mdta", b"com.apple.quicktime.author"),
    count=3,
  )
  let r4 = probe_bytes(
    tg_file(
      md_meta_plain(
        md_hdlr() +
        keys +
        md_ilst(
          md_item(1, tg_data(1, b"long")) +
          md_item(2, tg_data(1, b"ok")) +
          md_item(3, tg_data(1, b"author")),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r4).length(), 2)
  assert_eq(r4.tags[0].value, "ok")
  assert_eq(r4.tags[0].key.length(), 256)
  assert_eq(tg_kv(r4, 1), ("com.apple.quicktime.author", "author"))
}

///|
async test "mp4mdta1 键名过滤：mdta 命名空间下键名含控制字符 / 为空（key_size 8）→ 占位不报，后面的键不串位" {
  let keys = md_keys(
    md_key(b"mdta", b"bad\x01name") +
    md_key(b"mdta", b"") +
    md_key(b"mdta", b"com.apple.quicktime.author"),
    count=3,
  )
  let r = probe_bytes(
    tg_file(
      md_meta_plain(
        md_hdlr() +
        keys +
        md_ilst(
          md_item(1, tg_data(1, b"a")) +
          md_item(2, tg_data(1, b"b")) +
          md_item(3, tg_data(1, b"c")),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r).length(), 1)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.author", "c"))
}

///|
async test "mp4mdta1 轨级隔离 + 读量：trak 内的 udta/mdta meta 不算影片标签；moov/meta 普通盒照记；读量不超过 moov 长度、总读量 ≤ 64 MiB（无新增读取）" {
  let inside = box(
    "udta",
    md_meta_plain(
      md_hdlr() + md_keys_two() + md_ilst(md_item(1, tg_data(1, b"trak-level"))),
    ),
  )
  let a = probe_bytes(tg_file(b"", trak_udta=inside))
  assert_eq(tg_tags(a).length(), 0)
  let data = tg_file(
    md_meta_plain(
      md_hdlr() + md_keys_two() + md_ilst(md_item(1, tg_data(1, b"top"))),
    ),
  )
  let fl = ftyp().length()
  let moov_len = c2_be32(data[fl:fl + 4].to_owned())
  let vrm = vr_short(data, moov_len)
  let r = @moodiainfo.probe(vrm)
  assert_eq(tg_tags(r).length(), 1)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.title", "top"))
  assert_true(vrm.max_len <= moov_len)
  assert_true(vrm.bytes <= 67108864L)
}

///|
async test "mp4mdta1 mdir 行为不变：mdir FullBox meta 里夹一个 keys 盒 → 忽略 keys、ilst 仍按 4 字节原始键（©nam）；两个 hdlr mdta→mdir 冲突 → 不解" {
  let r = probe_bytes(
    tg_file(
      box(
        "udta",
        box(
          "meta",
          be32(0) +
          tg_hdlr(b"mdir") +
          md_keys_two() +
          box("ilst", tg_item(b"\xA9nam", tg_data(1, b"nm"))),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r).length(), 1)
  assert_eq(tg_kv(r, 0), ("\u{00A9}nam", "nm"))
  let r2 = probe_bytes(
    tg_file(
      box(
        "udta",
        box(
          "meta",
          be32(0) +
          tg_hdlr(b"mdta") +
          tg_hdlr(b"mdir") +
          md_keys_two() +
          md_ilst(md_item(1, tg_data(1, b"x"))),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r2).length(), 0)
}
