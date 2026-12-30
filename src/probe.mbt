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
//   4. 时间码轨按门控另读首样本 4 字节；
//   5. RIFF WAVE（WAV / BWF）：每个 chunk 读 8 字节头，fmt / fact / ds64 / LIST(INFO) / bext / iXML
//      读有界的 chunk 体（上限见 wav.mbt），data 只记区间、不读载荷；奇数长度跳 1 个填充字节；
//   6. 原生 FLAC：每个 METADATA_BLOCK 读 4 字节头，首块 STREAMINFO 读 34 字节、第一个
//      VORBIS_COMMENT 读有界的块体（上限见 flac.mbt），其余块按长度跳过，音频帧不读。
// 解析器（mp4.mbt / sniff.mbt / wav.mbt / flac.mbt）都是同步纯函数，所有 I/O 只在这一层。
// 读量有界：单次读不超过各窗口上限、总量不超过 probe_total_cap、顶层盒数不超过
// probe_max_boxes、RIFF chunk 数不超过 wav_max_chunks、FLAC 元数据块数不超过 flac_max_blocks；
// 超出的部分按截断解析，读不到的字段一律 None 或空数组，不报假值。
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
    // 盒声明越过文件尾（iso_box_span 已把它钳到文件尾）：记「顶层有截断」，呈现跨度退路据此留空。
    // 声明大小是相对 pos 的，和「从这里到文件尾还剩多少」直接比（减法、不加 pos，不会溢出）；
    // size=0 的「到文件尾」按剩余长度返回，不算越界。
    let remain = size - pos
    if iso_box_declared_size(hdr, 0, length=remain) is Some(declared) {
      if declared > remain {
        layout.top_truncated = true
      }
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
    // 盒真实起点 = 游标 pos（32 位头 8 / 扩展头 16 都算在内）：moof 的 default-base-is-moof 载荷基准要它
    iso_top_box(layout, typ, abs_bs, abs_be, body, box_start=pos)
    boxes = boxes + 1
    // 游标必须前进；不前进（防御）就停，绝不从同一位置反复读
    if abs_be <= pos {
      return
    }
    pos = abs_be
  }
  // 顶层遍历自然结束、游标恰在文件尾（没有 1–7 字节残尾）、盒数没到上限：记「确切 EOF」。
  // 上面任何一处 return（盒头短读 / 坏盒 / 游标不前进）都不置，呈现跨度退路据此留空。
  if boxes < probe_max_boxes && pos == size {
    layout.top_exact_eof = true
  }
}

///|
/// 音频元数据落在已读的文件头窗口 `head` 里就直接切出来，
/// 否则经预算从 reader 读。
async fn audio_read(
  r : &Reader,
  head : Bytes,
  at : Int64,
  want : Int32,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  if want > 0 && at >= 0 && at <= head.length().to_int64() - want.to_int64() {
    head[at.to_int():(at + want.to_int64()).to_int()].to_owned()
  } else {
    probe_read_window(r, at, want, budget)
  }
}

///|
/// RIFF WAVE 遍历：根头（RIFF / RF64 / RIFX + WAVE）的种类和字节序已记在 `layout` 里，从第 12 字节起
/// 逐个读 8 字节 chunk 头；fmt / fact / ds64 / LIST / bext / iXML 读有界的 chunk 体，
/// data 只记区间、不读载荷；奇数长度跳 1 个填充字节；声明长度超出文件按截断；
/// chunk 数超上限、头读不满、游标不前进都停下。遍历范围不超过 RIFF 根声明的长度
/// （尾部多出来的数据不当 chunk），交 wav.mbt 的同步函数（wav_feed）解析。
async fn riff_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : WavLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let limit = riff_limit(head, size~, be=layout.big_endian)
  let mut pos : Int64 = 12
  while limit - pos >= 8 && layout.chunks < wav_max_chunks {
    let hdr = audio_read(r, head, pos, 8, budget)
    if hdr.length() < 8 {
      return
    }
    guard wav_chunk_header(hdr, be=layout.big_endian) is Some((id, declared)) else {
      return
    }
    let body_start = pos + 8
    let avail = limit - body_start
    let cap = wav_body_cap(id)
    let body : Bytes? = if cap <= 0 || avail <= 0 {
      None
    } else {
      let want : Int64 = if declared < avail { declared } else { avail }
      Some(audio_read(r, head, body_start, probe_clamp(cap, want), budget))
    }
    // RF64 的占位长度不能用于定位下一块。没有可信的 ds64 就停在 data。
    let span = if id == "data" && layout.rf64 && declared == 0xFFFFFFFFL {
      guard layout.data_start < 0L && layout.ds64_data_size is Some(n) else {
        return
      }
      n
    } else {
      declared
    }
    wav_feed(layout, id, body_start~, declared=span, file_size=limit, body)
    layout.chunks += 1
    if span >= avail {
      return
    }
    pos = body_start + span + span % 2L
  }
}

///|
/// 原生 FLAC 元数据遍历：从第 4 字节起逐个读 4 字节 METADATA_BLOCK 头（末块标记 + 类型 + 24 位长度）；
/// 只有首块 STREAMINFO（恰 34 字节）和第一个 VORBIS_COMMENT（上限 flac_comment_cap）读体，
/// 其余块按长度跳过不读体；音频帧在末块之后，不读。块长超出文件按截断；块数超上限、头读不满、
/// 游标不前进都停。解析交给 flac.mbt 的同步函数（flac_feed）。
async fn flac_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : FlacLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let mut pos : Int64 = 4
  while size - pos >= 4 && layout.blocks < flac_max_blocks {
    let hdr = audio_read(r, head, pos, 4, budget)
    if hdr.length() < 4 {
      return
    }
    guard flac_block_header(hdr) is Some((last, typ, len)) else { return }
    let body_start = pos + 4
    let avail = size - body_start
    let body : Bytes? = if typ == 0 &&
      layout.blocks == 0 &&
      len == flac_streaminfo_len.to_int64() &&
      avail >= flac_streaminfo_len.to_int64() {
      Some(audio_read(r, head, body_start, flac_streaminfo_len, budget))
    } else if typ == 4 && !layout.comment_seen && avail > 0 {
      let want : Int64 = if len < avail { len } else { avail }
      Some(
        audio_read(
          r,
          head,
          body_start,
          probe_clamp(flac_comment_cap, want),
          budget,
        ),
      )
    } else {
      None
    }
    flac_feed(layout, typ~, len~, body)
    layout.blocks = layout.blocks + 1
    if last {
      return
    }
    // 推进到下一块：声明长度到达或超出文件尾就到文件尾（截断）
    let next : Int64 = if len >= avail { size } else { body_start + len }
    // 游标必须前进；不前进（防御）就停
    if next <= pos {
      return
    }
    pos = next
  }
}

///|
/// 探测 `r`：按需读文件头识别容器，ISO 系（MP4/MOV/M4V 等）再按需读 moov/moof
/// 窗口解析元数据；RIFF WAVE（WAV / BWF）按需读各 chunk 头和有界的 chunk 体；
/// 原生 FLAC 按需读各元数据块头、STREAMINFO 和有界的 VORBIS_COMMENT；其余容器返回只有容器信息的 Report。
/// 读取范围：文件头（ftyp 盒，或 512 字节探测窗口）、每个顶层盒的 16 字节盒头、
/// moov/moof 有界窗口、时间码首样本 4 字节；RIFF 每个 chunk 的 8 字节头、小块的有界体；
/// FLAC 每个元数据块的 4 字节头、STREAMINFO 34 字节、注释块的有界体；
/// 大段媒体载荷（mdat / data / 音频帧）跳过、不解码（细节见文件头）。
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
///
/// ```mbt check
/// async test {
///   // 自造最小 WAV：RIFF + fmt(PCM 16 位、双声道、48 kHz) + data(400 帧 × 4 字节)。
///   // data 载荷不读，时长由 data 长度 ÷ 帧长证出：400 ÷ 48000 秒。
///   // chunk 是 id 在前、长度在后
///   let fmt = b"fmt " +
///     b"\x10\x00\x00\x00" +
///     b"\x01\x00" +
///     b"\x02\x00" +
///     b"\x80\xBB\x00\x00" +
///     b"\x00\xEE\x02\x00" +
///     b"\x04\x00" +
///     b"\x10\x00"
///   // RIFF 长度 1636 = 4（WAVE）+ 24（fmt）+ 1608（data）
///   let data = b"RIFF" +
///     b"\x64\x06\x00\x00" +
///     b"WAVE" +
///     fmt +
///     b"data" +
///     b"\x40\x06\x00\x00" +
///     Bytes::make(1600, b'\x00')
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "WAV")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 400, timescale: 48000, }))
/// }
/// ```
///
/// ```mbt check
/// async test {
///   // 自造最小 FLAC：fLaC + 一个末块 STREAMINFO（48 kHz、双声道、16 位、144000 采样）。
///   // 元数据块头是「末块标记 + 类型 + 24 位长度」：0x80 0x00 0x00 0x22。
///   // 时长 = 总采样数 ÷ 采样率 = 144000 ÷ 48000 秒；音频帧不读。
///   let streaminfo = b"\x10\x00\x10\x00" +
///     b"\x00\x00\x00\x00\x00\x00" +
///     b"\x0B\xB8\x02\xF0" +
///     b"\x00\x02\x32\x80" +
///     Bytes::make(16, b'\x00')
///   let data = b"fLaC" + b"\x80\x00\x00\x22" + streaminfo
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "FLAC")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 144000, timescale: 48000, }))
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
      // 遍历坏掉的 moof 里整段缺席的轨不拿半截当全轨（在组装 Track 前标好，不改读取）
      iso_mark_lost_frags(layout.frags, layout.frag_times)
      let tracks = iso_make_tracks(
        layout.traks,
        layout.frags,
        layout.trex,
        layout.mdats,
      )
      Report::{
        container,
        file_size: size,
        // 有效 mvhd 时长优先；没有时只在证据齐全（见 iso_frag_presentation_span）用分片最晚呈现终点，
        // 码率仍只按 mvhd 口径（layout.duration），不随退路变
        duration: match layout.duration {
          Some(d) => Some(d)
          None => iso_frag_presentation_span(layout)
        },
        // 总平均码率：文件实际字节 × 8 ÷ 有效总秒数（容器时长，分片文件取最长轨）
        bitrate: iso_total_bitrate(size, layout.duration, tracks),
        tags: [],
        tracks,
        chapters: [],
      }
    }
    Riff("WAVE") => {
      let layout = wav_layout_default()
      let (be, rf64, is_wave) = riff_root(head)
      layout.big_endian = be
      layout.rf64 = rf64
      if is_wave {
        riff_walk(r, size, head, layout, budget)
      }
      wav_report(container~, file_size=size, layout)
    }
    Flac => {
      let layout = flac_layout_default()
      flac_walk(r, size, head, layout, budget)
      flac_report(container~, file_size=size, layout)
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
