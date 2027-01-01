// mp3.mbt — MPEG 音频（MP3 / MP2 / MP1）帧头与 VBR 索引（Xing / Info / VBRI）的解析，同步纯函数。
//
// 只读元数据不解码：probe 层在音频起点读 4 字节帧头核验，读首帧里最多 mp3_index_window 字节的索引窗口，
// 核第二帧头一致，再读 ID3v1 尾标；音频载荷不解码、不读帧体。时长由索引证出的帧数 × 每帧采样数 ÷ 采样率给出；
// 没有索引时走有界帧链（probe 层：每帧只读 4 字节帧头、按帧长跳，帧数 / 读量封顶）：链正好收完音频区间（去掉已证标签）才给
// 帧数 × 每帧采样 → 时长 / 采样数；全部帧同一码率索引（严格 CBR 互证）→ 码率 = 帧头声明值，否则实测字节 × 8 ÷ 时长；
// 链收不到区间末尾（尾部垃圾 / 坏头 / 截断 / 碰上限）一律留空。码率：索引给了字节数就算（字节数 × 8 ÷ 时长）。
// 保留值（版本 / 层 / 码率索引 0、15 / 采样率索引 3 / emphasis 10）、帧长越界、第二帧不一致且无索引
// 的「随机同步字」都不认轨。Xing（VBR）/ Info（CBR 带）/ VBRI 只在 Layer III、帧数和字节数都与音频区间
// 相容时采信（mp3_index_trusted）：字节数不能超过去掉 ID3 后的音频区间，帧数 × 最小帧长必须装得进区间，
// 给了字节数时帧数与字节数互相也要对得上——矛盾索引不能单独认轨，也不能推时长 / 码率。
// Xing / Info 之后紧跟的 LAME 扩展（LAME / Lavc / Lavf 编码器）给了编码器延迟 / 填充：只在索引采信、扩展整段落在
// 首帧内、编码器前缀已知、延迟 + 填充 < 帧数 × 每帧采样时采信——播放时长 = 源时长 − 延迟 − 填充；源时长、总时长、
// 码率依据都不变（码率按源时长算，延迟 / 填充的字节也在流里）。

///|
/// 帧长上限：超过的不当帧头。
let mp3_frame_len_cap : Int64 = 8192

///|
/// 无索引时的有界帧链上限：最多数这么多帧（每帧只读 4 字节帧头）、帧头读量最多这么多字节；任一到顶 → 链不给
let mp3_chain_max_frames : Int64 = 200000L

///|
let mp3_chain_max_bytes : Int64 = 524288L

///|
/// 首帧索引窗口：4 字节帧头 + 边信息（最多 32）+ Xing（最多 4+4+4+4+100+4）+ 紧跟的 LAME 扩展（120）= 276，
/// 留余量到 320；VBRI（起点 36，18 字节）也在内。实际读量还不超过首帧长度和有效音频区间。
let mp3_index_window : Int32 = 320

///|
/// LAME 扩展里本库用到的字段长度：编码器串 9 + 版本 / 方法 1 + 低通 1 + 峰值 4 + 两路增益 4 + 标志 1 + ABR 1 +
/// 延迟 / 填充 3 = 24（整段扩展 120 字节）。真样本（ffmpeg VBR）里扩展后面的字段会压到第二帧上，
/// 所以只要求这 24 字节落在首帧内。
let mp3_lame_fields_len : Int32 = 24

///|
/// 延迟 / 填充各是 12 位字段。
let mp3_lame_max_trim : Int64 = 4095L

///|
/// 索引帧数上限（约 74 小时 @ 44.1 kHz）。
let mp3_max_index_frames : Int64 = 10000000L

///|
/// 索引字节数上限。
let mp3_max_index_bytes : Int64 = 2147483647L

///|
/// VBRI 在首帧里的固定起点：4 字节帧头 + 32（Fraunhofer 口径；FFmpeg mp3dec.c 按 `4 + 32` 寻址）。
let mp3_vbri_offset : Int32 = 36

///|
/// 一个通过校验的 MPEG 音频帧头。
priv struct Mp3Frame {
  /// 版本：1 = MPEG1，2 = MPEG2，25 = MPEG2.5。
  version : Int32
  /// 层：1 / 2 / 3。
  layer : Int32
  /// 采样率，Hz。
  sample_rate : Int64
  /// 声道数：1 或 2。
  channels : Int32
  /// 每帧每声道采样数。
  samples_per_frame : Int64
  /// 帧长，字节（含填充）。
  frame_len : Int64
  /// 帧头声明的码率（bit/s，按版本 / 层的码率表）。
  bitrate : Int64
}

///|
/// 无索引时的有界帧链结果（私有结构，不进报告接口）：链正好收完音频区间才有。
priv struct Mp3Chain {
  /// 帧数（≥ 2）。
  frames : Int64
  /// 帧字节之和（= 音频区间长度）。
  bytes : Int64
  /// 全部帧同一码率索引（严格 CBR 互证）。
  cbr : Bool
  /// CBR 时的帧头声明码率；非 CBR 为 0。
  bitrate : Int64
}

///|
/// MP3 遍历收集的事实（私有结构，不进报告接口）。
priv struct Mp3Layout {
  /// 首帧帧头（校验通过）。
  mut frame : Mp3Frame?
  /// 第二帧头与首帧版本 / 层一致。
  mut consistent : Bool
  /// 首帧里有可信的 Xing / Info / VBRI 索引。
  mut indexed : Bool
  /// 索引给的帧数 / MPEG 流字节数。
  mut index_frames : Int64
  mut index_bytes : Int64
  /// 索引（Xing / Info）后面有效的 LAME 扩展给的编码器延迟 / 填充（采样数）；只有索引采信了才看它。
  mut trim : (Int64, Int64)?
  /// 1.3：索引是 Info（LAME 约定 = CBR 带）还是 Xing / VBRI（VBR）；索引采信了才有意义
  mut index_is_info : Bool
  /// 1.3：LAME 扩展起点起的编码器串（只采信 LAME / Lavc / Lavf 前缀，到首个非可打印或 NUL 止）；没有 → None
  mut encoder : String?
  /// 标签（ID3v2 帧 + ID3v1 字段）。
  mut tags : Array[Tag]
  /// ID3v2 之后接的是 ADTS（AAC）而不是 MPEG 音频帧：有界帧链的首帧头 + 链，由 probe 层改按 ADTS 报。
  mut adts : AdtsInfo?
  /// ID3v2 之后的音频起点是 ADTS 形状（同步字 + 层位 00）：容器按 ADTS 报，哪怕帧头没过校验（无轨）。
  mut adts_shape : Bool
  mut adts_chain : AdtsChain?
  /// 无索引时的有界帧链（probe 层填）：正好收完音频区间才有。
  mut chain : Mp3Chain?
}

///|
/// 1.4 带索引时的轨码率（对照工具口径，37 份语料 mp3_cbr / mp3_vbr 两类各实证）：Info 索引（LAME 约定的 CBR 带）→ 首帧头声明码率
///（128000，不用索引字节 ÷ 时长的 127997）；Xing / VBRI（VBR）→ **音频帧字节 × 8 ÷ 精确源时长**，音频帧字节 = 索引字节数 − 索引帧本身
///（索引帧是一帧合法的 MPEG 帧，帧长由首帧头算出：mp3_vbr 4942 − 182 = 4760 → 36444）。声明码率 0 / 音频帧字节 ≤ 0 → None
fn mp3_indexed_bitrate(
  layout : Mp3Layout,
  f : Mp3Frame,
  duration : Duration?,
) -> Int64? {
  if layout.index_is_info {
    if f.bitrate > 0L {
      return Some(f.bitrate)
    }
    return None
  }
  let audio_bytes = layout.index_bytes - f.frame_len
  if audio_bytes <= 0L {
    return None
  }
  // 对照工具对 VBR 取四舍五入（4760 × 8 × 44100 ÷ 46080 = 36443.75 → 36444）；iso_bitrate_of 是截断，这里按 (bits × ts × 2 + units) ÷ (units × 2)
  // 自算，乘积上限 audio_bytes ≤ 2^30、timescale ≤ 2^24 时不会溢出；超出退回截断口径
  match duration {
    None => None
    Some(d) =>
      if d.units <= 0L || d.timescale <= 0L {
        None
      } else if audio_bytes <= 1073741824L && d.timescale <= 16777216L {
        Some((audio_bytes * 8L * d.timescale * 2L + d.units) / (d.units * 2L))
      } else {
        iso_bitrate_of(audio_bytes, duration)
      }
  }
}

///|
fn mp3_layout_default() -> Mp3Layout {
  {
    frame: None,
    consistent: false,
    indexed: false,
    index_frames: 0L,
    index_bytes: 0L,
    trim: None,
    index_is_info: false,
    encoder: None,
    tags: [],
    adts: None,
    adts_shape: false,
    adts_chain: None,
    chain: None,
  }
}

///|
/// 码率表（bit/s），下标是帧头的 4 位码率索引；0 = free、15 = 保留，都记 0。
fn mp3_bitrate_table(version~ : Int32, layer~ : Int32) -> Array[Int64] {
  let k = fn(x : Int64) { x * 1000L }
  if version == 1 {
    if layer == 1 {
      [
        0L,
        k(32),
        k(64),
        k(96),
        k(128),
        k(160),
        k(192),
        k(224),
        k(256),
        k(288),
        k(320),
        k(352),
        k(384),
        k(416),
        k(448),
        0L,
      ]
    } else if layer == 2 {
      [
        0L,
        k(32),
        k(48),
        k(56),
        k(64),
        k(80),
        k(96),
        k(112),
        k(128),
        k(160),
        k(192),
        k(224),
        k(256),
        k(320),
        k(384),
        0L,
      ]
    } else {
      [
        0L,
        k(32),
        k(40),
        k(48),
        k(56),
        k(64),
        k(80),
        k(96),
        k(112),
        k(128),
        k(160),
        k(192),
        k(224),
        k(256),
        k(320),
        0L,
      ]
    }
  } else if layer == 1 {
    [
      0L,
      k(32),
      k(48),
      k(56),
      k(64),
      k(80),
      k(96),
      k(112),
      k(128),
      k(144),
      k(160),
      k(176),
      k(192),
      k(224),
      k(256),
      0L,
    ]
  } else {
    [
      0L,
      k(8),
      k(16),
      k(24),
      k(32),
      k(40),
      k(48),
      k(56),
      k(64),
      k(80),
      k(96),
      k(112),
      k(128),
      k(144),
      k(160),
      0L,
    ]
  }
}

///|
/// 采样率表（Hz），下标是帧头的 2 位采样率索引。
fn mp3_sample_rate(version~ : Int32, idx : Int32) -> Int64 {
  match version {
    1 =>
      match idx {
        0 => 44100L
        1 => 48000L
        _ => 32000L
      }
    2 =>
      match idx {
        0 => 22050L
        1 => 24000L
        _ => 16000L
      }
    _ =>
      match idx {
        0 => 11025L
        1 => 12000L
        _ => 8000L
      }
  }
}

///|
/// 每帧每声道采样数：Layer I 384、Layer II 1152、Layer III MPEG1 1152 / 其余 576。
fn mp3_samples_per_frame(version~ : Int32, layer~ : Int32) -> Int64 {
  if layer == 1 {
    384L
  } else if layer == 2 {
    1152L
  } else if version == 1 {
    1152L
  } else {
    576L
  }
}

///|
/// 解析 4 字节 MPEG 音频帧头：同步字 11 位、版本 / 层不是保留值、码率索引 1..14、采样率索引 0..2、
/// emphasis 不是保留值 10，帧长在 (4, mp3_frame_len_cap]。Layer I 帧长 = (12 × 码率 ÷ 采样率 + 填充) × 4，
/// 其余 = 每帧采样数 ÷ 8 × 码率 ÷ 采样率 + 填充。
fn mp3_parse_header(b : Bytes) -> Mp3Frame? {
  if b.length() < 4 {
    return None
  }
  let b1 = iso_byte(b, 1)
  if iso_byte(b, 0) != 0xFF || (b1 & 0xE0) != 0xE0 {
    return None
  }
  let vb = (b1 >> 3) & 3
  let lb = (b1 >> 1) & 3
  let version = match vb {
    3 => 1
    2 => 2
    0 => 25
    _ => return None
  }
  let layer = match lb {
    1 => 3
    2 => 2
    3 => 1
    _ => return None
  }
  let b2 = iso_byte(b, 2)
  let br_idx = (b2 >> 4) & 0xF
  let sr_idx = (b2 >> 2) & 3
  let padding = ((b2 >> 1) & 1).to_int64()
  if br_idx == 0 || br_idx == 15 || sr_idx == 3 {
    return None
  }
  if (iso_byte(b, 3) & 3) == 2 {
    return None
  }
  let bitrate = mp3_bitrate_table(version~, layer~)[br_idx]
  let sample_rate = mp3_sample_rate(version~, sr_idx)
  if bitrate <= 0L || sample_rate <= 0L {
    return None
  }
  let frame_len = if layer == 1 {
    (12L * bitrate / sample_rate + padding) * 4L
  } else {
    mp3_samples_per_frame(version~, layer~) / 8L * bitrate / sample_rate +
    padding
  }
  if frame_len <= 4L || frame_len > mp3_frame_len_cap {
    return None
  }
  let mono = iso_byte(b, 3) >> 6 == 3
  Some({
    version,
    layer,
    sample_rate,
    channels: if mono {
      1
    } else {
      2
    },
    samples_per_frame: mp3_samples_per_frame(version~, layer~),
    frame_len,
    bitrate,
  })
}

///|
/// 边信息长度：MPEG1 立体声 32 / 单声道 17；MPEG2 / 2.5 立体声 17 / 单声道 9。Xing 索引在其后。
fn mp3_side_info_len(f : Mp3Frame) -> Int32 {
  if f.version == 1 {
    if f.channels == 1 {
      17
    } else {
      32
    }
  } else if f.channels == 1 {
    9
  } else {
    17
  }
}

///|
/// Xing / Info 索引：在首帧 `at` 处，标签 + flags + （帧数）+ （字节数）+ （TOC 100 字节）+ （quality 4 字节）。
/// flags 标了的字段必须整段落在窗口里（窗口 = 首帧内的有效音频区），缺一个就不采信；帧数必须给出且在
/// (0, mp3_max_index_frames]；字节数没给返回 −1（调用方只核帧数容量），给了就按值核。
fn mp3_parse_xing(win : Bytes, at~ : Int32) -> (Int64, Int64)? {
  if at < 0 || at + 8 > win.length() {
    return None
  }
  if !(wav_bytes_eq(win, at~, pattern=b"Xing") ||
    wav_bytes_eq(win, at~, pattern=b"Info")) {
    return None
  }
  let flags = iso_uint(win, at + 4, 4)
  // 按 flags 算整段长度：帧 4、字节 4、TOC 100、quality 4
  let mut need = 8
  if (flags & 1L) != 0L {
    need = need + 4
  }
  if (flags & 2L) != 0L {
    need = need + 4
  }
  if (flags & 4L) != 0L {
    need = need + 100
  }
  if (flags & 8L) != 0L {
    need = need + 4
  }
  if at.to_int64() + need.to_int64() > win.length().to_int64() {
    return None
  }
  let mut pos = at + 8
  let mut frames = -1L
  let mut bytes = -1L
  if (flags & 1L) != 0L {
    frames = iso_uint(win, pos, 4)
    pos = pos + 4
  }
  if (flags & 2L) != 0L {
    bytes = iso_uint(win, pos, 4)
  }
  if frames <= 0L || frames > mp3_max_index_frames {
    return None
  }
  if bytes < -1L || bytes > mp3_max_index_bytes {
    return None
  }
  Some((frames, bytes))
}

///|
/// 1.3：LAME 扩展起点（与 mp3_parse_lame 同一偏移算法）起的编码器串：前 4 字节必须是 LAME / Lavc / Lavf 之一，
/// 取满 9 字节到首个 NUL / 非可打印（0x20..0x7E）止；索引起点无效 / 扩展不在窗内 / 前缀未知 → None
fn mp3_lame_encoder(win : Bytes, xing_at~ : Int32) -> String? {
  if xing_at < 0 || xing_at + 8 > win.length() {
    return None
  }
  let flags = iso_uint(win, xing_at + 4, 4)
  let mut need = 8
  if (flags & 1L) != 0L {
    need = need + 4
  }
  if (flags & 2L) != 0L {
    need = need + 4
  }
  if (flags & 4L) != 0L {
    need = need + 100
  }
  if (flags & 8L) != 0L {
    need = need + 4
  }
  let at = xing_at + need
  if at + 9 > win.length() {
    return None
  }
  let known = wav_bytes_eq(win, at~, pattern=b"LAME") ||
    wav_bytes_eq(win, at~, pattern=b"Lavc") ||
    wav_bytes_eq(win, at~, pattern=b"Lavf")
  if !known {
    return None
  }
  // 9 字节内的可打印前缀（与仓库其它文本字段的取法一致：按 UTF-8 解码，这里只会出现 ASCII）
  let mut len = 0
  for i in 0..<9 {
    let c = win[at + i].to_int()
    if c == 0 || c < 0x20 || c > 0x7E {
      break
    }
    len = len + 1
  }
  if len == 0 {
    None
  } else {
    // ASCII 可打印前缀，按仓库既有取法用 @utf8.decode 解码
    Some(@utf8.decode(win[at:at + len].to_owned()[:])) catch {
      _ => None
    }
  }
}

///|
/// Xing / Info 之后紧跟的 LAME 扩展（LAME / Lavc / Lavf 编码器写的 120 字节私有区）里的编码器延迟 / 填充：
/// 位置 = Xing / Info 起点 + 按 flags 算的字段总长；前 4 字节必须是已知编码器前缀（LAME / Lavc / Lavf）；
/// 偏移 0x15 起 3 字节是延迟（12 位）+ 填充（12 位）。只认自洽的：用到的 mp3_lame_fields_len 字节必须落在窗口里
/// （首帧内——真样本里扩展后半会压到第二帧上，那些字段不用，不要求），两个字段都在 12 位范围内、
/// 合计 < 帧数 × 每帧采样（源时长之内）。任一不满足返回 None——不按未知扩展扣时长。
/// 这里只读结构，不校验扩展里其它字段（音乐长度、CRC 等）。
fn mp3_parse_lame(
  win : Bytes,
  xing_at~ : Int32,
  frames~ : Int64,
  samples_per_frame~ : Int64,
) -> (Int64, Int64)? {
  if xing_at < 0 || xing_at + 8 > win.length() {
    return None
  }
  let flags = iso_uint(win, xing_at + 4, 4)
  let mut need = 8
  if (flags & 1L) != 0L {
    need = need + 4
  }
  if (flags & 2L) != 0L {
    need = need + 4
  }
  if (flags & 4L) != 0L {
    need = need + 100
  }
  if (flags & 8L) != 0L {
    need = need + 4
  }
  let at = xing_at + need
  if at + mp3_lame_fields_len > win.length() {
    return None
  }
  let known = wav_bytes_eq(win, at~, pattern=b"LAME") ||
    wav_bytes_eq(win, at~, pattern=b"Lavc") ||
    wav_bytes_eq(win, at~, pattern=b"Lavf")
  if !known {
    return None
  }
  let delay = ((win[at + 0x15].to_int() << 4) | (win[at + 0x16].to_int() >> 4)).to_int64()
  let padding = (((win[at + 0x16].to_int() & 0xF) << 8) |
  win[at + 0x17].to_int()).to_int64()
  if delay < 0L ||
    delay > mp3_lame_max_trim ||
    padding < 0L ||
    padding > mp3_lame_max_trim {
    return None
  }
  let total = frames * samples_per_frame
  if delay + padding >= total {
    return None
  }
  Some((delay, padding))
}

///|
/// VBRI 索引（Fraunhofer）：首帧固定起点 32，"VBRI" + 版本（必须 1）+ delay + quality + 字节数 + 帧数。
fn mp3_parse_vbri(win : Bytes, at~ : Int32) -> (Int64, Int64)? {
  if at < 0 || at + 18 > win.length() {
    return None
  }
  if !wav_bytes_eq(win, at~, pattern=b"VBRI") {
    return None
  }
  if iso_uint(win, at + 4, 2) != 1L {
    return None
  }
  let bytes = iso_uint(win, at + 10, 4)
  let frames = iso_uint(win, at + 14, 4)
  if frames <= 0L || frames > mp3_max_index_frames {
    return None
  }
  if bytes < 0L || bytes > mp3_max_index_bytes {
    return None
  }
  Some((frames, bytes))
}

///|
/// 收索引：Xing / Info 优先，其次 VBRI；只认 Layer III；帧数 / 字节数必须和「去掉已证标签后的音频区间」
/// 相容（见 mp3_index_trusted），矛盾索引不能单独认轨、也不能推时长和码率。
fn mp3_feed_index(layout : Mp3Layout, win : Bytes, audio_span~ : Int64) -> Unit {
  match layout.frame {
    None => ()
    Some(f) => {
      if f.layer != 3 {
        return
      }
      let xoff = 4 + mp3_side_info_len(f)
      let found = match mp3_parse_xing(win, at=xoff) {
        Some(v) => Some(v)
        None => mp3_parse_vbri(win, at=mp3_vbri_offset)
      }
      match found {
        Some((fr, by)) =>
          if mp3_index_trusted(f, frames=fr, bytes=by, audio_span~) {
            layout.indexed = true
            layout.index_frames = fr
            layout.index_bytes = by
            layout.index_is_info = wav_bytes_eq(win, at=xoff, pattern=b"Info")
            // 1.3：LAME 扩展起点起的编码器串（只在索引采信且前缀已知时）
            layout.encoder = mp3_lame_encoder(win, xing_at=xoff)
            // 只有 Xing / Info（VBRI 没有这个扩展）且索引采信了，才看它后面的 LAME 延迟 / 填充
            if wav_bytes_eq(win, at=xoff, pattern=b"Xing") ||
              wav_bytes_eq(win, at=xoff, pattern=b"Info") {
              layout.trim = mp3_parse_lame(
                win,
                xing_at=xoff,
                frames=fr,
                samples_per_frame=f.samples_per_frame,
              )
            }
          }
        None => ()
      }
    }
  }
}

///|
/// 这一版本 / 层 / 采样率下的最小帧长（码率索引 1、无填充）：帧数必须能装进音频区间。
fn mp3_min_frame_len(f : Mp3Frame) -> Int64 {
  let br = mp3_bitrate_table(version=f.version, layer=f.layer)[1]
  if f.layer == 1 {
    12L * br / f.sample_rate * 4L
  } else {
    f.samples_per_frame / 8L * br / f.sample_rate
  }
}

///|
/// 这一版本 / 层 / 采样率下的最大帧长（码率索引 14、带填充）。
fn mp3_max_frame_len(f : Mp3Frame) -> Int64 {
  let br = mp3_bitrate_table(version=f.version, layer=f.layer)[14]
  if f.layer == 1 {
    (12L * br / f.sample_rate + 1L) * 4L
  } else {
    f.samples_per_frame / 8L * br / f.sample_rate + 1L
  }
}

///|
/// 索引是否可信：帧数 > 0 且 × 最小帧长 ≤ 音频区间；字节数 −1 = 没给（只核帧数容量）；给了（含显式 0）就必须
/// 满足 字节数 ≤ 音频区间 且 帧数 × 最小帧长 ≤ 字节数 ≤ 帧数 × 最大帧长——显式 0 是矛盾。
/// 音频区间 = 文件长 − ID3v2 − ID3v1（已证的）。任一不满足就整体不采信。
fn mp3_index_trusted(
  f : Mp3Frame,
  frames~ : Int64,
  bytes~ : Int64,
  audio_span~ : Int64,
) -> Bool {
  if audio_span <= 0L || frames <= 0L || frames > mp3_max_index_frames {
    return false
  }
  let min_len = mp3_min_frame_len(f)
  if min_len <= 0L || frames * min_len > audio_span {
    return false
  }
  if bytes < 0L {
    return true
  }
  if bytes > audio_span || bytes > mp3_max_index_bytes {
    return false
  }
  let max_len = mp3_max_frame_len(f)
  frames * min_len <= bytes && bytes <= frames * max_len
}

///|
/// 拼报告：一条音频轨（#1）只在「第二帧头一致」或「首帧有可信索引」时报——只有 ID3 标志、或只有一个像帧头
/// 的随机同步字不算音轨。源时长 = 索引帧数 × 每帧采样数 ÷ 采样率（Duration 单位是采样数）；没索引留空。
/// 播放时长：索引后面有自洽的 LAME 扩展时 = 源时长 − 编码器延迟 − 填充；没有就等于源时长（和 WAV / FLAC 一样）。
/// 轨码率 = 索引字节数 × 8 ÷ 源时长（延迟 / 填充的字节也在流里），索引没给字节数就留空；总码率沿用 ISO / WAV 口径。
/// 编码名按层：mp3 / mp2 / mp1。MP3 没有「位深」这个头字段，留空。
fn mp3_report(
  container~ : Container,
  file_size~ : Int64,
  layout : Mp3Layout,
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  let mut playback : Duration? = None
  let mut track_bitrate : Int64? = None
  // 每声道源采样数：索引证出的帧数 × 每帧采样（与源时长同源）；扣延迟 / 填充后的播放采样写在 playback_duration，不写这里
  let mut samples : Int64? = None
  match layout.frame {
    Some(f) =>
      if layout.consistent || layout.indexed || layout.chain is Some(_) {
        if layout.indexed && layout.index_frames > 0L {
          let total = layout.index_frames * f.samples_per_frame
          samples = Some(total)
          duration = Duration::make(units=total, timescale=f.sample_rate)
          playback = duration
          match layout.trim {
            Some((delay, padding)) =>
              playback = Duration::make(
                units=total - delay - padding,
                timescale=f.sample_rate,
              )
            None => ()
          }
          if layout.index_bytes > 0L {
            track_bitrate = mp3_indexed_bitrate(layout, f, duration)
          }
        } else if layout.chain is Some(c) {
          // 无索引：链正好收完音频区间 → 帧数 × 每帧采样（先比后乘）；没有 LAME 延迟 / 填充信息，播放时长 = 源时长；
          // 严格 CBR（全部帧同一码率索引）→ 帧头声明码率，否则实测字节 × 8 ÷ 时长
          if c.frames >= 2L &&
            c.frames <= 9223372036854775807L / f.samples_per_frame {
            let total = c.frames * f.samples_per_frame
            samples = Some(total)
            duration = Duration::make(units=total, timescale=f.sample_rate)
            playback = duration
            track_bitrate = if c.cbr && c.bitrate > 0L {
              Some(c.bitrate)
            } else {
              iso_bitrate_of(c.bytes, duration)
            }
          }
        }
        let codec = match f.layer {
          3 => "mp3"
          2 => "mp2"
          _ => "mp1"
        }
        tracks.push(
          Track::Audio({
            id: 1,
            codec: Some(codec),
            codec_id: None,
            title: None,
            language: None,
            duration,
            playback_duration: playback,
            bitrate: track_bitrate,
            channels: Some(f.channels),
            sample_rate: Some(f.sample_rate.to_int()),
            bit_depth: None,
            samples,
            created: None,
            modified: None,
            ac3_acmod: None,
            ac3_lfeon: None,
            ac3_bsid: None,
            mp3_version: Some(f.version),
            mp3_layer: Some(f.layer),
            aac_profile: None,
            samples_per_frame: Some(
              mp3_samples_per_frame(version=f.version, layer=f.layer).to_int(),
            ),
            block_align: None,
            default: None,
            alternate_group: None,
            // 链字节含 Info / Xing 索引帧而 MediaInfo 不含（17135 − 16718 = 417 / 4942 − 4760 = 182），口径未核清 → 不给
            stream_size: None,
            aac_object_type: None,
            sbr: None,
            // 1.3：索引采信 → Info 为 CBR、Xing / VBRI 为 VBR；无索引按帧链是否严格同码率（cbr）
            bitrate_mode: if layout.indexed {
              if layout.index_is_info {
                Some("cbr")
              } else {
                Some("vbr")
              }
            } else if layout.chain is Some(c) {
              if c.cbr {
                Some("cbr")
              } else {
                Some("vbr")
              }
            } else {
              None
            },
            encoder: layout.encoder,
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
    // 1.4：单轨 MPEG 音频且轨码率为声明值 / 公式值（带索引）时，容器码率 = 轨码率（对照工具 OverallBitRate 同口径）；
    // 无索引（轨码率来自帧链字节）仍按整文件 × 8 ÷ 时长
    bitrate: match tracks {
      [Audio(a)] if layout.indexed && a.bitrate is Some(_) => a.bitrate
      _ => iso_total_bitrate(file_size, duration, tracks)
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
