// flac.mbt — 原生 FLAC 元数据解析。
//
// 纯同步函数：输入是 probe 层按需读来的 METADATA_BLOCK 头和有界的块体，输出是 FlacLayout（私有），
// 最后由 flac_report 拼成公开的 Report。只读 STREAMINFO（固定 34 字节）和 VORBIS_COMMENT（读量上限
// flac_comment_cap）两种块体；PADDING / APPLICATION / SEEKTABLE / CUESHEET / PICTURE 和保留类型只按
// 头里的长度跳过、不读体；音频帧在最后一个元数据块之后，一律不读。
// 所有读取都以窗口长度为界；首块不是 STREAMINFO、长度不是 34、块长超出文件、坏标签一律按缺值处理
// （没有轨 / 丢条目 / 停下），不抛错、不 panic；重复的 STREAMINFO / VORBIS_COMMENT 只认第一个。

///|
/// STREAMINFO 的固定长度。
let flac_streaminfo_len : Int32 = 34

///|
/// VORBIS_COMMENT 块的读量上限：超出部分不读，条目按已读部分解析。
let flac_comment_cap : Int32 = 1048576

///|
/// 单个文件最多遍历的元数据块数：超出部分不读、不解析。
let flac_max_blocks : Int32 = 4096

///|
/// 单个文件最多收集的标签数（vendor 算一条）：超出部分不收。
let flac_max_tags : Int32 = 256

///|
/// 单个标签键的字符数上限：超出部分不收。
let flac_key_cap : Int32 = 256

///|
/// 单个标签值的字符数上限（与 WAV 同）：超出部分不收。
let flac_tag_value_cap : Int32 = 4096

///|
/// 从 STREAMINFO 读到的流事实（私有结构，不进报告接口）。
priv struct FlacStreamInfo {
  /// 采样率，Hz；0 是「未知」。
  sample_rate : Int32
  /// 声道数，1..8。
  channels : Int32
  /// 位深，位，1..32。
  bits : Int32
  /// 总采样数（36 位，每声道）；0 是「未知」。
  total_samples : Int64
}

///|
/// 遍历一个 FLAC 的元数据块时收集到的事实（私有结构，不进报告接口）。
priv struct FlacLayout {
  /// 首块 STREAMINFO 的事实；首块不是它、长度不是 34 或截断就是 None。
  mut streaminfo : FlacStreamInfo?
  /// 第一个 VORBIS_COMMENT 已处理（后面的重复块不读）。
  mut comment_seen : Bool
  /// 标签，按文件里的顺序；vendor 是第一条（键 `vendor`）。
  tags : Array[Tag]
  /// 已遍历的元数据块数。
  mut blocks : Int32
  /// 音频帧区起点（末块之后；-1 = 末块没读到 / 末块声明长度越过文件尾）。FLAC 的填充也是元数据块，
  /// 末块之后的字节全部是音频帧，这个位置到文件尾的字节数就是音频载荷大小。
  mut audio_start : Int64
}

///|
fn flac_layout_default() -> FlacLayout {
  {
    streaminfo: None,
    comment_seen: false,
    tags: [],
    blocks: 0,
    audio_start: -1L,
  }
}

///|
/// 元数据块头：返回 (末块标记, 类型, 24 位长度)。头不足 4 字节返回 None。
fn flac_block_header(hdr : Bytes) -> (Bool, Int32, Int64)? {
  if hdr.length() < 4 {
    return None
  }
  let flags = iso_byte(hdr, 0)
  Some(((flags & 0x80) != 0, flags & 0x7F, iso_uint(hdr, 1, 3)))
}

///|
/// STREAMINFO 的 34 字节位域（大端）：偏移 10 起 20 位采样率、3 位「声道 − 1」、5 位「位深 − 1」、
/// 36 位总采样数；MD5 不读。不足 34 字节返回 None。
fn flac_parse_streaminfo(body : Bytes) -> FlacStreamInfo? {
  if body.length() < flac_streaminfo_len {
    return None
  }
  let b12 = iso_byte(body, 12)
  let b13 = iso_byte(body, 13)
  let rate = (iso_byte(body, 10) << 12) | (iso_byte(body, 11) << 4) | (b12 >> 4)
  let channels = ((b12 >> 1) & 7) + 1
  let bits = (((b12 & 1) << 4) | (b13 >> 4)) + 1
  // 36 位：高 4 位在 b13 的低位，低 32 位在 14..17
  let total = ((b13 & 0xF).to_int64() << 32) | iso_uint(body, 14, 4)
  Some({ sample_rate: rate, channels, bits, total_samples: total, })
}

///|
/// 收一条标签：空值不收，总数超上限不收。
fn flac_push_tag(tags : Array[Tag], key~ : String, value~ : String) -> Unit {
  if value != "" && tags.length() < flac_max_tags {
    tags.push({ key, value, })
  }
}

///|
/// Vorbis Comment 的一条 `KEY=value`：键取第一个 `=` 之前的原文（控制字符换 "?"），值在之后；
/// 没有 `=`、键或值为空都丢；塞在注释里的图片（`METADATA_BLOCK_PICTURE`，不分大小写）不收——
/// 它是 base64 图片不是文本标签。任何内容只当文本，不解析、不跟随链接。
fn flac_parse_entry(entry : BytesView, tags : Array[Tag]) -> Unit {
  let mut eq = -1
  let mut i = 0
  while i < entry.length() {
    match entry.get(i) {
      Some(b'=') => {
        eq = i
        i = entry.length()
      }
      _ => i = i + 1
    }
  }
  if eq < 0 {
    return
  }
  let key = wav_text(entry[:eq], max=flac_key_cap)
  let value = wav_text(entry[eq + 1:entry.length()], max=flac_tag_value_cap)
  // 空键（`=` 前没有名字）与封面块不进标签：前者不是有效键，后者体是二进制
  if key == "" || key.to_lower() == "metadata_block_picture" {
    return
  }
  flac_push_tag(tags, key~, value~)
}

///|
/// VORBIS_COMMENT 块体（已按上限读过）：小端 vendor 长度 + vendor，小端条目数，每条「小端长度 +
/// KEY=value」。vendor 非空收成键 `vendor`；条目按顺序收、同一个键多次出现都保留；
/// 条目数不可信时按体长有界（每条至少占 4 字节）；长度字段越界或条目超出已读体就停。
fn flac_parse_comment(body : Bytes, tags : Array[Tag]) -> Unit {
  let blen = body.length().to_int64()
  let vendor_len = wav_u32(body, at=0, be=false)
  if vendor_len < 0L {
    return
  }
  let vendor_end = 4L + vendor_len
  if vendor_end > blen {
    // vendor 自己就超出已读体：按已读部分收，后面的条目没法读
    flac_push_tag(
      tags,
      key="vendor",
      value=wav_text(body[4:body.length()], max=flac_tag_value_cap),
    )
    return
  }
  flac_push_tag(
    tags,
    key="vendor",
    value=wav_text(body[4:vendor_end.to_int()], max=flac_tag_value_cap),
  )
  let count = wav_u32(body, at=vendor_end.to_int(), be=false)
  if count < 0L {
    return
  }
  let mut pos = vendor_end.to_int() + 4
  let mut n = 0L
  // 循环三个上限：声明条目数、已读体长（每条至少 4 字节长度）、标签总数
  while n < count && pos + 4 <= body.length() && tags.length() < flac_max_tags {
    let len = wav_u32(body, at=pos, be=false)
    if len < 0L {
      return
    }
    let start = pos + 4
    let end64 = start.to_int64() + len
    if end64 > blen {
      // 条目超出已读体（块截断或长度造假）：丢，停
      return
    }
    let end = end64.to_int()
    flac_parse_entry(body[start:end], tags)
    pos = end
    n = n + 1
  }
}

///|
/// 音频帧区字节数：末块之后到文件尾（末块起点有效且不越过文件尾才有；否则 None）。
fn flac_audio_bytes(file_size : Int64, layout : FlacLayout) -> Int64? {
  if layout.audio_start < 0L || layout.audio_start > file_size {
    return None
  }
  Some(file_size - layout.audio_start)
}

///|
/// 把一个元数据块交给布局：`typ` 0 只在首块、长度恰 34 且体读满时生效；`typ` 4 只认第一个；
/// 其余类型不看体。末块标记只由遍历层用来停，这里不需要。
fn flac_feed(
  layout : FlacLayout,
  typ~ : Int32,
  len~ : Int64,
  body : Bytes?,
) -> Unit {
  match typ {
    0 =>
      if layout.blocks == 0 && len == flac_streaminfo_len.to_int64() {
        match body {
          Some(b) =>
            match flac_parse_streaminfo(b) {
              Some(si) => layout.streaminfo = Some(si)
              None => ()
            }
          None => ()
        }
      }
    4 =>
      if !layout.comment_seen {
        layout.comment_seen = true
        match body {
          Some(b) => flac_parse_comment(b, layout.tags)
          None => ()
        }
      }
    _ => ()
  }
}

///|
/// 拼报告：一个 FLAC 一条音频轨（#1）。时长是总采样数 ÷ 采样率——FLAC 的 Duration 单位就是采样数；
/// 总采样数为 0（未知）或采样率为 0 时留空，不按文件大小猜。没有编辑表，播放时长等于源时长。
/// 轨码率：音频帧区（末块之后到文件尾，FLAC 的填充也是元数据块，末块后全是音频帧）字节 × 8 ÷ 时长；
/// 末块声明长度越过文件尾（截断）→ 留空。总码率沿用 ISO / WAV 的口径（整个文件 × 8 ÷ 时长）。
/// 没读到 STREAMINFO 就没有轨，标签照收。
fn flac_report(
  container~ : Container,
  file_size~ : Int64,
  layout : FlacLayout,
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  match layout.streaminfo {
    Some(si) => {
      let sample_rate : Int32? = if si.sample_rate > 0 {
        Some(si.sample_rate)
      } else {
        None
      }
      match sample_rate {
        Some(rate) =>
          if si.total_samples > 0L {
            duration = Duration::make(
              units=si.total_samples,
              timescale=rate.to_int64(),
            )
          }
        None => ()
      }
      // 每声道源采样数 = STREAMINFO 的 total_samples，与源时长同守卫（采样率有效且 total > 0；0 = 未知留空）；不乘声道
      let samples = match sample_rate {
        Some(_) if si.total_samples > 0L => Some(si.total_samples)
        _ => None
      }
      tracks.push(
        Track::Audio({
          id: 1,
          codec: Some("flac"),
          codec_id: None,
          title: None,
          language: None,
          duration,
          playback_duration: duration,
          // 码率：音频帧区（末块之后到文件尾）字节 × 8 ÷ 时长（iso_bitrate_of 口径；末块越界 / 时长缺 → None）
          bitrate: match flac_audio_bytes(file_size, layout) {
            None => None
            Some(bytes) => iso_bitrate_of(bytes, duration)
          },
          channels: Some(si.channels),
          sample_rate,
          bit_depth: Some(si.bits),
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
          // 1.3：音频帧区字节（末块之后到文件尾；与码率同一来源）
          stream_size: flac_audio_bytes(file_size, layout),
          aac_object_type: None,
          sbr: None,
          // 帧长是否逐帧恒定本库未读（只走块结构不读帧头序列）→ 不判
          bitrate_mode: None,
          encoder: None,
          ac3_service_kind: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    }
    None => ()
  }
  Report::{
    container,
    file_size,
    duration,
    bitrate: iso_total_bitrate(file_size, duration, tracks),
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
