/// TS/M2TS 本质流头接线经公开 `probe` 的黑盒测试。
/// 证据只有两处，都在已读整包里：PMT（CRC 过）归属清楚的基本流 → 同 PID 的首个可信 PES（起始码 / '10' / 头长、连续计数连续、
/// 无传输错误 / 加扰 / discontinuity）→ 视频取 Annex-B 第一个能被 avc_parse_sps 解析的 SPS（type 7）、音频取 AC-3 两帧同步头互证
/// （TS 0xBD 直起 0B77；M2TS 0xFD 须带合法扩展：len 高位 marker、stream_id_extension_flag=0、ID 0x71）。
/// 不加 I/O：读请求区间与字节预算与接线前相同（读窗按 K 的 ts_walk 手推：头窗 16 + 512 两包；PSI 没在头窗收齐才读一窗 64 包，
/// 收齐即停、不追读）；证据不够（中断 / 伪起始 / 无关 PID / 错 stream_id / 单帧 / 截断 / PID 撞 PMT / 映射变化）一律留空或撤回，轨照旧。
/// 夹具复用：ts_test.mbt 的 tst_packet / tst_af_packet / tst_m2ts / tst_null_packet / tst_hex / tst_reader；ts_ac3reg_test.mbt 的 tar_pat1 /
/// tar_pmt / tar_reg_ac3；mkv_timing_test.mbt 的 mkt_sps（High 档 SPS 位写入器：64×64、4:2:0、8 位、frame_mbs_only=1；固定帧率 =
/// time_scale / 2×num_units）。布局仿两份真实样本：空包 → PAT → PAT 指的 PMT（第 3 包，头窗两包收不齐 PSI）→ 视频流 → 音频流；
/// PMT PID 0x0100（tar_pat1）、PCR 0x100、视频 0x101、音频 0x102（勘误：初版视频给了 0x100，与 PMT PID 相撞）。

///|
fn tse_psi(pid : Int32, cc : Int32, section : Bytes) -> Bytes {
  tst_packet(pid, true, cc, b"\x00" + section)
}

///|
/// 一整个 PES：起始码 + sid + 长度（0 = 无界，只许视频）+ byte6（默认 0x80 = '10' + 加扰 0 + 优先级 0 + 对齐 0）+ flags + 头长
/// + 可选 PTS(5) + 可选 ES_rate(3) 体 + 可选扩展段。
/// ts_ps_fix1 勘误：PES_scrambling_control 在 byte6 的 bit 5–4（h222 2.4.3.7），初版错写进 flags（byte7）的 0x10——那是 ES_rate_flag。
fn tse_pes(
  sid : Int32,
  payload~ : Bytes,
  len~ : Int32 = -1,
  pts~ : Int64? = None,
  ext~ : Bytes = b"",
  pes_scramble~ : Bool = false,
  bad_pts~ : Bool = false,
  byte6~ : Int32 = 0x80,
  es_rate~ : Bool = false,
  es_rate_body_missing~ : Bool = false,
) -> Bytes {
  let mut hdl = (if pts is Some(_) { 5 } else { 0 }) +
    (if es_rate { 3 } else { 0 }) +
    ext.length()
  let flags = (if pts is Some(_) { 0x80 } else { 0 }) +
    (if ext.length() > 0 { 0x01 } else { 0 }) +
    (if es_rate || es_rate_body_missing { 0x10 } else { 0 })
  if es_rate_body_missing {
    // ES_rate_flag 置位却不给体、头长也不计（80 10 00 形态）：按「可选头长度与标志不符」拒
    hdl = hdl - 3
  }
  let mut b6 = byte6
  if pes_scramble {
    b6 = b6 | 0x10
  }
  let lf = if len == 0 {
    0
  } else if len > 0 {
    len
  } else {
    3 + hdl + payload.length()
  }
  let mut head = Bytes::from_array([
    0x00,
    0x00,
    0x01,
    sid.to_byte(),
    ((lf >> 8) & 0xFF).to_byte(),
    (lf & 0xFF).to_byte(),
    b6.to_byte(),
    flags.to_byte(),
    hdl.to_byte(),
  ])
  if pts is Some(v) {
    head = head +
      Bytes::from_array([
        (0x21 | ((v >> 29) & 0x0EL).to_int()).to_byte(),
        ((v >> 22) & 0xFFL).to_int().to_byte(),
        ((((v >> 15) & 0x7FL).to_int() << 1) | (if bad_pts { 0 } else { 1 })).to_byte(),
        ((v >> 7) & 0xFFL).to_int().to_byte(),
        (((v << 1) & 0xFEL).to_int() | 0x01).to_byte(),
      ])
  }
  if es_rate {
    // ES_rate 体 3 字节：产品只按标志计长、不核 ES_rate 的 marker（不猜新参数）；这里给长度自洽的 3 字节
    head = head + Bytes::from_array([0x7F, 0xFF, 0x01])
  }
  head + ext + payload
}

///|
/// 把一个 PES 切成包：首包 pusi，其余续段，cc 从 cc0 起连续；可在第 k 个包加扰 / 带传输错误位 / 让 cc 跳一格
fn tse_split(
  pid : Int32,
  pes : Bytes,
  cc0~ : Int32 = 0,
  scramble_at~ : Int32 = -1,
  tei_at~ : Int32 = -1,
  cc_jump_at~ : Int32 = -1,
) -> Array[Bytes] {
  let out : Array[Bytes] = []
  let mut off = 0
  let mut first = true
  let mut cc = cc0
  let mut k = 0
  while off < pes.length() {
    let take = if pes.length() - off < 184 { pes.length() - off } else { 184 }
    let chunk = pes[off:off + take].to_owned()
    let mut b1 = (if first { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
    // 在第 k 个包上让 cc 跳一格（这个包本身的 cc 就跳）
    if k == cc_jump_at {
      cc = (cc + 1) & 0x0F
    }
    let mut b3 = 0x10 | (cc & 0x0F)
    if k == scramble_at {
      b3 = b3 | 0xC0
    }
    if k == tei_at {
      b1 = b1 | 0x80
    }
    let head = Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      b3.to_byte(),
    ])
    let fill = 184 - chunk.length()
    out.push(head + chunk + Bytes::make(fill, 0xFF))
    off = off + take
    cc = (cc + 1) & 0x0F
    first = false
    k = k + 1
  }
  out
}

///|
fn tse_annexb(parts : Array[Bytes]) -> Bytes {
  let mut out = b""
  for p in parts {
    out = out + b"\x00\x00\x00\x01" + p
  }
  out
}

///|
/// 填充 SEI：NAL 头 0x06 + 负载，总长 n 字节
fn tse_sei(n : Int32) -> Bytes {
  Bytes::from_array([0x06, 0x01, 0x03, 0x80]) + Bytes::make(n - 4, 0x00)
}

///|
/// AC-3 同步帧：0B 77 + fscod（默认 0 = 48 kHz）+ frmsizecod 0（32 kbit/s → 表 4.13 → 64 word = 128 字节）+ bsid 8 + acmod（默认 2 = 2 声道，byte6 高 3 位）
fn tse_ac3_frame(fscod~ : Int32 = 0, acmod~ : Int32 = 2) -> Bytes {
  let b4 = (fscod << 6).to_byte()
  let b6 = (acmod << 5).to_byte()
  Bytes::from_array([0x0B, 0x77, 0x00, 0x00, b4, 0x40, b6, 0x00]) +
  Bytes::make(120, 0x00)
}

///|
/// PMT 节目 1（PCR 0x100）：AVC 0x101；0x81 + AC-3 注册 0x102（PMT 自己在 0x0100，不与本质流相撞）
fn tse_pmt_es() -> Bytes {
  tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x1B, 0x101, b""),
    (0x81, 0x102, tar_reg_ac3()),
  ])
}

///|
fn tse_cat(pkts : Array[Bytes]) -> Bytes {
  let mut out = b""
  for p in pkts {
    out = out + p
  }
  out
}

///|
/// 仿真实样本的流：空包 → PAT → PMT → 视频流（默认 AUD + SPS + PPS + IDR，无界 PES）→ 音频流
fn tse_stream(
  sps : Bytes,
  audio_pes~ : Bytes,
  video_pes~ : Bytes? = None,
) -> Array[Bytes] {
  let vp = match video_pes {
    Some(v) => v
    None =>
      tse_pes(
        0xE0,
        payload=tse_annexb([
          b"\x09\x10", sps, b"\x68\xCE\x38\x80", b"\x65\x88\x84\x00\x21",
        ]),
        len=0,
        pts=Some(90000L),
      )
  }
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in tse_split(0x101, vp) {
    pkts.push(p)
  }
  for p in tse_split(0x102, audio_pes) {
    pkts.push(p)
  }
  pkts
}

///|
struct TseReader {
  data : Bytes
  /// 每次读请求 (at, len, 实回字节)
  log : Array[(Int64, Int32, Int32)]
}

///|
impl @moodiainfo.Reader for TseReader with fn length(self : TseReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TseReader with fn read(
  self : TseReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  let n = self.data.length().to_int64()
  if at >= n {
    self.log.push((at, len, 0))
    return b""
  }
  let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  self.log.push((at, len, (stop - at).to_int()))
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
fn tse_reader(data : Bytes) -> TseReader {
  { data, log: [], }
}

///|
fn tse_bytes(rd : TseReader) -> Int64 {
  let mut n = 0L
  for e in rd.log {
    n = n + e.2.to_int64()
  }
  n
}

///|
fn tse_video(
  r : @moodiainfo.Report,
  id : Int32,
) -> @moodiainfo.VideoTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) => if v.id == id { return v }
      _ => ()
    }
  }
  fail("没有视频轨 0x\{id.to_string()}")
}

///|
fn tse_audio(
  r : @moodiainfo.Report,
  id : Int32,
) -> @moodiainfo.AudioTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => if a.id == id { return a }
      _ => ()
    }
  }
  fail("没有音频轨 0x\{id.to_string()}")
}

///|
fn tse_rate(v : @moodiainfo.VideoTrack) -> String {
  match v.frame_rate {
    Some(r) => r.num.to_string() + "/" + r.den.to_string()
    None => "null"
  }
}

///|
/// 读请求区间按 K 的 ts_walk 手推（188）：头窗 16（@0）+ 512（@0）两包；PSI 没在头窗收齐 → 从 376 起读一窗 64 包（到文件尾截短）
fn tse_expect_reads(
  rd : TseReader,
  size~ : Int64,
  head_two_enough~ : Bool,
) -> Unit raise {
  if head_two_enough {
    assert_eq(rd.log.length(), 2)
    assert_eq(rd.log[0], (0L, 16, 16))
    assert_eq(rd.log[1], (0L, 512, 512))
    assert_eq(tse_bytes(rd), 528L)
  } else {
    let want = if size - 376L < 64L * 188L {
      (size - 376L).to_int()
    } else {
      64 * 188
    }
    assert_eq(rd.log.length(), 3)
    assert_eq(rd.log[0], (0L, 16, 16))
    assert_eq(rd.log[1], (0L, 512, 512))
    assert_eq(rd.log[2], (376L, want, want))
    assert_eq(tse_bytes(rd), 528L + want.to_int64())
  }
}

///|
/// 正例常量：mkt_sps(num_units=1, time_scale=20) → 64×64、4:2:0、8 位、逐行、固定帧率 10/1
async test "ts_es1 正例 TS 188：PMT 归属清楚 → 视频从 Annex-B SPS 取尺寸 / 位深 / 色度 / 逐行 / 固定帧率；音频从两帧 AC-3 头取 48000 Hz / 2 声道；读请求区间与接线前同" {
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let f = tse_cat(
    tse_stream(mkt_sps(num_units=1L, time_scale=20L), audio_pes=audio),
  )
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 2)
  let v = tse_video(r, 0x101)
  assert_eq((v.codec, v.codec_id), (Some("h264"), Some("stream_type 0x1B")))
  assert_eq((v.width, v.height), (64, 64))
  assert_eq(v.bit_depth, Some(8))
  assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq(v.interlaced, Some(false))
  assert_eq(tse_rate(v), "10/1")
  assert_eq(v.duration, None)
  let a = tse_audio(r, 0x102)
  assert_eq(
    (a.codec, a.sample_rate, a.channels),
    (Some("ac3"), Some(48000), Some(2)),
  )
  // AC-3 声明码率：两帧互证后的首帧头 → 帧长 × 8 × 采样率 ÷ 1536
  assert_eq(a.bitrate, Some(32000L))
  tse_expect_reads(rd, size=f.length().to_int64(), head_two_enough=false)
}

///|
async test "ts_es1 非固定帧率：SPS VUI fixed_frame_rate_flag=0 → 尺寸等照给，frame_rate 留空" {
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let f = tse_cat(
    tse_stream(
      mkt_sps(num_units=1L, time_scale=20L, fixed=false),
      audio_pes=audio,
    ),
  )
  let r = @moodiainfo.probe(tse_reader(f))
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  assert_eq(v.frame_rate, None)
  assert_eq(v.interlaced, Some(false))
}

///|
async test "ts_es1 M2TS 192：音频走 0xFD + 合法扩展（01 81 71：marker / 长度 1 / extension_flag 0 + ID 0x71）→ 采样率 / 声道照给；视频同；读窗按 192 步长手推" {
  let audio = tse_pes(
    0xFD,
    payload=tse_ac3_frame() + tse_ac3_frame(),
    ext=b"\x01\x81\x71",
  )
  let pkts = tse_stream(
    mkt_sps(num_units=1001L, time_scale=60000L),
    audio_pes=audio,
  )
  let f = tst_m2ts(tse_cat(pkts))
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(true))
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  // 1001/60000 的有理数已约分
  assert_eq(tse_rate(v), "30000/1001")
  let a = tse_audio(r, 0x102)
  assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
  // 头窗 512 = 两包（384）+ 半包；一窗从 384 起、64 包 × 192（文件尾截短）
  assert_eq(rd.log.length(), 3)
  assert_eq(rd.log[2].0, 384L)
  assert_eq(rd.log[2].1, rd.log[2].2)
  assert_eq(tse_bytes(rd), 528L + (f.length().to_int64() - 384L))
}

///|
async test "ts_es1 跨包：SPS 跨第 1/2 包边界（SEI 160 字节把 SPS 头推到 pidx 168，第 1 包只到 169）→ 仍取到；音频帧 2 跨两个有界 PES（首帧 + 次帧头互证）→ 照给" {
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(160),
      mkt_sps(num_units=1L, time_scale=50L),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
  )
  let f1 = tse_ac3_frame()
  let audio = tse_pes(0xBD, payload=f1 + f1[0:30].to_owned()) +
    tse_pes(0xBD, payload=f1[30:].to_owned() + f1)
  let r = @moodiainfo.probe(
    tse_reader(tse_cat(tse_stream(b"", audio_pes=audio, video_pes=Some(video)))),
  )
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  assert_eq(tse_rate(v), "25/1")
  let a = tse_audio(r, 0x102)
  assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
}

///|
async test "ts_es1 伪起始：SEI 里塞假 SPS 起始码（67 42 截断，解析不出）→ 不拿它推，继续到真 SPS" {
  let fake = b"\x06\x01\x03\x80" +
    b"\x00\x00\x01\x67\x42" +
    b"\x00\x00\x01\x68\xCE\x38\x80" +
    Bytes::make(10, 0x00)
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([
      fake,
      mkt_sps(num_units=1L, time_scale=20L),
      b"\x68\xCE\x38\x80",
    ]),
    len=0,
  )
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let r = @moodiainfo.probe(
    tse_reader(tse_cat(tse_stream(b"", audio_pes=audio, video_pes=Some(video)))),
  )
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  assert_eq(tse_rate(v), "10/1")
}

///|
async test "ts_es1 拒绝·连续性中断：视频第 2 包 cc 跳变（SPS 跨包）→ 不拼，尺寸留空；音频正常照给" {
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(160),
      mkt_sps(num_units=1L, time_scale=20L),
      b"\x68\xCE\x38\x80",
    ]),
    len=0,
  )
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in tse_split(0x101, video, cc_jump_at=1) {
    pkts.push(p)
  }
  for p in tse_split(0x102, audio) {
    pkts.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_cat(pkts)))
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height, v.frame_rate), (0, 0, None))
  assert_eq(v.interlaced, None)
  assert_eq(tse_audio(r, 0x102).sample_rate, Some(48000))
}

///|
async test "ts_es1 拒绝·无关 PID / 错 stream_id / PID 撞 PMT：SPS 发在不在 PMT 的 PID、视频 PID 里是 0xBD、音频 PID 里是 0xE0、或 PMT 把视频指到自己的 PID → 都不填，轨照旧" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let annex = tse_annexb([sps, b"\x68\xCE\x38\x80"])
  let base : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  // 1) SPS 在无关 PID 0x200
  let pk1 : Array[Bytes] = []
  for p in base {
    pk1.push(p)
  }
  for p in tse_split(0x200, tse_pes(0xE0, payload=annex, len=0)) {
    pk1.push(p)
  }
  let r1 = @moodiainfo.probe(tse_reader(tse_cat(pk1)))
  assert_eq((tse_video(r1, 0x101).width, tse_video(r1, 0x101).height), (0, 0))
  assert_eq(tse_audio(r1, 0x102).sample_rate, None)
  // 2) 视频 PID 0x101 里是 0xBD；音频 PID 0x102 里是 0xE0
  let pk2 : Array[Bytes] = []
  for p in base {
    pk2.push(p)
  }
  for p in tse_split(0x101, tse_pes(0xBD, payload=annex)) {
    pk2.push(p)
  }
  for
    p in tse_split(
      0x102,
      tse_pes(0xE0, payload=tse_ac3_frame() + tse_ac3_frame(), len=0),
    ) {
    pk2.push(p)
  }
  let r2 = @moodiainfo.probe(tse_reader(tse_cat(pk2)))
  assert_eq((tse_video(r2, 0x101).width, tse_video(r2, 0x101).height), (0, 0))
  assert_eq(
    (tse_audio(r2, 0x102).sample_rate, tse_audio(r2, 0x102).channels),
    (None, None),
  )
  // 3) PMT 把视频指到自己的 PID 0x0100（撞 PID）：本质流不建、不填；PSI 照旧
  let pmt_hit = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=[
    (0x1B, 0x0100, b""),
    (0x81, 0x102, tar_reg_ac3()),
  ])
  let pk3 : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt_hit),
  ]
  for p in tse_split(0x0100, tse_pes(0xE0, payload=annex, len=0), cc0=1) {
    pk3.push(p)
  }
  for
    p in tse_split(
      0x102,
      tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame()),
    ) {
    pk3.push(p)
  }
  let r3 = @moodiainfo.probe(tse_reader(tse_cat(pk3)))
  assert_eq(r3.tracks.length(), 2)
  assert_eq((tse_video(r3, 0x100).width, tse_video(r3, 0x100).height), (0, 0))
  assert_eq(tse_audio(r3, 0x102).sample_rate, Some(48000))
}

///|
/// 跨包视频 PES（SEI 160 → SPS 跨第 1/2 包），可带 PES 层加扰（byte6 bit 5–4）、byte6 其它位、ES_rate 可选头
fn tse_video_pes(pes_scramble : Bool) -> Bytes {
  tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(160),
      mkt_sps(num_units=1L, time_scale=20L),
      b"\x68\xCE\x38\x80",
    ]),
    len=0,
    pes_scramble~,
  )
}

///|
fn tse_video_b6(
  byte6 : Int32,
  es_rate~ : Bool = false,
  es_rate_body_missing~ : Bool = false,
) -> Bytes {
  tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(160),
      mkt_sps(num_units=1L, time_scale=20L),
      b"\x68\xCE\x38\x80",
    ]),
    len=0,
    byte6~,
    es_rate~,
    es_rate_body_missing~,
  )
}

///|
/// 空包 → PAT → PMT 后接给定包，走公开 probe
async fn tse_probe_after(extra : Array[Bytes]) -> @moodiainfo.Report {
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in extra {
    pk.push(p)
  }
  @moodiainfo.probe(tse_reader(tse_cat(pk)))
}

///|
async test "ts_es1 拒绝·加扰 / 传输错误 / discontinuity：视频首包 TS 层加扰或带错误位、或 PES 层加扰 → 不填；适配段 discontinuity 的续包 → 不拼" {
  let video = tse_video_pes(false)
  // 1) 首包 TS 层加扰
  let r1 = tse_probe_after(tse_split(0x101, video, scramble_at=0))
  assert_eq((tse_video(r1, 0x101).width, tse_video(r1, 0x101).height), (0, 0))
  // 2) 第 2 包带传输错误位
  let r2 = tse_probe_after(tse_split(0x101, video, tei_at=1))
  assert_eq((tse_video(r2, 0x101).width, tse_video(r2, 0x101).height), (0, 0))
  // 3) PES 层加扰（PES_scrambling_control ≠ 0 在 byte6 bit 5–4，TS 层未加扰）→ 不填
  let r3 = tse_probe_after(tse_split(0x101, tse_video_pes(true)))
  assert_eq((tse_video(r3, 0x101).width, tse_video(r3, 0x101).height), (0, 0))
  // 3b) ts_ps_fix1 勘误对照：byte6 = 90 / A0 / B0 = 加扰 01 / 10 / 11 → 不填；88（优先级）/ 84（对齐位）不加扰 → 照给；C00（'11' 非 '10'）→ 不填
  let r90 = tse_probe_after(tse_split(0x101, tse_video_b6(0x90)))
  assert_eq((tse_video(r90, 0x101).width, tse_video(r90, 0x101).height), (0, 0))
  let ra0 = tse_probe_after(tse_split(0x101, tse_video_b6(0xA0)))
  assert_eq((tse_video(ra0, 0x101).width, tse_video(ra0, 0x101).height), (0, 0))
  let rb0 = tse_probe_after(tse_split(0x101, tse_video_b6(0xB0)))
  assert_eq((tse_video(rb0, 0x101).width, tse_video(rb0, 0x101).height), (0, 0))
  let r88 = tse_probe_after(tse_split(0x101, tse_video_b6(0x88)))
  assert_eq(
    (tse_video(r88, 0x101).width, tse_video(r88, 0x101).height),
    (64, 64),
  )
  let r84 = tse_probe_after(tse_split(0x101, tse_video_b6(0x84)))
  assert_eq(
    (tse_video(r84, 0x101).width, tse_video(r84, 0x101).height),
    (64, 64),
  )
  let rc0 = tse_probe_after(tse_split(0x101, tse_video_b6(0xC0)))
  assert_eq((tse_video(rc0, 0x101).width, tse_video(rc0, 0x101).height), (0, 0))
  // 3c) ES_rate 可选头：合法（flags 0x10 + 头长含 3 字节体）→ 照给；标志置位但无体（80 10 00 形态）→ 可选头长度与标志不符，不填
  let rer = tse_probe_after(tse_split(0x101, tse_video_b6(0x80, es_rate=true)))
  assert_eq(
    (tse_video(rer, 0x101).width, tse_video(rer, 0x101).height),
    (64, 64),
  )
  let rerm = tse_probe_after(
    tse_split(0x101, tse_video_b6(0x80, es_rate_body_missing=true)),
  )
  assert_eq(
    (tse_video(rerm, 0x101).width, tse_video(rerm, 0x101).height),
    (0, 0),
  )
  // 3d / 3e（音频 0xBD / 0xFD 的加扰口径）拆成独立测试，便于在未修版上各自反证
  // 4) 第 2 包适配段 discontinuity（afc 11，afl 1，标志 0x80）→ 负载同第 2 片
  let parts = tse_split(0x101, video)
  let pay2 = parts[1][4:188].to_owned()
  let head = Bytes::from_array([0x47, 0x01, 0x01, 0x31, 0x01, 0x80])
  let d = Bytes::makei(188, fn(i) {
    if i < 6 {
      head[i]
    } else if i < 6 + pay2.length() {
      pay2[i - 6]
    } else {
      (255).to_byte()
    }
  })
  let pk4 : Array[Bytes] = [parts[0], d]
  for i in 2..<parts.length() {
    pk4.push(parts[i])
  }
  let r4 = tse_probe_after(pk4)
  assert_eq((tse_video(r4, 0x101).width, tse_video(r4, 0x101).height), (0, 0))
}

///|
async test "ts_es1 拒绝·同计数冲突重复：同 cc 的第 2 包前 8 字节同、后半不同（整负载比较）→ 当冲突，不拼；整段相同的原样重复才丢掉" {
  // SPS 跨第 2/3 包（SEI 334 把 SPS 头推到 pidx 342，第 2 包只到 354），IDR 220 字节把 PES 撑到 4 包：
  // 第 3 包同计数冲突时 SPS 还没收齐 → 不拼
  let video = tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(334),
      mkt_sps(num_units=1L, time_scale=20L),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21" + Bytes::make(220, 0x00),
    ]),
    len=0,
  )
  let parts = tse_split(0x101, video)
  assert_eq(parts.length(), 4)
  // 把第 3 包改成与第 2 包同 cc（2 → 1），前 8 字节相同、末字节改掉
  let p3 = parts[2]
  let p3c = Bytes::makei(188, fn(i) {
    if i == 3 {
      (17).to_byte()
    } else if i == 187 {
      (0).to_byte()
    } else {
      p3[i]
    }
  })
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
    parts[0],
    parts[1],
    p3c,
  ]
  let r = @moodiainfo.probe(tse_reader(tse_cat(pk)))
  assert_eq((tse_video(r, 0x101).width, tse_video(r, 0x101).height), (0, 0))
  // 对照：第 3 包整段与第 2 包完全相同（原样重复）→ 丢掉，后面的续包继续 → 仍取不到（因为缺了第 3 片）
  let pk2 : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
    parts[0],
    parts[1],
    parts[1],
  ]
  let r2 = @moodiainfo.probe(tse_reader(tse_cat(pk2)))
  assert_eq((tse_video(r2, 0x101).width, tse_video(r2, 0x101).height), (0, 0))
}

///|
/// 给定音频 PES（默认 TS，可 M2TS）接到正例流里走 probe，断言音频采样率 / 声道留空
async fn tse_no_audio(sps : Bytes, a : Bytes, m2ts : Bool) -> Unit {
  let pkts = tse_stream(sps, audio_pes=a)
  let f = if m2ts { tst_m2ts(tse_cat(pkts)) } else { tse_cat(pkts) }
  let r = @moodiainfo.probe(tse_reader(f))
  assert_eq(
    (tse_audio(r, 0x102).sample_rate, tse_audio(r, 0x102).channels),
    (None, None),
  )
}

///|
async test "ts_es1 拒绝·音频单帧 / 次帧头不符 / 0xFD 扩展错（无扩展、F1、长度 0、长度 2 越界）/ 0xBD 子流前缀 / 音频零长度 / PTS marker 错：采样率声道一律留空" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let two = tse_ac3_frame() + tse_ac3_frame()
  // 1) 只有 1 帧（有界 PES 声明长度只够 1 帧）；视频照给
  let a1 = tse_pes(0xBD, payload=tse_ac3_frame())
  let r1 = @moodiainfo.probe(tse_reader(tse_cat(tse_stream(sps, audio_pes=a1))))
  assert_eq(
    (tse_audio(r1, 0x102).sample_rate, tse_audio(r1, 0x102).channels),
    (None, None),
  )
  assert_eq(tse_video(r1, 0x101).width, 64)
  // 2) 次帧 fscod 不同（44.1k）
  tse_no_audio(
    sps,
    tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame(fscod=1)),
    false,
  )
  // 3) 0xFD 没有扩展段
  tse_no_audio(sps, tse_pes(0xFD, payload=two), true)
  // 4) 0xFD 扩展 stream_id_extension_flag=1（F1：高位置 1，后 7 位不是 ID）
  tse_no_audio(sps, tse_pes(0xFD, payload=two, ext=b"\x01\x81\xF1"), true)
  // 5) 0xFD 扩展长度 0（marker 1 + 长度 0）
  tse_no_audio(sps, tse_pes(0xFD, payload=two, ext=b"\x01\x80"), true)
  // 6) 0xFD 扩展声明 2 字节但只给 1 字节（头长 3 含不下）
  tse_no_audio(sps, tse_pes(0xFD, payload=two, ext=b"\x01\x82\x71"), true)
  // 7) 0xBD 负载是 PS/DVD 式子流前缀再 0B77 → 同步字不在负载首，不认
  tse_no_audio(
    sps,
    tse_pes(0xBD, payload=b"\x80\x00\x00\x03\x08\x00\x01\x00\x02" + two),
    false,
  )
  // 8) 音频 PES_packet_length = 0（只许视频）→ 不认
  tse_no_audio(sps, tse_pes(0xBD, payload=two, len=0), false)
  // 9) 音频 PTS marker 位错 → 不认
  tse_no_audio(
    sps,
    tse_pes(0xBD, payload=two, pts=Some(126000L), bad_pts=true),
    false,
  )
  // 10) 视频 PTS marker 位错 → 视频不填，音频照给
  let vb = tse_pes(
    0xE0,
    payload=tse_annexb([sps, b"\x68\xCE\x38\x80"]),
    len=0,
    pts=Some(90000L),
    bad_pts=true,
  )
  let r10 = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tse_stream(
          sps,
          audio_pes=tse_pes(0xBD, payload=two),
          video_pes=Some(vb),
        ),
      ),
    ),
  )
  assert_eq(
    (tse_video(r10, 0x101).width, tse_audio(r10, 0x102).sample_rate),
    (0, Some(48000)),
  )
}

///|
async test "ts_es1 拒绝·截断 / 短读：PES 头之后数据不够（文件尾半包、读失败）→ 轨照旧、字段留空；失步不崩" {
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let whole = tse_cat(
    tse_stream(mkt_sps(num_units=1L, time_scale=20L), audio_pes=audio),
  )
  // 1) 截在视频第 1 包中间（SPS 跨包，没收齐）
  let cut = whole[0:188 * 3 + 100].to_owned()
  let r1 = @moodiainfo.probe(tse_reader(cut))
  assert_eq((tse_video(r1, 0x101).width, tse_video(r1, 0x101).height), (0, 0))
  assert_eq(tse_audio(r1, 0x102).codec, Some("ac3"))
  // 2) 第 3 次读（一窗，从 376 起）抛 Io → 沿既有口径向上抛（ts_test 同例），没有报告可谈
  let rd = tst_reader(whole)
  rd.fail_from = 376L
  let mut hit = false
  try {
    ignore(@moodiainfo.probe(rd))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(_) => hit = true
    _ => fail("expected Io")
  }
  assert_true(hit)
}

///|
async test "ts_es1 映射变化·采信后 PMT 新版本 / 变歧义：已写的字段撤回（版本变 → 流表换新、字段空；另一节目也列了同 PID → 歧义、两边都空），且不重新采信" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let annex = tse_annexb([sps, b"\x68\xCE\x38\x80"])
  let video_pkts = tse_split(0x101, tse_pes(0xE0, payload=annex, len=0))
  let audio_pkts = tse_split(
    0x102,
    tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame()),
  )
  // 1) 采信后同节目 PMT 版本 1 到达 → 流表换新，字段空、不重新采信
  let pk1 : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in video_pkts {
    pk1.push(p)
  }
  for p in audio_pkts {
    pk1.push(p)
  }
  pk1.push(tst_null_packet())
  pk1.push(
    tse_psi(
      0x0100,
      1,
      tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[
        (0x1B, 0x101, b""),
        (0x81, 0x102, tar_reg_ac3()),
      ]),
    ),
  )
  for p in video_pkts {
    pk1.push(p)
  }
  let r1 = @moodiainfo.probe(tse_reader(tse_cat(pk1)))
  assert_eq(
    (tse_video(r1, 0x101).width, tse_audio(r1, 0x102).sample_rate),
    (0, None),
  )
  // 2) 采信后另一个节目（PAT 列节目 2 → PMT 0x0200）也把 0x101 列为流 → 歧义，两边都空
  let pat2 = tar_section(tst_hex("00B0111234C100000001E1000002E200"))
  let pk2 : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, pat2),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in video_pkts {
    pk2.push(p)
  }
  let pre = @moodiainfo.probe(tse_reader(tse_cat(pk2)))
  assert_eq(pre.tracks.length(), 2)
  assert_eq(tse_video(pre, 0x101).width, 64)
  pk2.push(
    tse_psi(
      0x0200,
      0,
      tar_pmt(program=2, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101, b"")]),
    ),
  )
  let r2 = @moodiainfo.probe(tse_reader(tse_cat(pk2)))
  // 节目 1 的两条 + 节目 2 的一条（同 PID 0x101）
  assert_eq(r2.tracks.length(), 3)
  for t in r2.tracks {
    match t {
      @moodiainfo.Track::Video(v) => assert_eq((v.id, v.width), (0x101, 0))
      @moodiainfo.Track::Audio(a) => assert_eq(a.id, 0x102)
      _ => fail("应是视频 / 音频轨")
    }
  }
}

///|
async test "ts_es1 读请求与字节预算：本质流头接线不增加任何读——有 / 无本质流包（等长、载荷换空包）的两次 probe 读请求区间与实回字节完全相同" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let yes = tse_stream(sps, audio_pes=audio)
  let nulls = tst_null_packet()
  while yes.length() < 70 {
    yes.push(nulls)
  }
  let without : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  while without.length() < 70 {
    without.push(nulls)
  }
  let f1 = tse_cat(yes)
  let f2 = tse_cat(without)
  assert_eq(f1.length(), f2.length())
  let rd1 = tse_reader(f1)
  let r1 = @moodiainfo.probe(rd1)
  let rd2 = tse_reader(f2)
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(tse_video(r1, 0x101).width, 64)
  assert_eq(tse_video(r2, 0x101).width, 0)
  // 原断言：r1.tags.length() == r2.tags.length()（ts_es 头接线不加标签）。ts_timing_joint1 起 pes 标签只给**有包**的绑定 PID：
  // without 文件没有本质流包 → 3 条（tsid / program / ts_packet_stats）；yes 文件多出的恰是两条绑定本质流的 pes 标签（键名下面精确核）。
  // 读请求区间与实回字节的断言（下面）照跑、一条不动
  assert_eq(r2.tags.length(), 3)
  assert_eq(r1.tags.length(), 5)
  let keys1 : Array[String] = []
  let keys2 : Array[String] = []
  for t in r1.tags {
    keys1.push(t.key)
  }
  for t in r2.tags {
    keys2.push(t.key)
  }
  assert_eq(keys1, [
    "transport_stream_id", "program 1", "ts_packet_stats", "pes 0x101", "pes 0x102",
  ])
  assert_eq(keys2, ["transport_stream_id", "program 1", "ts_packet_stats"])
  // 头窗 16 + 512 + 首窗 12032（从 376 起）两次完全相同；之后有本质流包的文件继续扫到文件尾（载荷事实：帧数据字节 / PTS 跨度），
  // 没有本质流的在 PSI 收齐处停：yes 多读剩下的 752 字节到 13160，without 的读请求只有前三次
  assert_eq(rd2.log.length(), 3)
  assert_eq(rd1.log.length(), 4)
  for i in 0..<3 {
    assert_eq(rd1.log[i], rd2.log[i])
  }
  assert_eq(rd1.log[3], (12408L, 752, 752))
  assert_eq(tse_bytes(rd1), 12560L + 752L)
  assert_eq(tse_bytes(rd2), 12560L)
}

///|
async test "ts_es1 对照·头两包即齐不追读：PAT、PMT 在前两包 → PSI 在头窗收齐、不再读一窗，后面的本质流包根本没读到 → 无新字段，读请求只有 16 + 512" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let annex = tse_annexb([sps, b"\x68\xCE\x38\x80"])
  let pkts : Array[Bytes] = [
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for p in tse_split(0x101, tse_pes(0xE0, payload=annex, len=0)) {
    pkts.push(p)
  }
  for
    p in tse_split(
      0x102,
      tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame()),
    ) {
    pkts.push(p)
  }
  let f = tse_cat(pkts)
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 2)
  assert_eq((tse_video(r, 0x101).width, tse_video(r, 0x101).height), (0, 0))
  assert_eq(tse_audio(r, 0x102).sample_rate, None)
  tse_expect_reads(rd, size=f.length().to_int64(), head_two_enough=true)
}

///|
async test "ts_es1 真实样本的 SPS 字节（C 的 testsrc2 320×240：67 42 C00 0D D9 01 41 FB 01 10 00 00 03 00 10 00 00 03 03 20 F1 42 A4 80）：尺寸 320×240、8 位、4:2:0、逐行；帧率按 SPS 自身声明（由 avc_parse_sps 对该 NAL 的输出钉值，不按样本名）" {
  let sps = tst_hex("6742C00DD90141FB011000000300100000030320F142A480")
  let audio = tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
  let r = @moodiainfo.probe(
    tse_reader(tse_cat(tse_stream(sps, audio_pes=audio))),
  )
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (320, 240))
  assert_eq(v.bit_depth, Some(8))
  assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq(v.interlaced, Some(false))
  // avc_parse_sps 对该 NAL 的输出：无 VUI 固定帧率 → 留空（白盒 ts_es_wbtest 同字节钉值 frame_rate=none）
  assert_eq(tse_rate(v), "null")
}

///|
async test "ts_es1 PES 层加扰·音频 0xBD（ts_ps_fix1 勘误：加扰在 byte6 bit 5–4）：B0（01）/ 90 / A0 → 采样率空；88（优先级）/ 84（对齐位）→ 照给；ES_rate 可选头合法 → 照给、标志置位无体 → 空" {
  let two = tse_ac3_frame() + tse_ac3_frame()
  for b6 in [0xB0, 0x90, 0xA0] {
    let r = tse_probe_after(
      tse_split(0x102, tse_pes(0xBD, payload=two, byte6=b6)),
    )
    assert_eq(tse_audio(r, 0x102).sample_rate, None, msg="byte6 \{b6}")
  }
  for b6 in [0x88, 0x84] {
    let r = tse_probe_after(
      tse_split(0x102, tse_pes(0xBD, payload=two, byte6=b6)),
    )
    assert_eq(tse_audio(r, 0x102).sample_rate, Some(48000), msg="byte6 \{b6}")
  }
  let rer = tse_probe_after(
    tse_split(0x102, tse_pes(0xBD, payload=two, es_rate=true)),
  )
  assert_eq(tse_audio(rer, 0x102).sample_rate, Some(48000))
  let rerm = tse_probe_after(
    tse_split(0x102, tse_pes(0xBD, payload=two, es_rate_body_missing=true)),
  )
  assert_eq(tse_audio(rerm, 0x102).sample_rate, None)
}

///|
async test "ts_es1 PES 层加扰·音频 M2TS 0xFD + 合法扩展（01 81 71）：B0 → 采样率空；88 → 照给（三种 sid 0xE0 / 0xBD / 0xFD 的反证齐）" {
  let sps = mkt_sps(num_units=1L, time_scale=20L)
  let two = tse_ac3_frame() + tse_ac3_frame()
  tse_no_audio(
    sps,
    tse_pes(0xFD, payload=two, ext=b"\x01\x81\x71", byte6=0xB0),
    true,
  )
  let fd_ok = tse_stream(
    sps,
    audio_pes=tse_pes(0xFD, payload=two, ext=b"\x01\x81\x71", byte6=0x88),
  )
  let rfd = @moodiainfo.probe(tse_reader(tst_m2ts(tse_cat(fd_ok))))
  assert_eq(tse_audio(rfd, 0x102).sample_rate, Some(48000))
}
