// mkv_meta_guard1 白盒：①用 ChapterSegmentUUID 的正确编号 0x6E67（mkv_chapter_uuid1 已纠正；原 0x63E4 按未知字段跳过，
// 见本文件「旧编号」用例）证明章节截断策略完整；
// ②Tags 4 MiB / Chapters 16 MiB 读窗前一 / 恰满 / 超一：请求偏移、请求量 = cap、跨界元素不收；
// ③真实短读后补齐 / 再读为空；④SeekHead 跳读 Tags / Chapters：请求落在目标体、不读 Cluster 载荷。

///|
/// 以一段内存内容为底驱动计划到结束，返回 (计划, 请求日志)。
fn mw_drive(data : Bytes) -> (MkvPlan, Array[(Int64, Int32)]) {
  let plan = mkv_plan_new(data.length().to_int64())
  let log : Array[(Int64, Int32)] = []
  let mut more = true
  while more {
    match mkv_next_read(plan) {
      None => more = false
      Some((at, want)) => {
        log.push((at, want))
        let n = data.length().to_int64()
        let to = if at + want.to_int64() > n { n } else { at + want.to_int64() }
        let got = if at >= to {
          b""
        } else {
          data[at.to_int():to.to_int()].to_owned()
        }
        mkv_feed(plan, got)
      }
    }
  }
  (plan, log)
}

///|
/// Segment 体起点（绝对）：EBML 头 + Segment ID 4 + Segment 尺寸 vint（长度随文件大小变，不能硬写 5）。
fn mw_seg_start(file : Bytes) -> Int64 {
  let ebml = mkf_ebml("matroska").length().to_int64()
  ebml + 4L + mkf_size(file.length().to_int64() - ebml).length().to_int64()
}

///|
/// 一个 ChapterAtom（mkf）：起点 + 标题 + 可选尾。
fn mw_atom(start : Int64, title : String, tail~ : Bytes = b"") -> Bytes {
  mkf_el(0xB6, mkf_el(0x91, mkf_uint(start)) + mkf_display(title) + tail)
}

///|
fn mw_titles(r : Report) -> Array[String] {
  let out : Array[String] = []
  for c in r.chapters {
    guard c.title is Some(t) else { continue }
    out.push(t)
  }
  out
}

///|
/// 章节文件（mkf）：Info + Chapters(atoms)。
fn mw_chap_file(atoms : Bytes) -> Bytes {
  mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1043A770, mkf_el(0x45B9, atoms)),
  )
}

///|
test "meta 章节策略（ChapterSegmentUUID = 0x6E67）：声明 16 实剩 0 / 实剩 10 / 完整外段 → 都按外部不登记；全 0 / 没写 → 登记；父章截断引用 → 父子不登记、同级照留；旧编号 0x63E4 → 按未知字段跳过、章照登记" {
  let a = mw_atom(0L, "A")
  let cut0 = mw_atom(1000000L, "B", tail=mkf_id(0x6E67) + mkf_size(16L))
  let (p0, _) = mw_drive(mw_chap_file(a + cut0))
  assert_eq(mw_titles(mkv_report(p0, Matroska("matroska"), 1000L)), ["A"])
  let cut10 = mw_atom(
    1000000L,
    "B",
    tail=mkf_id(0x6E67) + mkf_size(16L) + Bytes::make(10, b'\x11'),
  )
  let (p1, _) = mw_drive(mw_chap_file(a + cut10))
  assert_eq(mw_titles(mkv_report(p1, Matroska("matroska"), 1000L)), ["A"])
  let ext = mw_atom(
    1000000L,
    "B",
    tail=mkf_el(0x6E67, Bytes::make(16, b'\x22')),
  )
  let (p2, _) = mw_drive(mw_chap_file(a + ext))
  assert_eq(mw_titles(mkv_report(p2, Matroska("matroska"), 1000L)), ["A"])
  let zero = mw_atom(
    1000000L,
    "B",
    tail=mkf_el(0x6E67, Bytes::make(16, b'\x00')),
  )
  let (p3, _) = mw_drive(mw_chap_file(a + zero))
  assert_eq(mw_titles(mkv_report(p3, Matroska("matroska"), 1000L)), ["A", "B"])
  let parent = mw_atom(
    1000000L,
    "PARENT",
    tail=mw_atom(2000000L, "CHILD") + mkf_id(0x6E67) + mkf_size(16L),
  )
  let (p4, _) = mw_drive(mw_chap_file(mw_atom(3000000L, "SIB") + parent))
  assert_eq(mw_titles(mkv_report(p4, Matroska("matroska"), 1000L)), ["SIB"])
  // 旧编号 0x63E4：RFC 9559 里不是 ChapterSegmentUUID（也不是任何已知元素）→ 按未知字段跳过，
  // 哪怕体是 16 字节非 0 值也不当外段引用：章照登记（对照：同样字节放在 0x6E67 下不登记）
  let old_id = mw_atom(
    1000000L,
    "B",
    tail=mkf_el(0x63E4, Bytes::make(16, b'\x22')),
  )
  let (p5, _) = mw_drive(mw_chap_file(a + old_id))
  assert_eq(mw_titles(mkv_report(p5, Matroska("matroska"), 1000L)), ["A", "B"])
}

///|
/// Tags 体 = 填充（认不出的已知尺寸子元素，8 字节头：ID 4 + 尺寸 4）+ 一个 Tag > SimpleTag K=v。
/// 填充长度使 Tag 元素的终点 = cap + over。（初版把 SimpleTag 直接挂在 Tags 下、少了 Tag 层，产品按结构不收——夹具错。）
fn mw_tags_body(cap : Int32, over~ : Int64) -> Bytes {
  let tag = mkf_tag(simple=mkf_simple_tag("K", string=Some("v")))
  let filler_total = cap.to_int64() + over - tag.length().to_int64()
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 8L).to_int(), b'\x00'),
  )
  filler + tag
}

///|
test "meta Tags 读窗 4 MiB：SimpleTag 终点 = cap−1 / cap → 收；cap+1 → 跨界不收；请求量 = min(体长, cap)、只请求一次" {
  let cap = mkv_tags_cap
  assert_eq(cap, 4194304)
  for (over, want) in [(-1L, true), (0L, true), (1L, false)] {
    let body = mw_tags_body(cap, over~)
    let tags_el = mkf_el(0x1254C367, body)
    let file = mkf_file(mkf_info(scale=Some(1000000L), duration=None) + tags_el)
    let (p, log) = mw_drive(file)
    let r = mkv_report(p, Matroska("matroska"), 1000L)
    assert_eq((over, r.tags.length()), (over, if want { 1 } else { 0 }))
    let body_at = mw_seg_start(file) +
      mkf_info(scale=Some(1000000L), duration=None).length().to_int64() +
      4L +
      mkf_size(tags_el.length().to_int64() - 4L).length().to_int64()
    let want_len = if body.length().to_int64() > cap.to_int64() {
      cap
    } else {
      body.length()
    }
    assert_eq(log.contains((body_at, want_len)), true)
    // 该体只请求一次
    let mut n = 0
    for (at, _) in log {
      if at == body_at {
        n = n + 1
      }
    }
    assert_eq(n, 1)
  }
}

///|
/// Chapters 体（= EditionEntry 元素）= 填充 + 一个 ChapterAtom A（起点 0、标题 A）。
/// 读窗作用在 Chapters 体上，所以 EditionEntry 自己的头（ID 2 + 尺寸 4 = 6 字节，16 MiB 量级尺寸是 4 字节 vint）也要算进去
///（初版漏了这 6 字节，cap−1 的用例实际越界 5 字节——夹具错）。
fn mw_chap_body(cap : Int32, over~ : Int64) -> Bytes {
  let atom = mw_atom(0L, "A")
  let edition_head = 6L
  let filler_total = cap.to_int64() +
    over -
    atom.length().to_int64() -
    edition_head
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 8L).to_int(), b'\x00'),
  )
  mkf_el(0x45B9, filler + atom)
}

///|
test "meta Chapters 读窗 16 MiB：ChapterAtom 终点 = cap−1 / cap → 收；cap+1 → 跨界不收；请求量 = min(体长, cap)、只请求一次" {
  let cap = mkv_chapters_cap
  assert_eq(cap, 16777216)
  for (over, want) in [(-1L, true), (0L, true), (1L, false)] {
    let body = mw_chap_body(cap, over~)
    let ch_el = mkf_el(0x1043A770, body)
    let file = mkf_file(mkf_info(scale=Some(1000000L), duration=None) + ch_el)
    let (p, log) = mw_drive(file)
    let r = mkv_report(p, Matroska("matroska"), 1000L)
    assert_eq((over, mw_titles(r).length()), (over, if want { 1 } else { 0 }))
    let body_at = mw_seg_start(file) +
      mkf_info(scale=Some(1000000L), duration=None).length().to_int64() +
      4L +
      mkf_size(ch_el.length().to_int64() - 4L).length().to_int64()
    let want_len = if body.length().to_int64() > cap.to_int64() {
      cap
    } else {
      body.length()
    }
    assert_eq(log.contains((body_at, want_len)), true)
    let mut n = 0
    for (at, _) in log {
      if at == body_at {
        n = n + 1
      }
    }
    assert_eq(n, 1)
  }
}

///|
/// 短读一次、续读再空一次的 Reader（复用 mkv_seek_guard_wbtest 的 SwOnceShortReader）。
async fn mw_probe_short(
  file : Bytes,
  short_at~ : Int64,
) -> (Report, Array[(Int64, Int32)]) {
  let r : SwOnceShortReader = {
    data: file,
    short_at,
    shorted: false,
    refused: false,
    log: [],
  }
  let report = probe(r)
  (report, r.log)
}

///|
/// 真实短读（mkv_meta_guard1 核实）：计划对体的短读**不续读**——体只请求一次，短读即按截断体解释。
/// 无 Targets 的 Tag 被截断 → 既有策略「Tag 本身不完整 → 只有已经读到完整的文件级 Targets 才算文件级」→ 0 条；
/// 带显式完整文件级 Targets 的 Tag 被截断 → 收完整前缀（第一条 SimpleTag），半截的第二条不当值。
///（初版写「续读给齐 → 三条都收」与实际不符——日志里 Tags 体只有一次请求。）
async test "meta Tags 真实短读：短读即截断、不续读（体只请求一次）；无 Targets 的截断 Tag → 0；带完整文件级 Targets 的截断 Tag → 只收完整前缀" {
  let info = mkf_info(scale=Some(1000000L), duration=None)
  let vd = mkf_el(0xEC, Bytes::make(1024, b'\x00'))
  let simple3 = mkf_simple_tag("A", string=Some("1")) +
    mkf_simple_tag("B", string=Some("2")) +
    mkf_simple_tag("C", string=Some("3"))
  // 无 Targets
  let tags_plain = mkf_el(0x1254C367, mkf_tag(simple=simple3))
  let file = mkf_file(vd + info + tags_plain)
  let tags_body_at = mw_seg_start(file) +
    vd.length().to_int64() +
    info.length().to_int64() +
    5L
  let cut_at = tags_body_at +
    3L +
    mkf_simple_tag("A", string=Some("1")).length().to_int64() +
    4L
  let (full, _) = mw_probe_short(file, short_at=-1L)
  assert_eq(full.tags.length(), 3)
  let (r3, log3) = mw_probe_short(file, short_at=cut_at)
  assert_eq(r3.tags.length(), 0)
  // 体只请求一次：没有第二次落在 cut_at 的请求
  let mut cont = 0
  for (at, _) in log3 {
    if at == cut_at {
      cont = cont + 1
    }
  }
  assert_eq(cont, 0)
  // 带显式完整文件级 Targets（TrackUID=0）：截断 → 只收 A
  let with_targets = mkf_el(
    0x1254C367,
    mkf_tag(targets=Some(mkf_targets(track_uid=Some(0L))), simple=simple3),
  )
  let file2 = mkf_file(vd + info + with_targets)
  let body_at2 = mw_seg_start(file2) +
    vd.length().to_int64() +
    info.length().to_int64() +
    5L
  let cut2 = body_at2 +
    3L +
    mkf_targets(track_uid=Some(0L)).length().to_int64() +
    mkf_simple_tag("A", string=Some("1")).length().to_int64() +
    4L
  let (r4, _) = mw_probe_short(file2, short_at=cut2)
  assert_eq((r4.tags.length(), r4.tags[0].key), (1, "A"))
}

///|
async test "meta SeekHead 跳读 Tags / Chapters：SeekHead → 未知尺寸 Cluster → Info → Tags → Chapters，两条 Seek；请求落在 Tags / Chapters 体、无任何请求落进 Cluster 载荷区" {
  let cluster = b"\x1F\x43\xB6\x75\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
  let info = mkf_info(scale=Some(1000000L), duration=None)
  let tags = mkf_tags(
    mkf_tag(simple=mkf_simple_tag("BENEATH", string=Some("b1"))),
  )
  let chaps = mkf_el(0x1043A770, mkf_el(0x45B9, mw_atom(0L, "CH")))
  let vd = mkf_el(0xEC, Bytes::make(1024, b'\x00'))
  let head0 = mkf_el(
    0x114D9B74,
    mkf_el(
      0x4DBB,
      mkf_el(0x53AB, b"\x12\x54\xC3\x67") + mkf_el(0x53AC, mkf_uint(1000L)),
    ) +
    mkf_el(
      0x4DBB,
      mkf_el(0x53AB, b"\x10\x43\xA7\x70") + mkf_el(0x53AC, mkf_uint(1000L)),
    ),
  )
  let tags_pos = vd.length().to_int64() +
    head0.length().to_int64() +
    12L +
    info.length().to_int64()
  let chaps_pos = tags_pos + tags.length().to_int64()
  let head = mkf_el(
    0x114D9B74,
    mkf_el(
      0x4DBB,
      mkf_el(0x53AB, b"\x12\x54\xC3\x67") + mkf_el(0x53AC, mkf_uint(tags_pos)),
    ) +
    mkf_el(
      0x4DBB,
      mkf_el(0x53AB, b"\x10\x43\xA7\x70") + mkf_el(0x53AC, mkf_uint(chaps_pos)),
    ),
  )
  let file = mkf_file(vd + head + cluster + info + tags + chaps)
  let (p, log) = mw_drive(file)
  let r = mkv_report(p, Matroska("matroska"), 1000L)
  assert_eq(
    (r.tags.length(), r.tags[0].key, mw_titles(r)),
    (1, "BENEATH", ["CH"]),
  )
  let seg_start = mw_seg_start(file)
  assert_eq(log.contains((seg_start + tags_pos, 2)), true)
  assert_eq(log.contains((seg_start + chaps_pos, 2)), true)
  // Cluster 载荷区 [seg_start + vd + head + 12, seg_start + tags_pos)：无请求起点落进去
  let payload_from = seg_start +
    vd.length().to_int64() +
    head.length().to_int64() +
    12L
  let payload_to = seg_start + tags_pos
  for (at, _) in log {
    if at > 0L {
      assert_false(at >= payload_from && at < payload_to, msg="\{at}")
    }
  }
}
