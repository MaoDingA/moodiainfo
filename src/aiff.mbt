// aiff.mbt — AIFF / AIFC（FORM 容器）的 COMM / SSND / 文本块解析（同步纯函数）。
//
// 只读元数据不解码：probe 层读 12 字节 FORM 头（尺寸 + 类型 AIFF / AIFC），按 FORM 范围逐块读 8 字节块头，
// COMM 读有界的体（≤ aiff_comm_cap）、文本块读有界的体（≤ aiff_text_cap）、SSND 只读前 8 字节（offset / blockSize），
// 其余块按尺寸跳过；奇数长度的块后补 1 字节对齐；块数 ≤ aiff_max_chunks、标签 ≤ aiff_max_tags。
// COMM：声道数、采样帧数、采样位深、80 位扩展浮点采样率（只认正的整数且在 Int32 内）、AIFC 的压缩类型。
// 时长 = 帧数 ÷ 采样率（COMM 自洽就给）；码率只在 SSND 证得出数据字节时给：PCM 按帧数 × 声道 × 位深（SSND 数据
// 装得下才认），压缩按 SSND 数据字节 × 8 ÷ 时长；多于一个 SSND → 码率留空（依据不唯一）。两个 COMM 互相矛盾 →
// 时长 / 码率留空；FORM 或块超出文件 → 标截断、码率留空（时长仍是 COMM 的声明）。文本块按块长当普通文本、剔尾 NUL，
// 不凭长度猜 Pascal 串（见 aiff_parse_text）；AIFF 内嵌的 ID3 块不解析。音频载荷一字节不读。

///|
/// 一个 FORM 里最多走多少块。
let aiff_max_chunks : Int32 = 1024

///|
/// 单个文本块最多读多少字节。
let aiff_text_cap : Int32 = 4096

///|
/// 最多收多少条标签。
let aiff_max_tags : Int32 = 256

///|
/// COMM 体最多读多少字节（18 + AIFC 压缩类型 4 + pstring 名的开头）。
let aiff_comm_cap : Int32 = 64

///|
/// AIFF / AIFC 遍历收集的事实（私有结构，不进报告接口）。
priv struct AiffLayout {
  /// FORM 类型：AIFF / AIFC。
  mut form_type : String
  /// 声道数（1..255），没读到 / 非法为 None。
  mut channels : Int32?
  /// numSampleFrames。
  mut frames : Int64?
  /// 采样位深（1..64）。
  mut sample_size : Int32?
  /// 整数采样率 Hz；非整数、非正、超范围为 None。
  mut sample_rate : Int64?
  /// AIFC 压缩类型（4 字符）；AIFF 为 None；AIFC 的 COMM 截到 18..21 字节读不到类型时也是 None（不是普通 AIFF）。
  mut compression : String?
  /// FORM 类型是 AIFC。
  mut aifc : Bool
  /// 见到几个 COMM；多于一个且内容不同就矛盾。
  mut comm_count : Int32
  mut comm_conflict : Bool
  /// SSND 里实际可用的声音数据字节数（size − 8 − offset，且在 FORM / 文件内）。
  mut ssnd_count : Int32
  mut ssnd_data : Int64?
  /// 多于一个 SSND：数据字节的依据不唯一 → 码率留空（时长仍是 COMM 的声明）。
  mut ssnd_conflict : Bool
  /// 声明的 FORM 比文件大，或某块越出 FORM / 文件。
  mut truncated : Bool
  tags : Array[Tag]
}

///|
fn aiff_layout_default() -> AiffLayout {
  {
    form_type: "",
    channels: None,
    frames: None,
    sample_size: None,
    sample_rate: None,
    compression: None,
    aifc: false,
    comm_count: 0,
    comm_conflict: false,
    ssnd_count: 0,
    ssnd_data: None,
    ssnd_conflict: false,
    truncated: false,
    tags: [],
  }
}

///|
fn aiff_be16(b : Bytes, at~ : Int32) -> Int64 {
  (b[at].to_int64() << 8) | b[at + 1].to_int64()
}

///|
fn aiff_be32(b : Bytes, at~ : Int32) -> Int64 {
  (b[at].to_int64() << 24) |
  (b[at + 1].to_int64() << 16) |
  (b[at + 2].to_int64() << 8) |
  b[at + 3].to_int64()
}

///|
fn aiff_be64(b : Bytes, at~ : Int32) -> Int64 {
  (aiff_be32(b, at~) << 32) | aiff_be32(b, at=at + 4)
}

///|
fn aiff_is4(b : Bytes, at~ : Int32, s~ : Bytes) -> Bool {
  b.length() >= at + 4 &&
  b[at] == s[0] &&
  b[at + 1] == s[1] &&
  b[at + 2] == s[2] &&
  b[at + 3] == s[3]
}

///|
/// 80 位 IEEE 754 扩展浮点 → 整数采样率：符号位为正、指数非 0、尾数非 0 且隐含整数位（第 63 位）为 1；
/// 值 = 尾数（无符号，占满 64 位）× 2^(指数 − 16383 − 63)，只有能整除成整数、且在 1..2^31 内才给，否则 None。
fn aiff_ext_rate(b : Bytes, at~ : Int32) -> Int64? {
  if at < 0 || at + 10 > b.length() {
    return None
  }
  let b8 = b[at].to_int()
  let exp = ((b8 & 0x7F) << 8) | b[at + 1].to_int()
  let mant = aiff_be64(b, at=at + 2)
  if (b8 & 0x80) != 0 ||
    exp == 0 ||
    mant == 0L ||
    (mant & 0x8000000000000000L) == 0L {
    return None
  }
  // 尾数 ≥ 2^63，所以只有右移才可能落在 Int32 内
  let shift = 16446L - exp.to_int64()
  if shift < 1L || shift > 63L {
    return None
  }
  let u = mant.reinterpret_as_uint64()
  let sh = shift.to_int()
  let mask = (1L << sh) - 1L
  if (mant & mask) != 0L {
    return None
  }
  let rate = (u >> sh).reinterpret_as_int64()
  if rate <= 0L || rate > 0x7FFFFFFFL {
    None
  } else {
    Some(rate)
  }
}

///|
/// COMM 体：声道数 2、帧数 4、位深 2、采样率 10（80 位扩展）；AIFC 再跟压缩类型 4 + pstring 名（名不收）；
/// AIFC 的 COMM 截到 18..21 字节时压缩类型读不到 → 记为 AIFC 且类型未知，不能按普通 AIFF 的大端 PCM 认。
/// 第二个 COMM 与第一个内容不同 → 矛盾（时长 / 码率留空），第一个的事实保留。
fn aiff_parse_comm(body : Bytes, layout : AiffLayout, aifc~ : Bool) -> Unit {
  if body.length() < 18 {
    return
  }
  layout.aifc = aifc
  let ch = aiff_be16(body, at=0).to_int()
  let frames = aiff_be32(body, at=2)
  let bits = aiff_be16(body, at=6).to_int()
  let rate = aiff_ext_rate(body, at=8)
  let comp = if aifc && body.length() >= 22 {
    Some(iso_fourcc(body, 18))
  } else {
    None
  }
  let valid = ch >= 1 && ch <= 255 && bits >= 1 && bits <= 64
  if layout.comm_count == 0 {
    if valid {
      layout.channels = Some(ch)
      layout.frames = Some(frames)
      layout.sample_size = Some(bits)
      layout.sample_rate = rate
      layout.compression = comp
    }
  } else if layout.channels != Some(ch) ||
    layout.frames != Some(frames) ||
    layout.sample_size != Some(bits) ||
    layout.sample_rate != rate ||
    layout.compression != comp {
    layout.comm_conflict = true
  }
  layout.comm_count = layout.comm_count + 1
}

///|
/// 文本块（NAME / AUTH / ANNO / (c)）：体按块长当普通文本读，UTF-8 宽松解码，遇 NUL 即止（wav_text 同口径）——
/// 不凭首字节猜 Pascal 长度：唯一的真样本（ffmpeg 9.0.2 的 aiff_s16be.aiff）写的是 NUL 结尾串、没有长度字节，
/// 而「A」+ 65 个 x 这种普通标题首字节恰是 65，按长度猜会把首字符吞掉。Pascal 串只在 AIFC COMM 内压缩类型后的
/// 压缩名有依据（ffmpeg 写 `\x00` 空名），那不是标签、不收。收成标签（键 = 块 ID 原样）。
fn aiff_parse_text(id : String, body : Bytes, layout : AiffLayout) -> Unit {
  if layout.tags.length() >= aiff_max_tags {
    return
  }
  layout.tags.push({ key: id, value: wav_text(body, max=aiff_text_cap), })
}

///|
/// 4 字符压缩类型的小写形式（只动 A–Z）。
fn aiff_lower(s : String) -> String {
  let out = StringBuilder()
  for c in s {
    let cp = c.to_int()
    if cp >= 65 && cp <= 90 {
      out.write_char((cp + 32).to_char().unwrap_or('?'))
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// 编码名 / 原始标识 / 每样本字节数是否已知（码率可按 声道 × 位深 × 采样率 证）：
/// AIFF（无压缩类型）或 NONE / twos = 大端 PCM，sowt = 小端 PCM，fl32 / FL32 = 32 位大端浮点，fl64 / FL64 = 64 位大端浮点
///（压缩名大小写都认；位深与类型不符按未知处理）；AIFC 读不到类型或其它压缩类型 → codec 留空、codec_id 原样、步长未知。
fn aiff_codec(layout : AiffLayout) -> (String?, String?, Bool) {
  let comp = layout.compression
  let lower = comp.map(aiff_lower)
  let bits = layout.sample_size.unwrap_or(0)
  let pcm_be = match comp {
    None => !layout.aifc
    Some(_) => lower == Some("none") || lower == Some("twos")
  }
  let pcm_le = lower == Some("sowt")
  let f32 = lower == Some("fl32") && bits == 32
  let f64 = lower == Some("fl64") && bits == 64
  let name = if pcm_be || pcm_le {
    let suffix = if pcm_le { "le" } else { "be" }
    match bits {
      8 => Some("pcm_s8")
      16 => Some("pcm_s16\{suffix}")
      24 => Some("pcm_s24\{suffix}")
      32 => Some("pcm_s32\{suffix}")
      _ => None
    }
  } else if f32 {
    Some("pcm_f32be")
  } else if f64 {
    Some("pcm_f64be")
  } else {
    None
  }
  let known = (
      (pcm_be || pcm_le) &&
      (bits == 8 || bits == 16 || bits == 24 || bits == 32)
    ) ||
    f32 ||
    f64
  (if known { name } else { None }, comp, known)
}

///|
/// 拼报告：一条音频轨在 COMM 有效（声道 1..255）时报，采样率 / 时长 / 码率读不到就留空。源时长 = 帧数 ÷ 采样率
///（两个 COMM 矛盾就留空）；码率只在 SSND 证得出数据字节且没截断时给：PCM = 声道 × 位深 × 采样率
///（SSND 数据装得下帧数 × 声道 × 位深 ÷ 8 才认），压缩 = SSND 数据字节 × 8 ÷ 时长；总码率沿用 ISO / WAV 口径。
fn aiff_report(
  container~ : Container,
  file_size~ : Int64,
  layout : AiffLayout,
) -> Report {
  let tracks : Array[Track] = []
  let mut duration : Duration? = None
  let mut track_bitrate : Int64? = None
  // 每声道源采样数 = COMM numSampleFrames（无 COMM 冲突、> 0 时；与源时长同源，不乘声道）
  let mut samples : Int64? = None
  match (layout.frames, layout.sample_rate, layout.channels) {
    (Some(frames), Some(rate), Some(ch)) =>
      if frames >= 0L && rate > 0L && !layout.comm_conflict {
        if frames > 0L {
          samples = Some(frames)
        }
        duration = Duration::make(units=frames, timescale=rate)
        match layout.ssnd_data {
          Some(data) =>
            if !layout.truncated && !layout.ssnd_conflict && data >= 0L {
              let (_, _, known) = aiff_codec(layout)
              if known {
                let bits = layout.sample_size.unwrap_or(0).to_int64()
                let needed = frames * ch.to_int64() * bits / 8L
                if data >= needed {
                  track_bitrate = Some(ch.to_int64() * bits * rate)
                }
              } else if data > 0L {
                track_bitrate = iso_bitrate_of(data, duration)
              }
            }
          None => ()
        }
      }
    _ => ()
  }
  match layout.channels {
    Some(ch) =>
      if ch >= 1 && ch <= 255 && layout.comm_count > 0 {
        let (codec, codec_id, _) = aiff_codec(layout)
        let bits = layout.sample_size.unwrap_or(0)
        tracks.push(
          Track::Audio({
            id: 1,
            codec,
            codec_id,
            title: None,
            language: None,
            duration,
            playback_duration: duration,
            bitrate: track_bitrate,
            channels: Some(ch),
            sample_rate: layout.sample_rate.map(fn(r) { r.to_int() }),
            bit_depth: if codec is Some(_) && bits >= 1 && bits <= 64 {
              Some(bits)
            } else {
              None
            },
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
            // 1.3：每声道采样数 × 声道 × 每样本字节（sample_size 为 8 的倍数且 ≥ 8 时）
            stream_size: match
              (
                samples,
                if bits >= 8 && bits % 8 == 0 {
                  Some(bits / 8)
                } else {
                  None
                },
              ) {
              (Some(n), Some(step)) => Some(n * ch.to_int64() * step.to_int64())
              _ => None
            },
            // 1.3：PCM 每样本字节数恒定 → 恒定码率（采样数有值时）
            bitrate_mode: if samples is Some(_) && bits >= 8 && bits % 8 == 0 {
              Some("cbr")
            } else {
              None
            },
            aac_object_type: None,
            sbr: None,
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
