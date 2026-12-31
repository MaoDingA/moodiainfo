///|
// mkvapps1 白盒：Info > MuxingApp / WritingApp 的文本总预算（mkv_max_text_total，与 SimpleTag / Chapters 共用）、
// 读量、SeekHead 定位 + webm DocType 下不重复出标签。夹具用 mkv_fixture_wbtest 的编码器与 mkf_run。

///|
/// Info 体（只要 MuxingApp / WritingApp / Title 等额外元素，不写 TimestampScale / Duration）。
fn mka_info_body(extra : Bytes) -> Bytes {
  extra
}

///|
test "mkvapps 预算：剩余量恰满 → 收、预算归零；差 1 → 整条不报、预算归零；剩余 0 → 不报" {
  let body = mka_info_body(mkf_el(0x4D80, b"abcde"))
  // 恰满：5 字节对 5 字节预算
  let p1 = mkv_plan_new(100L)
  p1.text_left = 5
  mkv_parse_info(body, 0, body.length(), p1)
  assert_eq(p1.info.muxing, Some("abcde"))
  assert_eq(p1.text_left, 0)
  // 差 1：5 字节对 4 字节预算 → 放不进，整条不报，预算归零（与 SimpleTag 同口径）
  let p2 = mkv_plan_new(100L)
  p2.text_left = 4
  mkv_parse_info(body, 0, body.length(), p2)
  assert_eq(p2.info.muxing, None)
  assert_eq(p2.text_left, 0)
  // 剩余 0
  let p3 = mkv_plan_new(100L)
  p3.text_left = 0
  mkv_parse_info(body, 0, body.length(), p3)
  assert_eq(p3.info.muxing, None)
  assert_eq(p3.text_left, 0)
}

///|
test "mkvapps 预算：非法 UTF-8 换 U+FFFD 后的膨胀也扣——3 个坏字节变 9 字节：预算 9 收、预算 5 不报" {
  let body = mka_info_body(mkf_el(0x5741, b"\xFF\xFF\xFF"))
  let p1 = mkv_plan_new(100L)
  p1.text_left = 9
  mkv_parse_info(body, 0, body.length(), p1)
  assert_eq(p1.info.writing, Some("\u{FFFD}\u{FFFD}\u{FFFD}"))
  assert_eq(p1.text_left, 0)
  // 预算 5：3 字节放得进（剩 2），膨胀多出 6 字节放不进 → 整条不报、归零
  let p2 = mkv_plan_new(100L)
  p2.text_left = 5
  mkv_parse_info(body, 0, body.length(), p2)
  assert_eq(p2.info.writing, None)
  assert_eq(p2.text_left, 0)
}

///|
test "mkvapps 预算：Info 与 Tags 合计——MuxingApp 吃掉 5，两条 SimpleTag 只收得下第一条（第二条值 4 字节放不进 → 整条不收）" {
  let info_body = mka_info_body(mkf_el(0x4D80, b"abcde"))
  let p = mkv_plan_new(100L)
  p.text_left = 10
  mkv_parse_info(info_body, 0, info_body.length(), p)
  assert_eq(p.info.muxing, Some("abcde"))
  assert_eq(p.text_left, 5)
  let tags_body = mkf_tag(simple=mkf_simple_tag("n", string=Some("v"))) +
    mkf_tag(simple=mkf_simple_tag("n", string=Some("wxyz")))
  mkv_parse_tags(tags_body, 0, tags_body.length(), 0L, p)
  // 第一条：名 1 + 值 1 → 收（剩 3）；第二条：名 1（剩 2），值 4 放不进 → 不收、归零
  assert_eq(p.tags.length(), 1)
  assert_eq((p.tags[0].key, p.tags[0].value), ("n", "v"))
  assert_eq(p.text_left, 0)
}

///|
test "mkvapps 读量：带 MuxingApp / WritingApp 的文件与同长度对照（两个多出来的 Title，被忽略）读取序列与字节数逐一相同" {
  let apps = mkf_el(0x4D80, b"libmatroska-0.4.3") +
    mkf_el(0x5741, b"mkvmerge-0.3.3")
  let filler = mkf_el(0x7BA9, b"libmatroska-0.4.3") +
    mkf_el(0x7BA9, b"mkvmerge-0.3.3")
  assert_eq(apps.length(), filler.length())
  let base = mkf_el(0x7BA9, b"T")
  let (r0, run0) = mkf_run_bytes(
    mkf_file(mkf_info(scale=Some(1000000L), duration=None, extra=base + filler)),
  )
  let (r1, run1) = mkf_run_bytes(
    mkf_file(mkf_info(scale=Some(1000000L), duration=None, extra=base + apps)),
  )
  assert_eq(run1.reads, run0.reads)
  assert_eq((run1.bytes, run1.oob.length()), (run0.bytes, 0))
  assert_eq(mkf_tag_pairs(r0), [("Title", "T")])
  assert_eq(mkf_tag_pairs(r1), [
    ("Title", "T"),
    ("MuxingApp", "libmatroska-0.4.3"),
    ("WritingApp", "mkvmerge-0.3.3"),
  ])
}

///|
test "mkvapps SeekHead 定位 + webm DocType：Info / Tags 由 Seek 条目定位后再线性走读，标签各出一次不重复，读取落在两个目标头上" {
  let info = mkf_info(
    scale=Some(1000000L),
    duration=None,
    extra=mkf_el(0x7BA9, b"T") + mkf_el(0x4D80, b"M") + mkf_el(0x5741, b"W"),
  )
  let tracks = mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L)))
  let tags = mkf_tags(
    mkf_tag(simple=mkf_simple_tag("BENEATH", string=Some("b1"))),
  )
  let sh_len = mkf_seekhead(mkf_seek(0x1549A966, 0L) + mkf_seek(0x1254C367, 0L))
    .length()
    .to_int64()
  let cluster = mkf_el_unknown(0x1F43B675, Bytes::makei(200, fn(_) { b'\xAB' }))
  let pos_info = sh_len + cluster.length().to_int64()
  let pos_tracks = pos_info + info.length().to_int64()
  let pos_tags = pos_tracks + tracks.length().to_int64()
  let seg_body = mkf_seekhead(
      mkf_seek(0x1549A966, pos_info) + mkf_seek(0x1254C367, pos_tags),
    ) +
    cluster +
    info +
    tracks +
    tags
  let file = mkf_ebml("webm") + mkf_segment(seg_body)
  let (r, run) = mkf_run_bytes(file, container=Matroska("webm"))
  assert_eq(r.container, Matroska("webm"))
  // 四条各一次：Title / MuxingApp / WritingApp（Info 体内顺序）→ SimpleTag；Seek 定位 + 线性走读没重复
  assert_eq(mkf_tag_pairs(r), [
    ("Title", "T"),
    ("MuxingApp", "M"),
    ("WritingApp", "W"),
    ("BENEATH", "b1"),
  ])
  let seg_start = mkf_ebml("webm").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  assert_true(run.reads.contains((seg_start + pos_info, 2)))
  assert_true(run.reads.contains((seg_start + pos_tags, 2)))
}
