///|
// container_facts.mbt — 定长头 / 页 / 对象封装各族解析器共用的私有助手（包内可见，不导出）：
// 小端读数、去尾 NUL 的文本、最小轨事实构造（字段全量构造，不依赖可变性）、精确时长 / 分数（不精确就 None）。
// 所有族解析器只从已读头窗与有界 `riff_read` 窗口取字节，载荷区一律不读。

///|
fn cf_le16(b : Bytes, at~ : Int32) -> Int32 {
  (byte_at(b, at~) & 0xFF) | ((byte_at(b, at=at + 1) & 0xFF) << 8)
}

///|
fn cf_le24(b : Bytes, at~ : Int32) -> Int32 {
  (byte_at(b, at~) & 0xFF) |
  ((byte_at(b, at=at + 1) & 0xFF) << 8) |
  ((byte_at(b, at=at + 2) & 0xFF) << 16)
}

///|
/// 4 字节小端，用 Int64 装不溢出
fn cf_le32(b : Bytes, at~ : Int32) -> Int64 {
  (byte_at(b, at~) & 0xFF).to_int64() |
  ((byte_at(b, at=at + 1) & 0xFF).to_int64() << 8) |
  ((byte_at(b, at=at + 2) & 0xFF).to_int64() << 16) |
  ((byte_at(b, at=at + 3) & 0xFF).to_int64() << 24)
}

///|
/// 4 字节大端，用 Int64 装不溢出
fn cf_be32(b : Bytes, at~ : Int32) -> Int64 {
  ((byte_at(b, at~) & 0xFF).to_int64() << 24) |
  ((byte_at(b, at=at + 1) & 0xFF).to_int64() << 16) |
  ((byte_at(b, at=at + 2) & 0xFF).to_int64() << 8) |
  (byte_at(b, at=at + 3) & 0xFF).to_int64()
}

///|
/// 2 字节大端
fn cf_be16(b : Bytes, at~ : Int32) -> Int32 {
  ((byte_at(b, at~) & 0xFF) << 8) | (byte_at(b, at=at + 1) & 0xFF)
}

///|
/// `data[at..at+len)` 当 UTF-8 文本（去尾 NUL 与空白；含 NUL 或控制字符 → 整段不采信）
fn cf_text(data : Bytes, at~ : Int32, len~ : Int32) -> String? {
  if len <= 0 || at < 0 || at + len > data.length() {
    return None
  }
  let mut end = at + len
  while end > at &&
        (byte_at(data, at=end - 1) == 0 || byte_at(data, at=end - 1) == 0x20) {
    end -= 1
  }
  if end == at {
    return None
  }
  for i = at; i < end; i = i + 1 {
    let c = byte_at(data, at=i)
    if c < 0x20 || c == 0x7F {
      return None
    }
  }
  Some(@utf8.decode_lossy(data[at:end]))
}

///|
/// 四字符码（原样 4 字节按 Latin-1 逐字节转字符；越界字节按 0）
fn cf_fourcc(b : Bytes, at~ : Int32) -> String {
  let mut s = ""
  for i = at; i < at + 4; i = i + 1 {
    let c = byte_at(b, at=i) & 0xFF
    s = s + c.unsafe_to_char().to_string()
  }
  s
}

///|
/// Int64 → Int32 窄化（超出 Int32 范围 → None，不饱和）
fn cf_i32(v : Int64) -> Int32? {
  if v < 0L || v > 2147483647L {
    None
  } else {
    Some(v.to_int())
  }
}

///|
/// 精确时长：units 非负、timescale 为正，否则 None
fn cf_dur(units : Int64, timescale~ : Int64) -> Duration? {
  if units < 0L {
    None
  } else {
    Duration::make(units~, timescale~)
  }
}

///|
/// 精确帧率：num、den 为正，否则 None
fn cf_rate(num : Int64, den~ : Int64) -> Rational? {
  if num <= 0L || den <= 0L {
    None
  } else {
    Rational::make(num~, den~)
  }
}

///|
/// 1 的个数（声道掩码计数）
fn cf_popcount(v : Int32) -> Int32 {
  let mut n = 0
  let mut x = v
  while x != 0 {
    n += x & 1
    x = x >> 1
  }
  n
}

///|
/// 视频轨（全字段构造；没给的事实一律 None）
fn cf_video(
  id~ : Int32,
  codec~ : String,
  codec_id~ : String? = None,
  width~ : Int32,
  height~ : Int32,
  frame_rate~ : Rational? = None,
  bitrate~ : Int64? = None,
  duration~ : Duration? = None,
  bit_depth~ : Int32? = None,
  chroma_subsampling~ : ChromaFormat? = None,
  color~ : ColorInfo? = None,
  rotation~ : Int32? = None,
  interlaced~ : Bool? = None,
  title~ : String? = None,
  language~ : String? = None,
) -> VideoTrack {
  {
    id,
    codec: Some(codec),
    codec_id,
    title,
    language,
    duration,
    playback_duration: duration,
    bitrate,
    width,
    height,
    frame_rate,
    bit_depth,
    chroma_subsampling,
    color,
    static_hdr: None,
    rotation,
    interlaced,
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
  }
}

///|
/// 音频轨（全字段构造；没给的事实一律 None）
fn cf_audio(
  id~ : Int32,
  codec~ : String,
  codec_id~ : String? = None,
  sample_rate~ : Int32? = None,
  channels~ : Int32? = None,
  bit_depth~ : Int32? = None,
  samples~ : Int64? = None,
  duration~ : Duration? = None,
  bitrate~ : Int64? = None,
  title~ : String? = None,
  language~ : String? = None,
) -> AudioTrack {
  {
    id,
    codec: Some(codec),
    codec_id,
    title,
    language,
    duration,
    playback_duration: duration,
    bitrate,
    channels,
    sample_rate,
    bit_depth,
    samples,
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
  }
}

///|
/// 字幕轨（全字段构造）
fn cf_subtitle(
  id~ : Int32,
  codec~ : String,
  codec_id~ : String? = None,
  language~ : String? = None,
  title~ : String? = None,
) -> SubtitleTrack {
  {
    id,
    codec: Some(codec),
    codec_id,
    title,
    language,
    duration: None,
    playback_duration: None,
    bitrate: None,
    created: None,
    modified: None,
  }
}

///|
/// 色度采样格式下标（ISO 13818-2 / 14496-10 口径：0 单色、1 4:2:0、2 4:2:2、3 4:4:4）
fn cf_chroma(c : Int32) -> ChromaFormat? {
  match c {
    0 => Some(ChromaFormat::Monochrome)
    1 => Some(ChromaFormat::Yuv420)
    2 => Some(ChromaFormat::Yuv422)
    3 => Some(ChromaFormat::Yuv444)
    _ => None
  }
}

///|
fn cf_color(
  primaries~ : Int32?,
  transfer~ : Int32?,
  matrix~ : Int32?,
  full_range~ : Bool?,
) -> ColorInfo {
  { primaries, transfer, matrix, full_range, }
}

///|
/// 空报告（容器只识别、轨道表不伪造）
fn cf_empty_report(
  container~ : Container,
  file_size~ : Int64,
  tags~ : Array[Tag] = [],
) -> Report {
  Report::{
    container,
    file_size,
    duration: None,
    bitrate: None,
    tags,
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
