// adts.mbt — AAC 的 ADTS 流帧头解析与有界帧链（同步纯函数）。
//
// 只读元数据不解码：probe 层在音频起点读一个 ADTS 固定头（7 字节），有保护（protection_absent = 0）且多块时再读
// 2 × (块数 − 1) 字节的 raw_data_block 位置表、再读 2 字节头部 CRC（有保护时）；之后按帧长跳读后续帧头
// （上限 adts_chain_max_frames 帧、adts_chain_max_bytes 字节），核参数一致。raw_data_block 载荷、PCE 一律不读、不扫。
// 结构口径（按确定的布局）：帧 = 7 字节固定头 → 位置表（只有有保护的多块才有）→ 头部 CRC（有保护时）
// → 各块数据、各块后面跟自己的 2 字节 CRC（只有有保护的多块才有）；单块保护只有头部 CRC，不重复扣块后 CRC。
// 无保护（protection_absent = 1）的帧没有位置表，多块也只是顺序拼在一起。位置表相对首个原始块起点：第一块之前、
// 相邻两块之间、最后一块到数据区尾都要装得下 1 字节数据 + 2 字节校验。声明头区（7 + 表 + CRC）比帧长大时不认，
// 也不读位置表 / CRC。CRC 值本身不校验（离线无法核实覆盖范围与算法口径，标「未验校验值」，不按自创校验拒真文件）。
// 时长 / 码率只在「帧链完整」时给：从音频起点按帧长跳读，每一帧头都有效且 profile / 采样率 / 声道 / ID 位与首帧
// 一致，最后一帧正好结束在有效音频区间的末尾（去掉 ID3v2 / ID3v1 之后），且没碰上限——采样数 = Σ 块数 × 1024
// （MAIN / LC；SSR 的每块采样数依据未核实，不给）。截断、尾部不明、参数变化、超上限都不猜，不按一帧外推。
// AAC 编码器的 priming 在 ADTS 里没有信令，播放时长留空。
// ID3v2 前缀后接 ADTS 的文件，嗅探只能看到 ID3（归 MPEG 音频），由 probe 层在音频起点识别出 ADTS 形状后
// 改按 ADTS 容器报告（见 mp3_walk）。codec_id 只放容器里的原始标识，ADTS 没有字符串标识，留空。

///|
/// 帧长上限（含头）：超过的不当帧头。
let adts_frame_len_cap : Int32 = 8192

///|
/// ADTS 固定头长度。
let adts_header_len : Int32 = 7

///|
/// MAIN / LC 每个 raw_data_block 的采样数。
let adts_samples_per_block : Int64 = 1024L

///|
/// 帧链最多走的帧数：很小的明确上限，走满还没铺满区间就不给时长。
let adts_chain_max_frames : Int64 = 64L

///|
/// 帧链读帧头的字节上限（每帧最多 7 + 2 + 6 = 15）：走满就不给时长。
let adts_chain_max_bytes : Int64 = 960L

///|
/// 采样率索引表（ISO/IEC 13818-7）：0..12，13..15 保留。
let adts_sample_rates : Array[Int64] = [
  96000L, 88200L, 64000L, 48000L, 44100L, 32000L, 24000L, 22050L, 16000L, 12000L,
  11025L, 8000L, 7350L,
]

///|
/// 一个通过结构校验的 ADTS 帧头（私有结构，不进报告接口）。`b` 里必须带齐：固定头、CRC 字段（有保护时）、
/// 位置表（有保护且多块时）。
priv struct AdtsInfo {
  /// AAC profile 字段：0 Main、1 LC、2 SSR（3 保留，不认）。
  profile : Int32
  /// 采样率，Hz。
  sample_rate : Int64
  /// 声道数：channel_configuration 1..6 同值、7 = 8；0 表示 PCE 在码流里，不读，未知。
  channels : Int32?
  /// 帧长（含头），字节。
  frame_len : Int64
  /// 帧里的 raw_data_block 数（字段 + 1，1..4）。
  blocks : Int32
  /// ID 位：false = MPEG-4，true = MPEG-2。
  mpeg2 : Bool
}

///|
/// 走过的帧链（私有结构，不进报告接口）。
priv struct AdtsChain {
  /// 走过且一致的帧数（≥ 2 算证出音轨）。
  frames : Int64
  /// Σ 块数 × 每块采样数；SSR 等依据未核实的 profile 为 0（不能给时长）。
  samples : Int64
  /// Σ 帧长（链完整时 = 有效音频区间）。
  bytes : Int64
  /// 链完整：最后一帧正好结束在有效区间末尾，中途没断、没碰上限——只有这时才给时长 / 码率。
  complete : Bool
}

///|
/// ADTS 遍历收集的事实（私有结构，不进报告接口）。
priv struct AdtsLayout {
  mut first : AdtsInfo?
  /// 完整一致的帧链（≥ 2 帧且铺满区间）；两帧一致的口径由链满足。
  mut chain : AdtsChain?
  tags : Array[Tag]
}

///|
fn adts_layout_default() -> AdtsLayout {
  { first: None, chain: None, tags: [], }
}

///|
/// ADTS 形状：12 位同步字全 1、层位 00（层位非 00 的是 MPEG 音频帧）。
fn adts_is_shape(b : Bytes) -> Bool {
  b.length() >= 2 && b[0] == b'\xFF' && (b[1].to_int() & 0xF6) == 0xF0
}

///|
/// 固定头 7 字节里的形状：是否带头部 CRC、块数——形状不对返回 None。
fn adts_header_shape(h7 : Bytes) -> (Bool, Int32)? {
  if h7.length() < adts_header_len || !adts_is_shape(h7) {
    return None
  }
  let has_crc = (h7[1].to_int() & 1) == 0
  let blocks = (h7[6].to_int() & 3) + 1
  Some((has_crc, blocks))
}

///|
/// 头区长度：7 字节固定头 + 位置表 2 × (块数 − 1)（只在有保护且多块时）+ 头部 CRC 2（有保护时）。
/// 位置表在头部 CRC 之前。无保护：没有位置表。
fn adts_header_region(has_crc~ : Bool, blocks~ : Int32) -> Int32 {
  let table = if has_crc && blocks > 1 { 2 * (blocks - 1) } else { 0 }
  adts_header_len + table + (if has_crc { 2 } else { 0 })
}

///|
/// 固定头 7 字节里能读出的帧长（未经任何校验）：probe 层据此在继续读位置表 / CRC 之前先核「声明头区 ≤ 帧长」。
fn adts_header_frame_len(h7 : Bytes) -> Int32? {
  if h7.length() < adts_header_len {
    return None
  }
  let b3 = h7[3].to_int()
  Some(((b3 & 3) << 11) | (h7[4].to_int() << 3) | ((h7[5].to_int() >> 5) & 7))
}

///|
/// 解析 ADTS 帧头：`b` 是已读到的头区（固定头 7 + 位置表〔有保护且多块〕+ 头部 CRC 2〔有保护〕），`avail` 是
/// 有效音频剩余。核：同步字、层位 00、profile ≠ 3、采样率索引 ≤ 12、帧长 ≤ cap 且 ≤ `avail`、帧长装得下头区、
/// 数据区装得下每块（单块或无保护：每块 ≥ 1 字节数据；保护多块：每块 ≥ 1 字节数据 + 2 字节块后 CRC）、
/// 位置表相对首个原始块起点：第一块 ≥ 3、相邻间距 ≥ 3、最后一块到数据区尾 ≥ 3、严格递增。
/// 带保护时 CRC 值不校验（只核结构）。
fn adts_parse_header(b : Bytes, avail~ : Int64) -> AdtsInfo? {
  if !adts_is_shape(b) || b.length() < adts_header_len {
    return None
  }
  let b1 = b[1].to_int()
  let layer = (b1 >> 1) & 3
  if layer != 0 {
    return None
  }
  let has_crc = (b1 & 1) == 0
  let b2 = b[2].to_int()
  let profile = (b2 >> 6) & 3
  let sf_idx = (b2 >> 2) & 0xF
  let ch_cfg = ((b2 & 1) << 2) | ((b[3].to_int() >> 6) & 3)
  if profile == 3 || sf_idx >= adts_sample_rates.length() {
    return None
  }
  let b3 = b[3].to_int()
  let frame_len = ((b3 & 3) << 11) |
    (b[4].to_int() << 3) |
    ((b[5].to_int() >> 5) & 7)
  if frame_len > adts_frame_len_cap || frame_len.to_int64() > avail {
    return None
  }
  let blocks = (b[6].to_int() & 3) + 1
  let header_region = adts_header_region(has_crc~, blocks~)
  // 声明头区比帧长大：不认，也不再去读位置表 / CRC（probe 层已按帧长先核过）
  if frame_len < header_region || b.length() < header_region {
    return None
  }
  let data_area = (frame_len - header_region).to_int64()
  // 单块（有无保护）和无保护多块：每块 ≥ 1 字节数据；保护多块：每块 ≥ 1 字节数据 + 2 字节块后 CRC
  let per_block = if has_crc && blocks > 1 { 3L } else { 1L }
  if data_area < blocks.to_int64() * per_block {
    return None
  }
  if has_crc && blocks > 1 {
    // 位置表相对首个原始块起点：块 i 的起点；第一块之前要装得下块 0 的数据 + CRC，
    // 相邻两块之间同样，最后一块到数据区尾也要
    let mut prev : Int64 = 0L
    for i in 0..<(blocks - 1) {
      let at = adts_header_len + 2 * i
      let p = ((b[at].to_int() << 8) | b[at + 1].to_int()).to_int64()
      if p - prev < 3L || data_area - p < 3L {
        return None
      }
      prev = p
    }
  }
  Some({
    profile,
    sample_rate: adts_sample_rates[sf_idx],
    channels: if ch_cfg == 0 {
      None
    } else if ch_cfg == 7 {
      Some(8)
    } else {
      Some(ch_cfg)
    },
    frame_len: frame_len.to_int64(),
    blocks,
    mpeg2: (b1 & 8) != 0,
  })
}

///|
/// 拼报告：一条 AAC 轨（#1）在帧链走过 ≥ 2 帧一致时报（编码 / 采样率 / 声道由此证出）；源时长 / 轨码率只在
/// 链完整且采样数依据可靠（MAIN / LC，块数 × 1024）时给：时长 = Σ 采样 ÷ 采样率，轨码率 = 链字节数 × 8 ÷ 时长。
/// 播放时长留空（priming 无信令）；codec_id 留空（ADTS 没有原始字符串标识，profile 的 MAIN / LC / SSR 是翻译名）。
fn adts_report(
  container~ : Container,
  file_size~ : Int64,
  first : AdtsInfo,
  chain~ : AdtsChain?,
  tags~ : Array[Tag],
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  let mut track_bitrate : Int64? = None
  // 每声道源采样数：帧链完整且采样数依据可靠（MAIN / LC，Σ 块数 × 1024）时给，与源时长同源
  let mut samples : Int64? = None
  match chain {
    Some(c) =>
      if c.frames >= 2L {
        if c.complete && c.samples > 0L {
          samples = Some(c.samples)
          duration = Duration::make(
            units=c.samples,
            timescale=first.sample_rate,
          )
          track_bitrate = iso_bitrate_of(c.bytes, duration)
        }
        tracks.push(
          Track::Audio({
            id: 1,
            codec: Some("aac"),
            codec_id: None,
            title: None,
            language: None,
            duration,
            playback_duration: None,
            bitrate: track_bitrate,
            channels: first.channels,
            sample_rate: Some(first.sample_rate.to_int()),
            bit_depth: None,
            samples,
            created: None,
            modified: None,
            ac3_acmod: None,
            ac3_lfeon: None,
            ac3_bsid: None,
            mp3_version: None,
            mp3_layer: None,
            aac_profile: Some(first.profile),
            samples_per_frame: Some(adts_samples_per_block.to_int()),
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
      }
    None => ()
  }
  Report::{
    container,
    file_size,
    duration,
    bitrate: iso_total_bitrate(file_size, duration, tracks),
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
