///|
// TS/M2TS 的 ADTS AAC 采样率与声道黑盒：只走公开 probe。
// 依据（本地原文 h222_2014.txt）：Table 2-34（:3902）stream_type 0x0F = "ISO/IEC 13818-7 Audio with ADTS transport syntax"、0x11 = LATM（不碰）；
// stream_id 表（:2970–2971）`110x xxxx`（0xC0–0xDF）= 13818-3 / 11172-3 / 13818-7 / 14496-3 音频；PES_packet_length 音频非零（2.4.3.7，ts_es 口径）。
// 口径：PMT 归属清楚（唯一 PAT/PMT、PID 唯一）且 stream_type 恰 0x0F 的流 → 同 PID 首个可信 PES（sid 0xC0–0xDF、有界、头合规、连续计数 / 加扰 / discontinuity 都过）
// → 负载起点处用既有 adts_parse_header 核首帧头 → 帧长 → 次帧头（采样率 / 声道配置 / profile 同），两帧都完整落在已收负载里（不借声明尾外的字节、不跨断点）
// → 只报头级采样率与声道：channel_configuration 1–6 同值、7 = 8、0 = 不猜（None）。0x11 / 错 stream_id / 零长度 / 缺帧 / CRC 头不全 / 变参 / 适配字段错 / 加扰 / 断点 /
// 连续性冲突 / PMT 换版或歧义 / 截短 / 短读 → 字段留空、轨照旧；AVC / AC-3 既有结果不受影响。不推时长 / 采样数 / 位深 / 码率，不校验 CRC 值。
// 夹具复用：ts_es_test.mbt（tse_pes / tse_split / tse_reader / tse_video / tse_audio）、ts_ac3reg_test.mbt（tar_pat1 / tar_pmt / tar_reg_ac3）、
// mkv_timing_test.mbt（mkt_sps）、ts_test.mbt（tst_packet / tst_null_packet / tst_m2ts）。

///|
/// ADTS 帧：固定头 7 字节（profile 默认 1 = LC、ID 位默认 0（MPEG-4）、层位 00、protection_absent 按 has_crc 取反、1–4 块、buffer_fullness 全 1）+ 可选头 CRC 2 + 零数据
fn tad_frame(
  sf_idx : Int32,
  ch_cfg : Int32,
  frame_len~ : Int32 = 200,
  blocks~ : Int32 = 1,
  has_crc~ : Bool = false,
  id_bit~ : Int32 = 0,
  profile~ : Int32 = 1,
) -> Bytes {
  let b1 = 0xF0 | ((id_bit & 1) << 3) | (if has_crc { 0 } else { 1 })
  let b2 = ((profile & 3) << 6) | ((sf_idx & 0xF) << 2) | ((ch_cfg >> 2) & 1)
  let b3 = ((ch_cfg & 3) << 6) | ((frame_len >> 11) & 3)
  let b4 = (frame_len >> 3) & 0xFF
  let b5 = ((frame_len & 7) << 5) | 0x1F
  let b6 = 0xFC | ((blocks - 1) & 3)
  let crc = if has_crc { Bytes::from_array([0xDE, 0xAD]) } else { b"" }
  Bytes::from_array([
    0xFF,
    b1.to_byte(),
    b2.to_byte(),
    b3.to_byte(),
    b4.to_byte(),
    b5.to_byte(),
    b6.to_byte(),
  ]) +
  crc +
  Bytes::make(frame_len - 7 - crc.length(), 0x00)
}

///|
/// 两帧一致的 ADTS 负载（默认 48 kHz / 2 声道 / 每帧 200 B）
fn tad_payload(
  sf_idx~ : Int32 = 3,
  ch_cfg~ : Int32 = 2,
  frame_len~ : Int32 = 200,
) -> Bytes {
  tad_frame(sf_idx, ch_cfg, frame_len~) + tad_frame(sf_idx, ch_cfg, frame_len~)
}

///|
/// PMT 节目 1（PCR 0x100）：AVC 0x101 + ADTS AAC（0x0F）0x102；可选再加 0x81 + AC-3 注册 0x103
fn tad_pmt(
  version~ : Int32 = 0,
  with_avc~ : Bool = true,
  with_ac3~ : Bool = false,
  aac_type~ : Int32 = 0x0F,
) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = []
  if with_avc {
    streams.push((0x1B, 0x101, b""))
  }
  streams.push((aac_type, 0x102, b""))
  if with_ac3 {
    streams.push((0x81, 0x103, tar_reg_ac3()))
  }
  tar_pmt(program=1, version~, pcr_pid=0x100, streams~)
}

///|
/// 仿真实样本布局：空包 → PAT → PMT → 视频流（可选）→ 音频流（0x102）；ac3_pes 可选
fn tad_stream(
  pmt : Bytes,
  audio_pes : Bytes,
  video_pes~ : Bytes? = None,
  ac3_pes~ : Bytes? = None,
) -> Array[Bytes] {
  let vp = match video_pes {
    Some(v) => v
    None =>
      tse_pes(
        0xE0,
        payload=tse_annexb([
          b"\x09\x10",
          mkt_sps(num_units=1L, time_scale=20L),
          b"\x68\xCE\x38\x80",
          b"\x65\x88\x84\x00\x21",
        ]),
        len=0,
        pts=Some(90000L),
      )
  }
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  for p in tse_split(0x101, vp) {
    pkts.push(p)
  }
  for p in tse_split(0x102, audio_pes) {
    pkts.push(p)
  }
  match ac3_pes {
    Some(c) =>
      for p in tse_split(0x103, c) {
        pkts.push(p)
      }
    None => ()
  }
  pkts
}

///|
/// 一个带适配字段的续包（afc 03 / 02，afl、首字节 flag、负载前缀）——用于 discontinuity / 非法 afl 反例
fn tad_af_packet(
  pid : Int32,
  pusi : Bool,
  cc : Int32,
  afc : Int32,
  afl : Int32,
  flag : Int32,
  payload : Bytes,
) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  let b3 = (afc << 4) | (cc & 0x0F)
  let head = Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      b3.to_byte(),
      afl.to_byte(),
      flag.to_byte(),
    ]) +
    Bytes::make(if afl > 1 { afl - 1 } else { 0 }, 0xFF)
  let fill = 184 - head.length() + 4 - payload.length()
  head + payload + Bytes::make(if fill > 0 { fill } else { 0 }, 0xFF)
}

///|
/// 取音频轨 0x102 的 (codec, sample_rate, channels, 有时长=1/无=0, bitrate, samples)
fn tad_clock(
  r : @moodiainfo.Report,
) -> (String?, Int32?, Int32?, Int32, Int64?, Int64?) raise {
  let a = tse_audio(r, 0x102)
  let d = match a.duration {
    Some(_) => 1
    None => 0
  }
  (a.codec, a.sample_rate, a.channels, d, a.bitrate, a.samples)
}

///|
async test "ts_adts1 正例 TS 188：PMT 0x0F（PID 0x102）+ AVC 0x101 → 音频轨 aac / 48000 Hz / 2 声道（两帧 ADTS 头互证）、codec_id stream_type 0x0F、时长 / 码率 / 采样数空；视频 AVC 结果不变" {
  let f = tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload())))
  let rd = tse_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 2)
  let a = tse_audio(r, 0x102)
  assert_eq((a.codec, a.codec_id), (Some("aac"), Some("stream_type 0x0F")))
  assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
  assert_eq(
    (a.duration, a.bitrate, a.samples, a.bit_depth),
    (None, None, None, None),
  )
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height, v.bit_depth), (64, 64, Some(8)))
  assert_eq(tse_rate(v), "10/1")
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"sample_rate\":48000") || j.contains("\"sample_rate\": 48000"),
  )
  assert_true(j.contains("\"channels\":2") || j.contains("\"channels\": 2"))
}

///|
async test "ts_adts1 头级映射：44.1 kHz / 6 声道 → (44100, 6)；channel_configuration 7 → 8；配置 0 → 声道不猜（None）但采样率照报 48000；带 CRC 头的两帧照认（不校验 CRC 值）" {
  let a = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_payload(sf_idx=4, ch_cfg=6)),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(a), (Some("aac"), Some(44100), Some(6), 0, None, None))
  let b = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_payload(sf_idx=3, ch_cfg=7)),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(b), (Some("aac"), Some(48000), Some(8), 0, None, None))
  let c = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_payload(sf_idx=3, ch_cfg=0)),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(c), (Some("aac"), Some(48000), None, 0, None, None))
  let d = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(
            0xC0,
            payload=tad_frame(3, 2, frame_len=200, has_crc=true) +
              tad_frame(3, 2, frame_len=200, has_crc=true),
          ),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(d), (Some("aac"), Some(48000), Some(2), 0, None, None))
}

///|
async test "ts_adts1 M2TS 192 与跨包：每包前 4 字节 TP_extra_header → 同样 48000 / 2；两帧各 300 B 的 PES 切成 4 个包、第二帧跨包边界 → 仍解（只读已收 PES）" {
  let m = tst_m2ts(
    tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload()))),
  )
  let r = @moodiainfo.probe(tse_reader(m))
  assert_eq(r.tracks.length(), 2)
  assert_eq(tad_clock(r), (Some("aac"), Some(48000), Some(2), 0, None, None))
  let pk = tse_split(0x102, tse_pes(0xC0, payload=tad_payload(frame_len=300)))
  assert_eq(pk.length(), 4)
  let r2 = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload(frame_len=300))),
      ),
    ),
  )
  assert_eq(tad_clock(r2), (Some("aac"), Some(48000), Some(2), 0, None, None))
}

///|
async test "ts_adts1 邻轨互不影响：AVC 0x101 + ADTS 0x102 + AC-3（0x81 + 注册）0x103 同在 → 三条轨各报各的（视频 64×64 / AAC 48000×2 / AC-3 48000×2）" {
  let f = tse_cat(
    tad_stream(
      tad_pmt(with_ac3=true),
      tse_pes(0xC0, payload=tad_payload()),
      ac3_pes=Some(tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())),
    ),
  )
  let r = @moodiainfo.probe(tse_reader(f))
  assert_eq(r.tracks.length(), 3)
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  let a = tse_audio(r, 0x102)
  assert_eq(
    (a.codec, a.sample_rate, a.channels),
    (Some("aac"), Some(48000), Some(2)),
  )
  let c = tse_audio(r, 0x103)
  assert_eq(
    (c.codec, c.sample_rate, c.channels),
    (Some("ac3"), Some(48000), Some(2)),
  )
}

///|
async test "ts_adts1 反例·类型与 PES 头：0x11 LATM（同负载）→ 空；0x0F 但 stream_id 0xE0 / 0xBD / 0xDF 以外的 0xEF → 空；PES 长度 0 → 空；PES 层加扰 → 空；PTS marker 错 → 空" {
  let latm = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(tad_pmt(aac_type=0x11), tse_pes(0xC0, payload=tad_payload())),
      ),
    ),
  )
  assert_eq(tad_clock(latm), (Some("aac"), None, None, 0, None, None))
  let sid_e0 = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(tad_pmt(), tse_pes(0xE0, payload=tad_payload(), len=-1)),
      ),
    ),
  )
  assert_eq(tad_clock(sid_e0), (Some("aac"), None, None, 0, None, None))
  let sid_bd = @moodiainfo.probe(
    tse_reader(
      tse_cat(tad_stream(tad_pmt(), tse_pes(0xBD, payload=tad_payload()))),
    ),
  )
  assert_eq(tad_clock(sid_bd), (Some("aac"), None, None, 0, None, None))
  let len0 = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload(), len=0)),
      ),
    ),
  )
  assert_eq(tad_clock(len0), (Some("aac"), None, None, 0, None, None))
  let scr = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_payload(), pes_scramble=true),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(scr), (Some("aac"), None, None, 0, None, None))
  let badpts = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_payload(), pts=Some(90000L), bad_pts=true),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(badpts), (Some("aac"), None, None, 0, None, None))
}

///|
async test "ts_adts1 反例·帧链：只有一帧 → 空；第二帧头不全（有 CRC 但负载在 CRC 字节前截断）→ 空；第二帧变采样率 / 变声道配置 → 空；首字节不是 ADTS 同步字 → 空；帧长越过已收负载 → 空；PES 声明长于实发（截短）→ 空" {
  let one = @moodiainfo.probe(
    tse_reader(
      tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_frame(3, 2)))),
    ),
  )
  assert_eq(tad_clock(one), (Some("aac"), None, None, 0, None, None))
  let cut = tad_frame(3, 2, has_crc=true)
  let crc_cut = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_frame(3, 2) + cut[0:8].to_owned()),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(crc_cut), (Some("aac"), None, None, 0, None, None))
  let sr_change = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_frame(3, 2) + tad_frame(4, 2)),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(sr_change), (Some("aac"), None, None, 0, None, None))
  let ch_change = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=tad_frame(3, 2) + tad_frame(3, 1)),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(ch_change), (Some("aac"), None, None, 0, None, None))
  let nosync = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(0xC0, payload=b"\x00\x01" + tad_payload()),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(nosync), (Some("aac"), None, None, 0, None, None))
  let over = @moodiainfo.probe(
    tse_reader(
      tse_cat(
        tad_stream(
          tad_pmt(),
          tse_pes(
            0xC0,
            payload=tad_frame(3, 2, frame_len=400) + Bytes::make(100, 0x00),
            len=-1,
          ),
        ),
      ),
    ),
  )
  assert_eq(tad_clock(over), (Some("aac"), None, None, 0, None, None))
  // 截短：PES 头声明负载 600（len 字段 0x0258 = 3 + 597），实发只有第一帧 + 5 字节（有界 PES 没收齐，第二帧头不够）
  let f1 = tad_frame(3, 2)
  let short_pes = Bytes::from_array([
      0x00, 0x00, 0x01, 0xC0, 0x02, 0x58, 0x80, 0x00, 0x00,
    ]) +
    f1 +
    Bytes::make(5, 0x00)
  let trunc = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), short_pes))),
  )
  assert_eq(tad_clock(trunc), (Some("aac"), None, None, 0, None, None))
}

///|
/// 反例共用：空包 → PAT → PMT → 视频流（最小 AVC PES），返回前缀包；音频流由各反例自己拼
fn tad_prefix(pmt : Bytes) -> Bytes {
  let base = tad_stream(
    pmt,
    b"",
    video_pes=Some(tse_pes(0xE0, payload=b"\x00\x00\x00\x01\x09\x10", len=0)),
  )
  let head : Array[Bytes] = []
  for i in 0..<3 {
    head.push(base[i])
  }
  tse_cat(
    head +
    tse_split(0x101, tse_pes(0xE0, payload=b"\x00\x00\x00\x01\x09\x10", len=0)),
  )
}

///|
async test "ts_adts1 反例·传输层：TS 加扰 / 传输错误 / 连续计数跳变 → 空；适配字段 afc=10 长 182（非法）→ 空；discontinuity → 空；同计数不同内容 → 空" {
  let pes = tse_pes(0xC0, payload=tad_payload(frame_len=300))
  let pre = tad_prefix(tad_pmt())
  let r_s = @moodiainfo.probe(
    tse_reader(pre + tse_cat(tse_split(0x102, pes, scramble_at=1))),
  )
  assert_eq(tad_clock(r_s), (Some("aac"), None, None, 0, None, None))
  let r_t = @moodiainfo.probe(
    tse_reader(pre + tse_cat(tse_split(0x102, pes, tei_at=1))),
  )
  assert_eq(tad_clock(r_t), (Some("aac"), None, None, 0, None, None))
  let r_j = @moodiainfo.probe(
    tse_reader(pre + tse_cat(tse_split(0x102, pes, cc_jump_at=1))),
  )
  assert_eq(tad_clock(r_j), (Some("aac"), None, None, 0, None, None))
  // 首包正常（含帧 1 的前 184 字节），第二包 afc=10、afl=182（非法：afc=10 必须 183）→ 打断
  let pk0 = tse_split(0x102, pes)[0]
  let bad_af = Bytes::from_array([0x47, 0x02, 0x02, 0x21, 0xB6, 0x00]) +
    Bytes::make(182, 0xFF)
  let r_a = @moodiainfo.probe(tse_reader(pre + pk0 + bad_af))
  assert_eq(tad_clock(r_a), (Some("aac"), None, None, 0, None, None))
  // 首包正常，第二包带 discontinuity（afc=11、afl=1、flag 0x80）→ 旧片段不能沿用（负载区 182 字节）
  let rest = pes[184:pes.length()].to_owned()
  let disc = tad_af_packet(0x102, false, 1, 3, 1, 0x80, rest[0:182].to_owned())
  let r_d = @moodiainfo.probe(tse_reader(pre + pk0 + disc))
  assert_eq(tad_clock(r_d), (Some("aac"), None, None, 0, None, None))
  // 同计数不同内容：第二包 cc 仍为 0（与首包同）但内容不同 → 冲突，当前 PES 作废
  let p1 = tse_split(0x102, pes)[1]
  let dupb = p1[0:3].to_owned() +
    Bytes::from_array([0x10]) +
    p1[4:p1.length()].to_owned()
  let r_c = @moodiainfo.probe(tse_reader(pre + pk0 + dupb + p1))
  assert_eq(tad_clock(r_c), (Some("aac"), None, None, 0, None, None))
}

///|
async test "ts_adts1 反例·映射：PMT 换版后 0x102 不再是 0x0F（改 0x11）→ 已证字段撤回；PAT 列两个节目、两个 PMT 都列 0x102（歧义）→ 不解" {
  let pes = tse_pes(0xC0, payload=tad_payload())
  let pk = tad_stream(tad_pmt(), pes)
  let v1 = tse_psi(0x0100, 1, tad_pmt(version=1, aac_type=0x11))
  let r1 = @moodiainfo.probe(tse_reader(tse_cat(pk) + v1))
  assert_eq(tad_clock(r1), (Some("aac"), None, None, 0, None, None))
  // PAT 列两个节目：0001 → PMT 0x0100、0002 → PMT 0x0101；两个 PMT 都列 0x102（类型 0x0F）→ PID 归属歧义
  let pat2 = tar_section(tst_hex("00B00D1234C100000001E10002E201"))
  let pmt2 = tar_pmt(program=2, version=0, pcr_pid=0x100, streams=[
    (0x0F, 0x102, b""),
  ])
  let f2 = tst_null_packet() +
    tse_psi(0x0000, 0, pat2) +
    tse_psi(0x0100, 0, tad_pmt()) +
    tse_psi(0x0101, 0, pmt2) +
    tse_cat(
      tse_split(
        0x101,
        tse_pes(0xE0, payload=b"\x00\x00\x00\x01\x09\x10", len=0),
      ),
    ) +
    tse_cat(tse_split(0x102, pes))
  let r2 = @moodiainfo.probe(tse_reader(f2))
  // PID 归属歧义：产品连轨都不出（与既有「歧义不报」口径同），所以没有 0x102 音频轨
  let mut n102 = 0
  for t in r2.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => if a.id == 0x102 { n102 = n102 + 1 }
      _ => ()
    }
  }
  assert_eq(n102, 0)
}

///|
/// 短读 Reader：每次最多回 cap 字节
struct TadShortReader {
  data : Bytes
  cap : Int32
  mut calls : Int32
}

///|
impl @moodiainfo.Reader for TadShortReader with fn length(self : TadShortReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TadShortReader with fn read(
  self : TadShortReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  let n = self.data.length().to_int64()
  if at >= n {
    return b""
  }
  let want = if len < self.cap { len } else { self.cap }
  let stop = if at + want.to_int64() > n { n } else { at + want.to_int64() }
  self.data[at.to_int():stop.to_int()].to_owned()
}

///|
async test "ts_adts1 反例·短读（每次 ≤ 64 字节）：PSI / PES 读不全 → 不崩、音频字段空" {
  let f = tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload())))
  let rd : TadShortReader = { data: f, cap: 64, calls: 0, }
  let r = @moodiainfo.probe(rd)
  assert_true(r.tracks.length() <= 2)
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => {
        assert_eq(a.sample_rate, None)
        assert_eq(a.channels, None)
      }
      _ => ()
    }
  }
}

///|
async test "ts_adts1 两帧一致性含 ID 位与 profile（与 probe.mbt 既有 ADTS 链同口径）：两帧同 ID 位（MPEG-4 / MPEG-2 各一）正例；仅切第二帧 ID 位 → 空；仅切第二帧 profile（LC→SSR）→ 空" {
  let both_m4 = @moodiainfo.probe(
    tse_reader(
      tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=tad_payload()))),
    ),
  )
  assert_eq(
    tad_clock(both_m4),
    (Some("aac"), Some(48000), Some(2), 0, None, None),
  )
  let both_m2 = tad_frame(3, 2, id_bit=1) + tad_frame(3, 2, id_bit=1)
  let r_m2 = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=both_m2)))),
  )
  assert_eq(tad_clock(r_m2), (Some("aac"), Some(48000), Some(2), 0, None, None))
  let id_flip = tad_frame(3, 2, id_bit=0) + tad_frame(3, 2, id_bit=1)
  let r_id = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=id_flip)))),
  )
  assert_eq(tad_clock(r_id), (Some("aac"), None, None, 0, None, None))
  let prof_flip = tad_frame(3, 2, profile=1) + tad_frame(3, 2, profile=2)
  let r_p = @moodiainfo.probe(
    tse_reader(tse_cat(tad_stream(tad_pmt(), tse_pes(0xC0, payload=prof_flip)))),
  )
  assert_eq(tad_clock(r_p), (Some("aac"), None, None, 0, None, None))
}

///|
/// 多流夹具：PMT 列 n_aac 条 AAC（PID 0x110 + i）与 old 流（AVC 0x101 / AC-3 0x103）；
/// 包序 = 空包 → PAT → PMT → 前 aac_first 条 AAC PES（每条两帧各 80 B）→ AVC PES → AC-3 PES → 其余 AAC
fn tad_many(n_aac~ : Int32, aac_first~ : Int32 = 16) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = [
    (0x1B, 0x101, b""),
    (0x81, 0x103, tar_reg_ac3()),
  ]
  for i in 0..<n_aac {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  let aac_pes = tse_pes(0xC0, payload=tad_payload(frame_len=80))
  let mut sent = 0
  while sent < n_aac && sent < aac_first {
    for p in tse_split(0x110 + sent, aac_pes, cc0=sent & 0x0F) {
      pkts.push(p)
    }
    sent = sent + 1
  }
  for p in tse_split(0x101, tad_avc_pes()) {
    pkts.push(p)
  }
  for p in tse_split(0x103, tad_ac3_pes()) {
    pkts.push(p)
  }
  while sent < n_aac {
    for p in tse_split(0x110 + sent, aac_pes, cc0=sent & 0x0F) {
      pkts.push(p)
    }
    sent = sent + 1
  }
  tse_cat(pkts)
}

///|
/// 带 SPS 的 AVC PES（64×64、8 位、固定帧率 10/1）
fn tad_avc_pes() -> Bytes {
  tse_pes(
    0xE0,
    payload=tse_annexb([
      b"\x09\x10",
      mkt_sps(num_units=1L, time_scale=20L),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(90000L),
  )
}

///|
/// 两帧 AC-3 PES（48 kHz / 2 声道）
fn tad_ac3_pes() -> Bytes {
  tse_pes(0xBD, payload=tse_ac3_frame() + tse_ac3_frame())
}

///|
/// 某音频轨的 "采样率/声道" 文本（没有轨 = absent）
fn tad_sc(r : @moodiainfo.Report, id : Int32) -> String {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) =>
        if a.id == id {
          return (match a.sample_rate {
              Some(v) => v.to_string()
              None => "none"
            }) +
            "/" +
            (match a.channels {
              Some(v) => v.to_string()
              None => "none"
            })
        }
      _ => ()
    }
  }
  "absent"
}

///|
/// 槽位（ts_es_max_streams = 16，不改）：16 条 AAC 先到各占一槽并已证出 → 之后合法 AVC 与 AC-3 到达 → 旧类型优先：逐个让最早的一条 AAC 出局
/// （已证的撤回其字段、不留过期数据）→ AVC 64×64 / AC-3 48000×2 照出；AAC 14 条留数、最早两条（0x110 / 0x111）留空；轨数不变
async test "ts_adts1 槽位 ①：16 条已证 AAC 先占满 16 槽，再到 AVC + AC-3 → 两条最早的 AAC 让位（撤回字段），旧类型照出，其余 14 条 AAC 留数" {
  let r = @moodiainfo.probe(tse_reader(tad_many(n_aac=16)))
  assert_eq(r.tracks.length(), 18)
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height, v.bit_depth), (64, 64, Some(8)))
  assert_eq(tad_sc(r, 0x103), "48000/2")
  assert_eq(tad_sc(r, 0x110), "none/none")
  assert_eq(tad_sc(r, 0x111), "none/none")
  assert_eq(tad_sc(r, 0x112), "48000/2")
  assert_eq(tad_sc(r, 0x11F), "48000/2")
  let mut got = 0
  for i in 0..<16 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 14)
}

///|
/// 槽位临界：15 条旧流（8 AVC 各带 SPS + 7 AC-3）先到并占 15 槽 → 1 条 AAC 占第 16 槽并证出 → 第 16 条旧流（AC-3 0x120）最后到 → AAC 让位留空，16 条旧流全部有数
async test "ts_adts1 槽位 ②：15 条旧流 + 1 条 AAC 占满 16 槽，第 16 条旧流（AC-3）最后到 → AAC 让位留空（撤回），16 条旧流全部有数" {
  let streams : Array[(Int32, Int32, Bytes)] = []
  for i in 0..<8 {
    streams.push((0x1B, 0x130 + i, b""))
  }
  for i in 0..<7 {
    streams.push((0x81, 0x140 + i, tar_reg_ac3()))
  }
  streams.push((0x0F, 0x110, b""))
  streams.push((0x81, 0x120, tar_reg_ac3()))
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  for i in 0..<8 {
    for p in tse_split(0x130 + i, tad_avc_pes(), cc0=i & 0x0F) {
      pkts.push(p)
    }
  }
  for i in 0..<7 {
    for p in tse_split(0x140 + i, tad_ac3_pes(), cc0=i & 0x0F) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x110, tse_pes(0xC0, payload=tad_payload(frame_len=80))) {
    pkts.push(p)
  }
  for p in tse_split(0x120, tad_ac3_pes()) {
    pkts.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_cat(pkts)))
  for i in 0..<8 {
    let v = tse_video(r, 0x130 + i)
    assert_eq((v.width, v.height), (64, 64))
  }
  for i in 0..<7 {
    assert_eq(tad_sc(r, 0x140 + i), "48000/2")
  }
  assert_eq(tad_sc(r, 0x120), "48000/2")
  assert_eq(tad_sc(r, 0x110), "none/none")
}

///|
/// 槽位（ts_adts_verify1 勘误用例名与注释，逻辑不动）：一个错 stream_id 的 PES 起点只让 ts_es_packet 走到 None => ()，收集器**仍是收集中**（state 0、
/// pes_tries 已耗 1 次，之后仍可重试），不是已放弃；真正放弃要连续 3 个坏起点之后再来的 PUSI。本例因此是「首次坏头后尚可重试的收集中 AAC 让位」的对照；
/// 「确实放弃的先出局」由 ts_adts_verify_wbtest ② 与 ts_adts_verify_test 的对照对 A 证明。收集中（只到半帧）的 AAC 同样可让。
async test "ts_adts1 槽位 ③：16 条 AAC 里 0x110 首个 PES 起点错 stream_id（仍收集中、可重试）、其余 15 条已证 → AVC 到 → 先让这条收集中的出局，15 条已证字段都还在" {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  for p in tse_split(0x110, tse_pes(0xE0, payload=tad_payload(frame_len=80))) {
    pkts.push(p)
  }
  for i in 1..<16 {
    for
      p in tse_split(
        0x110 + i,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
        cc0=i & 0x0F,
      ) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x101, tad_avc_pes()) {
    pkts.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_cat(pkts)))
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  let mut got = 0
  for i in 1..<16 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 15)
  assert_eq(tad_sc(r, 0x110), "none/none")
}

///|
/// 槽位 ④：收集中（只到首帧半截、state 0）的 AAC 可让；让位后它再来的续包不复活、不留过期数据
async test "ts_adts1 槽位 ④：16 条 AAC 中 0x110 只到半帧（收集中），其余 15 条已证 → AVC 到 → 收集中的那条先让（已证 15 条不动）；之后 0x110 的续包到来也不重新占槽" {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  // 0x110：PES 声明两帧（169 字节负载），只发首包（PES 头 + 175 字节 < 一帧 80 + 80？不：80+80=160 ≤ 175，所以改用两帧各 200 B，只发首包 = 175 字节 < 200）
  let half = tse_split(0x110, tse_pes(0xC0, payload=tad_payload(frame_len=200)))
  pkts.push(half[0])
  for i in 1..<16 {
    for
      p in tse_split(
        0x110 + i,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
        cc0=i & 0x0F,
      ) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x101, tad_avc_pes()) {
    pkts.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_cat(pkts)))
  let v = tse_video(r, 0x101)
  assert_eq((v.width, v.height), (64, 64))
  let mut got = 0
  for i in 1..<16 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 15)
  assert_eq(tad_sc(r, 0x110), "none/none")
  // 续包再来：没有槽（16 条旧 / 已证占满）→ 不复活；已证 15 条与 AVC 不动
  let pk2 = pkts
  pk2.push(half[1])
  pk2.push(half[2])
  let r2 = @moodiainfo.probe(tse_reader(tse_cat(pk2)))
  assert_eq((tse_video(r2, 0x101).width, tse_video(r2, 0x101).height), (64, 64))
  assert_eq(tad_sc(r2, 0x110), "none/none")
  let mut got2 = 0
  for i in 1..<16 {
    if tad_sc(r2, 0x110 + i) == "48000/2" {
      got2 = got2 + 1
    }
  }
  assert_eq(got2, 15)
}
