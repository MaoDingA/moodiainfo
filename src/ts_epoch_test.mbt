///|
// MPEG-TS / M2TS 跨段时间戳补测 v2（只测试与证据，不动产品）：黑盒经公开 probe + JSON。
// **分段计时适配（2026-12-27）**：本文件从此前版本原样导入（sha 2553e821…），25 例意图全保留；
// 产品接入分段后，11 条正式红例按不变量（span >= 0、wraps 0、不拼接）转绿；与正确分段语义冲突的旧断言逐条改成两段并列的精确断言
// （pts 4 in 2 segments (…)、独立 PCR_PID 的两路、双戳、正向错拼、跳版本复用标签按当前映射）——此前版本只读保留作对照，改动处在各行注释。
// 新增（文件尾）：PCR 事实（同 PID / 独立 PID / 提前置位 / 真 33 位回绕 / pcr_bad）、非 PCR_PID 三连指示位、恶意多 PID 有界。
// 规范口径（ITU-T H.222.0 (10/2014)，psspec1/验证记录/spec/h222_201410.txt 行号）：discontinuity_indicator 两类中断——系统时基中断只在
// PCR_PID 包上成立、其后同 PID 的下一个 PCR 是新时钟（2200–2205），指示位可提前置在同 PCR_PID 的前几个包（2206–2209），中断后不得再出现
// 旧基的 PTS/DTS、之前不得出现新基的（2213–2216）；非 PCR_PID 上的 discontinuity 只是 continuity_counter 可能跳号（2217–2220）；
// PCR_PID 定义 2.4.4.9（3871）；PCR_flag 2347；PCR 编码 Table 2-6：33 位连续 base + 6 保留 + 9 位 ext、无 marker（2127–2130）；
// PTS/DTS 编码 Table 2-21（2763–2787）；continuity_counter 递增规则 2087–2089、重复包 2090–2093；stream_id 表 Table 2-22（音频 110x xxxx = C00）。
// 规范只规定「跨时基不得首尾相减、不是真回绕」（2213–2216），没有规定跨时基后跨度如何呈现（分段 / 求和 / 留空）——红例只断言不变量
// wraps == 0 且 span >= 0，不自选口径；无中断连续与真回绕保留精确正例。
// 产品事实（只读）：ts.mbt:911–915 PSI 收齐在读窗边界即停（已定读量策略，记 coverage prefix / stop psi_complete，不是缺陷）；
// ts_timing.mbt:229–275 解回绕只看同 PID 的 PTS 原值差、不看 PCR；220–224 断流只作废正在累计的 PES。
// v1（验证记录/ts_epoch_test.v1_4red.mbt.txt）的 te_pcr 把 base 第 3 字节截 7 位再强加 marker、音频沿用 E0、自选「跨度求和」口径——本版改正。

///|
fn te_hex(s : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < s.length() {
    let hi = s[i].to_int()
    let lo = s[i + 1].to_int()
    let hv = if hi >= 'a'.to_int() {
      hi - 'a'.to_int() + 10
    } else if hi >= 'A'.to_int() {
      hi - 'A'.to_int() + 10
    } else {
      hi - '0'.to_int()
    }
    let lv = if lo >= 'a'.to_int() {
      lo - 'a'.to_int() + 10
    } else if lo >= 'A'.to_int() {
      lo - 'A'.to_int() + 10
    } else {
      lo - '0'.to_int()
    }
    out.push((hv * 16 + lv).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
/// 独立 CRC_32/MPEG-2（Annex A：0x04C11DB7、初值全 1、msb 先行、不反射）
fn te_crc32(data : Bytes) -> Int64 {
  let mut c : Int64 = 0xFFFFFFFFL
  for i in 0..<data.length() {
    c = c ^ (data[i].to_int().to_int64() << 24)
    for _ in 0..<8 {
      c = if (c & 0x80000000L) != 0L {
        ((c << 1) & 0xFFFFFFFFL) ^ 0x04C11DB7L
      } else {
        (c << 1) & 0xFFFFFFFFL
      }
    }
  }
  c & 0xFFFFFFFFL
}

///|
fn te_section(body : Bytes) -> Bytes {
  let crc = te_crc32(body)
  body +
  Bytes::from_array([
    ((crc >> 24) & 0xFFL).to_byte(),
    ((crc >> 16) & 0xFFL).to_byte(),
    ((crc >> 8) & 0xFFL).to_byte(),
    (crc & 0xFFL).to_byte(),
  ])
}

///|
/// 1 节目 PAT：tsid 0x1234、v0、节目 1 → PMT PID 0x0100
fn te_pat1() -> Bytes {
  te_section(te_hex("00B00D1234C100000001E100"))
}

///|
/// 2 节目 PAT：节目 1 → 0x0100、节目 2 → 0x0200
fn te_pat2() -> Bytes {
  te_section(te_hex("00B0111234C100000001E1000002E200"))
}

///|
/// PMT：节目号 / 版本 / PCR_PID / (stream_type, PID) 列表；section_length = 13 + 5n
fn te_pmt(
  program~ : Int32,
  version~ : Int32,
  pcr_pid~ : Int32,
  streams~ : Array[(Int32, Int32)],
) -> Bytes {
  let len = 13 + 5 * streams.length()
  let out : Array[Byte] = [
    0x02,
    (0xB0 | ((len >> 8) & 0x0F)).to_byte(),
    (len & 0xFF).to_byte(),
    ((program >> 8) & 0xFF).to_byte(),
    (program & 0xFF).to_byte(),
    (0xC1 | ((version & 0x1F) << 1)).to_byte(),
    0x00,
    0x00,
    (0xE0 | ((pcr_pid >> 8) & 0x1F)).to_byte(),
    (pcr_pid & 0xFF).to_byte(),
    0xF0,
    0x00,
  ]
  for s in streams {
    let (st, pid) = s
    out.push(st.to_byte())
    out.push((0xE0 | ((pid >> 8) & 0x1F)).to_byte())
    out.push((pid & 0xFF).to_byte())
    out.push(0xF0)
    out.push(0x00)
  }
  te_section(Bytes::from_array(out))
}

///|
fn te_psi_packet(pid : Int32, cc : Int32, sec : Bytes) -> Bytes {
  let head = Bytes::from_array([
    0x47,
    (0x40 | ((pid >> 8) & 0x1F)).to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | (cc & 0x0F)).to_byte(),
  ])
  head + b"\x00" + sec + Bytes::make(183 - sec.length(), 0xFF)
}

///|
fn te_null() -> Bytes {
  Bytes::from_array([0x47, 0x1F, 0xFF, 0x10]) + Bytes::make(184, 0xFF)
}

///|
/// 前缀：PAT + 2 空包 + PMT（PMT 落在 564 > 512 头窗之外 → PSI 收齐前必读一次 64 包大窗，整文件进统计）
fn te_head(pmt : Bytes) -> Bytes {
  te_psi_packet(0x0000, 0, te_pat1()) +
  te_null() +
  te_null() +
  te_psi_packet(0x0100, 0, pmt)
}

///|
/// 包：可带适配字段（`af` 非空 → afc 3；无负载 → afc 2 填满 184）
fn te_packet(
  pid : Int32,
  cc : Int32,
  pusi~ : Bool,
  payload~ : Bytes,
  af~ : Bytes,
) -> Bytes {
  let afc = if af.length() > 0 {
    if payload.length() > 0 {
      3
    } else {
      2
    }
  } else {
    1
  }
  let head = Bytes::from_array([
    0x47,
    ((if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)).to_byte(),
    (pid & 0xFF).to_byte(),
    ((afc << 4) | (cc & 0x0F)).to_byte(),
  ])
  if af.length() == 0 {
    return head + payload + Bytes::make(184 - payload.length(), 0xFF)
  }
  if afc == 2 {
    return head +
      Bytes::from_array([(183).to_byte()]) +
      af +
      Bytes::make(183 - af.length(), 0xFF)
  }
  let fill = 184 - payload.length() - 1 - af.length()
  head +
  Bytes::from_array([(af.length() + fill).to_byte()]) +
  af +
  Bytes::make(fill, 0xFF) +
  payload
}

///|
/// PCR 6 字节（Table 2-6，2127–2130）：base 33 位连续铺 8/8/8/7 + 保留 6 个 1 + ext 9 位；没有 marker
fn te_pcr(base : Int64, ext~ : Int64 = 0L) -> Bytes {
  Bytes::from_array([
    ((base >> 25) & 0xFFL).to_byte(),
    ((base >> 17) & 0xFFL).to_byte(),
    ((base >> 9) & 0xFFL).to_byte(),
    ((base >> 1) & 0xFFL).to_byte(),
    (((base & 1L) << 7) | 0x7EL | ((ext >> 8) & 1L)).to_byte(),
    (ext & 0xFFL).to_byte(),
  ])
}

///|
fn te_af(flags~ : Int32, pcr~ : Bytes = b"") -> Bytes {
  Bytes::from_array([flags.to_byte()]) + pcr
}

///|
/// 33 位时间戳 5 字节（Table 2-21）：prefix 4 位（'0010' PTS-only / '0011' 双戳 PTS / '0001' DTS）+ [32..30] + marker + [29..15] + marker + [14..0] + marker
fn te_stamp33(prefix~ : Int32, v~ : Int64) -> Bytes {
  Bytes::from_array([
    ((prefix.to_int64() << 4) | ((v >> 29) & 0x0EL) | 1L).to_byte(),
    ((v >> 22) & 0xFFL).to_byte(),
    (((v >> 14) & 0xFEL) | 1L).to_byte(),
    ((v >> 7) & 0xFFL).to_byte(),
    (((v << 1) & 0xFEL) | 1L).to_byte(),
  ])
}

///|
/// PES 包（PUSI）：`sid` 按 Table 2-22（视频 E0 / 音频 C00）；只带 PTS，或 PTS+DTS 双戳（PTS 前缀 '0011'、DTS 前缀 '0001'）；载荷 4 字节
fn te_pes(
  pid : Int32,
  cc : Int32,
  pts : Int64,
  sid~ : Int32 = 0xE0,
  dts~ : Int64 = -1L,
) -> Bytes {
  let body = if dts < 0L {
    Bytes::from_array([
      0x00,
      0x00,
      0x01,
      sid.to_byte(),
      0x00,
      0x0C,
      0x80,
      0x80,
      0x05,
    ]) +
    te_stamp33(prefix=2, v=pts) +
    b"\x00\x00\x01\xB3"
  } else {
    Bytes::from_array([
      0x00,
      0x00,
      0x01,
      sid.to_byte(),
      0x00,
      0x11,
      0x80,
      0xC0,
      0x0A,
    ]) +
    te_stamp33(prefix=3, v=pts) +
    te_stamp33(prefix=1, v=dts) +
    b"\x00\x00\x01\xB3"
  }
  te_packet(pid, cc, pusi=true, payload=body, af=te_af(flags=0x00))
}

///|
/// 仅适配字段包带旧时基 PCR（flags 0x10）；afc 2 的包 CC 不递增（2088–2089），调用方沿用上一个包的 cc
fn te_pcr_pkt(pid : Int32, cc : Int32, base : Int64) -> Bytes {
  te_packet(
    pid,
    cc,
    pusi=false,
    payload=b"",
    af=te_af(flags=0x10, pcr=te_pcr(base)),
  )
}

///|
/// 仅适配字段包带 discontinuity（无 PCR，2206–2209 允许提前置位）
fn te_disc_pkt(pid : Int32, cc : Int32) -> Bytes {
  te_packet(pid, cc, pusi=false, payload=b"", af=te_af(flags=0x80))
}

///|
/// 中断点：仅适配字段包 discontinuity + 新时基 PCR（flags 0x90）
fn te_break_pcr(pid : Int32, cc : Int32, pcr_base : Int64) -> Bytes {
  te_packet(
    pid,
    cc,
    pusi=false,
    payload=b"",
    af=te_af(flags=0x90, pcr=te_pcr(pcr_base)),
  )
}

///|
fn te_af_only(pid : Int32, cc : Int32) -> Bytes {
  te_packet(pid, cc, pusi=false, payload=b"", af=te_af(flags=0x00))
}

///|
fn te_tei(pid : Int32, cc : Int32) -> Bytes {
  Bytes::from_array([
    0x47,
    (0x80 | ((pid >> 8) & 0x1F)).to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | (cc & 0x0F)).to_byte(),
  ]) +
  Bytes::make(184, 0xFF)
}

///|
fn te_m2ts(pkts : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i < pkts.length() {
    for k in [0x20, 0x00, 0x00, 0x00] {
      out.push(k.to_byte())
    }
    for k in 0..<188 {
      out.push(pkts[i + k])
    }
    i = i + 188
  }
  Bytes::from_array(out)
}

///|
struct TeReader {
  data : Bytes
  mut calls : Int32
  mut req : Int64
  mut got : Int64
}

///|
impl @moodiainfo.Reader for TeReader with fn length(self : TeReader) -> Int64 raise @moodiainfo.ReaderError {
  self.data.length().to_int64()
}

///|
impl @moodiainfo.Reader for TeReader with fn read(
  self : TeReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  self.calls = self.calls + 1
  self.req = self.req + len.to_int64()
  let n = @moodiainfo.readable_count(
    length=self.data.length().to_int64(),
    at~,
    len~,
  )
  self.got = self.got + n.to_int64()
  self.data[at.to_int():(at + n.to_int64()).to_int()].to_owned()
}

///|
fn te_reader(data : Bytes) -> TeReader {
  { data, calls: 0, req: 0L, got: 0L, }
}

///|
fn te_tag(r : @moodiainfo.Report, key : String) -> String raise {
  let mut out : String? = None
  for t in r.tags {
    if t.key == key {
      out = Some(t.value)
    }
  }
  match out {
    Some(v) => v
    None => fail("missing tag " + key)
  }
}

///|
fn te_num_after(v : String, key : String) -> Int64 raise {
  let at = match v.find(key) {
    Some(i) => i + key.length()
    None => fail("no " + key + " in: " + v)
  }
  let rest = v[at:].to_owned()
  let neg = rest[0].to_int() == '-'.to_int()
  let mut end : Int32 = if neg { 1 } else { 0 }
  while end < rest.length() &&
        rest[end].to_int() >= '0'.to_int() &&
        rest[end].to_int() <= '9'.to_int() {
    end = end + 1
  }
  let start : Int32 = if neg { 1 } else { 0 }
  let mut n = 0L
  for i in start..<end {
    n = n * 10L + (rest[i].to_int() - '0'.to_int()).to_int64()
  }
  if neg {
    -n
  } else {
    n
  }
}

///|
fn te_span(v : String) -> Int64 raise {
  te_num_after(v, " span ")
}

///|
fn te_wraps(v : String) -> Int64 raise {
  te_num_after(v, "wraps ")
}

///|
/// 跨时基不变量（规范 2213–2216 的可观察部分）：不是真回绕 → wraps 0；两个时基不得首尾相减 → span 不为负。
/// 不规定跨时基后跨度怎么呈现（分段 / 求和 / 留空）——那是产品口径
fn te_assert_no_cross_base(v : String) -> Unit raise {
  assert_true(te_span(v) >= 0L, msg="跨时基首尾相减: " + v)
  assert_eq(te_wraps(v), 0L, msg="跨时基假回绕: " + v)
}

///|
async test "te 固定字节锚（独立手排）：PCR 0 = 00 00 00 00 7E 00（Table 2-6）、非零 / 位 16 / 位 9 切换 / ext；PTS 0 / 90000 / 2^33−900；DTS 0；双戳 PTS 前缀 0011；PAT / PMT 整节 CRC 余 0" {
  assert_eq(te_pcr(0L), te_hex("000000007E00"))
  assert_eq(te_pcr(90000L), te_hex("0000AFC87E00"))
  assert_eq(te_pcr(1L << 16), te_hex("000080007E00"))
  assert_eq(te_pcr(512L), te_hex("000001007E00"))
  assert_eq(te_pcr(511L), te_hex("000000FFFE00"))
  assert_eq(te_pcr(0L, ext=1L), te_hex("000000007E01"))
  assert_eq(te_pcr(0L, ext=256L), te_hex("000000007F00"))
  // 固定字节按 Table 2-21 手排：第 3 字节 = PTS[21..15]<<1 | marker(1)，所以 0 也不是 00 而是 01（与 ts_test 的 DTS 0 "1100010001" 同）
  assert_eq(te_stamp33(prefix=2, v=0L), te_hex("2100010001"))
  assert_eq(te_stamp33(prefix=2, v=90000L), te_hex("210005BF21"))
  // 2^33−900 = 0x1FFFFFC7C：[32..30]=111 → 0x2F；[29..22]=0xFF → FF；[21..15]=0x7F → FF；[14..0]=0x7C7C → b3 = 0xF8、b4 = (0x7C<<1)|1 = 0xF9
  // （v1 两次手算把 [29..22] 写成 7F、[14..0] 掩错成 0x4C7C——以 Table 2-21 位序重排为准）
  assert_eq(te_stamp33(prefix=2, v=8589934592L - 900L), te_hex("2FFFFFF8F9"))
  assert_eq(te_stamp33(prefix=1, v=0L), te_hex("1100010001"))
  assert_eq(te_stamp33(prefix=3, v=0L), te_hex("3100010001"))
  assert_eq(te_crc32(b"123456789"), 0x0376E6E7L)
  assert_eq(te_crc32(te_pat1()), 0L)
  assert_eq(te_crc32(te_pat2()), 0L)
  assert_eq(te_crc32(te_hex("00B0111234C100000001E1000002E200C354EBF0")), 0L)
  assert_eq(
    te_crc32(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ),
    0L,
  )
  // 音频 stream_id 按 Table 2-22（C00）、视频 E0：负载从 4 + 1 + 165 = 170 起，第 4 字节是 stream_id
  assert_eq(te_pes(0x102, 0, 100L, sid=0xC0)[173].to_int(), 0xC0)
  assert_eq(te_pes(0x101, 0, 100L)[173].to_int(), 0xE0)
}

///|
async test "te 正例·无断点：PTS 90000/91800/93600（TS 188 与 M2TS 192 同）→ pts 3 first 90000 last 93600 span 3600、wraps 0；全部包进统计（pes packets 3、packets 7、coverage full）；读量 = 头 2 次 + 1 窗 940；JSON 带 pes 0x101" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, 90000L) +
    te_pes(0x101, 1, 91800L) +
    te_pes(0x101, 2, 93600L)
  let rd = te_reader(pk)
  let r = @moodiainfo.probe(rd)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(false))
  let v = te_tag(r, "pes 0x101")
  assert_true(v.contains("stream_type 0x1B, packets 3, "), msg=v)
  assert_true(v.contains("pts 3 (first 90000, last 93600, span 3600"), msg=v)
  assert_eq(te_wraps(v), 0L)
  assert_eq(te_span(v), 3600L)
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains("packets 7 (188 bytes)"), msg=st)
  assert_true(st.contains("coverage full"), msg=st)
  assert_eq((rd.calls, rd.got), (3, 16L + 512L + 940L))
  let rd2 = te_reader(te_m2ts(pk))
  let r2 = @moodiainfo.probe(rd2)
  assert_eq(r2.container, @moodiainfo.Container::MpegTs(true))
  let v2 = te_tag(r2, "pes 0x101")
  assert_true(v2.contains("pts 3 (first 90000, last 93600, span 3600"), msg=v2)
  assert_true(
    te_tag(r2, "ts_packet_stats").contains("packets 7 (192 bytes)"),
    msg=te_tag(r2, "ts_packet_stats"),
  )
  assert_eq(rd2.calls, 3)
  let j = r2.to_json_string(indent=0)
  assert_true(j.contains("\"key\":\"pes 0x101\""))
  assert_true(j.contains("span 3600"))
}

///|
async test "te 正例·同一时基真 33 位回绕：2^33−900 → 0 → 900 → wraps 1、span 1800" {
  let top = 8589934592L - 900L
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, top) +
    te_pes(0x101, 1, 0L) +
    te_pes(0x101, 2, 900L)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x101")
  assert_true(
    v.contains("pts 3 (first 8589933692, last 8589935492, span 1800"),
    msg=v,
  )
  assert_eq(te_wraps(v), 1L)
  assert_eq(te_span(v), 1800L)
}

///|
async test "te 正例·PTS+DTS 双戳：PTS 90000/91800/93600、DTS 各早 900 → dts 3 first 89100 last 92700、pts 3 span 3600、wraps 0" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, 90000L, dts=89100L) +
    te_pes(0x101, 1, 91800L, dts=90900L) +
    te_pes(0x101, 2, 93600L, dts=92700L)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x101")
  assert_true(v.contains("pts 3 (first 90000, last 93600, span 3600"), msg=v)
  // 产品的 dts 段只印 count / first / last（不印 span）：按实际格式核值
  assert_true(v.contains("dts 3 (first 89100, last 92700)"), msg=v)
  assert_eq(te_wraps(v), 0L)
}

///|
/// 同 PID（= PCR_PID）时基中断文件：中断前 2 戳、旧基 PCR、中断点（discontinuity + 新基 PCR 0）、中断后 2 戳（新基）
fn te_file_same_pid(a1 : Int64, a2 : Int64, b1 : Int64, b2 : Int64) -> Bytes {
  te_head(te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)])) +
  te_pes(0x101, 0, a1) +
  te_pes(0x101, 1, a2) +
  te_pcr_pkt(0x101, 1, a2) +
  te_break_pcr(0x101, 1, 0L) +
  te_pes(0x101, 2, b1) +
  te_pes(0x101, 3, b2)
}

///|
async test "te 事实·同 PID 时基中断文件：断流前后包都进统计（pes packets 6、pts 4、packets 10、coverage full）、读量头 2 + 1 窗、JSON 有 pes 0x101" {
  let pk = te_file_same_pid(90000L, 91800L, 1800L, 3600L)
  let rd = te_reader(pk)
  let r = @moodiainfo.probe(rd)
  let v = te_tag(r, "pes 0x101")
  assert_true(v.contains("packets 6, "), msg=v)
  // ts_timing_joint1：跨时基 = 两段并列（旧基 90000/91800 一段、新基 1800/3600 一段），四个戳都计、跨段不相减
  assert_true(
    v.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x1B): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 2 (first 1800, last 3600, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains("packets 10 (188 bytes)"), msg=st)
  assert_true(st.contains("coverage full"), msg=st)
  assert_eq(rd.calls, 3)
  assert_true(r.to_json_string(indent=0).contains("\"key\":\"pes 0x101\""))
}

///|
async test "【正式红例·规范 2213–2216】te 同 PID 时基中断（中断前 90000/91800 旧基 PCR，中断后 1800/3600 新基）：不得首尾相减、不计假回绕 → span >= 0、wraps 0；实际 span −86400" {
  let r = @moodiainfo.probe(
    te_reader(te_file_same_pid(90000L, 91800L, 1800L, 3600L)),
  )
  te_assert_no_cross_base(te_tag(r, "pes 0x101"))
}

///|
async test "【正式红例·规范 2206–2209 + 2213–2216】te 同 PID 提前置 discontinuity（前一个仅适配字段包先置位、不带 PCR，中断点才带新 PCR）：时基点是新 PCR 那一包 → 同样 span >= 0、wraps 0；实际 span −86400" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, 90000L) +
    te_pes(0x101, 1, 91800L) +
    te_pcr_pkt(0x101, 1, 91800L) +
    te_disc_pkt(0x101, 1) +
    te_break_pcr(0x101, 1, 0L) +
    te_pes(0x101, 2, 1800L) +
    te_pes(0x101, 3, 3600L)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x101")
  // ts_timing_joint1：跨时基 = 两段并列（旧基 90000/91800 一段、新基 1800/3600 一段），四个戳都计、跨段不相减
  assert_true(
    v.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x1B): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 2 (first 1800, last 3600, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  te_assert_no_cross_base(v)
}

///|
async test "【正式红例·规范 2213–2216】te 同 PID 时基中断且两侧相差大（中断前 2^33−1800 / 2^33−900，中断后 900 / 1800）：不是回绕 → wraps 0、span >= 0；实际 wraps 1、span 3600" {
  let top = 8589934592L
  let r = @moodiainfo.probe(
    te_reader(te_file_same_pid(top - 1800L, top - 900L, 900L, 1800L)),
  )
  te_assert_no_cross_base(te_tag(r, "pes 0x101"))
}

///|
async test "【正式红例·规范 2213–2216】te M2TS（192）同 PID 时基中断：同样 span >= 0、wraps 0；实际 span −86400" {
  let rd = te_reader(te_m2ts(te_file_same_pid(90000L, 91800L, 1800L, 3600L)))
  let r = @moodiainfo.probe(rd)
  assert_eq(r.container, @moodiainfo.Container::MpegTs(true))
  let v = te_tag(r, "pes 0x101")
  // ts_timing_joint1：跨时基 = 两段并列（旧基 90000/91800 一段、新基 1800/3600 一段），四个戳都计、跨段不相减
  assert_true(
    v.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x1B): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 2 (first 1800, last 3600, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  te_assert_no_cross_base(v)
}

///|
/// 独立 PCR_PID 0x110 的时基中断文件：节目 1（视频 0x101 E0、音频 0x102 C00）各 2 戳旧基 | 0x110 旧基 PCR + 中断点 | 各 2 戳新基；
/// 不相关节目 2（PMT 0x0200、PCR 0x201、HEVC 0x201）三戳连续 100/200/300 贯穿
fn te_file_multi() -> Bytes {
  let head = te_psi_packet(0x0000, 0, te_pat2()) +
    te_null() +
    te_null() +
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x110, streams=[
        (0x1B, 0x101),
        (0x0F, 0x102),
      ]),
    ) +
    te_psi_packet(
      0x0200,
      0,
      te_pmt(program=2, version=0, pcr_pid=0x201, streams=[(0x24, 0x201)]),
    )
  head +
  te_pes(0x101, 0, 90000L) +
  te_pes(0x102, 0, 90000L, sid=0xC0) +
  te_pes(0x201, 0, 100L) +
  te_pes(0x101, 1, 91800L) +
  te_pes(0x102, 1, 91800L, sid=0xC0) +
  te_pes(0x201, 1, 200L) +
  te_pcr_pkt(0x110, 0, 91800L) +
  te_break_pcr(0x110, 0, 0L) +
  te_pes(0x101, 2, 1800L) +
  te_pes(0x102, 2, 900L, sid=0xC0) +
  te_pes(0x101, 3, 3600L) +
  te_pes(0x102, 3, 1800L, sid=0xC0) +
  te_pes(0x201, 2, 300L)
}

///|
async test "te 事实·独立 PCR_PID 中断文件：三路原始值与包数都进统计（0x101 pts 4 packets 4、0x102 pts 4 packets 4、0x201 pts 3 packets 3、packets 18、coverage full）、读量头 2 + 1 窗、JSON 三路都在" {
  let pk = te_file_multi()
  let rd = te_reader(pk)
  let r = @moodiainfo.probe(rd)
  let v1 = te_tag(r, "pes 0x101")
  let v2 = te_tag(r, "pes 0x102")
  let v3 = te_tag(r, "pes 0x201")
  // ts_timing_joint1：独立 PCR_PID 0x110 上的时基中断 → 节目 1 的两路 ES 都分成两段（旧基 / 新基），节目 2 不受影响
  assert_true(v1.contains("stream_type 0x1B, packets 4, "), msg=v1)
  assert_true(
    v1.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x1B): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v1,
  )
  assert_true(
    v1.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 2 (first 1800, last 3600, span 1800",
    ),
    msg=v1,
  )
  assert_true(v2.contains("stream_type 0x0F, packets 4, "), msg=v2)
  assert_true(
    v2.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x0F): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v2,
  )
  assert_true(
    v2.contains(
      "seg 2 (time_base, stream_type 0x0F): pts 2 (first 900, last 1800, span 900",
    ),
    msg=v2,
  )
  assert_true(v3.contains("stream_type 0x24, packets 3, "), msg=v3)
  assert_true(v3.contains("pts 3 (first 100, last 300, span 200"), msg=v3)
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains("packets 18 (188 bytes)"), msg=st)
  assert_true(st.contains("coverage full"), msg=st)
  assert_eq(rd.calls, 3)
  let j = r.to_json_string(indent=0)
  for
    k in [
      "\"key\":\"pes 0x101\"", "\"key\":\"pes 0x102\"", "\"key\":\"pes 0x201\"",
    ] {
    assert_true(j.contains(k), msg=k)
  }
}

///|
async test "【正式红例·规范 2200–2205 + 3871】te 独立 PCR_PID 0x110 时基中断 → 节目 1 视频 0x101：span >= 0、wraps 0；实际 span −86400" {
  let r = @moodiainfo.probe(te_reader(te_file_multi()))
  te_assert_no_cross_base(te_tag(r, "pes 0x101"))
}

///|
async test "【正式红例·规范 2200–2205 + 3871】te 独立 PCR_PID 0x110 时基中断 → 节目 1 音频 0x102（C00）：span >= 0、wraps 0；实际 span −88200" {
  let r = @moodiainfo.probe(te_reader(te_file_multi()))
  te_assert_no_cross_base(te_tag(r, "pes 0x102"))
}

///|
async test "te 正例·独立 PCR_PID 中断 → 不相关节目 2 的 ES 0x201 不受影响：pts 3 first 100 last 300 span 200、wraps 0" {
  let r = @moodiainfo.probe(te_reader(te_file_multi()))
  let v = te_tag(r, "pes 0x201")
  assert_true(v.contains("pts 3 (first 100, last 300, span 200"), msg=v)
  assert_eq((te_wraps(v), te_span(v)), (0L, 200L))
}

///|
async test "te 正例·非时基中断（2217–2228 / 2087–2093）：非 PCR_PID 上 CC 跳号 + 仅适配字段包（CC 不递增）+ TEI 包 → 时基不变 span 200、wraps 0（库策略另计 cc_jump 1 / error 1）；重复包计 duplicate 1 且 PTS 不重复计；同计数异内容计 dup_conflict 1" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x101, streams=[
      (0x1B, 0x101),
      (0x0F, 0x102),
    ]),
  )
  let pk = head +
    te_pes(0x102, 0, 100L, sid=0xC0) +
    te_pes(0x102, 2, 200L, sid=0xC0) +
    te_af_only(0x102, 2) +
    te_pes(0x102, 3, 300L, sid=0xC0)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x102")
  assert_true(v.contains("pts 3 (first 100, last 300, span 200"), msg=v)
  assert_eq(te_wraps(v), 0L)
  assert_true(
    te_tag(r, "ts_packet_stats").contains("cc_jump 1,"),
    msg=te_tag(r, "ts_packet_stats"),
  )
  let pk2 = head +
    te_pes(0x102, 0, 100L, sid=0xC0) +
    te_tei(0x102, 1) +
    te_pes(0x102, 2, 200L, sid=0xC0) +
    te_pes(0x102, 3, 300L, sid=0xC0)
  let r2 = @moodiainfo.probe(te_reader(pk2))
  let v2 = te_tag(r2, "pes 0x102")
  assert_true(v2.contains("pts 3 (first 100, last 300, span 200"), msg=v2)
  assert_eq(te_wraps(v2), 0L)
  assert_true(
    te_tag(r2, "ts_packet_stats").contains("error 1,"),
    msg=te_tag(r2, "ts_packet_stats"),
  )
  // 重复包：同 CC 同内容（2090–2093）→ duplicate 1，PTS 只计一次
  let p0 = te_pes(0x102, 0, 100L, sid=0xC0)
  let pk3 = head + p0 + p0 + te_pes(0x102, 1, 200L, sid=0xC0)
  let r3 = @moodiainfo.probe(te_reader(pk3))
  let v3 = te_tag(r3, "pes 0x102")
  assert_true(v3.contains("pts 2 (first 100, last 200, span 100"), msg=v3)
  assert_true(
    te_tag(r3, "ts_packet_stats").contains("duplicate 1,"),
    msg=te_tag(r3, "ts_packet_stats"),
  )
  // 同计数异内容 → dup_conflict 1
  let pk4 = head +
    te_pes(0x102, 0, 100L, sid=0xC0) +
    te_pes(0x102, 0, 200L, sid=0xC0) +
    te_pes(0x102, 1, 300L, sid=0xC0)
  let r4 = @moodiainfo.probe(te_reader(pk4))
  assert_true(
    te_tag(r4, "ts_packet_stats").contains("dup_conflict 1,"),
    msg=te_tag(r4, "ts_packet_stats"),
  )
}

///|
async test "te 正例·PMT 换版：同内容 v1 不改映射（视频 span 200）；v2 撤销音频 0x102 → 之后 0x102 不解析（pts 停在 2、unmapped 2）" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x101, streams=[
      (0x1B, 0x101),
      (0x0F, 0x102),
    ]),
  )
  let pk = head +
    te_pes(0x101, 0, 1000L) +
    te_pes(0x102, 0, 100L, sid=0xC0) +
    te_psi_packet(
      0x0100,
      1,
      te_pmt(program=1, version=1, pcr_pid=0x101, streams=[
        (0x1B, 0x101),
        (0x0F, 0x102),
      ]),
    ) +
    te_pes(0x101, 1, 1100L) +
    te_pes(0x102, 1, 200L, sid=0xC0) +
    te_psi_packet(
      0x0100,
      2,
      te_pmt(program=1, version=2, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 2, 1200L) +
    te_pes(0x102, 2, 300L, sid=0xC0) +
    te_pes(0x102, 3, 400L, sid=0xC0)
  let r = @moodiainfo.probe(te_reader(pk))
  let v1 = te_tag(r, "pes 0x101")
  assert_true(v1.contains("pts 3 (first 1000, last 1200, span 200"), msg=v1)
  let v2 = te_tag(r, "pes 0x102")
  assert_true(v2.contains("pts 2 (first 100, last 200, span 100"), msg=v2)
  assert_true(
    te_tag(r, "ts_packet_stats").contains("unmapped 2,"),
    msg=te_tag(r, "ts_packet_stats"),
  )
}

///|
/// 【异常输入例】跳版本的复用文件：v0（音频 0x0F→0x102）→ 一戳 → v2 撤销（跳过 v1，违反 3861–3862「+1 mod 32」）→ 一戳（撤销期）→ v3 重登记 0x1B → 两戳
fn te_file_reuse_skip() -> Bytes {
  te_head(
    te_pmt(program=1, version=0, pcr_pid=0x101, streams=[
      (0x1B, 0x101),
      (0x0F, 0x102),
    ]),
  ) +
  te_pes(0x102, 0, 100L, sid=0xC0) +
  te_psi_packet(
    0x0100,
    1,
    te_pmt(program=1, version=2, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
  ) +
  te_pes(0x102, 1, 200L, sid=0xC0) +
  te_psi_packet(
    0x0100,
    2,
    te_pmt(program=1, version=3, pcr_pid=0x101, streams=[
      (0x1B, 0x101),
      (0x1B, 0x102),
    ]),
  ) +
  te_pes(0x102, 2, 300L) +
  te_pes(0x102, 3, 400L)
}

///|
/// 连续版本复用文件（3861–3862 +1 mod 32；PMT PID 的 CC 0/1/2 正确递增；CRC 由独立实现追加）：
/// v0 音频 0x0F→0x102 → 0x102 一戳（C00，100）→ v1 撤销 0x102 → 0x102 一戳（撤销期，200，不计）→ v2 重登记 0x102 为视频 0x1B → 0x102 两戳（E0，300/400）
fn te_file_reuse_seq() -> Bytes {
  te_head(
    te_pmt(program=1, version=0, pcr_pid=0x101, streams=[
      (0x1B, 0x101),
      (0x0F, 0x102),
    ]),
  ) +
  te_pes(0x102, 0, 100L, sid=0xC0) +
  te_psi_packet(
    0x0100,
    1,
    te_pmt(program=1, version=1, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
  ) +
  te_pes(0x102, 1, 200L, sid=0xC0) +
  te_psi_packet(
    0x0100,
    2,
    te_pmt(program=1, version=2, pcr_pid=0x101, streams=[
      (0x1B, 0x101),
      (0x1B, 0x102),
    ]),
  ) +
  te_pes(0x102, 2, 300L) +
  te_pes(0x102, 3, 400L)
}

///|
/// PTS+DTS 双戳跨时基文件：旧基 PCR + 中断点（新基 PCR）；段内 PTS/DTS 递增、PTS ≥ DTS；两侧双戳不同
fn te_file_double(a1 : Int64, a2 : Int64, b1 : Int64, b2 : Int64) -> Bytes {
  te_head(te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)])) +
  te_pes(0x101, 0, a1, dts=a1 - 900L) +
  te_pes(0x101, 1, a2, dts=a2 - 900L) +
  te_pcr_pkt(0x101, 1, a2) +
  te_break_pcr(0x101, 1, 0L) +
  te_pes(0x101, 2, b1, dts=b1 - 900L) +
  te_pes(0x101, 3, b2, dts=b2 - 900L)
}

///|
async test "te 异常输入·跳版本复用（v0→v2→v3）：复用后 0x102 的两戳重新解析（last 400、pts 计数含复用后两戳）、撤销期那戳不解析（unmapped 1）；版本跳号本身不作断言" {
  let r = @moodiainfo.probe(te_reader(te_file_reuse_skip()))
  let v = te_tag(r, "pes 0x102")
  // 同一 PID 条目沿用（100 → 300 → 400）或复用后重开（300 → 400）都算重新解析
  assert_true(v.contains("pts 3 (") || v.contains("pts 2 ("), msg=v)
  assert_true(v.contains("last 400"), msg=v)
  assert_true(
    te_tag(r, "ts_packet_stats").contains("unmapped 1,"),
    msg=te_tag(r, "ts_packet_stats"),
  )
}

///|
async test "te 异常输入·跳版本复用：pes 标签按当前映射写 stream_type（ts_timing_joint1 改正：V 的旧断言是「仍写首绑的 0x0F」记录现象；现在标签头写最终绑定 0x1B，首绑的 0x0F 只留在段列表里）" {
  let v = te_tag(
    @moodiainfo.probe(te_reader(te_file_reuse_skip())),
    "pes 0x102",
  )
  assert_true(v.contains("stream_type 0x1B, "), msg=v)
  assert_true(v.contains("stream_type 0x0F)"), msg=v)
}

///|
async test "te 事实·连续版本复用（v0→v1→v2，PMT CC 0/1/2，音频→撤销→视频）：公开轨按最终 PMT 出 0x102 为视频 h264（stream_type 0x1B）、pes 标签在、JSON 都在；复用后两戳重新解析（last 400）、撤销期那戳不解析（unmapped 1）" {
  let r = @moodiainfo.probe(te_reader(te_file_reuse_seq()))
  let v = te_tag(r, "pes 0x102")
  assert_true(v.contains("last 400"), msg=v)
  assert_true(
    te_tag(r, "ts_packet_stats").contains("unmapped 1,"),
    msg=te_tag(r, "ts_packet_stats"),
  )
  // 公开轨：最终 PMT v2 把 0x102 登记为 0x1B → 轨 id 0x102、codec h264
  let mut found = false
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(x) =>
        if x.id == 0x102 && x.codec == Some("h264") {
          found = true
        }
      _ => ()
    }
  }
  assert_true(found, msg="公开轨缺 0x102 h264")
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"key\":\"pes 0x102\""), msg=j)
  assert_true(
    j.contains("\"kind\":\"video\",\"id\":258,\"codec\":\"h264\""),
    msg=j,
  )
}

///|
async test "【正式红例·Table 2-22 + 3861–3868】te 连续版本复用改类型（音频 0x0F → 撤销 → 视频 0x1B）：同一 PID 上两种类型的时间戳不得拼成一个跨度（不得出现 first 100, last 400 这样的同一条列）；实际 pts 3 (first 100, last 400" {
  let v = te_tag(@moodiainfo.probe(te_reader(te_file_reuse_seq())), "pes 0x102")
  assert_false(v.contains("first 100, last 400"), msg=v)
}

///|
async test "【正式红例·2.4.4.9 / 3871】te 连续版本复用改类型：pes 标签应按当前映射写 stream_type 0x1B；实际仍写首绑的 0x0F（记录现象，标签拼法本身不是规范硬性要求）" {
  let v = te_tag(@moodiainfo.probe(te_reader(te_file_reuse_seq())), "pes 0x102")
  assert_true(v.contains("stream_type 0x1B, "), msg=v)
}

///|
async test "te 事实·PTS+DTS 双戳跨时基文件：断流前后包都进统计（pes packets 6、pts 4、dts 4、packets 10、coverage full）、读量头 2 + 1 窗、JSON 有 pes 0x101" {
  let rd = te_reader(te_file_double(90000L, 91800L, 1800L, 3600L))
  let r = @moodiainfo.probe(rd)
  let v = te_tag(r, "pes 0x101")
  assert_true(v.contains("packets 6, "), msg=v)
  // ts_timing_joint1：跨时基 = 两段并列（旧基 90000/91800 一段、新基 1800/3600 一段），四个戳都计、跨段不相减
  assert_true(
    v.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x1B): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 2 (first 1800, last 3600, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  // 双戳也按段：seg 1 dts 2 (first 89100, last 90900)、seg 2 dts 2 (first 900, last 2700)；总数 dts 4
  assert_true(v.contains("dts 2 (first 89100, last 90900)"), msg=v)
  assert_true(v.contains("dts 2 (first 900, last 2700)"), msg=v)
  assert_true(v.contains(", dts 4,"), msg=v)
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains("packets 10 (188 bytes)"), msg=st)
  assert_true(st.contains("coverage full"), msg=st)
  assert_eq(rd.calls, 3)
  assert_true(r.to_json_string(indent=0).contains("\"key\":\"pes 0x101\""))
}

///|
async test "【正式红例·规范 2213–2216】te PTS+DTS 双戳跨时基（前 90000/89100、91800/90900 旧基 PCR；后 1800/900、3600/2700 新基）：段内递增、PTS ≥ DTS，不是回绕也不是乱序 → wraps 0、pts_reorder 0、dts_reorder 0 且 span ≥ 0；实际 pts_reorder 1、dts_reorder 1、span −86400" {
  let v = te_tag(
    @moodiainfo.probe(te_reader(te_file_double(90000L, 91800L, 1800L, 3600L))),
    "pes 0x101",
  )
  assert_true(te_span(v) >= 0L, msg="跨时基首尾相减: " + v)
  assert_eq(te_wraps(v), 0L, msg=v)
  assert_eq(te_num_after(v, "pts_reorder "), 0L, msg="跨时基假乱序: " + v)
  assert_eq(te_num_after(v, "dts_reorder "), 0L, msg="跨时基假乱序: " + v)
}

///|
async test "【正式红例·规范 2213–2216】te PTS+DTS 双戳跨时基且两侧相差大（前 2^33−1800 / 2^33−900；后 900 / 1800）：不是回绕 → wraps 0；实际 wraps 1" {
  let top = 8589934592L
  let v = te_tag(
    @moodiainfo.probe(
      te_reader(te_file_double(top - 1800L, top - 900L, 900L, 1800L)),
    ),
    "pes 0x101",
  )
  assert_eq(te_wraps(v), 0L, msg="跨时基假回绕: " + v)
}

///|
async test "【正式红例·规范 2213–2216】te 正向错拼反例（固定字节）：中断前 1800/3600（旧基小）、中断后 90000/91800（新基大）→ 首尾相减得正值 90000 也不是跨度：不得把两个时基拼成一个跨度（不得出现 first 1800, last 91800）；span ≥ 0 放得过这种误拼，故用本反例固定" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, 1800L) +
    te_pes(0x101, 1, 3600L) +
    te_pcr_pkt(0x101, 1, 3600L) +
    te_break_pcr(0x101, 1, 0L) +
    te_pes(0x101, 2, 90000L) +
    te_pes(0x101, 3, 91800L)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x101")
  // ts_timing_joint1：正确呈现 = 两段并列（旧基 1800/3600 一段、新基 90000/91800 一段），跨段不相减
  assert_true(
    v.contains(
      "pts 4 in 2 segments (seg 1 (start, stream_type 0x1B): pts 2 (first 1800, last 3600, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 2 (first 90000, last 91800, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_false(v.contains("first 1800, last 91800"), msg=v)
  assert_eq(te_wraps(v), 0L, msg=v)
}

///|
async test "te 边界对照·PSI 在 512 头窗内收齐（PAT + PMT 紧挨）：按 D 既定读量策略只扫到前缀——packets_scanned 2、coverage prefix 376/1316 bytes、stop psi_complete，只有头窗 2 次读；不对未读包做任何推断" {
  let pk = te_psi_packet(0x0000, 0, te_pat1()) +
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, 90000L) +
    te_pes(0x101, 1, 91800L) +
    te_break_pcr(0x101, 1, 0L) +
    te_pes(0x101, 2, 1800L) +
    te_pes(0x101, 3, 3600L)
  assert_eq(pk.length(), 7 * 188)
  let rd = te_reader(pk)
  let r = @moodiainfo.probe(rd)
  let st = te_tag(r, "ts_packet_stats")
  assert_true(
    st.contains(
      "packets_scanned 2 (188 bytes; total unknown, coverage prefix 376/1316 bytes, stop psi_complete)",
    ),
    msg=st,
  )
  assert_eq((rd.calls, rd.got), (2, 16L + 512L))
  // 2 个包 = PAT + PMT，都是 PSI；没有任何 PES 进统计
  assert_true(st.contains("psi 2, "), msg=st)
}

///|
/// 数一数报告里以 prefix 开头的标签个数
fn te_count_tags(r : @moodiainfo.Report, prefix : String) -> Int32 {
  let mut n = 0
  for t in r.tags {
    if t.key.has_prefix(prefix) {
      n = n + 1
    }
  }
  n
}

///|
async test "ts_timing_joint1 PCR 事实·同 PID：PCR 91800（旧基）→ 中断点 PCR 0（新基）→ pcr 0x101 = 2 个时基各 1 个 PCR、time_base_changes 1、wraps 0；stats 记 discontinuity_indicator 1 (es 0, pcr 1)" {
  let r = @moodiainfo.probe(
    te_reader(te_file_same_pid(90000L, 91800L, 1800L, 3600L)),
  )
  assert_eq(
    te_tag(r, "pcr 0x101"),
    "program 1, pcr 2 in 2 time bases (base 1: pcr 1 (first 91800, last 91800, span 0 tick 90 kHz); base 2: pcr 1 (first 0, last 0, span 0 tick 90 kHz); spans are not duration), time_base_changes 1",
  )
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains(", discontinuity_indicator 1 (es 0, pcr 1)"), msg=st)
  assert_false(st.contains("remap"), msg=st)
}

///|
async test "ts_timing_joint1 PCR 事实·提前置位（2206–2209）：前一个仅适配字段包先置位（无 PCR）、中断点带新 PCR → 两个指示位包、中断只在含新 PCR 的那一包：pcr 2 个时基、time_base_changes 1、disc_too_close 0；ES 的 4 个戳仍分两段" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x101, streams=[(0x1B, 0x101)]),
    ) +
    te_pes(0x101, 0, 90000L) +
    te_pes(0x101, 1, 91800L) +
    te_pcr_pkt(0x101, 1, 91800L) +
    te_disc_pkt(0x101, 1) +
    te_break_pcr(0x101, 1, 0L) +
    te_pes(0x101, 2, 1800L) +
    te_pes(0x101, 3, 3600L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x101"),
    "program 1, pcr 2 in 2 time bases (base 1: pcr 1 (first 91800, last 91800, span 0 tick 90 kHz); base 2: pcr 1 (first 0, last 0, span 0 tick 90 kHz); spans are not duration), time_base_changes 1",
  )
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains(", discontinuity_indicator 2 (es 0, pcr 2)"), msg=st)
  assert_true(
    te_tag(r, "pes 0x101").contains("pts 4 in 2 segments ("),
    msg=te_tag(r, "pes 0x101"),
  )
}

///|
async test "ts_timing_joint1 PCR 事实·同一时基真 33 位回绕：PCR 2^33−900 → 0 → 900（无 discontinuity）→ pcr 3 first 8589933692 last 8589935492 span 1800、wraps 1、time_base_changes 0" {
  let top = 8589934592L
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x110, streams=[(0x1B, 0x101)]),
    ) +
    te_pcr_pkt(0x110, 0, top - 900L) +
    te_pes(0x101, 0, top - 900L) +
    te_pcr_pkt(0x110, 1, 0L) +
    te_pes(0x101, 1, 0L) +
    te_pcr_pkt(0x110, 2, 900L) +
    te_pes(0x101, 2, 900L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 3 (first 8589933692, last 8589935492, span 1800 tick 90 kHz; span is not duration), time_base_changes 0, wraps 1",
  )
  // ES 同步真回绕：一段内 wraps 1、span 1800
  let v = te_tag(r, "pes 0x101")
  assert_true(
    v.contains(
      "pts 3 (first 8589933692, last 8589935492, span 1800 tick 90 kHz",
    ),
    msg=v,
  )
  assert_eq(te_wraps(v), 1L)
  assert_eq(te_count_tags(r, "pcr "), 1)
}

///|
async test "ts_timing_joint1 PCR 事实·pcr_bad：PCR 六位 reserved 非全 1（00 00 00 00 00 00）→ pcr_bad 1、没有 PCR 计数；出一条只含诊断的 pcr 标签（无有效读数）；ES 时间戳照常一段" {
  let pk = te_head(
      te_pmt(program=1, version=0, pcr_pid=0x110, streams=[(0x1B, 0x101)]),
    ) +
    te_packet(
      0x110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=Bytes::make(6, 0x00)),
    ) +
    te_pes(0x101, 0, 90000L) +
    te_pes(0x101, 1, 91800L)
  let r = @moodiainfo.probe(te_reader(pk))
  // 计时 PCR 坏值归属复核（复核判据）：原断言「不出 pcr 标签」（te_count_tags == 0）与复核疑点 A-2 判据直接冲突——
  // 冲突首败见复核记录；按令只把本项改成更强的精确断言：恰一条、挂在收到坏值的 PID 上、只有诊断没有有效读数
  //（无 first / last / span / time_base_changes），其余断言（ES 时间戳）不动
  assert_eq(te_count_tags(r, "pcr "), 1)
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 0 (no valid PCR on this pid), pcr_bad 1",
  )
  assert_false(te_tag(r, "pcr 0x110").contains("first"))
  assert_true(
    te_tag(r, "pes 0x101").contains("pts 2 (first 90000, last 91800, span 1800"),
    msg=te_tag(r, "pes 0x101"),
  )
}

///|
async test "ts_timing_joint1 非 PCR_PID 三连指示位（2227–2228 不允许）：0x101 上连续三个仅适配字段包置位 → disc_three_in_row 1、discontinuity_indicator 3 (es 3, pcr 0)；两个连置不记异常；时基不变（一段）" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x110, streams=[(0x1B, 0x101)]),
  )
  let pk3 = head +
    te_pes(0x101, 0, 90000L) +
    te_disc_pkt(0x101, 1) +
    te_disc_pkt(0x101, 1) +
    te_disc_pkt(0x101, 1) +
    te_pes(0x101, 2, 91800L)
  let r3 = @moodiainfo.probe(te_reader(pk3))
  let st3 = te_tag(r3, "ts_packet_stats")
  assert_true(
    st3.contains(", discontinuity_indicator 3 (es 3, pcr 0)"),
    msg=st3,
  )
  assert_true(st3.contains(", disc_three_in_row 1"), msg=st3)
  assert_eq(te_count_tags(r3, "pcr "), 0)
  assert_true(
    te_tag(r3, "pes 0x101").contains(
      "pts 2 (first 90000, last 91800, span 1800",
    ),
    msg=te_tag(r3, "pes 0x101"),
  )
  let pk2 = head +
    te_pes(0x101, 0, 90000L) +
    te_disc_pkt(0x101, 1) +
    te_disc_pkt(0x101, 1) +
    te_pes(0x101, 2, 91800L)
  let st2 = te_tag(@moodiainfo.probe(te_reader(pk2)), "ts_packet_stats")
  assert_true(
    st2.contains(", discontinuity_indicator 2 (es 2, pcr 0)"),
    msg=st2,
  )
  assert_false(st2.contains("disc_three_in_row"), msg=st2)
}

///|
async test "ts_timing_joint1 恶意多 PID 有界：两节目各 32 路 ES + 200 个未绑定 PID + 两个独立 PCR_PID 的 50 KB 文件 → PSI 收齐后继续扫到文件尾（271 包全覆盖）：pes 标签 64、pcr 2、unmapped 202、ambiguous 0、remap 0、读 7 次；轨 64 按 PMT 出；PID 索引 / 段表有界不随输入放大" {
  let s1 : Array[(Int32, Int32)] = []
  let s2 : Array[(Int32, Int32)] = []
  for i in 0..<32 {
    s1.push((0x1B, 0x101 + i))
    s2.push((0x0F, 0x201 + i))
  }
  let head = te_psi_packet(0x0000, 0, te_pat2()) +
    te_null() +
    te_null() +
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x1FF1, streams=s1),
    ) +
    te_psi_packet(
      0x0200,
      0,
      te_pmt(program=2, version=0, pcr_pid=0x1FF2, streams=s2),
    )
  let mut body = te_pcr_pkt(0x1FF1, 0, 1000L) + te_pcr_pkt(0x1FF2, 0, 2000L)
  for i in 0..<32 {
    body = body + te_pes(0x101 + i, 0, 100L + i.to_int64() * 10L)
    body = body + te_pes(0x201 + i, 0, 500L + i.to_int64() * 10L, sid=0xC0)
  }
  for i in 0..<200 {
    body = body +
      te_packet(0x1000 + i, 0, pusi=false, payload=b"", af=te_af(flags=0x00))
  }
  let rd = te_reader(head + body)
  let r = @moodiainfo.probe(rd)
  // PSI 齐后仍有 64 路本质流要统计载荷 → 继续按窗口读到文件尾（271 包全覆盖、stop trailing）；
  // 包 1 PAT、2–3 空、4–5 PMT、6–7 PCR、8–66 PES、之后是剩余载荷包
  let st = te_tag(r, "ts_packet_stats")
  assert_true(st.contains("packets 271 (188 bytes), null 2,"), msg=st)
  assert_true(st.contains("coverage full"), msg=st)
  // 200 个未绑定 PID 的包现在也扫到：unmapped 202（含两包其它）
  assert_true(st.contains(", psi 3, unmapped 202, ambiguous 0"), msg=st)
  assert_false(st.contains("remap"), msg=st)
  // 继续扫到尾后 64 路 ES 都有包：pes 标签 64
  assert_eq(te_count_tags(r, "pes "), 64)
  assert_eq(te_count_tags(r, "pcr "), 2)
  assert_eq(r.tracks.length(), 64)
  // 头 16 + 首窗 512 + 四窗到尾（12408 / 24840 / 37272 / 49704 → 剩余 1244）
  assert_eq(rd.calls, 7)
}

///|
async test "ts_timing_joint1 disc_too_close（2210–2211）：独立 PCR_PID 0x110 两次中断之间新时基只收到 1 个 PCR → disc_too_close 1、time_base_changes 2；ES 0x101 的戳按三次时基分三段（每段 ≥ 0）；中间给足两个 PCR 则不记" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x110, streams=[(0x1B, 0x101)]),
  )
  let pk = head +
    te_pcr_pkt(0x110, 0, 90000L) +
    te_pes(0x101, 0, 90000L) +
    te_break_pcr(0x110, 1, 0L) +
    te_pes(0x101, 1, 1000L) +
    te_break_pcr(0x110, 2, 500000L) +
    te_pes(0x101, 2, 500000L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 3 in 3 time bases (base 1: pcr 1 (first 90000, last 90000, span 0 tick 90 kHz); base 2: pcr 1 (first 0, last 0, span 0 tick 90 kHz); base 3: pcr 1 (first 500000, last 500000, span 0 tick 90 kHz); spans are not duration), time_base_changes 2, disc_too_close 1",
  )
  let v = te_tag(r, "pes 0x101")
  assert_true(v.contains("pts 3 in 3 segments ("), msg=v)
  assert_eq(te_wraps(v), 0L)
  // 给足：base 2 两个 PCR 后再中断 → 不记
  let ok = head +
    te_pcr_pkt(0x110, 0, 90000L) +
    te_break_pcr(0x110, 1, 0L) +
    te_pcr_pkt(0x110, 2, 1000L) +
    te_pcr_pkt(0x110, 3, 2000L) +
    te_break_pcr(0x110, 0, 500000L)
  let r2 = @moodiainfo.probe(te_reader(ok))
  assert_true(
    te_tag(r2, "pcr 0x110").contains("time_base_changes 2"),
    msg=te_tag(r2, "pcr 0x110"),
  )
  assert_false(
    te_tag(r2, "pcr 0x110").contains("disc_too_close"),
    msg=te_tag(r2, "pcr 0x110"),
  )
}

///|
/// 任意 PAT：tsid / 版本 / (节目号, PMT PID) 列表（section_length = 9 + 4n，含 CRC）
fn te_pat_any(
  tsid : Int32,
  version : Int32,
  progs : Array[(Int32, Int32)],
) -> Bytes {
  let len = 9 + 4 * progs.length()
  let out : Array[Byte] = [
    0x00,
    (0xB0 | ((len >> 8) & 0x0F)).to_byte(),
    (len & 0xFF).to_byte(),
    ((tsid >> 8) & 0xFF).to_byte(),
    (tsid & 0xFF).to_byte(),
    (0xC1 | ((version & 0x1F) << 1)).to_byte(),
    0x00,
    0x00,
  ]
  for p in progs {
    let (num, pid) = p
    out.push(((num >> 8) & 0xFF).to_byte())
    out.push((num & 0xFF).to_byte())
    out.push((0xE0 | ((pid >> 8) & 0x1F)).to_byte())
    out.push((pid & 0xFF).to_byte())
  }
  te_section(Bytes::from_array(out))
}

///|
/// 手写第 4 字节的包（校核③用）：b3 整字节手给（tsc / afc / cc），body 从适配字段长度字节起，不足 184 补 0xFF
fn te_raw_pkt(pid : Int32, b3 : Int32, body~ : Bytes) -> Bytes {
  Bytes::from_array([
    0x47,
    ((pid >> 8) & 0x1F).to_byte(),
    (pid & 0xFF).to_byte(),
    b3.to_byte(),
  ]) +
  body +
  Bytes::make(184 - body.length(), 0xFF)
}

///|
/// 把一个正常包改成 TS 层加扰（TSC=1）：其余字节照抄
fn te_scr_of(pkt : Bytes) -> Bytes {
  Bytes::from_array([
    0x47,
    pkt[1],
    pkt[2],
    (0x50 | (pkt[3].to_int() & 0x0F)).to_byte(),
  ]) +
  pkt[4:].to_owned()
}

///|
/// 【异常输入例】校核②·同下标换节目 / 换 tsid：旧节目的 ES 段与 PCR 不并入新节目（remap、PCR 条目按节目 + tsid 分开、key 带后缀）
async test "校核②·同下标换节目 / 换 tsid：ES 另起一段（remap 2），PCR 条目按节目 / tsid 分开（三条 pcr 0x0100 标签）" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x0100, streams=[(0x1B, 0x0101)]),
  )
  let pk = head +
    te_pcr_pkt(0x0100, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_psi_packet(0x0000, 1, te_pat_any(0x1234, 1, [(7, 0x0100)])) +
    te_psi_packet(
      0x0100,
      1,
      te_pmt(program=7, version=0, pcr_pid=0x0100, streams=[(0x1B, 0x0101)]),
    ) +
    te_pcr_pkt(0x0100, 2, 200L) +
    te_pes(0x0101, 1, 5000L) +
    te_psi_packet(0x0000, 2, te_pat_any(0x5678, 0, [(1, 0x0100)])) +
    te_psi_packet(
      0x0100,
      2,
      te_pmt(program=1, version=0, pcr_pid=0x0100, streams=[(0x1B, 0x0101)]),
    ) +
    te_pcr_pkt(0x0100, 3, 300L) +
    te_pes(0x0101, 2, 9000L)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x101")
  assert_true(
    v.contains(
      "pts 3 in 3 segments (seg 1 (start, stream_type 0x1B): pts 1 (first 1000, last 1000, span 0",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (remap, stream_type 0x1B): pts 1 (first 5000, last 5000, span 0",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 3 (remap, stream_type 0x1B): pts 1 (first 9000, last 9000, span 0",
    ),
    msg=v,
  )
  assert_eq(te_count_tags(r, "pcr 0x100"), 3)
  assert_eq(
    te_tag(r, "pcr 0x100 program 1 tsid 0x1234"),
    "program 1, pcr 1 (first 100, last 100, span 0 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_eq(
    te_tag(r, "pcr 0x100 program 7"),
    "program 7, pcr 1 (first 200, last 200, span 0 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_eq(
    te_tag(r, "pcr 0x100 program 1 tsid 0x5678"),
    "program 1, pcr 1 (first 300, last 300, span 0 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  let stats = te_tag(r, "ts_packet_stats")
  assert_true(stats.contains(", remap 2,"), msg=stats)
}

///|
/// 校核②·同节目在 PAT 里重排（节目 1、2 互换下标）：不算映射变化——不断段、不计 remap、PCR 记录保留
async test "校核②·同节目在 PAT 里重排：不断段、不计 remap、PCR 记录保留（pcr 2 跨重排连续）" {
  let head = te_psi_packet(
      0x0000,
      0,
      te_pat_any(0x1234, 0, [(1, 0x0100), (2, 0x0200)]),
    ) +
    te_null() +
    te_null()
  let pk = head +
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x0100, streams=[(0x1B, 0x0101)]),
    ) +
    te_psi_packet(
      0x0200,
      0,
      te_pmt(program=2, version=0, pcr_pid=0x0200, streams=[(0x0F, 0x0102)]),
    ) +
    te_pcr_pkt(0x0100, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_pes(0x0102, 0, 100L, sid=0xC0) +
    te_psi_packet(0x0000, 1, te_pat_any(0x1234, 1, [(2, 0x0200), (1, 0x0100)])) +
    te_pes(0x0101, 1, 2000L) +
    te_pes(0x0102, 1, 200L, sid=0xC0) +
    te_pcr_pkt(0x0100, 1, 200L)
  let r = @moodiainfo.probe(te_reader(pk))
  // 重排前 1000、重排后 2000：同一段里连续（span 1000），没被当成映射变化切开
  assert_true(
    te_tag(r, "pes 0x101").contains("pts 2 (first 1000, last 2000, span 1000"),
    msg=te_tag(r, "pes 0x101"),
  )
  assert_true(
    te_tag(r, "pes 0x102").contains("pts 2 (first 100, last 200, span 100"),
    msg=te_tag(r, "pes 0x102"),
  )
  let stats = te_tag(r, "ts_packet_stats")
  assert_false(stats.contains("remap"), msg=stats)
  // 节目 2 的 PCR_PID 0x0200 上没有 PCR 包 → 不出 pcr 标签（只给拿到过 PCR 的节目）
  assert_eq(te_count_tags(r, "pcr "), 1)
  assert_eq(
    te_tag(r, "pcr 0x100"),
    "program 1, pcr 2 (first 100, last 200, span 100 tick 90 kHz; span is not duration), time_base_changes 0",
  )
}

///|
/// 校核②·PCR_PID 切换：新 PID 的第一个 PCR 另起一条（不复用旧 PID 的 PCR）、旧 PID 之后的 PCR 不再算、节目下 ES 断旧段
async test "校核②·PCR_PID 切换：旧 PID 之后的 PCR 不算、新 PID 另起一条（pcr_pid_changes 1）、ES 断旧段（remap 1）" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x0100, streams=[(0x1B, 0x0101)]),
  )
  let pk = head +
    te_pcr_pkt(0x0100, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_psi_packet(
      0x0100,
      1,
      te_pmt(program=1, version=1, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_pcr_pkt(0x0110, 0, 50L) +
    te_pcr_pkt(0x0100, 2, 90000L) +
    te_pes(0x0101, 1, 2000L) +
    te_pcr_pkt(0x0110, 1, 150L)
  let r = @moodiainfo.probe(te_reader(pk))
  let v = te_tag(r, "pes 0x101")
  assert_true(
    v.contains(
      "pts 2 in 2 segments (seg 1 (start, stream_type 0x1B): pts 1 (first 1000, last 1000, span 0",
    ),
    msg=v,
  )
  assert_true(
    v.contains(
      "seg 2 (pcr_pid, stream_type 0x1B): pts 1 (first 2000, last 2000, span 0",
    ),
    msg=v,
  )
  assert_eq(te_count_tags(r, "pcr "), 2)
  assert_eq(
    te_tag(r, "pcr 0x100"),
    "program 1, pcr 1 (first 100, last 100, span 0 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 2 (first 50, last 150, span 100 tick 90 kHz; span is not duration), time_base_changes 0, pcr_pid_changes 1",
  )
  let stats = te_tag(r, "ts_packet_stats")
  assert_true(stats.contains(", remap 1,"), msg=stats)
}

///|
/// 校核②·两节目共用一个 PCR_PID：PCR_PID 上的中断对两个节目都生效（各自 ES 断段、各自一条带节目号的 pcr 标签）
async test "校核②·两节目共用 PCR_PID：中断对两节目都生效（各自 2 段、time_base_changes 1、两条带节目号的 pcr 标签）" {
  let head = te_psi_packet(0x0000, 0, te_pat2()) +
    te_null() +
    te_null() +
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x0100, streams=[(0x1B, 0x0101)]),
    ) +
    te_psi_packet(
      0x0200,
      0,
      te_pmt(program=2, version=0, pcr_pid=0x0100, streams=[(0x0F, 0x0102)]),
    )
  let pk = head +
    te_pcr_pkt(0x0100, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_pes(0x0102, 0, 100L, sid=0xC0) +
    te_break_pcr(0x0100, 1, 500L) +
    te_pes(0x0101, 1, 2000L) +
    te_pes(0x0102, 1, 200L, sid=0xC0)
  let r = @moodiainfo.probe(te_reader(pk))
  let v1 = te_tag(r, "pes 0x101")
  let v2 = te_tag(r, "pes 0x102")
  assert_true(
    v1.contains(
      "seg 2 (time_base, stream_type 0x1B): pts 1 (first 2000, last 2000, span 0",
    ),
    msg=v1,
  )
  assert_true(
    v2.contains(
      "seg 2 (time_base, stream_type 0x0F): pts 1 (first 200, last 200, span 0",
    ),
    msg=v2,
  )
  assert_eq(te_count_tags(r, "pcr 0x100"), 2)
  let p1 = te_tag(r, "pcr 0x100 program 1")
  let p2 = te_tag(r, "pcr 0x100 program 2")
  assert_true(p1.contains("program 1, pcr 2 in 2 time bases"), msg=p1)
  assert_true(p2.contains("program 2, pcr 2 in 2 time bases"), msg=p2)
  assert_true(p1.contains(", time_base_changes 1"), msg=p1)
  assert_true(p2.contains(", time_base_changes 1"), msg=p2)
}

///|
/// 【异常输入例】校核②·ES 撤销后再同型恢复、中间没有该 PID 的包：恢复后的第一个戳另起一段（不跨撤销间隙算跨度）；
/// 同内容换版对仍在的 PID 不断段
async test "校核②·ES 撤销后再同型恢复（中间无该 PID 的包）：恢复后另起一段（remap 1）；同内容换版不断视频段" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x1FFF, streams=[
      (0x1B, 0x0101),
      (0x0F, 0x0102),
    ]),
  )
  let pk = head +
    te_pes(0x0101, 0, 1000L) +
    te_pes(0x0102, 0, 100L, sid=0xC0) +
    te_psi_packet(
      0x0100,
      1,
      te_pmt(program=1, version=1, pcr_pid=0x1FFF, streams=[(0x1B, 0x0101)]),
    ) +
    te_psi_packet(
      0x0100,
      2,
      te_pmt(program=1, version=2, pcr_pid=0x1FFF, streams=[
        (0x1B, 0x0101),
        (0x0F, 0x0102),
      ]),
    ) +
    te_pes(0x0101, 1, 1100L) +
    te_pes(0x0102, 1, 500L, sid=0xC0)
  let r = @moodiainfo.probe(te_reader(pk))
  let v2 = te_tag(r, "pes 0x102")
  assert_true(
    v2.contains(
      "pts 2 in 2 segments (seg 1 (start, stream_type 0x0F): pts 1 (first 100, last 100, span 0",
    ),
    msg=v2,
  )
  assert_true(
    v2.contains(
      "seg 2 (remap, stream_type 0x0F): pts 1 (first 500, last 500, span 0",
    ),
    msg=v2,
  )
  assert_true(
    te_tag(r, "pes 0x101").contains("pts 2 (first 1000, last 1100, span 100"),
    msg=te_tag(r, "pes 0x101"),
  )
  let stats = te_tag(r, "ts_packet_stats")
  assert_true(stats.contains(", remap 1,"), msg=stats)
}

///|
/// 把若干包按顺序拼成一个文件（本文件专用小助手）
fn te_join(parts : Array[Bytes]) -> Bytes {
  let mut out = parts[0]
  for i in 1..<parts.length() {
    out = out + parts[i]
  }
  out
}

///|
/// 【异常输入例·勘误】校核③·适配字段长度按 h222 2.4.3.5（2181–2184）：afc=10（仅适配字段）AFL 必须恰 183；afc=11 AFL 0..182。
/// TJ 把 afc=10 长 182 / afc=11 长 183 当合法（本文件旧 1604 行那条断言「两坏包都算」）是错的：结构不合规 = 坏包——不读标志
/// （哪怕里面置了 discontinuity 也不设断点）、不算 PCR、不续拼、清旧连续性；坏包前后的有效 PCR 仍在同一段里连续（不硬拼、不假换基）。
/// PCR_PID 用与 PMT（0x0100）不同的独立 PID 0x0110。PCR_ext 299 合法计入；300 / 511 只记 pcr_ext_bad，不进有效 PCR 的计数 / 首末 / 跨度、不触发换基。
async test "校核③·勘误：afc=10 必须长 183、afc=11 长 0..182；坏长度不读标志不算 PCR 不设断点；ext 300/511 只记异常不污染计数与跨度" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
  )
  // 合法相邻值：afc=10 长 183（te_pcr_pkt 口径）、afc=11 长 182（PCR 6 + 负载 1 字节）、afc=11 长 0（单填充字节，无 PCR）
  let ok11_182 = te_raw_pkt(
    0x0110,
    0x31,
    body=Bytes::from_array([182, 0x10]) + te_pcr(300L) + b"\xFF",
  )
  let ok11_0 = te_raw_pkt(0x0110, 0x32, body=Bytes::from_array([0]))
  // 坏长度：afc=10 长 182（即使带 PCR + discontinuity 也不读）、afc=11 长 183（占满，规范不许）、afc=11 长 184
  // 第 4 字节 = tsc(2 位)<<6 | afc(2 位)<<4 | cc：0x2x = afc 10、0x3x = afc 11
  let bad10_182 = te_raw_pkt(
    0x0110,
    0x23,
    body=Bytes::from_array([182, 0x90]) + te_pcr(9999L),
  )
  let bad11_183 = te_raw_pkt(
    0x0110,
    0x34,
    body=Bytes::from_array([183, 0x10]) + te_pcr(8888L),
  )
  let bad11_184 = te_raw_pkt(
    0x0110,
    0x35,
    body=Bytes::from_array([184, 0x10]) + te_pcr(7777L),
  )
  let pk = head +
    te_pcr_pkt(0x0110, 0, 100L) +
    ok11_182 +
    bad10_182 +
    bad11_183 +
    bad11_184 +
    ok11_0 +
    te_pcr_pkt(0x0110, 0, 200L) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(400L, ext=299L)),
    ) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(5000L, ext=300L)),
    ) +
    te_packet(
      0x0110,
      0,
      pusi=false,
      payload=b"",
      af=te_af(flags=0x10, pcr=te_pcr(6000L, ext=511L)),
    )
  let r = @moodiainfo.probe(te_reader(pk))
  // 有效 PCR 只有 100 / 300 / 200 / 400（ext 299）四个：坏包里的 9999 / 8888 / 7777 与 ext≥300 的 5000 / 6000 都不进
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 4 (first 100, last 400, span 300 tick 90 kHz; span is not duration), time_base_changes 0, pcr_ext_bad 2",
  )
  let stats = te_tag(r, "ts_packet_stats")
  // 三个坏长度包都计 error；坏包里的 discontinuity 位没被读 → 不出现 discontinuity_indicator
  assert_true(stats.contains("error 3,"), msg=stats)
  assert_false(stats.contains("discontinuity_indicator"), msg=stats)
  // M2TS 同构
  let r2 = @moodiainfo.probe(te_reader(te_m2ts(pk)))
  assert_eq(te_tag(r2, "pcr 0x110"), te_tag(r, "pcr 0x110"))
  assert_true(
    te_tag(r2, "ts_packet_stats").contains("error 3,"),
    msg=te_tag(r2, "ts_packet_stats"),
  )
}

///|
/// 【异常输入例·勘误】只有一个坏长度包、没有别的坏包：错误仍可见（error 1）、没有有效 PCR 就不出 pcr 标签
async test "校核③·勘误：唯一的 PCR 包长度坏 → 不出 pcr 标签、error 1 可见" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
  )
  let bad = te_raw_pkt(
    0x0110,
    0x20,
    body=Bytes::from_array([182, 0x10]) + te_pcr(100L),
  )
  let r = @moodiainfo.probe(te_reader(head + bad + te_pes(0x0101, 0, 1000L)))
  assert_eq(te_count_tags(r, "pcr 0x110"), 0)
  let stats = te_tag(r, "ts_packet_stats")
  assert_true(stats.contains("error 1, scrambled 0"), msg=stats)
  assert_true(
    te_tag(r, "pes 0x101").contains("pts 1 (first 1000, last 1000, span 0"),
    msg=te_tag(r, "pes 0x101"),
  )
}

///|
/// 【异常输入例·勘误】跨窗：PSI 要到第二窗才收齐（PMT2 在第 66 包），坏长度的 PCR 包落在第二窗——同样不算、同样计 error；
/// 第一窗里的有效 PCR 与第二窗里的有效 PCR 同一段连续
async test "校核③·勘误：坏长度包落在第二个读窗 → 不算 PCR、计 error；两窗里的有效 PCR 连续一段" {
  // 包 0 PAT、1–2 空包、3 PMT1（节目 1，PCR_PID 0x110）+ 有效 PCR、4–65 共 62 空包（第一窗到此）、66 PMT2（节目 2）→ 第二窗
  let parts : Array[Bytes] = [
    te_psi_packet(0x0000, 0, te_pat2()),
    te_null(),
    te_null(),
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ),
    te_pcr_pkt(0x0110, 0, 100L),
  ]
  let nulls = te_null()
  let mut more = te_join(parts)
  let mut i = 0
  while i < 61 {
    more = more + nulls
    i = i + 1
  }
  let bad = te_raw_pkt(
    0x0110,
    0x20,
    body=Bytes::from_array([182, 0x10]) + te_pcr(9999L),
  )
  let tail = te_psi_packet(
      0x0200,
      0,
      te_pmt(program=2, version=0, pcr_pid=0x1FFF, streams=[(0x0F, 0x0102)]),
    ) +
    bad +
    te_pcr_pkt(0x0110, 0, 300L)
  let f = more + tail
  assert_eq(f.length(), (66 + 3) * 188)
  let r = @moodiainfo.probe(te_reader(f))
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 2 (first 100, last 300, span 200 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_true(
    te_tag(r, "ts_packet_stats").contains("error 1,"),
    msg=te_tag(r, "ts_packet_stats"),
  )
}

///|
/// 【异常输入例】校核③·重复只许一次（规范 2090–2093「两包、且只有两包」）：第三个同 CC 同内容包不是正常重复（dup_extra）；
/// TEI / TS 加扰 / 适配字段中断之后同 CC 同内容不算重复（不误去重）
async test "校核③·第三个同 CC 同内容包记 dup_extra；TEI / 加扰 / 适配字段中断之后同 CC 同内容不算重复" {
  let head = te_head(
    te_pmt(program=1, version=0, pcr_pid=0x1FFF, streams=[(0x1B, 0x0101)]),
  )
  let a = te_pes(0x0101, 0, 1000L)
  let a2 = te_pes(0x0101, 1, 1100L)
  let a3 = te_pes(0x0101, 2, 1200L)
  let a4 = te_pes(0x0101, 3, 1300L)
  let pk = head +
    a +
    te_tei(0x0101, 0) +
    te_pes(0x0101, 0, 1000L) +
    a2 +
    te_scr_of(a2) +
    te_pes(0x0101, 1, 1100L) +
    a3 +
    te_disc_pkt(0x0101, 2) +
    te_pes(0x0101, 2, 1200L) +
    a4 +
    te_pes(0x0101, 3, 1300L) +
    te_pes(0x0101, 3, 1300L) +
    te_pes(0x0101, 3, 1300L)
  let r = @moodiainfo.probe(te_reader(pk))
  let stats = te_tag(r, "ts_packet_stats")
  // 0x0101 上 1300 那个包一共四份：第 1 份正常、第 2 份是规范允许的一次重复、第 3 / 4 份都不是正常重复
  assert_true(
    stats.contains(
      "error 1, scrambled 1, duplicate 1, dup_conflict 0, cc_jump 0",
    ),
    msg=stats,
  )
  assert_true(stats.contains(", dup_extra 2,"), msg=stats)
  assert_true(
    stats.contains("discontinuity_indicator 1 (es 1, pcr 0)"),
    msg=stats,
  )
  let v = te_tag(r, "pes 0x101")
  assert_true(v.contains("pts 7 (first 1000, last 1300, span 300"), msg=v)
}

///|
/// 【退回复核②】PAT 撤节目再恢复（同号、同 tsid、同 PMT/PCR PID）：关门前的 PCR 段保留、时钟与待用位清零；
/// 回来后的第一个 PCR 另起一段（remap），不与关门前的 200 相减拼出 89800 的假跨度；ES 同样另起一段
async test "校核②·PAT 撤节目再恢复同号同流同 PID：PCR 与 ES 都另起一段（remap），不拼假跨度" {
  let pmt = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_pcr_pkt(0x0110, 0, 200L) +
    te_psi_packet(0x0000, 1, te_pat_any(0x1234, 1, [])) +
    te_psi_packet(0x0000, 2, te_pat_any(0x1234, 2, [(1, 0x0100)])) +
    te_psi_packet(0x0100, 1, pmt) +
    te_pcr_pkt(0x0110, 0, 90000L) +
    te_pes(0x0101, 1, 5000L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 3 in 2 segments (base 1: pcr 2 (first 100, last 200, span 100 tick 90 kHz); base 2 (remap): pcr 1 (first 90000, last 90000, span 0 tick 90 kHz); spans are not duration), time_base_changes 0",
  )
  assert_true(
    te_tag(r, "pes 0x101").contains(
      "seg 2 (remap, stream_type 0x1B): pts 1 (first 5000, last 5000, span 0",
    ),
    msg=te_tag(r, "pes 0x101"),
  )
  assert_true(
    te_tag(r, "ts_packet_stats").contains(", remap 1,"),
    msg=te_tag(r, "ts_packet_stats"),
  )
}

///|
/// 【退回复核②】换 TSID 再换回：换流时节目全部关门（ES 撤销、PCR 时钟清零）；换回原 tsid 后节目 1 的条目复用，
/// 但第一个 PCR 另起一段（remap），不与换流前的 200 相减；中间那个流的 PCR 单独一条标签
async test "校核②·换 TSID 再换回：PCR 两段（remap）不拼假跨度，中间流单独一条" {
  let pmt = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_psi_packet(0x0000, 0, te_pat_any(0x1234, 0, [(1, 0x0100)])) +
    te_null() +
    te_null() +
    te_psi_packet(0x0100, 0, pmt) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_pcr_pkt(0x0110, 0, 200L) +
    te_pes(0x0101, 0, 1000L) +
    te_psi_packet(0x0000, 1, te_pat_any(0x5678, 1, [(1, 0x0100)])) +
    te_psi_packet(0x0100, 1, pmt) +
    te_pcr_pkt(0x0110, 0, 500L) +
    te_psi_packet(0x0000, 2, te_pat_any(0x1234, 2, [(1, 0x0100)])) +
    te_psi_packet(0x0100, 2, pmt) +
    te_pcr_pkt(0x0110, 0, 90000L) +
    te_pes(0x0101, 1, 5000L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(te_count_tags(r, "pcr 0x110"), 2)
  let a = te_tag(r, "pcr 0x110 program 1 tsid 0x1234")
  assert_true(
    a.contains("in 2 segments (base 1: pcr 2 (first 100, last 200, span 100"),
    msg=a,
  )
  assert_true(
    a.contains("base 2 (remap): pcr 1 (first 90000, last 90000, span 0"),
    msg=a,
  )
  assert_true(a.contains(", time_base_changes 0"), msg=a)
  assert_eq(
    te_tag(r, "pcr 0x110 program 1 tsid 0x5678"),
    "program 1, pcr 1 (first 500, last 500, span 0 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_true(
    te_tag(r, "pes 0x101").contains(
      "seg 2 (remap, stream_type 0x1B): pts 1 (first 5000, last 5000, span 0",
    ),
    msg=te_tag(r, "pes 0x101"),
  )
}

///|
/// 【退回复核②】PMT 暂失重获（PAT 把节目 1 改指别的 PMT PID → 原 PMT 状态丢；再改回）：失时节目关门（ES 撤销、PCR 清零），
/// 重获后第一个 PCR / 第一个戳都另起一段
async test "校核②·PMT 暂失重获：PCR 与 ES 各两段（remap）" {
  let pmt = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_psi_packet(0x0000, 1, te_pat_any(0x1234, 1, [(1, 0x0300)])) +
    te_psi_packet(0x0000, 2, te_pat_any(0x1234, 2, [(1, 0x0100)])) +
    te_psi_packet(0x0100, 1, pmt) +
    te_pcr_pkt(0x0110, 0, 90000L) +
    te_pes(0x0101, 1, 5000L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 2 in 2 segments (base 1: pcr 1 (first 100, last 100, span 0 tick 90 kHz); base 2 (remap): pcr 1 (first 90000, last 90000, span 0 tick 90 kHz); spans are not duration), time_base_changes 0",
  )
  assert_true(
    te_tag(r, "pes 0x101").contains(
      "seg 2 (remap, stream_type 0x1B): pts 1 (first 5000, last 5000, span 0",
    ),
    msg=te_tag(r, "pes 0x101"),
  )
}

///|
/// 【退回复核②】没消费的断点（discontinuity 已置位、PCR 还没来）遇到节目关门：等待位清掉；节目回来后的第一个 PCR
/// 不被当成时基中断点（否则会拼出一个假的 time_base_changes）
async test "校核②·未消费断点遇关门：等待位清零，回来后的第一个 PCR 不算时基中断" {
  let pmt = te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[
    (0x1B, 0x0101),
  ])
  let pk = te_head(pmt) +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_disc_pkt(0x0110, 0) +
    te_psi_packet(0x0000, 1, te_pat_any(0x1234, 1, [])) +
    te_psi_packet(0x0000, 2, te_pat_any(0x1234, 2, [(1, 0x0100)])) +
    te_psi_packet(0x0100, 1, pmt) +
    te_pcr_pkt(0x0110, 0, 90000L)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x110"),
    "program 1, pcr 2 in 2 segments (base 1: pcr 1 (first 100, last 100, span 0 tick 90 kHz); base 2 (remap): pcr 1 (first 90000, last 90000, span 0 tick 90 kHz); spans are not duration), time_base_changes 0",
  )
  let stats = te_tag(r, "ts_packet_stats")
  // 指示位本身照记（事实），但没有被消费成时基中断
  assert_true(
    stats.contains("discontinuity_indicator 1 (es 0, pcr 1)"),
    msg=stats,
  )
}

///|
/// 【退回复核②】两节目共用 PCR_PID、撤掉其中一个：被撤的关门（留已证段）、留下的那段连续不截断；
/// 不会因为共用 PID 把留下的节目也切成两段
async test "校核②·共用 PCR_PID 撤其一：留下的节目 PCR 一段连续、被撤的留已证段" {
  let head = te_psi_packet(
      0x0000,
      0,
      te_pat_any(0x1234, 0, [(1, 0x0100), (2, 0x0200)]),
    ) +
    te_null() +
    te_null() +
    te_psi_packet(
      0x0100,
      0,
      te_pmt(program=1, version=0, pcr_pid=0x0110, streams=[(0x1B, 0x0101)]),
    ) +
    te_psi_packet(
      0x0200,
      0,
      te_pmt(program=2, version=0, pcr_pid=0x0110, streams=[(0x0F, 0x0102)]),
    )
  let pk = head +
    te_pcr_pkt(0x0110, 0, 100L) +
    te_pes(0x0101, 0, 1000L) +
    te_pes(0x0102, 0, 100L, sid=0xC0) +
    te_psi_packet(0x0000, 1, te_pat_any(0x1234, 1, [(2, 0x0200)])) +
    te_pcr_pkt(0x0110, 0, 300L) +
    te_pes(0x0102, 1, 200L, sid=0xC0)
  let r = @moodiainfo.probe(te_reader(pk))
  assert_eq(
    te_tag(r, "pcr 0x110 program 1"),
    "program 1, pcr 1 (first 100, last 100, span 0 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_eq(
    te_tag(r, "pcr 0x110 program 2"),
    "program 2, pcr 2 (first 100, last 300, span 200 tick 90 kHz; span is not duration), time_base_changes 0",
  )
  assert_true(
    te_tag(r, "pes 0x102").contains("pts 2 (first 100, last 200, span 100"),
    msg=te_tag(r, "pes 0x102"),
  )
}
