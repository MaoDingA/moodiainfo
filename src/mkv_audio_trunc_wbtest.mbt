// mkv_audio_trunc1 白盒：①记录型 Reader 真实短读——请求跨过 stop_at 时只给到 stop_at（不是文件提前结束，文件后面还有内容）：
// TrackEntry 完整、末子元素截断、Reader 同次短读正好止于该轨尾 → 截断子元素不当值、轨照收；对照（子元素完整）照读；
// 记录计划的实际请求（一次、整段 Tracks 体）与 Reader 实际给出。②A_OPUS / A_VORBIS：CodecPrivate 回填只在
// Channels「没写」（含完整空体 = 既有语义）时用；截断的 Channels 不被顶替、也不从坏值推断；SamplingFrequency 截断置
// sampling_bad 后不回填。

///|
/// 记录型短读 Reader：每次 read 记 (at, len)，给出 min(at+len, stop_at) 起的字节——跨过 stop_at 的请求被截短。
struct AtShortReader {
  data : Bytes
  stop_at : Int64
  log : Array[(Int64, Int32)]
}

///|
pub impl Reader for AtShortReader with fn length(self : AtShortReader) -> Int64 {
  self.data.length().to_int64()
}

///|
pub impl Reader for AtShortReader with fn read(
  self : AtShortReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.log.push((at, len))
  let n = self.data.length().to_int64()
  let to = if at + len.to_int64() > self.stop_at {
    self.stop_at
  } else {
    at + len.to_int64()
  }
  let to2 = if to > n { n } else { to }
  if at >= to2 {
    return b""
  }
  self.data[at.to_int():to2.to_int()].to_owned()
}

///|
pub extend AtShortReader with Reader::{length, read, read_exactly}

///|
/// 一条音频轨（mkf 编码器）：TrackType 2 + CodecID + CodecPrivate（可选）+ Audio 体。
fn aw_track(
  n : Int64,
  codec : String,
  audio~ : Bytes,
  cp~ : Bytes = b"",
) -> Bytes {
  let mut body = mkf_el(0xD7, mkf_uint(n)) +
    mkf_el(0x83, mkf_uint(2L)) +
    mkf_el(0x86, mkf_s(codec))
  if cp.length() > 0 {
    body = body + mkf_el(0x63A2, cp)
  }
  mkf_el(0xAE, body + mkf_el(0xE1, audio))
}

///|
async fn aw_probe_short(
  file : Bytes,
  stop_at~ : Int64,
) -> (Report, Array[(Int64, Int32)]) {
  let r : AtShortReader = { data: file, stop_at, log: [], }
  let report = probe(r)
  (report, r.log)
}

///|
async test "audio trunc 真实短读止于完整轨尾：轨 1 [频率完整 44100][Channels 9F 82 02 截断在轨末]、轨 2 在后；Reader 对跨过轨 1 末尾的请求只给到轨 1 末尾 → 轨 1 收、channels null（不是 2、不是缺省 1）、轨 2 不见" {
  let f32_44100 = b"\x47\x2C\x44\x00"
  let t1 = aw_track(
    1L,
    "A_AC3",
    audio=mkf_el(0xB5, f32_44100) + b"\x9F\x82\x02",
  )
  let t2 = aw_track(
    2L,
    "A_AC3",
    audio=mkf_el(0xB5, f32_44100) + mkf_el(0x9F, mkf_uint(2L)),
  )
  let tracks_body = t1 + t2
  let file = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, tracks_body),
  )
  // 轨 1 在 Tracks 体里的绝对终点：文件里 Tracks 元素头之后 + t1 长度
  let seg_start = mkf_ebml("matroska").length().to_int64() +
    mkf_id(0x18538067).length().to_int64() +
    mkf_size(
      mkf_info(scale=Some(1000000L), duration=None).length().to_int64() +
      mkf_el(0x1654AE6B, tracks_body).length().to_int64(),
    )
    .length()
    .to_int64()
  let tracks_body_at = seg_start +
    mkf_info(scale=Some(1000000L), duration=None).length().to_int64() +
    mkf_id(0x1654AE6B).length().to_int64() +
    mkf_size(tracks_body.length().to_int64()).length().to_int64()
  let stop_at = tracks_body_at + t1.length().to_int64()
  let (r, log) = aw_probe_short(file, stop_at~)
  assert_eq(r.tracks.length(), 1)
  let a = mkf_audio_of(r, 0)
  assert_eq((a.channels, a.sample_rate), (None, Some(44100)))
  // 实际请求：计划对 Tracks 体一次要了整段（长度 = tracks_body 长度），是 Reader 只给到轨 1 末尾；
  // 头部与段头 / Info 的读取不受影响
  assert_eq(log.contains((tracks_body_at, tracks_body.length())), true)
  assert_eq(stop_at - tracks_body_at < tracks_body.length().to_int64(), true)
  // 对照：同一 Reader、同一 stop_at，轨 1 的 Channels 完整 → 2
  let t1_ok = aw_track(
    1L,
    "A_AC3",
    audio=mkf_el(0xB5, f32_44100) + mkf_el(0x9F, mkf_uint(2L)),
  )
  let tracks_ok = t1_ok + t2
  let file_ok = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, tracks_ok),
  )
  assert_eq(file_ok.length(), file.length())
  let (r2, log2) = aw_probe_short(file_ok, stop_at~)
  assert_eq(r2.tracks.length(), 1)
  assert_eq(
    (mkf_audio_of(r2, 0).channels, mkf_audio_of(r2, 0).sample_rate),
    (Some(2), Some(44100)),
  )
  assert_eq(log2, log)
}

///|
test "audio trunc 不增读取：截断轨与同长度完整轨经 mkf_run_bytes 的读取序列与字节数逐一相同" {
  let f32_44100 = b"\x47\x2C\x44\x00"
  let cut = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(
      0x1654AE6B,
      aw_track(1L, "A_AC3", audio=mkf_el(0xB5, f32_44100) + b"\x9F\x82\x02"),
    ),
  )
  let ok = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(
      0x1654AE6B,
      aw_track(1L, "A_AC3", audio=mkf_el(0xB5, f32_44100) + b"\x9F\x81\x02"),
    ),
  )
  assert_eq(cut.length(), ok.length())
  let (rc, run_c) = mkf_run_bytes(cut)
  let (ro, run_o) = mkf_run_bytes(ok)
  assert_eq(run_c.reads, run_o.reads)
  assert_eq(run_c.bytes, run_o.bytes)
  assert_eq(
    (mkf_audio_of(rc, 0).channels, mkf_audio_of(ro, 0).channels),
    (None, Some(2)),
  )
}

///|
test "audio trunc Opus 回填：A_OPUS + OpusHead 2 声道——Channels 没写 → 回填 2；Channels 截断 / 空体 → null（坏值不被顶替，也不推断）" {
  // OpusHead：magic + version 1 + channels 2 + pre-skip 312 (LE) + 48000 Hz (LE) + gain 0 (LE) + family 0
  let opus_head = b"OpusHead\x01\x02\x38\x01\x80\xBB\x00\x00\x00\x00\x00"
  let absent = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, aw_track(1L, "A_OPUS", audio=b"", cp=opus_head)),
  )
  let (r0, _) = mkf_run_bytes(absent)
  assert_eq(mkf_audio_of(r0, 0).channels, Some(2))
  let cut = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(
      0x1654AE6B,
      aw_track(1L, "A_OPUS", audio=b"\x9F\x82\x02", cp=opus_head),
    ),
  )
  let (r1, _) = mkf_run_bytes(cut)
  assert_eq(mkf_audio_of(r1, 0).channels, None)
  let empty = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, aw_track(1L, "A_OPUS", audio=b"\x9F\x80", cp=opus_head)),
  )
  let (r2, _) = mkf_run_bytes(empty)
  // 完整空体（声明 0）= 既有语义「没写」→ OpusHead 回填 2（不按截断口径判坏）
  assert_eq(mkf_audio_of(r2, 0).channels, Some(2))
}

///|
/// Matroska 的 Vorbis CodecPrivate：0x02 + Xiph lace(识别头 30) + lace(注释头 7) + 识别头（01 "vorbis" version 0、
/// 2 声道、48000 Hz、码率 0 / 102400 / 0、块长 0xB8、framing 01）+ 注释头（03 "vorbis"）+ 设置头（05）。
fn aw_vorbis_cp() -> Bytes {
  b"\x02\x1E\x07" +
  b"\x01vorbis\x00\x00\x00\x00\x02\x80\xBB\x00\x00" +
  b"\x00\x00\x00\x00\x00\x90\x01\x00\x00\x00\x00\x00" +
  b"\xB8\x01" +
  b"\x03vorbis" +
  b"\x05"
}

///|
test "audio trunc Vorbis 回填：A_VORBIS + 三包 CodecPrivate——Channels / SamplingFrequency 没写 → 回填 2 / 48000；Channels 截断 → null、采样率照回填（sampling_bad 没置）；SamplingFrequency 截断 → 采样率 null、不回填（sampling_bad）" {
  let cp = aw_vorbis_cp()
  let absent = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, aw_track(1L, "A_VORBIS", audio=b"", cp~)),
  )
  let (r0, _) = mkf_run_bytes(absent)
  assert_eq(
    (mkf_audio_of(r0, 0).channels, mkf_audio_of(r0, 0).sample_rate),
    (Some(2), Some(48000)),
  )
  // Channels 截断：坏值不被 CodecPrivate 顶替（既有：回填只在「没写」-1 时用）；采样率没写 → 照回填
  let ch_cut = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(0x1654AE6B, aw_track(1L, "A_VORBIS", audio=b"\x9F\x82\x02", cp~)),
  )
  let (r1, _) = mkf_run_bytes(ch_cut)
  assert_eq(
    (mkf_audio_of(r1, 0).channels, mkf_audio_of(r1, 0).sample_rate),
    (None, Some(48000)),
  )
  // SamplingFrequency 截断：sampling_bad 置位 → 不回填（既有：!sampling_bad 才回填）、不给缺省
  let hz_cut = mkf_file(
    mkf_info(scale=Some(1000000L), duration=None) +
    mkf_el(
      0x1654AE6B,
      aw_track(1L, "A_VORBIS", audio=b"\xB5\x88\x40\xE5\x88\x80", cp~),
    ),
  )
  let (r2, _) = mkf_run_bytes(hz_cut)
  assert_eq(
    (mkf_audio_of(r2, 0).channels, mkf_audio_of(r2, 0).sample_rate),
    (Some(2), None),
  )
}
