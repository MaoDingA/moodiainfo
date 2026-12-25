// probe.mbt — 异步探测入口：经 reader 按需读字节（文件头、ftyp、moov/moof 窗口、
// 时间码首样本 4 字节），解析容器元数据，产出 Report。
//
// 只读元数据，不解码、不调外部程序。媒体载荷（mdat 等）按盒头声明的区间跳过、不解析，
// 但不是「一个字节都不读」，实际读取只有这几种：
//   1. 文件头：先读 16 字节；ftyp 打头就把 ftyp 盒读完（上限 probe_ftyp_cap），
//      否则读 probe_head_len（512 字节）的探测窗口——非 ftyp 开头的文件这一段会碰到媒体字节；
//   2. 每个顶层盒读 16 字节盒头：8 字节头的盒（如 32 位尺寸的 mdat）会连带读到紧随其后的
//      8 字节载荷开头，只用来定位盒范围，不解析；
//   3. moov / moof 各读一段有界窗口（probe_moov_cap / probe_moof_cap）；
//   4. 时间码轨按门控另读首样本 4 字节。
// 解析器（mp4.mbt / sniff.mbt）都是同步纯函数，所有 I/O 只在这一层。
// 读量有界：单次读不超过各窗口上限、总量不超过 probe_total_cap、顶层盒数不超过
// probe_max_boxes；超出的部分按截断解析，读不到的字段一律 None 或空数组，不报假值。
// reader 的 I/O 错误原样抛出（不伪造空数据）；时间码首样本遇到文件尾就留空。

///|
/// 文件头读取长度：够 sniff 识别各容器（MPEG-TS 的同步字要查三处，约 380 字节）。
let probe_head_len : Int32 = 512

///|
/// ftyp 盒读量上限：品牌列表超出部分不读。
let probe_ftyp_cap : Int32 = 65536

///|
/// moov 盒窗口上限：超出部分不读，按截断解析（大 moov 的尾部采样表留空）。
let probe_moov_cap : Int32 = 16777216

///|
/// moof 盒窗口上限。
let probe_moof_cap : Int32 = 1048576

///|
/// 单次 probe 的总读量上限（字节），所有读取共用。
let probe_total_cap : Int64 = 67108864L

///|
/// 单次 probe 最多处理的顶层盒数。
let probe_max_boxes : Int32 = 65536

///|
/// 读量预算：每次读取扣减，扣完后再读返回空。
priv struct ProbeBudget {
  mut left : Int64
}

///|
/// 要读 `n` 字节，但只剩 `avail` 字节：取两者较小并窄化（`avail` 非负且不超过 `n` 时才窄化）。
fn probe_clamp(n : Int32, avail : Int64) -> Int32 {
  if avail < n.to_int64() {
    avail.to_int()
  } else {
    n
  }
}

///|
/// 在 `at` 起读一段窗口：长度受 `want`、总预算约束；预算用尽返回空。
/// 到文件尾的短读按接口语义原样返回（可能少于 want）。
async fn probe_read_window(
  r : &Reader,
  at : Int64,
  want : Int32,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  if budget.left <= 0 || want <= 0 {
    return b""
  }
  let len = probe_clamp(want, budget.left)
  let got = r.read(at~, len~)
  budget.left = budget.left - got.length().to_int64()
  got
}

///|
/// 读文件头供 sniff：先读 16 字节，ftyp 打头就只把 ftyp 盒读全（上限 probe_ftyp_cap），
/// 否则读 probe_head_len（512 字节）的探测窗口——非 ftyp 开头的文件会读到这段字节，
/// 其中可能含媒体，只供 sniff 识别容器、不解析。
async fn probe_read_head(
  r : &Reader,
  size : Int64,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  let first = probe_read_window(r, 0, probe_clamp(16, size), budget)
  if first.length() >= 8 && iso_fourcc(first, 4) == "ftyp" {
    match iso_box_span(first, 0, length=size) {
      Some((_, be)) =>
        return probe_read_window(r, 0, probe_clamp(probe_ftyp_cap, be), budget)
      None => ()
    }
  }
  probe_read_window(r, 0, probe_clamp(probe_head_len, size), budget)
}

///|
/// 顶层盒遍历：每个盒读 16 字节盒头（8 字节头的盒会连带读到紧随的 8 字节载荷开头，
/// 只用于定位、不解析），moov/moof 再读盒体窗口，mdat 只记区间、其余载荷不读。
/// 解析交给 mp4.mbt 的同步函数（iso_top_box）。盒数超上限、盒头读不满、坏盒或
/// 游标不前进都停下，按已收集的内容报告。
async fn probe_walk(
  r : &Reader,
  size : Int64,
  layout : IsoLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let mut pos : Int64 = 0
  let mut boxes : Int32 = 0
  while pos + 8 <= size && boxes < probe_max_boxes {
    let hdr = probe_read_window(r, pos, probe_clamp(16, size - pos), budget)
    if hdr.length() < 8 {
      return
    }
    guard iso_box_span(hdr, 0, length=size - pos) is Some((bs, be)) else {
      return
    }
    let typ = iso_fourcc(hdr, 4)
    let abs_bs = pos + bs
    let abs_be = pos + be
    let body : Bytes? = if typ == "moov" {
      Some(
        probe_read_window(
          r,
          abs_bs,
          probe_clamp(probe_moov_cap, abs_be - abs_bs),
          budget,
        ),
      )
    } else if typ == "moof" {
      Some(
        probe_read_window(
          r,
          abs_bs,
          probe_clamp(probe_moof_cap, abs_be - abs_bs),
          budget,
        ),
      )
    } else {
      None
    }
    iso_top_box(layout, typ, abs_bs, abs_be, body)
    boxes = boxes + 1
    // 游标必须前进；不前进（防御）就停，绝不从同一位置反复读
    if abs_be <= pos {
      return
    }
    pos = abs_be
  }
}

///|
/// 探测 `r`：按需读文件头识别容器，ISO 系（MP4/MOV/M4V 等）再按需读 moov/moof
/// 窗口解析元数据；其余容器返回只有容器信息的 Report。
/// 读取范围：文件头（ftyp 盒，或 512 字节探测窗口）、每个顶层盒的 16 字节盒头、
/// moov/moof 有界窗口、时间码首样本 4 字节；大段媒体载荷跳过、不解码（细节见文件头）。
/// 读不到的字段一律 None 或空数组；单个字段解析失败不中止整个报告。
/// reader 的 I/O 错误原样抛出。
///
/// # Example
/// ```mbt check
/// async test {
///   // 自造最小 MP4（不含媒体）：ftyp(16) + mdat(1008，载荷 1000 字节) + moov(36，只有 mvhd，时长 2 s)。
///   // moov 在文件尾：probe 读文件头识别容器、只记 mdat 区间、再按需读尾部的 moov。
///   let moov = b"\x00\x00\x00\x24moov" +
///     b"\x00\x00\x00\x1Cmvhd" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x03\xE8" +
///     b"\x00\x00\x07\xD0"
///   let data = b"\x00\x00\x00\x10ftypisom" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x03\xF0mdat" +
///     Bytes::make(1000, b'\x00') +
///     moov
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "MP4")
///   assert_eq(report.file_size, 1060L)
///   assert_true(report.duration is Some(_))
/// }
/// ```
pub async fn probe(r : &Reader) -> Report {
  let size = r.length()
  let budget = { left: probe_total_cap, }
  let head = probe_read_head(r, size, budget)
  let container = sniff(head)
  match container {
    Container::Isobmff(_) => {
      let layout = iso_layout_default()
      probe_walk(r, size, layout, budget)
      // 时间码首样本：mdat 区间收齐后按门控读 4 字节；文件在此截断就留空
      for t in layout.traks {
        if iso_tmcd_readable(t, layout.mdats) {
          let sample = probe_read_window(r, t.info.chunk0, 4, budget)
          if sample.length() == 4 {
            t.info.tmcd_start = iso_uint(sample, 0, 4)
          }
        }
      }
      let tracks = iso_make_tracks(
        layout.traks,
        layout.frags,
        layout.trex,
        layout.mdats,
      )
      Report::{
        container,
        file_size: size,
        duration: layout.duration,
        // 总平均码率：文件实际字节 × 8 ÷ 有效总秒数（容器时长，分片文件取最长轨）
        bitrate: iso_total_bitrate(size, layout.duration, tracks),
        tags: [],
        tracks,
        chapters: [],
      }
    }
    _ =>
      Report::{
        container,
        file_size: size,
        duration: None,
        bitrate: None,
        tags: [],
        tracks: [],
        chapters: [],
      }
  }
}
