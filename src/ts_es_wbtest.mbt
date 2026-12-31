/// ts_es1 白盒：PES 头解析（三种 sid 的可选头长度 / 标志 / PTS 合法、0xFD 扩展形态、音频零长度、PES 层加扰）、整负载有界比较、
/// 收集器的撤回（采信后 PMT 新版本 / 变歧义）与不重新采信、PAT / PMT 自己的 PID 不建收集器、真实 SPS 经 avc_parse_sps 的钉值。
/// 白盒包看不到黑盒文件里的夹具，这里自带一套最小的（hex / CRC / 节 / 包 / PES / AC-3 帧），口径同 ts_es_test.mbt。

///|
fn tsew_hex(hex : String) -> Bytes {
  let out : Array[Byte] = []
  let mut i = 0
  let n = hex.length()
  while i + 1 < n {
    let hi = hex[i].to_int()
    let lo = hex[i + 1].to_int()
    out.push(
      (((if hi >= 65 { hi - 55 } else { hi - 48 }) << 4) |
      (if lo >= 65 { lo - 55 } else { lo - 48 })).to_byte(),
    )
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
fn tsew_crc32(data : Bytes) -> Int64 {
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
/// 节：table_id + 长度 + 体（不含 CRC）→ 补 CRC_32；section_length = 体（去掉 table_id）+ 4
fn tsew_section(body : Bytes) -> Bytes {
  let len = body.length() - 1 + 4
  let head = Bytes::from_array([
    body[0],
    (0xB0 | ((len >> 8) & 0x0F)).to_byte(),
    (len & 0xFF).to_byte(),
  ])
  let no_crc = head + body[1:].to_owned()
  let crc = tsew_crc32(no_crc)
  no_crc +
  Bytes::from_array([
    ((crc >> 24) & 0xFFL).to_int().to_byte(),
    ((crc >> 16) & 0xFFL).to_int().to_byte(),
    ((crc >> 8) & 0xFFL).to_int().to_byte(),
    (crc & 0xFFL).to_int().to_byte(),
  ])
}

///|
/// PAT：节目 1 → PMT 0x0100；节目 2 → PMT 0x0200（two=true 时）
fn tsew_pat(two : Bool) -> Bytes {
  let mut body = tsew_hex("001234C10000") + tsew_hex("0001E100")
  if two {
    body = body + tsew_hex("0002E200")
  }
  tsew_section(body)
}

///|
fn tsew_reg_ac3() -> Bytes {
  tsew_hex("050441432D33")
}

///|
/// PMT 节目 1（PCR 0x100）：AVC 0x101；0x81 + AC-3 注册 0x102
fn tsew_pmt_es() -> Bytes {
  tsew_section(
    tsew_hex("020001C10000") +
    tsew_hex("E100F000") +
    tsew_hex("1BE101F000") +
    tsew_hex("81E102F006") +
    tsew_reg_ac3(),
  )
}

///|
fn tsew_pkt(pid : Int32, pusi : Bool, cc : Int32, payload : Bytes) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x10 | cc).to_byte(),
  ]) +
  payload +
  Bytes::make(184 - payload.length(), 0xFF)
}

///|
fn tsew_psi(pid : Int32, cc : Int32, sec : Bytes) -> Bytes {
  tsew_pkt(pid, true, cc, b"\x00" + sec)
}

///|
/// PES：起始码 + sid + 长度（0 = 无界）+ 0x80 + flags + 头长 + 可选 PTS + 可选扩展段
fn tsew_pes(
  sid : Int32,
  payload~ : Bytes,
  len~ : Int32 = -1,
  pts~ : Int64? = None,
  ext~ : Bytes = b"",
) -> Bytes {
  let hdl = (if pts is Some(_) { 5 } else { 0 }) + ext.length()
  let flags = (if pts is Some(_) { 0x80 } else { 0 }) +
    (if ext.length() > 0 { 0x01 } else { 0 })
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
    0x80,
    flags.to_byte(),
    hdl.to_byte(),
  ])
  if pts is Some(v) {
    head = head +
      Bytes::from_array([
        (0x21 | ((v >> 29) & 0x0EL).to_int()).to_byte(),
        ((v >> 22) & 0xFFL).to_int().to_byte(),
        ((((v >> 15) & 0x7FL).to_int() << 1) | 0x01).to_byte(),
        ((v >> 7) & 0xFFL).to_int().to_byte(),
        (((v << 1) & 0xFEL).to_int() | 0x01).to_byte(),
      ])
  }
  head + ext + payload
}

///|
/// AC-3 同步帧：48 kHz、32 kbit/s（128 字节）、bsid 8、2 声道
fn tsew_ac3() -> Bytes {
  tsew_hex("0B77000000404200") + Bytes::make(120, 0x00)
}

///|
fn tsew_split(pid : Int32, pes : Bytes) -> Array[Bytes] {
  let out : Array[Bytes] = []
  let mut off = 0
  let mut first = true
  let mut cc = 0
  while off < pes.length() {
    let take = if pes.length() - off < 184 { pes.length() - off } else { 184 }
    out.push(tsew_pkt(pid, first, cc, pes[off:off + take].to_owned()))
    off = off + take
    cc = (cc + 1) & 0x0F
    first = false
  }
  out
}

///|
/// 真实样本 SPS（320×240）+ PPS 的 Annex-B
fn tsew_annex() -> Bytes {
  tsew_hex("000000016742C00DD90141FB011000000300100000030320F142A480") +
  tsew_hex("0000000168CE3880")
}

///|
fn tsew_feed(layout : TsLayout, pkts : Array[Bytes]) -> Unit {
  let bufs : Array[TsSectionBuf] = []
  let cc_last : Array[Int32] = Array::make(8192, -1)
  for p in pkts {
    ts_packet(p, layout, bufs, cc_last)
  }
}

///|
test "ts_es1 PES 头·视频：0xE0 / 0xEF 无界（len 0）或带 PTS → (负载起点, 无界, -1)；0xDF / 0xBD 给视频流 → None；有界视频 → 应收负载" {
  let v0 = tsew_pes(0xE0, payload=b"\x00\x00\x00\x01\x67\x42", len=0)
  assert_eq(ts_es_pes_header(v0, 0), Some((9, false, -1)))
  let v1 = tsew_pes(
    0xEF,
    payload=b"\x00\x00\x00\x01\x67\x42",
    len=0,
    pts=Some(90000L),
  )
  assert_eq(ts_es_pes_header(v1, 0), Some((14, false, -1)))
  assert_eq(ts_es_pes_header(tsew_pes(0xDF, payload=b"\x00", len=0), 0), None)
  assert_eq(ts_es_pes_header(tsew_pes(0xBD, payload=b"\x00"), 0), None)
  let vb = tsew_pes(0xE0, payload=b"\x00\x00\x00\x01\x67\x42")
  assert_eq(ts_es_pes_header(vb, 0), Some((9, true, 6)))
}

///|
test "ts_es1 PES 头·音频 TS 0xBD 直起：有界 → (9, 有界, n)；零长度 → None；PES 层加扰 → None；PTS marker 错 → None；可选头长与标志不符 → None；PTS_DTS_flags=01 → None；真实样本头 → (14, 有界, 2048)" {
  let a = tsew_pes(0xBD, payload=tsew_ac3())
  assert_eq(ts_es_pes_header(a, 1), Some((9, true, 128)))
  assert_eq(
    ts_es_pes_header(tsew_pes(0xBD, payload=b"\x0B\x77", len=0), 1),
    None,
  )
  // ES_rate_flag 置位（byte7 0x10）但头长 0、无体（80 10 00 形态）→ 按「可选头长度与标志不符」拒（ts_ps_fix1 勘误：初版把这当加扰）
  let es_rate_missing = Bytes::from_array([
      0x00, 0x00, 0x01, 0xBD, 0x00, 0x8A, 0x80, 0x10, 0x00,
    ]) +
    tsew_ac3()
  assert_eq(ts_es_pes_header(es_rate_missing, 1), None)
  // PES_scrambling_control 在 byte6 bit 5–4：对照 80（加扰 00）；90 / A0 / B0 = 加扰 01 / 10 / 11 → 都拒；88（优先级）/ 84（对齐位）不加扰 → 照过；
  // C00 / D0 的高两位 '11' 不是 '10' → 拒
  let hdr = fn(b6 : Int32, flags : Int32, hdl : Int32) -> Bytes {
    Bytes::from_array([
      0x00,
      0x00,
      0x01,
      0xBD,
      0x00,
      0x83,
      b6.to_byte(),
      flags.to_byte(),
      hdl.to_byte(),
    ]) +
    tsew_ac3()
  }
  assert_eq(ts_es_pes_header(hdr(0x80, 0x00, 0x00), 1), Some((9, true, 128)))
  assert_eq(ts_es_pes_header(hdr(0x88, 0x00, 0x00), 1), Some((9, true, 128)))
  assert_eq(ts_es_pes_header(hdr(0x84, 0x00, 0x00), 1), Some((9, true, 128)))
  assert_eq(ts_es_pes_header(hdr(0x90, 0x00, 0x00), 1), None)
  assert_eq(ts_es_pes_header(hdr(0xA0, 0x00, 0x00), 1), None)
  assert_eq(ts_es_pes_header(hdr(0xB0, 0x00, 0x00), 1), None)
  assert_eq(ts_es_pes_header(hdr(0xC0, 0x00, 0x00), 1), None)
  assert_eq(ts_es_pes_header(hdr(0xD0, 0x00, 0x00), 1), None)
  // ES_rate 可选头合法：flags 0x10 + 头长 3 + 3 字节体（长度 3+3+128=134）→ 通过（offset 12）；体缺 → 拒
  let es_rate_ok = Bytes::from_array([
      0x00, 0x00, 0x01, 0xBD, 0x00, 0x86, 0x80, 0x10, 0x03, 0x7F, 0xFF, 0x01,
    ]) +
    tsew_ac3()
  assert_eq(ts_es_pes_header(es_rate_ok, 1), Some((12, true, 128)))
  // PTS marker 错（字节 2 的最低位 0）
  let badpts = Bytes::from_array([
      0x00, 0x00, 0x01, 0xBD, 0x00, 0x8F, 0x80, 0x80, 0x05, 0x21, 0x00, 0x06, 0xD8,
      0x61,
    ]) +
    tsew_ac3()
  assert_eq(ts_es_pes_header(badpts, 1), None)
  // 真实样本 .ts 的音频 PES 头：00 00 01 BD 08 08 80 80 05 21 00 07 D8 61 → 负载 2048
  let real_ts = tsew_hex("000001BD0808808005210007D861") + Bytes::make(16, 0x00)
  assert_eq(ts_es_pes_header(real_ts, 1), Some((14, true, 2048)))
  // 可选头长不符：flags 0x00 但 hdl 3
  let bad_hdl = Bytes::from_array([
      0x00, 0x00, 0x01, 0xBD, 0x00, 0x0C, 0x80, 0x00, 0x03,
    ]) +
    Bytes::make(9, 0x00)
  assert_eq(ts_es_pes_header(bad_hdl, 1), None)
  // PTS_DTS_flags = 01（禁用）
  let pdt1 = Bytes::from_array([
      0x00, 0x00, 0x01, 0xBD, 0x00, 0x0E, 0x80, 0x40, 0x05, 0x21, 0x00, 0x07, 0xD8,
      0x61,
    ]) +
    Bytes::make(9, 0x00)
  assert_eq(ts_es_pes_header(pdt1, 1), None)
}

///|
test "ts_es1 PES 头·M2TS 0xFD：真实样本头（… 01 81 71）→ (17, 有界, 2048)；无扩展 / F1（extension_flag=1）/ 长度 0 / 声明 2 给 1 / ID 非 71 → None；带 PTS 的扩展形态亦通；DTS 前缀错 → None" {
  let two = tsew_ac3() + tsew_ac3()
  assert_eq(
    ts_es_pes_header(tsew_pes(0xFD, payload=two, ext=b"\x01\x81\x71"), 1),
    Some((12, true, 256)),
  )
  assert_eq(
    ts_es_pes_header(
      tsew_pes(0xFD, payload=two, pts=Some(126000L), ext=b"\x01\x81\x71"),
      1,
    ),
    Some((17, true, 256)),
  )
  assert_eq(ts_es_pes_header(tsew_pes(0xFD, payload=two), 1), None)
  assert_eq(
    ts_es_pes_header(tsew_pes(0xFD, payload=two, ext=b"\x01\x81\xF1"), 1),
    None,
  )
  assert_eq(
    ts_es_pes_header(tsew_pes(0xFD, payload=two, ext=b"\x01\x80"), 1),
    None,
  )
  assert_eq(
    ts_es_pes_header(tsew_pes(0xFD, payload=two, ext=b"\x01\x82\x71"), 1),
    None,
  )
  assert_eq(
    ts_es_pes_header(tsew_pes(0xFD, payload=two, ext=b"\x01\x81\x72"), 1),
    None,
  )
  // 真实样本 .m2ts 的音频 PES 头：00 00 01 FD 08 0B 80 81 08 21 00 07 D861 01 81 71 → 负载 2048
  let real_m2 = tsew_hex("000001FD080B808108210007D861018171") +
    Bytes::make(16, 0x00)
  assert_eq(ts_es_pes_header(real_m2, 1), Some((17, true, 2048)))
  // DTS 前缀错（flags 0xC0：PTS '0011' + DTS 应为 '0001'，这里给 '0010'）
  let badd = Bytes::from_array([
      0x00, 0x00, 0x01, 0xE0, 0x00, 0x00, 0x80, 0xC0, 0x0A, 0x31, 0x00, 0x07, 0xD8,
      0x61, 0x21, 0x00, 0x07, 0xD8, 0x61,
    ]) +
    Bytes::make(4, 0x00)
  assert_eq(ts_es_pes_header(badd, 0), None)
}

///|
test "ts_es1 整负载有界比较：前 8 字节同、后半不同 → 不相同（冲突重复）；整段相同 → 相同（原样重复）；长度不同 → 不相同" {
  let a = b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00\x11"
  assert_false(ts_es_same_pay(a, b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00\x22"))
  assert_true(ts_es_same_pay(a, b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00\x11"))
  assert_false(ts_es_same_pay(a, b"\x00\x00\x01\xE0\x00\x00\x80\x00\x00"))
}

///|
test "ts_es1 收集器·采信后 PMT 新版本 → 流表换新、字段空、不重新采信（state 2）；PSI 计数器未动" {
  let vp = tsew_split(0x101, tsew_pes(0xE0, payload=tsew_annex(), len=0))
  let layout = ts_layout_default(m2ts=false)
  tsew_feed(layout, [
    tsew_psi(0x0000, 0, tsew_pat(false)),
    tsew_psi(0x0100, 0, tsew_pmt_es()),
  ])
  for p in vp {
    tsew_feed(layout, [p])
  }
  assert_true(layout.programs[0].streams[0].es is Some(_))
  assert_eq(layout.es.length(), 1)
  assert_eq(layout.es[0].state, 1)
  assert_eq(layout.bad_sections, 0L)
  assert_false(layout.capped)
  // 版本 1：C03（version 1）重新算 CRC
  let pmt_v1b = tsew_section(
    tsew_hex("020001C30000") +
    tsew_hex("E100F000") +
    tsew_hex("1BE101F000") +
    tsew_hex("81E102F006") +
    tsew_reg_ac3(),
  )
  tsew_feed(layout, [tsew_psi(0x0100, 1, pmt_v1b)])
  assert_eq(layout.programs[0].version, 1)
  // 流表已换新：字段空；收集器在下一次复核（任意包）时放弃
  assert_true(layout.programs[0].streams[0].es is None)
  for p in vp {
    tsew_feed(layout, [p])
  }
  assert_eq(layout.es[0].state, 2)
  assert_true(layout.programs[0].streams[0].es is None)
}

///|
test "ts_es1 收集器·采信后另一节目也列了同 PID → 歧义：两边的字段都撤回" {
  let layout = ts_layout_default(m2ts=false)
  tsew_feed(layout, [
    tsew_psi(0x0000, 0, tsew_pat(true)),
    tsew_psi(0x0100, 0, tsew_pmt_es()),
  ])
  for p in tsew_split(0x101, tsew_pes(0xE0, payload=tsew_annex(), len=0)) {
    tsew_feed(layout, [p])
  }
  assert_true(layout.programs[0].streams[0].es is Some(_))
  // 节目 2 的 PMT（PID 0x0200）：也列 AVC 0x101 → 下一包复核时两边都撤回
  let pmt2 = tsew_section(
    tsew_hex("020002C10000") + tsew_hex("E101F000") + tsew_hex("1BE101F000"),
  )
  tsew_feed(layout, [tsew_psi(0x0200, 0, pmt2)])
  assert_eq(layout.programs.length(), 2)
  assert_true(layout.programs[1].version == 0)
  tsew_feed(layout, [tsew_pkt(0x1FFF, false, 0, b"")]) // 空包不进 ts_es_packet
  assert_true(layout.programs[0].streams[0].es is Some(_))
  tsew_feed(layout, [tsew_pkt(0x101, false, 1, Bytes::make(184, 0x00))])
  assert_true(layout.programs[0].streams[0].es is None)
  assert_true(layout.programs[1].streams[0].es is None)
  assert_eq(layout.es[0].state, 2)
}

///|
test "ts_es1 收集器·PAT / PMT 自己的 PID 不建收集器" {
  let layout = ts_layout_default(m2ts=false)
  let pmt_hit = tsew_section(
    tsew_hex("020001C10000") + tsew_hex("E100F000") + tsew_hex("1BE100F000"),
  )
  tsew_feed(layout, [
    tsew_psi(0x0000, 0, tsew_pat(false)),
    tsew_psi(0x0100, 0, pmt_hit),
  ])
  let pk = tsew_pkt(
    0x0100,
    true,
    1,
    tsew_pes(0xE0, payload=tsew_annex(), len=0)[0:170].to_owned(),
  )
  tsew_feed(layout, [pk])
  assert_eq(layout.es.length(), 0)
  assert_true(layout.programs[0].streams[0].es is None)
}

///|
test "ts_es1 真实样本 SPS 经 avc_parse_sps：尺寸 / 位深 / 色度 / frame_only 与 VUI 帧率（打印一次供黑盒断言核对）" {
  let sps = tsew_hex("6742C00DD90141FB011000000300100000030320F142A480")
  let info = avc_parse_sps(sps).unwrap()
  let rate = match info.frame_rate {
    Some(r) => r.num.to_string() + "/" + r.den.to_string()
    None => "none"
  }
  let fo = match info.frame_only {
    Some(true) => "true"
    Some(false) => "false"
    None => "none"
  }
  println(
    "REAL_SPS width=\{info.width} height=\{info.height} chroma=\{info.chroma} bit_depth=\{info.bit_depth} frame_only=\{fo} frame_rate=\{rate}",
  )
  assert_eq((info.width, info.height), (320, 240))
  assert_eq((info.chroma, info.bit_depth), (1, 8))
  assert_eq(info.frame_only, Some(true))
}

///|
test "ts_ps_fix1 收集器·收集中切走再切回：首包后（SPS 未收齐、state 0）PMT v1 把 0x101 改成 HEVC → sweep 置 2；PMT v2 改回 AVC → 不复活、字段空；续包不再采" {
  let sei160 = tsew_hex("0000000106010380") + Bytes::make(156, 0x00)
  let vp = tsew_split(
    0x101,
    tsew_pes(0xE0, payload=sei160 + tsew_annex(), len=0),
  )
  assert_true(vp.length() >= 2)
  let layout = ts_layout_default(m2ts=false)
  tsew_feed(layout, [
    tsew_psi(0x0000, 0, tsew_pat(false)),
    tsew_psi(0x0100, 0, tsew_pmt_es()),
  ])
  tsew_feed(layout, [vp[0]])
  assert_eq(layout.es.length(), 1)
  assert_eq(layout.es[0].state, 0)
  assert_true(layout.es[0].in_pes)
  // PMT v1：0x101 改为 HEVC（0x24）
  let pmt_hevc = tsew_section(
    tsew_hex("020001C30000") +
    tsew_hex("E100F000") +
    tsew_hex("24E101F000") +
    tsew_hex("81E102F006") +
    tsew_reg_ac3(),
  )
  tsew_feed(layout, [tsew_psi(0x0100, 1, pmt_hevc)])
  assert_eq(layout.programs[0].version, 1)
  // sweep 在每个包的开头跑、PSI 在其后处理：PMT 包本身到场时收集器还没复核；下一包（任意 PID）复核 → 收集中的也放弃
  assert_eq(layout.es[0].state, 0)
  tsew_feed(layout, [tsew_pkt(0x1FFF, false, 0, b"")]) // 空包不进 ts_es_packet，仍不复核
  assert_eq(layout.es[0].state, 0)
  tsew_feed(layout, [vp[1]])
  assert_eq(layout.es[0].state, 2)
  assert_false(layout.es[0].in_pes)
  assert_eq(layout.es[0].last_cc, -1)
  // PMT v2：改回 AVC（0x1B）
  let pmt_back = tsew_section(
    tsew_hex("020001C50000") +
    tsew_hex("E100F000") +
    tsew_hex("1BE101F000") +
    tsew_hex("81E102F006") +
    tsew_reg_ac3(),
  )
  tsew_feed(layout, [tsew_psi(0x0100, 2, pmt_back)])
  assert_eq(layout.programs[0].version, 2)
  assert_eq(layout.es[0].state, 2)
  for i in 1..<vp.length() {
    tsew_feed(layout, [vp[i]])
  }
  assert_true(layout.programs[0].streams[0].es is None)
  assert_eq(layout.es[0].state, 2)
}

///|
/// afc=11、适配字段把负载缩短（afl = 183 − 负载长；flags 0；其余填充）
fn tsew_af11_pkt(
  pid : Int32,
  pusi : Bool,
  cc : Int32,
  payload : Bytes,
) -> Bytes {
  let b1 = (if pusi { 0x40 } else { 0 }) | ((pid >> 8) & 0x1F)
  let afl = 183 - payload.length()
  Bytes::from_array([
    0x47,
    b1.to_byte(),
    (pid & 0xFF).to_byte(),
    (0x30 | (cc & 0x0F)).to_byte(),
    afl.to_byte(),
  ]) +
  Bytes::from_array([0x00]) +
  Bytes::make(afl - 1, 0xFF) +
  payload
}

///|
test "ts_ps_fix1 收集器·适配字段结构：afc=10 长 182 / afc=11 长 183 → 打断（in_pes=false、last_cc=-1）；afc=10 长 183 / afc=11 合法缩短 → 不打断" {
  let sei160 = tsew_hex("0000000106010380") + Bytes::make(156, 0x00)
  let vp = tsew_split(
    0x101,
    tsew_pes(0xE0, payload=sei160 + tsew_annex(), len=0),
  )
  let layout = () => {
    let l = ts_layout_default(m2ts=false)
    tsew_feed(l, [
      tsew_psi(0x0000, 0, tsew_pat(false)),
      tsew_psi(0x0100, 0, tsew_pmt_es()),
    ])
    tsew_feed(l, [vp[0]])
    l
  }
  let afc10_182 = Bytes::from_array([0x47, 0x01, 0x01, 0x21, 182]) +
    Bytes::from_array([0x00]) +
    Bytes::make(181, 0xFF) +
    b"\xFF"
  let afc11_183 = Bytes::from_array([0x47, 0x01, 0x01, 0x31, 183]) +
    Bytes::from_array([0x00]) +
    Bytes::make(182, 0xFF)
  let afc10_183 = Bytes::from_array([0x47, 0x01, 0x01, 0x21, 183]) +
    Bytes::from_array([0x00]) +
    Bytes::make(182, 0xFF)
  let l1 = layout()
  tsew_feed(l1, [afc10_182])
  assert_eq((l1.es[0].in_pes, l1.es[0].last_cc), (false, -1))
  let l2 = layout()
  tsew_feed(l2, [afc11_183])
  assert_eq((l2.es[0].in_pes, l2.es[0].last_cc), (false, -1))
  let l3 = layout()
  tsew_feed(l3, [afc10_183])
  assert_eq((l3.es[0].in_pes, l3.es[0].last_cc), (true, 0))
  // afc=11 合法缩短：续段只带 SPS 的前半，再一包带完 → 仍取到
  let l4 = layout()
  let rest = vp[1][4:].to_owned()
  tsew_feed(l4, [tsew_af11_pkt(0x101, false, 1, rest[0:100].to_owned())])
  tsew_feed(l4, [tsew_pkt(0x101, false, 2, rest[100:].to_owned())])
  assert_true(l4.es[0].in_pes)
}

///|
test "ts_ps_fix1 收集器·同计数重复只容一次、PUSI 不同不算重复：重复一次 → 丢掉（dup=true、last_cc 不变）；再来一次 → 打断；同计数同负载 PUSI 不同 → 打断" {
  let sei160 = tsew_hex("0000000106010380") + Bytes::make(156, 0x00)
  let vp = tsew_split(
    0x101,
    tsew_pes(0xE0, payload=sei160 + tsew_annex(), len=0),
  )
  let layout = () => {
    let l = ts_layout_default(m2ts=false)
    tsew_feed(l, [
      tsew_psi(0x0000, 0, tsew_pat(false)),
      tsew_psi(0x0100, 0, tsew_pmt_es()),
    ])
    tsew_feed(l, [vp[0]])
    l
  }
  let l1 = layout()
  tsew_feed(l1, [vp[0]])
  assert_eq((l1.es[0].in_pes, l1.es[0].dup, l1.es[0].last_cc), (true, true, 0))
  tsew_feed(l1, [vp[0]])
  assert_eq((l1.es[0].in_pes, l1.es[0].last_cc), (false, -1))
  let l2 = layout()
  // 与上一包（pusi、cc 0）同计数同负载但 PUSI 不同（b1 无 0x40；b3 = afc 01 | cc 0）
  let flipped = Bytes::from_array([0x47, 0x01, 0x01, 0x10]) +
    vp[0][4:].to_owned()
  tsew_feed(l2, [flipped])
  assert_eq((l2.es[0].in_pes, l2.es[0].last_cc), (false, -1))
}
