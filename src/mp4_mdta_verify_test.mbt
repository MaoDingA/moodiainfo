///|
// mdta 多表语义聚焦黑盒（交接补证）：mp4_tags.mbt 的 mdta **多表语义**聚焦黑盒，
// 只走公开 probe、只加测试不改产品；助手复用 mp4_mdta_test（md_*）/ mp4_tags_test（tg_*）/ trex_bitrate_test（box / be32 / zeros / ftyp /
// mvhd / tkhd / mdhd / hdlr / st2_* / stts_box / stsz_box）/ probe_bounds_test（vr_short）。
// 覆盖原需求点名五项：① 两 meta 用相同索引不同键 → 各认各的 keys，不串；② 一个表损坏不能借邻表的 keys；③ 两个 meta 累计超 128 → 封顶 128
// 且顺序 = moov 子盒出现序；④ 多轨：trak 内的 meta 不算影片标签、moov 级照记；⑤ 短读（每次 ≤ 100 字节）仍按同一结果解、不崩。
// 依据同 mp4_mdta_test 头注（Apple QTFF metadata atoms / MP4RA 登记；FullBox 形与 udta 位置非 Apple 正例）。

///|
/// meta A：moov 直接子盒、Apple 普通盒形，keys 1 = com.apple.quicktime.title
fn mv_metaA(keys : Bytes, items : Bytes) -> Bytes {
  md_meta_plain(md_hdlr() + keys + md_ilst(items))
}

///|
/// meta B：moov/udta 内、FullBox 形（非 Apple 正例），keys 1 = com.apple.quicktime.description（与 A 同索引、不同键）
fn mv_udta_metaB(keys : Bytes, items : Bytes) -> Bytes {
  box("udta", md_meta_full(md_hdlr() + keys + md_ilst(items)))
}

///|
/// 一键 keys 表
fn mv_keys1(name : Bytes) -> Bytes {
  md_keys(md_key(b"mdta", name), count=1)
}

///|
/// 坏 keys（第二条 key_size 7 < 8 → 整表不解）
fn mv_keys_bad(name : Bytes) -> Bytes {
  md_keys(md_key(b"mdta", name) + md_key(b"mdta", b"j", size=7), count=2)
}

///|
/// n 个条目（同一键索引 1），值 = prefix + 序号
fn mv_items(n : Int32, prefix : String) -> Bytes {
  let mut out = b""
  for i in 0..<n {
    out = out + md_item(1, tg_data(1, @utf8.encode(prefix + i.to_string())))
  }
  out
}

///|
/// 与 tg_file 同形的一条 trak（可带 trak 内 udta）
fn mv_trak(udta : Bytes) -> Bytes {
  box(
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
    udta,
  )
}

///|
async test "mp4mdta_verify ① 两 meta 用相同索引不同键：moov/meta（普通盒，keys 1 = title → \"A\"）+ moov/udta/meta（FullBox，keys 1 = description → \"B\"）→ 两条各认各的键，按 moov 子盒序；udta 在前则序反过来" {
  let a = probe_bytes(
    tg_file(
      mv_metaA(
        mv_keys1(b"com.apple.quicktime.title"),
        md_item(1, tg_data(1, b"A")),
      ) +
      mv_udta_metaB(
        mv_keys1(b"com.apple.quicktime.description"),
        md_item(1, tg_data(1, b"B")),
      ),
    ),
  )
  assert_eq(tg_tags(a).length(), 2)
  assert_eq(tg_kv(a, 0), ("com.apple.quicktime.title", "A"))
  assert_eq(tg_kv(a, 1), ("com.apple.quicktime.description", "B"))
  let b = probe_bytes(
    tg_file(
      box(
        "udta",
        md_meta_full(
          md_hdlr() +
          mv_keys1(b"com.apple.quicktime.description") +
          md_ilst(md_item(1, tg_data(1, b"B"))),
        ),
      ) +
      mv_metaA(
        mv_keys1(b"com.apple.quicktime.title"),
        md_item(1, tg_data(1, b"A")),
      ),
    ),
  )
  assert_eq(tg_tags(b).length(), 2)
  assert_eq(tg_kv(b, 0), ("com.apple.quicktime.description", "B"))
  assert_eq(tg_kv(b, 1), ("com.apple.quicktime.title", "A"))
}

///|
async test "mp4mdta_verify ② 一个表损坏不能借邻表：meta A 坏 keys（value \"bad\"）+ udta meta B 好 keys（value \"good\"）→ 只有 B 的一条 \"good\"；反过来只有 A 的一条；A 的坏表不因邻表 keys 而被解" {
  let a = probe_bytes(
    tg_file(
      mv_metaA(
        mv_keys_bad(b"com.apple.quicktime.title"),
        md_item(1, tg_data(1, b"bad")),
      ) +
      mv_udta_metaB(
        mv_keys1(b"com.apple.quicktime.description"),
        md_item(1, tg_data(1, b"good")),
      ),
    ),
  )
  assert_eq(tg_tags(a).length(), 1)
  assert_eq(tg_kv(a, 0), ("com.apple.quicktime.description", "good"))
  let b = probe_bytes(
    tg_file(
      mv_metaA(
        mv_keys1(b"com.apple.quicktime.title"),
        md_item(1, tg_data(1, b"good")),
      ) +
      mv_udta_metaB(
        mv_keys_bad(b"com.apple.quicktime.description"),
        md_item(1, tg_data(1, b"bad")),
      ),
    ),
  )
  assert_eq(tg_tags(b).length(), 1)
  assert_eq(tg_kv(b, 0), ("com.apple.quicktime.title", "good"))
}

///|
async test "mp4mdta_verify ③ 两个 meta 累计超 128：meta A 100 条 + udta meta B 50 条 → 共 128（封顶），前 100 条键 title、后 28 条键 description（A99 → B0 … B27）" {
  let r = probe_bytes(
    tg_file(
      mv_metaA(mv_keys1(b"com.apple.quicktime.title"), mv_items(100, "A")) +
      mv_udta_metaB(
        mv_keys1(b"com.apple.quicktime.description"),
        mv_items(50, "B"),
      ),
    ),
  )
  let t = tg_tags(r)
  assert_eq(t.length(), 128)
  assert_eq((t[0].key, t[0].value), ("com.apple.quicktime.title", "A0"))
  assert_eq((t[99].key, t[99].value), ("com.apple.quicktime.title", "A99"))
  assert_eq(
    (t[100].key, t[100].value),
    ("com.apple.quicktime.description", "B0"),
  )
  assert_eq(
    (t[127].key, t[127].value),
    ("com.apple.quicktime.description", "B27"),
  )
}

///|
async test "mp4mdta_verify ④ 多轨隔离：两条 trak 各带 trak/udta/meta(mdta)（值 \"t1\" / \"t2\"）+ moov 级 meta（值 \"top\"）→ 两条轨、影片标签只有 \"top\" 一条" {
  let inside1 = box(
    "udta",
    md_meta_plain(
      md_hdlr() +
      mv_keys1(b"com.apple.quicktime.title") +
      md_ilst(md_item(1, tg_data(1, b"t1"))),
    ),
  )
  let inside2 = box(
    "udta",
    md_meta_full(
      md_hdlr() +
      mv_keys1(b"com.apple.quicktime.title") +
      md_ilst(md_item(1, tg_data(1, b"t2"))),
    ),
  )
  let data = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      mv_trak(inside1) +
      mv_trak(inside2) +
      mv_metaA(
        mv_keys1(b"com.apple.quicktime.title"),
        md_item(1, tg_data(1, b"top")),
      ),
    )
  let r = probe_bytes(data)
  assert_eq(r.tracks.length(), 2)
  assert_eq(tg_tags(r).length(), 1)
  assert_eq(tg_kv(r, 0), ("com.apple.quicktime.title", "top"))
}

///|
/// 短读场景的同一内存文件：ftyp + moov[mvhd, trak, meta1（Apple 形，值 "first"）, udta(meta2 FullBox 形，值 "second")]；
/// 返回 (文件, mvhd 长, trak 长, meta1 长)——切点由此推导，不按观察回填
fn mvr_short_file() -> (Bytes, Int32, Int32, Int32) {
  let mv = mvhd(1000, 1000)
  let tr = mv_trak(b"")
  let m1 = mv_metaA(
    mv_keys1(b"com.apple.quicktime.title"),
    md_item(1, tg_data(1, b"first")),
  )
  let m2 = box(
    "udta",
    md_meta_full(
      md_hdlr() +
      mv_keys1(b"com.apple.quicktime.description") +
      md_ilst(md_item(1, tg_data(1, b"second"))),
    ),
  )
  (
    ftyp() + box("moov", mv + tr + m1 + m2),
    mv.length(),
    tr.length(),
    m1.length(),
  )
}

///|
/// 短读切点推导（不按观察回填）：moov 体只发一次读（probe.mbt 的 probe_read_window，短读不补读）；mp4.mbt 对 moov 体没读全只记 moov_unread，
/// 解析按**实际读到的字节**走（iso_parse_moov_infos / iso_parse_moov_tags 的 end = b.length()）；iso_tag_walk 遇到声明长越过实际尾的盒即停
/// （mp4_tags.mbt），所以切在盒中间的 meta 整个不访、不报残缺，切点恰在盒尾的 meta 照访。三种切点：
///   ① 100 字节：mvhd + trak 都没读完 → trak 不完整 → 0 轨 0 标签；
///   ② 恰在 meta1 尾切（cap1 = mvhd + trak + meta1）→ trak 完整、meta1 完整、meta2 没读到 → 1 轨、只报第一张；
///  ③ cap1 − 1：meta1 少一字节 → 不访；meta2 也没读到 → 1 轨、0 条（不借邻表）。切点用实际字节证明：cap1 前 5 字节 = meta1 的值 "first"，
///   cap1 起 4 字节后是第二个顶层子盒 udta 的四字类型。
async test "mp4mdta_verify ⑤ 短读三切点：不限读 1 轨 2 条；100 字节 → 0 轨 0 条；恰在第一张 meta 尾切 → 1 轨只报第一张；少一字节 → 1 轨 0 条不报残缺" {
  let (data, mv_len, tr_len, m1_len) = mvr_short_file()
  let full = probe_bytes(data)
  assert_eq((full.tracks.length(), tg_tags(full).length()), (1, 2))
  assert_eq(tg_kv(full, 0), ("com.apple.quicktime.title", "first"))
  assert_eq(tg_kv(full, 1), ("com.apple.quicktime.description", "second"))
  let body_at = ftyp().length() + 8
  let cap1 = mv_len + tr_len + m1_len
  // 切点证明（文件实际字节）：cap1 之前是 meta1 的值，cap1 之后紧接 udta 盒类型
  assert_eq(data[body_at + cap1 - 5:body_at + cap1].to_owned(), b"first")
  assert_eq(data[body_at + cap1 + 4:body_at + cap1 + 8].to_owned(), b"udta")
  assert_true(mv_len + tr_len > 100)
  let r100 = @moodiainfo.probe(vr_short(data, 100))
  assert_eq((r100.tracks.length(), tg_tags(r100).length()), (0, 0))
  let rd1 = vr_short(data, cap1)
  let r1 = @moodiainfo.probe(rd1)
  assert_eq((r1.tracks.length(), tg_tags(r1).length()), (1, 1))
  assert_eq(tg_kv(r1, 0), ("com.apple.quicktime.title", "first"))
  let rd2 = vr_short(data, cap1 - 1)
  let r2 = @moodiainfo.probe(rd2)
  assert_eq((r2.tracks.length(), tg_tags(r2).length()), (1, 0))
}
