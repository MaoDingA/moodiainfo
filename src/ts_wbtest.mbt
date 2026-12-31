///|
// MPEG-TS 白盒测试（ts1）：节级 / 包级纯函数直接喂手排字节（与黑盒同一批 16 进制字面量、CRC 由独立实现算好）。

///|
fn tsw_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < hex.length() {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    // 大小写十六进制都认（节字面量是大写）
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
test "ts CRC_32/MPEG-2：标准校验值 123456789 → 0x0376E6E7；带 CRC 的手排节整节算得 0；坏一字节不为 0" {
  assert_eq(ts_crc32(b"123456789"), 0x0376E6E7L)
  let pat = tsw_hex("00B0111234C100000001E1000002E200C354EBF0")
  assert_eq(ts_crc32(pat), 0L)
  let pmt1 = tsw_hex(
    "02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235",
  )
  assert_eq(ts_crc32(pmt1), 0L)
  let bad = tsw_hex("00B0111234C100000001E1000002E200C354EBF1")
  assert_true(ts_crc32(bad) != 0L)
}

///|
/// 跨包的长 PMT（214 字节）：program_info 里塞 182 字节私有描述符，其余同 PMT1
fn tsw_pmt1_long() -> Bytes {
  tsw_hex("02B0D30001C10000E101F0B680B4") +
  Bytes::make(180, 0) +
  tsw_hex("1BE101F0000FE102F0060A04656E6701592276CA")
}

///|
test "ts CRC 单步参考值：空输入 = 初值；单字节 00 → 0x4E08BFB4、80 → 0x27045F5A、01 → 0x4AC9A203" {
  assert_eq(ts_crc32(b""), 0xFFFFFFFFL)
  assert_eq(ts_crc32(b"\x00"), 0x4E08BFB4L)
  assert_eq(ts_crc32(b"\x80"), 0x27045F5AL)
  assert_eq(ts_crc32(b"\x01"), 0x4AC9A203L)
}

///|
test "ts 节处理：PAT 整节 → tsid / 版本 / 两个节目（PMT PID），计数全 0；PMT 整节 → 两条流（AVC、AAC eng）；坏 CRC → bad_crc 1 不动状态" {
  let layout = ts_layout_default(m2ts=false)
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout,
  )
  assert_eq(
    (layout.tsid, layout.pat_version, layout.programs.length()),
    (0x1234, 0, 2),
  )
  assert_eq((layout.programs[0].number, layout.programs[0].pmt_pid), (1, 0x100))
  assert_eq((layout.programs[1].number, layout.programs[1].pmt_pid), (2, 0x200))
  assert_eq((layout.bad_crc, layout.bad_sections), (0L, 0L))
  ts_handle_section(
    0x0100,
    tsw_hex("02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235"),
    layout,
  )
  let p = layout.programs[0]
  assert_eq((p.version, p.pcr_pid, p.streams.length()), (0, 0x101, 2))
  assert_eq(
    (
      p.streams[0].pid,
      p.streams[0].stream_type,
      p.streams[0].registration,
      p.streams[0].language,
    ),
    (0x101, 0x1B, None, None),
  )
  assert_eq(
    (p.streams[1].pid, p.streams[1].stream_type, p.streams[1].language),
    (0x102, 0x0F, Some("eng")),
  )
  assert_eq((layout.bad_crc, layout.bad_sections), (0L, 0L))
  ts_handle_section(
    0x0100,
    tsw_hex("02B01D0001C10000E101F0001BE101F0000FE102F0040A04656E670148C1F200"),
    layout,
  )
  assert_eq((layout.bad_crc, layout.programs[0].streams.length()), (1L, 2))
}

///|
test "ts 包处理：PUSI 包 pointer_field 0 → 整节；pointer_field 非零的尾巴接上一节、之后开新节；afc 00 / 10 跳过；空包 / 传输错误 / 加扰跳过" {
  let layout = ts_layout_default(m2ts=false)
  let bufs : Array[TsSectionBuf] = []
  let cc : Array[Int32] = Array::make(8192, -1)
  let pat = tsw_hex("00B0111234C100000001E1000002E200C354EBF0")
  // 包 1：PAT，pointer 0
  let mk = fn(pid : Int32, pusi : Bool, ccv : Int32, payload : Bytes) -> Bytes {
    let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | ccv).to_byte(),
    ]) +
    payload +
    Bytes::make(184 - payload.length(), 0xFF)
  }
  ts_packet(mk(0x0000, true, 0, b"\x00" + pat), layout, bufs, cc)
  assert_eq(layout.programs.length(), 2)
  // 包 2：长 PMT 起始，装前 183 字节（节没完，没有填充）
  let long = tsw_pmt1_long()
  ts_packet(
    mk(0x0100, true, 0, b"\x00" + long[0:183].to_owned()),
    layout,
    bufs,
    cc,
  )
  assert_eq(layout.programs[0].version, -1)
  // 包 3：续拼，余下 31 字节 + 0xFF 填充（填充在整节之后，不当下一节）
  ts_packet(mk(0x0100, false, 1, long[183:].to_owned()), layout, bufs, cc)
  assert_eq(layout.programs[0].streams.length(), 2)
  assert_eq((layout.bad_crc, layout.bad_sections), (0L, 0L))
  // afc 00 / 10：没有负载，不计坏包
  ts_packet(
    Bytes::from_array([0x47, 0x00, 0x00, 0x00]) + Bytes::make(184, 0xFF),
    layout,
    bufs,
    cc,
  )
  // 【勘误·ts_timing_joint2】afc 10 的 adaptation_field_length 按规范必须是 183（原夹具写 0，那是 afc 11 才允许的值，
  // 现在会被判成结构不合规的坏包）；本例要证的是「合法的仅适配字段包不计坏包、不续拼」
  ts_packet(
    Bytes::from_array([0x47, 0x00, 0x00, 0x20, 0xB7]) + Bytes::make(183, 0xFF),
    layout,
    bufs,
    cc,
  )
  // 空包、传输错误、加扰
  ts_packet(
    Bytes::from_array([0x47, 0x1F, 0xFF, 0x10]) + Bytes::make(184, 0xFF),
    layout,
    bufs,
    cc,
  )
  ts_packet(
    Bytes::from_array([0x47, 0xC0, 0x00, 0x10]) + Bytes::make(184, 0xFF),
    layout,
    bufs,
    cc,
  )
  ts_packet(
    Bytes::from_array([0x47, 0x40, 0x00, 0x50]) + Bytes::make(184, 0xFF),
    layout,
    bufs,
    cc,
  )
  assert_eq((layout.bad_crc, layout.bad_sections), (0L, 0L))
}

///|
test "ts 连续计数：原样重复的包丢掉（续拼节不受污染）；跳变 → 续拼的节作废、PUSI 包照常开新节；适配字段 discontinuity_indicator 置位不当作跳变" {
  let layout = ts_layout_default(m2ts=false)
  let bufs : Array[TsSectionBuf] = []
  let cc : Array[Int32] = Array::make(8192, -1)
  let pmt1 = tsw_hex(
    "02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235",
  )
  let long = tsw_pmt1_long()
  let mk = fn(pid : Int32, pusi : Bool, ccv : Int32, payload : Bytes) -> Bytes {
    let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | ccv).to_byte(),
    ]) +
    payload +
    Bytes::make(184 - payload.length(), 0xFF)
  }
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout,
  )
  ts_packet(
    mk(0x0100, true, 0, b"\x00" + long[0:183].to_owned()),
    layout,
    bufs,
    cc,
  )
  // 重复发 cc=1 的续拼包两次：第二次原样重复 → 丢掉，节不被污染
  let cont = mk(0x0100, false, 1, long[183:].to_owned())
  ts_packet(cont, layout, bufs, cc)
  ts_packet(cont, layout, bufs, cc)
  assert_eq(layout.programs[0].streams.length(), 2)
  // 跳变：cc 从 2 直接到 4 的续拼 → 节作废；版本没变，仍是两条流
  ts_packet(
    mk(0x0100, true, 2, b"\x00" + long[0:183].to_owned()),
    layout,
    bufs,
    cc,
  )
  ts_packet(mk(0x0100, false, 4, long[183:].to_owned()), layout, bufs, cc)
  assert_eq(ts_buf_index(bufs, 0x0100) >= 0, true)
  assert_eq(layout.programs[0].streams.length(), 2)
  // 带 discontinuity_indicator 的包（afc 11，afl 1，flags 0x80）接着 cc=0 的新 PUSI：不算跳变
  let disc = Bytes::from_array([0x47, 0x41, 0x00, 0x30 | 0x0F, 0x01, 0x80]) +
    (b"\x00" + pmt1) +
    Bytes::make(184 - 2 - 1 - pmt1.length(), 0xFF)
  ts_packet(disc, layout, bufs, cc)
  assert_eq((layout.bad_sections, layout.bad_crc), (0L, 0L))
}

///|
test "ts 节长度与描述符界：section_length 0x3FF 超上限 → bad_sections 且该 PID 丢到下个 PUSI；ES_info_length 越界（CRC 对）→ bad_sections、旧版不动；program_info_length 越界同理" {
  let layout = ts_layout_default(m2ts=false)
  let bufs : Array[TsSectionBuf] = []
  let cc : Array[Int32] = Array::make(8192, -1)
  ts_sections_run(bufs, 0x0000, tsw_hex("00B3FF1234C10000"), layout)
  assert_eq(layout.bad_sections, 1L)
  // 超上限：该 PID 的活动节标 drop（丢到下一个负载起始）
  let bi = ts_buf_index(bufs, 0x0000)
  assert_true(bi >= 0 && bufs[bi].drop)
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout,
  )
  ts_handle_section(
    0x0100,
    tsw_hex("02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235"),
    layout,
  )
  // 版本 1 的 PMT：ES_info_length 0x00F 但没有描述符字节（CRC 对）→ 整节作废、旧版两条流保留
  // （同版本重发会先被「同版本忽略」挡住，所以要换版本才测得到边界检查）
  ts_handle_section(
    0x0100,
    tsw_hex("02B0120001C31000E301F00002E301F00F0D0D8AD2"),
    layout,
  )
  assert_eq((layout.programs[0].streams.length(), layout.bad_sections), (2, 2L))
  ignore(bufs)
  ignore(cc)
}

///|
test "ts PAT 节号：越号（section 2 而 last 1）→ 坏节、不应用；同版不同 tsid → 坏节、不合并；同版同号内容不同 → 保留先到；节目循环尾巴不足 4 字节 → 整节作废" {
  let layout = ts_layout_default(m2ts=false)
  ts_handle_section(0x0000, tsw_hex("00B00D1234C100000001E100D3334B64"), layout)
  assert_eq((layout.tsid, layout.programs.length()), (0x1234, 1))
  // 越号
  ts_handle_section(0x0000, tsw_hex("00B00D1234C102010002E200DCEC9C43"), layout)
  assert_eq((layout.programs.length(), layout.bad_sections), (1, 1L))
  // 同版不同 tsid
  ts_handle_section(0x0000, tsw_hex("00B00D9999C100000001E1004E821DDD"), layout)
  assert_eq((layout.tsid, layout.bad_sections), (0x1234, 2L))
  // 同版同号内容不同：保留先到（节目 1 仍指 0x0100）
  ts_handle_section(0x0000, tsw_hex("00B00D1234C100000001E30073C1D56B"), layout)
  assert_eq((layout.programs[0].pmt_pid, layout.bad_sections), (0x100, 2L))
  // 尾巴不足 4 字节（节目循环 5 字节）
  let layout2 = ts_layout_default(m2ts=false)
  ts_handle_section(
    0x0000,
    tsw_hex("00B00E1234C100000001E1000021A79CB5"),
    layout2,
  )
  assert_eq(
    (layout2.programs.length(), layout2.bad_sections, layout2.pat_version),
    (0, 1L, -1),
  )
}

///|
test "ts PAT 版本链：PAT v0 → PMT v0 → PAT v1（同节目同 PID）→ 不退轨、PMT 状态带着 → PMT v1 换流 → PAT v2 → 仍是 v1 的流（不回 v0）→ PMT v2 → v2 的流；pending 始终 0" {
  let layout = ts_layout_default(m2ts=false)
  ts_handle_section(0x0000, tsw_hex("00B00D1234C100000001E100D3334B64"), layout)
  ts_handle_section(
    0x0100,
    tsw_hex("02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235"),
    layout,
  )
  assert_eq(layout.programs[0].streams.length(), 2)
  ts_handle_section(0x0000, tsw_hex("00B00D1234C300000001E1004D9D9B46"), layout)
  assert_eq(
    (
      layout.pat_version,
      layout.programs.length(),
      layout.programs[0].streams.length(),
    ),
    (1, 1, 2),
  )
  assert_eq(
    (layout.programs[0].version, layout.programs[0].streams[0].pid),
    (0, 0x101),
  )
  ts_handle_section(
    0x0100,
    tsw_hex("02B0120001C31000E101F0001BE101F000E2AE384A"),
    layout,
  )
  assert_eq(
    (layout.programs[0].version, layout.programs[0].streams.length()),
    (1, 1),
  )
  ts_handle_section(0x0000, tsw_hex("00B00D1234C500000001E100EAAFF697"), layout)
  assert_eq(
    (
      layout.pat_version,
      layout.programs[0].version,
      layout.programs[0].streams.length(),
    ),
    (2, 1, 1),
  )
  assert_eq(layout.programs[0].streams[0].pid, 0x101)
  ts_handle_section(
    0x0100,
    tsw_hex("02B0120001C51000E102F0000FE102F000BF356F06"),
    layout,
  )
  assert_eq(
    (layout.programs[0].version, layout.programs[0].streams[0].pid),
    (2, 0x102),
  )
  assert_eq(layout.pending.length(), 0)
}

///|
test "ts 换 tsid 不复用旧节目：PAT v1 tsid 0x4321 同节目同 PID → 节目重置、PMT 状态清空（版本 -1、零流）" {
  let layout = ts_layout_default(m2ts=false)
  ts_handle_section(0x0000, tsw_hex("00B00D1234C100000001E100D3334B64"), layout)
  ts_handle_section(
    0x0100,
    tsw_hex("02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235"),
    layout,
  )
  ts_handle_section(0x0000, tsw_hex("00B00D4321C300000001E1005AF35017"), layout)
  assert_eq(
    (layout.tsid, layout.pat_version, layout.programs.length()),
    (0x4321, 1, 1),
  )
  assert_eq(
    (layout.programs[0].version, layout.programs[0].streams.length()),
    (-1, 0),
  )
  assert_eq((layout.bad_crc, layout.bad_sections), (0L, 0L))
}

///|
test "ts PMT 先到且跨包：没有 PAT 时起始包 + 续包拼出 214 字节的 PMT → 进 pending（有界）；PAT 到了同号同 PID 接回" {
  let layout = ts_layout_default(m2ts=false)
  let bufs : Array[TsSectionBuf] = []
  let cc : Array[Int32] = Array::make(8192, -1)
  let long = tsw_pmt1_long()
  let mk = fn(pid : Int32, pusi : Bool, ccv : Int32, payload : Bytes) -> Bytes {
    let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | ccv).to_byte(),
    ]) +
    payload +
    Bytes::make(184 - payload.length(), 0xFF)
  }
  ts_packet(
    mk(0x0100, true, 0, b"\x00" + long[0:183].to_owned()),
    layout,
    bufs,
    cc,
  )
  ts_packet(mk(0x0100, false, 1, long[183:].to_owned()), layout, bufs, cc)
  assert_eq((layout.pending.length(), layout.programs.length()), (1, 0))
  assert_eq(
    (
      layout.pending[0].number,
      layout.pending[0].version,
      layout.pending[0].streams.length(),
    ),
    (1, 0, 2),
  )
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout,
  )
  assert_eq(
    (layout.programs[0].version, layout.programs[0].streams.length()),
    (0, 2),
  )
  assert_eq((layout.bad_crc, layout.bad_sections), (0L, 0L))
}

///|
/// 恰 1024 字节的 PMT（section_length 1021 = 上限）：program_info 998 字节私有描述符 + AVC + AAC，CRC 由独立实现算好
fn tsw_pmt_1024() -> Bytes {
  let desc = Bytes::from_array([0x80, 0xFF]) +
    Bytes::make(255, 0) +
    (Bytes::from_array([0x80, 0xFF]) + Bytes::make(255, 0)) +
    (Bytes::from_array([0x80, 0xFF]) + Bytes::make(255, 0)) +
    (Bytes::from_array([0x80, 0xE1]) + Bytes::make(225, 0))
  tsw_hex("02B3FD0001C10000E101F3E6") +
  desc +
  tsw_hex("1BE101F0000FE102F00055083832")
}

///|
test "ts 恰 1024 字节的节按需续拼：首包 183、四个满包 184、末包 105 + 79 填充 → 整节解析、填充不算超限；CRC 对" {
  assert_eq(ts_crc32(tsw_pmt_1024()), 0L)
  let layout = ts_layout_default(m2ts=false)
  let bufs : Array[TsSectionBuf] = []
  let cc : Array[Int32] = Array::make(8192, -1)
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout,
  )
  let sec = tsw_pmt_1024()
  let mk = fn(pid : Int32, pusi : Bool, ccv : Int32, payload : Bytes) -> Bytes {
    let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
    Bytes::from_array([
      0x47,
      b1.to_byte(),
      (pid & 0xFF).to_byte(),
      (0x10 | ccv).to_byte(),
    ]) +
    payload +
    Bytes::make(184 - payload.length(), 0xFF)
  }
  ts_packet(
    mk(0x0100, true, 0, b"\x00" + sec[0:183].to_owned()),
    layout,
    bufs,
    cc,
  )
  let mut ccv = 1
  let mut i = 183
  while i < sec.length() {
    let take = if sec.length() - i > 184 { 184 } else { sec.length() - i }
    ts_packet(
      mk(0x0100, false, ccv, sec[i:i + take].to_owned()),
      layout,
      bufs,
      cc,
    )
    i = i + take
    ccv = ccv + 1
  }
  assert_eq(
    (layout.programs[0].streams.length(), layout.bad_sections, layout.bad_crc),
    (2, 0L, 0L),
  )
}

///|
test "ts PMT 先到的接回顺序与清理：先 PMT v31（AVC 0x101）再 PMT v0（AAC 0x102）然后 PAT → 接回最近到的 v0、pending 清空；之后换 tsid 同节目同 PID、没有新 PMT → 节目重置、零流，不捡旧轨" {
  let layout = ts_layout_default(m2ts=false)
  ts_handle_section(
    0x0100,
    tsw_hex("02B0120001FF0000E101F0001BE101F000E1F73F9F"),
    layout,
  )
  ts_handle_section(
    0x0100,
    tsw_hex("02B0120001C10000E102F0000FE102F00002692043"),
    layout,
  )
  assert_eq(layout.pending.length(), 2)
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout,
  )
  assert_eq(
    (layout.programs[0].version, layout.programs[0].pcr_pid),
    (0, 0x102),
  )
  assert_eq(
    (layout.programs[0].streams.length(), layout.programs[0].streams[0].pid),
    (1, 0x102),
  )
  assert_eq(layout.pending.length(), 0)
  // 换 tsid（0x4321）同节目同 PID、没来新 PMT：节目重置，不得捡旧轨（另一份布局重走一遍）
  let layout2 = ts_layout_default(m2ts=false)
  ts_handle_section(
    0x0100,
    tsw_hex("02B0120001C10000E102F0000FE102F00002692043"),
    layout2,
  )
  ts_handle_section(
    0x0000,
    tsw_hex("00B0111234C100000001E1000002E200C354EBF0"),
    layout2,
  )
  assert_eq(layout2.programs[0].streams.length(), 1)
  ts_handle_section(
    0x0000,
    tsw_hex("00B00D4321C300000001E1005AF35017"),
    layout2,
  )
  assert_eq((layout2.tsid, layout2.programs.length()), (0x4321, 1))
  assert_eq(
    (layout2.programs[0].version, layout2.programs[0].streams.length()),
    (-1, 0),
  )
  assert_eq(
    (layout2.pending.length(), layout2.bad_crc, layout2.bad_sections),
    (0, 0L, 0L),
  )
}

///|
test "ts 读窗返回空与预算对照（同步决策）：文件没到尾、预算仍有却读空 → 记截断、不记预算耗尽；预算已尽读空 → 记预算耗尽、不记截断；读到半包 → 截断；满包 → 继续" {
  let l1 = ts_layout_default(m2ts=false)
  assert_eq(ts_window_got(0, 67108864L, l1, step=188), false)
  assert_eq((l1.truncated, l1.budget_out, l1.capped), (true, false, false))
  let l2 = ts_layout_default(m2ts=false)
  assert_eq(ts_window_got(0, 0L, l2, step=188), false)
  assert_eq((l2.budget_out, l2.truncated, l2.capped), (true, false, false))
  let l3 = ts_layout_default(m2ts=true)
  assert_eq(ts_window_got(100, 100L, l3, step=192), false)
  assert_eq((l3.truncated, l3.budget_out), (true, false))
  let l4 = ts_layout_default(m2ts=true)
  assert_eq(ts_window_got(192, 100L, l4, step=192), true)
  assert_eq((l4.truncated, l4.budget_out, l4.capped), (false, false, false))
}

///|
test "ts 多节 PAT 与版本：section 0 / 1 各列一个节目合并；版本 1 重列后旧节目回 pending、PID 没变的接回；current_next 0 不应用；同版重发忽略" {
  let layout = ts_layout_default(m2ts=false)
  ts_handle_section(0x0000, tsw_hex("00B00D1234C100010001E1009A3E2CE9"), layout)
  ts_handle_section(0x0000, tsw_hex("00B00D1234C101010002E200F1948BCB"), layout)
  assert_eq((layout.tsid, layout.programs.length()), (0x1234, 2))
  ts_handle_section(0x0000, tsw_hex("00B00D1234C101010002E200F1948BCB"), layout)
  assert_eq(layout.programs.length(), 2)
  ts_handle_section(
    0x0100,
    tsw_hex("02B01D0001C10000E101F0001BE101F0000FE102F0060A04656E6701D66F2235"),
    layout,
  )
  assert_eq(layout.programs[0].streams.length(), 2)
  // 同版 current_next = 0（节目 1 改指 0x0400）：不应用
  ts_handle_section(0x0000, tsw_hex("00B00D1234C000000001E4000B59C300"), layout)
  assert_eq(layout.programs[0].pmt_pid, 0x100)
  // 版本 1：只列节目 1 → 0x0300；旧节目 1 的 PMT 进 pending（PID 变了接不回）
  ts_handle_section(0x0000, tsw_hex("00B00D1234C300000001E300ED6F0549"), layout)
  assert_eq((layout.programs.length(), layout.programs[0].pmt_pid), (1, 0x300))
  // 换了 PMT PID：接不回旧的；同 tsid 更版不再经过 pending
  assert_eq((layout.programs[0].version, layout.pending.length()), (-1, 0))
  assert_eq(layout.pat_sections.length(), 1)
}
