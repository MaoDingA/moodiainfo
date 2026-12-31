// mkvapps1_verify 白盒补测：①文本总预算在 Info 软件标签 / SimpleTag / 章节标题三者间共用（恰足 / 差 1 / 耗尽 / 坏 UTF-8 膨胀），
// ②单串上限（mkv_max_string）与总预算（mkv_max_text_total）是两回事；③公开 probe + 记录型 Reader：真实 webm 自动识别、
//   跨 512 头窗、已知长 Cluster 与 SeekHead 指同一目标不重复、Info 1 MiB 读窗边界处完整 / 半截元素。
// 产品一字不改；暴露的问题只留反例与证据。

///|
/// 两个带标题的章节（EditionEntry 默认版）：标题 t1 / t2 各 2 字节；这是 Chapters 元素的体。
fn mvl_chapters_body() -> Bytes {
  mkf_edition(
    mkf_atom(0L, displays=mkf_display("t1")) +
    mkf_atom(1000000000L, displays=mkf_display("t2")),
    default=true,
  )
}

///|
/// 两条 SimpleTag（名 1 字节 + 值 1 字节各一条）：这是 Tags 元素的体。
fn mvl_tags_body() -> Bytes {
  mkf_tag(simple=mkf_simple_tag("n", string=Some("v"))) +
  mkf_tag(simple=mkf_simple_tag("m", string=Some("w")))
}

///|
fn mvl_titles(p : MkvPlan) -> Array[String?] {
  let out : Array[String?] = []
  for c in p.chapters {
    out.push(c.title)
  }
  out
}

///|
test "预算 apps → 章节：恰足 9 两条标题都在；差 1（8）第二条标题空、章节仍在；耗尽（5）两条标题都空、章节时序仍在" {
  let info_body = mkf_el(0x4D80, b"abcde")
  let chap = mvl_chapters_body()
  // 恰足：app 5 + t1 2 + t2 2
  let p1 = mkv_plan_new(100L)
  p1.text_left = 9
  mkv_parse_info(info_body, 0, info_body.length(), p1)
  assert_eq(p1.text_left, 4)
  mkv_parse_chapters(chap, 0, chap.length(), p1)
  assert_eq(p1.info.muxing, Some("abcde"))
  assert_eq(mvl_titles(p1), [Some("t1"), Some("t2")])
  assert_eq(p1.text_left, 0)
  // 差 1：app 5 + t1 2 后剩 1，t2 要 2 → 整条不报、归零；章节条目照收（起点 / 终点不受影响）
  let p2 = mkv_plan_new(100L)
  p2.text_left = 8
  mkv_parse_info(info_body, 0, info_body.length(), p2)
  mkv_parse_chapters(chap, 0, chap.length(), p2)
  assert_eq(mvl_titles(p2), [Some("t1"), None])
  assert_eq(p2.chapters.length(), 2)
  assert_eq(
    (p2.chapters[0].start, p2.chapters[1].start),
    (mkf_ns(0L), mkf_ns(1000000000L)),
  )
  assert_eq(p2.text_left, 0)
  // 耗尽：app 把预算吃光，两条标题都空，章节仍两条、时序不变
  let p3 = mkv_plan_new(100L)
  p3.text_left = 5
  mkv_parse_info(info_body, 0, info_body.length(), p3)
  mkv_parse_chapters(chap, 0, chap.length(), p3)
  assert_eq(p3.info.muxing, Some("abcde"))
  assert_eq(mvl_titles(p3), [None, None])
  assert_eq(p3.chapters.length(), 2)
  assert_eq(p3.chapters[1].start, mkf_ns(1000000000L))
  assert_eq(p3.text_left, 0)
}

///|
test "预算 膨胀：app 3 个坏字节 → 9 字节，预算 5 时放不进膨胀 → app 不报、归零、章节标题都空；预算 13 时 app 收、两条标题都在" {
  let info_body = mkf_el(0x5741, b"\xFF\xFF\xFF")
  let chap = mvl_chapters_body()
  let p1 = mkv_plan_new(100L)
  p1.text_left = 5
  mkv_parse_info(info_body, 0, info_body.length(), p1)
  mkv_parse_chapters(chap, 0, chap.length(), p1)
  assert_eq(p1.info.writing, None)
  assert_eq(mvl_titles(p1), [None, None])
  assert_eq(p1.text_left, 0)
  let p2 = mkv_plan_new(100L)
  p2.text_left = 13
  mkv_parse_info(info_body, 0, info_body.length(), p2)
  assert_eq(p2.info.writing, Some("\u{FFFD}\u{FFFD}\u{FFFD}"))
  assert_eq(p2.text_left, 4)
  mkv_parse_chapters(chap, 0, chap.length(), p2)
  assert_eq(mvl_titles(p2), [Some("t1"), Some("t2")])
  assert_eq(p2.text_left, 0)
}

///|
test "预算 章节 → apps（同一计划、章节先）：标题吃掉 4 后，恰足 9 app 收；差 1（8）app 整条不报、归零，标题完整" {
  let info_body = mkf_el(0x4D80, b"abcde")
  let chap = mvl_chapters_body()
  let p1 = mkv_plan_new(100L)
  p1.text_left = 9
  mkv_parse_chapters(chap, 0, chap.length(), p1)
  assert_eq(mvl_titles(p1), [Some("t1"), Some("t2")])
  assert_eq(p1.text_left, 5)
  mkv_parse_info(info_body, 0, info_body.length(), p1)
  assert_eq(p1.info.muxing, Some("abcde"))
  assert_eq(p1.text_left, 0)
  let p2 = mkv_plan_new(100L)
  p2.text_left = 8
  mkv_parse_chapters(chap, 0, chap.length(), p2)
  mkv_parse_info(info_body, 0, info_body.length(), p2)
  assert_eq(mvl_titles(p2), [Some("t1"), Some("t2")])
  assert_eq(p2.info.muxing, None)
  assert_eq(p2.text_left, 0)
}

///|
test "预算 三类共用 Info → Tags → Chapters：恰足 13 全收；差 1（12）第二条章节标题放不进 → 空、其余全收；差 4（9）标签全收、章节标题全空" {
  // app 5 + 两条 SimpleTag（名 1 + 值 1）× 2 = 4 + 两标题 2 × 2 = 4 → 恰足 13（初版少算了一个 2）
  let info_body = mkf_el(0x4D80, b"abcde")
  let tags = mvl_tags_body()
  let chap = mvl_chapters_body()
  let p1 = mkv_plan_new(100L)
  p1.text_left = 13
  mkv_parse_info(info_body, 0, info_body.length(), p1)
  mkv_parse_tags(tags, 0, tags.length(), 0L, p1)
  mkv_parse_chapters(chap, 0, chap.length(), p1)
  assert_eq(p1.tags.length(), 2)
  assert_eq(mvl_titles(p1), [Some("t1"), Some("t2")])
  assert_eq(p1.text_left, 0)
  // 差 1：app 5 + 标签 4 + t1 2 后剩 1，t2 要 2 → 整条不报、归零
  let p2 = mkv_plan_new(100L)
  p2.text_left = 12
  mkv_parse_info(info_body, 0, info_body.length(), p2)
  mkv_parse_tags(tags, 0, tags.length(), 0L, p2)
  mkv_parse_chapters(chap, 0, chap.length(), p2)
  assert_eq(p2.tags.length(), 2)
  assert_eq(mvl_titles(p2), [Some("t1"), None])
  assert_eq(p2.text_left, 0)
  // 差 4：app 5 + 两条标签 4 = 9 恰好，章节标题都放不进
  let p3 = mkv_plan_new(100L)
  p3.text_left = 9
  mkv_parse_info(info_body, 0, info_body.length(), p3)
  mkv_parse_tags(tags, 0, tags.length(), 0L, p3)
  mkv_parse_chapters(chap, 0, chap.length(), p3)
  assert_eq((p3.tags.length(), p3.info.muxing), (2, Some("abcde")))
  assert_eq(mvl_titles(p3), [None, None])
}

///|
test "单串上限 ≠ 总预算：app 70000 字节超过 mkv_max_string → 整条不报但预算不扣不归零（后面 SimpleTag 照收）；app 101 字节放不进剩余 100 → 归零（后面 SimpleTag 收不下）" {
  let too_long = mkf_el(0x4D80, Bytes::make(70000, b'x'))
  let tags = mkf_tag(simple=mkf_simple_tag("n", string=Some("v")))
  let p1 = mkv_plan_new(100L)
  p1.text_left = 100
  mkv_parse_info(too_long, 0, too_long.length(), p1)
  assert_eq(p1.info.muxing, None)
  // 实际：单串上限那条分支在扣预算之前就返回，text_left 原样 100（报告里「归零」说的是总预算分支，不适用于单串上限）
  assert_eq(p1.text_left, 100)
  mkv_parse_tags(tags, 0, tags.length(), 0L, p1)
  assert_eq(p1.tags.length(), 1)
  assert_eq(p1.text_left, 98)
  let p2 = mkv_plan_new(100L)
  p2.text_left = 100
  let big = mkf_el(0x5741, Bytes::make(101, b'y'))
  mkv_parse_info(big, 0, big.length(), p2)
  assert_eq(p2.info.writing, None)
  assert_eq(p2.text_left, 0)
  mkv_parse_tags(tags, 0, tags.length(), 0L, p2)
  assert_eq(p2.tags.length(), 0)
}

///|
/// 记录型 Reader：每次 read 记 (at, len)，再按 read_slice 的边界规则给字节。
struct MvlReader {
  data : Bytes
  log : Array[(Int64, Int32)]
}

///|
pub impl Reader for MvlReader with fn length(self : MvlReader) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl Reader for MvlReader with fn read(
  self : MvlReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.log.push((at, len))
  read_slice(self.data, at~, len~)
}

///|
pub extend MvlReader with Reader::{length, read, read_exactly}

///|
fn mvl_count(log : Array[(Int64, Int32)], at : Int64) -> Int32 {
  let mut n = 0
  for (a, _) in log {
    if a == at {
      n = n + 1
    }
  }
  n
}

///|
/// 请求日志的文本（断言失败时打印用）。
fn mvl_show(log : Array[(Int64, Int32)]) -> String {
  let mut s = ""
  for (at, len) in log {
    s = s + "(" + at.to_string() + "," + len.to_string() + ") "
  }
  s
}

///|
async fn mvl_probe(data : Bytes) -> (Report, Array[(Int64, Int32)]) {
  let r : MvlReader = { data, log: [], }
  let report = probe(r)
  (report, r.log)
}

///|
async test "公开 probe · 真实 webm：DocType 自动识别；Info 在 2 KB 已知长 Cluster 之后（跨 512 头窗）；SeekHead 与线性走读指同一目标，Info / Tags 各只读一次、四标签各出一次、不读载荷" {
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
  // 已知长度（不是未知长）的 Cluster，载荷 2000 字节：线性走读按声明跳过，Info 落在 512 头窗之外
  let cluster = mkf_el(0x1F43B675, Bytes::makei(2000, fn(_) { b'\xAB' }))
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
  assert_true(pos_info > 512L)
  let (r, log) = mvl_probe(file)
  assert_eq(r.container, Matroska("webm"))
  assert_eq(mkf_tag_pairs(r), [
    ("Title", "T"),
    ("MuxingApp", "M"),
    ("WritingApp", "W"),
    ("BENEATH", "b1"),
  ])
  let seg_start = mkf_ebml("webm").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  // 实际请求：文件头先嗅探 16 字节、再读 512 头窗（起点 0 两次）；Info / Tracks / Tags 的元素头各只读一次
  //（SeekHead 与线性走读到同一位置没重复；首跑日志：… (2083,2)(2085,3)(2088,19) (2107,2)(2109,3)(2112,35) (2147,2)(2149,3)(2152,21)）
  assert_eq(
    log.contains((0L, 16)) && log.contains((0L, 512)),
    true,
    msg=mvl_show(log),
  )
  // 起点共三次：嗅探 16、头窗 512、EBML 元素头分段读的前 2 字节
  assert_eq(mvl_count(log, 0L), 3, msg=mvl_show(log))
  assert_eq(mvl_count(log, seg_start + pos_info), 1, msg=mvl_show(log))
  assert_eq(mvl_count(log, seg_start + pos_tracks), 1, msg=mvl_show(log))
  assert_eq(mvl_count(log, seg_start + pos_tags), 1, msg=mvl_show(log))
  // 载荷一个字节都不读：Cluster 头 = ID 4 字节 + 尺寸 2 字节 = 6（实际请求 (77,2)(79,3)(82,1) 分段凑齐），
  // 载荷区 [83, 2083)；初版按 12 字节头算错了起点
  let payload_from = seg_start + sh_len + 6L
  let payload_to = seg_start + pos_info
  for (at, len) in log {
    // 512 头窗从 0 读到 512，天然覆盖载荷前 429 字节（既定口径：非 ftyp 开头的文件这一段会碰到媒体字节），
    // 除此之外没有任何请求起点落在载荷里或跨进载荷
    if at > 0L {
      assert_false(at >= payload_from && at < payload_to, msg="\{at}+\{len}")
      assert_true(
        at + len.to_int64() <= payload_from || at >= payload_to,
        msg="\{at}+\{len}",
      )
    }
  }
  // 读量：总字节远小于文件（文件 > 2.4 KB，读的只有头 + 元数据体）
  let mut total = 0L
  for (_, len) in log {
    total = total + len.to_int64()
  }
  assert_true(total < 4096L)
}

///|
async test "公开 probe · Info 1 MiB 读窗边界：窗内完整的 MuxingApp 收；跨过窗尾的 WritingApp（半截）不报；Info 体只请求一次 1 MiB、不再续读" {
  let app1 = mkf_el(0x4D80, Bytes::make(64, b'A'))
  // app2：2 字节 ID + 2 字节尺寸 + 200 字节体 = 204；起点放在 1 MiB − 100，体前 96 字节在窗内、后 104 字节在窗外
  let app2 = mkf_el(0x5741, Bytes::make(200, b'B'))
  assert_eq(app2.length(), 204)
  let prefix = mkf_info(scale=Some(1000000L), duration=None)
  let app2_at_in_info = 1048576L - 100L
  let filler_total = app2_at_in_info -
    prefix.length().to_int64() -
    app1.length().to_int64()
  // 认不出的子元素当填充（Info 里跳过），已知尺寸：ID 4 字节 + 尺寸 3 字节（初版误用未知尺寸的 mkf_el_unknown，
  // 那种会让解析器停住，不是填充）
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 7L).to_int(), b'\x00'),
  )
  assert_eq(filler.length().to_int64(), filler_total)
  let info = mkf_info(
    scale=Some(1000000L),
    duration=None,
    extra=app1 + filler + app2,
  )
  let tracks = mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L)))
  let seg_body = info + tracks
  let file = mkf_ebml("matroska") + mkf_segment(seg_body)
  let (r, log) = mvl_probe(file)
  let keys = mkf_tag_pairs(r)
  assert_eq(keys.length(), 1)
  assert_eq(keys[0].0, "MuxingApp")
  assert_eq((keys[0].1.length(), keys[0].1[0]), (64, 65))
  assert_eq(r.tracks.length(), 1)
  // Info 体请求：恰好一次、长度 1 MiB；Info 体 1 MiB + 104 字节处没有续读
  let info_body_len = info.length().to_int64() -
    4L -
    mkf_size(info.length().to_int64() - 4L).length().to_int64()
  let _ = info_body_len
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(seg_body.length().to_int64()).length().to_int64()
  let info_body_at = seg_start +
    4L +
    mkf_size(info.length().to_int64() - 4L).length().to_int64()
  assert_eq(mvl_count(log, info_body_at), 1)
  assert_eq(log.contains((info_body_at, 1048576)), true)
  assert_eq(mvl_count(log, info_body_at + 1048576L), 0)
}
