///|
// ts_eac3_test.mbt — TS 的 E-AC-3（stream_type 0x87 + ES 级注册描述符 "EAC3"）出音频轨 codec eac3，
// 并沿 PES 载荷数帧（帧长按每帧 frmsiz、块数按 numblkscod）：时长 / 采样数 / 实测码率。黑盒经公开 probe。
// 依据：ffmpeg 9.0.2 mpegtsenc 对 E-AC-3 写 stream_type 0x87 + 05 04 45 41 43 33（样本 ts_multi_h264_hevc_ac3_eac3.ts）；
// ATSC A/52 Annex G / ETSI TS 102 366 4.3.1：sync 0x0B77、strmtyp 2、substreamid 3、frmsiz 11、fscod 2、
// numblkscod 2（0 → 6 块、1 → 3、2 → 2、3 → 1）、acmod 3、lfeon 1、bsid 5（11–16）。

///|
/// E-AC-3 注册描述符：05 04 45 41 43 33
fn tee_reg_eac3() -> Bytes {
  tst_hex("050445414333")
}

///|
/// 一个 E-AC-3 同步帧：帧长 (frmsiz + 1) × 2、strmtyp 0（独立子流）、substreamid 0、fscod 0（48 kHz）、
/// numblkscod（nb）→ 每帧块数 [1, 2, 3, 6][nb]、acmod 2（双声道）、lfeon 0、bsid 16；其余填 0xA5 起的递增字节
fn tee_frame(nb : Int32, frmsiz : Int32) -> Bytes {
  let len : Int32 = (frmsiz + 1) * 2
  let head = Bytes::makei(6, fn(k) {
    if k == 0 {
      0x0B
    } else if k == 1 {
      0x77
    } else if k == 2 {
      ((frmsiz >> 8) & 0x07).to_byte()
    } else if k == 3 {
      (frmsiz & 0xFF).to_byte()
    } else if k == 4 {
      ((nb & 0x03) << 4).to_byte()
    } else {
      0x80
    }
  })
  head + Bytes::makei(len - 6, fn(i) { ((i & 0x3F) + 0xA5).to_byte() })
}

///|
/// 一条 TS 包（188 字节，仅载荷；pusi / cc 由调用方给）
fn tee_packet(pid : Int32, pusi : Bool, cc : Int32, payload : Bytes) -> Bytes {
  let flags : Int32 = if pusi { 0x40 } else { 0x00 }
  let hdr = Bytes::from_array([
    0x47,
    (flags | ((pid >> 8) & 0x1F)).to_byte(),
    (pid & 0xFF).to_byte(),
  ])
  let pad : Int32 = 184 - payload.length()
  if pad == 0 {
    // afc = 01：只有载荷
    hdr + Bytes::from_array([(0x10 | (cc & 0x0F)).to_byte()]) + payload
  } else {
    // afc = 11：适配字段 + 载荷；适配字段 = 长度 1 字节 + flags 0x00 + 0xFF 填充（pad ≥ 1 时至少 1 字节长度）
    let afl : Int32 = pad - 1
    let af = Bytes::from_array([afl.to_byte()]) +
      Bytes::makei(afl, fn(k) { if k == 0 { 0x00 } else { 0xFF } })
    hdr + Bytes::from_array([(0x30 | (cc & 0x0F)).to_byte()]) + af + payload
  }
}

///|
/// 把一段 PES（头 + 载荷）按 184 字节切片装进同一 PID 的包；首包 pusi，连续计数 0 起递增
fn tee_pes_packets(
  pid : Int32,
  payload : Bytes,
  cc_start~ : Int32,
) -> (Bytes, Int32) {
  let mut out = b""
  let mut cc = cc_start
  let mut pusi = true
  let mut i = 0
  while i < payload.length() {
    let j = if i + 184 < payload.length() { i + 184 } else { payload.length() }
    out = out + tee_packet(pid, pusi, cc, payload[i:j].to_owned())
    pusi = false
    cc = (cc + 1) & 0x0F
    i = j
  }
  (out, cc)
}

///|
/// PES（private_stream_1 0xBD）：带 PTS（flags 0x80，PTS 0），长度精确闭合
fn tee_pes(frames : Bytes) -> Bytes {
  let body = Bytes::from_array([0x80, 0x80, 0x05, 0x21, 0x00, 0x01, 0x00, 0x01])
  // PES_packet_length = 长度字段之后的字节数（头数据 + 载荷）
  let plen = body.length() + frames.length()
  Bytes::from_array([0x00, 0x00, 0x01, 0xBD]) +
  Bytes::from_array([((plen >> 8) & 0xFF).to_byte(), (plen & 0xFF).to_byte()]) +
  body +
  frames
}

///|
/// 63 帧 × 6 块（numblkscod 3）= 378 块 = 96768 采样 = 2.016 s
fn tee_63_frames() -> Bytes {
  let mut frames = b""
  for _i in 0..<63 {
    frames = frames + tee_frame(3, 127)
  }
  frames
}

///|

///|
/// 把若干帧按每条 PES `per` 帧切开装包（帧不跨 PES；每条 PES 长度精确闭合），PES 之间夹空包
fn tee_es_stream(pid : Int32, frames : Bytes, per : Int32) -> Bytes {
  // 同一 PID 的连续计数跨 PES 连续递增（真实复用器如此；每条 PES 重起会被判不连续）
  let mut out = b""
  let mut i = 0
  let mut cc = 0
  while i < frames.length() {
    let j = if i + per * 256 < frames.length() {
      i + per * 256
    } else {
      frames.length()
    }
    let (pkts, next) = tee_pes_packets(
      pid,
      tee_pes(frames[i:j].to_owned()),
      cc_start=cc,
    )
    out = out + pkts + tar_null()
    cc = next
    i = j
  }
  out
}

///|
fn tee_audio(
  r : @moodiainfo.Report,
  id : Int32,
) -> @moodiainfo.AudioTrack raise {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => if a.id == id { return a }
      _ => ()
    }
  }
  fail("没有音频轨 id=\{id}")
}

///|
fn tee_is_data(r : @moodiainfo.Report, id : Int32) -> Bool {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Data(d) => if d.id == id { return true }
      _ => ()
    }
  }
  false
}

///|
async test "eac3 正例：0x87 + ES 级 05 04 45 41 43 33 → 音频轨 codec eac3、codec_id 原始事实、语言 fra；63 帧（每帧 6 块）跨多条 PES 沿载荷计数 → 采样数 / 时长 / 实测码率；同一 PMT 里 0x87 无注册 / 0x81+EAC3 / 0x87+AC-3 / 双 EAC3 / 尾巴孤立字节 都是数据轨" {
  let frames = tee_63_frames()
  let streams : Array[(Int32, Int32, Bytes)] = [
    (0x87, 0x201, tee_reg_eac3() + tar_lang("fra")),
    (0x87, 0x202, b""),
    (0x81, 0x203, tee_reg_eac3()),
    (0x87, 0x204, tar_reg_ac3()),
    (0x87, 0x205, tee_reg_eac3() + tee_reg_eac3()),
    (0x87, 0x206, tee_reg_eac3() + b"\x00"),
  ]
  // 每条 PES 8 帧（末条 7 帧；单条 PES 载荷 ≤ 2048 字节，与真实文件同一量级），帧不跨 PES 边界，链按连续流
  let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams~),
    ) +
    tee_es_stream(0x201, frames, 8)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.tracks.length(), 6)
  let a = tee_audio(r, 0x201)
  assert_eq(a.codec, Some("eac3"))
  assert_eq(a.codec_id, Some("stream_type 0x87, registration EAC3"))
  assert_eq(a.language, Some("fra"))
  assert_eq(a.sample_rate, Some(48000))
  assert_eq(a.channels, Some(2))
  assert_eq(a.samples, Some(96768L))
  assert_eq(a.duration, Some({ units: 96768, timescale: 48000, }))
  // 实测码率：63 × 256 字节 × 8 ÷ 2.016 s = 64000
  assert_eq(a.bitrate, Some(64000L))
  for id in [0x202, 0x203, 0x204, 0x205, 0x206] {
    assert_true(tee_is_data(r, id), msg="id \{id} 应是数据轨")
  }
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains(
      "\"codec\":\"eac3\",\"codec_id\":\"stream_type 0x87, registration EAC3\"",
    ),
    msg=j,
  )
}

///|
async test "eac3 链反例：第二帧同步字坏 / bsid 不在 11–16 / fscod 中途变 / 声明的帧长让下一帧头不在预期位置 → 链断：采样数 / 时长 / 码率留空，轨照出（codec eac3、采样率 / 声道来自首帧头）；正常两帧 → 3072 采样" {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x87, 0x201, tee_reg_eac3())]
  let bad_second = [
    ("sync", Bytes::from_array([0x0B, 0x78, 0x07, 0xF0, 0x30, 0x80])),
    ("bsid", Bytes::from_array([0x0B, 0x77, 0x07, 0xF0, 0x30, 0x40])),
    ("fscod", Bytes::from_array([0x0B, 0x77, 0x07, 0xF0, 0x70, 0x80])),
    ("strmtyp", Bytes::from_array([0x0B, 0x77, 0x47, 0xF0, 0x30, 0x80])),
  ]
  // 首条 PES 8 帧：前 7 帧完好（两帧互证成立 → 采样率 / 声道有），第 8 帧头坏 → 链断
  for (name, head) in bad_second {
    let mut frames = b""
    for _i in 0..<7 {
      frames = frames + tee_frame(3, 127)
    }
    let frames = frames + head + Bytes::makei(250, fn(_) { 0x00 })
    let f = tst_psi_packet(0x0000, 0, tar_pat1()) +
      tst_psi_packet(
        0x0100,
        0,
        tar_pmt(program=1, version=0, pcr_pid=0x100, streams~),
      ) +
      tee_es_stream(0x201, frames, 8) +
      tar_null()
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
    let a = tee_audio(r, 0x201)
    assert_eq(a.codec, Some("eac3"), msg=name)
    assert_eq(a.sample_rate, Some(48000), msg=name)
    assert_eq(a.channels, Some(2), msg=name)
    assert_true(a.samples is None, msg=name)
    assert_true(a.duration is None, msg=name)
    assert_true(a.bitrate is None, msg=name)
  }
  // 帧长与声明不符：第二帧 frmsiz 126（254 字节），第三帧按首帧的 256 节奏放 → 第三帧头落在第二帧体内 → 链断
  let mut mismatch = b""
  for _i in 0..<7 {
    mismatch = mismatch + tee_frame(3, 127)
  }
  let mismatch = mismatch + tee_frame(3, 126) + tee_frame(3, 127) + b"\x00\x00"
  let f3 = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams~),
    ) +
    tee_es_stream(0x201, mismatch, 8) +
    tar_null()
  let a3 = tee_audio(@moodiainfo.probe(@moodiainfo.memory_reader(f3)), 0x201)
  assert_true(a3.samples is None)
  // 对照：两帧链完整 → 2 × 1536 = 3072
  let good = tee_frame(3, 127) + tee_frame(3, 127)
  let f4 = tst_psi_packet(0x0000, 0, tar_pat1()) +
    tst_psi_packet(
      0x0100,
      0,
      tar_pmt(program=1, version=0, pcr_pid=0x100, streams~),
    ) +
    tee_es_stream(0x201, good, 8) +
    tar_null()
  let a4 = tee_audio(@moodiainfo.probe(@moodiainfo.memory_reader(f4)), 0x201)
  assert_eq(a4.samples, Some(3072L))
}
