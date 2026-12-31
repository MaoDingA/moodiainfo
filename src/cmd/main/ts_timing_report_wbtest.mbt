///|
// MPEG-TS 第三段的 CLI 用例（ts3；cmd/main 只在 native 构建）：ts_packet_stats / pes <pid> 的文本与 JSON 出口。
// 夹具独立手排、时间戳固定字面量（锚点 90000 = 21 00 05 BF 21、双戳 31… + 11…）。

///|
fn tc_hex(s : String) -> Bytes {
  let out : Array[Byte] = []
  let mut hi : Int32 = -1
  for c in s {
    let d = match c {
      '0'..<='9' => c.to_int() - 48
      'a'..<='f' => c.to_int() - 87
      'A'..<='F' => c.to_int() - 55
      _ => -1
    }
    if d < 0 {
      continue
    }
    if hi < 0 {
      hi = d
    } else {
      out.push(((hi << 4) | d).to_byte())
      hi = -1
    }
  }
  Bytes::from_array(out)
}

///|
fn tc_crc(data : Bytes) -> Int32 {
  let mut crc : Int32 = 0xFFFFFFFF
  for b in data {
    crc = crc ^ (b.to_int() << 24)
    for _ in 0..<8 {
      crc = if crc < 0 { (crc << 1) ^ 0x04C11DB7 } else { crc << 1 }
    }
  }
  crc
}

///|
fn tc_section(body : Array[Int32]) -> Bytes {
  let len = body.length() + 4 - 3
  body[1] = body[1] | ((len >> 8) & 0x0F)
  body[2] = len & 0xFF
  let out : Array[Byte] = []
  for v in body {
    out.push((v & 0xFF).to_byte())
  }
  let bytes = Bytes::from_array(out)
  let crc = tc_crc(bytes)
  bytes +
  Bytes::from_array([
    ((crc >> 24) & 0xFF).to_byte(),
    ((crc >> 16) & 0xFF).to_byte(),
    ((crc >> 8) & 0xFF).to_byte(),
    (crc & 0xFF).to_byte(),
  ])
}

///|
/// 一包：pid / cc / pusi / 负载（不足 184 用 0xFF 填充）
fn tc_packet(pid : Int32, cc : Int32, pusi~ : Bool, payload~ : Bytes) -> Bytes {
  let out : Array[Byte] = []
  out.push((0x47).to_byte())
  out.push(((if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)).to_byte())
  out.push((pid & 0xFF).to_byte())
  out.push((0x10 | (cc & 0x0F)).to_byte())
  for b in payload {
    out.push(b)
  }
  while out.length() < 188 {
    out.push((0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
fn tc_psi(sec : Bytes) -> Bytes {
  let mut out = b"\x00" + sec
  while out.length() < 184 {
    out = out + b"\xFF"
  }
  out
}

///|
/// PES 起始包（填满 184）：头 + 零
fn tc_pes(pid : Int32, cc : Int32, header_hex~ : String) -> Bytes {
  let h = tc_hex(header_hex)
  tc_packet(pid, cc, pusi=true, payload=h + Bytes::make(184 - h.length(), 0))
}

///|
/// PSI 三包（PAT / 空 / PMT：AVC 0x101、AAC 0x102）+ 两个 PES 包（视频 PTS-only 90000、音频双戳 90000）
fn tc_file() -> Bytes {
  let pat = tc_section([
    0x00, 0xB0, 0x00, 0x00, 0x2A, 0xC1, 0x00, 0x00, 0x00, 0x01, 0xE1, 0x00,
  ])
  let pmt = tc_section([
    0x02, 0xB0, 0x00, 0x00, 0x01, 0xC1, 0x00, 0x00, 0xE1, 0x01, 0xF0, 0x00, 0x1B,
    0xE1, 0x01, 0xF0, 0x00, 0x0F, 0xE1, 0x02, 0xF0, 0x00,
  ])
  let null = tc_packet(0x1FFF, 0, pusi=false, payload=Bytes::make(184, 0xFF))
  let pes_v = tc_pes(0x101, 0, header_hex="000001E000B2818005" + "210005BF21")
  let pes_a = tc_pes(
    0x102,
    0,
    header_hex="000001C000B281C00A" + "310005BF21" + "110005BF21",
  )
  tc_packet(0x0000, 0, pusi=true, payload=tc_psi(pat)) +
  null +
  tc_packet(0x100, 0, pusi=true, payload=tc_psi(pmt)) +
  pes_v +
  pes_a
}

///|
async test "TS CLI 文本报告（ts3）：ts_packet_stats 与 pes 0x101 / pes 0x102 两条标签在文本里；既有轨行不变；无时长 / 码率" {
  let f = tc_file()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("two.ts", r)
  assert_true(t.contains("容器：MPEG-TS"))
  assert_true(
    t.contains(
      "标签：ts_packet_stats = packets 5 (188 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 2, unmapped 0, ambiguous 0, coverage full",
    ),
  )
  assert_true(
    t.contains(
      "标签：pes 0x101 = stream_type 0x1B, packets 1, pes_starts 1, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 1 (first 90000, last 90000, span 0 tick 90 kHz; span is not duration), dts none, wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
    ),
  )
  assert_true(
    t.contains(
      "标签：pes 0x102 = stream_type 0x0F, packets 1, pes_starts 1, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 1 (first 90000, last 90000, span 0 tick 90 kHz; span is not duration), dts 1 (first 90000, last 90000)",
    ),
  )
  assert_true(t.contains("视频轨 #257  编码：h264"))
  assert_true(t.contains("音频轨 #258  编码：aac"))
  assert_false(t.contains("容器时长："))
  assert_false(t.contains("码率："))
}

///|
async test "TS CLI JSON（ts3）：tags 里 ts_packet_stats / pes 两条原样；轨与 PSI 标签不变、时长码率 null" {
  let f = tc_file()
  let r = probe_report(@moodiainfo.memory_reader(f), json=true)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"mpeg_ts\",\"label\":\"MPEG-TS\""))
  assert_true(
    j.contains(
      "\"key\":\"ts_packet_stats\",\"value\":\"packets 5 (188 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 2, unmapped 0, ambiguous 0, coverage full\"",
    ),
  )
  assert_true(j.contains("\"key\":\"pes 0x101\""))
  assert_true(j.contains("\"key\":\"pes 0x102\""))
  assert_true(j.contains("span 0 tick 90 kHz; span is not duration"))
  // tsid + program 1 + ts_packet_stats + pes 0x101 + pes 0x102
  assert_eq(r.tags.length(), 5)
  assert_eq(r.tracks.length(), 2)
  assert_true(r.duration is None)
  assert_true(r.bitrate is None)
}
