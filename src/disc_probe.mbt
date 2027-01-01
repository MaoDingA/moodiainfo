///|
// disc_probe.mbt — 光盘单文件属性表（只读文件自身的定长表；扇区单位 2048）：
//   DVD-Video VTS IFO（`DVDVIDEO-VTS`，size ≥ 2048）：@0x200 视频属性（编码 mpeg1/mpeg2、NTSC 30000/1001 vs PAL 25/1、标准分辨率）、
//     @0x202 音频流数（≤ 8）与 @0x204 起 8 条 × 8 字节音频属性（coding / 量化 / 采样率 / 声道 / 2 字符语言）、
//     @0x254 字幕流数（≤ 32）与 @0x256 起 32 条 × 4 字节字幕属性（2 字符语言）。VMG 管理表不伪造正片轨（tracks = []）。
//   BDMV CLPI（`HDMV`，type_indicator HDMV）：按 @12 program_info_start_addr 读流表（stream_type / PID / StreamCodingInfo / 3 字符语言）→
//     mpeg2video / h264 / hevc / vc1、pcm_bluray / ac3 / dts / truehd / eac3、hdmv_pgs_subtitle / hdmv_text_subtitle、宽高、精确帧率、采样率、语言。
//   BDMV MPLS：按 @8 playlist_start_addr 读首个 PlayItem 的 45 kHz IN..OUT 时长与 STN_table 轨道；@12 playlist_mark_start_addr 的 type 1 标记入 chapters。
//   INDX / MOBJ 保持 tracks = []。字段位序按公开解析器（libdvdread / libbluray）实现，未经真片核对——拿不准的编码码一律 None，不猜。

///|
/// DVD 视频属性两字节 → (编码, 分子, 分母, 宽, 高)；分辨率字节 bits5-4：0 720 / 1 704 / 2 352；bits3-2：0 全高 / 1 半高
fn dvd_video_attrs(
  b0 : Int32,
  b1 : Int32,
) -> (String, Int64, Int64, Int32, Int32) {
  let codec = if ((b0 >> 6) & 0x03) == 0 { "mpeg1video" } else { "mpeg2video" }
  let pal = ((b0 >> 4) & 0x03) == 1
  let (num, den, full_h) = if pal {
    (25L, 1L, 576)
  } else {
    (30000L, 1001L, 480)
  }
  let width = match (b1 >> 4) & 0x03 {
    0 => 720
    1 => 704
    2 => 352
    _ => 0
  }
  let height = if ((b1 >> 2) & 0x03) == 1 { full_h / 2 } else { full_h }
  (codec, num, den, width, height)
}

///|
/// DVD 音频属性（8 字节）→ (编码, 量化位深, 采样率, 声道, 语言)；coding：0 ac3 / 2 mp1 / 3 mp2 / 4 pcm_dvd / 5 dts，其它 None
fn dvd_audio_attrs(
  b : Bytes,
  at~ : Int32,
) -> (String, Int32?, Int32?, Int32?, String?) {
  let b0 = byte_at(b, at~) & 0xFF
  let b1 = byte_at(b, at=at + 1) & 0xFF
  let codec = match (b0 >> 5) & 0x07 {
    0 => "ac3"
    2 => "mp1"
    3 => "mp2"
    4 => "pcm_dvd"
    5 => "dts"
    _ => ""
  }
  let quant = (b1 >> 6) & 0x03
  let depth = match quant {
    0 => Some(16)
    1 => Some(20)
    2 => Some(24)
    _ => None
  }
  let rate = match (b1 >> 4) & 0x03 {
    0 => Some(48000)
    _ => None
  }
  let channels = match (b1 >> 2) & 0x03 {
    0 => Some(1)
    1 => Some(2)
    _ => None
  }
  let lang = dvd_lang(b, at=at + 2)
  (codec, depth, rate, channels, lang)
}

///|
/// 两字符语言码（非空、大写字母才算）
fn dvd_lang(b : Bytes, at~ : Int32) -> String? {
  if at + 2 > b.length() {
    return None
  }
  let c0 = byte_at(b, at~) & 0xFF
  let c1 = byte_at(b, at=at + 1) & 0xFF
  if c0 >= 0x41 && c0 <= 0x7A && c1 >= 0x41 && c1 <= 0x7A {
    Some(cf_fourcc(b, at~)[0:2].to_owned())
  } else {
    None
  }
}

///|
async fn dvd_vts_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  if dvd_ifo_type(head, size~) != 2 {
    return cf_empty_report(container=DvdVideo, file_size=size)
  }
  // 属性表 @0x200..0x2D5（726 字节）；头窗只有 512，要另读一段（≤ 1024 字节，有界）
  let tbl = riff_read(r, head, 0x200L, 1024, budget)
  if tbl.length() < 0x100 {
    return cf_empty_report(container=DvdVideo, file_size=size)
  }
  let tracks : Array[Track] = []
  let (vcodec, num, den, width, height) = dvd_video_attrs(
    byte_at(tbl, at=0) & 0xFF,
    byte_at(tbl, at=1) & 0xFF,
  )
  if width > 0 && height > 0 {
    tracks.push(
      Video(
        cf_video(
          id=224,
          codec=vcodec,
          width~,
          height~,
          frame_rate=cf_rate(num, den~),
        ),
      ),
    )
  }
  let n_audio = byte_at(tbl, at=2) & 0x7F & 0xFF
  for i = 0; i < n_audio && i < 8; i = i + 1 {
    let (codec, depth, rate, channels, lang) = dvd_audio_attrs(
      tbl,
      at=4 + i * 8,
    )
    if codec.length() > 0 {
      tracks.push(
        Audio(
          cf_audio(
            id=0xA0 + i,
            codec~,
            sample_rate=rate,
            channels~,
            bit_depth=depth,
            language=lang,
          ),
        ),
      )
    }
  }
  let n_sub = byte_at(tbl, at=0x54) & 0x3F & 0xFF
  for i = 0; i < n_sub && i < 32; i = i + 1 {
    let at = 0x56 + i * 4
    if at + 4 > tbl.length() {
      break
    }
    let coding = (byte_at(tbl, at~) >> 5) & 0x07
    if coding == 0 || coding == 1 {
      tracks.push(
        Subtitle(
          cf_subtitle(
            id=0x20 + i,
            codec="dvd_subtitle",
            language=dvd_lang(tbl, at=at + 2),
          ),
        ),
      )
    }
  }
  Report::{
    container: DvdVideo,
    file_size: size,
    duration: None,
    bitrate: None,
    tags: [],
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

// ---------- BDMV CLPI / MPLS ----------

///|
/// CLPI / MPLS 流类型 → 自家编码名
fn bd_stream_codec(st : Int32) -> String? {
  match st {
    0x02 => Some("mpeg2video")
    0x1B => Some("h264")
    0x24 => Some("hevc")
    0xEA => Some("vc1")
    0x80 => Some("pcm_bluray")
    0x81 => Some("ac3")
    0x82 => Some("dts")
    0x83 => Some("truehd")
    0x84 => Some("eac3")
    0x85 => Some("dts")
    0x86 => Some("dts")
    0x90 => Some("hdmv_pgs_subtitle")
    0xA1 => Some("hdmv_text_subtitle")
    _ => None
  }
}

///|
/// 视频编码信息 5 字节：[0] bits7-6 分辨率（0 480 / 1 576 / 2 720 / 3 1080）、bits5-4 帧率码（0 24000/1001 / 1 24 / 2 25 / 3 30000/1001）
fn bd_video_info(b : Bytes, at~ : Int32) -> (Int32, Int32, Int64, Int64) {
  let f0 = byte_at(b, at~) & 0xFF
  let height = match (f0 >> 6) & 0x03 {
    0 => 480
    1 => 576
    2 => 720
    _ => 1080
  }
  let width = if height >= 1080 {
    1920
  } else if height == 720 {
    1280
  } else {
    720
  }
  let (num, den) = match (f0 >> 4) & 0x03 {
    0 => (24000L, 1001L)
    1 => (24L, 1L)
    2 => (25L, 1L)
    _ => (30000L, 1001L)
  }
  (width, height, num, den)
}

///|
/// 音频编码信息 3 字节：[0] bits7-4 声道布局（0 单 / 1 双，其它不猜）、bits3-0 采样率码（0 48k / 1 96k / 2 192k，其它不猜）
fn bd_audio_info(b : Bytes, at~ : Int32) -> (Int32?, Int32?) {
  let f0 = byte_at(b, at~) & 0xFF
  let channels = match (f0 >> 4) & 0x0F {
    0 => Some(1)
    1 => Some(2)
    _ => None
  }
  let rate = match f0 & 0x0F {
    0 => Some(48000)
    1 => Some(96000)
    2 => Some(192000)
    _ => None
  }
  (channels, rate)
}

///|
/// 3 字符语言（ASCII 字母）
fn bd_lang(b : Bytes, at~ : Int32) -> String? {
  if at + 3 > b.length() {
    return None
  }
  for k = 0; k < 3; k = k + 1 {
    let c = byte_at(b, at=at + k) & 0xFF
    if !(c >= 0x41 && c <= 0x7A) {
      return None
    }
  }
  cf_text(b, at~, len=3)
}

///|
/// STN_table / CLPI 流表（条目：stream_type u8、PID u16 BE、编码信息〔视频 5 / 音频 3 / 字幕 4〕、语言 3、视频再 1 字节 SRD 扩展标志）
fn bd_parse_streams(
  b : Bytes,
  at0 : Int32,
  count : Int32,
  tracks : Array[Track],
) -> Unit {
  let mut p = at0
  for i = 0; i < count && i < 64; i = i + 1 {
    if p + 3 > b.length() {
      return
    }
    let st = byte_at(b, at=p) & 0xFF
    let codec = match bd_stream_codec(st) {
      Some(c) => c
      None => return
    }
    let info_len = if st == 0x02 || st == 0x1B || st == 0x24 || st == 0xEA {
      5
    } else if st >= 0x80 && st <= 0x86 {
      3
    } else {
      4
    }
    if p + 3 + info_len + 3 > b.length() {
      return
    }
    let lang = bd_lang(b, at=p + 3 + info_len)
    if info_len == 5 {
      let (width, height, num, den) = bd_video_info(b, at=p + 3)
      tracks.push(
        Video(
          cf_video(
            id=i + 1,
            codec~,
            width~,
            height~,
            frame_rate=cf_rate(num, den~),
            language=lang,
          ),
        ),
      )
      // SRD 扩展标志：非零时后续条目偏移含变长子表，本实现不再读后续条目（已证事实保留）
      if (byte_at(b, at=p + 3 + 5 + 3) & 0xFF) != 0 {
        return
      }
      p += 3 + 5 + 3 + 1
    } else if info_len == 3 {
      let (channels, rate) = bd_audio_info(b, at=p + 3)
      tracks.push(
        Audio(
          cf_audio(id=i + 1, codec~, sample_rate=rate, channels~, language=lang),
        ),
      )
      p += 3 + 3 + 3
    } else {
      tracks.push(Subtitle(cf_subtitle(id=i + 1, codec~, language=lang)))
      p += 3 + 4 + 3
    }
  }
}

///|
async fn bdmv_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  let t = bdmv_entry_type(head, size~)
  if t == 0x494E4458 || t == 0x4D4F424A || head.length() < 20 {
    return cf_empty_report(container=Bdmv, file_size=size)
  }
  let tracks : Array[Track] = []
  let tags : Array[Tag] = []
  let mut duration = None
  let chapters : Array[Chapter] = []
  if t == 0x48444D56 {
    // CLPI：@12 program_info_start_addr → 节长 u32、保留 8 字节、流数 u8 @+12、条目 @+13（读 ≤ 4096 字节，按文件长封顶）
    let start = disc_be32(head, at=12)
    if start >= 0L && start < size && start <= 65536L {
      let body = riff_read(
        r,
        head,
        start,
        probe_clamp(4096, size - start),
        budget,
      )
      if body.length() >= 16 {
        let count = byte_at(body, at=12) & 0xFF
        bd_parse_streams(body, 13, count, tracks)
      }
    }
  } else if t == 0x4D504C53 {
    // MPLS：@8 playlist_start_addr、@12 playlist_mark_start_addr
    let pl = disc_be32(head, at=8)
    let mk = disc_be32(head, at=12)
    if pl >= 0L && pl < size && pl <= 65536L {
      let body = riff_read(r, head, pl, probe_clamp(4096, size - pl), budget)
      if body.length() >= 40 {
        // PlayList：length u32、保留 2、number_of_items u16 @+6、number_of_sub_paths u16 @+8、PlayItem 自 @+10 起（各 30 字节）
        let items = (disc_be32(body, at=4) & 0xFFFFL).to_int()
        let sub = (disc_be32(body, at=6) & 0xFFFFL).to_int()
        if items > 0 && sub == 0 {
          // PlayItem：clip 5+1、flags u16 @6、IN_time u32 @8、OUT_time u32 @12（45 kHz）→ 在节内 @10 起
          let in_t = disc_be32(body, at=10 + 8) & 0xFFFFFFFFL
          let out_t = disc_be32(body, at=10 + 12) & 0xFFFFFFFFL
          if out_t > in_t {
            duration = cf_dur(out_t - in_t, timescale=45000L)
          }
          // STN_table 紧随 PlayItem（30 字节）：length u32、保留 2、num_video / num_audio / num_pg / num_ig 各 1（@+6..+9）、保留 4、流条目 @+14
          let stn = 10 + 30 * items
          if stn + 14 <= body.length() {
            let nv = byte_at(body, at=stn + 6) & 0xFF
            let na = byte_at(body, at=stn + 7) & 0xFF
            let npg = byte_at(body, at=stn + 8) & 0xFF
            let nig = byte_at(body, at=stn + 9) & 0xFF
            let base = stn + 14
            let all = nv + na + npg + nig
            bd_parse_streams(body, base, all, tracks)
          }
        }
      }
    }
    if mk > 0L && mk < size && mk <= 65536L {
      let body = riff_read(r, head, mk, probe_clamp(4096, size - mk), budget)
      if body.length() >= 8 {
        // PlayListMark：length u32、保留 2、number_of_playlist_marks u16 @+6（= 32 位读 @4 的低 16 位）、标记 @+8 起
        //（各 14 字节：id 1、type 1、playitem_ref 2、mark_timestamp 4、ES_PID 2、duration 4）
        let nb = disc_be32(body, at=4) & 0xFFFFL
        let starts : Array[Int64] = []
        let mut i = 0
        while i < nb.to_int() && 8 + (i + 1) * 14 <= body.length() {
          let at = 8 + i * 14
          let mtype = byte_at(body, at=at + 1) & 0xFF
          if mtype == 1 {
            starts.push(disc_be32(body, at=at + 4) & 0xFFFFFFFFL)
          }
          i += 1
        }
        // 章节：type 1 标记时间（45 kHz），章末 = 下一章起点；首章起点非 0 时也算一章
        let mut j = 0
        while j < starts.length() {
          let s = starts[j]
          let e = if j + 1 < starts.length() {
            Some(starts[j + 1])
          } else {
            None
          }
          chapters.push({
            title: None,
            start: cf_dur(s, timescale=45000L).unwrap_or(
              Duration::make(units=0L, timescale=45000L).unwrap(),
            ),
            end: match e {
              Some(x) => cf_dur(x, timescale=45000L)
              None => duration
            },
          })
          j += 1
        }
      }
    }
  }
  Report::{
    container: Bdmv,
    file_size: size,
    duration,
    bitrate: None,
    tags,
    tracks,
    chapters,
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
