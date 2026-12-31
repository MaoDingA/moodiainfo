// mkv_info_guard1 白盒：①Title 文本总预算边界——单串 64 KiB 恰满 / 超一、总预算差一 / 恰满 / 耗尽、坏 UTF-8 膨胀、
// 与软件标签 / SimpleTag / 章节共享 4 MiB、重复（第一个非空）与按位置排序；②Info 1 MiB 读窗：Duration 跨过 cap 不采信、
// 前面完整字段保留、体只请求一次 1 MiB；③记录型 Reader 真实短读止于 Info 末尾；④不增读取。

///|
/// Info 体（mkv_parse_info 要的是体）只有 Title（给定字节）。
fn gw_info_title(body : Bytes) -> Bytes {
  mkf_el(0x7BA9, body)
}

///|
/// 直接解析 Info 体到计划（预算由调用方预设）。
fn gw_parse(body : Bytes, budget~ : Int32) -> MkvPlan {
  let p = mkv_plan_new(1000L)
  p.text_left = budget
  // 真实驱动在喂 Info 体前会设 info_pos（报告按它排 Info 三项）；这里体从 0 起
  p.info_pos = 0L
  mkv_parse_info(body, 0, body.length(), p)
  p
}

///|
test "guard Title 单串 64 KiB：65535 / 65536 字节照收（预算照扣）；65537 整条不报、预算不扣（单串上限分支在扣预算前返回）" {
  let p1 = gw_parse(
    gw_info_title(Bytes::make(65535, b'a')),
    budget=mkv_max_text_total,
  )
  assert_eq(
    (p1.info.title is Some(_), p1.text_left),
    (true, mkv_max_text_total - 65535),
  )
  let p2 = gw_parse(
    gw_info_title(Bytes::make(65536, b'a')),
    budget=mkv_max_text_total,
  )
  assert_eq(
    (p2.info.title is Some(_), p2.text_left),
    (true, mkv_max_text_total - 65536),
  )
  let p3 = gw_parse(gw_info_title(Bytes::make(65537, b'a')), budget=1000)
  assert_eq((p3.info.title, p3.text_left), (None, 1000))
}

///|
test "guard Title 总预算：abcde 5 字节——预算 5 恰满收（归 0）；预算 4 差一不报且归零；预算 0 不报；坏 UTF-8 3 坏字节→9 字节：预算 5 不报归零、预算 9 收" {
  let t = gw_info_title(b"abcde")
  let p5 = gw_parse(t, budget=5)
  assert_eq((p5.info.title, p5.text_left), (Some("abcde"), 0))
  let p4 = gw_parse(t, budget=4)
  assert_eq((p4.info.title, p4.text_left), (None, 0))
  let p0 = gw_parse(t, budget=0)
  assert_eq((p0.info.title, p0.text_left), (None, 0))
  let bad = gw_info_title(b"\xFF\xFF\xFF")
  let b5 = gw_parse(bad, budget=5)
  assert_eq((b5.info.title, b5.text_left), (None, 0))
  let b9 = gw_parse(bad, budget=9)
  assert_eq(
    (b9.info.title, b9.text_left),
    (Some("\u{FFFD}\u{FFFD}\u{FFFD}"), 0),
  )
}

///|
test "guard Title 与软件标签 / SimpleTag / 章节共享预算：Title 5 + MuxingApp 3 + SimpleTag 2 + 章节标题 2 = 12；预算 12 恰满全收；预算 11 差一 → 章节标题空（前三项都在）" {
  let info_body = mkf_el(0x7BA9, b"Titl\x65") + mkf_el(0x4D80, b"mux")
  let tags_body = mkf_tag(simple=mkf_simple_tag("n", string=Some("v")))
  let chap_body = mkf_edition(
    mkf_atom(0L, displays=mkf_display("t1")),
    default=true,
  )
  let p12 = gw_parse(info_body, budget=12)
  mkv_parse_tags(tags_body, 0, tags_body.length(), 0L, p12)
  mkv_parse_chapters(chap_body, 0, chap_body.length(), p12)
  assert_eq(
    (p12.info.title, p12.info.muxing, p12.tags.length(), p12.chapters.length()),
    (Some("Title"), Some("mux"), 1, 1),
  )
  assert_eq((p12.chapters[0].title, p12.text_left), (Some("t1"), 0))
  let p11 = gw_parse(info_body, budget=11)
  mkv_parse_tags(tags_body, 0, tags_body.length(), 0L, p11)
  mkv_parse_chapters(chap_body, 0, chap_body.length(), p11)
  assert_eq(
    (p11.info.title, p11.info.muxing, p11.tags.length(), p11.chapters[0].title),
    (Some("Title"), Some("mux"), 1, None),
  )
}

///|
test "guard Title 重复与排序：两个 Title 第一个非空为准；超长 Title 不报后第二个短 Title 照收；Title 在前、MuxingApp 在后 → 标签顺序 Title、MuxingApp" {
  let two = mkf_el(0x7BA9, b"first") + mkf_el(0x7BA9, b"second")
  let p = gw_parse(two, budget=mkv_max_text_total)
  assert_eq(p.info.title, Some("first"))
  let long_then = mkf_el(0x7BA9, Bytes::make(65537, b'a')) +
    mkf_el(0x7BA9, b"short")
  let p2 = gw_parse(long_then, budget=mkv_max_text_total)
  assert_eq(p2.info.title, Some("short"))
  let ordered = mkf_el(0x7BA9, b"T") + mkf_el(0x4D80, b"m")
  let p3 = gw_parse(ordered, budget=mkv_max_text_total)
  // 偏移是 Info 体内的：Title 元素 4 字节（ID 2 + 尺寸 1 + 体 1）→ MuxingApp 在 4
  assert_eq(
    (p3.info.title, p3.info.title_pos, p3.info.muxing, p3.info.muxing_pos),
    (Some("T"), 0, Some("m"), 4),
  )
  let r = mkv_report(p3, Matroska("matroska"), 1000L)
  assert_eq((r.tags[0].key, r.tags[1].key), ("Title", "MuxingApp"))
}

///|
test "guard Info 读窗 1 MiB：Duration 跨过 cap（声明 8、窗内 4）→ 不采信、时长 none；前面的 Title / TimestampScale 完整保留；Info 体请求恰一次 1 MiB、无续读" {
  let dur = mkf_el(0x4489, b"\x40\x8F\x40\x00\x00\x00\x00\x00")
  assert_eq(dur.length(), 11)
  let title = mkf_el(0x7BA9, b"T")
  let scale = mkf_el(0x2AD7B1, mkf_uint(1000000L))
  let prefix = title.length() + scale.length()
  // 填充：认不出的已知尺寸子元素——1 MiB 量级的尺寸是 3 字节 vint，头 = ID 4 + 尺寸 3 = 7（初版按 8 算差 1）；
  // Duration 元素头 3 字节（ID 2 + 尺寸 1）+ 体在窗内恰 4 字节 = 7
  let filler_total = mkv_info_cap.to_int64() - 7L - prefix.to_int64()
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 7L).to_int(), b'\x00'),
  )
  assert_eq(filler.length().to_int64(), filler_total)
  let info = mkf_el(0x1549A966, title + scale + filler + dur)
  let file = mkf_file(
    info + mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L))),
  )
  let (r, run) = mkf_run_bytes(file)
  assert_eq(r.duration, None)
  assert_eq((r.tags.length(), r.tags[0].key), (1, "Title"))
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(
      file.length().to_int64() - mkf_ebml("matroska").length().to_int64(),
    )
    .length()
    .to_int64()
  let info_body_at = seg_start +
    4L +
    mkf_size(info.length().to_int64() - 4L).length().to_int64()
  assert_eq(run.reads.contains((info_body_at, mkv_info_cap)), true)
  assert_eq(
    run.reads.contains((info_body_at + mkv_info_cap.to_int64(), 1)),
    false,
  )
}

///|
/// 记录型短读 Reader（复用 mkv_audio_trunc_wbtest 的 AtShortReader）：真实短读止于 Info 末尾。
async fn gw_probe_short(
  file : Bytes,
  stop_at~ : Int64,
) -> (Report, Array[(Int64, Int32)]) {
  let r : AtShortReader = { data: file, stop_at, log: [], }
  let report = probe(r)
  (report, r.log)
}

///|
async test "guard 真实短读止于 Info 末尾：Title 完整在前、Duration 声明 8 只剩 4 在末；Reader 对跨过 Info 末尾的请求只给到 Info 末尾 → 时长 none、Title 保留（Info 之后的轨读不到，是这个 Reader 的边界）；对照 Duration 完整 → 1 s" {
  let cut = mkf_el(
    0x1549A966,
    mkf_el(0x7BA9, b"T") +
    mkf_el(0x2AD7B1, mkf_uint(1000000L)) +
    mkf_id(0x4489) +
    mkf_size(8L) +
    b"\x40\x8F\x40\x00",
  )
  let full = mkf_el(
    0x1549A966,
    mkf_el(0x7BA9, b"T") +
    mkf_el(0x2AD7B1, mkf_uint(1000000L)) +
    mkf_el(0x4489, b"\x40\x8F\x40\x00\x00\x00\x00\x00"),
  )
  let tracks = mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L)))
  let file = mkf_file(cut + tracks)
  let file_ok = mkf_file(full + tracks)
  // 两份文件本就差 4 字节（截断的 Duration 少 4 字节体），不要求等长
  let info_end = mkf_ebml("matroska").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size((cut + tracks).length().to_int64()).length().to_int64() +
    cut.length().to_int64()
  let (r, _) = gw_probe_short(file, stop_at=info_end)
  // Reader 止于 Info 末尾：Info 之后的 Tracks 一个字节都给不出 → 轨 0（这个 Reader 的边界，不是产品行为）
  assert_eq((r.duration, r.tags.length(), r.tracks.length()), (None, 1, 0))
  // 对照文件的 Info 比截断文件长 4 字节，stop 按它自己的 Info 末尾算
  let info_end_ok = info_end + 4L
  let (r2, _) = gw_probe_short(file_ok, stop_at=info_end_ok)
  assert_eq(r2.duration, Some(mkf_ns(1000000000L)))
}

///|
test "guard 不增读取：Duration 截断文件与同长度完整对照（Duration 完整 1 字节 tick 不行——改用同长度的完整 4 字节 f32）读取序列与字节数逐一相同" {
  let cut = mkf_file(
    mkf_el(0x1549A966, mkf_id(0x4489) + mkf_size(8L) + b"\x44\x7A\x00\x00"),
  )
  let ok = mkf_file(mkf_el(0x1549A966, mkf_el(0x4489, b"\x44\x7A\x00\x00")))
  assert_eq(cut.length(), ok.length())
  let (rc, run_c) = mkf_run_bytes(cut)
  let (ro, run_o) = mkf_run_bytes(ok)
  assert_eq(run_c.reads, run_o.reads)
  assert_eq(run_c.bytes, run_o.bytes)
  assert_eq((rc.duration, ro.duration), (None, Some(mkf_ns(1000000000L))))
}
