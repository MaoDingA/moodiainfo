// mkv_seek_guard1 白盒：直接把 SeekHead 体喂给 mkv_parse_seekhead 看记了哪些条目；再经计划 / 记录型 Reader 核
// 实际请求——坏条目不触发目标读取、不丢无关 Tags / Chapters；真实短读与 1 MiB 读窗下条目跨界的处理；不增读取。

///|
let sw_info_id : Bytes = b"\x15\x49\xA9\x66"

///|
/// 解析 SeekHead 体，返回条目 (id, pos) 列表。
fn sw_parse(body : Bytes) -> Array[(Int32, Int64)] {
  let p = mkv_plan_new(1000L)
  mkv_parse_seekhead(body, 0, body.length(), p.seeks)
  let out : Array[(Int32, Int64)] = []
  for s in p.seeks {
    out.push((s.id, s.pos))
  }
  out
}

///|
test "seek 白盒：完整 Seek 记 (Info, 77)；Seek 元素声明超父界 5 字节但两项完整 → 也记；SeekID 声明 4 只写 3 字节在末尾（后面是 Info 头 15 49 A9 66）→ 原底借邻字节拼成 Info ID 记下（修复后不记）；SeekID 8 字节 → 原底记（修复后不记）；SeekPosition 声明 2 写 1 字节 0x4D → 原底记 77（修复后不记）" {
  let full = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_el(0x53AC, mkf_uint(77L)),
  )
  assert_eq(sw_parse(full), [(0x1549A966, 77L)])
  // full = ID(2) + 尺寸(1) + 体；over 同长，只把尺寸 +5
  let over = mkf_id(0x4DBB) +
    mkf_size(full.length().to_int64() - 3L + 5L) +
    full[3:].to_owned()
  assert_eq(over.length(), full.length())
  assert_eq(sw_parse(over), [(0x1549A966, 77L)])
  let cut = mkf_id(0x53AB) + mkf_size(4L) + b"\x15\x49\xA9"
  let borrow = mkf_el(0x4DBB, mkf_el(0x53AC, mkf_uint(77L)) + cut) +
    b"\x66\x81\x00"
  assert_eq(sw_parse(borrow), [])
  let long = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id + b"\x00\x00\x00\x00") +
    mkf_el(0x53AC, mkf_uint(77L)),
  )
  assert_eq(sw_parse(long), [])
  let pos_cut = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_id(0x53AC) + mkf_size(2L) + b"\x4D",
  )
  assert_eq(sw_parse(pos_cut), [])
}

///|
/// 以一段内存内容为底驱动计划到结束，返回 (计划, 请求日志)。
fn sw_drive(data : Bytes) -> (MkvPlan, Array[(Int64, Int32)]) {
  let plan = mkv_plan_new(data.length().to_int64())
  let log : Array[(Int64, Int32)] = []
  let mut more = true
  while more {
    match mkv_next_read(plan) {
      None => more = false
      Some((at, want)) => {
        log.push((at, want))
        let to = if at + want.to_int64() > data.length().to_int64() {
          data.length().to_int64()
        } else {
          at + want.to_int64()
        }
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
test "seek 白盒：经完整计划看 Seek 超父界条目——seeks 里有 (Info, pos)、have_info、请求日志里 Info 头被读" {
  let seek_el = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_el(0x53AC, mkf_uint(0L)),
  )
  let cluster = b"\x1F\x43\xB6\x75\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
  let info = mkf_info(
    scale=Some(1000000L),
    duration=None,
    extra=mkf_el(0x7BA9, b"REAL"),
  )
  // Segment Position 相对段数据起点：SeekHead 元素（含自己的 ID 4 + 尺寸 1）+ Cluster 头 12（初版漏了 SeekHead 头 5 字节）
  let pos = mkf_el(0x114D9B74, seek_el).length().to_int64() +
    cluster.length().to_int64()
  let seek_ok = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_el(0x53AC, mkf_uint(pos)),
  )
  let over = mkf_id(0x4DBB) +
    mkf_size(seek_ok.length().to_int64() - 3L + 5L) +
    seek_ok[3:].to_owned()
  for (label, seek) in [("normal", seek_ok), ("over", over)] {
    let file = mkf_file(mkf_el(0x114D9B74, seek) + cluster + info)
    let (plan, log) = sw_drive(file)
    let ids = plan.seeks
    let mut dump = ""
    for (at, len) in log {
      dump = dump + "(" + at.to_string() + "," + len.to_string() + ") "
    }
    assert_eq(
      (label, ids.length(), ids[0].id, ids[0].pos),
      (label, 1, 0x1549A966, pos),
    )
    assert_eq(
      (label, plan.have_info, plan.info.title),
      (label, true, Some("REAL")),
      msg=dump,
    )
    // 实际请求：Info 头 (76,2)(78,3) + 体 (81,14) 各一次
    assert_eq(
      log.contains((76L, 2)) &&
      log.contains((78L, 3)) &&
      log.contains((81L, 14)),
      true,
      msg=dump,
    )
  }
}

///|
/// 文件：SeekHead(entries) → 未知尺寸 Cluster → Info(Title REAL) → Tracks → Tags(BENEATH)。
fn sw_layout(entries : Bytes) -> (Bytes, Int64, Int64, Int64) {
  let cluster = b"\x1F\x43\xB6\x75\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
  let info = mkf_info(
    scale=Some(1000000L),
    duration=None,
    extra=mkf_el(0x7BA9, b"REAL"),
  )
  let tracks = mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L)))
  let tags = mkf_tags(
    mkf_tag(simple=mkf_simple_tag("BENEATH", string=Some("b1"))),
  )
  let head = mkf_el(0x114D9B74, entries)
  let file = mkf_file(head + cluster + info + tracks + tags)
  let info_pos = head.length().to_int64() + 12L
  let tracks_pos = info_pos + info.length().to_int64()
  let tags_pos = tracks_pos + tracks.length().to_int64()
  (file, info_pos, tracks_pos, tags_pos)
}

///|
test "seek 不增请求且不丢无关 Tags：A = [坏条目（SeekID 超长）][好条目 → Tags]，B = [同长度的合法越界条目（既有不跟）][好条目 → Tags]——两份文件等长同位置，请求日志逐一相同、Tags 都读到、Info 都读不到（线性被堵、无 Info 条目）" {
  // 两遍回填：先量 SeekHead 总长（位置 1 字节占位），再回填 Tags 位置
  let good0 = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, b"\x12\x54\xC3\x67") + mkf_el(0x53AC, mkf_uint(0L)),
  )
  let bad = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id + b"\x00\x00\x00\x00") +
    mkf_el(0x53AC, mkf_uint(0L)),
  )
  let (_, _, _, tp) = sw_layout(bad + good0)
  let good = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, b"\x12\x54\xC3\x67") + mkf_el(0x53AC, mkf_uint(tp)),
  )
  // 越界对照值用 1 字节的 200（段长不到 200；999999 是 3 字节 vint 会改变长度）
  let bad2 = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id + b"\x00\x00\x00\x00") +
    mkf_el(0x53AC, mkf_uint(200L)),
  )
  assert_eq(bad.length(), bad2.length())
  let (f_a, _, _, _) = sw_layout(bad + good)
  let (f_b, _, _, _) = sw_layout(bad2 + good)
  assert_eq(f_a.length(), f_b.length())
  let (pa, la) = sw_drive(f_a)
  let (pb, lb) = sw_drive(f_b)
  assert_eq(la, lb)
  assert_eq((pa.have_info, pb.have_info), (false, false))
  assert_eq(
    (pa.tags.length(), pb.tags.length(), pa.tags[0].key),
    (1, 1, "BENEATH"),
  )
}

///|
/// 短读一次、续读再空一次的 Reader：第一个跨过 short_at 的请求只给到 short_at；计划对同一体紧接着的续读请求
///（at == short_at）回一次空；之后照常。这样 SeekHead 体确实只拿到前半段（真实短读 + 续读失败），后面的读取不受影响。
struct SwOnceShortReader {
  data : Bytes
  short_at : Int64
  mut shorted : Bool
  mut refused : Bool
  log : Array[(Int64, Int32)]
}

///|
pub impl Reader for SwOnceShortReader with fn length(self : SwOnceShortReader) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl Reader for SwOnceShortReader with fn read(
  self : SwOnceShortReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.log.push((at, len))
  let n = self.data.length().to_int64()
  let full = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  if !self.shorted && at < self.short_at && full > self.short_at {
    self.shorted = true
    return self.data[at.to_int():self.short_at.to_int()].to_owned()
  }
  if self.shorted && !self.refused && at == self.short_at && self.short_at >= 0L {
    self.refused = true
    return b""
  }
  if at >= full {
    return b""
  }
  self.data[at.to_int():full.to_int()].to_owned()
}

///|
pub extend SwOnceShortReader with Reader::{length, read, read_exactly}

///|
async fn sw_probe_once_short(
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
async test "seek 真实短读止于 SeekHead 中段：两条完整条目（Info、Tracks），SeekHead 体的那次读只给到第二条的 SeekID 中间、续读回空（之后照常）→ 第一条命中、第二条不记；对照不短读 → 两条都命中" {
  let cluster = b"\x1F\x43\xB6\x75\x01\xFF\xFF\xFF\xFF\xFF\xFF\xFF"
  let info = mkf_info(
    scale=Some(1000000L),
    duration=None,
    extra=mkf_el(0x7BA9, b"REAL"),
  )
  let tracks = mkf_tracks(mkf_vtrack(1L, width=Some(640L), height=Some(360L)))
  // 占位位置用 1000（2 字节 vint）：真实位置 > 1024 也是 2 字节，量出的长度一致
  let e1 = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_el(0x53AC, mkf_uint(1000L)),
  )
  let e2 = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, b"\x16\x54\xAE\x6B") + mkf_el(0x53AC, mkf_uint(1000L)),
  )
  // 布局：Void(1 KB) → SeekHead → Cluster → Tracks → Info。Void 让文件超过 probe 的 512 字节头窗，
  // SeekHead 体才会走单独请求（文件太短时头窗一次把整个文件读走，短读碰不到它——初版就踩了这个）。
  // Tracks 在 Info 之前：Info 命中后的线性走读读不到它，第二条目才必要。
  let vd = mkf_el(0xEC, Bytes::make(1024, b'\x00'))
  let head_len = mkf_el(0x114D9B74, e1 + e2).length().to_int64()
  let tracks_pos = vd.length().to_int64() + head_len + 12L
  let info_pos = tracks_pos + tracks.length().to_int64()
  let e1_ok = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_el(0x53AC, mkf_uint(info_pos)),
  )
  let e2_ok = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, b"\x16\x54\xAE\x6B") + mkf_el(0x53AC, mkf_uint(tracks_pos)),
  )
  let file = mkf_file(
    vd + mkf_el(0x114D9B74, e1_ok + e2_ok) + cluster + tracks + info,
  )
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(
      file.length().to_int64() - mkf_ebml("matroska").length().to_int64(),
    )
    .length()
    .to_int64()
  // 短读止于第二条 Seek 元素开头之后 4 字节（它的 SeekID 刚开头）
  let cut_at = seg_start +
    vd.length().to_int64() +
    5L +
    e1_ok.length().to_int64() +
    4L
  let (r, log) = sw_probe_once_short(file, short_at=cut_at)
  let mut dump = ""
  for (at, len) in log {
    dump = dump + "(" + at.to_string() + "," + len.to_string() + ") "
  }
  assert_eq(
    (r.tags.length(), r.tracks.length()),
    (1, 0),
    msg="cut_at=\{cut_at} seg=\{seg_start} log=\{dump}",
  )
  // 短读之后 Info 仍被读到（第一条命中）：请求日志里有 Info 头
  let info_abs = seg_start + info_pos
  assert_eq(log.contains((info_abs, 2)), true)
  // 对照：不短读（short_at 为 -1 永不触发）→ 两条都命中
  let (r2, _) = sw_probe_once_short(file, short_at=-1L)
  assert_eq((r2.tags.length(), r2.tracks.length()), (1, 1))
}

///|
test "seek 读窗 1 MiB：SeekHead 体超过 mkv_seekhead_cap，条目跨过窗尾 → 不记；窗内前面的完整条目照记" {
  let good = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, sw_info_id) + mkf_el(0x53AC, mkf_uint(77L)),
  )
  let late = mkf_el(
    0x4DBB,
    mkf_el(0x53AB, b"\x16\x54\xAE\x6B") + mkf_el(0x53AC, mkf_uint(88L)),
  )
  // 填充：认不出的已知尺寸子元素（ID 4 + 尺寸 3 字节 = 7），让 late 的 SeekPosition 跨过 1 MiB 窗尾
  let filler_total = mkv_seekhead_cap.to_int64() - good.length().to_int64() - 9L
  let filler = mkf_el(
    0x1254C367,
    Bytes::make((filler_total - 7L).to_int(), b'\x00'),
  )
  assert_eq(filler.length().to_int64(), filler_total)
  let body = good + filler + late
  assert_true(body.length().to_int64() > mkv_seekhead_cap.to_int64())
  // 只喂窗内的 1 MiB
  let p = mkv_plan_new(1000L)
  mkv_parse_seekhead(body, 0, mkv_seekhead_cap, p.seeks)
  assert_eq(p.seeks.length(), 1)
  assert_eq((p.seeks[0].id, p.seeks[0].pos), (0x1549A966, 77L))
}
