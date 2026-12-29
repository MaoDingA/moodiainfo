///|
// ftyp 品牌读取的黑盒测试（公开 sniff / label / to_json）。
// 盒头：32 位头 8 字节；size=1 为 64 位扩展头 16 字节（后 8 字节 largesize，高 32 位 ≥ 2^31 非法）；size=0 到尾。
// 盒体：第 1–4 字节主品牌，第 5–8 字节 minor_version（不是品牌），其后每 4 字节一个兼容品牌。
// 只认声明范围内、可见范围内完整的 4 字节品牌；头读不出 / 坏盒 / 不足最小体（8 头需 ≥ 16、16 头需 ≥ 24）→ Unknown，
// 不给空品牌（空品牌会被标成 QuickTime）。size=0 到尾、声明大于数据仍认已见品牌、无 ftyp 的早期 QuickTime、品牌优先级照旧。

///|
/// v 的第 k 个字节（大端字节序，k=0 是最低字节）：整除 k 次 256 后取低 8 位。只对非负数使用。
fn ib_byte(v : Int64, k : Int32) -> Byte {
  let mut w = v
  for _ in 0..<k {
    w = w / 256
  }
  (w % 256).to_byte()
}

///|
/// 大端 4 字节（v 须在 0..2^32）
fn ib_u32(v : Int64) -> Bytes {
  Bytes::makei(4, fn(i) { ib_byte(v, 3 - i) })
}

///|
fn ib_ftyp32(
  size : Int32,
  major : Bytes,
  minor~ : Bytes = b"\x00\x00\x00\x00",
  compat~ : Bytes = b"",
) -> Bytes {
  ib_u32(size.to_int64()) + b"ftyp" + major + minor + compat
}

///|
/// 64 位扩展头：size 字段 = 1，后 8 字节 = hi（高 4 字节）与 lo（低 4 字节）各自直接写出，不做乘法。
fn ib_ftyp64(
  hi : Int64,
  lo : Int64,
  major : Bytes,
  minor~ : Bytes = b"\x00\x00\x00\x00",
  compat~ : Bytes = b"",
) -> Bytes {
  b"\x00\x00\x00\x01ftyp" + ib_u32(hi) + ib_u32(lo) + major + minor + compat
}

///|
/// 截前 n 字节
fn ib_cut(data : Bytes, n : Int32) -> Bytes {
  Bytes::makei(n, fn(i) { data[i] })
}

///|
/// n 个零字节
fn ib_pad(n : Int32) -> Bytes {
  Bytes::makei(n, fn(_) { b'\x00' })
}

///|
fn ib_label(data : Bytes) -> String {
  @moodiainfo.sniff(data).label()
}

///|
fn ib_kind(data : Bytes) -> String {
  // to_json 还带 label；只核 kind 字段
  if @moodiainfo.sniff(data)
    .to_json()
    .stringify()
    .contains("\"kind\":\"unknown\"") {
    "unknown"
  } else {
    "other"
  }
}

///|
test "0）大端构造自核：ib_u32 / ib_ftyp64 写出的临界字节与 Bytes 字面量逐字同（80000000 00000024、7FFFFFFF FFFFFFFF），不做乘法" {
  assert_eq(ib_u32(0x80000000L), b"\x80\x00\x00\x00")
  assert_eq(ib_u32(0x24L), b"\x00\x00\x00\x24")
  assert_eq(
    ib_u32(0x80000000L) + ib_u32(0x24L),
    b"\x80\x00\x00\x00\x00\x00\x00\x24",
  )
  assert_eq(
    ib_u32(0x7FFFFFFFL) + ib_u32(0xFFFFFFFFL),
    b"\x7F\xFF\xFF\xFF\xFF\xFF\xFF\xFF",
  )
  assert_eq(
    ib_ftyp64(0x80000000L, 0x24L, b"3gp6")[8:16].to_owned(),
    b"\x80\x00\x00\x00\x00\x00\x00\x24",
  )
}

///|
test "1）普通 32 位头：3gp6 主品牌 + minor + 兼容 3gp6/isom/avc1/mp41 → 3GP；同主品牌不同 minor 不影响" {
  let f = ib_ftyp32(32, b"3gp6", compat=b"3gp6isomavc1mp41")
  assert_eq(ib_label(f), "3GP")
  assert_eq(
    @moodiainfo.sniff(f),
    @moodiainfo.Isobmff(["3gp6", "3gp6", "isom", "avc1", "mp41"]),
  )
  let f2 = ib_ftyp32(
    32,
    b"3gp6",
    minor=b"\x00\x00\x03\x00",
    compat=b"3gp7isommp42",
  )
  assert_eq(ib_label(f2), "3GP")
}

///|
test "2）扩展 64 位头（size=1）：主品牌 3gp6 不被尺寸高 4 字节冒充 → 3GP；兼容品牌与 minor 不当品牌；高低 4 字节直接写出" {
  // 体 = major(4)+minor(4)+compat(12) = 20；总 = 16 + 20 = 36
  let f = ib_ftyp64(0L, 36L, b"3gp6", compat=b"3gp6isomavc1")
  assert_eq(ib_label(f), "3GP")
  assert_eq(
    @moodiainfo.sniff(f),
    @moodiainfo.Isobmff(["3gp6", "3gp6", "isom", "avc1"]),
  )
  // 高位 1（声明 2^32 + 36，远超数据）→ 短窗：仍认已见品牌
  let f2 = ib_ftyp64(1L, 36L, b"3gp6", compat=b"isom")
  assert_eq(@moodiainfo.sniff(f2), @moodiainfo.Isobmff(["3gp6", "isom"]))
  // 字节自核：hi/lo 各 4 字节大端
  assert_eq(
    ib_ftyp64(0x7FFFFFFFL, 0xFFFFFFFFL, b"isom")[8:16].to_owned(),
    b"\x7F\xFF\xFF\xFF\xFF\xFF\xFF\xFF",
  )
}

///|
test "2b）扩展头边界：7fffffff ffffffff 认已见主品牌；80000000 00000000 与 80000000 00000024 拒绝；声明不足 24 但窗口足够也拒绝" {
  // hi = 0x7FFFFFFF（< 2^31，合法）、lo = 0xFFFFFFFF：声明远超数据 → 短窗 → 认已见
  let ok = ib_ftyp64(0x7FFFFFFFL, 0xFFFFFFFFL, b"3gp6", compat=b"isom")
  assert_eq(@moodiainfo.sniff(ok), @moodiainfo.Isobmff(["3gp6", "isom"]))
  assert_eq(ib_label(ok), "3GP")
  // hi = 0x80000000（≥ 2^31）：非法 largesize → 坏盒 → Unknown（lo 任意）
  let bad0 = ib_ftyp64(0x80000000L, 0L, b"3gp6")
  assert_eq(bad0[8:16].to_owned(), b"\x80\x00\x00\x00\x00\x00\x00\x00")
  assert_eq(ib_kind(bad0), "unknown")
  let bad24 = ib_ftyp64(0x80000000L, 0x24L, b"3gp6")
  assert_eq(bad24[8:16].to_owned(), b"\x80\x00\x00\x00\x00\x00\x00\x24")
  assert_eq(ib_kind(bad24), "unknown")
  // 扩展头声明 20（< 24 最小体）而数据给足：头 16 + 主 4 + minor 4 + 兼容 4 + 填充 16 = 44 字节，窗口足够也拒绝
  let short_decl = ib_ftyp64(0L, 20L, b"3gp6", compat=b"isom") + ib_pad(16)
  assert_eq(short_decl.length(), 44)
  assert_eq(ib_kind(short_decl), "unknown")
  // 对照：声明 24 恰最小体、数据给足 → 认主品牌
  let ok24 = ib_ftyp64(0L, 24L, b"3gp6") + ib_pad(16)
  assert_eq(@moodiainfo.sniff(ok24), @moodiainfo.Isobmff(["3gp6"]))
}

///|
test "3）相邻盒伪 qt 与 minor=qt 不抢标签：主品牌 isom + minor 'qt  ' + 兼容 isom → MP4；后续盒首 4 字节 'qt  ' 在盒外不读" {
  // minor_version（盒体第 5–8 字节）写成 "qt  "——不是品牌
  let f = ib_ftyp32(20, b"isom", minor=b"qt  ", compat=b"isom") +
    b"qt  \x00\x00\x00\x08free"
  assert_eq(ib_label(f), "MP4")
  assert_eq(@moodiainfo.sniff(f), @moodiainfo.Isobmff(["isom", "isom"]))
  // 下一个盒的前 4 字节恰好是 "qt  "（size 字段伪 qt）——在 ftyp 外不读
  let f2 = ib_ftyp32(24, b"isom", compat=b"isomiso2") +
    b"qt  moov\x00\x00\x00\x08"
  assert_eq(ib_label(f2), "MP4")
  // 真 qt 在兼容品牌里仍算 QuickTime（旧约定保留）
  let f3 = ib_ftyp32(28, b"mp42", compat=b"mp42isomqt  ")
  assert_eq(ib_label(f3), "QuickTime")
}

///|
test "4）M4A / M4V / QT / HEIF / AVIF 回归（普通头）" {
  assert_eq(ib_label(ib_ftyp32(20, b"M4A ")), "M4A")
  assert_eq(ib_label(ib_ftyp32(20, b"M4V ")), "M4V")
  assert_eq(ib_label(ib_ftyp32(20, b"qt  ")), "QuickTime")
  assert_eq(ib_label(ib_ftyp32(20, b"heic")), "HEIF")
  assert_eq(ib_label(ib_ftyp32(20, b"mif1")), "HEIF")
  assert_eq(ib_label(ib_ftyp32(20, b"avif")), "AVIF")
  assert_eq(ib_label(ib_ftyp32(20, b"isom")), "MP4")
}

///|
test "5）头最小长度：32 位头恰 16 可读；15 → Unknown；16 头（size=1）恰 24 可读；23 → Unknown；扩展头 16 字节本身不全 → Unknown" {
  // 32 位：16 字节 = 头 8 + major 4 + minor 4
  let ok16 = ib_ftyp32(16, b"isom")
  assert_eq(ok16.length(), 16)
  assert_eq(ib_label(ok16), "MP4")
  assert_eq(@moodiainfo.sniff(ok16), @moodiainfo.Isobmff(["isom"]))
  let bad15 = ib_cut(ib_ftyp32(15, b"isom"), 15)
  assert_eq(bad15.length(), 15)
  assert_eq(ib_kind(bad15), "unknown")
  // 64 位头：24 字节 = 头 16 + major 4 + minor 4
  let ok24 = ib_ftyp64(0L, 24L, b"isom")
  assert_eq(ok24.length(), 24)
  assert_eq(ib_label(ok24), "MP4")
  assert_eq(@moodiainfo.sniff(ok24), @moodiainfo.Isobmff(["isom"]))
  let bad23 = ib_cut(ib_ftyp64(0L, 24L, b"isom"), 23)
  assert_eq(bad23.length(), 23)
  assert_eq(ib_kind(bad23), "unknown")
  // 扩展头只给了 12 字节 → Unknown
  let bad12 = ib_cut(ib_ftyp64(0L, 24L, b"isom"), 12)
  assert_eq(ib_kind(bad12), "unknown")
}

///|
test "6）非法短声明 2–15 → Unknown（不回退全窗）；声明 0 → 到尾；声明 1 但 16 字节头体不足 → Unknown" {
  for s in [2, 3, 7, 9, 15] {
    let f = ib_ftyp32(s, b"isom", compat=b"isomiso2")
    assert_eq(ib_kind(f), "unknown", msg="size=\{s}")
  }
  // 8..15 也不回退全窗（头长 ≥ 8 但不足最小体）
  for s in [8, 12] {
    let f = ib_ftyp32(s, b"isom", compat=b"isomiso2")
    assert_eq(ib_kind(f), "unknown", msg="size=\{s}")
  }
  // size=0：声明到尾，尾 ≥16 可读
  let z = ib_ftyp32(0, b"isom", compat=b"isomiso2")
  assert_eq(ib_label(z), "MP4")
  assert_eq(@moodiainfo.sniff(z), @moodiainfo.Isobmff(["isom", "isom", "iso2"]))
  // size=0 尾恰 16
  let z16 = ib_ftyp32(0, b"isom")
  assert_eq(z16.length(), 16)
  assert_eq(@moodiainfo.sniff(z16), @moodiainfo.Isobmff(["isom"]))
  // size=0 尾 < 16（12 字节：头 8 + major 4，minor 不全）→ Unknown
  let z12 = ib_cut(ib_ftyp32(0, b"isom"), 12)
  assert_eq(ib_kind(z12), "unknown")
}

///|
test "7）正常短窗：声明大于数据仍认已见品牌；只认可见范围内完整的 4 字节；末尾不足 4 字节的不读" {
  // 声明 100，数据 8+4+4+4+3 = 23 → 兼容只认 1 个（iso2），末尾 3 字节 avc 不读
  let f = ib_ftyp32(100, b"isom", compat=b"iso2avc")
  assert_eq(f.length(), 23)
  assert_eq(@moodiainfo.sniff(f), @moodiainfo.Isobmff(["isom", "iso2"]))
  // 声明 100，数据 19（头 8 + major 4 + minor 4 + 3）→ 只有主品牌
  let f2 = ib_cut(ib_ftyp32(100, b"isom", compat=b"iso"), 19)
  assert_eq(@moodiainfo.sniff(f2), @moodiainfo.Isobmff(["isom"]))
  // 声明 20（= 8+4+4+4），数据 23（多出 3 字节）：只读到声明末，多的不读
  let f3 = ib_ftyp32(20, b"isom", compat=b"iso2xxx")
  assert_eq(@moodiainfo.sniff(f3), @moodiainfo.Isobmff(["isom", "iso2"]))
}

///|
test "8）错位反例：数据前置 1 KiB 垃圾直接 sniff → ftyp 不在 0 → Unknown（sniff 只看视图起点）；真 ftyp 单独仍 MP4" {
  let garbage = ib_pad(1024)
  let f = ib_ftyp32(16, b"isom")
  assert_eq(ib_kind(garbage + f), "unknown")
  assert_eq(ib_label(f), "MP4")
}

///|
test "8b）非零起点 BytesView：完整数据 = 前哨兵 qt + ftyp（偏移 1024）+ 后哨兵 qt；传入 data[1024:1024+n] 视图 → 普通 / 扩展头各自正确，视图截断绝不越入外侧 qt" {
  // 前后哨兵都写 "qt  "：若品牌读取越出视图，会把哨兵当兼容品牌 → label 变 QuickTime
  let pre = b"qt  " + ib_pad(1020)
  let post = b"qt  " + ib_pad(28)
  // 普通 32 位头：主 isom + minor + 兼容 iso2（总 20）；视图 = 恰 20
  let f32 = ib_ftyp32(20, b"isom", compat=b"iso2")
  let full32 = pre + f32 + post
  let view32 = full32[1024:1044]
  assert_eq(view32.length(), 20)
  assert_eq(@moodiainfo.sniff(view32), @moodiainfo.Isobmff(["isom", "iso2"]))
  assert_eq(@moodiainfo.sniff(view32).label(), "MP4")
  // 视图截断到 18（兼容 iso2 只剩 2 字节）：只认主品牌；不越入后哨兵 qt
  let cut32 = full32[1024:1042]
  assert_eq(
    @moodiainfo.sniff(cut32),
    @moodiainfo.Isobmff(["isom"]),
    msg="截断视图只认主品牌，不读后哨兵",
  )
  assert_eq(@moodiainfo.sniff(cut32).label(), "MP4")
  // 扩展 64 位头：主 3gp6 + minor + 兼容 isom（总 16+4+4+4 = 28）；视图 = 恰 28
  let f64 = ib_ftyp64(0L, 28L, b"3gp6", compat=b"isom")
  let full64 = pre + f64 + post
  let view64 = full64[1024:1052]
  assert_eq(view64.length(), 28)
  assert_eq(@moodiainfo.sniff(view64), @moodiainfo.Isobmff(["3gp6", "isom"]))
  assert_eq(@moodiainfo.sniff(view64).label(), "3GP")
  // 截断到 25（兼容 isom 只剩 1 字节）：只认主 3gp6；不越入后哨兵 qt
  let cut64 = full64[1024:1049]
  assert_eq(
    @moodiainfo.sniff(cut64),
    @moodiainfo.Isobmff(["3gp6"]),
    msg="截断扩展头视图只认主品牌，不读后哨兵",
  )
  assert_eq(@moodiainfo.sniff(cut64).label(), "3GP")
  // 声明 1000（> 视图）但视图恰 20：短窗认已见，仍不越入后哨兵
  let fbig = ib_ftyp32(1000, b"isom", compat=b"iso2")
  let fullbig = pre + fbig + post
  let viewbig = fullbig[1024:1044]
  assert_eq(@moodiainfo.sniff(viewbig), @moodiainfo.Isobmff(["isom", "iso2"]))
}

///|
test "9）无 ftyp 早期 QuickTime：moov 在前 → Isobmff([]) → QuickTime（旧约定保留，不经 ftyp_brands）" {
  let f = b"\x00\x00\x00\x08moov" + ib_pad(64)
  assert_eq(ib_label(f), "QuickTime")
  assert_eq(@moodiainfo.sniff(f), @moodiainfo.Isobmff([]))
}

///|
test "10）其它容器不受影响：RIFF / EBML / OggS / fLaC / ID3 起点仍先返回" {
  assert_eq(ib_label(b"RIFF\x00\x00\x00\x10WAVE"), "WAV")
  assert_eq(ib_label(b"\x1A\x45\xDF\xA3" + ib_pad(32)), "EBML")
  assert_eq(ib_label(b"OggS" + ib_pad(24)), "Ogg")
  assert_eq(ib_label(b"fLaC" + ib_pad(32)), "FLAC")
  assert_eq(ib_label(b"ID3\x04\x00\x00" + ib_pad(32)), "MP3")
}

///|
test "11）32 位声明 0xFFFFFFFF（高位全 1）：按短窗只认可见完整品牌，不溢出、不回退" {
  let f = b"\xFF\xFF\xFF\xFFftypisom\x00\x00\x00\x00iso2"
  assert_eq(@moodiainfo.sniff(f), @moodiainfo.Isobmff(["isom", "iso2"]))
  assert_eq(ib_label(f), "MP4")
}
