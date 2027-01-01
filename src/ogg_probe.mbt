///|
// ogg_probe.mbt — Ogg（RFC 3533 / 3534）：有界遍历头部 `OggS` 页（27 字节页头 + 段表 + 首包前缀），每页核标准 Ogg CRC-32
// （多项式 0x04C11DB7、初值 0、无反射、CRC 字段按 0 计算）——坏页不当事实。各逻辑流（serial_number）的 BOS 首包识别编码并取事实，
// 紧随的注释包收标签：
//   `\x01vorbis`（识别头）+ `\x03vorbis`（注释，复用 flac.mbt Vorbis comment 解析）；
//   `OpusHead`（48000 Hz 固定、channels、pre_skip）+ `OpusTags`；`\x7fFLAC`（内嵌 34 字节 STREAMINFO 直接复用 flac.mbt）+ VORBIS_COMMENT；
//   `\x80theora`（显示 / 帧宽高、FRN/FRD 精确帧率、像素格式→色度、KFGSHIFT）+ `\x81theora`；`Speex   `（采样率、声道）。
// 尾部有界窗口（≤ 65536）定位各流最后一页（CRC 通过、granule_position > 0）→ 精确 samples / duration
// （Opus 扣 pre_skip，Theora 按 KFGSHIFT 拆帧号）；尾页找不到或 CRC 不过 → 时长留空。载荷不扫。

///|
let ogg_head_pages_cap : Int32 = 256

///|
let ogg_page_cap : Int32 = 65536

///|
let ogg_prefix_cap : Int32 = 512

///|
let ogg_tail_cap : Int32 = 65536

///|
priv struct OggPage {
  header_type : Int32
  serial : Int32
  sequence : Int32
  crc_ok : Bool
  prefix : Bytes
  page_len : Int64
}

///|
/// Ogg CRC-32（RFC 3533 §3.1：多项式 0x04C11DB7、初值 0、无反射、无最终异或；CRC 字段按 0）
fn ogg_crc32(page : Bytes) -> Int32 {
  let mut crc = 0
  for i = 0; i < page.length(); i = i + 1 {
    let b = if i >= 22 && i < 26 { 0 } else { byte_at(page, at=i) & 0xFF }
    crc = (crc ^ (b << 24)) & 0xFFFFFFFF
    for _k = 0; _k < 8; _k = _k + 1 {
      if (crc & 0x80000000) != 0 {
        crc = ((crc << 1) ^ 0x04C11DB7) & 0xFFFFFFFF
      } else {
        crc = (crc << 1) & 0xFFFFFFFF
      }
    }
  }
  crc
}

///|
/// 读 `pos` 处一页：页头 + 段表 → 页长；读整页（≤ ogg_page_cap）核 CRC；取首包前缀（≤ ogg_prefix_cap）
async fn ogg_read_page(
  r : &Reader,
  head : Bytes,
  pos : Int64,
  size : Int64,
  budget : ProbeBudget,
) -> OggPage? raise ReaderError {
  if pos + 27L > size {
    return None
  }
  let hdr = riff_read(r, head, pos, 27, budget)
  if hdr.length() < 27 || !has_bytes(hdr, at=0, b"OggS") {
    return None
  }
  if (byte_at(hdr, at=4) & 0xFF) != 0 {
    return None
  }
  let nseg = byte_at(hdr, at=26) & 0xFF
  let seg = riff_read(r, head, pos + 27L, nseg, budget)
  if seg.length() < nseg {
    return None
  }
  let mut body = 0L
  for i = 0; i < nseg; i = i + 1 {
    body += (byte_at(seg, at=i) & 0xFF).to_int64()
  }
  let page_len = 27L + nseg.to_int64() + body
  if pos + page_len > size || page_len > ogg_page_cap.to_int64() {
    // 超出页上限：只核头与段表，CRC 不核（不把它当坏页，也不从它取事实）
    return Some({
      header_type: byte_at(hdr, at=5) & 0xFF,
      serial: cf_le32(hdr, at=14).to_int(),
      sequence: cf_le32(hdr, at=18).to_int(),
      crc_ok: false,
      prefix: b"",
      page_len,
    })
  }
  let page = riff_read(r, head, pos, page_len.to_int(), budget)
  if page.length() < page_len.to_int() {
    return None
  }
  let crc_ok = (cf_le32(page, at=22) & 0xFFFFFFFFL).to_int() == ogg_crc32(page)
  let prefix_len = if body < ogg_prefix_cap.to_int64() {
    body.to_int()
  } else {
    ogg_prefix_cap
  }
  let prefix = riff_read(
    r,
    head,
    pos + 27L + nseg.to_int64(),
    prefix_len,
    budget,
  )
  Some({
    header_type: byte_at(hdr, at=5) & 0xFF,
    serial: cf_le32(hdr, at=14).to_int(),
    sequence: cf_le32(hdr, at=18).to_int(),
    crc_ok,
    prefix,
    page_len,
  })
}

///|
priv struct OggStream {
  serial : Int32
  mut kind : String
  mut codec : String
  mut codec_id : String?
  mut sample_rate : Int32?
  mut channels : Int32?
  mut bit_depth : Int32?
  mut width : Int32
  mut height : Int32
  mut frame_num : Int64?
  mut frame_den : Int64?
  mut kfgshift : Int32
  mut pre_skip : Int64
  mut bitrate : Int64?
  mut chroma : ChromaFormat?
  mut comment_seen : Bool
}

///|
fn ogg_stream_new(serial : Int32) -> OggStream {
  {
    serial,
    kind: "",
    codec: "",
    codec_id: None,
    sample_rate: None,
    channels: None,
    bit_depth: None,
    width: 0,
    height: 0,
    frame_num: None,
    frame_den: None,
    kfgshift: 0,
    pre_skip: 0L,
    bitrate: None,
    chroma: None,
    comment_seen: false,
  }
}

///|
/// 首包识别（BOS 页首包前缀）；返回 true 表示认出
fn ogg_identify(s : OggStream, p : Bytes) -> Bool {
  if p.length() >= 30 && has_bytes(p, at=0, b"\x01vorbis") {
    s.kind = "audio"
    s.codec = "vorbis"
    s.codec_id = Some("vorbis")
    s.channels = Some(byte_at(p, at=11) & 0xFF)
    s.sample_rate = cf_i32(cf_le32(p, at=12))
    let nominal = cf_le32(p, at=20) & 0xFFFFFFFFL
    if nominal != 0L && nominal < 0x80000000L {
      s.bitrate = Some(nominal)
    }
    return true
  }
  if p.length() >= 19 && has_bytes(p, at=0, b"OpusHead") {
    s.kind = "audio"
    s.codec = "opus"
    s.codec_id = Some("Opus")
    s.channels = Some(byte_at(p, at=9) & 0xFF)
    s.sample_rate = Some(48000)
    s.pre_skip = (cf_le16(p, at=10) & 0xFFFF).to_int64()
    return true
  }
  // Ogg FLAC 首包：0x7F「FLAC」5、major 1、minor 1、头包数 2（BE）= 9，再 "fLaC" 4 = 13，STREAMINFO 块头 4 = 17，体 34 → 共 51
  if p.length() >= 51 &&
    has_bytes(p, at=0, b"\x7fFLAC") &&
    has_bytes(p, at=9, b"fLaC") {
    let at = 17
    if p.length() >= at + 34 {
      match flac_parse_streaminfo(p[at:at + 34].to_owned()) {
        Some(si) => {
          s.kind = "audio"
          s.codec = "flac"
          s.codec_id = Some("fLaC")
          s.sample_rate = Some(si.sample_rate)
          s.channels = Some(si.channels)
          s.bit_depth = Some(si.bits)
          return true
        }
        None => return false
      }
    }
    return false
  }
  if p.length() >= 42 && has_bytes(p, at=0, b"\x80theora") {
    s.kind = "video"
    s.codec = "theora"
    s.codec_id = Some("theora")
    let fmbw = cf_be16(p, at=10) & 0xFFFF
    let fmbh = cf_be16(p, at=12) & 0xFFFF
    let picw = cf_be16(p, at=14) & 0xFFFF
    let pich = cf_be16(p, at=16) & 0xFFFF
    s.width = if picw > 0 { picw } else { fmbw * 16 }
    s.height = if pich > 0 { pich } else { fmbh * 16 }
    let frn = cf_be32(p, at=26)
    let frd = cf_be32(p, at=30)
    if frn > 0L && frd > 0L {
      s.frame_num = Some(frn)
      s.frame_den = Some(frd)
    }
    // CS @42、像素格式 @43（0 4:2:0、1 4:2:2、2 4:4:4、3 4:1:1 不认）、NomBR @44..47、QUAL @48、KFGSHIFT @49 高 5 位
    if p.length() >= 50 {
      s.chroma = match byte_at(p, at=43) & 0xFF {
        0 => Some(ChromaFormat::Yuv420)
        1 => Some(ChromaFormat::Yuv422)
        2 => Some(ChromaFormat::Yuv444)
        _ => None
      }
      let br = cf_be32(p, at=44)
      if br != 0L && br < 0x80000000L {
        s.bitrate = Some(br)
      }
      s.kfgshift = (byte_at(p, at=49) & 0xFF) >> 3
    }
    return true
  }
  // Speex：魔数 8 + 版本串 20 + version_id 4 + header_size 4 → rate @36、mode 4、bitstream_version 4 → nb_channels @48
  if p.length() >= 52 && has_bytes(p, at=0, b"Speex   ") {
    s.kind = "audio"
    s.codec = "speex"
    s.codec_id = Some("Speex")
    s.sample_rate = cf_i32(cf_le32(p, at=36))
    s.channels = cf_i32(cf_le32(p, at=48))
    return true
  }
  false
}

///|
/// 第二包（注释）：按流类型拆出来复用 Vorbis comment 解析
fn ogg_comment(s : OggStream, p : Bytes, tags : Array[Tag]) -> Unit {
  if s.comment_seen || p.length() < 7 {
    return
  }
  if has_bytes(p, at=0, b"\x03vorbis") {
    flac_parse_comment(p[7:].to_owned(), tags)
    s.comment_seen = true
    return
  }
  if has_bytes(p, at=0, b"OpusTags") {
    flac_parse_comment(p[8:].to_owned(), tags)
    s.comment_seen = true
    return
  }
  // Ogg FLAC 第二包（ffmpeg / libFLAC 写法）：裸元数据块——块头 1 字节（type = 低 7 位）+ 长度 3 字节大端 + 体；
  // 只有 type 4（VORBIS_COMMENT）才解析。BOS 包自带的 STREAMINFO 块（\x7fFLAC … fLaC @9 + 块头 @13）不含注释
  if s.codec == "flac" && p.length() >= 4 {
    let btype = byte_at(p, at=0) & 0x7F
    if btype == 4 {
      flac_parse_comment(p[4:].to_owned(), tags)
    }
    s.comment_seen = true
    return
  }
  if has_bytes(p, at=0, b"\x81theora") {
    s.comment_seen = true
  }
}

///|
/// 尾部窗口：CRC 通过的页里各流的 granule_position（全部收下，取值时按流取最大）
async fn ogg_tail_granules(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
  granules : Array[(Int32, Int64)],
) -> Unit raise ReaderError {
  let tail_len = if size < ogg_tail_cap.to_int64() {
    size
  } else {
    ogg_tail_cap.to_int64()
  }
  let tail_at = size - tail_len
  let tail = riff_read(r, head, tail_at, tail_len.to_int(), budget)
  let n = tail.length()
  let mut i = 0
  while i + 27 <= n {
    if has_bytes(tail, at=i, b"OggS") && (byte_at(tail, at=i + 4) & 0xFF) == 0 {
      let nseg = byte_at(tail, at=i + 26) & 0xFF
      if i + 27 + nseg <= n {
        let mut body = 0L
        for k = 0; k < nseg; k = k + 1 {
          body += (byte_at(tail, at=i + 27 + k) & 0xFF).to_int64()
        }
        let page_len = 27L + nseg.to_int64() + body
        if page_len <= ogg_page_cap.to_int64() &&
          i.to_int64() + page_len <= n.to_int64() {
          let page = tail[i:i + page_len.to_int()].to_owned()
          if (cf_le32(page, at=22) & 0xFFFFFFFFL).to_int() == ogg_crc32(page) {
            let granule = cf_le32(page, at=6) | (cf_le32(page, at=10) << 32)
            let serial = cf_le32(page, at=14).to_int()
            if granule > 0L {
              granules.push((serial, granule))
            }
          }
        }
      }
    }
    i += 1
  }
}

///|
fn ogg_granule_of(granules : Array[(Int32, Int64)], serial : Int32) -> Int64 {
  let mut best = 0L
  let mut first = true
  for (sr, g) in granules {
    if sr == serial {
      if first {
        best = g
        first = false
      } else if g > best {
        best = g
      }
    }
  }
  best
}

///|
async fn ogg_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  let streams : Array[OggStream] = []
  let tags : Array[Tag] = []
  let mut pos = 0L
  let mut pages = 0
  while pos < size && pages < ogg_head_pages_cap {
    match ogg_read_page(r, head, pos, size, budget) {
      None => break
      Some(page) => {
        pages += 1
        // 当前页所属流
        let mut stream : OggStream? = None
        for s in streams {
          if s.serial == page.serial {
            stream = Some(s)
          }
        }
        if (page.header_type & 0x02) != 0 && page.crc_ok && stream is None {
          let s = ogg_stream_new(page.serial)
          if ogg_identify(s, page.prefix) {
            streams.push(s)
          }
        } else if page.crc_ok &&
          stream is Some(s) &&
          !s.comment_seen &&
          page.sequence == 1 {
          ogg_comment(s, page.prefix, tags)
        }
        if page.page_len <= 0L {
          break
        }
        pos += page.page_len
      }
    }
  }
  // 尾部：各流最后页 granule
  let granules : Array[(Int32, Int64)] = []
  ogg_tail_granules(r, head, size, budget, granules)
  let tracks : Array[Track] = []
  // 轨 id = 1 起的逻辑流序号（BOS 顺序）：serial_number 是 u32，窄化成 Int32 会输出负数，不再当轨号
  let mut stream_index : Int32 = 0
  for s in streams {
    stream_index += 1
    let granule = ogg_granule_of(granules, s.serial)
    if s.kind == "audio" {
      let mut samples = None
      let mut duration = None
      if granule > 0L {
        let eff = if s.codec == "opus" { granule - s.pre_skip } else { granule }
        if eff > 0L {
          samples = Some(eff)
          match s.sample_rate {
            Some(sr) => duration = cf_dur(eff, timescale=sr.to_int64())
            None => ()
          }
        }
      }
      tracks.push(
        Audio(
          cf_audio(
            id=stream_index,
            codec=s.codec,
            codec_id=s.codec_id,
            sample_rate=s.sample_rate,
            channels=s.channels,
            bit_depth=s.bit_depth,
            samples~,
            duration~,
            bitrate=s.bitrate,
          ),
        ),
      )
    } else if s.kind == "video" {
      let mut duration = None
      if granule > 0L && s.kfgshift < 63 {
        let fr = granule >> s.kfgshift
        if fr > 0L && s.frame_num is Some(num) && s.frame_den is Some(den) {
          duration = cf_dur(fr * den, timescale=num)
        }
      }
      tracks.push(
        Video(
          cf_video(
            id=stream_index,
            codec=s.codec,
            codec_id=s.codec_id,
            width=s.width,
            height=s.height,
            frame_rate=match (s.frame_num, s.frame_den) {
              (Some(num), Some(den)) => cf_rate(num, den~)
              _ => None
            },
            bitrate=s.bitrate,
            duration~,
            chroma_subsampling=s.chroma,
          ),
        ),
      )
    }
  }
  // 容器时长：各流里最长的精确时长
  let mut duration = None
  for t in tracks {
    let d = match t {
      Audio(a) => a.duration
      Video(v) => v.duration
      _ => None
    }
    match (d, duration) {
      (Some(x), None) => duration = Some(x)
      (Some(x), Some(y)) =>
        if x.units * y.timescale > y.units * x.timescale {
          duration = Some(x)
        }
      _ => ()
    }
  }
  Report::{
    container: Ogg,
    file_size: size,
    duration,
    // 总码率沿用 ISO / WAV 的口径：整个文件 × 8 ÷ 时长（末页 granule 证出的时长）
    bitrate: iso_total_bitrate(size, duration, tracks),
    tags,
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
