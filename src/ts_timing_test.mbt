// MPEG-TS / M2TS 第三段黑盒：单遍按包统计 + PES 时间戳，公开 probe 标签。
// PES 时间戳字节全部是固定字面量（不调编码助手）：锚点 90000 = 21 00 05 BF 21、0 = 21 00 01 00 01、双戳 31 00 05 BF 21 + 11 00 01 00 01
// （marker 位在第 1/3/5 字节最低位；PTS-only 前缀 0010、双戳 PTS 前缀 0011 / DTS 前缀 0001）；旧写法 21 00 82 BF 90 必须被拒。
// 33 位拆分：'0010' PTS[32..30] | 1 | PTS[29..15] | 1 | PTS[14..0] | 1，位序 MSB 先行 —— 其它时间戳字面量按此手算：
//   270000 = 21 00 11 3D 61、225000 = 21 00 0D DD D1、2^33−90000 = 2F FF FB 40 E1、45000 = 21 00 03 5F 91、2^33−45000 = 2F FF FD A0 71。
// （首版低 7 位换算错——被产品解码抓出，产品按锚点口径是对的；字面量按「>>15、>>7、&0x7F」三段重算改正。）
// 单遍口径：统计只覆盖 PSI 那遍实际取得的包（ts_complete 在窗边界停、不再读）；本文件把 PMT 放在第 3 包，使第一窗读把整文件读完。

///|
/// 十六进制字面量 → Bytes（空格忽略）
fn tt3_hex(s : String) -> Bytes {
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
/// CRC_32/MPEG-2 逐位（多项式 0x04C11DB7、初值全 1、不反射、不取反）
fn tt3_crc(data : Bytes) -> Int32 {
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
fn tt3_bytes(a : Array[Int32]) -> Bytes {
  let out : Array[Byte] = []
  for v in a {
    out.push((v & 0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
/// 补 section_length 并追加 CRC
fn tt3_section(body : Array[Int32]) -> Bytes {
  let len = body.length() + 4 - 3
  body[1] = body[1] | ((len >> 8) & 0x0F)
  body[2] = len & 0xFF
  let out = tt3_bytes(body)
  let crc = tt3_crc(out)
  out +
  tt3_bytes([
    (crc >> 24) & 0xFF,
    (crc >> 16) & 0xFF,
    (crc >> 8) & 0xFF,
    crc & 0xFF,
  ])
}

///|
/// PAT：tsid 7，版本 version，节目 (number, pmt_pid) 列表
fn tt3_pat(version : Int32, programs : Array[(Int32, Int32)]) -> Bytes {
  let body : Array[Int32] = [
    0x00,
    0xB0,
    0x00,
    0x00,
    0x07,
    0xC1 | ((version & 0x1F) << 1),
    0x00,
    0x00,
  ]
  for p in programs {
    body.push((p.0 >> 8) & 0xFF)
    body.push(p.0 & 0xFF)
    body.push(0xE0 | ((p.1 >> 8) & 0x1F))
    body.push(p.1 & 0xFF)
  }
  tt3_section(body)
}

///|
/// PMT：节目号、PCR PID、流 (stream_type, pid) 列表
fn tt3_pmt(
  number : Int32,
  pcr : Int32,
  streams : Array[(Int32, Int32)],
) -> Bytes {
  let body : Array[Int32] = [
    0x02,
    0xB0,
    0x00,
    (number >> 8) & 0xFF,
    number & 0xFF,
    0xC1,
    0x00,
    0x00,
    0xE0 | ((pcr >> 8) & 0x1F),
    pcr & 0xFF,
    0xF0,
    0x00,
  ]
  for s in streams {
    body.push(s.0 & 0xFF)
    body.push(0xE0 | ((s.1 >> 8) & 0x1F))
    body.push(s.1 & 0xFF)
    body.push(0xF0)
    body.push(0x00)
  }
  tt3_section(body)
}

///|
/// PSI 负载：pointer_field 0 + 节（Bytes；不走十六进制字符串——Char::to_string 拼的是码点）
fn tt3_psi(sec : Bytes) -> Bytes {
  b"\x00" + sec
}

///|
/// 188 字节 TS 包：pid / cc / pusi；负载（Bytes，不足 184 的用 0xFF 填充）；pad > 0 时用适配字段把负载长度定成 184 − 1 − pad；
/// af_only = 仅适配字段（长度 183，标志字节可带 discontinuity）
fn tt3_packet(
  pid : Int32,
  cc : Int32,
  pusi~ : Bool,
  payload~ : Bytes,
  tsc~ : Int32 = 0,
  tei~ : Bool = false,
  pad~ : Int32 = 0,
  af_only~ : Bool = false,
  af_discontinuity~ : Bool = false,
) -> Bytes raise {
  let out : Array[Byte] = []
  out.push((0x47).to_byte())
  out.push(
    ((if pusi { 0x40 } else { 0 }) |
    (if tei { 0x80 } else { 0 }) |
    ((pid >> 8) & 0x1F)).to_byte(),
  )
  out.push((pid & 0xFF).to_byte())
  let afc = if af_only { 2 } else if pad > 0 { 3 } else { 1 }
  out.push(((tsc << 6) | (afc << 4) | (cc & 0x0F)).to_byte())
  if af_only {
    out.push((183).to_byte())
    out.push((if af_discontinuity { 0x80 } else { 0 }).to_byte())
  } else if pad > 0 {
    out.push(pad.to_byte())
    out.push((if af_discontinuity { 0x80 } else { 0 }).to_byte())
    for _ in 1..<pad {
      out.push((0xFF).to_byte())
    }
    assert_eq(payload.length(), 184 - 1 - pad)
  }
  for b in payload {
    out.push(b)
  }
  while out.length() < 188 {
    out.push((0xFF).to_byte())
  }
  assert_eq(out.length(), 188)
  Bytes::from_array(out)
}

///|
/// 填满 184 字节负载的 PES 起始包十六进制：头（十六进制字面量）+ 零字节填到 184
fn tt3_pes_full_hex(header_hex : String) -> String {
  let n = 184 - tt3_hex(header_hex).length()
  let mut s = header_hex
  for _ in 0..<n {
    s = s + "00"
  }
  s
}

///|
fn tt3_file(pkts : Array[Bytes], m2ts~ : Bool = false) -> Bytes {
  let out : Array[Byte] = []
  for p in pkts {
    if m2ts {
      for v in [0x20, 0x00, 0x00, 0x00] {
        out.push(v.to_byte())
      }
    }
    for b in p {
      out.push(b)
    }
  }
  Bytes::from_array(out)
}

///|
fn tt3_tag(r : @moodiainfo.Report, key : String) -> String raise {
  for t in r.tags {
    if t.key == key {
      return t.value
    }
  }
  fail("missing tag " + key)
}

///|
fn tt3_keys(r : @moodiainfo.Report) -> Array[String] {
  let out : Array[String] = []
  for t in r.tags {
    out.push(t.key)
  }
  out
}

///|
/// PSI 三包：PAT（节目 1 → PMT 0x100）、空包、PMT（PCR 0x101，流 (0x1B, 0x101)）—— PMT 在第 3 包，第一窗读把整文件读完
fn tt3_psi3() -> Array[Bytes] raise {
  [
    tt3_packet(0x0000, 0, pusi=true, payload=tt3_psi(tt3_pat(0, [(1, 0x100)]))),
    tt3_packet(0x1FFF, 0, pusi=false, payload=tt3_hex("")),
    tt3_packet(
      0x100,
      0,
      pusi=true,
      payload=tt3_psi(tt3_pmt(1, 0x101, [(0x1B, 0x101)])),
    ),
  ]
}

///|
/// 时间戳字面量（33 位按 'ppp' | 1 | 15 位 | 1 | 15 位 | 1 拆、MSB 先行；手算）
let tt3_pts_90000 : String = "210005BF21"

///|
let tt3_pts_0 : String = "2100010001"

///|
let tt3_dts_90000 : String = "110005BF21"

///|
let tt3_pts_270000 : String = "2100113D61"

///|
let tt3_pts_225000 : String = "21000DDDD1"

///|
let tt3_pts_wrap : String = "2FFFFB40E1"

///|

///|

///|
async test "固定字节锚点：PTS-only 90000 = 21 00 05 BF 21 → pts 90000；0 = 21 00 01 00 01；单遍统计：整文件 5 包全覆盖、null 1、psi 2" {
  let pkts = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
      ),
    ]
  let f = tt3_file(pkts)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  assert_eq(r.tracks.length(), 1)
  assert_eq(tt3_keys(r), [
    "transport_stream_id", "program 1", "ts_packet_stats", "pes 0x101",
  ])
  assert_eq(
    tt3_tag(r, "ts_packet_stats"),
    "packets 5 (188 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 2, unmapped 0, ambiguous 0, coverage full",
  )
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 2, pes_starts 2, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 2 (first 90000, last 0, span -90000 tick 90 kHz; span is not duration), dts none, wraps 0, pts_reorder 1, dts_reorder 0, pts_before_dts 0",
  )
  assert_true(r.duration is None)
  assert_true(r.bitrate is None)
}

///|
async test "双时间戳锚点：31 00 05 BF 21 + 11 00 01 00 01 → PTS 90000 / DTS 90000；192 M2TS 同构" {
  let pkts = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E000B281C00A" + "310005BF21" + "1100010001"),
        ),
      ),
    ]
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(tt3_file(pkts, m2ts=true)),
  )
  assert_eq(r.container, @moodiainfo.Container::MpegTs(true))
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 1, pes_starts 1, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 1 (first 90000, last 90000, span 0 tick 90 kHz; span is not duration), dts 1 (first 0, last 0), wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
  )
  assert_eq(
    tt3_tag(r, "ts_packet_stats"),
    "packets 4 (192 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 2, unmapped 0, ambiguous 0, coverage full",
  )
}

///|
async test "旧写法 21 00 82 BF 90 必须被拒（marker 位错）→ bad_flags 1、pts none；三个 marker 逐位反例（第 1/3/5 字节最低位）各拒" {
  let cases = ["210082BF90", "200005BF21", "210004BF21", "210005BF20"]
  for h in cases {
    let pkts = tt3_psi3() +
      [
        tt3_packet(
          0x101,
          0,
          pusi=true,
          payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + h)),
        ),
      ]
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
    assert_eq(
      tt3_tag(r, "pes 0x101"),
      "stream_type 0x1B, packets 1, pes_starts 1, no_pts 0, non_pes 0, hdr_split 0, bad_flags 1, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts none, dts none, wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
    )
  }
}

///|
async test "错前缀各拒：PTS-only 用 0011、双戳 PTS 用 0010、双戳 DTS 用 0011、PTS_DTS_flags = 01 禁用" {
  let bad = [
    "000001E000B2818005" + "310005BF21",
    "000001E000B281C00A" + "210005BF21" + "1100010001",
    "000001E000B281C00A" + "310005BF21" + "3100010001",
    "000001E000B2814005" + tt3_pts_90000,
  ]
  for h in bad {
    let pkts = tt3_psi3() +
      [tt3_packet(0x101, 0, pusi=true, payload=tt3_hex(tt3_pes_full_hex(h)))]
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
    assert_true(tt3_tag(r, "pes 0x101").contains("bad_flags 1, scrambled 0"))
    assert_true(tt3_tag(r, "pes 0x101").contains(", pts none, dts none"))
  }
}

///|
async test "无时间戳（PTS_DTS_flags 00、头长 0）→ no_pts 1、pts none；头长小于头（PTS-only 头长 3）→ bad_flags；PES 起始码后不足 9 字节 → hdr_split" {
  let pkts = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2810000")),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818003" + tt3_pts_90000)),
      ),
      tt3_packet(0x101, 2, pusi=true, payload=tt3_hex("000001E000B2"), pad=177),
    ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 3, pes_starts 3, no_pts 1, non_pes 0, hdr_split 1, bad_flags 1, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts none, dts none, wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
  )
}

///|
async test "分片跨包包含头：起始包只带 10 字节负载（头被截在 PTS 第 1 字节）→ hdr_split 1、不读 PTS；续包不计起点" {
  let pkts = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex("000001E000B2818005" + "21"),
        pad=173,
      ),
      tt3_packet(0x101, 1, pusi=false, payload=tt3_hex("")),
    ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 2, pes_starts 1, no_pts 0, non_pes 0, hdr_split 1, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts none, dts none, wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
  )
}

///|
async test "声明超界：声明 278（需 284）续包只给 50 就来新起点 → len_mismatch 1、pts 2；正好 184 + 100 → 0" {
  let short = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E0011681C00A" + "310005BF21" + "1100010001"),
        ),
      ),
      tt3_packet(0x101, 1, pusi=false, payload=Bytes::make(50, 0), pad=133),
      tt3_packet(
        0x101,
        2,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
      ),
    ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(short)))
  assert_true(
    tt3_tag(r, "pes 0x101").contains("len_mismatch 1, unbounded 0, pts 2"),
  )
  let exact = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E0011681C00A" + "310005BF21" + "1100010001"),
        ),
      ),
      tt3_packet(0x101, 1, pusi=false, payload=Bytes::make(100, 0), pad=83),
      tt3_packet(
        0x101,
        2,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
      ),
    ]
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(exact)))
  assert_true(
    tt3_tag(r2, "pes 0x101").contains("len_mismatch 0, unbounded 0, pts 2"),
  )
}

///|
async test "回绕两侧乱序及跨界 PTS/DTS：PTS 2^33−90000 → 90000 跨界 span 180000、wraps 1；270000 → 225000 乱序 pts_reorder 1 不回绕；双戳各自跨界 wraps 2、span 90000" {
  let wrap = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_wrap)),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
      ),
    ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(wrap)))
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 2, pes_starts 2, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 2 (first 8589844592, last 8590024592, span 180000 tick 90 kHz; span is not duration), dts none, wraps 1, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
  )
  let reorder = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_270000)),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_225000)),
      ),
    ]
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(reorder)))
  assert_true(
    tt3_tag(r2, "pes 0x101").contains(
      "pts 2 (first 270000, last 225000, span -45000 tick 90 kHz; span is not duration), dts none, wraps 0, pts_reorder 1",
    ),
  )
  let cross = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E000B281C00A" + "3FFFFDA071" + "1FFFFB40E1"),
        ),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E000B281C00A" + "3100035F91" + "110005BF21"),
        ),
      ),
    ]
  let r3 = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(cross)))
  assert_eq(
    tt3_tag(r3, "pes 0x101"),
    "stream_type 0x1B, packets 2, pes_starts 2, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 2 (first 8589889592, last 8589979592, span 90000 tick 90 kHz; span is not duration), dts 2 (first 8589844592, last 8590024592), wraps 2, pts_reorder 0, dts_reorder 0, pts_before_dts 1",
  )
}

///|
async test "PTS < 同包 DTS → pts_before_dts 1；双戳 DTS 前缀字面量 11 00 05 BF 21" {
  let pkts = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E000B281C00A" + "3100010001" + tt3_dts_90000),
        ),
      ),
    ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
  assert_true(tt3_tag(r, "pes 0x101").contains("pts 1 (first 0, last 0"))
  assert_true(
    tt3_tag(r, "pes 0x101").contains(
      "dts 1 (first 90000, last 90000), wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 1",
    ),
  )
}

///|
async test "断流不跨段：TEI 包 / 仅适配字段包带 discontinuity / 同计数异内容 / CC 跳号 / 加扰 都把正在累计的 PES 作废（discontinuity、不按长度核对），下一个起点重新计；PTS 不串" {
  // 开着的一段：声明 278（需 284），首包只给 184
  let open = tt3_packet(
    0x101,
    0,
    pusi=true,
    payload=tt3_hex(
      tt3_pes_full_hex("000001E0011681C00A" + "310005BF21" + "1100010001"),
    ),
  )
  // (断流包, 下一个起点的 CC, 断流后是否又开了新一段)
  let brk : Array[(Bytes, Int32, Bool)] = [
    (
      tt3_packet(
        0x101,
        1,
        pusi=false,
        payload=Bytes::make(83, 0),
        pad=100,
        tei=true,
      ),
      1,
      false,
    ),
    (
      tt3_packet(
        0x101,
        1,
        pusi=false,
        payload=tt3_hex(""),
        af_only=true,
        af_discontinuity=true,
      ),
      1,
      false,
    ),
    // 同计数（0）同 PUSI 异内容：PTS 第 5 字节差一位；PUSI=1 → 按 PSI 同口径当独立新起点（坏 marker → bad_flags 1）
    (
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(
          tt3_pes_full_hex("000001E0011681C00A" + "310005BF20" + "1100010001"),
        ),
      ),
      1,
      true,
    ),
    (
      tt3_packet(0x101, 5, pusi=false, payload=Bytes::make(83, 0), pad=100),
      6,
      false,
    ),
    (
      tt3_packet(
        0x101,
        1,
        pusi=false,
        payload=Bytes::make(83, 0),
        pad=100,
        tsc=1,
      ),
      2,
      false,
    ),
  ]
  for i, (b, next_cc, reopened) in brk {
    let pkts = tt3_psi3() +
      [
        open,
        b,
        tt3_packet(
          0x101,
          next_cc,
          pusi=true,
          payload=tt3_hex(
            tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000),
          ),
        ),
      ]
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
    let v = tt3_tag(r, "pes 0x101")
    // 同计数异内容且 PUSI=1 的冲突包：按 PSI 同口径当独立新起点（pes_starts 3、其坏 marker 计 bad_flags 1）
    // 加扰例（case 4）：该 PID 的 scrambled 计 1
    let scr = if i == 4 { "scrambled 1" } else { "scrambled 0" }
    let expect = if reopened {
      "pes_starts 3, no_pts 0, non_pes 0, hdr_split 0, bad_flags 1, " +
      scr +
      ", discontinuity 1, len_mismatch 0, unbounded 0, pts 2 (first 90000, last 90000, span 0"
    } else {
      "pes_starts 2, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, " +
      scr +
      ", discontinuity 1, len_mismatch 0, unbounded 0, pts 2 (first 90000, last 90000, span 0"
    }
    assert_true(v.contains(expect), msg="case " + i.to_string() + " :: " + v)
  }
}

///|
async test "重复判定：同 CC 同 PUSI 且负载逐字节相同 → duplicate 1 不重复喂；同 CC 同 PUSI 负载差一字节 → dup_conflict（PUSI=1 的按 PSI 同口径当独立新起点、其坏 marker 计 bad_flags）；同 CC 但 PUSI 不同 → dup_conflict" {
  let a = tt3_packet(
    0x101,
    0,
    pusi=true,
    payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
  )
  let b = tt3_packet(
    0x101,
    0,
    pusi=true,
    payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
  )
  let pkts = tt3_psi3() +
    [
      a,
      b,
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + "2100010000")),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=false,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
      ),
    ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
  assert_eq(
    tt3_tag(r, "ts_packet_stats"),
    "packets 8 (188 bytes), null 1, error 0, scrambled 0, duplicate 1, dup_conflict 2, cc_jump 0, psi 2, unmapped 0, ambiguous 0, coverage full",
  )
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 5, pes_starts 3, no_pts 0, non_pes 0, hdr_split 0, bad_flags 1, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 2 (first 90000, last 0, span -90000 tick 90 kHz; span is not duration), dts none, wraps 0, pts_reorder 1, dts_reorder 0, pts_before_dts 0",
  )
}

///|
async test "绑定按到达顺序：PES 先于 PMT 到 → 当时未绑定计 unmapped、不解析、之后不倒算；PAT 换版去掉节目后该 PID 的包不再解析" {
  let pat2 = tt3_packet(0x0000, 1, pusi=true, payload=tt3_psi(tt3_pat(1, [])))
  let pkts = [
    tt3_packet(0x0000, 0, pusi=true, payload=tt3_psi(tt3_pat(0, [(1, 0x100)]))),
    tt3_packet(
      0x101,
      0,
      pusi=true,
      payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
    ),
    tt3_packet(0x1FFF, 0, pusi=false, payload=tt3_hex("")),
    tt3_packet(
      0x100,
      0,
      pusi=true,
      payload=tt3_psi(tt3_pmt(1, 0x101, [(0x1B, 0x101)])),
    ),
    tt3_packet(
      0x101,
      1,
      pusi=true,
      payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
    ),
    pat2,
    tt3_packet(
      0x101,
      2,
      pusi=true,
      payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
    ),
  ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
  assert_eq(r.tracks.length(), 0)
  assert_eq(
    tt3_tag(r, "ts_packet_stats"),
    "packets 7 (188 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 3, unmapped 2, ambiguous 0, remap 1, coverage full",
  )
  assert_eq(
    tt3_tag(r, "pes 0x101"),
    "stream_type 0x1B, packets 1, pes_starts 1, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, pts 1 (first 0, last 0, span 0 tick 90 kHz; span is not duration), dts none, wraps 0, pts_reorder 0, dts_reorder 0, pts_before_dts 0",
  )
}

///|
async test "歧义 PID（两节目同绑 0x111）→ ambiguous (not parsed)；未绑定 0x300 → unmapped，不出 pes 标签；多节目各一流 → 两条 pes" {
  let null = tt3_packet(0x1FFF, 0, pusi=false, payload=tt3_hex(""))
  let pkts = [
    tt3_packet(
      0x0000,
      0,
      pusi=true,
      payload=tt3_psi(tt3_pat(0, [(1, 0x100), (2, 0x110)])),
    ),
    null,
    tt3_packet(
      0x100,
      0,
      pusi=true,
      payload=tt3_psi(tt3_pmt(1, 0x1FFF, [(0x1B, 0x111)])),
    ),
    tt3_packet(
      0x110,
      0,
      pusi=true,
      payload=tt3_psi(tt3_pmt(2, 0x1FFF, [(0x0F, 0x111)])),
    ),
    tt3_packet(
      0x111,
      0,
      pusi=true,
      payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
    ),
    tt3_packet(0x300, 0, pusi=true, payload=tt3_hex("")),
    tt3_packet(0x300, 1, pusi=false, payload=tt3_hex("")),
  ]
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(tt3_file(pkts)))
  assert_eq(r.tracks.length(), 2)
  assert_eq(
    tt3_tag(r, "ts_packet_stats"),
    "packets 7 (188 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 3, unmapped 2, ambiguous 1, coverage full",
  )
  assert_eq(
    tt3_tag(r, "pes 0x111"),
    "stream_type 0x1B, packets 1, pes_starts 0, no_pts 0, non_pes 0, hdr_split 0, bad_flags 0, scrambled 0, discontinuity 0, len_mismatch 0, unbounded 0, ambiguous (not parsed)",
  )
  assert_false(tt3_keys(r).contains("pes 0x300"))
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      tt3_file([
        tt3_packet(
          0x0000,
          0,
          pusi=true,
          payload=tt3_psi(tt3_pat(0, [(1, 0x100), (2, 0x110)])),
        ),
        null,
        tt3_packet(
          0x100,
          0,
          pusi=true,
          payload=tt3_psi(tt3_pmt(1, 0x101, [(0x1B, 0x101)])),
        ),
        tt3_packet(
          0x110,
          0,
          pusi=true,
          payload=tt3_psi(tt3_pmt(2, 0x102, [(0x0F, 0x102)])),
        ),
        tt3_packet(
          0x101,
          0,
          pusi=true,
          payload=tt3_hex(
            tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000),
          ),
        ),
        tt3_packet(
          0x102,
          0,
          pusi=true,
          payload=tt3_hex(
            tt3_pes_full_hex("000001C000B2818005" + tt3_pts_90000),
          ),
        ),
      ]),
    ),
  )
  assert_eq(tt3_keys(r2), [
    "transport_stream_id", "program 1", "program 2", "ts_packet_stats", "pes 0x101",
    "pes 0x102",
  ])
}

///|
async test "PSI 在头窗两包内收齐（PAT + PMT 在前两包）→ 按原读取策略不再读：统计只覆盖 2 包、前缀 + 停因 psi_complete、不给总包数；读请求仍 ≤ 2" {
  let pkts = [
    tt3_packet(0x0000, 0, pusi=true, payload=tt3_psi(tt3_pat(0, [(1, 0x100)]))),
    tt3_packet(
      0x100,
      0,
      pusi=true,
      payload=tt3_psi(tt3_pmt(1, 0x101, [(0x1B, 0x101)])),
    ),
    tt3_packet(
      0x101,
      0,
      pusi=true,
      payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
    ),
  ]
  let f = tt3_file(pkts)
  let rd = Tt3Reader::{
    data: f,
    log: [],
    length_claim: 564L,
    short_from: -1L,
    short_give: 0,
    fail_from: -1L,
  }
  let r = @moodiainfo.probe(rd)
  assert_eq(rd.log, [(0L, 16, 16), (0L, 512, 512)])
  assert_eq(r.tracks.length(), 1)
  assert_eq(
    tt3_tag(r, "ts_packet_stats"),
    "packets_scanned 2 (188 bytes; total unknown, coverage prefix 376/564 bytes, stop psi_complete), null 0, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 2, unmapped 0, ambiguous 0",
  )
  assert_false(tt3_keys(r).contains("pes 0x101"))
}

///|
async test "实际请求记录：5 包 940 字节 → 头读 16 + 512，一窗读 564；文件在半包处结束 → 整包全覆盖 + 尾字节单列；真短读 → 前缀 stop short_read 不给总包数；I/O 原样抛" {
  let pkts = tt3_psi3() +
    [
      tt3_packet(
        0x101,
        0,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_90000)),
      ),
      tt3_packet(
        0x101,
        1,
        pusi=true,
        payload=tt3_hex(tt3_pes_full_hex("000001E000B2818005" + tt3_pts_0)),
      ),
    ]
  let f = tt3_file(pkts)
  assert_eq(f.length(), 5 * 188)
  let rd = Tt3Reader::{
    data: f,
    log: [],
    length_claim: 940L,
    short_from: -1L,
    short_give: 0,
    fail_from: -1L,
  }
  let r = @moodiainfo.probe(rd)
  assert_eq(rd.log, [(0L, 16, 16), (0L, 512, 512), (376L, 564, 564)])
  assert_true(tt3_tag(r, "ts_packet_stats").has_prefix("packets 5 (188 bytes)"))
  // 文件在半包处结束（2 包 + 90 字节、声明也是 466）：整包都走到、尾 90 字节单列、覆盖完整
  let rs = Tt3Reader::{
    data: f[0:466].to_owned(),
    log: [],
    length_claim: 466L,
    short_from: -1L,
    short_give: 0,
    fail_from: -1L,
  }
  let r2 = @moodiainfo.probe(rs)
  assert_eq(
    tt3_tag(r2, "ts_packet_stats"),
    "packets 2 (188 bytes), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 1, unmapped 0, ambiguous 0, trailing 90 bytes, coverage full",
  )
  // 真短读：声明 940、数据齐，但 376 起每次只给 100 → 不足一包、文件没到尾 → 前缀 + short_read、不给总包数
  let rt = Tt3Reader::{
    data: f,
    log: [],
    length_claim: 940L,
    short_from: 376L,
    short_give: 100,
    fail_from: -1L,
  }
  let r3 = @moodiainfo.probe(rt)
  assert_eq(
    tt3_tag(r3, "ts_packet_stats"),
    "packets_scanned 2 (188 bytes; total unknown, coverage prefix 376/940 bytes, stop short_read), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 1, unmapped 0, ambiguous 0",
  )
  let io = Tt3Reader::{
    data: f,
    log: [],
    length_claim: 940L,
    short_from: -1L,
    short_give: 0,
    fail_from: 376L,
  }
  try {
    ignore(@moodiainfo.probe(io))
    fail("expected Io")
  } catch {
    @moodiainfo.ReaderError::Io(source~) =>
      assert_eq(source, "tt3 fixture: io error")
    _ => fail("expected Io")
  }
}

///|
/// 记录型 Reader：每次 (at, len, 返回量)；short_from 起最多给 short_give；fail_from 起抛 I/O
struct Tt3Reader {
  data : Bytes
  log : Array[(Int64, Int32, Int32)]
  length_claim : Int64
  short_from : Int64
  short_give : Int32
  fail_from : Int64
}

///|
impl @moodiainfo.Reader for Tt3Reader with fn length(self : Tt3Reader) -> Int64 raise @moodiainfo.ReaderError {
  self.length_claim
}

///|
impl @moodiainfo.Reader for Tt3Reader with fn read(
  self : Tt3Reader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.fail_from >= 0L && at >= self.fail_from {
    self.log.push((at, len, -1))
    raise @moodiainfo.ReaderError::Io(source="tt3 fixture: io error")
  }
  let n = self.data.length().to_int64()
  let mut give = if at >= n {
    0
  } else if at + len.to_int64() > n {
    (n - at).to_int()
  } else {
    len
  }
  if self.short_from >= 0L && at >= self.short_from && give > self.short_give {
    give = self.short_give
  }
  self.log.push((at, len, give))
  if give == 0 {
    return b""
  }
  self.data[at.to_int():(at + give.to_int64()).to_int()].to_owned()
}
