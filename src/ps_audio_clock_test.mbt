///|
// PS 0xBD AC-3 音轨计时：走包完整 + 帧链完整闭合（ps_audio_verify state 1）的稳定 AC-3 帧链，
// 每声道源采样数 = 帧数 × 每帧块数 × 每块采样数（AC-3 固定 6 块 × 256 = 1536，ETSI TS 102 366 4.3 / 本地 ac3_samples_per_block），
// 源时长 = 采样数 / 帧头采样率（Duration::make，与裸 AC-3 ac3_report 同源同式）；不用文件长 / 包数 / PTS 差，不从播放时长反推。
// 终止码（ps.mbt ps_code_end 分支）之后仍有字节 → 轨照出不丢（既有登记的现状），但不给采样数 / 源时长（前缀不当完整轨）。
// 夹具：psa_* 在 ps_audio_test.mbt（帧 0B77FB79144043E1 + 760 零 = 768 B、48 kHz、frmsizecod 20、acmod 2/0）、pst_* 在 ps_test.mbt、psv_* 在 ps_video_test.mbt。

///|
/// 把 total 字节按 chunk 切成包尺寸表（末包取余）
fn psk_sizes(total : Int32, chunk : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  let mut left = total
  while left > 0 {
    let n = if left < chunk { left } else { chunk }
    out.push(n)
    left = left - n
  }
  out
}

///|
/// 按尺寸表把 nframes 个 frame 切成 0xBD PES 包（前缀按帧链推算，psa_packets_sized）
fn psk_packets(
  frame : Bytes,
  sizes : Array[Int32],
  nframes : Int32,
) -> Array[Bytes] raise {
  let out : Array[Bytes] = []
  for t in psa_packets_sized(frame, sizes, nframes) {
    let (prefix, chunk) = t
    out.push(psa_pes_bd(0x80, prefix, chunk))
  }
  out
}

///|
/// AC-3 同步帧头 8 字节按 4.4.1 位序：sync 0B77 / crc1 FB79 / fscod(2) / frmsizecod(6) / bsid 8(5) / bsmod 0(3) / acmod(3) /
/// （acmod 奇且 ≠ 1 时 cmixlev 0(2)）/（acmod & 4 时 surmixlev 0(2)）/（acmod = 2 时 dsurmod 0(2)）/ lfeon(1)（位序与 ac3_parse_ac3_head 的跳位同）；
/// 体补零到 frame_len（表 4.13 码 20：48k 384 字 = 768 B、44.1k 417 字 = 834 B、32k 576 字 = 1152 B）
fn psk_frame(
  fscod : Int32,
  code : Int32,
  acmod : Int32,
  lfe : Int32,
  frame_len : Int32,
) -> Bytes {
  let h : Array[Byte] = [
    0x0B,
    0x77,
    0xFB,
    0x79,
    ((fscod << 6) | (code & 0x3F)).to_byte(),
    0x40,
    (acmod << 5).to_byte(),
    0x00,
  ]
  let mut pos = 51
  if (acmod & 1) == 1 && acmod != 1 {
    pos = pos + 2
  }
  if (acmod & 4) != 0 {
    pos = pos + 2
  }
  if acmod == 2 {
    pos = pos + 2
  }
  if lfe == 1 {
    h[pos / 8] = (h[pos / 8].to_int() | (1 << (7 - pos % 8))).to_byte()
  }
  Bytes::from_array(h) + Bytes::make(frame_len - 8, 0x00)
}

///|
/// MPEG_program_end_code
fn psk_end() -> Bytes {
  pst_hex("000001B9")
}

///|
/// 取音轨的 (采样数, 时长 units, 时长 timescale)；没音轨 → fail 并打印 ps_audio 标签
fn psk_clock(r : @moodiainfo.Report) -> (Int64?, Int64?, Int64?) raise {
  let a = psa_audio_track(r)
  match a.duration {
    Some(d) => (a.samples, Some(d.units), Some(d.timescale))
    None => (a.samples, None, None)
  }
}

///|
/// 短读 Reader：每次最多回 cap 字节（模拟短读），不抛错
struct PskShort {
  data : Bytes
  mut calls : Int32
  cap : Int32
}

///|
impl @moodiainfo.Reader for PskShort with fn length(self : PskShort) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for PskShort with fn read(
  self : PskShort,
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
async test "ps_audio_clock 正例·完整无结束码、恰在文件边界结束（25 包 63 帧 48384 B，48 kHz）：每声道采样数 96768（63 × 6 块 × 256）、源时长 96768/48000；播放时长 / 码率 / 位深 / 语言 / 标题仍空；视频轨与 ps_audio / ps_video 标签不变；读量与 J 同（走包 11 窗 + 取证 88 读 = 99 次）" {
  let f = psa_file(psa_audio_ok())
  let rd = pst_reader(f)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 2)
  assert_eq((psa_video(r).width, psa_video(r).height), (320, 240))
  let a = psa_audio_track(r)
  assert_eq((a.id, a.codec), (0xBD, Some("ac3")))
  assert_eq((a.sample_rate, a.channels), (Some(48000), Some(2)))
  assert_eq(psk_clock(r), (Some(96768L), Some(96768L), Some(48000L)))
  assert_eq(
    (a.playback_duration, a.bitrate, a.bit_depth, a.language, a.title),
    (None, Some(192000L), None, None, None),
  )
  assert_eq(
    pst_tag(r, "ps_audio"),
    Some(
      "ac3 frames 63, bytes 48384, substream 0x80, pes 25, reads 88, read_bytes 604",
    ),
  )
  assert_eq(
    pst_tag(r, "ps_video"),
    Some("sequence_header 320x240, sequence_extension 1, pes 1"),
  )
  assert_eq(rd.calls, 99)
  assert_true(rd.bytes < 65536L)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"samples\":96768") || j.contains("\"samples\": 96768"),
  )
  assert_true(j.contains("\"units\":96768") || j.contains("\"units\": 96768"))
  assert_true(
    j.contains("\"timescale\":48000") || j.contains("\"timescale\": 48000"),
  )
}

///|
async test "ps_audio_clock 正例·末尾恰为终止码：25 包 63 帧后紧跟 000001B9 再 EOF → 同样 96768 / 96768/48000；读请求数与去掉终止码的同形文件相同（终止码落在同一窗里）" {
  let audio = psa_audio_ok()
  let with_end = psa_file(audio) + psk_end()
  let rd = pst_reader(with_end)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.tracks.length(), 2)
  assert_eq(psk_clock(r), (Some(96768L), Some(96768L), Some(48000L)))
  let ctl = pst_reader(psa_file(psa_audio_ok()))
  ignore(@moodiainfo.probe(ctl))
  assert_eq(rd.reqs.length(), ctl.reqs.length())
}

///|
async test "ps_audio_clock 反例·提前终止码后拼接：终止码后拖 100 字节垃圾 / 再接一段完整音频程序 → 走包仍在终止码结束（视频 + 音频照出不丢、采样率照报），但采样数与源时长不给（前缀不当完整轨）" {
  let two : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let head = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext())
  // 对照：终止码恰在文件尾 → 两帧 3072 / 3072/48000
  let ok = head + two[0] + two[1] + psk_end()
  let r0 = @moodiainfo.probe(pst_reader(ok))
  assert_eq(psk_clock(r0), (Some(3072L), Some(3072L), Some(48000L)))
  // 拖 100 字节垃圾
  let junk = head + two[0] + two[1] + psk_end() + Bytes::make(100, 0xA5)
  let r1 = @moodiainfo.probe(pst_reader(junk))
  assert_eq(r1.tracks.length(), 2)
  assert_eq(psa_audio_track(r1).sample_rate, Some(48000))
  assert_eq(psk_clock(r1), (None, None, None))
  assert_eq(psa_audio_track(r1).playback_duration, None)
  // 再接一段完整音频程序（两包）
  let concat = head + two[0] + two[1] + psk_end() + two[0] + two[1]
  let r2 = @moodiainfo.probe(pst_reader(concat))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(psa_audio_track(r2).sample_rate, Some(48000))
  assert_eq(psk_clock(r2), (None, None, None))
}

///|
async test "ps_audio_clock 正例·帧头跨 3 包（770 − 768 = 2 / 1 / 5）与帧体跨多包：尺寸表 [770, 1, 764] + 31 × 1500 + [349] = 48384（35 包 63 帧）→ 96768 / 96768/48000；标签 pes 35" {
  let sizes : Array[Int32] = [770, 1, 764]
  for _ in 0..<31 {
    sizes.push(1500)
  }
  sizes.push(349)
  let sum = sizes.fold(init=0, fn(acc, x) { acc + x })
  assert_eq(sum, 48384)
  let f = psa_file(psk_packets(psa_frame(), sizes, 63))
  let r = @moodiainfo.probe(pst_reader(f))
  let tag = pst_tag(r, "ps_audio").unwrap()
  assert_true(
    tag.has_prefix("ac3 frames 63, bytes 48384, substream 0x80, pes 35, reads "),
  )
  assert_eq(psk_clock(r), (Some(96768L), Some(96768L), Some(48000L)))
}

///|
async test "ps_audio_clock 正例·按帧数不按包数：62 帧 24 包（47616 B，自洽）→ 95232 / 95232/48000；2 帧 2 包 → 3072 / 3072/48000" {
  let f62 = psa_file(psk_packets(psa_frame(), psk_sizes(47616, 2015), 62))
  let r62 = @moodiainfo.probe(pst_reader(f62))
  assert_eq(psk_clock(r62), (Some(95232L), Some(95232L), Some(48000L)))
  assert_true(
    pst_tag(r62, "ps_audio").unwrap().contains("ac3 frames 62, bytes 47616"),
  )
  let two : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let r2 = @moodiainfo.probe(pst_reader(psa_file(two)))
  assert_eq(psk_clock(r2), (Some(3072L), Some(3072L), Some(48000L)))
}

///|
async test "ps_audio_clock 正例·其他采样率与声道（表 4.13 码 20）：44.1 kHz 3/2 五声道（fscod 1 / acmod 7 / lfe 0，834 B 帧）10 帧 → 15360 / 15360/44100、channels 5；32 kHz 2/0（fscod 2，1152 B 帧）10 帧 → 15360 / 15360/32000；48 kHz 1/0 + LFE（acmod 1 / lfe 1）10 帧 → 15360 / 15360/48000、channels 2" {
  let f44 = psk_frame(1, 20, 7, 0, 834)
  let r44 = @moodiainfo.probe(
    pst_reader(psa_file(psk_packets(f44, psk_sizes(8340, 1500), 10))),
  )
  let a44 = psa_audio_track(r44)
  assert_eq((a44.sample_rate, a44.channels), (Some(44100), Some(5)))
  assert_eq(psk_clock(r44), (Some(15360L), Some(15360L), Some(44100L)))
  let f32 = psk_frame(2, 20, 2, 0, 1152)
  let r32 = @moodiainfo.probe(
    pst_reader(psa_file(psk_packets(f32, psk_sizes(11520, 2000), 10))),
  )
  assert_eq(
    (psa_audio_track(r32).sample_rate, psa_audio_track(r32).channels),
    (Some(32000), Some(2)),
  )
  assert_eq(psk_clock(r32), (Some(15360L), Some(15360L), Some(32000L)))
  let fl = psk_frame(0, 20, 1, 1, 768)
  let rl = @moodiainfo.probe(
    pst_reader(psa_file(psk_packets(fl, psk_sizes(7680, 1500), 10))),
  )
  assert_eq(
    (psa_audio_track(rl).sample_rate, psa_audio_track(rl).channels),
    (Some(48000), Some(2)),
  )
  assert_eq(psk_clock(rl), (Some(15360L), Some(15360L), Some(48000L)))
}

///|
async test "ps_audio_clock 反例·单帧：恰 1 帧 + 终止码 → too_few_frames 不出轨、无采样数（对照 2 帧 → 3072）" {
  let one : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let r = @moodiainfo.probe(pst_reader(psa_file(one) + psk_end()))
  assert_eq(r.tracks.length(), 1)
  assert_eq(
    pst_tag(r, "ps_audio"),
    Some("rejected too_few_frames at pes 1, pes 1, reads 2, read_bytes 12"),
  )
}

///|
async test "ps_audio_clock 反例·缺帧：末包的帧体截掉 8 字节、前缀 offset 对齐 → 帧链尾部不齐 rejected tail_mismatch at pes 25，无音轨、无采样数" {
  let pk = psa_packets(psa_frame())
  let cut : Array[Bytes] = []
  for i, t in pk {
    let (prefix, chunk) = t
    if i == 24 {
      // 末包 63 字节是第 63 帧的帧体尾部：截到 55 字节，前缀 offset 按截短后的长度对齐（byte1 0 / offset 56 → 自洽），
      // 帧体还差 8 字节 → 包走完 skip 仍为 8 → tail_mismatch（若 offset 不对齐会先报 prefix_offset）
      cut.push(
        psa_pes_bd(
          0x80,
          Bytes::from_array([(0x80).to_byte(), 0, 0x00, 56]),
          chunk[0:55].to_owned(),
        ),
      )
    } else {
      cut.push(psa_pes_bd(0x80, prefix, chunk))
    }
  }
  let r = @moodiainfo.probe(pst_reader(psa_file(cut)))
  assert_eq(r.tracks.length(), 1)
  let tag = pst_tag(r, "ps_audio").unwrap()
  assert_true(tag.has_prefix("rejected tail_mismatch at pes 25"))
}

///|
async test "ps_audio_clock 反例·加扰 / 异子流 / 变参 / 坏包 / 迟到 PSM → 帧链或走包不完整，无音轨、无采样数（视频照旧）" {
  let ok = psk_packets(psa_frame(), psk_sizes(1536, 800), 2)
  // 加扰：第二包 PES 头 byte6 = 0x90（'10' 标记 + scrambling_control 01）
  let scr : Array[Bytes] = [
    ok[0],
    psa_pes_bd(
      0x90,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let r1 = @moodiainfo.probe(pst_reader(psa_file(scr)))
  assert_eq((r1.tracks.length(), psa_video(r1).width), (1, 320))
  assert_true(pst_tag(r1, "ps_audio").unwrap().contains("rejected scrambled"))
  // 异子流：第二包子流号 0x81
  let other : Array[Bytes] = [
    ok[0],
    psa_pes_bd(0x80, Bytes::from_array([0x81, 1, 0x00, 0x01]), psa_frame()),
  ]
  let r2 = @moodiainfo.probe(pst_reader(psa_file(other)))
  assert_eq(r2.tracks.length(), 1)
  assert_true(
    pst_tag(r2, "ps_audio").unwrap().contains("rejected other_substream"),
  )
  // 变参：第二帧换 fscod（44.1 kHz，834 B）
  let mixed : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psk_frame(1, 20, 2, 0, 834),
    ),
  ]
  let r3 = @moodiainfo.probe(pst_reader(psa_file(mixed)))
  assert_eq(r3.tracks.length(), 1)
  assert_true(
    pst_tag(r3, "ps_audio").unwrap().contains("rejected params_changed"),
  )
  // 坏包：音频包之间插入一个非 pack 起始码（0x1B6，随后长度字段读成 0 → bad_pes）→ 走包不完整：
  // 无 PSM 回退的两条轨（视频 / 音频）都要求走包完整 → 一条都不出、无采样数
  let bad = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    ok[0] +
    pst_hex("000001B6") +
    ok[1] +
    psk_end()
  let r4 = @moodiainfo.probe(pst_reader(bad))
  assert_eq(r4.tracks.length(), 0)
  assert_eq(psk_clock_if_any(r4), (None, None, None))
  assert_true(
    pst_tag(r4, "ps_audio").unwrap().contains("rejected walk_incomplete"),
  )
  // 迟到 PSM：音频包之后才出现 PSM、其后一条映射视频 PES → 映射优先、0xBD 不验证、ps_audio 标签不出（同 ps_audio_test「PSM 迟到」登记）、无采样数
  let late = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    ok[0] +
    ok[1] +
    pst_psm_a() +
    psv_pes_e0(pst_hex("00000100000FFFF8")) +
    psk_end()
  let r5 = @moodiainfo.probe(pst_reader(late))
  assert_eq(r5.tracks.length(), 1)
  assert_eq(psk_clock_if_any(r5), (None, None, None))
  assert_eq(pst_tag(r5, "ps_audio"), None)
}

///|
async test "ps_audio_clock 反例·短读（每次最多 3 字节）与稀疏尾隙（1 TiB 零）→ 走包 / 取证不完整，无音轨、无采样数；短读不崩" {
  let two : Array[Bytes] = [
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
    psa_pes_bd(
      0x80,
      Bytes::from_array([(0x80).to_byte(), 1, 0x00, 0x01]),
      psa_frame(),
    ),
  ]
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    two[0] +
    two[1] +
    psk_end()
  let rd : PskShort = { data: f, calls: 0, cap: 3, }
  let r = @moodiainfo.probe(rd)
  assert_true(r.tracks.length() <= 2)
  assert_eq(psk_clock_if_any(r), (None, None, None))
  // 稀疏：真实前缀 + 1 TiB 零 → 走包进零隙后坏起始码 / 上限，走包不完整
  let sp = pst_sparse(
    pst_pack("000103", 0) + pst_sys(pst_sys_entries_a()) + two[0] + two[1],
  )
  let rs = @moodiainfo.probe(sp)
  assert_eq(psk_clock_if_any(rs), (None, None, None))
}

///|
/// 有音轨就取其计时，没有音轨 → 全 None（与「有轨但缺计时」区分靠 tracks 数，调用处另核）
fn psk_clock_if_any(r : @moodiainfo.Report) -> (Int64?, Int64?, Int64?) {
  let mut found : @moodiainfo.AudioTrack? = None
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => found = Some(a)
      _ => ()
    }
  }
  match found {
    None => (None, None, None)
    Some(a) =>
      match a.duration {
        Some(d) => (a.samples, Some(d.units), Some(d.timescale))
        None => (a.samples, None, None)
      }
  }
}

///|
async test "ps_audio_clock 读量不变：25 包 63 帧文件的读请求序列（99 次）与去掉音频包的对照（2 次）之差 97 全是走包窗 + 前缀 + 帧头；计时不多发任何读请求（同一 Reader 逐请求核：取证请求都是 4 或 8 字节）" {
  let rd = pst_reader(psa_file(psa_audio_ok()))
  ignore(@moodiainfo.probe(rd))
  let ctl = pst_reader(
    pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    psv_pes_e0(psv_seq_hdr(320, 240) + psv_seq_ext()) +
    psv_pes_be(10),
  )
  ignore(@moodiainfo.probe(ctl))
  assert_eq((ctl.calls, rd.calls), (2, 99))
  let mut small = 0
  for (_, n) in rd.reqs {
    if n == 4 || n == 8 {
      small = small + 1
    }
  }
  // 25 前缀 × 4 + 63 帧头 × 8 = 88 次小读
  assert_eq(small, 88)
}
