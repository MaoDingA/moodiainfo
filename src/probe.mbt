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
//      VORBIS_COMMENT 读有界的块体（上限见 flac.mbt），其余块按长度跳过，音频帧不读；
//   7. Matroska / WebM：元素头按 ID 长度、尺寸长度分段读（合计不超过 16 字节，不预读头外字节），
//      SeekHead / Info / Tracks / Tags / Chapters 各读一段有界窗口（上限见 mkv.mbt），
//      Cluster 等载荷按声明跳过、不读；
//   8. MPEG 音频（MP3 / MP2 / MP1）：ID3v2 标签头 10 字节、每个文本帧头 10 字节和有界的体（上限见 id3.mbt，
//      封面等非文本帧只按尺寸跳过）、音频起点 4 字节帧头、首帧索引窗口（≤320 字节，找 Xing / Info / VBRI 及其后的
//      LAME 扩展）、第二帧头 4 字节、ID3v1 尾标 128 字节；音频载荷不扫；
//   9. AAC ADTS：首帧头先 7 字节，先核声明头区 ≤ 帧长；有保护且多块再读位置表（≤ 6 字节）、有保护再读头部 CRC 2 字节，
//      之后按帧长跳读后续帧头（≤ 64 帧、帧头读量 ≤ 960 字节）核链，CRC 值不校验、只核结构；ID3v1 尾标 128 字节；
//      raw_data_block 载荷不读。ID3v2 之后接 ADTS 的也走这里。
//  10. AIFF / AIFC：FORM 头 12 字节、每块 8 字节块头，COMM 读有界的体（≤ 64）、NAME / AUTH / ANNO / (c) 读有界的体
//      （≤ 4096，按块长当普通文本、剔尾 NUL，不猜 Pascal 长度）、SSND 只读前 8 字节（offset / blockSize），
//      其余块按尺寸跳过，奇数长度补 1 字节对齐；声音数据不读。
//  11. CAF：文件头 8 字节、每块 12 字节块头（ID + 64 位尺寸；循环先核 size − pos ≥ 12 再进），desc 读 32 字节、
//      pakt 读有界的体（≤ 64，含包表开头）、info 读有界的体（≤ 4096）、data 只读 4 字节编辑计数（声明够但 Reader 短读
//      就不按声明算），其余块按尺寸跳过；声音数据不读。
//  12. AVI（RIFF "AVI "）：根 12 字节后逐块 8 字节头，LIST 只按严格父子层级下潜（根 → hdrl / INFO，hdrl → strl / odml，深度 ≤ 3），
//      种类 4 字节必须在该 LIST 声明的体内；avih / strh 读满 56、dmlh 读满声明（标准长 8、短 4；声明或父余量不足就不读），strf ≤ 4096、
//      strn ≤ 256、INFO 小块 ≤ 4096，体没读够就不解析；movi / JUNK / 索引按尺寸跳过、载荷不读；首段之后的 RIFF AVIX 续段每段只读
//      12 字节根头（先核 RIFF/RIFX + AVIX + 长度 ≥ 4 再计数，字节序随续段根种类，下一段按偶数对齐；头实回短记证据不足）；首段根长 0..3 不走块。
//  13. MPEG-2 PS：pack 头 14 字节 + 填充、可选系统头（6 + header_length，上限 ps_sys_cap）、PSM（0xBC，≤ 6 + 1018）、
//      每个 PES 包只读起始码 + 长度 + 可选头（≤ 9 + 255），载荷按声明长度跳过不读；读窗 ≤ ps_window_cap（ps.mbt）。
// 解析器（mp4.mbt / sniff.mbt / wav.mbt / flac.mbt / mkv.mbt / mp3.mbt / id3.mbt / adts.mbt / aiff.mbt / caf.mbt / avi.mbt）都是同步纯函数，所有 I/O 只在这一层。
// 读量有界：单次读不超过各窗口上限、总量不超过 probe_total_cap、顶层盒数不超过
// probe_max_boxes、RIFF chunk 数不超过 wav_max_chunks、FLAC 元数据块数不超过 flac_max_blocks、
// ID3 帧数不超过 id3_max_frames；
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
/// QuickTime 章节列表（mp4_chap.mbt 的异步半边）：认定章节文本轨 → 展开样本表 → 每章只读自己的样本（字节数 ≤ iso_chap_max_text、
/// 偏移完整落在某个 mdat 载荷内、且不与别的轨的样本实现重叠（伪装成章节的音视频载荷不读）、走预算；读不到 / 越界 / 虚拟大偏移 → 标题留空、起点照报）→ 起点 / 终点按精确时间映射
/// （映射做不了、或起点不严格递增 → 整个列表不报）。终点只取下一章起点，最后一章不猜。
async fn iso_read_chapters(
  r : &Reader,
  layout : IsoLayout,
  budget : ProbeBudget,
) -> Array[Chapter] raise ReaderError {
  guard iso_chapter_pick(layout.traks) is Some(chap) else { return [] }
  guard iso_chapter_samples(chap) is Some(samples) else { return [] }
  guard iso_chapter_time_base(chap) is Some((ts, map)) else { return [] }
  if samples.length() == 0 {
    return []
  }
  let starts : Array[Int64] = []
  for s in samples {
    guard map(s.start) is Some(m) else { return [] }
    // 章节起点必须严格递增：重复 / 降序会让「下一章起点」早于本章，映射不可靠 → 不报（轨仍认定）
    if starts.length() > 0 && m <= starts[starts.length() - 1] {
      return []
    }
    starts.push(m)
  }
  // 别的轨的样本实现间（按各自索引 + 分片已证区间算、只一次、相交的合并；截断标志按合并前条数算）：章节样本若落在里面就是伪装成章节的音视频载荷 → 不读
  let (others, others_capped) = iso_chap_other_ranges(
    layout.traks,
    layout.frags,
    chap.id,
  )
  let out : Array[Chapter] = []
  for i, s in samples {
    let title = if s.size >= 0 &&
      s.size <= iso_chap_max_text &&
      iso_in_mdat_payload(s.offset, s.size.to_int64(), layout.mdats) &&
      !(others_capped ||
      iso_chap_hits_range(others, s.offset, s.size.to_int64())) {
      // 读到的必须恰好是声明的字节数（预算扣完 / 短读 → None；判断在 iso_chap_title_of_read，同步可测）
      iso_chap_title_of_read(
        probe_read_window(r, s.offset, s.size, budget),
        s.size,
      )
    } else {
      None
    }
    guard Duration::make(units=starts[i], timescale=ts.to_int64()) is Some(sd) else {
      return []
    }
    let next = if i + 1 < starts.length() { Some(starts[i + 1]) } else { None }
    let end = match next {
      Some(n) => Duration::make(units=n, timescale=ts.to_int64())
      None => None
    }
    if next is Some(_) && end is None {
      return []
    }
    out.push({ title, start: sd, end, })
  }
  out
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
  // 有没有哪个顶层盒的声明长过了文件尾（截断 / 缺尾）：有就不是「全文件扫完」（mp4_timing1；解析本身照旧按裁过的盒体走）
  let mut declared_over = false
  // 同义的溢出安全版（frag_duration3，只给 top_exact_eof 用）：sz > size − pos，不做 pos + sz
  let mut declared_over_safe = false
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
    match iso_box_header(hdr, 0, length=size - pos) {
      Some((_h, sz)) => {
        if pos + sz > size {
          declared_over = true
        }
        if sz > size - pos {
          declared_over_safe = true
        }
      }
      None => ()
    }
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
    iso_top_box(layout, typ, abs_bs, abs_be, body, box_start=pos)
    boxes = boxes + 1
    // 游标必须前进；不前进（防御）就停，绝不从同一位置反复读
    if abs_be <= pos {
      return
    }
    pos = abs_be
  }
  // 走到文件尾（剩不足一个盒头的尾字节不算）且没有盒声明越过文件尾，才算全文件扫完；上面任何一处 return 都留下 false（mp4_timing1）
  if pos + 8 > size && !declared_over {
    layout.top_scan_complete = true
  }
  // 确切 EOF（frag_duration3）：游标恰等于文件尾（尾余 1–7 字节不算）且无盒声明越过文件尾（溢出安全比较）；只给呈现跨度推导用
  if pos == size && !declared_over_safe {
    layout.top_exact_eof = true
  }
}

///|
/// RIFF 遍历用的一段读取：落在已读的文件头窗口 `head` 里就直接切出来（不再读），
/// 否则经预算从 reader 读。
async fn riff_read(
  r : &Reader,
  head : Bytes,
  at : Int64,
  want : Int32,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  if want > 0 && at >= 0 && at + want.to_int64() <= head.length().to_int64() {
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
    let hdr = riff_read(r, head, pos, 8, budget)
    if hdr.length() < 8 {
      return
    }
    guard wav_chunk_header(hdr, be=layout.big_endian) is Some((id, declared)) else {
      return
    }
    let body_start = pos + 8
    // 可用体按 RIFF 根声明的长度算（不按文件尾）：根在 fmt / data 中间就结束的，剩余字节不当 chunk 体
    let avail = limit - body_start
    let cap = wav_body_cap(id)
    let body : Bytes? = if cap <= 0 || avail <= 0 {
      None
    } else {
      let want : Int64 = if declared < avail { declared } else { avail }
      Some(riff_read(r, head, body_start, probe_clamp(cap, want), budget))
    }
    // RF64 的占位长度不能用于定位下一块；没有可信的 ds64 数据长就停在 data
    let span = if id == "data" && layout.rf64 && declared == 0xFFFFFFFFL {
      guard layout.data_start < 0L && layout.ds64_data_size is Some(n) else {
        return
      }
      n
    } else {
      declared
    }
    wav_feed(layout, id, body_start~, declared=span, file_size=limit, body)
    layout.chunks = layout.chunks + 1
    if span >= avail {
      return
    }
    pos = body_start + span + span % 2L
  }
}

///|
/// FLAC 遍历用的一段读取：落在已读的文件头窗口 `head` 里就直接切出来（不再读），
/// 否则经预算从 reader 读。与 `riff_read` 同一策略。
async fn flac_read(
  r : &Reader,
  head : Bytes,
  at : Int64,
  want : Int32,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  if want > 0 && at >= 0 && at + want.to_int64() <= head.length().to_int64() {
    head[at.to_int():(at + want.to_int64()).to_int()].to_owned()
  } else {
    probe_read_window(r, at, want, budget)
  }
}

///|
/// 原生 FLAC 元数据遍历：从第 4 字节起逐个读 4 字节 METADATA_BLOCK 头（末块标记 + 类型 + 24 位长度）；
/// 只有首块 STREAMINFO（恰 34 字节）和第一个 VORBIS_COMMENT（上限 flac_comment_cap）读体，
/// 其余块按长度跳过不读体；音频帧在末块之后，不读。块长超出文件按截断；块数超上限、头读不满、
/// 游标不前进都停；末块之后记音频帧区起点（末块声明长度越过文件尾 → 不记）。解析交给 flac.mbt 的同步函数（flac_feed）。
async fn flac_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : FlacLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let mut pos : Int64 = 4
  while pos + 4 <= size && layout.blocks < flac_max_blocks {
    let hdr = flac_read(r, head, pos, 4, budget)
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
      Some(flac_read(r, head, body_start, flac_streaminfo_len, budget))
    } else if typ == 4 && !layout.comment_seen && avail > 0 {
      let want : Int64 = if len < avail { len } else { avail }
      Some(
        flac_read(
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
      // 音频帧区起点 = 末块体尾；末块声明长度越过文件尾（截断）→ 没有音频帧区
      layout.audio_start = if len < avail { body_start + len } else { -1L }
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
/// MP3 / ID3 遍历用的一段读取：落在已读的文件头窗口 `head` 里就直接切出来（不再读），
/// 否则经预算从 reader 读。与 `riff_read` 同一策略。
/// 预读窗内直接切，窗外走 Reader（短读原样返回，调用方按实际长度判断）；`at + want` 先核再相加，at 贴近 Int64 最大不回绕。
async fn mp3_read(
  r : &Reader,
  head : Bytes,
  at : Int64,
  want : Int32,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  let head_len = head.length().to_int64()
  if want > 0 && at >= 0L && at <= head_len && want.to_int64() <= head_len - at {
    head[at.to_int():(at + want.to_int64()).to_int()].to_owned()
  } else {
    probe_read_window(r, at, want, budget)
  }
}

///|
/// ID3v2 遍历：核 10 字节标签头（版本 2..4、syncsafe 尺寸），按尺寸定音频起点（尺寸超出文件就找不到音频）；
/// v2.2 整体跳过；v2.3 / v2.4 的文本帧（T*** / COMM / USLT）读有界的体（上限 id3_frame_body_cap），
/// 其他帧（封面等）只按声明尺寸跳过、不读体；压缩 / 加密 / 分组帧跳过；带全局反同步标志的标签把体
/// 整体读入（上限 id3_tag_body_cap）解回后解析；扩展头按版本口径跳过；footer 占 10 字节。
/// 解析交给 id3.mbt 的同步函数。预算共用。
async fn id3_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : Id3Layout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  if size < 10 ||
    head.length() < 10 ||
    !wav_bytes_eq(head, at=0, pattern=b"ID3") {
    layout.audio_start = 0L
    return
  }
  let (major, flags, tag_size) = match id3_parse_header(head) {
    Some(v) => v
    None => {
      layout.audio_start = -1L
      return
    }
  }
  let footer = major == 4 && (flags & 0x10) != 0
  let tag_end = 10L + tag_size + (if footer { 10L } else { 0L })
  if tag_end > size {
    // 标签自己就超出文件：音频起点不可知
    layout.audio_start = -1L
    return
  }
  layout.audio_start = tag_end
  if major == 2 {
    return
  }
  // 帧只到 footer 之前：footer 的 10 字节不当帧
  let frames_end = tag_end - (if footer { 10L } else { 0L })
  let mut pos = 10L
  if (flags & 0x40) != 0 {
    // 扩展头：v2.3 的尺寸不含自身 4 字节、普通大端；v2.4 的尺寸含自身、syncsafe。
    // 标签里剩不足 4 字节就不读（不越出标签边界），一帧都不解析
    if pos + 4 > frames_end {
      return
    }
    let eh = mp3_read(r, head, pos, 4, budget)
    let ext : Int64 = if major == 3 {
      4L + iso_uint(eh, 0, 4)
    } else {
      id3_syncsafe(eh, at=0).unwrap_or(-1L)
    }
    if ext < 4L || pos + ext > frames_end {
      return
    }
    pos = pos + ext
  }
  if (flags & 0x80) != 0 && major == 3 {
    // v2.3 全局反同步：整个标签体存的是反同步后的字节、帧尺寸按解回后的数据算，
    // 所以整段读入解回一次再按帧解析（封面字节可能被读入，有上限）。
    // v2.4 的全局位只是「所有帧都带帧级反同步」的提示，帧尺寸是存储尺寸，必须逐帧按存储尺寸推进、
    // 只在帧级标志置位时解回一次——不能在这里预先整体解回（会二次解回、错位）
    let want = probe_clamp(id3_tag_body_cap, frames_end - pos)
    let body = mp3_read(r, head, pos, want, budget)
    id3_parse_frames_buffer(id3_de_unsync(body), major~, layout.tags)
    return
  }
  let mut frames = 0
  while pos + 10 <= frames_end && frames < id3_max_frames {
    let hdr = mp3_read(r, head, pos, 10, budget)
    if hdr.length() < 10 {
      return
    }
    guard id3_parse_frame_header(hdr, major~) is Some((id, sz, f2)) else {
      return
    }
    // 填充区（ID 全 0）或尺寸越界：到标签尾了
    if sz < 0L || sz > frames_end - pos - 10L {
      return
    }
    frames = frames + 1
    if !id3_frame_skip(f2, major~) && (id3_is_text(id) || id3_is_comment(id)) {
      let body = mp3_read(
        r,
        head,
        pos + 10L,
        probe_clamp(id3_frame_body_cap, sz),
        budget,
      )
      let mut text = if id3_frame_unsynced(f2, major~) {
        id3_de_unsync(body)
      } else {
        body
      }
      if id3_frame_has_dli(f2, major~) {
        text = id3_strip_dli(text)
      }
      id3_parse_frame(id, text, major~, layout.tags)
    }
    // 零长度帧也前进 10（帧头），不会零进展
    pos = pos + 10L + sz
  }
}

///|
/// 在 `at` 读一个 ADTS 帧头：先读 7 字节固定头，从中取帧长和形状（是否带头部 CRC、块数），**先核声明头区
/// （7 + 位置表〔有保护且多块〕+ 头部 CRC〔有保护〕）≤ 帧长**，装不下就到此为止、不再读任何字节；
/// 装得下再把头区剩下的字节一次读齐（位置表在前、头部 CRC 在后）——位置表是头的一部分，读不齐整个头就不认。
/// 读量不超过有效音频剩余 `span`，也不超过帧链读量上限 `meter`；帧长必须在区间里（adts_parse_header 按 `avail` 核）。
async fn adts_read_header(
  r : &Reader,
  head : Bytes,
  at : Int64,
  span : Int64,
  budget : ProbeBudget,
  meter~ : ProbeBudget,
) -> AdtsInfo? raise ReaderError {
  if at < 0L || span < adts_header_len.to_int64() {
    return None
  }
  if meter.left < adts_header_len.to_int64() {
    return None
  }
  let h7 = mp3_read(r, head, at, adts_header_len, budget)
  meter.left = meter.left - h7.length().to_int64()
  let (has_crc, blocks) = match adts_header_shape(h7) {
    Some(v) => v
    None => return None
  }
  let region = adts_header_region(has_crc~, blocks~)
  let frame_len = match adts_header_frame_len(h7) {
    Some(v) => v
    None => return None
  }
  // 声明头区比帧长大：不认，也不读位置表 / CRC（不得读过帧末）
  if frame_len < region {
    return None
  }
  let rest = region - adts_header_len
  let mut h = h7
  if rest > 0 {
    if span < region.to_int64() || meter.left < rest.to_int64() {
      return None
    }
    let hr = mp3_read(r, head, at + adts_header_len.to_int64(), rest, budget)
    meter.left = meter.left - hr.length().to_int64()
    if hr.length() < rest {
      return None
    }
    h = h + hr
  }
  adts_parse_header(h, avail=span)
}

///|
/// 有界帧链：从 `audio` 起按帧长跳读帧头，最多 adts_chain_max_frames 帧、帧头读量最多 adts_chain_max_bytes
/// 字节（`meter`）。每一帧头都要有效，且 profile / 采样率 / 声道 / ID 位与首帧一致（块数、帧长可逐帧不同）。
/// 返回 (首帧头, 链)：链只在「走到有效音频区间末尾正好用尽 `span`、帧数 ≥ 2、没碰上限」时给；中途遇到坏头、
/// 参数变化、区间不够、读量用尽、走满帧数上限都停，链不给（首帧头仍给）。Σ 块数 × 1024 只对 MAIN / LC 计；
/// 遇到 SSR 等依据未核实的 profile，采样数记 0（链给了也不出时长）。载荷不读；reader 的 I/O 错误原样抛出。
async fn adts_chain(
  r : &Reader,
  head : Bytes,
  audio : Int64,
  span : Int64,
  budget : ProbeBudget,
) -> (AdtsInfo?, AdtsChain?) raise ReaderError {
  let meter : ProbeBudget = { left: adts_chain_max_bytes, }
  let mut pos = 0L
  let mut frames = 0L
  let mut samples = 0L
  let mut bytes = 0L
  let mut first : AdtsInfo? = None
  let mut broken = false
  while frames < adts_chain_max_frames &&
        pos + adts_header_len.to_int64() <= span &&
        !broken {
    let got = match
      adts_read_header(r, head, audio + pos, span - pos, budget, meter~) {
      None => {
        broken = true
        None
      }
      Some(g) => Some(g)
    }
    match got {
      None => ()
      Some(g) => {
        match first {
          None => first = Some(g)
          Some(f) =>
            if g.profile != f.profile ||
              g.sample_rate != f.sample_rate ||
              g.channels != f.channels ||
              g.mpeg2 != f.mpeg2 {
              broken = true
            }
        }
        if !broken {
          frames = frames + 1L
          bytes = bytes + g.frame_len
          samples = samples +
            (if g.profile == 0 || g.profile == 1 {
              g.blocks.to_int64() * adts_samples_per_block
            } else {
              0L
            })
          pos = pos + g.frame_len
        }
      }
    }
  }
  // 链完整 = 中途没断、走到区间末尾正好用尽、帧数 ≥ 2（碰帧数上限时 pos 必然 < span，自然不完整）
  let complete = !broken && frames >= 2L && pos == span
  let chain : AdtsChain? = if frames >= 1L {
    Some({ frames, samples, bytes, complete, })
  } else {
    None
  }
  (first, chain)
}

///|
/// AAC ADTS 遍历（文件以 ADTS 同步字开头，无 ID3v2）：读 ID3v1 尾标（独立事实），算有效音频区间，
/// 走有界帧链。载荷不读。预算共用；reader 的 I/O 错误原样抛出。
async fn adts_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : AdtsLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let mut has_v1 = false
  if size >= 128L {
    let v1 = mp3_read(r, head, size - 128L, 128, budget)
    has_v1 = id3_parse_v1(v1, layout.tags)
  }
  let span = size - (if has_v1 { 128L } else { 0L })
  let (first, chain) = adts_chain(r, head, 0L, span, budget)
  layout.first = first
  layout.chain = chain
}

///|
/// AIFF / AIFC 遍历：12 字节 FORM 头定范围（声明的尺寸超出文件 → 截断标记、范围按文件截），逐块读 8 字节块头，
/// COMM / 文本块读有界的体、SSND 只读 8 字节（offset / blockSize；声明够 8 字节却短读 → 数据字节留空；多于一个 SSND →
/// 矛盾标记、码率留空）、其余按尺寸跳过；奇数长度补 1 字节对齐；块越出 FORM 就停。载荷不读；预算共用；I/O 错误原样
/// 抛出。解析交给 aiff.mbt 的同步函数。
async fn aiff_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : AiffLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let hdr = mp3_read(r, head, 0, 12, budget)
  if hdr.length() < 12 {
    return
  }
  layout.form_type = iso_fourcc(hdr, 8)
  let form_size = aiff_be32(hdr, at=4)
  if form_size < 4L {
    layout.truncated = true
    return
  }
  let declared_end = 8L + form_size
  let mut form_end = declared_end
  if form_end > size {
    layout.truncated = true
    form_end = size
  }
  let mut pos = 12L
  let mut n = 0
  while pos + 8L <= form_end && n < aiff_max_chunks {
    let ch = mp3_read(r, head, pos, 8, budget)
    if ch.length() < 8 {
      break
    }
    let id = iso_fourcc(ch, 0)
    let csz = aiff_be32(ch, at=4)
    let data_at = pos + 8L
    let data_end = data_at + csz
    // 块越出 FORM 范围：截断，停
    if data_end > form_end {
      layout.truncated = true
      break
    }
    if aiff_is4(ch, at=0, s=b"COMM") {
      let body = mp3_read(
        r,
        head,
        data_at,
        probe_clamp(aiff_comm_cap, csz),
        budget,
      )
      aiff_parse_comm(body, layout, aifc=layout.form_type == "AIFC")
    } else if aiff_is4(ch, at=0, s=b"SSND") {
      let body = mp3_read(r, head, data_at, probe_clamp(8, csz), budget)
      // 多于一个 SSND：以最后一个为准记数据字节，但标矛盾（码率不留伪精确值）
      if layout.ssnd_count > 0 {
        layout.ssnd_conflict = true
      }
      if body.length() >= 8 {
        let offset = aiff_be32(body, at=0)
        let declared = csz - 8L - offset
        layout.ssnd_data = if declared < 0L { None } else { Some(declared) }
      } else if csz >= 8L {
        // 声明够 8 字节却没读够（短读）：不按声明算
        layout.ssnd_data = None
      }
      layout.ssnd_count = layout.ssnd_count + 1
    } else if id == "NAME" || id == "AUTH" || id == "ANNO" || id == "(c) " {
      let body = mp3_read(
        r,
        head,
        data_at,
        probe_clamp(aiff_text_cap, csz),
        budget,
      )
      aiff_parse_text(id, body, layout)
    }
    pos = data_end + (csz & 1L)
    n = n + 1
  }
}

///|
/// AVI 遍历：RIFF 根 12 字节之后逐块读 8 字节头（复用 riff_read / riff_limit / wav_chunk_header，RIFX 大端随根）。
/// LIST 只按严格父子层级下潜：根 → hdrl / INFO，hdrl → strl / odml（深度 ≤ avi_max_depth；进 strl 开一条流、出 strl 关掉），
/// 顶级伪 strl / INFO 内嵌 hdrl / 嵌套 strl 都不下潜；种类 4 字节必须在该 LIST 声明的体内（长度 0..3 不读下一块）；
/// LIST 的体尾与父里的下一同级位置分开（奇数填充不算进子范围，出栈时越过）。
/// avih / strh 读满 56（声明或父余量不足 56 就不读，不缩短 want 当完整）、strf ≤ avi_strf_cap、strn ≤ avi_strn_cap、dmlh 8、
/// INFO 小块 ≤ avi_tag_cap，请求 = min(上限, 声明, 父边界内余量)，体没读够（Reader 实际短读）就不解析；
/// JUNK / idx1 / indx 等不读体；块越出父 LIST 或文件 → 按父边界截；块数 ≤ avi_max_chunks、游标不前进就停。
/// 首段走完后在同一文件里认 RIFF AVIX 续段：每段只读 12 字节根头、按声明长度跳到下一段（≤ avi_max_segments 段；先核
/// RIFF/RIFX、体类型 AVIX、长度 ≥ 4 再计数，长度按续段自己的根种类读字节序，下一段按偶数对齐，首段声明为奇数时先补 1 字节），
/// 不扫 movi；声明超出文件只记截断，不是 RIFF AVIX 的字节是尾巴；12 字节头实回短（文件里够 12 字节）记证据不足，不当成无续段。
/// 首段根长 0..3 不是合法根：不走块、不扫续段。载荷不读；预算共用；I/O 错误原样抛出。解析交给 avi.mbt 的同步函数。
async fn avi_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : AviLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let limit = riff_limit(head, size~, be=layout.big_endian)
  let mut pos = 12L
  // 首段 RIFF 自己的声明：长度 0..3 不是合法根（riff_limit 会退到文件尾、把整个文件当父块）→ 不走块、不扫续段、不报轨；
  // 结尾超出文件 → 记截断（riff_limit 已按文件截）
  let root_declared = wav_u32(head, at=4, be=layout.big_endian)
  if root_declared < 4L {
    layout.root_invalid = true
    return
  }
  // 流式写入标志：RIFF 根声明全 1（长度未知、未回填）——与「声明超出文件」（root_truncated，普通截断也会）分开记
  if root_declared == 0xFFFFFFFFL {
    layout.root_streamed = true
  }
  if 8L + root_declared > size {
    layout.root_truncated = true
  }
  // LIST 栈：(体结尾（不含奇数填充）, 种类, 父里的下一同级位置（体尾 + 奇数填充）)
  let stack : Array[(Int64, String, Int64)] = []
  while layout.chunks < avi_max_chunks {
    // 退出已到尾的 LIST；退出后游标至少跳到父里的下一同级位置（越过这个 LIST 的奇数填充）
    while stack.length() > 0 && pos >= stack[stack.length() - 1].0 {
      match stack.pop() {
        Some((_, "strl", after)) => {
          avi_leave_strl(layout)
          if after > pos {
            pos = after
          }
        }
        Some((_, _, after)) => if after > pos { pos = after }
        None => ()
      }
    }
    let parent_end = if stack.length() == 0 {
      limit
    } else {
      stack[stack.length() - 1].0
    }
    if pos + 8L > parent_end {
      if stack.length() == 0 {
        break
      }
      // 父 LIST 尾部凑不满一个块头：跳到父尾再出栈
      pos = parent_end
      continue
    }
    let hdr = riff_read(r, head, pos, 8, budget)
    if hdr.length() < 8 {
      break
    }
    guard wav_chunk_header(hdr, be=layout.big_endian) is Some((id, declared)) else {
      break
    }
    layout.chunks = layout.chunks + 1
    let body_start = pos + 8L
    let avail = parent_end - body_start
    let in_kind = if stack.length() == 0 {
      ""
    } else {
      stack[stack.length() - 1].1
    }
    // 体尾与下一同级位置分开：体尾 = body_start + 声明（越出父边界按父边界）；下一同级 = 体尾 + 奇数填充（不越过父边界）
    let body_end = if declared >= avail {
      parent_end
    } else {
      body_start + declared
    }
    let next = if body_end + (declared & 1L) > parent_end {
      parent_end
    } else {
      body_end + (declared & 1L)
    }
    let mut descended = false
    if id == "LIST" {
      // 种类 4 字节必须落在这个 LIST 自己声明的体内（长度 0..3 不读下一块）
      if declared >= 4L && avail >= 4L && stack.length() < avi_max_depth {
        let kindb = riff_read(r, head, body_start, 4, budget)
        if kindb.length() == 4 {
          let kind = iso_fourcc(kindb, 0)
          // 根级 LIST movi：只记载荷区间（末尾已按父边界 / 文件截）与头窗里的前几个字节（零 I/O 的切片），
          // 给每声道采样数做容量核；不下潜、不扫载荷
          if kind == "movi" &&
            stack.length() == 0 &&
            layout.movi_payload_start < 0L {
            layout.movi_payload_start = body_start + 4L
            layout.movi_payload_end = body_end
            // 流式写入标志：movi 声明全 1（长度未知）——strh 占位 dwLength 的佐证，不单独定性
            if declared == 0xFFFFFFFFL {
              layout.movi_streamed = true
            }
            // 头窗切片先在 Int64 里判范围并限到 movi 实际末，再转 Int32（大偏移不混用）
            let from64 = body_start + 4L
            let head_len64 = head.length().to_int64()
            let cap64 = avi_movi_peek_cap.to_int64()
            let mut to64 = if from64 + cap64 < head_len64 {
              from64 + cap64
            } else {
              head_len64
            }
            if to64 > body_end {
              to64 = body_end
            }
            if from64 >= 0L && from64 < to64 && to64 <= head_len64 {
              layout.movi_peek = head[from64.to_int():to64.to_int()].to_owned()
            }
          }
          // 严格父子层级：根 → hdrl / INFO；hdrl → strl / odml；其余一律不下潜（顶级伪 strl、INFO 内嵌 hdrl、嵌套 strl 都不认）
          let allowed = match in_kind {
            "" => kind == "hdrl" || kind == "INFO"
            "hdrl" => kind == "strl" || kind == "odml"
            _ => false
          }
          if allowed {
            if kind == "strl" {
              avi_enter_strl(layout)
            }
            // 进栈的是这个 LIST 的体尾（不含填充）与父里的下一同级位置；游标跳到种类 4 字节之后，子块从那里开始
            stack.push((body_end, kind, next))
            descended = true
          }
        }
      }
    } else if id == "avih" && in_kind == "hdrl" {
      // 固定 56 字节头：声明不足 56 或父边界内余量不足 56 都不读（不能缩短 want 当完整）
      if declared >= 56L && avail >= 56L {
        let body = riff_read(r, head, body_start, 56, budget)
        if body.length() == 56 {
          avi_parse_avih(layout, body)
        }
      }
    } else if id == "strh" && in_kind == "strl" {
      if declared >= 56L && avail >= 56L {
        let body = riff_read(r, head, body_start, 56, budget)
        if body.length() == 56 {
          match avi_current(layout) {
            Some(stream) => avi_parse_strh(stream, body, be=layout.big_endian)
            None => ()
          }
        }
      }
    } else if id == "strf" && in_kind == "strl" {
      let want = probe_clamp(
        avi_strf_cap,
        if declared < avail {
          declared
        } else {
          avail
        },
      )
      let body = riff_read(r, head, body_start, want, budget)
      if body.length() == want {
        match avi_current(layout) {
          Some(stream) => avi_parse_strf(stream, body, be=layout.big_endian)
          None => ()
        }
      }
    } else if id == "strn" && in_kind == "strl" {
      let want = probe_clamp(
        avi_strn_cap,
        if declared < avail {
          declared
        } else {
          avail
        },
      )
      let body = riff_read(r, head, body_start, want, budget)
      if body.length() == want {
        match avi_current(layout) {
          Some(stream) => avi_parse_strn(stream, body)
          None => ()
        }
      }
    } else if id == "dmlh" && in_kind == "odml" {
      // 标准长 8、短 4 都认（只收前 4 字节总帧数）；声明不足 4 或父余量不足就不读
      if declared >= 4L && avail >= 4L {
        let want = probe_clamp(
          8,
          if declared < avail {
            declared
          } else {
            avail
          },
        )
        let body = riff_read(r, head, body_start, want, budget)
        if body.length() == want {
          avi_parse_dmlh(layout, body)
        }
      }
    } else if in_kind == "INFO" && id != "JUNK" {
      let want = probe_clamp(
        avi_tag_cap,
        if declared < avail {
          declared
        } else {
          avail
        },
      )
      let body = riff_read(r, head, body_start, want, budget)
      if body.length() == want {
        avi_push_tag(
          layout,
          key=id,
          value=wav_text(body, max=wav_tag_value_cap),
        )
      }
    }
    // 游标必须前进；不前进（防御）就停；下了 LIST 的从种类 4 字节之后开始走子块
    let step = if descended { body_start + 4L } else { next }
    if step <= pos {
      break
    }
    pos = step
  }
  // ODML 续段：首段 RIFF 结束处（首段声明为奇数时先补 1 字节偶数对齐）若跟着 RIFF AVIX（同一文件里可以有多段），
  // 每段只读 12 字节根头，不扫 movi / 索引；先核合法性再计数：不是 RIFF/RIFX、体类型不是 AVIX、长度 0..3 都是尾巴（伪造 / 垃圾），
  // 不算续段；续段长度按它自己的根种类读字节序（RIFX 大端），下一段按偶数对齐；声明超出文件只记截断。
  // 12 字节头实回短（文件里明明还够 12 字节）不是「证明无续段」而是证据不足：记 continuation_unproven，报告侧按缺证留空。
  // 段数 ≤ avi_max_segments。
  let mut at = limit + (limit & 1L)
  while layout.continuations < avi_max_segments && at + 12L <= size {
    let seg = riff_read(r, head, at, 12, budget)
    if seg.length() < 12 {
      layout.continuation_unproven = true
      layout.tail_bytes = size - at
      break
    }
    let kind = iso_fourcc(seg, 0)
    let form = iso_fourcc(seg, 8)
    let seg_be = kind == "RIFX"
    let declared = wav_u32(seg, at=4, be=seg_be)
    if (kind != "RIFF" && kind != "RIFX") || form != "AVIX" || declared < 4L {
      layout.tail_bytes = size - at
      break
    }
    let seg_end = at + 8L + declared
    if seg_end > size {
      // 有效声明（续段存在）但物理截断：记下，报告侧不按截断的文件大小算总码率
      layout.continuations = layout.continuations + 1
      layout.continuation_truncated = true
      break
    }
    layout.continuations = layout.continuations + 1
    // 续段头已读：记 (起点, 声明) 给每声道采样数算跨段保守上界（不扫体）
    layout.segments.push((at, declared))
    at = seg_end + (declared & 1L)
  }
  if at < size && layout.tail_bytes == 0L {
    layout.tail_bytes = size - at
  }
  // 段数到上限时：最后一段之后正好是文件尾（没有没读到的段）→ 续段上界仍可算；否则上界缺证
  if layout.continuations >= avi_max_segments && at >= size {
    layout.segments_at_end = true
  }
}

///|
/// CAF 遍历：8 字节文件头（caff、版本；版本 ≠ 1 不再走块；标志位任意都走），每块 12 字节块头（ID + 64 位有符号尺寸）。
/// 尺寸 −1 只对 data 块认（= 到文件尾，且是最后一块）；其它块 −1 或 < −1 停并标截断。块范围先按「剩余量」核：循环条件
/// size − pos ≥ 12（pos 贴近 Int64 最大时 pos + 12 会回绕）；csz > size − body_at 就是越出文件 → 截断标记、范围按文件截
///（body_at ≤ size，减法不回绕；csz 直接加不上去）。
/// desc 读 32 字节、pakt 请求 min(64, 块体长)（定长格式解析只用 24 字节头；Reader 实回短于请求 → 整个 pakt 不采信，
/// 区别于请求本身到了读量上限）、info 读有界的体、data 只读 4 字节编辑计数（声明不足 4 字节、或声明够但 Reader 短读没读够 4 字节
/// → 数据字节留空、记 data_short，不按声明长度算；有 pakt 时按时长 / 码率留空，区别于完全没 data 块）；重复 data → 矛盾标记；
/// 其余按尺寸跳过。载荷不读；预算共用；I/O 错误原样抛出。
async fn caf_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : CafLayout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let hdr = mp3_read(r, head, 0, 8, budget)
  if hdr.length() < 8 {
    return
  }
  let ver = caf_be16(hdr, at=4).to_int()
  if ver != 1 {
    return
  }
  // 1.3：头版本已核为 1，带到报告的 container_version
  layout.header_version = Some(ver.to_int64())
  let mut pos = 8L
  let mut n = 0
  // 先核剩余量再进循环：pos 贴近 Int64 最大时 pos + 12 会回绕成负数
  while size - pos >= 12L && n < caf_max_chunks {
    let ch = mp3_read(r, head, pos, 12, budget)
    if ch.length() < 12 {
      break
    }
    let csz = caf_be64(ch, at=4)
    let is_data = caf_is4(ch, at=0, s=b"data")
    // −1 只对 data 认；其它负尺寸停
    if csz < 0L && !(csz == -1L && is_data) {
      layout.truncated = true
      break
    }
    let body_at = pos + 12L
    let to_eof = csz == -1L
    let mut chunk_end = size
    if !to_eof {
      // 先核剩余量再相加：csz 接近 Int64 最大时 body_at + csz 会回绕
      if csz > size - body_at {
        layout.truncated = true
      } else {
        chunk_end = body_at + csz
      }
    }
    let body_len = chunk_end - body_at
    if body_len < 0L {
      break
    }
    if caf_is4(ch, at=0, s=b"desc") {
      let body = mp3_read(r, head, body_at, probe_clamp(32, body_len), budget)
      caf_parse_desc(body, layout)
    } else if caf_is4(ch, at=0, s=b"pakt") {
      // 请求 = min(读量上限, 块体长)：定长格式只需 24 字节头但这里仍按上限请求，解析只看 24；
      // Reader 实回短于请求（不是请求到了上限）由解析层判为不采信
      let want = probe_clamp(caf_pakt_cap, body_len)
      let body = mp3_read(r, head, body_at, want, budget)
      caf_parse_pakt(body, layout, body_len~, requested=want)
    } else if caf_is4(ch, at=0, s=b"info") {
      let body = mp3_read(
        r,
        head,
        body_at,
        probe_clamp(caf_text_cap, body_len),
        budget,
      )
      caf_parse_info(body, layout)
    } else if is_data {
      let body = mp3_read(r, head, body_at, probe_clamp(4, body_len), budget)
      if layout.data_count > 0 {
        layout.data_conflict = true
      }
      layout.data_count = layout.data_count + 1
      // 编辑计数 4 字节要真读到：声明 ≥ 4 但 Reader 短读（只回 2 / 0 字节）就不按声明长度算数据字节；
      // 声明不足 4 或短读都记 data_short（区别于完全没 data 块），有 pakt 时按时长 / 码率留空处理
      layout.data_bytes = if body.length() >= 4 {
        Some(body_len - 4L)
      } else {
        layout.data_short = true
        None
      }
    }
    pos = chunk_end
    n = n + 1
    if to_eof {
      break
    }
  }
}

///|
/// MPEG 音频遍历：先过 ID3v2（标签 + 音频起点），读 ID3v1 尾标（独立事实），算出去掉已证标签后的音频区间；
/// 在音频起点读 4 字节帧头核验；读首帧索引窗口（不越过首帧、不越过文件尾）找 Xing / Info / VBRI，
/// 索引按音频区间核可信度；核第二帧头（起点 = 音频起点 + 帧长）版本 / 层 / 采样率一致（码率索引可不同 = VBR）。
/// 音频载荷不扫。预算共用；reader 的 I/O 错误原样抛出。
async fn mp3_walk(
  r : &Reader,
  size : Int64,
  head : Bytes,
  layout : Mp3Layout,
  budget : ProbeBudget,
) -> Unit raise ReaderError {
  let id3 = id3_layout_default()
  id3_walk(r, size, head, id3, budget)
  layout.tags = id3.tags
  // ID3v1 尾标是独立事实：音频帧头无效也要读；有尾标就不算进音频区间
  let mut has_v1 = false
  if size >= 128L {
    let v1 = mp3_read(r, head, size - 128L, 128, budget)
    has_v1 = id3_parse_v1(v1, layout.tags)
  }
  let audio = id3.audio_start
  if audio < 0L || audio + 4L > size {
    return
  }
  let audio_span = size - audio - (if has_v1 { 128L } else { 0L })
  let hdr = mp3_read(r, head, audio, 4, budget)
  // ID3v2 之后接的是 ADTS（AAC，层位 00）：交有界帧链，容器按 ADTS 报
  if adts_is_shape(hdr) {
    layout.adts_shape = true
    let (first, chain) = adts_chain(r, head, audio, audio_span, budget)
    layout.adts = first
    layout.adts_chain = chain
    return
  }
  guard mp3_parse_header(hdr) is Some(f) else { return }
  // 首帧必须整个落在有效音频区间里（去掉 ID3v2 / ID3v1 之后）：没装下就不拿它的帧头和索引作证
  if f.frame_len > audio_span {
    return
  }
  layout.frame = Some(f)
  // 首帧索引窗口（含帧头、边信息、Xing / VBRI）：不越过首帧长度，也不越过有效音频区间
  let win_len = probe_clamp(mp3_index_window, f.frame_len)
  let win = mp3_read(r, head, audio, probe_clamp(win_len, audio_span), budget)
  mp3_feed_index(layout, win, audio_span~)
  // 第二帧头：起点 = 音频起点 + 帧长，必须仍在有效音频区间里（尾标里伪造的帧头不算）；
  // 版本 / 层 / 采样率一致才算有第二帧
  let next = audio + f.frame_len
  if next + 4L <= audio + audio_span {
    let h2 = mp3_read(r, head, next, 4, budget)
    match mp3_parse_header(h2) {
      Some(g) =>
        layout.consistent = g.version == f.version &&
          g.layer == f.layer &&
          g.sample_rate == f.sample_rate
      None => ()
    }
  }
  // 没有可信索引：走有界帧链（每帧只读 4 字节帧头、按帧长跳，不解码、不读帧体）
  if !layout.indexed {
    layout.chain = mp3_frame_chain(r, head, audio, audio_span, budget)
  }
}

///|
/// MPEG 音频有界帧链：从 `audio` 起每帧只读 4 字节帧头、按帧长跳，最多 mp3_chain_max_frames 帧、帧头读量最多
/// mp3_chain_max_bytes 字节（`meter`）。每一帧头都要有效，且版本 / 层 / 采样率 / 声道与首帧一致（码率索引可逐帧不同）。
/// 链只在「走到音频区间末尾正好用尽 `span`、帧数 ≥ 2、没碰上限」时给：帧数、帧字节和、是否全部帧同一码率（严格 CBR）
/// 及其声明码率；中途坏头、参数变化、区间不够、读量用尽、帧数到顶都不给。帧体不读；reader 的 I/O 错误原样抛出。
async fn mp3_frame_chain(
  r : &Reader,
  head : Bytes,
  audio : Int64,
  span : Int64,
  budget : ProbeBudget,
) -> Mp3Chain? raise ReaderError {
  mp3_frame_chain_capped(
    r,
    head,
    audio,
    span,
    budget,
    max_frames=mp3_chain_max_frames,
    max_bytes=mp3_chain_max_bytes,
  )
}

///|
/// 同上，上限由调用方给（生产路径 mp3_frame_chain 传 mp3_chain_max_frames / mp3_chain_max_bytes；白盒测试用小上限核
/// 「到顶诚实停止」：帧数到顶或帧头读量用尽 → 链不给，不按已数到的帧数冒充时长 / 采样数）
async fn mp3_frame_chain_capped(
  r : &Reader,
  head : Bytes,
  audio : Int64,
  span : Int64,
  budget : ProbeBudget,
  max_frames~ : Int64,
  max_bytes~ : Int64,
) -> Mp3Chain? raise ReaderError {
  let meter : ProbeBudget = { left: max_bytes, }
  let mut pos = 0L
  let mut frames = 0L
  let mut bytes = 0L
  let mut first : Mp3Frame? = None
  let mut cbr = true
  let mut bitrate = 0L
  let mut broken = false
  while frames < max_frames && pos + 4L <= span && meter.left >= 4L && !broken {
    let h = mp3_read(r, head, audio + pos, 4, budget)
    meter.left = meter.left - h.length().to_int64()
    match mp3_parse_header(h) {
      None => broken = true
      Some(f) => {
        match first {
          None => {
            first = Some(f)
            bitrate = f.bitrate
          }
          Some(g) =>
            if f.version != g.version ||
              f.layer != g.layer ||
              f.sample_rate != g.sample_rate ||
              f.channels != g.channels {
              broken = true
            }
        }
        if !broken {
          if f.bitrate != bitrate {
            cbr = false
          }
          if f.frame_len <= 0L || pos + f.frame_len > span {
            broken = true
          } else {
            pos = pos + f.frame_len
            bytes = bytes + f.frame_len
            frames = frames + 1L
          }
        }
      }
    }
  }
  if broken || frames < 2L || frames >= max_frames || pos != span {
    None
  } else {
    Some({ frames, bytes, cbr, bitrate, })
  }
}

///|
/// 探测 `r`：按需读文件头识别容器，ISO 系（MP4/MOV/M4V 等）再按需读 moov/moof
/// 窗口解析元数据；RIFF WAVE（WAV / BWF）按需读各 chunk 头和有界的 chunk 体；
/// 原生 FLAC 按需读各元数据块头、STREAMINFO 和有界的 VORBIS_COMMENT；Matroska / WebM 由 mkv.mbt 的
/// 包内入口按遍历计划读元素头和有界的 SeekHead / Info / Tracks 窗口；MPEG 音频（MP3 / MP2 / MP1）按需读
/// ID3v2 文本帧、音频起点帧头、首帧索引窗口（含 LAME 扩展）、第二帧头和 ID3v1 尾标；AAC ADTS 按有界帧链读帧头和
/// ID3v1 尾标（ID3v2 前缀后接 ADTS 的也按 ADTS 报）；AIFF / AIFC 按 FORM 范围逐块读 COMM / 文本块的有界体和 SSND 头；
/// CAF 按 64 位块长逐块读 desc / pakt / info 的有界体和 data 的编辑计数；其余容器返回只有容器信息的 Report。
/// 读取范围：文件头（ftyp 盒，或 512 字节探测窗口）、每个顶层盒的 16 字节盒头、
/// moov/moof 有界窗口、时间码首样本 4 字节；RIFF 每个 chunk 的 8 字节头、小块的有界体；
/// FLAC 每个元数据块的 4 字节头、STREAMINFO 34 字节、注释块的有界体；MKV 元素头按 ID / 尺寸分段读
/// （合计 ≤ 16 字节）、SeekHead / Info / Tracks / Tags / Chapters 有界窗口；MP3 的 ID3v2 标签头 / 文本帧头与有界体、音频起点帧头 4 字节、
/// 首帧索引窗口（≤320 字节，含 LAME 扩展）、第二帧头 4 字节、ID3v1 尾标 128 字节；AAC ADTS 的帧头（7 字节，
/// 有保护且多块再位置表 ≤ 6、有保护再头部 CRC 2）按帧链跳读（≤ 64 帧、≤ 960 字节）、ID3v1 尾标 128 字节；
/// AIFF / AIFC 的 FORM 头 12 字节、每块 8 字节块头、COMM ≤ 64、文本块 ≤ 4096、SSND 只读 8 字节；
/// CAF 的文件头 8 字节、每块 12 字节块头、desc 32 字节、pakt ≤ 64、info ≤ 4096、data 只读 4 字节；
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
///
/// ```mbt check
/// async test {
///   // 自造最小 MP3：ID3v2.3（一个 TIT2 文本帧）+ 两个 MPEG1 Layer III 128 kbps / 44.1 kHz 帧，
///   // 首帧里带 Info 索引（帧数 2、字节 834，与两帧音频区间自洽）。时长 = 2 × 1152 ÷ 44100 秒；音频载荷不读。
///   let tit2 = b"TIT2" + b"\x00\x00\x00\x02" + b"\x00\x00" + b"\x00x"
///   let id3 = b"ID3\x03\x00\x00" + b"\x00\x00\x00\x0c" + tit2
///   let info = b"Info" +
///     b"\x00\x00\x00\x03" +
///     b"\x00\x00\x00\x02" +
///     b"\x00\x00\x03\x42"
///   let frame = b"\xFF\xFB\x90\x40" +
///     Bytes::make(32, b'\x00') +
///     info +
///     Bytes::make(365, b'\x00')
///   let data = id3 + frame + b"\xFF\xFB\x90\x40" + Bytes::make(413, b'\x00')
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "MP3")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 2304, timescale: 44100, }))
///   assert_eq(report.tags.length(), 1)
///   assert_eq(report.tags[0].key, "TIT2")
/// }
/// ```
///
/// ```mbt check
/// async test {
///   // 自造最小 AAC ADTS：两个 200 字节的 AAC LC 44.1 kHz 立体声帧（7 字节头 + 193 字节零），正好铺满文件。
///   // 帧链完整 → 源时长 = 2 × 1024 采样 ÷ 44100；播放时长（priming 无信令）留空；载荷不读。
///   let frame = b"\xFF\xF1\x50\x80\x19\x1F\xFC" + Bytes::make(193, b'\x00')
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(frame + frame))
///   assert_eq(report.container.label(), "ADTS")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 2048, timescale: 44100, }))
/// }
/// ```
///
/// ```mbt check
/// async test {
///   // 自造最小 AIFF：FORM AIFF + COMM（2 声道、44100 帧、16 位、44100 Hz 的 80 位扩展）+ SSND（8 字节头 + 176400 字节）。
///   // FORM 尺寸 = 类型 4 + 各块 = 176446 = 0x02B1FE；时长 = 帧数 ÷ 采样率；PCM 码率 = 声道 × 位深 × 采样率
///   //（SSND 装得下才认）；声音数据不读。
///   let comm = b"COMM" +
///     b"\x00\x00\x00\x12" +
///     b"\x00\x02" +
///     b"\x00\x00\xAC\x44" +
///     b"\x00\x10" +
///     b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x00"
///   let ssnd = b"SSND" +
///     b"\x00\x02\xB1\x10" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     Bytes::make(176400, b'\x00')
///   let body = b"AIFF" + comm + ssnd
///   let data = b"FORM" + b"\x00\x02\xB1\xFE" + body
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "AIFF")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 44100, timescale: 44100, }))
/// }
/// ```
///
/// ```mbt check
/// async test {
///   // 自造最小 CAF：caff v1 + desc（lpcm 16 位小端、44100 Hz、每包 4 字节 1 帧、2 声道）+ data（4 字节编辑计数 + 400 字节）。
///   // PCM 帧数 = 数据字节 ÷ 每包字节数 = 100；声音数据不读。
///   let desc = b"desc" +
///     b"\x00\x00\x00\x00\x00\x00\x00\x20" +
///     b"\x40\xE5\x88\x80\x00\x00\x00\x00" +
///     b"lpcm" +
///     b"\x00\x00\x00\x04" +
///     b"\x00\x00\x00\x04" +
///     b"\x00\x00\x00\x01" +
///     b"\x00\x00\x00\x02" +
///     b"\x00\x00\x00\x10"
///   let data = b"caff" +
///     b"\x00\x01" +
///     b"\x00\x00" +
///     desc +
///     b"data" +
///     b"\x00\x00\x00\x00\x00\x00\x01\x94" +
///     b"\x00\x00\x00\x00" +
///     Bytes::make(400, b'\x00')
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "CAF")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 100, timescale: 44100, }))
/// }
/// ```
///
/// ```mbt check
/// async test {
///   // 自造最小 AVI：RIFF "AVI " + LIST hdrl（avih：每帧 40000 μs、总 50 帧、1 条流；LIST strl：strh vids H264 25 fps × 50 帧、
///   // strf BITMAPINFOHEADER 320 × 240）+ LIST movi（空）。帧率 = dwRate ÷ dwScale = 25/1；源时长 = 50 × 1 ÷ 25；
///   // 容器时长 = 50 × 40000 μs；movi 载荷不读。
///   let avih = b"\x40\x9C\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x32\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x01\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x40\x01\x00\x00" +
///     b"\xF0\x00\x00\x00" +
///     Bytes::make(16, b'\x00')
///   let strh = b"vids" +
///     b"H264" +
///     b"\x00\x00\x00\x00" +
///     b"\x00\x00" +
///     b"\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x01\x00\x00\x00" +
///     b"\x19\x00\x00\x00" +
///     b"\x00\x00\x00\x00" +
///     b"\x32\x00\x00\x00" +
///     Bytes::make(16, b'\x00')
///   let strf = b"\x28\x00\x00\x00" +
///     b"\x40\x01\x00\x00" +
///     b"\xF0\x00\x00\x00" +
///     b"\x01\x00" +
///     b"\x18\x00" +
///     b"H264" +
///     Bytes::make(20, b'\x00')
///   let strl = b"LIST" +
///     b"\x88\x00\x00\x00" +
///     b"strl" +
///     b"strh" +
///     b"\x38\x00\x00\x00" +
///     strh +
///     b"strf" +
///     b"\x28\x00\x00\x00" +
///     strf
///   let hdrl = b"LIST" +
///     b"\xCC\x00\x00\x00" +
///     b"hdrl" +
///     b"avih" +
///     b"\x38\x00\x00\x00" +
///     avih +
///     strl
///   let body = hdrl + b"LIST" + b"\x04\x00\x00\x00" + b"movi"
///   let data = b"RIFF" + b"\xD4\x00\x00\x00" + b"AVI " + body
///   let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
///   assert_eq(report.container.label(), "AVI")
///   assert_eq(report.tracks.length(), 1)
///   assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
/// }
/// ```
pub async fn probe(r : &Reader) -> Report {
  let rep = probe_report(r)
  // 1.3：容器级码率模式由各轨合成（任一 vbr → vbr；全 cbr → cbr；有轨无判 → None）；各容器的报告不单独填
  let mode = report_bitrate_mode(rep.tracks)
  if mode is None {
    rep
  } else {
    { ..rep, bitrate_mode: mode, }
  }
}

///|
/// 1.3：各轨 bitrate_mode 合成容器级：没有任何轨给了判定 → None；任一 "vbr" → "vbr"；全部 "cbr" → "cbr"；
/// 有轨给了判定、另有音视频轨没判（None）→ 不判（不猜）；非音视频轨不参与
fn report_bitrate_mode(tracks : Array[Track]) -> String? {
  let mut any = false
  let mut undecided = false
  let mut vbr = false
  for t in tracks {
    let m = match t {
      Video(v) => v.bitrate_mode
      Audio(a) => a.bitrate_mode
      _ => None
    }
    match m {
      Some("vbr") => {
        any = true
        vbr = true
      }
      Some("cbr") => any = true
      _ =>
        match t {
          Video(_) | Audio(_) => undecided = true
          _ => ()
        }
    }
  }
  if !any {
    None
  } else if vbr {
    Some("vbr")
  } else if undecided {
    None
  } else {
    Some("cbr")
  }
}

///|
async fn probe_report(r : &Reader) -> Report {
  let size = r.length()
  let budget = { left: probe_total_cap, }
  let head = probe_read_head(r, size, budget)
  // sniff 看不出（Unknown）时，只有 AC-3 / E-AC-3 的 128 字节 ID3v1 尾标跨出头窗这一种情形允许补一次有界确认；
  // 已识别为其他格式的不走这里（已识别不得误接）
  let (container, tail) = match sniff(head) {
    Container::Unknown => ac3_confirm_tail(r, head, size, budget)
    other => (other, None)
  }
  // disc_recognition1：DVD-Video IFO 的首扇区门槛（≥ 2048）只有 probe 知道真实长度——sniff 看不出且头是 `DVDVIDEO-` 时，
  // 用 Reader 真实长度补判（不再读：头已在 head 里，只差 size 门槛）。BDMV 入口头不依赖长度，sniff 已接。
  let container = match container {
    Container::Unknown =>
      if dvd_ifo_ok_sized(head, size~) {
        Container::DvdVideo
      } else if bdmv_entry_ok_sized(head, size~) {
        Container::Bdmv
      } else {
        Container::Unknown
      }
    other => other
  }
  match container {
    Container::Isobmff(_) => {
      let layout = iso_layout_default()
      probe_walk(r, size, layout, budget)
      // 结构坏的 moof 里缺席的轨：全部分片记不齐（半截分片和不冒充整轨；遍历完所有分片到齐后再判）
      iso_mark_lost_frags(layout)
      // 时间码首样本：mdat 区间收齐后按门控读 4 字节；文件在此截断就留空
      for t in layout.traks {
        if iso_tmcd_readable(t, layout.mdats) {
          let sample = probe_read_window(r, t.info.chunk0, 4, budget)
          if sample.length() == 4 {
            t.info.tmcd_start = iso_uint(sample, 0, 4)
          }
        }
      }
      // DNxHD 首样本：mdat 区间收齐后按门控读 VC-3 图像头 64 字节（压缩 ID / 位深指示 / 隔行 / 444 标志）；截断就留空
      for t in layout.traks {
        if iso_dnxhd_readable(t, layout.mdats) {
          let sample = probe_read_window(
            r,
            t.info.chunk0,
            iso_dnxhd_header_len,
            budget,
          )
          iso_dnxhd_read_header(t.info, sample)
        }
      }
      // 章节：QuickTime tref/chap 认定的文本章节轨（mp4_chap.mbt）；先认定（文本轨随之组装成 ChapterTrack 而不是 Subtitle），
      // 每章只读自己的样本（有界、只在 mdat 载荷内、走预算）
      let chapters = iso_read_chapters(r, layout, budget)
      let tracks = iso_make_tracks(
        layout.traks,
        layout.frags,
        layout.trex,
        layout.mdats,
        scan_complete=layout.top_scan_complete,
      )
      // 1.2：四个尺寸一次解构
      let sizes = iso_file_sizes(layout, size)
      Report::{
        container,
        file_size: size,
        // 容器时长：mvhd 有效（> 0）优先照旧；mvhd 为 0 / 没声明时才试分片呈现跨度（mp4_frag_span：只在完整无歧义时给精确有理数，
        // 保留胜出轨时间基、不向影片刻度取整；任一证据缺就仍留空）。码率仍只用 mvhd 的 layout.duration，行为不变
        duration: match layout.duration {
          Some(d) => Some(d)
          None => iso_frag_presentation_span(layout)
        },
        // 总平均码率：文件实际字节 × 8 ÷ 有效总秒数（容器时长，分片文件取最长轨）
        bitrate: iso_total_bitrate(size, layout.duration, tracks),
        // 容器 profile：ftyp 主品牌的规范名（isom 系列 → Base Media、M4A 等）；没有品牌 / 认不出 → None
        profile: match container {
          Isobmff(brands) => iso_brand_profile(brands)
          _ => None
        },
        // 流式布局：moov 在首个 mdat 之前 → true（分片文件的 moov 在前同样算），之后 → false；两者任一没见到 → None
        is_streamable: iso_streamable(layout.moov_start, layout.mdat_start),
        // mvhd 的创建 / 修改时间：1904 纪元原值换 Unix 秒，原值 0 视为未写 → None
        created: iso_1904_to_unix(layout.mvhd_created),
        modified: iso_1904_to_unix(layout.mvhd_modified),
        // 影片级文本标签：moov 顶层 udta / meta 里解出来的（mp4_tags.mbt）
        tags: layout.tags,
        tracks,
        chapters,
        // 1.2：ISO BMFF 容器级四个尺寸（首个 mdat 前 / 唯一 mdat 整盒 / 末 mdat 后 / 文件减载荷），走查不恰好到尾时全空
        header_size: sizes.0,
        data_size: sizes.1,
        footer_size: sizes.2,
        stream_size: sizes.3,
        container_version: None,
        bitrate_mode: None,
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
    Riff("AVI ") => {
      let layout = avi_layout_default()
      let (be, _, _) = riff_root(head)
      layout.big_endian = be
      avi_walk(r, size, head, layout, budget)
      avi_report(container~, file_size=size, layout)
    }
    Flac => {
      let layout = flac_layout_default()
      flac_walk(r, size, head, layout, budget)
      flac_report(container~, file_size=size, layout)
    }
    // Matroska / WebM 交给 mkv.mbt 的包内入口，复用同一份预算（按接线补丁加这一臂）
    Matroska(_) => probe_mkv(r, size, container, budget)
    MpegAudio => {
      let layout = mp3_layout_default()
      mp3_walk(r, size, head, layout, budget)
      // ID3v2 之后接的是 ADTS（AAC）：嗅探只看到 ID3，容器按实际音频改报 ADTS（帧头没过校验就只有容器 + 标签）
      if layout.adts_shape {
        match layout.adts {
          Some(info) =>
            adts_report(
              container=Container::Adts,
              file_size=size,
              info,
              chain=layout.adts_chain,
              tags=layout.tags,
            )
          None =>
            Report::{
              container: Container::Adts,
              file_size: size,
              duration: None,
              bitrate: None,
              tags: layout.tags,
              tracks: [],
              chapters: [],
              profile: None,
              is_streamable: None,
              created: None,
              modified: None,
              header_size: None,
              data_size: None,
              footer_size: None,
              stream_size: None,
              container_version: None,
              bitrate_mode: None,
            }
        }
      } else {
        mp3_report(container~, file_size=size, layout)
      }
    }
    Adts => {
      let layout = adts_layout_default()
      adts_walk(r, size, head, layout, budget)
      match layout.first {
        Some(info) =>
          adts_report(
            container~,
            file_size=size,
            info,
            chain=layout.chain,
            tags=layout.tags,
          )
        None =>
          Report::{
            container,
            file_size: size,
            duration: None,
            bitrate: None,
            tags: layout.tags,
            tracks: [],
            chapters: [],
            profile: None,
            is_streamable: None,
            created: None,
            modified: None,
            header_size: None,
            data_size: None,
            footer_size: None,
            stream_size: None,
            container_version: None,
            bitrate_mode: None,
          }
      }
    }
    Aiff => {
      let layout = aiff_layout_default()
      aiff_walk(r, size, head, layout, budget)
      aiff_report(container~, file_size=size, layout)
    }
    Caff => {
      let layout = caf_layout_default()
      caf_walk(r, size, head, layout, budget)
      caf_report(container~, file_size=size, layout)
    }
    // MXF 交给 mxf.mbt：只读 Header Partition 的 Partition Pack / Primer / Header Metadata，本质数据不扫；
    // 沿用现有 head 与剩余预算，I/O 错误原样透传（MXF 接线）
    Mxf => {
      let layout = mxf_layout_default()
      mxf_walk(r, size, head, layout, budget)
      mxf_report(container~, file_size=size, layout~)
    }
    // MPEG-TS / M2TS 交给 ts.mbt：PSI（PAT → PMT）按包边界走、本质不解码；ts_timing_joint1/2 起同一遍再算按包统计与
    // PES / PCR 时间戳（复用已读整包，不二扫、不加读；标签 ts_packet_stats / pes <pid> / pcr <pid>）；沿用 head 与剩余预算，I/O 错误原样透传（ts1；broadcast_joint3 接入计时）
    MpegTs(m2ts) => {
      let layout = ts_layout_default(m2ts~)
      ts_walk(r, size, head, layout, budget)
      ts_report(container~, file_size=size, layout)
    }
    // MPEG-2 PS 交给 ps.mbt：pack 头、可选系统头、PSM（0xBC）、PES 头按声明长度单遍有界走，载荷不读；
    // 轨从生效 PSM 映射 + 真实 PES 出；无 PSM 的 0xBD 子流走包时只记位置、走包后按记录只读前缀与帧头验证 AC-3 帧链，
    // 链闭合才出一条音轨（ps_audio.mbt，broadcast_joint2 接入）；沿用 head 与剩余预算，I/O 错误原样透传（ps1；broadcast_joint1 接线）
    MpegPs => {
      let layout = ps_layout_default()
      ps_walk(r, size, head, layout, budget)
      ps_report(container~, file_size=size, layout)
    }
    // AC-3 / E-AC-3 裸流交给 ac3.mbt：逐帧走链，没走完整且末尾像 ID3v1 时按 [0, size−128) 再走一遍；
    // 沿用现有 head 与剩余预算，I/O 错误原样透传（AC-3 接线）
    Ac3 | Eac3 => {
      // 补确认已读回完整尾标 → 头窗里帧末之前的字节接上整标，作仅供这次遍历的完整小窗（≤ 639 字节）：
      // 遍历不再读同一尾标、也不再扣预算。只在本帧恰一头一尾（0 < 帧末 < 头窗、帧末 + 128 = 文件长）时成立；
      // 短读（尾标不满 128）和窗外的间隙都不拼，仍走原 head
      let layout = match tail {
        Some(t) =>
          ac3_walk(
            r,
            size,
            head[0:(size - 128L).to_int()].to_owned() + t,
            budget,
          )
        None => ac3_walk(r, size, head, budget)
      }
      ac3_report(container~, file_size=size, layout~)
    }
    // GXF 交给 gxf.mbt：按包头声明长度逐包走，只读包头 + map / UMF 整包 + 媒体包 16 字节 preamble，载荷不读；
    // 轨只从 map 的轨描述段出（ST 360 §7.1.3）；沿用 head 与剩余预算，I/O 错误原样透传（gxf_tracks1 接线）
    Gxf => {
      let layout = gxf_layout_default()
      gxf_walk(r, size, head, layout, budget)
      gxf_report(container~, file_size=size, layout)
    }
    // Y4M：流头事实表来自 sniff.mbt 的私有解析（与识别同一次扫描，不新读）；只有可信尺寸 + 可见的完整
    // 固定首帧行才出一条视频轨，帧数据不碰（Y4M 接线）
    Y4m => {
      let tracks = y4m_make_tracks(head)
      // 帧数：按帧字节数跳跃，每帧只读 ≤ 80 字节的帧头行核实 FRAME 标记；恰好走到文件尾才算完整
      let frames = match y4m_frame_bytes(head) {
        Some(fb) => y4m_count_frames(r, head, size, fb, budget)
        None => None
      }
      let fps = y4m_frame_rate_of(head)
      // 时长 = 帧数 ÷ 帧率 = n × den ÷ num（精确有理数；先比后乘，放不下 → None）
      let duration = match (frames, fps) {
        (Some(n), Some(f)) => y4m_duration_of(n, f)
        _ => None
      }
      Report::{
        container,
        file_size: size,
        duration,
        bitrate: iso_bitrate_of(size, duration),
        tags: [],
        tracks: y4m_fill_tracks(
          tracks,
          frames,
          duration,
          fps,
          y4m_frame_bytes(head),
        ),
        chapters: [],
        profile: None,
        is_streamable: None,
        created: None,
        modified: None,
        header_size: None,
        data_size: None,
        footer_size: None,
        stream_size: None,
        container_version: None,
        bitrate_mode: None,
      }
    }
    Riff("WEBP") => webp_make_report(r, head, size, budget)
    // 定长头三族：只从 512 字节头窗取字节（DPX 另读 ≤ 2048 的头窗），载荷不碰
    Au => au_make_report(head, size)
    Ivf => ivf_make_report(head, size)
    Dpx => dpx_make_report(r, head, size, budget)
    // 只识别、不出轨：JPEG 2000 图像与独立字幕文件（内容经 captions 子包解析，不进 Report）
    Jpeg2000 | Subrip | Ass | WebVtt as c =>
      cf_empty_report(container=c, file_size=size)
    // 裸视频基本流：序列头 / VOL 都在头窗内；帧率与码率只给精确值
    Mpeg12Video => m12_make_report(head, size)
    Mpeg4Visual => m4_make_report(head, size)
    // 裸音频：DTS 有界跳读帧链（每帧 15 字节头），闭合才给时长；TrueHD 只从 major sync 取采样率 / 声道
    Dts => dts_make_report(r, head, size, budget)
    Truehd => truehd_make_report(head, size)
    // 页 / 标签封装：Ogg 按页头 + 段表有界走（CRC 核页），FLV 按 Tag 头跳读（只取首个序列头与 onMetaData）；载荷不扫
    Ogg => ogg_make_report(r, head, size, budget)
    Flv => flv_make_report(r, head, size, budget)
    // 对象封装：ASF 头对象 ≤ 1 MiB 有界读（GUID 全小端）；RealMedia 按 chunk 长度有界走到 DATA 止
    Asf => asf_make_report(r, head, size, budget)
    RealMedia => rm_make_report(r, head, size, budget)
    // 光盘单文件：DVD-Video VTS IFO 的定长属性表（@0x200 起另读 ≤ 1024）；BDMV CLPI / MPLS 按头部地址读流表 / PlayItem / 标记；VMG / INDX / MOBJ 不伪造轨
    DvdVideo => dvd_vts_report(r, head, size, budget)
    Bdmv => bdmv_report(r, head, size, budget)
    // 广播录像交换格式：首包头 + 120 字节头数据取帧数 / 码率 / 格式 / 日期，有界走包到首个音频包定帧率与 PCM 位深；头里没有的（宽高）不写
    Lxf => lxf_make_report(r, head, size, budget)
    // Windows 录制电视：根目录 + 三层有界 FAT 读内嵌「timeline」流描述、「legacy_attrib」属性、「time」索引；嵌套流不解码
    Wtv => wtv_make_report(r, head, size, budget)
    _ =>
      Report::{
        container,
        file_size: size,
        duration: None,
        bitrate: None,
        tags: [],
        tracks: [],
        chapters: [],
        profile: None,
        is_streamable: None,
        created: None,
        modified: None,
        header_size: None,
        data_size: None,
        footer_size: None,
        stream_size: None,
        container_version: None,
        bitrate_mode: None,
      }
  }
}

///|
/// Y4M 流头事实 → 0 或 1 条视频轨（y4mwire1）。事实表由 sniff.mbt 的 `y4m_header_parse` 给出（与识别同一次
/// 扫描；None 不可能——容器已认 Y4M——防御性返回空）。
/// 出轨条件：W / H 各只有一种取值、在 1..=2147483647（可无损转 Int32）且原字段的数字串不超过 10 位——解析器对
/// 11 位以上的数字在 10^9 封顶（值停在 [10^9, 10^10)），封顶值可能落回 Int32 区间，所以不能只看值，位数用
/// `y4m_max_digit_run` 在已读的流头行上数（最小精确校核：只数位、不解析、不读新字节、不看全头共用的溢出位——
/// 别的字段（如 A）溢出不会抹掉本字段）；头行之后可见完整首帧行（`y4m_frame_line_complete`）：`FRAME\n` 或
/// `FRAME ` + 合法变长标签 + `\n`——仅流头 / 无换行截断 / 空标签 / 控制符 / 只看到 FRAME 前缀都不出。
/// 可选字段按「第一次出现的值为准（含 -1 = 非法）、同值重复不算冲突、异值冲突留空——与出现顺序无关」：
/// F 要分子分母都 > 0 且各自数字串 ≤ 10 位（0:0 / 0:1 / 分母 0 / 非法 / 截短都不出）；Ip → 逐行、It / Ib → 隔行、
/// Im / 未知 / 冲突 → 空；C 420jpeg / 420mpeg2 / 420paldv → 4:2:0、422 → 4:2:2、444 → 4:4:4、mono → 4:0:0
/// （现有 ChromaFormat 已有 Monochrome），411 / 未知 / 冲突 → 空。冲突只影响本字段。
/// 位深 / 帧数 / 时长 / 码率 / 编码流头不声明，一律不猜（不从 X 推断）；轨号沿单流约定 1。
fn y4m_make_tracks(head : Bytes) -> Array[Track] {
  let facts = match y4m_header_parse(head) {
    Some(f) => f
    None => return []
  }
  let mut w = 0L
  let mut w_seen = false
  let mut w_conflict = false
  let mut h = 0L
  let mut h_seen = false
  let mut h_conflict = false
  let mut fn_ = 0L
  let mut fn_seen = false
  let mut fd = 0L
  let mut fd_seen = false
  let mut f_conflict = false
  let mut ic = 0L
  let mut i_seen = false
  let mut i_conflict = false
  let mut cc = 0L
  let mut c_seen = false
  let mut c_conflict = false
  let mut head_len = -1L
  for (tag, value) in facts {
    if tag == y4m_f_w {
      if w_seen {
        if w != value {
          w_conflict = true
        }
      } else {
        w_seen = true
        w = value
      }
    } else if tag == y4m_f_h {
      if h_seen {
        if h != value {
          h_conflict = true
        }
      } else {
        h_seen = true
        h = value
      }
    } else if tag == y4m_f_fn {
      if fn_seen {
        if fn_ != value {
          f_conflict = true
        }
      } else {
        fn_seen = true
        fn_ = value
      }
    } else if tag == y4m_f_fd {
      if fd_seen {
        if fd != value {
          f_conflict = true
        }
      } else {
        fd_seen = true
        fd = value
      }
    } else if tag == y4m_f_i {
      if i_seen {
        if ic != value {
          i_conflict = true
        }
      } else {
        i_seen = true
        ic = value
      }
    } else if tag == y4m_f_c {
      if c_seen {
        if cc != value {
          c_conflict = true
        }
      } else {
        c_seen = true
        cc = value
      }
    } else if tag == y4m_f_len {
      head_len = value
    }
  }
  if head_len < 1L || head_len > 2147483647L {
    return []
  }
  let line_len = head_len.to_int()
  if line_len > head.length() {
    return []
  }
  // 尺寸：每种只允许一个取值；值能无损转 Int32；原字段数字串 ≤ 10 位（≥ 11 位是解析器封顶值，不可信）
  if !w_seen || !h_seen || w_conflict || h_conflict {
    return []
  }
  if w < 1L || w > 2147483647L || h < 1L || h > 2147483647L {
    return []
  }
  if y4m_max_digit_run(head, line_len, b'W'.to_int()) >= 11 ||
    y4m_max_digit_run(head, line_len, b'H'.to_int()) >= 11 {
    return []
  }
  // 头行之后：只用已读 head 核完整首帧行（固定行或带合法变长标签、换行在头窗内）
  if !y4m_frame_line_complete(head, line_len) {
    return []
  }
  let frame_rate = if !fn_seen ||
    !fd_seen ||
    f_conflict ||
    fn_ < 1L ||
    fd < 1L ||
    y4m_max_digit_run(head, line_len, b'F'.to_int()) >= 11 {
    None
  } else {
    Rational::make(num=fn_, den=fd)
  }
  let interlaced = if !i_seen || i_conflict || ic < 0L || ic == 3L {
    None
  } else if ic == 0L {
    Some(false)
  } else {
    Some(true)
  }
  let chroma = if !c_seen || c_conflict || cc < 0L {
    None
  } else if cc <= 2L {
    Some(ChromaFormat::Yuv420)
  } else if cc == 4L {
    Some(ChromaFormat::Yuv422)
  } else if cc == 5L {
    Some(ChromaFormat::Yuv444)
  } else if cc == 6L {
    Some(ChromaFormat::Monochrome)
  } else {
    None
  }
  [
    Track::Video({
      id: 1,
      // YUV4MPEG2 是未压缩的原始 YUV 帧（ffmpeg 的 y4m 分离器也用 rawvideo），没有容器级编码标识
      codec: Some("rawvideo"),
      codec_id: None,
      title: None,
      language: None,
      duration: None,
      playback_duration: None,
      bitrate: None,
      width: w.to_int(),
      height: h.to_int(),
      frame_rate,
      bit_depth: None,
      chroma_subsampling: chroma,
      color: None,
      static_hdr: None,
      rotation: None,
      interlaced,
      // mp4_timing1：0.5 起视频轨多一个可选键；本构造点没有采样表事实 → None
      sampling: None,
      profile: None,
      level: None,
      tier: None,
      created: None,
      modified: None,
      ref_frames: None,
      matrix_default: None,
      alternate_group: None,
      stream_size: None,
      default: None,
      cabac: None,
      forced: None,
      bitrate_mode: None,
      mpeg2_gop_timecode: None,
      mpeg2_first_gop_closed: None,
      vbv_buffer_size: None,
      mpeg2_gop_length: None,
      mpeg2_b_frames: None,
      stored_width: None,
      stored_height: None,
      mxf_wrapping: None,
      first_packet_order: None,
    }),
  ]
}

///|
/// Y4M 帧率（流头 F:num:den 的精确有理数）：流头可信且 F 字段无冲突才有。
fn y4m_frame_rate_of(head : Bytes) -> Rational? {
  let facts = match y4m_header_parse(head) {
    Some(f) => f
    None => return None
  }
  let mut num = 0L
  let mut den = 0L
  let mut n_seen = false
  let mut d_seen = false
  let mut conflict = false
  for (tag, value) in facts {
    if tag == y4m_f_fn {
      if n_seen && num != value {
        conflict = true
      }
      n_seen = true
      num = value
    } else if tag == y4m_f_fd {
      if d_seen && den != value {
        conflict = true
      }
      d_seen = true
      den = value
    }
  }
  // 解析器对有效位 ≥ 11 的数字串只给封顶值（与识别同一口径）：这样的帧率不可信 → None（后续乘法因此不会拿到封顶的巨值）
  let untrusted = match y4m_head_line_len(head) {
    Some(ll) => y4m_max_digit_run(head, ll, b'F'.to_int()) >= 11
    None => true
  }
  if conflict || untrusted || !n_seen || !d_seen || num < 1L || den < 1L {
    None
  } else {
    Rational::make(num~, den~)
  }
}

///|
/// Y4M 时长 = 帧数 × den ÷ num（精确有理数）：`n × den` 先比后乘，放不进 Int64 → None（不回绕）。
fn y4m_duration_of(frames : Int64, fps : Rational) -> Duration? {
  if frames <= 0L || fps.num <= 0L || fps.den <= 0L {
    return None
  }
  if frames > 9223372036854775807L / fps.den {
    return None
  }
  Duration::make(units=frames * fps.den, timescale=fps.num)
}

///|
/// Y4M 视频码率 = 帧字节数 × 8 × 帧率：按「帧字节数 ÷ 一帧时长」走 iso_bitrate_of 的双重守卫
///（字节数 ≤ 2^50、bits × timescale 不超 Int64），溢出 → None（不回绕成负值）。
fn y4m_video_bitrate(frame_bytes : Int64, fps : Rational) -> Int64? {
  if frame_bytes <= 0L || fps.num <= 0L || fps.den <= 0L {
    return None
  }
  match Duration::make(units=fps.den, timescale=fps.num) {
    None => None
    Some(one_frame) => iso_bitrate_of(frame_bytes, Some(one_frame))
  }
}

///|
/// Y4M 一帧的字节数：宽 × 高 按色彩空间码（C420 / 411 → 3/2、C422 → 2、C444 → 3、Cmono → 1）× 每样本字节数
///（XDEPTH 缺省 8 位 = 1 字节，> 8 位 = 2 字节）。尺寸 / 色彩空间码不在已知集合、XDEPTH 不是 1..999 → None；
/// 流头只记首个 X 字段（与识别同一解析），XDEPTH 不在首项时按缺省 8 位。
fn y4m_frame_bytes(head : Bytes) -> Int64? {
  let facts = match y4m_header_parse(head) {
    Some(f) => f
    None => return None
  }
  let mut w = 0L
  let mut h = 0L
  let mut cc = -1L
  let mut seen = 0
  let mut depth = 8L
  let mut depth_seen = false
  let mut conflict = false
  for (tag, value) in facts {
    if tag == y4m_f_w {
      w = value
      seen = seen + 1
    } else if tag == y4m_f_h {
      h = value
      seen = seen + 1
    } else if tag == y4m_f_c {
      cc = value
    } else if tag == y4m_f_raw {
      // X 字段原值：只认 XDEPTH=n；其它 X 字段不影响字节数
      let start = value >> 16
      let len = value & 0xFFFF
      // 跨度从标签后的首字符起（标签 X 本身不在内）：XDEPTH=10 → "DEPTH=10"
      let at = start.to_int()
      let n = len.to_int()
      if at >= 0 && n >= 7 && at + n <= head.length() {
        if head[at] == b'D' &&
          head[at + 1] == b'E' &&
          head[at + 2] == b'P' &&
          head[at + 3] == b'T' &&
          head[at + 4] == b'H' &&
          head[at + 5] == b'=' {
          let mut v = 0L
          let mut digits = 0
          for i in (at + 6)..<(at + n) {
            let c = head[i].to_int()
            if c < 0x30 || c > 0x39 {
              digits = 99
              break
            }
            v = v * 10L + (c - 0x30).to_int64()
            digits = digits + 1
          }
          if digits == 0 || digits > 3 || v < 1L || (depth_seen && depth != v) {
            conflict = true
          } else {
            depth = v
            depth_seen = true
          }
        }
      }
    }
  }
  if conflict ||
    seen != 2 ||
    w < 1L ||
    h < 1L ||
    w > 1000000L ||
    h > 1000000L ||
    cc < 0L {
    return None
  }
  let per_pixel = match cc {
    0 => 3L
    1 => 3L
    2 => 3L
    3 => 3L
    4 => 4L
    5 => 6L
    6 => 2L
    _ => return None
  }
  let sample_bytes = if depth > 8L { 2L } else { 1L }
  Some(w * h * per_pixel * sample_bytes / 2L)
}

///|
/// Y4M 帧数：从流头后的首个 FRAME 行起，每帧在预期位置读 ≤ 80 字节核实 FRAME 前缀、找帧头行的换行，
/// 然后按帧字节数跳到下一帧；帧头读不出 / 标记不对 / 最后不是恰好到文件尾 / 帧数超上限 → None（半截不冒充整流）。
async fn y4m_count_frames(
  r : &Reader,
  head : Bytes,
  size : Int64,
  frame_bytes : Int64,
  budget : ProbeBudget,
) -> Int64? {
  let first_line = match y4m_head_line_len(head) {
    Some(v) => v
    None => return None
  }
  let first_end = y4m_frame_line_end(head, first_line)
  if first_end < 0 {
    return None
  }
  // 首个 FRAME 行在头窗里已核实（y4m_frame_line_complete）：它的数据区从 first_end 起；
  // 每一帧的数据区必须完整，最后一帧恰好到文件尾才算整流，否则 None（半截不冒充整流）
  if frame_bytes <= 0L {
    return None
  }
  let mut pos = first_end.to_int64()
  let mut frames = 1L
  for ;; {
    let next = pos + frame_bytes
    if next > size {
      return None
    }
    if next == size {
      return Some(frames)
    }
    if frames >= 4096L {
      return None
    }
    // 下一帧：只读 ≤ 80 字节的帧头行核实 FRAME 标记（帧数据不读）
    let w = probe_read_window(r, next, 80, budget)
    if w.length() < 6 || !y4m_win_is_frame(w) {
      return None
    }
    let n2 = y4m_win_newline(w)
    if n2 < 0 {
      return None
    }
    pos = next + n2.to_int64() + 1L
    frames = frames + 1L
  }
}

///|
/// 流头后首个 FRAME 行的结束位置（换行之后；相对 head 起点）：行完整可见且确是 FRAME 行才有，否则 -1。
fn y4m_frame_line_end(head : Bytes, at : Int32) -> Int32 {
  if !y4m_frame_line_complete(head, at) {
    return -1
  }
  for i in at..<head.length() {
    if head[i] == b'\n' {
      return i + 1
    }
  }
  -1
}

///|
fn y4m_win_is_frame(win : Bytes) -> Bool {
  win.length() >= 5 &&
  win[0] == b'F' &&
  win[1] == b'R' &&
  win[2] == b'A' &&
  win[3] == b'M' &&
  win[4] == b'E' &&
  (win.length() == 5 || win[5] == b'\n' || win[5] == b' ')
}

///|
fn y4m_win_newline(win : Bytes) -> Int32 {
  for i in 0..<win.length() {
    if win[i] == b'\n' {
      return i
    }
  }
  -1
}

///|
/// 流头行长（含换行）。
fn y4m_head_line_len(head : Bytes) -> Int32? {
  let facts = match y4m_header_parse(head) {
    Some(f) => f
    None => return None
  }
  for (tag, value) in facts {
    if tag == y4m_f_len {
      let v = value.to_int()
      if v > 0 && v <= head.length() {
        return Some(v)
      }
      return None
    }
  }
  None
}

///|
/// 视频轨补载荷事实：时长 / 码率（帧字节数 × 8 × 帧率，四舍六入五取偶）/ 采样计时（帧数；帧率按流头声明恒定）。
fn y4m_fill_tracks(
  tracks : Array[Track],
  frames : Int64?,
  duration : Duration?,
  fps : Rational?,
  frame_bytes : Int64?,
) -> Array[Track] {
  let out : Array[Track] = []
  for t in tracks {
    match t {
      Track::Video(v) => {
        // 帧字节数 × 8 × 帧率：走 iso_bitrate_of 的双重守卫，溢出 → None（不回绕）
        let bitrate = match (frame_bytes, fps) {
          (Some(fb), Some(f)) => y4m_video_bitrate(fb, f)
          _ => None
        }
        let sampling = match frames {
          Some(n) if n > 0L =>
            Some({
              samples: Some(n),
              constant_interval: Some(true),
              last_interval: match fps {
                Some(f) => Duration::make(units=f.den, timescale=f.num)
                None => None
              },
            })
          _ => None
        }
        out.push(
          Track::Video({
            ..v,
            duration,
            bitrate,
            sampling,
            default: None,
            alternate_group: None,
            stream_size: None,
          }),
        )
      }
      other => out.push(other)
    }
  }
  out
}

///|
/// 已读流头行 head[0..line_len) 里，标签为 `tag` 的字段中数字串的最大「有效位数」（只数位、不解析值；字段 = 空格
/// 分隔、首字符是标签——与识别同一字段切法，不新读）。前导零不计：解析器按位累加时前导零不增值，封顶只在有效位
/// ≥ 11 时发生，所以返回 ≥ 11 即不可信。
fn y4m_max_digit_run(head : Bytes, line_len : Int32, tag : Int32) -> Int32 {
  let mut best = 0
  let mut i = 0
  while i < line_len {
    while i < line_len && head[i].to_int() == 0x20 {
      i = i + 1
    }
    if i >= line_len || head[i].to_int() == 0x0A {
      break
    }
    let start = i
    while i < line_len && head[i].to_int() != 0x20 && head[i].to_int() != 0x0A {
      i = i + 1
    }
    if head[start].to_int() == tag && i - start > 1 {
      let mut run = 0 // 当前数字串长度
      let mut zeros = 0 // 当前数字串的前导零个数
      let mut k = start + 1
      while k < i {
        let c = head[k].to_int()
        if c >= 0x30 && c <= 0x39 {
          if run == zeros && c == 0x30 {
            zeros = zeros + 1
          }
          run = run + 1
          let sig = run - zeros
          if sig > best {
            best = sig
          }
        } else {
          run = 0
          zeros = 0
        }
        k = k + 1
      }
    }
  }
  best
}

///|
/// 首帧行是否完整（只用已读 head，从 at 起必须已是 `FRAME`）：`FRAME\n` 固定行；或 `FRAME ` + 字段 + … + `\n`，
/// 字段与流头字段同形（可见 ASCII、至少 2 字符——单字符标签后没有值不算）、字段间恰一个空格。无换行（截断，含
/// 换行在头窗之外）、空字段、控制符 / DEL → 不完整，不出轨、也不为找换行另读。不解释标签语义。
fn y4m_frame_line_complete(head : Bytes, at : Int32) -> Bool {
  let magic = b"FRAME"
  if at < 0 || at + magic.length() > head.length() {
    return false
  }
  for k in 0..<magic.length() {
    if head[at + k].to_int() != magic[k].to_int() {
      return false
    }
  }
  let sep_at = at + magic.length()
  if sep_at >= head.length() {
    return false
  }
  let sep = head[sep_at].to_int()
  if sep == 0x0A {
    return true
  }
  if sep != 0x20 {
    return false
  }
  let mut i = sep_at + 1
  let mut field_len = 0
  while i < head.length() {
    let c = head[i].to_int()
    if c == 0x0A {
      return field_len >= 2
    } else if c == 0x20 {
      if field_len < 2 {
        return false
      }
      field_len = 0
    } else if c < 0x21 || c > 0x7E {
      return false
    } else {
      field_len = field_len + 1
    }
    i = i + 1
  }
  false
}

///|
/// AC-3 / E-AC-3 尾标跨头窗的有界补确认（只在 sniff 为 Unknown 时）：头窗里是合法候选帧头（AC-3 帧头或 E-AC-3
/// 独立子流 0）、声明的帧末 + 128 正好 = 文件长、这 128 字节尾标跨出头窗（窗内 sniff 判不了）→ 只核窗内可见的
/// 签名字节（帧末处露出的那几个字节必须是 `TAG` 的前缀；后面露出的标题 / 歌手等任意）→ 补读一次整标（走预算）：
/// 读满 128 字节、TAG 打头、正好到文件末 → 认 Ac3 / Eac3 并把整标交回（遍历复用、不再读）；签名不对 / 短读 / 不是 TAG → 仍 Unknown。
/// 尾标全在窗内的不补（sniff 已判过，不认就不认）
async fn ac3_confirm_tail(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> (Container, Bytes?) raise ReaderError {
  if head.length() < 16 || size < 384L {
    return (Container::Unknown, None)
  }
  let cand = head[0:16].to_owned()
  let (end, eac3) = match ac3_parse_eac3_sub(cand) {
    Some(sub) =>
      if sub.strmtyp != 0 || sub.substreamid != 0 {
        return (Container::Unknown, None)
      } else {
        (sub.size, true)
      }
    None =>
      match ac3_parse_ac3_head(cand) {
        Some(info) => (info.frame_len, false)
        None => return (Container::Unknown, None)
      }
  }
  if end <= 0L || end + 128L != size || end + 128L <= head.length().to_int64() {
    return (Container::Unknown, None)
  }
  let tag = b"TAG"
  let visible = head.length() - end.to_int()
  let sig = if visible < 3 { visible } else { 3 }
  for k in 0..<sig {
    if head[end.to_int() + k].to_int() != tag[k].to_int() {
      return (Container::Unknown, None)
    }
  }
  let tail = probe_read_window(r, size - 128L, 128, budget)
  if tail.length() != 128 || !ac3_trailer_at(tail, end=0) {
    return (Container::Unknown, None)
  }
  if eac3 {
    (Container::Eac3, Some(tail))
  } else {
    (Container::Ac3, Some(tail))
  }
}
