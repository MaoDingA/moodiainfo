///|
// MP4/MOV 全局文本标签（mp4tags1）黑盒：只走公开 probe。两种真布局按 14 件原字节（验证记录/05_samples/12）手抄：
//   A. ffmpeg / iTunes：moov/udta/meta(ver 0)/hdlr(ver 0, pre_defined 0, mdir)/ilst/©too/data(type 1, locale 0) = "Lavf63.1.102"
//   B. QuickTime 传统：moov/udta/©swr（16 位字节长 0x000C + 16 位语言 0x55C4 + UTF-8 "Lavf63.1.102"）
// 助手 box / be16 / be32 / zeros / ftyp / mvhd / tkhd / mdhd / hdlr / c1_big_box 在 trex_bitrate_test.mbt / mp4_colr_test.mbt，vr_* 在 probe_bounds_test.mbt。

///|
fn tg_hdlr(handler : Bytes, ver~ : Int32 = 0) -> Bytes {
  box("hdlr", be32(ver << 24) + zeros(4) + handler + zeros(12) + b"\x00")
}

///|
fn tg_data(dtype : Int32, payload : Bytes) -> Bytes {
  box("data", be32(dtype) + zeros(4) + payload)
}

///|
fn tg_item(key : Bytes, datas : Bytes) -> Bytes {
  be32(8 + datas.length()) + key + datas
}

///|
fn tg_meta(
  children : Bytes,
  hdlr~ : Bytes = tg_hdlr(b"mdir"),
  ver~ : Int32 = 0,
) -> Bytes {
  box("meta", be32(ver << 24) + hdlr + box("ilst", children))
}

///|
/// QuickTime 传统文本盒：字节长 + 语言 0x55C4(und) + 文本；len 可改（核字节长与体剩余不一致）
fn tg_qt(key : Bytes, text : Bytes, len~ : Int32 = -1) -> Bytes {
  let n = if len < 0 { text.length() } else { len }
  be32(8 + 4 + text.length()) + key + be16(n) + be16(0x55C4) + text
}

///|
/// 一条视频轨 + moov 末尾自定（udta / meta）；trak 内也可自定
fn tg_file(moov_tail : Bytes, trak_udta~ : Bytes = b"") -> Bytes {
  let trak = box(
    "trak",
    tkhd(1) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      hdlr("vide") +
      box(
        "minf",
        box(
          "stbl",
          st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
        ),
      ),
    ) +
    trak_udta,
  )
  ftyp() + box("moov", mvhd(1000, 1000) + trak + moov_tail)
}

///|
fn tg_ffmpeg_udta() -> Bytes {
  // 14 件里的 ffmpeg 布局：udta(97) / meta(89) / hdlr(33, mdir) / ilst(44) / ©too(36) / data(28, type 1) "Lavf63.1.102"
  box("udta", tg_meta(tg_item(b"\xA9too", tg_data(1, b"Lavf63.1.102"))))
}

///|
fn tg_tags(r : @moodiainfo.Report) -> Array[@moodiainfo.Tag] {
  r.tags
}

///|
fn tg_kv(r : @moodiainfo.Report, i : Int32) -> (String, String) {
  (r.tags[i].key, r.tags[i].value)
}

///|
async test "mp4tags1 真布局（按 14 件原字节手抄）：ffmpeg moov/udta/meta/hdlr(mdir)/ilst/©too/data(type 1) → ©too = Lavf63.1.102（键按原始字节、0xA9 记 ©）；QuickTime moov/udta/©swr(len 12, lang und, UTF-8) → ©swr = Lavf63.1.102；JSON 键值原样；无 udta → tags 空" {
  let a = probe_bytes(tg_file(tg_ffmpeg_udta()))
  assert_eq(tg_tags(a).length(), 1)
  assert_eq(tg_kv(a, 0), ("\u{00A9}too", "Lavf63.1.102"))
  let ja = a.to_json_string(indent=0)
  assert_true(ja.contains("\u{00A9}too"))
  assert_true(ja.contains("Lavf63.1.102"))
  let b = probe_bytes(tg_file(box("udta", tg_qt(b"\xA9swr", b"Lavf63.1.102"))))
  assert_eq(tg_kv(b, 0), ("\u{00A9}swr", "Lavf63.1.102"))
  assert_eq(tg_tags(probe_bytes(tg_file(b""))).length(), 0)
  // 轨数 / 时长不受标签影响
  assert_eq((a.tracks.length(), b.tracks.length()), (1, 1))
  assert_eq(
    vc2_vc(a, 0).duration,
    vc2_vc(probe_bytes(tg_file(b"")), 0).duration,
  )
}

///|
async test "mp4tags1 键 / 多 data / 重复键顺序 / UTF-16 / 自由格式 / 二进制跳过：©nam UTF-8、©ART UTF-16BE BOM、©alb 两个 data 按序两条、©cmt 重复两条按序、---- 里的 data 照记、covr(13)/trkn(0) 跳过；meta 直接挂 moov 也认；largesize 头的 meta 照读" {
  // "艺术家" 的 UTF-16BE：艺 U+827A / 术 U+672F / 家 U+5BB6，前缀 BOM FE FF
  let art = b"\xFE\xFF" + be16(0x827A) + be16(0x672F) + be16(0x5BB6)
  let ilst = tg_item(b"\xA9nam", tg_data(1, @utf8.encode("标题"))) +
    tg_item(b"\xA9ART", tg_data(2, art)) +
    tg_item(
      b"\xA9alb",
      tg_data(1, @utf8.encode("专辑A")) + tg_data(1, @utf8.encode("专辑B")),
    ) +
    tg_item(b"\xA9cmt", tg_data(1, @utf8.encode("一"))) +
    tg_item(b"covr", tg_data(13, b"\xFF\xD8\xFF")) +
    tg_item(b"trkn", tg_data(0, be32(0) + be32(3))) +
    tg_item(b"\xA9cmt", tg_data(1, @utf8.encode("二"))) +
    tg_item(
      b"----",
      box("mean", b"com.apple.iTunes") + box("name", b"x") + tg_data(1, b"free"),
    )
  let r = probe_bytes(tg_file(box("udta", tg_meta(ilst))))
  assert_eq(tg_tags(r).length(), 7)
  assert_eq(tg_kv(r, 0), ("\u{00A9}nam", "标题"))
  assert_eq(tg_kv(r, 1), ("\u{00A9}ART", "艺术家"))
  assert_eq(tg_kv(r, 2), ("\u{00A9}alb", "专辑A"))
  assert_eq(tg_kv(r, 3), ("\u{00A9}alb", "专辑B"))
  assert_eq(tg_kv(r, 4), ("\u{00A9}cmt", "一"))
  assert_eq(tg_kv(r, 5), ("\u{00A9}cmt", "二"))
  assert_eq(tg_kv(r, 6), ("----", "free"))
  // 自由格式单独
  let r2 = probe_bytes(
    tg_file(
      box(
        "udta",
        tg_meta(tg_item(b"----", box("mean", b"m") + tg_data(1, b"free"))),
      ),
    ),
  )
  assert_eq(tg_kv(r2, 0), ("----", "free"))
  // meta 直接挂 moov
  let r3 = probe_bytes(
    tg_file(tg_meta(tg_item(b"\xA9nam", tg_data(1, b"direct")))),
  )
  assert_eq(tg_kv(r3, 0), ("\u{00A9}nam", "direct"))
  // largesize 头的 meta
  let r4 = probe_bytes(
    tg_file(
      box(
        "udta",
        c1_big_box(
          b"meta",
          be32(0) +
          tg_hdlr(b"mdir") +
          box("ilst", tg_item(b"\xA9nam", tg_data(1, b"big"))),
        ),
      ),
    ),
  )
  assert_eq(tg_kv(r4, 0), ("\u{00A9}nam", "big"))
}

///|
async test "mp4tags1 作用域隔离：trak 内的 udta/©nam 与 trak 内的 meta/ilst 都不算影片标签；moov 顶层 udta 照记" {
  let inside = box(
    "udta",
    tg_qt(b"\xA9nam", b"trak-level") +
    tg_meta(tg_item(b"\xA9ART", tg_data(1, b"trak-artist"))),
  )
  let a = probe_bytes(tg_file(b"", trak_udta=inside))
  assert_eq(tg_tags(a).length(), 0)
  let b = probe_bytes(tg_file(tg_ffmpeg_udta(), trak_udta=inside))
  assert_eq(tg_tags(b).length(), 1)
  assert_eq(tg_kv(b, 0), ("\u{00A9}too", "Lavf63.1.102"))
}

///|
async test "mp4tags1 meta 规则：meta 版本非 0 / hdlr 版本非 0 / hdlr 短头（体 8）/ 缺 hdlr / 两个 hdlr 不同（mdir→mdta、mdta→mdir）/ 两个 hdlr 同为 mdir → 都不解；hdlr handler 非 mdir（mdta）→ 不解" {
  let ilst = tg_item(b"\xA9nam", tg_data(1, b"x"))
  let cases : Array[Bytes] = [
    tg_meta(ilst, ver=1),
    tg_meta(ilst, hdlr=tg_hdlr(b"mdir", ver=1)),
    tg_meta(ilst, hdlr=box("hdlr", zeros(4) + zeros(4))),
    box("meta", be32(0) + box("ilst", ilst)),
    box(
      "meta",
      be32(0) + tg_hdlr(b"mdir") + tg_hdlr(b"mdta") + box("ilst", ilst),
    ),
    box(
      "meta",
      be32(0) + tg_hdlr(b"mdta") + tg_hdlr(b"mdir") + box("ilst", ilst),
    ),
    box(
      "meta",
      be32(0) + tg_hdlr(b"mdir") + tg_hdlr(b"mdir") + box("ilst", ilst),
    ),
    tg_meta(ilst, hdlr=tg_hdlr(b"mdta")),
  ]
  for c in cases {
    let r = probe_bytes(tg_file(box("udta", c)))
    if tg_tags(r).length() != 0 {
      fail("应不解：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  // 对照：恰一个 mdir hdlr → 解
  assert_eq(
    tg_tags(probe_bytes(tg_file(box("udta", tg_meta(ilst))))).length(),
    1,
  )
}

///|
async test "mp4tags1 越界 / 哨兵 / 嵌套零长 / 损坏编码：udta 声明越过 moov 尾 → 停（整条不报）；ilst 里 item 原始 size=0 → 停（前面的照记、后面的不报）；udta 第一子盒 size=0 → 都不报；moov 子盒 udta size=0 → 停；QT 字节长与体不符 → 不报；type 1 非法 UTF-8 / type 2 无 BOM / UTF-16 孤代理 / 控制字符 / 空值 → 不报" {
  let too = tg_item(b"\xA9too", tg_data(1, b"Lavf"))
  // udta 声明 97 但实际体短 → 越过 moov 尾（moov 按实际长度封盒，所以把 udta 的大小字段改大）
  let udta = box("udta", tg_meta(too))
  let inflated = be32(97) + udta[4:].to_owned()
  let r1 = probe_bytes(
    ftyp() + be32(8 + 100) + b"moov" + (mvhd(1000, 1000) + inflated),
  )
  assert_eq(tg_tags(r1).length(), 0)
  // ilst 里 ©too 正常、第二个 item 原始 size=0（后面还跟着 ©cmt）→ 停在它：只记 ©too
  let zero_item = be32(0) + b"\xA9gen" + tg_data(1, b"z")
  let ilst = too + zero_item + tg_item(b"\xA9cmt", tg_data(1, b"c"))
  let r2 = probe_bytes(tg_file(box("udta", tg_meta(ilst))))
  assert_eq(tg_tags(r2).length(), 1)
  assert_eq(tg_kv(r2, 0), ("\u{00A9}too", "Lavf"))
  // udta 第一子盒 size=0（原始字段）→ 停：不报
  let r3 = probe_bytes(
    tg_file(box("udta", be32(0) + b"\xA9too" + tg_data(1, b"Lavf"))),
  )
  assert_eq(tg_tags(r3).length(), 0)
  // moov 子盒 udta size=0 → 停
  let trak = box(
    "trak",
    tkhd(1) +
    box(
      "mdia",
      mdhd(1000, 1000) +
      hdlr("vide") +
      box(
        "minf",
        box(
          "stbl",
          st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
        ),
      ),
    ),
  )
  let r4 = probe_bytes(
    ftyp() +
    box("moov", mvhd(1000, 1000) + trak + (be32(0) + b"udta" + tg_meta(too))),
  )
  assert_eq(tg_tags(r4).length(), 0)
  // 多层：udta → meta → ilst → ©too 的 data 原始 size=0 → ©too 不报
  let r5 = probe_bytes(
    tg_file(
      box(
        "udta",
        tg_meta(
          tg_item(b"\xA9too", be32(0) + b"data" + be32(1) + zeros(4) + b"Lavf"),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r5).length(), 0)
  // QT 字节长与体不符（声明 5 实际 8）→ 不报
  assert_eq(
    tg_tags(
      probe_bytes(
        tg_file(box("udta", tg_qt(b"\xA9swr", b"Lavf63.1.102", len=5))),
      ),
    ).length(),
    0,
  )
  // 损坏编码
  let bads : Array[Bytes] = [
    tg_item(b"\xA9nam", tg_data(1, b"\xC3\x28")),
    tg_item(b"\xA9nam", tg_data(2, be16(0x0041) + be16(0x0042))),
    tg_item(b"\xA9nam", tg_data(2, b"\xFE\xFF" + be16(0xD800) + be16(0x0041))),
    tg_item(b"\xA9nam", tg_data(1, b"a\x01b")),
    tg_item(b"\xA9nam", tg_data(1, b"")),
  ]
  for bad in bads {
    let r = probe_bytes(tg_file(box("udta", tg_meta(bad))))
    if tg_tags(r).length() != 0 {
      fail("应不报：\{r.tags[0].key} = \{r.tags[0].value}")
    }
  }
  // 对照：同键合法值照报
  assert_eq(
    tg_tags(
      probe_bytes(
        tg_file(box("udta", tg_meta(tg_item(b"\xA9nam", tg_data(1, b"ok"))))),
      ),
    ).length(),
    1,
  )
}

///|
async test "mp4tags1 限额：值含 NUL 的条目不报；纯数字值 129 条 → 只记前 128（按顺序）；单值原始载荷 4097 字节 → 不报、4096 字节 → 照报；超长那条不影响其它" {
  let mut zeros = b""
  for _ in 0..<3 {
    zeros = zeros + tg_item(b"\xA9cmt", tg_data(1, be32(0)))
  }
  assert_eq(
    tg_tags(probe_bytes(tg_file(box("udta", tg_meta(zeros))))).length(),
    0,
  )
  let mut many = b""
  for i in 0..<129 {
    many = many +
      tg_item(b"\xA9cmt", tg_data(1, @utf8.encode(i.to_string() + "-")))
  }
  let r = probe_bytes(tg_file(box("udta", tg_meta(many))))
  assert_eq(tg_tags(r).length(), 128)
  assert_eq(r.tags[0].value, "0-")
  assert_eq(r.tags[127].value, "127-")
  let long_val = Bytes::makei(4097, fn(_) { b'a' })
  let ok_val = Bytes::makei(4096, fn(_) { b'b' })
  let r2 = probe_bytes(
    tg_file(
      box(
        "udta",
        tg_meta(
          tg_item(b"\xA9too", tg_data(1, long_val)) +
          tg_item(b"\xA9cmt", tg_data(1, ok_val)) +
          tg_item(b"\xA9nam", tg_data(1, b"keep")),
        ),
      ),
    ),
  )
  assert_eq(tg_tags(r2).length(), 2)
  assert_eq((r2.tags[0].key, r2.tags[0].value.length()), ("\u{00A9}cmt", 4096))
  assert_eq(r2.tags[1].value, "keep")
}

///|
async test "mp4tags1 短读 / 截断 / I/O：每次最多 7 字节 → 无 moov 无标签不崩；文件截在 udta 中间 → udta 整个越过 → 不报（末字节截断不补猜）；I/O 第 3 次读抛出" {
  let data = tg_file(tg_ffmpeg_udta())
  let off = rg_offset(data, b"udta")
  let r7 = @moodiainfo.probe(vr_short(data, 7))
  assert_eq(tg_tags(r7).length(), 0)
  let cut = data[0:off + 8 + 40].to_owned()
  let rc = @moodiainfo.probe(vr_short(cut, 0))
  assert_eq((rc.tracks.length(), tg_tags(rc).length()), (1, 0))
  let cut1 = data[0:data.length() - 1].to_owned()
  let r1 = @moodiainfo.probe(vr_short(cut1, 0))
  assert_eq(tg_tags(r1).length(), 0)
  try @moodiainfo.probe(vr_fail(data, 3)) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
  // 读量上限：moov 一次读全
  let fl = ftyp().length()
  let moov_len = c2_be32(data[fl:fl + 4].to_owned())
  let vrm = vr_short(data, moov_len)
  let rm = @moodiainfo.probe(vrm)
  assert_eq(tg_tags(rm).length(), 1)
  assert_true(vrm.max_len <= moov_len)
  assert_true(vrm.bytes <= 67108864L)
}
