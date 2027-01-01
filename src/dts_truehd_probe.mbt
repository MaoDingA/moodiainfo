///|
// dts_truehd_probe.mbt — 裸音频两族：
//   DTS（ETSI TS 102 114）：按 Table 5-1 位序从帧头取 AMODE / SFREQ / LFF / PCMR（位序与 sniff.mbt 的 dts_header_ok 同一走法）；
//     仿 ac3.mbt 有界跳读帧链（每帧只读 15 字节头，按 FSIZE+1 跳到下一帧），参数全程一致且恰在 EOF（或 EOF−128 的 ID3v1 尾标处）闭合时，
//     由累计 (NBLKS+1)×32 采样给精确 samples / duration / bitrate；任一帧头坏、参数变或尾不闭合 → 事实保留、时长留空。
//   TrueHD / MLP：major sync（偏移 4 起 0xF8726FBA / 0xF8726FBB）→ 采样率码与声道（TrueHD 13 位声道掩码计数；MLP 4 位声道表），
//     位序按公开解析器（ffmpeg mlp_parse.c）；Dolby 规范不公开，采样率 / 声道未经真片核对。

///|
/// Table 5-5：4 位采样率码 → Hz（Invalid 码 sniff 已拒，这里只映射合法值）
fn dts_sample_rate(code : Int32) -> Int32? {
  match code {
    1 => Some(8000)
    2 => Some(16000)
    3 => Some(32000)
    6 => Some(11025)
    7 => Some(22050)
    8 => Some(44100)
    11 => Some(12000)
    12 => Some(24000)
    13 => Some(48000)
    _ => None
  }
}

///|
/// AMODE 6 位 → 声道数（ETSI TS 102 114 Table 5-3；16–63 用户定义不猜 → None）
fn dts_channels(amode : Int32, lff : Int32) -> Int32? {
  let base = match amode {
    0 => 1
    1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 => 2
    11 => 3
    12 => 4
    13 => 5
    14 | 15 => 6
    _ => return None
  }
  if lff == 1 || lff == 2 {
    Some(base + 1)
  } else {
    Some(base)
  }
}

///|
/// PCMR 3 位 → 每样本位深（0 / 4 / 7 档未定义 → None）
fn dts_bit_depth(pcmr : Int32) -> Int32? {
  match pcmr {
    0 => Some(16)
    1 => Some(16)
    2 => Some(20)
    3 => Some(20)
    5 => Some(24)
    6 => Some(24)
    _ => None
  }
}

///|
/// 一次 DTS 帧头（15 字节窗）→ (FSIZE+1, NBLKS, AMODE, SFREQ, LFF, PCMR)；头坏 → None
fn dts_frame(b : Bytes) -> (Int64, Int32, Int32, Int32, Int32, Int32)? {
  if b.length() < 13 || !dts_header_ok(b) {
    return None
  }
  let cpf = bits_be(b, bit=38, n=1)
  if cpf == 1 && b.length() < 15 {
    return None
  }
  let nblks = bits_be(b, bit=39, n=7)
  let fsize = bits_be(b, bit=46, n=14)
  let amode = bits_be(b, bit=60, n=6)
  let sfreq = bits_be(b, bit=66, n=4)
  let lff = bits_be(b, bit=85, n=2)
  // [CPF=1 时 HCRC 16] + FILTS 1 + VERNUM 4 + CHIST 2 → PCMR 3 位
  let pcmr_at = 88 + (if cpf == 1 { 16 } else { 0 }) + 1 + 4 + 2
  let pcmr = bits_be(b, bit=pcmr_at, n=3)
  Some((fsize.to_int64() + 1L, nblks, amode, sfreq, lff, pcmr))
}

///|
async fn dts_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  let mut sample_rate : Int32? = None
  let mut channels : Int32? = None
  let mut bit_depth : Int32? = None
  let mut frames = 0L
  let mut samples = 0L
  let mut bytes = 0L
  let mut pos = 0L
  let mut consistent = true
  let mut first = true
  while pos + 13L <= size && consistent && frames < 1048576L {
    let b = riff_read(r, head, pos, 15, budget)
    match dts_frame(b) {
      None => break
      Some((frame_len, nblks, amode, sfreq, lff, pcmr)) => {
        if first {
          sample_rate = dts_sample_rate(sfreq)
          channels = dts_channels(amode, lff)
          bit_depth = dts_bit_depth(pcmr)
          first = false
        } else if dts_sample_rate(sfreq) != sample_rate ||
          dts_channels(amode, lff) != channels ||
          dts_bit_depth(pcmr) != bit_depth {
          // 参数一致性：采样率 / 声道 / 位深任一变化即停（不拿混合参数冒充一条轨）
          consistent = false
          break
        }
        if pos + frame_len > size {
          break
        }
        frames += 1L
        samples += (nblks.to_int64() + 1L) * 32L
        bytes += frame_len
        pos += frame_len
      }
    }
  }
  // 闭合：恰在 EOF，或恰在 ID3v1 尾标（128 字节）前
  let closed = consistent &&
    frames > 0L &&
    (pos == size || (size >= 128L && pos == size - 128L))
  let mut duration = None
  let mut bitrate = None
  let mut total = None
  if closed {
    total = Some(samples)
    match sample_rate {
      Some(sr) => {
        duration = cf_dur(samples, timescale=sr.to_int64())
        match duration {
          Some(d) =>
            // bitrate = bytes × 8 × timescale / units（整除才给，不近似）
            if d.units > 0L && bytes * 8L * d.timescale % d.units == 0L {
              bitrate = Some(bytes * 8L * d.timescale / d.units)
            }
          None => ()
        }
      }
      None => ()
    }
  }
  let track = cf_audio(
    id=1,
    codec="dts",
    sample_rate~,
    channels~,
    bit_depth~,
    samples=total,
    duration~,
    bitrate~,
  )
  Report::{
    container: Dts,
    file_size: size,
    duration,
    bitrate,
    tags: [],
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

// ---------- TrueHD / MLP ----------

///|
/// major sync 采样率码（4 位）：0..7 → 48000 << c；8..15 → 44100 << (c − 8)
fn thd_sample_rate(code : Int32) -> Int32? {
  let v = if code <= 7 { 48000 << code } else { 44100 << (code - 8) }
  if v > 0 {
    Some(v)
  } else {
    None
  }
}

///|
/// MLP 4 位声道表（ffmpeg mlp_layout_ch）
fn mlp_channels(code : Int32) -> Int32? {
  match code {
    0 => Some(1)
    1 => Some(2)
    2 | 3 => Some(2)
    4 | 5 => Some(3)
    6 | 7 => Some(4)
    8 | 9 => Some(5)
    10 | 11 => Some(6)
    12 => Some(7)
    13 => Some(8)
    _ => None
  }
}

///|
fn truehd_make_report(head : Bytes, size : Int64) -> Report {
  let n = head.length()
  if n < 32 {
    return cf_empty_report(container=Truehd, file_size=size)
  }
  let st = byte_at(head, at=7) & 0xFF
  let (codec, is_mlp) = if st == 0xBB {
    ("mlp", true)
  } else if st == 0xBA {
    ("truehd", false)
  } else {
    return cf_empty_report(container=Truehd, file_size=size)
  }
  // TrueHD：major sync（含 CRC）校验通过才取字段；MLP（0xBB）识别不认、这里也无 CRC 口径可比，只按字段取
  if !is_mlp && !truehd_header_ok(head) {
    return cf_empty_report(container=Truehd, file_size=size)
  }
  let rate_code = (byte_at(head, at=12) >> 4) & 0xF
  let mask = ((byte_at(head, at=13) & 0x1F) << 8) |
    (byte_at(head, at=14) & 0xFF)
  let channels = if is_mlp {
    mlp_channels((byte_at(head, at=13) >> 4) & 0xF)
  } else if mask == 0 {
    None
  } else {
    Some(cf_popcount(mask))
  }
  let track = cf_audio(
    id=1,
    codec~,
    sample_rate=thd_sample_rate(rate_code),
    channels~,
  )
  Report::{
    container: Truehd,
    file_size: size,
    duration: None,
    bitrate: None,
    tags: [],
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
