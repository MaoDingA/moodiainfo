///|
// fixed_head_probe.mbt — 定长头三族：
//   Au（.snd）→ 1 条音频轨 + comment 标签；Ivf（DKIF）→ 1 条视频轨；Dpx（SDPX / XPDS）→ 1 条视频轨 + 头部文本标签。
// Au / Ivf 只从 512 字节头窗取字节；DPX 另读 ≤ 2048 字节的头窗。时长 / 采样数 / 码率只在「声明闭合、整除精确」时给，绝不浮点近似。

// ---------- Sun/NeXT AU ----------

///|
/// AU encoding → 自家编码名与每样本位深（G.72x 族只出编码，位深 None）
fn au_codec(encoding : Int64) -> (String, Int32?) {
  match encoding {
    1L => ("pcm_mulaw", Some(8))
    2L => ("pcm_s8", Some(8))
    3L => ("pcm_s16be", Some(16))
    4L => ("pcm_s24be", Some(24))
    5L => ("pcm_s32be", Some(32))
    6L => ("pcm_f32be", Some(32))
    7L => ("pcm_f64be", Some(64))
    23L => ("g721", None)
    24L => ("g722", None)
    25L => ("g723_24", None)
    26L => ("g723_40", None)
    27L => ("pcm_alaw", Some(8))
    _ => ("", None)
  }
}

///|
fn au_make_report(head : Bytes, size : Int64) -> Report {
  if head.length() < 24 || !au_header_ok(head) {
    return cf_empty_report(container=Au, file_size=size)
  }
  let header_size = cf_be32(head, at=4)
  let data_size = cf_be32(head, at=8)
  let encoding = cf_be32(head, at=12)
  let rate = cf_be32(head, at=16)
  let channels = cf_be32(head, at=20)
  let (codec, bits) = au_codec(encoding)
  let tags : Array[Tag] = []
  // info 字段：头窗内 header_size 以内、24 字节之后的部分（去尾 NUL）
  let info_end = if header_size < head.length().to_int64() {
    header_size
  } else {
    head.length().to_int64()
  }
  let info_len = (if info_end > 24L { info_end - 24L } else { 0L }).to_int()
  match cf_text(head, at=24, len=info_len) {
    Some(text) => tags.push({ key: "comment", value: text, })
    None => ()
  }
  // 精确采样数：数据长度已知、闭合、每帧字节确定且整除
  let unknown = 0xFFFFFFFFL
  let mut samples = None
  let mut duration = None
  let mut bitrate = None
  if data_size != unknown &&
    header_size + data_size <= size &&
    bits is Some(b) &&
    b > 0 {
    let frame_bytes = b.to_int64() * channels / 8L
    if frame_bytes > 0L &&
      b.to_int64() * channels % 8L == 0L &&
      data_size % frame_bytes == 0L {
      samples = Some(data_size / frame_bytes)
      duration = cf_dur(data_size / frame_bytes, timescale=rate)
      bitrate = Some(rate * frame_bytes * 8L)
    }
  }
  let track = cf_audio(
    id=1,
    codec~,
    codec_id=Some(encoding.to_string()),
    sample_rate=cf_i32(rate),
    channels=cf_i32(channels),
    bit_depth=bits,
    samples~,
    duration~,
    bitrate~,
  )
  Report::{
    container: Au,
    file_size: size,
    duration,
    bitrate,
    tags,
    tracks: [Audio(track)],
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

// ---------- IVF（DKIF） ----------

///|
fn ivf_codec(fourcc : String) -> String? {
  match fourcc {
    "VP80" => Some("vp8")
    "VP90" => Some("vp9")
    "AV01" => Some("av1")
    _ => None
  }
}

///|
fn ivf_make_report(head : Bytes, size : Int64) -> Report {
  if head.length() < 32 || !has_bytes(head, at=0, b"DKIF") {
    return cf_empty_report(container=Ivf, file_size=size)
  }
  let version = cf_le16(head, at=4)
  let hdr_len = cf_le16(head, at=6)
  let fourcc = cf_fourcc(head, at=8)
  let width = cf_le16(head, at=12)
  let height = cf_le16(head, at=14)
  let rate = cf_le32(head, at=16)
  let scale = cf_le32(head, at=20)
  let num_frames = cf_le32(head, at=24)
  if version != 0 || hdr_len < 32 || width == 0 || height == 0 {
    return cf_empty_report(container=Ivf, file_size=size)
  }
  let codec = match ivf_codec(fourcc) {
    Some(c) => c
    None => return cf_empty_report(container=Ivf, file_size=size)
  }
  // 帧数已知且文件不只是空壳头：精确时长 = num_frames × scale / rate（先核乘法不溢出 Int64）
  let duration = if num_frames > 0L &&
    size > 32L &&
    scale > 0L &&
    num_frames <= 9223372036854775807L / scale {
    cf_dur(num_frames * scale, timescale=rate)
  } else {
    None
  }
  // 轨码率：单视频轨、无音频 → 四舍五入((文件大小 − 32 字节头) × 8 ÷ 时长)；时长未知或文件只有头时不给。
  // 分两步先比后加防溢出：载荷 × 8，再 × 时基（timescale = rate），最后 ÷ ticks（num_frames × scale）
  let bitrate = match duration {
    None => None
    Some(d) => {
      let payload = size - 32L
      let int64_max = 9223372036854775807L
      if d.units > 0L &&
        d.timescale > 0L &&
        payload > 0L &&
        payload <= int64_max / 8L &&
        payload * 8L <= int64_max / d.timescale {
        let numer = payload * 8L * d.timescale
        let denom = d.units
        let q = numer / denom
        let rem = numer - q * denom
        // 四舍五入：余数 × 2 与分母比较（rem < denom ≤ Int64 上限，× 2 不溢出）
        Some(if rem * 2L >= denom { q + 1L } else { q })
      } else {
        None
      }
    }
  }
  let track = cf_video(
    id=1,
    codec~,
    codec_id=Some(fourcc),
    width~,
    height~,
    frame_rate=cf_rate(rate, den=scale),
    bitrate~,
    duration~,
  )
  Report::{
    container: Ivf,
    file_size: size,
    duration,
    bitrate: None,
    tags: [],
    tracks: [Video(track)],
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

// ---------- DPX（SMPTE 268M） ----------

///|
/// DPX 大端魔数 SDPX / 小端 XPDS；图像信息节固定 @768。字段字节序随魔数。
async fn dpx_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  let big = has_bytes(head, at=0, b"SDPX")
  if !big && !has_bytes(head, at=0, b"XPDS") {
    return cf_empty_report(container=Dpx, file_size=size)
  }
  // 头窗读 ≤ 2048 字节（图像信息 @768 起几十字节 + 文本字段都在前 800 字节内）
  let hdr = riff_read(r, head, 0, 2048, budget)
  if hdr.length() < 806 {
    return cf_empty_report(container=Dpx, file_size=size)
  }
  let elements = if big { cf_be16(hdr, at=770) } else { cf_le16(hdr, at=770) }
  let width = if big { cf_be32(hdr, at=772) } else { cf_le32(hdr, at=772) }
  let height = if big { cf_be32(hdr, at=776) } else { cf_le32(hdr, at=776) }
  if elements < 1 ||
    width <= 0L ||
    height <= 0L ||
    width > 2147483647L ||
    height > 2147483647L {
    return cf_empty_report(container=Dpx, file_size=size)
  }
  // 首元素 @780：data_sign u8、low byte u8、bit_depth u16（@782）；只认 1 / 8 / 10 / 12 / 16 / 32 / 64
  let depth = if big { cf_be16(hdr, at=782) } else { cf_le16(hdr, at=782) }
  let depth_ok = depth == 1 ||
    depth == 8 ||
    depth == 10 ||
    depth == 12 ||
    depth == 16 ||
    depth == 32 ||
    depth == 64
  if !depth_ok {
    return cf_empty_report(container=Dpx, file_size=size)
  }
  let track = cf_video(
    id=1,
    codec="dpx",
    codec_id=Some(if big { "SDPX" } else { "XPDS" }),
    width=width.to_int(),
    height=height.to_int(),
    bit_depth=Some(depth),
  )
  let tags : Array[Tag] = []
  // 文本字段（ASCII、NUL 填充）：文件名 @36/100、创建日期 @136/24、创建时间 @160/24、项目 @184/200、版权 @384/200、创建者 @584/100
  let fields : Array[(String, Int32, Int32)] = [
    ("file_name", 36, 100),
    ("creation_date", 136, 24),
    ("creation_time", 160, 24),
    ("project", 184, 200),
    ("copyright", 384, 200),
    ("creator", 584, 100),
  ]
  for (key, at, len) in fields {
    match cf_text(hdr, at~, len~) {
      Some(text) => tags.push({ key, value: text, })
      None => ()
    }
  }
  Report::{
    container: Dpx,
    file_size: size,
    duration: None,
    bitrate: None,
    tags,
    tracks: [Video(track)],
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
