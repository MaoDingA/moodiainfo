// MPEG-TS 第三段白盒（ts3）：直接调 ts_timing_*（解码锚点 / 解回绕 / 逐包分类与断流 / 收尾覆盖 / 标签）和 ts_walk 的读窗记账。
// 时间戳字节全部固定字面量；夹具由本文件自己拼（与 ts_timing_test 不共用）。

///|
fn tw_packet(pid : Int32, cc : Int32, pusi~ : Bool, payload~ : Bytes) -> Bytes {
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
/// 固定字节：PTS-only 90000 的填满包（头 14 + 170 零）
fn tw_pes_90000(pid : Int32, cc : Int32) -> Bytes {
  let head = Bytes::from_array([
    (0x00).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
    (0xE0).to_byte(),
    (0x00).to_byte(),
    (0xB2).to_byte(),
    (0x81).to_byte(),
    (0x80).to_byte(),
    (0x05).to_byte(),
    (0x21).to_byte(),
    (0x00).to_byte(),
    (0x05).to_byte(),
    (0xBF).to_byte(),
    (0x21).to_byte(),
  ])
  tw_packet(pid, cc, pusi=true, payload=head + Bytes::make(170, 0))
}

///|
/// 绑定好一条流（0x1B @ 0x101）的 layout
fn tw_layout_bound() -> TsLayout {
  let layout = ts_layout_default(m2ts=false)
  layout.programs.push({
    number: 1,
    pmt_pid: 0x100,
    pcr_pid: 0x101,
    version: 0,
    streams: [
      // ts_timing_joint1：A2 的 TsStream 多了 ac3 / es 两字段（ts_ac3reg1 / ts_es1），本测试不涉及 → 显式给默认值
      {
        pid: 0x101,
        stream_type: 0x1B,
        registration: None,
        language: None,
        ac3: false,
        eac3: false,
        es: None,
      },
    ],
  })
  layout
}

///|
test "解码锚点（固定字节）：90000 = 21 00 05 BF 21（PTS-only 前缀 0010）；0 = 21 00 01 00 01；双戳 31…（PTS）与 11…（DTS）；旧写法 21 00 82 BF 90 → None" {
  let a = Bytes::from_array([
    (0x21).to_byte(),
    (0x00).to_byte(),
    (0x05).to_byte(),
    (0xBF).to_byte(),
    (0x21).to_byte(),
  ])
  assert_eq(ts_timing_decode_33(a, 0, want=2), Some(90000L))
  assert_eq(ts_timing_decode_33(a, 0, want=3), None)
  let zero = Bytes::from_array([
    (0x21).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
  ])
  assert_eq(ts_timing_decode_33(zero, 0, want=2), Some(0L))
  let dual = Bytes::from_array([
    (0x31).to_byte(),
    (0x00).to_byte(),
    (0x05).to_byte(),
    (0xBF).to_byte(),
    (0x21).to_byte(),
    (0x11).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
  ])
  assert_eq(ts_timing_decode_33(dual, 0, want=3), Some(90000L))
  assert_eq(ts_timing_decode_33(dual, 5, want=1), Some(0L))
  let old = Bytes::from_array([
    (0x21).to_byte(),
    (0x00).to_byte(),
    (0x82).to_byte(),
    (0xBF).to_byte(),
    (0x90).to_byte(),
  ])
  assert_eq(ts_timing_decode_33(old, 0, want=2), None)
}

///|
/// 一个空的 PID 统计槽
fn tw_pid() -> TsPidTiming {
  ts_timing_pid(ts_timing_default(), 0x101, stream_type=0x1B)
}

///|
/// PID 槽里各段 PTS 计数之和（ts_timing_joint1：计数按段记，总数在标签里求和）
fn tw_pts_total(st : TsPidTiming) -> Int64 {
  let mut n = 0L
  for g in st.segs {
    n = n + g.pts_count
  }
  n
}

///|
test "33 位解回绕：2^33 − 90000 → 90000 回绕一次、跨度 180000；270000 → 225000 记乱序不回绕；PTS < 同包 DTS 计 pts_before_dts" {
  let st = tw_pid()
  ts_timing_stamp(st, 8589844592L, is_pts=true)
  ts_timing_stamp(st, 90000L, is_pts=true)
  // 段内解回绕（ts_timing_joint1：单段）
  let g = st.segs[0]
  assert_eq(st.segs.length(), 1)
  assert_eq(
    (g.pts_first, g.pts_last, g.wraps, g.pts_reorder),
    (8589844592L, 8590024592L, 1L, 0L),
  )
  let st2 = tw_pid()
  ts_timing_stamp(st2, 270000L, is_pts=true)
  ts_timing_stamp(st2, 225000L, is_pts=true)
  let g2 = st2.segs[0]
  assert_eq((g2.pts_last, g2.wraps, g2.pts_reorder), (225000L, 0L, 1L))
  ts_timing_stamp(st2, 90000L, is_pts=false)
  ts_timing_stamp(st2, 5000L, is_pts=true, has_dts=true, dts_unw=90000L)
  assert_eq(st2.segs[0].pts_before_dts, 1L)
}

///|
test "逐包分类与断流：TEI / 仅适配字段 discontinuity / 同计数异内容 / CC 跳号 / 加扰 / 映射撤销 都作废开着的一段；重复 = 同 CC 同 PUSI 且负载逐字节同" {
  // 开着的一段：声明 278（需 284）
  let open_pay = Bytes::from_array([
    (0x00).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
    (0xE0).to_byte(),
    (0x01).to_byte(),
    (0x16).to_byte(),
    (0x81).to_byte(),
    (0xC0).to_byte(),
    (0x0A).to_byte(),
    (0x31).to_byte(),
    (0x00).to_byte(),
    (0x05).to_byte(),
    (0xBF).to_byte(),
    (0x21).to_byte(),
    (0x11).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
    (0x00).to_byte(),
    (0x01).to_byte(),
  ])
  let open = tw_packet(
    0x101,
    0,
    pusi=true,
    payload=open_pay + Bytes::make(165, 0),
  )
  // TEI = 1、PUSI = 0、PID 0x101
  let tei = Bytes::from_array([
      (0x47).to_byte(),
      (0x81).to_byte(),
      (0x01).to_byte(),
      (0x11).to_byte(),
    ]) +
    Bytes::make(184, 0xFF)
  // afc 10、PID 0x101
  let af_only_disc = Bytes::from_array([
      (0x47).to_byte(),
      (0x01).to_byte(),
      (0x01).to_byte(),
      (0x21).to_byte(),
      (183).to_byte(),
      (0x80).to_byte(),
    ]) +
    Bytes::make(182, 0xFF)
  let jump = tw_packet(0x101, 5, pusi=false, payload=Bytes::make(184, 0))
  // TSC = 1、PID 0x101
  let scrambled = Bytes::from_array([
      (0x47).to_byte(),
      (0x01).to_byte(),
      (0x01).to_byte(),
      (0x51).to_byte(),
    ]) +
    Bytes::make(184, 0)
  let same_cc_diff = tw_packet(
    0x101,
    0,
    pusi=true,
    payload=open_pay + Bytes::make(165, 0x01),
  )
  // (包, 断流后是否又开了新一段)：PUSI=1 的冲突包按 PSI 同口径当独立新起点
  let breaks : Array[(Bytes, Bool)] = [
    (tei, false),
    (af_only_disc, false),
    (jump, false),
    (scrambled, false),
    (same_cc_diff, true),
  ]
  for i, (b, reopened) in breaks {
    let layout = tw_layout_bound()
    ts_timing_packet(open, layout)
    assert_true(layout.timing.pids[0].pes_open)
    ts_timing_packet(b, layout)
    let s = layout.timing.pids[0]
    assert_eq(
      s.pes_open,
      reopened,
      msg="break case " +
        i.to_string() +
        " discontinuity " +
        s.discontinuity.to_string() +
        " errors " +
        layout.timing.error_pkts.to_string() +
        " scrambled " +
        layout.timing.scrambled.to_string(),
    )
    assert_eq((s.discontinuity, s.len_mismatch), (1L, 0L))
    // 冲突包的头与开着的那段相同（有效戳）→ 当新起点后再计一个 PTS
    assert_eq(tw_pts_total(s), if reopened { 2L } else { 1L })
  }
  // 重复：同 CC 同 PUSI 负载同 → duplicate；同 CC 同 PUSI 负载差一字节 → dup_conflict；同 CC 异 PUSI → dup_conflict
  let layout = tw_layout_bound()
  let p = tw_pes_90000(0x101, 0)
  ts_timing_packet(p, layout)
  ts_timing_packet(p, layout)
  assert_eq(
    (layout.timing.duplicates, layout.timing.pids[0].pes_starts),
    (1L, 1L),
  )
  let q = tw_packet(0x101, 1, pusi=true, payload=Bytes::make(184, 0))
  ts_timing_packet(q, layout)
  ts_timing_packet(
    tw_packet(0x101, 1, pusi=true, payload=Bytes::make(183, 0) + b"\\x01"),
    layout,
  )
  assert_eq(layout.timing.dup_conflicts, 1L)
  ts_timing_packet(
    tw_packet(0x101, 1, pusi=false, payload=Bytes::make(184, 0)),
    layout,
  )
  assert_eq(layout.timing.dup_conflicts, 2L)
  // 映射撤销：绑定表清空后该 PID 的包 → unmapped、开着的一段作废
  let layout2 = tw_layout_bound()
  ts_timing_packet(open, layout2)
  layout2.programs[0].streams = []
  ts_timing_packet(jump, layout2)
  assert_eq(
    (layout2.timing.unmapped_pkts, layout2.timing.pids[0].discontinuity),
    (1L, 1L),
  )
}

///|
/// 稀疏 Reader：真实数据只有前 n 包，之后（文件没到尾）读空
struct TwSparse {
  prefix : Bytes
  mut calls : Int32
  mut gap_bytes : Int64
  mut max_end : Int64
}

///|
impl Reader for TwSparse with fn length(self : TwSparse) -> Int64 raise ReaderError {
  ignore(self)
  1099511627776L
}

///|
impl Reader for TwSparse with fn read(
  self : TwSparse,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise ReaderError {
  self.calls = self.calls + 1
  let n = self.prefix.length().to_int64()
  if at >= n {
    self.gap_bytes = self.gap_bytes + 1L
    return b""
  }
  let stop = if at + len.to_int64() > n { n } else { at + len.to_int64() }
  if stop > self.max_end {
    self.max_end = stop
  }
  self.prefix[at.to_int():stop.to_int()].to_owned()
}

///|
/// 每次最多给 max_read 字节的 Reader（半包短读）
struct TwShort {
  data : Bytes
  max_read : Int32
  mut calls : Int32
}

///|
impl Reader for TwShort with fn length(self : TwShort) -> Int64 raise ReaderError {
  self.data.length().to_int64()
}

///|
impl Reader for TwShort with fn read(self : TwShort, at~ : Int64, len~ : Int32) -> Bytes raise ReaderError {
  self.calls = self.calls + 1
  let n = self.data.length().to_int64()
  if at >= n {
    return b""
  }
  let give = if at + self.max_read.to_int64() > n {
    (n - at).to_int()
  } else if len < self.max_read {
    len
  } else {
    self.max_read
  }
  self.data[at.to_int():(at + give.to_int64()).to_int()].to_owned()
}

///|
/// CRC_32/MPEG-2 逐位
fn tw_crc(data : Bytes) -> Int32 {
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
fn tw_section(body : Array[Int32]) -> Bytes {
  let len = body.length() + 4 - 3
  body[1] = body[1] | ((len >> 8) & 0x0F)
  body[2] = len & 0xFF
  let out : Array[Byte] = []
  for v in body {
    out.push((v & 0xFF).to_byte())
  }
  let bytes = Bytes::from_array(out)
  let crc = tw_crc(bytes)
  bytes +
  Bytes::from_array([
    ((crc >> 24) & 0xFF).to_byte(),
    ((crc >> 16) & 0xFF).to_byte(),
    ((crc >> 8) & 0xFF).to_byte(),
    (crc & 0xFF).to_byte(),
  ])
}

///|
/// PSI 三包：PAT（节目 1 → 0x100、节目 2 → 0x200）、PMT1（流 0x1B @ 0x101）、PMT2（流 0x0F @ 0x102）—— PSI 在第 3 包收齐
fn tw_psi3() -> Bytes {
  let pat = tw_section([
    0x00, 0xB0, 0x00, 0x00, 0x07, 0xC1, 0x00, 0x00, 0x00, 0x01, 0xE1, 0x00, 0x00,
    0x02, 0xE2, 0x00,
  ])
  let pmt1 = tw_section([
    0x02, 0xB0, 0x00, 0x00, 0x01, 0xC1, 0x00, 0x00, 0xE1, 0x01, 0xF0, 0x00, 0x1B,
    0xE1, 0x01, 0xF0, 0x00,
  ])
  let pmt2 = tw_section([
    0x02, 0xB0, 0x00, 0x00, 0x02, 0xC1, 0x00, 0x00, 0xE1, 0x02, 0xF0, 0x00, 0x0F,
    0xE1, 0x02, 0xF0, 0x00,
  ])
  let mut psi = b"\x00" + pat
  while psi.length() < 184 {
    psi = psi + b"\xFF"
  }
  let mut p1 = b"\x00" + pmt1
  while p1.length() < 184 {
    p1 = p1 + b"\xFF"
  }
  let mut p2 = b"\x00" + pmt2
  while p2.length() < 184 {
    p2 = p2 + b"\xFF"
  }
  tw_packet(0x0000, 0, pusi=true, payload=psi) +
  tw_packet(0x100, 0, pusi=true, payload=p1) +
  tw_packet(0x200, 0, pusi=true, payload=p2)
}

///|
/// n 个空包
fn tw_null(n : Int32) -> Bytes {
  let out : Array[Byte] = []
  let one = tw_packet(0x1FFF, 0, pusi=false, payload=Bytes::make(184, 0xFF))
  for _ in 0..<n {
    for b in one {
      out.push(b)
    }
  }
  Bytes::from_array(out)
}

///|
async test "单遍读窗记账（旧 2^40 空隙例）：PAT + PMT1 + PMT2 三包之后全是空隙 → PSI 在第 3 包收齐即停：读请求 ≤ 3、空隙字节 0、reads 1、stop psi_complete、统计覆盖 3 包不给总包数" {
  let rd = TwSparse::{
    prefix: tw_psi3(),
    calls: 0,
    gap_bytes: 0L,
    max_end: 0L,
  }
  let layout = ts_layout_default(m2ts=false)
  ts_walk(rd, 1099511627776L, rd.prefix[0:512].to_owned(), layout, {
    left: 67108864L,
  })
  assert_true(layout.capped == false)
  assert_eq(layout.programs.length(), 2)
  // ts_walk 直接调用：头窗不是读来的，calls = 读窗次数
  assert_eq(rd.calls, 1)
  assert_eq(rd.gap_bytes, 0L)
  assert_true(rd.max_end <= 564L)
  assert_eq(layout.timing.reads, 1)
  assert_eq((layout.timing.packets, layout.timing.bytes_seen), (3L, 564L))
  assert_eq(
    (layout.timing.coverage_full, layout.timing.stop),
    (false, "psi_complete"),
  )
  assert_eq(
    ts_timing_tags(layout, file_size=1099511627776L)[0].value,
    "packets_scanned 3 (188 bytes; total unknown, coverage prefix 564/1099511627776 bytes, stop psi_complete), null 0, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 3, unmapped 0, ambiguous 0",
  )
  // 没有 PSI 的 3 包 + 空隙：走到空隙读空一次即停、不回头（旧语义）
  let rd2 = TwSparse::{
    prefix: tw_null(3),
    calls: 0,
    gap_bytes: 0L,
    max_end: 0L,
  }
  let layout2 = ts_layout_default(m2ts=false)
  ts_walk(rd2, 1099511627776L, rd2.prefix[0:512].to_owned(), layout2, {
    left: 67108864L,
  })
  assert_eq(rd2.calls, 2)
  assert_eq(rd2.gap_bytes, 1L)
  assert_eq(
    (layout2.timing.reads, layout2.timing.packets, layout2.timing.stop),
    (2, 3L, "short_read"),
  )
}

///|
async test "半包短读（每次最多 282 字节）：PSI 三包 + 4 空包 → 读请求 ≤ 6、不回头、统计覆盖 PSI 收齐前的 3 包（前缀 psi_complete）" {
  let f = tw_psi3() + tw_null(4)
  let rd = TwShort::{ data: f, max_read: 282, calls: 0, }
  let layout = ts_layout_default(m2ts=false)
  ts_walk(rd, f.length().to_int64(), f[0:512].to_owned(), layout, {
    left: 67108864L,
  })
  assert_true(rd.calls <= 4)
  assert_eq(layout.timing.reads, rd.calls)
  assert_eq(
    (layout.timing.packets, layout.timing.coverage_full, layout.timing.stop),
    (3L, false, "psi_complete"),
  )
}

///|
async test "收尾：文件在半包处结束 → trailing 字节单列、覆盖完整；PSI 收齐即停且窗未到尾 → 前缀 psi_complete；大小 0 → complete" {
  let f = tw_null(5) + Bytes::make(100, 0)
  let rd = TwShort::{ data: f, max_read: 12032, calls: 0, }
  let layout = ts_layout_default(m2ts=false)
  ts_walk(rd, f.length().to_int64(), f[0:512].to_owned(), layout, {
    left: 67108864L,
  })
  assert_eq(
    (
      layout.timing.packets,
      layout.timing.trailing_bytes,
      layout.timing.coverage_full,
      layout.timing.stop,
    ),
    (5L, 100L, true, "trailing"),
  )
  let layout0 = ts_layout_default(m2ts=false)
  ts_timing_finish(layout0, 0L)
  assert_eq(
    (layout0.timing.coverage_full, layout0.timing.stop),
    (true, "complete"),
  )
  let layout1 = ts_layout_default(m2ts=false)
  ts_timing_packet(tw_null(1), layout1)
  layout1.timing.packets = 1L
  layout1.timing.bytes_seen = 188L
  layout1.timing.stop = "psi_complete"
  ts_timing_finish(layout1, 564L)
  assert_eq(
    (layout1.timing.coverage_full, layout1.timing.stop),
    (false, "psi_complete"),
  )
  assert_eq(
    ts_timing_tags(layout1, file_size=564L)[0].value,
    "packets_scanned 1 (188 bytes; total unknown, coverage prefix 188/564 bytes, stop psi_complete), null 1, error 0, scrambled 0, duplicate 0, dup_conflict 0, cc_jump 0, psi 0, unmapped 0, ambiguous 0",
  )
}

///|
/// 规范校核①：段数封顶 63 / 64 / 65 —— 封顶后**不复用末段**：之后的戳记 untracked、末段计数 / 首值不动；
/// PCR 同理（不覆盖末段）；标签写明未统计。白盒预置：第 1 段 + 63 次中断 = 恰 64 段，第 65 段起封顶
test "段数封顶：64 段后不再开段也不复用末段（戳记 untracked、末段不动）；PCR 封顶后 untracked、末段不覆盖；标签写明未统计" {
  let layout = tw_layout_bound()
  let t = layout.timing
  let st = ts_timing_pid(t, 0x101, stream_type=0x1B)
  st.prog_number = 1
  st.prog_tsid = layout.tsid
  st.packets = 1L
  // 第 1 段
  ts_timing_stamp(st, 1000L, is_pts=true)
  for i = 0; i < 63; i = i + 1 {
    ts_seg_end(st, why="time_base")
    ts_timing_stamp(st, 2000L + i.to_int64() * 100L, is_pts=true)
  }
  assert_eq(st.segs.length(), ts_timing_max_segs)
  assert_false(st.segs_overflow)
  assert_eq(tw_pts_total(st), 64L)
  // 第 65 段：封顶 → 不开段、不并入末段、不报跨度
  let last_count = st.segs[63].pts_count
  let last_first = st.segs[63].pts_first
  ts_seg_end(st, why="time_base")
  ts_timing_stamp(st, 999999L, is_pts=true)
  assert_eq(st.segs.length(), ts_timing_max_segs)
  assert_true(st.segs_overflow)
  assert_eq(st.untracked_pts, 1L)
  assert_eq(st.segs[63].pts_count, last_count)
  assert_eq(st.segs[63].pts_first, last_first)
  assert_eq(st.segs[63].pts_last, last_first)
  ts_timing_stamp(st, 1000000L, is_pts=true)
  assert_eq(st.untracked_pts, 2L)
  // PCR：第 1 段 + 63 次中断 = 64 段；第 65 次 → pcr_overflow，之后 untracked、末段不覆盖
  let g = ts_timing_prog(t, layout, 0)
  ts_timing_pcr(t, g, 0L, ext=0L)
  for i = 0; i < 63; i = i + 1 {
    ts_timing_time_base_break(t, g)
    ts_timing_pcr(t, g, 90000L * (i.to_int64() + 1L), ext=0L)
  }
  assert_eq(g.segs.length(), ts_timing_max_segs)
  assert_false(g.pcr_overflow)
  assert_eq(g.pcr_count, 64L)
  assert_eq(g.base_changes, 63L)
  let last_pcr = g.segs[63].last
  ts_timing_time_base_break(t, g)
  ts_timing_pcr(t, g, 9999999L, ext=0L)
  assert_true(g.pcr_overflow)
  assert_eq(g.pcr_untracked, 1L)
  assert_eq(g.segs.length(), ts_timing_max_segs)
  assert_eq(g.segs[63].last, last_pcr)
  assert_eq(g.segs[63].count, 1L)
  ts_timing_pcr(t, g, 12345678L, ext=0L)
  assert_eq(g.pcr_untracked, 2L)
  assert_eq(g.segs[63].last, last_pcr)
  // 标签：数字只算进了段的；未统计写明
  let tags = ts_timing_tags(layout, file_size=0L)
  let mut pes_tag = ""
  let mut pcr_tag = ""
  for tg in tags {
    if tg.key == "pes 0x101" {
      pes_tag = tg.value
    }
    if tg.key == "pcr 0x101" {
      pcr_tag = tg.value
    }
  }
  assert_true(
    pes_tag.contains(
      "pts 64 in 64 segments (seg 1 (start, stream_type 0x1B): pts 1 (first 1000, last 1000, span 0",
    ),
    msg=pes_tag,
  )
  assert_true(
    pes_tag.contains(
      ", segments overflow 64 (untracked pts 2, dts 0; later time bases not spanned)",
    ),
    msg=pes_tag,
  )
  assert_true(
    pcr_tag.contains(
      "program 1, pcr 64 in 64 time bases (base 1: pcr 1 (first 0, last 0, span 0 tick 90 kHz)",
    ),
    msg=pcr_tag,
  )
  assert_true(pcr_tag.contains(", time_base_changes 63"), msg=pcr_tag)
  assert_true(
    pcr_tag.contains(
      ", pcr segments overflow 64 (untracked 2; later time bases not spanned)",
    ),
    msg=pcr_tag,
  )
}

///|
/// 【退回复核②】换 PCR_PID / 节目关门再开 走的是 !have_pcr 路径——初版那里直接 push，能绕过 64 段上限。
/// 63 段时换 PID 再换回：第 64 个 PCR 仍可开段；第 65 个起不追加、不覆盖末段、只记未统计；关门再开同理
test "64 段上限不能被换 PCR_PID / 关门再开绕过：63→换 PID→64→换回→第 65 个起 untracked，末段不动" {
  let layout = tw_layout_bound()
  let t = layout.timing
  let g = ts_timing_prog(t, layout, 0)
  ts_timing_pcr(t, g, 0L, ext=0L)
  let mut i = 0
  while i < 62 {
    ts_timing_time_base_break(t, g)
    ts_timing_pcr(t, g, 90000L * (i.to_int64() + 1L), ext=0L)
    i = i + 1
  }
  assert_eq(g.segs.length(), 63)
  // 换 PCR_PID（PMT 换版）→ have_pcr 清零；下一个 PCR 开第 64 段（还没到上限，允许）
  layout.programs[0].pcr_pid = 0x102
  ts_timing_sync_programs(t, layout)
  assert_false(g.have_pcr)
  assert_eq(g.why_next, "pcr_pid")
  ts_timing_pcr(t, g, 90000L * 63L, ext=0L)
  assert_eq(g.segs.length(), 64)
  assert_eq(g.segs[63].pid, 0x102)
  assert_eq(g.segs[63].why, "pcr_pid")
  assert_false(g.pcr_overflow)
  // 换回原 PID → 第 65 个 PCR：封顶，不追加
  layout.programs[0].pcr_pid = 0x101
  ts_timing_sync_programs(t, layout)
  ts_timing_pcr(t, g, 90000L * 64L, ext=0L)
  assert_true(g.pcr_overflow)
  assert_eq(g.segs.length(), 64)
  assert_eq(g.pcr_untracked, 1L)
  assert_eq(g.segs[63].count, 1L)
  assert_eq(g.segs[63].last, 90000L * 63L)
  // 再来一次中断 + PCR：仍不追加
  ts_timing_time_base_break(t, g)
  ts_timing_pcr(t, g, 90000L * 65L, ext=0L)
  assert_eq(g.pcr_untracked, 2L)
  assert_eq(g.segs[63].last, 90000L * 63L)
  // 关门（PAT 去掉节目）再开：have_pcr 已是 false、why_next = remap；PCR 仍不追加
  layout.programs.clear()
  ts_timing_sync_programs(t, layout)
  assert_false(g.have_pcr)
  assert_false(g.disc_pending)
  layout.programs.push({
    number: 1,
    pmt_pid: 0x100,
    pcr_pid: 0x101,
    version: 0,
    streams: [
      {
        pid: 0x101,
        stream_type: 0x1B,
        registration: None,
        language: None,
        ac3: false,
        eac3: false,
        es: None,
      },
    ],
  })
  ts_timing_sync_programs(t, layout)
  ts_timing_pcr(t, g, 90000L * 66L, ext=0L)
  assert_eq(g.pcr_untracked, 3L)
  assert_eq(g.segs.length(), 64)
}

///|
/// 【退回复核②】关门再开（未封顶）：关门时清时钟与待用位、已证段保留；再出现后第一个 PCR 另起一段（why = remap），
/// 与关门前的首尾不相减；标签按段说、time_base_changes 只数真正的时基中断
test "节目关门再开：清时钟与待用位、留已证段；再开后另起一段（remap），不拼假跨度" {
  let layout = tw_layout_bound()
  let t = layout.timing
  let g = ts_timing_prog(t, layout, 0)
  ts_timing_pcr(t, g, 100L, ext=0L)
  ts_timing_pcr(t, g, 200L, ext=0L)
  // 置一个没被消费的断点，然后关门（PAT 去掉节目）
  g.disc_pending = true
  layout.programs.clear()
  ts_timing_sync_programs(t, layout)
  assert_false(g.have_pcr)
  assert_false(g.disc_pending)
  assert_eq(g.why_next, "remap")
  assert_eq(g.segs.length(), 1)
  // 节目回来（同号同 tsid 同 PID）→ 下一个 PCR 另起一段，不与关门前的 200 相减
  layout.programs.push({
    number: 1,
    pmt_pid: 0x100,
    pcr_pid: 0x101,
    version: 0,
    streams: [
      {
        pid: 0x101,
        stream_type: 0x1B,
        registration: None,
        language: None,
        ac3: false,
        eac3: false,
        es: None,
      },
    ],
  })
  ts_timing_sync_programs(t, layout)
  ts_timing_pcr(t, g, 90000L, ext=0L)
  assert_eq(g.segs.length(), 2)
  assert_eq(g.segs[1].why, "remap")
  assert_eq(g.segs[0].last, 200L)
  assert_eq(g.segs[1].first, 90000L)
  assert_eq(g.why_next, "start")
  // 真正的时基中断仍记 time_base（走真实流程：指示位置等待位 → 含新 PCR 的那包才断）
  g.disc_pending = true
  ts_timing_pcr(t, g, 1000L, ext=0L)
  assert_eq(g.segs[2].why, "time_base")
  let tags = ts_timing_tags(layout, file_size=0L)
  let mut pcr_tag = ""
  for tg in tags {
    if tg.key == "pcr 0x101" {
      pcr_tag = tg.value
    }
  }
  assert_eq(
    pcr_tag, "program 1, pcr 4 in 3 segments (base 1: pcr 2 (first 100, last 200, span 100 tick 90 kHz); base 2 (remap): pcr 1 (first 90000, last 90000, span 0 tick 90 kHz); base 3: pcr 1 (first 1000, last 1000, span 0 tick 90 kHz); spans are not duration), time_base_changes 1",
  )
}

///|
/// 【退回复核②】多节目表反复更换：节目条目数有上限（64）、超出的节目 PCR 记 pcr_dropped、ES 条目按 PID 有界（8192）；
/// 反复换 tsid / 换版 200 轮后条目数不增长（防无界耗时 / 内存）
test "多节目表反复更换：节目条目 ≤ 64、超出记 pcr_dropped、ES 条目 ≤ 8192，200 轮 tsid / 换版后不增长" {
  let layout = ts_layout_default(m2ts=false)
  let t = layout.timing
  // 100 个节目（PAT 上限内）、各有自己的 PCR_PID 与一条 ES
  let mut n = 1
  while n <= 100 {
    layout.programs.push({
      number: n,
      pmt_pid: 0x1000 + n,
      pcr_pid: 0x2000 + n,
      version: 0,
      streams: [
        {
          pid: 0x3000 + n,
          stream_type: 0x1B,
          registration: None,
          language: None,
          ac3: false,
          eac3: false,
          es: None,
        },
      ],
    })
    n = n + 1
  }
  ts_timing_sync_programs(t, layout)
  assert_eq(t.progs.length(), 64)
  // 第 65 个节目起：PCR 记到 sink → pcr_dropped
  ts_timing_pcr(t, ts_timing_prog(t, layout, 70), 1L, ext=0L)
  ts_timing_pcr(t, ts_timing_prog(t, layout, 99), 2L, ext=0L)
  assert_eq(t.pcr_dropped, 2L)
  assert_eq(t.progs.length(), 64)
  // 200 轮：换 tsid + 全部换版 + 每个节目喂一个 PCR（都落 sink 或已有条目）
  let mut round = 0
  while round < 200 {
    layout.tsid = 0x1000 + round
    let mut k = 0
    while k < layout.programs.length() {
      layout.programs[k].version = (layout.programs[k].version + 1) & 0x1F
      k = k + 1
    }
    ts_timing_sync_programs(t, layout)
    ts_timing_pcr(t, ts_timing_prog(t, layout, 80), 3L, ext=0L)
    round = round + 1
  }
  assert_eq(t.progs.length(), 64)
  assert_true(t.prog_sink is Some(_))
  assert_eq(t.pcr_dropped, 202L)
  assert_true(t.pids.length() <= 8192)
  let tags = ts_timing_tags(layout, file_size=0L)
  let mut stats = ""
  for tg in tags {
    if tg.key == "ts_packet_stats" {
      stats = tg.value
    }
  }
  assert_true(stats.contains(", pcr_dropped 202"), msg=stats)
}
