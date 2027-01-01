// avi.mbt — AVI（RIFF "AVI "）的 avih / strh / strf / strn / dmlh / INFO 解析与报告拼装（同步纯函数）。
//
// 遍历在 probe.mbt 的 avi_walk：RIFF 根 → LIST hdrl（avih、LIST strl × n、LIST odml / dmlh）、LIST movi、idx1 / indx、
// JUNK、LIST INFO；只读 avih（56）、strh（56）、strf（≤ 4096）、strn（≤ 256）、dmlh（8）、INFO 小块（≤ 4096）的有界体，
// movi / JUNK / 索引按尺寸跳过、载荷一字节不读；LIST 嵌套深度 ≤ 3、块数 ≤ avi_max_chunks、流数 ≤ avi_max_streams；
// 首段之后同一文件里的 RIFF AVIX 续段（ODML）每段只读 12 字节根头（≤ avi_max_segments 段；先核 RIFF/RIFX、AVIX、长度 ≥ 4 再计数，
// 长度按续段自己的根种类读字节序，下一段按偶数对齐，首段声明为奇数时先补 1 字节），不扫；12 字节头实回短不是「证明无续段」
// 而是证据不足；首段根长 0..3 不是合法根，不走块、不报轨。
//
// 口径：
// - 容器时长 = 可信总帧数 × dwMicroSecPerFrame（avih 的帧间隔是舍入微秒，轨的精确时长按 strh 的 dwRate / dwScale 另算）。
//   可信总帧数：没有 dmlh → 首段 avih.dwTotalFrames（没有续段时）；有 dmlh 且等于 avih → 它；dmlh 多于 avih 必须有续段在
//   文件里（续段声明超出文件也按声明报，截断只记录）；dmlh 少于 avih、两个 avih / dmlh 不同、dmlh 多于 avih 却没有续段 → 矛盾留空；
//   有续段却没有 dmlh、或续段头实回短（有没有续段没看清）→ 缺证留空（首段计数不是总数，也不能证明没有续段；已知短读不得比足读更确定）。
//   矛盾 / 缺证时总码率留空，不退到轨时长；首段或续段物理截断
//（声明超出文件）时时长照声明、总码率留空（文件大小不是整片大小）。dmlh 只收前 4 字节总帧数（标准长 8、短 4 都认；第二个字段依据未核实不命名）。
// - 视频轨：strh.dwRate / dwScale 是帧率（有理数，不转浮点；rate 0 / scale 0 留空——Rational::make(0, n) 会给 0/1），
//   dwLength × dwScale / dwRate 是源时长；尺寸来自 strf 的 BITMAPINFOHEADER（头长必须可信：biSize ≥ 40 且不超过实读体长，合法扩展
//   只要实读够就认；biPlanes 必须 = 1；biHeight 负 = 自上而下，取绝对值；Int32 最小值的绝对值超 Int32 → 0；负宽度 → 0），
//   strf 先于 strh 时暂存、strh 到了再按类型解析；strf 没有、只有一条视频流、avih 自身不矛盾时才用 avih 的全片尺寸
//（avih 尺寸高位非法值按 0，不取绝对值）；biBitCount 是每像素位数不是分量位深 → 位深留空；码率没有数据依据（dwMaxBytesPerSec 是上限估计）→ 留空。
// - 音频轨：strf 是 WAVEFORMATEX，复用 wav.mbt 的 fmt / 编码名 / 位深；源时长 = dwLength × dwScale / dwRate；
//   PCM / IEEE float 的标称码率 = 声道 × 位深 × 采样率（块长 = 声道 × 位深 ÷ 8 时才认）；其它码率留空。
//   每声道源采样数 `samples`（0.5）= 本轨 strh 的 dwLength 声明值，只在固定大小 PCM / IEEE float、dwSampleSize = nBlockAlign、
//   dwScale = 1 且 dwRate = 采样率时给（avi_pcm_samples）；其余留空，不按时长 × 采样率推、不扫 movi / idx1。
// - 同一 strl 里 strh / strf 重复且内容不同 → 该轨时长 / 帧率（或格式）留空，保留第一份的可信字段；没有 strh 的流不报轨。
// - INFO：LIST INFO 下的四字符小块收成标签，键 = 原始 fourcc。

///|
/// 一个 AVI 里最多走多少块（含 LIST 子块）。
let avi_max_chunks : Int32 = 4096

///|
/// 最多多少条流。
let avi_max_streams : Int32 = 64

///|
/// LIST 嵌套深度上限（RIFF 根 → hdrl → strl）。
let avi_max_depth : Int32 = 3

///|
/// strf 体读量上限（WAVEFORMATEX 扩展 / BITMAPINFOHEADER 之后可能带调色板）。
let avi_strf_cap : Int32 = 4096

///|
/// strn 流名读量上限。
let avi_strn_cap : Int32 = 256

///|
/// INFO 小块读量上限。
let avi_tag_cap : Int32 = 4096

///|
/// 最多认多少个 RIFF AVIX 续段（只读根头）。
let avi_max_segments : Int32 = 64

///|
/// 一条流的事实（私有结构，不进报告接口）。
priv struct AviStream {
  /// strh 的 fccType（vids / auds / txts / mids / iavs …）。
  mut fcc_type : String
  /// strh 的 fccHandler（原始标识）。
  mut handler : String
  mut scale : Int64
  mut rate : Int64
  mut length : Int64
  /// dwSampleSize：0 = 每块大小可变（视频、VBR 音频）。
  mut sample_size : Int64
  mut strh_count : Int32
  mut strh_conflict : Bool
  /// auds 等音频类的 strf（WAVEFORMATEX）。
  mut fmt : WavFmt?
  mut strf_count : Int32
  mut strf_conflict : Bool
  /// vids 的 strf（BITMAPINFOHEADER）：0 = 没读到。
  mut width : Int32
  mut height : Int32
  mut bit_count : Int32
  mut compression : String
  mut name : String?
  /// fccHandler 四字节全 0（按原始字节核，不凭 "????" 猜）。
  mut handler_zero : Bool
  /// strf 先于 strh 时暂存的有界体（strh 到了再按类型解析）。
  mut pending_strf : Bytes?
  mut pending_strf_count : Int32
}

///|
fn avi_stream_default() -> AviStream {
  {
    fcc_type: "",
    handler: "",
    scale: 0L,
    rate: 0L,
    length: 0L,
    sample_size: 0L,
    strh_count: 0,
    strh_conflict: false,
    fmt: None,
    strf_count: 0,
    strf_conflict: false,
    width: 0,
    height: 0,
    bit_count: 0,
    compression: "",
    name: None,
    handler_zero: false,
    pending_strf: None,
    pending_strf_count: 0,
  }
}

///|
/// 遍历收集的事实（私有结构）。
priv struct AviLayout {
  /// RIFX 根：大端。
  mut big_endian : Bool
  /// avih.dwMicroSecPerFrame / dwTotalFrames / dwStreams / dwWidth / dwHeight。
  mut usec_per_frame : Int64?
  mut total_frames : Int64?
  mut streams_declared : Int64?
  mut frame_width : Int64?
  mut frame_height : Int64?
  mut avih_count : Int32
  mut avih_conflict : Bool
  /// odml / dmlh.dwTotalFrames（分片文件的总帧数）。
  mut dmlh_total : Int64?
  mut dmlh_count : Int32
  mut dmlh_conflict : Bool
  streams : Array[AviStream]
  /// 当前所在的 strl 对应的流下标；-1 = 不在 strl 里。
  mut current : Int32
  tags : Array[Tag]
  mut chunks : Int32
  /// 首段 RIFF 声明的长度超出文件（按文件截）。
  mut root_truncated : Bool
  /// 流式写入标志：RIFF 根声明 / 根级 movi 声明全 1（0xFFFFFFFF，长度未知、未回填）。与 root_truncated（声明超出文件，
  /// 普通截断同样触发）分开：只有流式标志下的占位 dwLength（0x40000000 / 0xFFFFFFFF）才是「长度未知」的声明。
  mut root_streamed : Bool
  mut movi_streamed : Bool
  /// 首段之后跟着的 RIFF AVIX 续段数（只读 12 字节头，不扫）。
  mut continuations : Int32
  /// 某个续段声明的长度超出文件。
  mut continuation_truncated : Bool
  /// 首段 / 续段之后不是 RIFF AVIX 的尾巴字节数（伪造 / 垃圾尾部，不算续段）。
  mut tail_bytes : Int64
  /// 续段头 12 字节实回短（文件里够 12 字节却没读够）：不是「证明无续段」，是证据不足 → 总数缺证留空。
  mut continuation_unproven : Bool
  /// 首段 RIFF 长度字段 0..3：不是合法根，不走块、不报轨。
  mut root_invalid : Bool
  /// 根级 LIST movi 的载荷区间（种类 4 字节之后；末尾已按父边界 / 文件截），-1 = 没见到 movi。
  /// 只用于每声道采样数的容量核（avi_pcm_samples），不读载荷。
  mut movi_payload_start : Int64
  mut movi_payload_end : Int64
  /// movi 载荷落在已读头窗里的前几个字节（≤ avi_movi_peek_cap，零 I/O：只是头窗切片，不是扫描）；
  /// 用来读开头的直接块头——块头链能按「声明 + 奇数填充」正好走到 movi 实际末尾才算结构看全。
  mut movi_peek : Bytes
  /// 每个续段的 (起点, 声明长度含 AVIX 4 字节)：只读 12 字节头记下，不扫；给每声道采样数算跨段保守上界（avi_movi_bound）。
  segments : Array[(Int64, Int64)]
  /// 段数到上限时，最后一段之后正好是文件尾（没有没读到的段）：此时上界仍可算；后面还有字节 → 上界缺证
  mut segments_at_end : Bool
}

///|
fn avi_layout_default() -> AviLayout {
  {
    big_endian: false,
    usec_per_frame: None,
    total_frames: None,
    streams_declared: None,
    frame_width: None,
    frame_height: None,
    avih_count: 0,
    avih_conflict: false,
    dmlh_total: None,
    dmlh_count: 0,
    dmlh_conflict: false,
    streams: [],
    current: -1,
    tags: [],
    chunks: 0,
    root_truncated: false,
    root_streamed: false,
    movi_streamed: false,
    continuations: 0,
    continuation_truncated: false,
    tail_bytes: 0L,
    continuation_unproven: false,
    root_invalid: false,
    movi_payload_start: -1L,
    movi_payload_end: -1L,
    movi_peek: b"",
    segments: [],
    segments_at_end: false,
  }
}

///|
/// 小端 / 大端（随 RIFX）的有符号 32 位。
fn avi_i32(data : Bytes, at~ : Int32, be~ : Bool) -> Int64 {
  let u = wav_u32(data, at~, be~)
  if u >= 0x80000000L {
    u - 0x100000000L
  } else {
    u
  }
}

///|
fn avi_u16(data : Bytes, at~ : Int32, be~ : Bool) -> Int32 {
  wav_u16(data, at~, be~)
}

// ---------- 块解析 ----------

///|
/// 进入一个 strl：开一条新流（流数超上限就不记，事实丢给最后一条之外的空位）。
fn avi_enter_strl(layout : AviLayout) -> Unit {
  if layout.streams.length() < avi_max_streams {
    layout.streams.push(avi_stream_default())
    layout.current = layout.streams.length().to_int() - 1
  } else {
    layout.current = -1
  }
}

///|
fn avi_leave_strl(layout : AviLayout) -> Unit {
  layout.current = -1
}

///|
fn avi_current(layout : AviLayout) -> AviStream? {
  if layout.current < 0 || layout.current >= layout.streams.length() {
    None
  } else {
    Some(layout.streams[layout.current.to_int()])
  }
}

///|
/// avih（主头 56 字节，前 40 字节够用）：dwMicroSecPerFrame、dwMaxBytesPerSec（上限估计，不进报告）、dwFlags、dwTotalFrames、
/// dwStreams、dwWidth、dwHeight。第二个 avih 与第一个不同 → 矛盾。
fn avi_parse_avih(layout : AviLayout, body : Bytes) -> Unit {
  if body.length() < 40 {
    return
  }
  let be = layout.big_endian
  let usec = wav_u32(body, at=0, be~)
  let frames = wav_u32(body, at=16, be~)
  let streams = wav_u32(body, at=24, be~)
  let width = avi_i32(body, at=32, be~)
  let height = avi_i32(body, at=36, be~)
  if layout.avih_count == 0 {
    layout.usec_per_frame = Some(usec)
    layout.total_frames = Some(frames)
    layout.streams_declared = Some(streams)
    layout.frame_width = Some(width)
    layout.frame_height = Some(height)
  } else if layout.usec_per_frame != Some(usec) ||
    layout.total_frames != Some(frames) ||
    layout.streams_declared != Some(streams) ||
    layout.frame_width != Some(width) ||
    layout.frame_height != Some(height) {
    layout.avih_conflict = true
  }
  layout.avih_count = layout.avih_count + 1
}

///|
/// dmlh（ODML 总帧头）：只收前 4 字节的 dwTotalFrames（分片文件 AVI + AVIX 的总帧数）；标准长 8 字节里的第二个 4 字节字段
/// 依据未核实（本机无 AVI 头文件可查），不命名、不收。第二个 dmlh 不同 → 矛盾。
fn avi_parse_dmlh(layout : AviLayout, body : Bytes) -> Unit {
  if body.length() < 4 {
    return
  }
  let total = wav_u32(body, at=0, be=layout.big_endian)
  if layout.dmlh_count == 0 {
    layout.dmlh_total = Some(total)
  } else if layout.dmlh_total != Some(total) {
    layout.dmlh_conflict = true
  }
  layout.dmlh_count = layout.dmlh_count + 1
}

///|
/// strh（流头 56 字节）：fccType、fccHandler（四字节全 0 按原始字节记 handler_zero）、dwScale、dwRate、dwLength、dwSampleSize。
/// 同一 strl 第二个 strh 与第一个不同 → 矛盾（时长 / 帧率留空，第一份的类型与标识保留）。
/// strf 先于 strh 时 strf 暂存，这里读完第一个 strh 后按类型补解析。
fn avi_parse_strh(stream : AviStream, body : Bytes, be~ : Bool) -> Unit {
  if body.length() < 56 {
    return
  }
  let fcc_type = iso_fourcc(body, 0)
  let handler = iso_fourcc(body, 4)
  let scale = wav_u32(body, at=20, be~)
  let rate = wav_u32(body, at=24, be~)
  let length = wav_u32(body, at=32, be~)
  let sample_size = wav_u32(body, at=44, be~)
  let handler_zero = body[4] == 0 &&
    body[5] == 0 &&
    body[6] == 0 &&
    body[7] == 0
  // 先计数再补解析：avi_parse_strf 靠 strh_count > 0 判断类型已知
  stream.strh_count = stream.strh_count + 1
  if stream.strh_count == 1 {
    stream.fcc_type = fcc_type
    stream.handler = handler
    stream.handler_zero = handler_zero
    stream.scale = scale
    stream.rate = rate
    stream.length = length
    stream.sample_size = sample_size
    // strf 先到：现在知道类型了，补解析
    match stream.pending_strf {
      Some(pending) => {
        stream.pending_strf = None
        avi_parse_strf(stream, pending, be~)
      }
      None => ()
    }
  } else if stream.fcc_type != fcc_type ||
    stream.handler != handler ||
    stream.handler_zero != handler_zero ||
    stream.scale != scale ||
    stream.rate != rate ||
    stream.length != length ||
    stream.sample_size != sample_size {
    stream.strh_conflict = true
  }
}

///|
/// 有符号 32 位 → 非负像素数：取绝对值；绝对值超过 Int32 最大（Int32 最小值）→ 0（未知），绝不报负尺寸。
fn avi_dim(v : Int64) -> Int32 {
  let a = if v < 0L { -v } else { v }
  if a > 0x7FFFFFFFL {
    0
  } else {
    a.to_int()
  }
}

///|
/// 宽度：负值非法 → 0（高度为负是自上而下，另按 avi_dim 取绝对值）。
fn avi_dim_width(v : Int64) -> Int32 {
  if v < 0L {
    0
  } else {
    avi_dim(v)
  }
}

///|
/// strf：视频（vids）是 BITMAPINFOHEADER——先核 biSize ≥ 40（头长）、biPlanes 为 0 或 1、体至少 20 字节，再读 biWidth、
/// 有符号 biHeight（负 = 自上而下，取绝对值；Int32 最小值的绝对值超 Int32 → 0）、biBitCount（每像素位数）、biCompression；
/// 音频（auds / iavs / txts / mids）是 WAVEFORMATEX，交给 wav_parse_fmt。
/// strh 还没到 → 暂存有界体（strh 来了再按类型解析）。同一 strl 第二个 strf 与第一个不同 → 矛盾。
fn avi_parse_strf(stream : AviStream, body : Bytes, be~ : Bool) -> Unit {
  if stream.strh_count == 0 {
    if stream.pending_strf_count == 0 {
      let keep = if body.length() > avi_strf_cap {
        body[:avi_strf_cap].to_owned()
      } else {
        body
      }
      stream.pending_strf = Some(keep)
    } else if stream.pending_strf != Some(body) {
      stream.strf_conflict = true
    }
    stream.pending_strf_count = stream.pending_strf_count + 1
    return
  }
  if stream.fcc_type == "vids" {
    if body.length() < 20 {
      return
    }
    let bi_size = wav_u32(body, at=0, be~)
    let planes = avi_u16(body, at=12, be~)
    // 头长必须可信：biSize ≥ 40 且不超过实读到的体长（合法扩展头只要实读够就认）；biPlanes 必须是 1
    if bi_size < 40L || bi_size > body.length().to_int64() || planes != 1 {
      // 不是合法 / 可信的 BITMAPINFOHEADER：不猜尺寸
      return
    }
    let width = avi_dim_width(avi_i32(body, at=4, be~))
    let height = avi_dim(avi_i32(body, at=8, be~))
    let bits = avi_u16(body, at=14, be~)
    let compression = iso_fourcc(body, 16)
    if stream.strf_count == 0 {
      stream.width = width
      stream.height = height
      stream.bit_count = bits
      stream.compression = compression
    } else if stream.width != width ||
      stream.height != height ||
      stream.bit_count != bits ||
      stream.compression != compression {
      stream.strf_conflict = true
    }
    stream.strf_count = stream.strf_count + 1
  } else {
    let fmt = wav_parse_fmt(body, be~)
    if stream.strf_count == 0 {
      stream.fmt = fmt
    } else {
      let same = match (stream.fmt, fmt) {
        (Some(a), Some(b)) =>
          a.tag == b.tag &&
          a.channels == b.channels &&
          a.sample_rate == b.sample_rate &&
          a.block_align == b.block_align &&
          a.bits == b.bits &&
          a.valid_bits == b.valid_bits &&
          a.guid == b.guid
        (None, None) => true
        _ => false
      }
      if !same {
        stream.strf_conflict = true
      }
    }
    stream.strf_count = stream.strf_count + 1
  }
}

///|
/// strn（流名）：NUL 结尾文本，第二个不同 → 不收（名只留第一份可信的）。
fn avi_parse_strn(stream : AviStream, body : Bytes) -> Unit {
  let text = wav_text(body, max=avi_strn_cap)
  if stream.name is None {
    stream.name = Some(text)
  } else if stream.name != Some(text) {
    stream.name = None
  }
}

///|
fn avi_push_tag(layout : AviLayout, key~ : String, value~ : String) -> Unit {
  if value != "" && layout.tags.length() < wav_max_tags {
    layout.tags.push({ key, value, })
  }
}

// ---------- 编码名 ----------

///|
/// 视频编码名：先看 fccHandler，再看 biCompression；认不出就 None。原始标识留在 codec_id。
fn avi_video_codec(handler : String, compression : String) -> String? {
  let name = fn(id : String) -> String? {
    match id {
      "H264" | "X264" | "AVC1" | "avc1" | "h264" => Some("h264")
      "DX50"
      | "XVID"
      | "xvid"
      | "FMP4"
      | "MP42"
      | "MP43"
      | "DIVX"
      | "DIV3"
      | "mp4v"
      | "MP4V" => Some("mpeg4")
      "HEVC" | "H265" | "hvc1" | "HM10" => Some("hevc")
      "MJPG" | "mjpg" | "jpeg" => Some("mjpeg")
      "DVCP" | "dvcp" | "DVSD" | "DV25" | "DV50" => Some("dv")
      "VP80" => Some("vp8")
      "VP90" => Some("vp9")
      "AV01" => Some("av1")
      "DIB " | "I420" | "YV12" | "YUY2" | "NV12" | "RGB " => Some("rawvideo")
      _ => None
    }
  }
  match name(handler) {
    Some(c) => Some(c)
    None => name(compression)
  }
}

// ---------- 报告 ----------

///|
/// AVI 流式写入未回填的 dwLength 占位值（ffmpeg pipe 捕获 / 实时流常见）：0x40000000（1 GiB「大数」哨兵）与 0xFFFFFFFF。
/// 只看数字不够——S2 类合法稀疏 PCM 的 dwLength 可以同为 0x40000000（RIFF / movi 声明精确、物理装得下），
/// 那是可证的采样数（samples 与时长都保留）。所以占位判定 = 占位值 **且** 流式标志（RIFF 根或 movi 声明全 1）；
/// 正规非流式件同值一律照声明报。不是阈值，不按大小抹正常值。
fn avi_length_unknown(length : Int64, layout : AviLayout) -> Bool {
  (length == 0x40000000L || length == 0xFFFFFFFFL) &&
  (layout.root_streamed || layout.movi_streamed)
}

///|
/// 源时长 = length × scale ÷ rate（帧 / 采样 / 块各自的 scale）；乘法先核溢出。签名不变（白盒直调）；
/// 流式占位 dwLength 的留空在 avi_report 调用处按 avi_length_unknown 另判。
fn avi_stream_duration(stream : AviStream) -> Duration? {
  if stream.strh_conflict ||
    stream.rate <= 0L ||
    stream.scale <= 0L ||
    stream.length < 0L {
    None
  } else if stream.length > 0x7FFFFFFFFFFFFFFFL / stream.scale {
    None
  } else {
    Duration::make(units=stream.length * stream.scale, timescale=stream.rate)
  }
}

///|
/// 每声道源采样数（0.5 的 `samples`）：只认无歧义的固定大小 PCM / IEEE float 音频轨，值取本轨 strh 的 dwLength——
/// AVI 规定 dwSampleSize ≠ 0 时 dwLength 按「样本」计（一个样本 = 所有声道各一个），所以它就是每声道采样数。
/// 要同时成立（任一不成立就留空，不推、不扫 movi / idx1、不加 I/O）：
/// - strh / strf 都读到了且不矛盾（strh_conflict / strf_conflict）；
/// - strf 的 WAVEFORMATEX 生效 tag 是 PCM（1）/ IEEE float（3）（wav_is_uncompressed，含 extensible 标准子格式）；
/// - 声道 ≥ 1、位深 ≥ 8 且按字节对齐、nBlockAlign = 声道 × 字节（异常对齐不认）；
/// - dwSampleSize = nBlockAlign（固定大小样本的标志；0 或不等都不认——那是块大小可变的写法）；
/// - 时间基就是采样率：dwScale = 1 且 dwRate = nSamplesPerSec，采样率在 1..0x7FFFFFFF（0、双全 1 占位、超 Int32 都不认）；
/// - dwLength 在 1..0x7FFFFFFF：0 不报，超 Int32 有符号边界与 0xFFFFFFFF 占位都不当事实；
/// - 头内声明不与文件级事实矛盾（avi_movi_bound，Int64 保守核）：续段声明超出文件 / 续段头实回短 → 缺证留空；
///   首段 movi 载荷的**实际**可用字节（按父边界与文件截，文件后缀不算）装不下「dwLength × 块对齐」→ 留空；
///   头窗里开头的直接块头链若正好走到 movi 实际末尾（结构看全），只按本轨 NNwb 块的声明体累计核对；
///   链走到头窗外（多块正常 AVI）→ 只核容量必要条件，声明照报（容量够 ≠ 载荷已查，边界如实）。
/// 边界：这是 strh 的**声明值**加文件级容量核，载荷内容不解码、不扫；时长、码率照旧不动，也不反过来用时长 × 采样率推。
fn avi_pcm_samples(
  stream : AviStream,
  layout : AviLayout,
  id : Int32,
) -> Int64? {
  if stream.fcc_type != "auds" ||
    stream.strh_count < 1 ||
    stream.strh_conflict ||
    stream.strf_conflict {
    return None
  }
  let fmt = match stream.fmt {
    Some(f) => f
    None => return None
  }
  if !wav_is_uncompressed(fmt) ||
    fmt.channels < 1 ||
    fmt.bits < 8 ||
    fmt.bits % 8 != 0 ||
    fmt.block_align <= 0 ||
    fmt.block_align != fmt.channels * fmt.bits / 8 {
    return None
  }
  if stream.sample_size != fmt.block_align.to_int64() ||
    stream.scale != 1L ||
    stream.rate != fmt.sample_rate {
    return None
  }
  if fmt.sample_rate < 1L || fmt.sample_rate > 0x7FFFFFFFL {
    return None
  }
  if stream.length < 1L || stream.length > 0x7FFFFFFFL {
    return None
  }
  let needed = stream.length * fmt.block_align.to_int64()
  if !avi_movi_bound(layout, id, needed) {
    return None
  }
  Some(stream.length)
}

///|
/// 头窗里 movi 开头最多看这么多字节（只切头窗、零 I/O；512 字节头窗减去头部后通常剩一百多字节，够看前几个块头）。
let avi_movi_peek_cap : Int32 = 128

///|
/// 本轨在 movi 里的音频块前缀：两位流号（0 起，AVI 块名的约定：视频 00dc、音频 01wb…）+ "wb"。
fn avi_chunk_prefix(id : Int32) -> String {
  let n = id - 1
  let digits = if n < 10 { "0" + n.to_string() } else { n.to_string() }
  digits + "wb"
}

///|
/// 文件级容量核：声明需要的字节数 `needed` 与文件里能证明的事实不矛盾才给 true（Int64 保守上界，不扫、不加 I/O）。
/// - 续段：声明超出文件 / 头实回短 / 段数到上限（后面可能还有没读到的段）→ 缺证（false）；否则每个完整续段按
///   「声明 − AVIX 4 − LIST 头 12」计保守上界（负数按 0），首段 + 续段合计不够 → false；
/// - 没见到 movi → false；
/// - 首窗块头链按「声明 + 奇数填充」走：本轨 NNwb 块累计声明体；别轨 / JUNK / 空 LIST 累计为「已知不属于本轨的字节」；
///   链里出现垃圾块头 / 块越出 movi 实际末尾 → false；遇非空 LIST（rec 分组）→ 结构没看全，不按直接块下结论；
///   链正好走到 movi 实际末尾、或走完连下一个块头都装不下（< 8 B）→ 结构看全，只按本轨块 + 续段上界核；
///   链走到头窗外 → needed ≤ 首段可用 + 续段上界 − 已知别轨字节 − 8（至少留一个块头）。
fn avi_movi_bound(layout : AviLayout, id : Int32, needed : Int64) -> Bool {
  if layout.continuation_unproven || layout.continuation_truncated {
    return false
  }
  if layout.continuations >= avi_max_segments && !layout.segments_at_end {
    // 段数到上限且后面可能还有没读到的段：上界缺证
    return false
  }
  if layout.movi_payload_start < 0L || layout.movi_payload_end < 0L {
    return false
  }
  let available = layout.movi_payload_end - layout.movi_payload_start
  if available < 0L {
    return false
  }
  // 每个完整续段的保守上界：声明 − AVIX 4 − LIST 头 12 − 至少一个 NNwb 块头 8（块头不是采样数据；负数按 0）
  let mut seg_cap = 0L
  for seg in layout.segments {
    let body = seg.1 - 24L
    if body > 0L {
      seg_cap = seg_cap + body
    }
  }
  let prefix = avi_chunk_prefix(id)
  let peek = layout.movi_peek
  let peek_len = peek.length().to_int64()
  let mut pos = 0L
  let mut audio_bytes = 0L
  let mut other_bytes = 0L
  let mut audio_overhead = 0L
  let mut rec_unknown = 0L
  let mut rec_pos = 0L
  while pos + 8L <= peek_len {
    // 块名 4 个字节都要是可见 ASCII（iso_fourcc 会把不可见字节换成 "?"，不能用它判垃圾）：全 0 / 垃圾处不是块
    let mut printable = true
    let mut k = 0
    while k < 4 {
      let c = peek[pos.to_int() + k].to_int()
      if c < 0x21 || c > 0x7E {
        printable = false
      }
      k = k + 1
    }
    if !printable {
      // 链走到头窗内的垃圾处：movi 结构在这里就断了，声明不可信
      return false
    }
    let fcc = iso_fourcc(peek, pos.to_int())
    let declared = wav_u32(peek, at=pos.to_int() + 4, be=layout.big_endian)
    let padded = pos + 8L + declared + (declared & 1L)
    if padded > available {
      // 块越出 movi 实际末尾：结构不可信
      return false
    }
    if fcc == "LIST" {
      // LIST 头 + 种类 12 字节是确定的开销；非空 LIST（rec 分组）里的块没看：既不算本轨、也不整体当别轨扣掉——
      // 分组按「未知容量上界」计（声明 − 种类 4 − 至少一个块头 8），归属不猜；空 LIST（声明 4）只是 12 字节开销
      other_bytes = other_bytes + 12L
      if declared > 4L {
        rec_unknown = declared - 12L
        rec_pos = padded
        break
      }
      pos = pos + 12L
      if pos == available {
        // 结构看全：只按本轨块的声明体（+ 续段上界）核
        return needed <= audio_bytes + seg_cap
      }
      continue
    }
    if fcc == prefix {
      audio_bytes = audio_bytes + declared
      // 已看到的本轨块头 + 奇数填充不是采样数据：头窗外的余量核里不重复计
      audio_overhead = audio_overhead + 8L + (declared & 1L)
    } else {
      other_bytes = other_bytes + padded - pos
    }
    pos = padded
    if pos == available {
      // 结构看全：只按本轨块的声明体（+ 续段上界）核
      return needed <= audio_bytes + seg_cap
    }
  }
  if rec_unknown > 0L {
    // 非空 rec 之后没看：分组上界 + 其后未知余量（扣一个块头）+ 续段上界
    let rest = available - rec_pos
    let rest_cap = if rest > 8L { rest - 8L } else { 0L }
    return needed <= audio_bytes + rec_unknown + rest_cap + seg_cap
  }
  if pos + 8L > available {
    // 走完连下一个块头都装不下：没有更多块，不回退总量
    return needed <= audio_bytes + seg_cap
  }
  // 链没看全（走到头窗外）：容量必要条件 = 首段可用 + 续段上界 − 已知别轨字节 − 已读本轨块头与填充 − 一个块头
  needed <= available + seg_cap - other_bytes - audio_overhead - 8L
}

///|
/// 可信总帧数的状态：0 = 可信；1 = 矛盾（avih / dmlh 自相矛盾、dmlh 少于 avih、dmlh 多于 avih 却没有续段在文件里）；
/// 2 = 缺证（有续段却没有 dmlh，或续段头实回短——首段计数不是总数、也不能证明没有续段；或流式 RIFF + 主头帧数 0 未回填）。
fn avi_total_status(layout : AviLayout) -> (Int64?, Int32) {
  let frames = match layout.total_frames {
    None => return (None, 2)
    Some(f) => f
  }
  if layout.avih_conflict || layout.dmlh_conflict {
    return (None, 1)
  }
  match layout.dmlh_total {
    None =>
      if layout.continuations > 0 || layout.continuation_unproven {
        (None, 2)
      } else if frames == 0L && (layout.root_streamed || layout.movi_streamed) {
        // 流式写入（RIFF / movi 声明全 1、长度未知）且主头帧数仍为 0、无 dmlh：帧数没回填，「0 帧」不是可证事实——
        // 全片时长未知（None），不报 0 秒。真空文件（声明精确 + 0 帧）与普通截断（root_truncated）不在此列；
        // 有 dmlh 时走下面分支按 dmlh 总数报，不被这里吞掉。
        (None, 2)
      } else {
        (Some(frames), 0)
      }
    Some(total) =>
      if total < frames {
        (None, 1)
      } else if total == frames {
        (Some(total), 0)
      } else if layout.continuations > 0 {
        // 续段在文件里（声明超出文件也按声明报，截断只是记录）
        (Some(total), 0)
      } else if layout.continuation_unproven {
        // 续段有没有没看清：证据不足（与「读了全头、确实没有」的矛盾分开）
        (None, 2)
      } else {
        (None, 1)
      }
  }
}

///|
/// 容器总帧数（可信的）：按 avi_total_status 的口径取值，矛盾 / 缺证都留空。
fn avi_total_frames(layout : AviLayout) -> Int64? {
  let (frames, _) = avi_total_status(layout)
  frames
}

///|
/// 截断标记（白盒 / 校验用，不进报告接口；下划线开头免 unused 告警）：(首段 RIFF 声明超出文件, 某个 AVIX 续段声明超出文件)。
/// 声明照报是本库的口径（截断只是记录，不推翻已读到的声明）。
fn _avi_truncation_flags(layout : AviLayout) -> (Bool, Bool) {
  (layout.root_truncated, layout.continuation_truncated)
}

///|
/// 拼报告：轨按文件里的流顺序、id 从 1 起；没有 strh 的流不报；vids 出视频轨，auds 出音频轨，其它类型出数据轨
///（handler 放 fccType）。容器时长 = 总帧数 × 每帧微秒数；总码率 = 文件字节 × 8 ÷ 时长（不是 dwMaxBytesPerSec）。
fn avi_report(
  container~ : Container,
  file_size~ : Int64,
  layout : AviLayout,
) -> Report {
  let tracks : Array[Track] = []
  let be = layout.big_endian
  // 首段根长 0..3：不是合法根，什么都没读到 → 不报轨、时长 / 总码率留空（avi_walk 没走块，streams 本就为空；这里只是显式）
  if layout.root_invalid {
    return Report::{
      container,
      file_size,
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
  let video_streams = layout.streams.filter(fn(s) {
    s.strh_count > 0 && s.fcc_type == "vids"
  })
  let mut id = 1
  // 真实流号（strl 在 hdrl 里的序号，1 起）：跳过无 strh 的流时展示 id 紧排，但 movi 块名按真实流号（NNwb）找
  let mut real_id = 1
  for stream in layout.streams {
    let stream_no = real_id
    real_id = real_id + 1
    if stream.strh_count == 0 {
      continue
    }
    // 流式件里未回填的占位 dwLength 不是可证声明 → 源 / 播放时长留空；非占位 / 非流式同值照声明报
    let duration = if avi_length_unknown(stream.length, layout) {
      None
    } else {
      avi_stream_duration(stream)
    }
    let title = stream.name
    let bitrate : Int64? = None
    if stream.fcc_type == "vids" {
      // 尺寸：strf 的 BITMAPINFOHEADER；没有 strf、只有这一条视频流、且 avih 自身不矛盾时才用 avih 的全片尺寸
      let mut w = stream.width
      let mut h = stream.height
      if stream.strf_count == 0 &&
        video_streams.length() == 1 &&
        !layout.avih_conflict &&
        layout.frame_width is Some(_) &&
        layout.frame_height is Some(_) {
        let fw = layout.frame_width.unwrap()
        let fh = layout.frame_height.unwrap()
        // avih 的尺寸高位（有符号读为负）是非法值：不取绝对值当正常，按 0
        w = avi_dim_width(fw)
        h = avi_dim_width(fh)
      }
      if stream.strf_conflict {
        w = 0
        h = 0
      }
      // strf 矛盾时不拿第一份 biCompression 当编码依据（只认 fccHandler）
      let compression = if stream.strf_conflict {
        ""
      } else {
        stream.compression
      }
      // 原始标识：fccHandler；四字节全 0（按原始字节核）时退到 biCompression
      let codec_id = if stream.handler_zero || stream.handler == "" {
        if compression == "" {
          None
        } else {
          Some(compression)
        }
      } else {
        Some(stream.handler)
      }
      tracks.push(
        Track::Video({
          id,
          codec: avi_video_codec(stream.handler, compression),
          codec_id,
          title,
          language: None,
          duration,
          playback_duration: duration,
          bitrate,
          width: w,
          height: h,
          // 帧率 = dwRate / dwScale；rate 0 会被 Rational::make 接成 0/1，scale 0 不合法 → 都留空
          frame_rate: if stream.strh_conflict ||
            stream.rate <= 0L ||
            stream.scale <= 0L {
            None
          } else {
            Rational::make(num=stream.rate, den=stream.scale)
          },
          // biBitCount 是每像素位数，不是分量位深：不报
          bit_depth: None,
          chroma_subsampling: None,
          color: None,
          static_hdr: None,
          rotation: None,
          interlaced: None,
          // mp4_timing1：0.5 起视频轨多一个可选键；AVI 没有采样表 → None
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
      )
    } else if stream.fcc_type == "auds" {
      let (codec, codec_id, channels, sample_rate, bit_depth, audio_bitrate) = match
        (stream.fmt, stream.strf_conflict) {
        (Some(fmt), false) => {
          let nominal = if wav_is_uncompressed(fmt) &&
            fmt.channels >= 1 &&
            fmt.bits >= 8 &&
            fmt.bits % 8 == 0 &&
            fmt.block_align == fmt.channels * fmt.bits / 8 &&
            fmt.sample_rate > 0L &&
            fmt.channels.to_int64() * fmt.bits.to_int64() <=
            0x7FFFFFFFFFFFFFFFL / fmt.sample_rate {
            Some(
              fmt.channels.to_int64() * fmt.bits.to_int64() * fmt.sample_rate,
            )
          } else {
            None
          }
          (
            wav_codec(fmt, be~),
            Some(wav_codec_id(fmt)),
            // 零声道 / 零采样率不报
            if fmt.channels >= 1 {
              Some(fmt.channels)
            } else {
              None
            },
            if fmt.sample_rate >= 1L && fmt.sample_rate <= 0x7FFFFFFFL {
              Some(fmt.sample_rate.to_int())
            } else {
              None
            },
            wav_bit_depth(fmt),
            nominal,
          )
        }
        _ => (None, None, None, None, None, None)
      }
      tracks.push(
        Track::Audio({
          id,
          codec,
          codec_id,
          title,
          language: None,
          duration,
          playback_duration: duration,
          bitrate: audio_bitrate,
          channels,
          sample_rate,
          bit_depth,
          // 每声道源采样数：按 strh dwLength（声明值）只在固定大小 PCM / IEEE float 且时间基 = 采样率时给，再过文件级容量核
          //（avi_movi_bound 按真实流号找 NNwb 块；展示 id 紧排不作流号）
          samples: avi_pcm_samples(stream, layout, stream_no),
          created: None,
          modified: None,
          ac3_acmod: None,
          ac3_lfeon: None,
          ac3_bsid: None,
          mp3_version: None,
          mp3_layer: None,
          aac_profile: None,
          samples_per_frame: None,
          block_align: None,
          default: None,
          alternate_group: None,
          stream_size: None,
          aac_object_type: None,
          sbr: None,
          bitrate_mode: None,
          encoder: None,
          ac3_service_kind: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    } else {
      tracks.push(
        Track::Data({
          id,
          codec: None,
          codec_id: if stream.handler == "" {
            None
          } else {
            Some(stream.handler)
          },
          title,
          language: None,
          duration,
          playback_duration: duration,
          bitrate,
          handler: Some(stream.fcc_type),
          created: None,
          modified: None,
        }),
      )
    }
    id = id + 1
  }
  // 容器时长：总帧数 × 每帧微秒数（微秒计，不转浮点）；乘法先核溢出
  let duration : Duration? = match
    (avi_total_frames(layout), layout.usec_per_frame) {
    (Some(frames), Some(usec)) =>
      if usec <= 0L || frames < 0L || frames > 0x7FFFFFFFFFFFFFFFL / usec {
        None
      } else {
        Duration::make(units=frames * usec, timescale=1000000)
      }
    _ => None
  }
  Report::{
    container,
    file_size,
    duration,
    // 总码率只在容器时长的总数可信、且文件物理上没截断时按文件字节算：矛盾 / 缺证留空（不走 iso_total_bitrate 的
    // 「退到最长轨」兜底，那会把首段时长当整片）；首段或续段声明超出文件时文件大小不是整片大小，同样留空
    bitrate: if duration is Some(_) &&
      !layout.root_truncated &&
      !layout.continuation_truncated {
      iso_total_bitrate(file_size, duration, tracks)
    } else {
      None
    },
    tags: layout.tags,
    tracks,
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
