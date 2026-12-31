///|
/// AV1 配置记录 + 序列头的白盒测试（av1_1）。位写入器复用 avc_wbtest.mbt 的 AvcW。
/// 手算字面量 = 四份真样本的 17 字节 CodecPrivate（验证记录/25/26）+ 我按规范 5.5.1 逐位手排的三条（色彩 / sRGB 特例 / reduced 单色）；
/// 造数器 `av1w_seq` 的默认值就是 av1_8bit 的序列头（与真字节逐字节交叉），其它参数只用来覆盖条件位。测试预期不由生产函数反推。

///|
priv struct Av1SeqSpec {
  mut profile : Int32
  still : Bool
  reduced : Bool
  mut timing : Bool
  mut equal_interval : Bool
  mut uvlc_zeros : Int32
  mut decoder_model : Bool
  initial_delay : Bool
  mut levels : Array[Int32]
  mut delay_present : Array[Bool]
  mut delay_minus1 : Array[Int32]
  mut width_bits : Int32
  height_bits : Int32
  max_w : Int32
  max_h : Int32
  mut frame_id : Bool
  mut order_hint : Bool
  jnt : Bool
  ref_mvs : Bool
  choose_tools : Bool
  force_tools : Int32
  choose_int : Bool
  order_hint_bits : Int32
  mut high : Bool
  mut twelve : Bool
  mono : Bool
  mut color_desc : Bool
  mut primaries : Int32
  mut transfer : Int32
  mut matrix : Int32
  range : Bool
  mut ss_x : Bool
  mut ss_y : Bool
  csp : Int32
  sep : Bool
  film : Bool
}

///|
/// 默认 = av1_8bit.webm 的序列头（验证记录/23 手解、验证记录/25 字节）。
fn av1w_default() -> Av1SeqSpec {
  {
    profile: 0,
    still: false,
    reduced: false,
    timing: false,
    equal_interval: false,
    uvlc_zeros: 0,
    decoder_model: false,
    initial_delay: true,
    levels: [0],
    delay_present: [true],
    delay_minus1: [4],
    width_bits: 6,
    height_bits: 6,
    max_w: 63,
    max_h: 63,
    frame_id: false,
    order_hint: true,
    jnt: false,
    ref_mvs: true,
    choose_tools: true,
    force_tools: 0,
    choose_int: true,
    order_hint_bits: 6,
    high: false,
    twelve: false,
    mono: false,
    color_desc: false,
    primaries: 2,
    transfer: 2,
    matrix: 2,
    range: false,
    ss_x: true,
    ss_y: true,
    csp: 0,
    sep: false,
    film: false,
  }
}

///|
/// 按规范 5.5.1 写一条序列头 payload（含 trailing bits，不含 OBU 头与尺寸）。reduced 时只写 seq_level_idx[0]。
fn av1w_seq(s : Av1SeqSpec) -> Bytes {
  let w = avcw_new()
  avcw_put(w, s.profile.to_int64(), 3)
  avcw_put(w, if s.still { 1L } else { 0L }, 1)
  avcw_put(w, if s.reduced { 1L } else { 0L }, 1)
  let mut level0 = 0
  let mut tier0 = 0
  if s.reduced {
    level0 = s.levels[0]
    avcw_put(w, s.levels[0].to_int64(), 5)
  } else {
    avcw_put(w, if s.timing { 1L } else { 0L }, 1)
    if s.timing {
      avcw_put(w, 1L, 32)
      avcw_put(w, 1000L, 32)
      avcw_put(w, if s.equal_interval { 1L } else { 0L }, 1)
      if s.equal_interval {
        avcw_put(w, 0L, s.uvlc_zeros)
        avcw_put(w, 1L, 1)
        if s.uvlc_zeros > 0 {
          avcw_put(w, 5L, s.uvlc_zeros)
        }
      }
      avcw_put(w, if s.decoder_model { 1L } else { 0L }, 1)
      if s.decoder_model {
        avcw_put(w, 3L, 5) // buffer_delay_length_minus_1 → 4 位
        avcw_put(w, 90000L, 32)
        avcw_put(w, 7L, 5)
        avcw_put(w, 7L, 5)
      }
    }
    avcw_put(w, if s.initial_delay { 1L } else { 0L }, 1)
    avcw_put(w, (s.levels.length() - 1).to_int64(), 5)
    for i in 0..<s.levels.length() {
      avcw_put(w, 0L, 12) // operating_point_idc
      avcw_put(w, s.levels[i].to_int64(), 5)
      if s.levels[i] > 7 {
        avcw_put(w, if i == 0 { 1L } else { 0L }, 1) // tier：op0 写 1
      }
      if s.decoder_model {
        avcw_put(w, if i == 0 { 1L } else { 0L }, 1)
        if i == 0 {
          avcw_put(w, 0L, 4)
          avcw_put(w, 0L, 4)
          avcw_put(w, 0L, 1)
        }
      }
      if s.initial_delay {
        avcw_put(w, if s.delay_present[i] { 1L } else { 0L }, 1)
        if s.delay_present[i] {
          avcw_put(w, s.delay_minus1[i].to_int64(), 4)
        }
      }
      if i == 0 {
        level0 = s.levels[i]
        tier0 = if s.levels[i] > 7 { 1 } else { 0 }
      }
    }
  }
  ignore(level0)
  ignore(tier0)
  avcw_put(w, (s.width_bits - 1).to_int64(), 4)
  avcw_put(w, (s.height_bits - 1).to_int64(), 4)
  avcw_put(w, s.max_w.to_int64(), s.width_bits)
  avcw_put(w, s.max_h.to_int64(), s.height_bits)
  if !s.reduced {
    avcw_put(w, if s.frame_id { 1L } else { 0L }, 1)
    if s.frame_id {
      avcw_put(w, 0L, 4)
      avcw_put(w, 0L, 3)
    }
  }
  avcw_put(w, 0L, 1) // use_128x128_superblock
  avcw_put(w, 0L, 1) // enable_filter_intra
  avcw_put(w, 0L, 1) // enable_intra_edge_filter
  if !s.reduced {
    avcw_put(w, 0L, 1) // interintra
    avcw_put(w, 0L, 1) // masked
    avcw_put(w, 0L, 1) // warped
    avcw_put(w, 0L, 1) // dual
    avcw_put(w, if s.order_hint { 1L } else { 0L }, 1)
    if s.order_hint {
      avcw_put(w, if s.jnt { 1L } else { 0L }, 1)
      avcw_put(w, if s.ref_mvs { 1L } else { 0L }, 1)
    }
    avcw_put(w, if s.choose_tools { 1L } else { 0L }, 1)
    if !s.choose_tools {
      avcw_put(w, s.force_tools.to_int64(), 1)
    }
    let force = if s.choose_tools { 2 } else { s.force_tools }
    if force > 0 {
      avcw_put(w, if s.choose_int { 1L } else { 0L }, 1)
      if !s.choose_int {
        avcw_put(w, 0L, 1)
      }
    }
    if s.order_hint {
      avcw_put(w, s.order_hint_bits.to_int64(), 3)
    }
  }
  avcw_put(w, 0L, 1) // superres
  avcw_put(w, 0L, 1) // cdef
  avcw_put(w, 0L, 1) // restoration
  // color_config
  avcw_put(w, if s.high { 1L } else { 0L }, 1)
  if s.profile == 2 && s.high {
    avcw_put(w, if s.twelve { 1L } else { 0L }, 1)
  }
  if s.profile != 1 {
    avcw_put(w, if s.mono { 1L } else { 0L }, 1)
  }
  avcw_put(w, if s.color_desc { 1L } else { 0L }, 1)
  if s.color_desc {
    avcw_put(w, s.primaries.to_int64(), 8)
    avcw_put(w, s.transfer.to_int64(), 8)
    avcw_put(w, s.matrix.to_int64(), 8)
  }
  let srgb = s.color_desc &&
    s.primaries == 1 &&
    s.transfer == 13 &&
    s.matrix == 0
  if s.mono && s.profile != 1 {
    avcw_put(w, if s.range { 1L } else { 0L }, 1)
  } else if !srgb {
    avcw_put(w, if s.range { 1L } else { 0L }, 1)
    let depth12 = s.profile == 2 && s.high && s.twelve
    if s.profile == 2 && depth12 {
      avcw_put(w, if s.ss_x { 1L } else { 0L }, 1)
      if s.ss_x {
        avcw_put(w, if s.ss_y { 1L } else { 0L }, 1)
      }
    }
    let ssx = if s.profile == 0 || (s.profile == 2 && !depth12) {
      true
    } else if s.profile == 1 {
      false
    } else {
      s.ss_x
    }
    let ssy = if s.profile == 0 {
      true
    } else if s.profile == 1 || (s.profile == 2 && !depth12) {
      false
    } else {
      s.ss_y
    }
    if ssx && ssy {
      avcw_put(w, s.csp.to_int64(), 2)
    }
  }
  if !s.mono || s.profile == 1 {
    avcw_put(w, if s.sep { 1L } else { 0L }, 1)
  }
  avcw_put(w, if s.film { 1L } else { 0L }, 1)
  // trailing bits：1 再补零到字节
  avcw_put(w, 1L, 1)
  while w.nbits != 0 {
    avcw_put(w, 0L, 1)
  }
  Bytes::from_array(w.bytes)
}

///|
/// 一条 OBU：header（forbidden 0 / type / ext 0 / has_size 1 / reserved 0）+ leb128 尺寸（< 128 一字节，否则两字节）+ payload。
fn av1w_obu(typ : Int32, payload : Bytes) -> Bytes {
  let out : Array[Byte] = [((typ << 3) | 2).to_byte()]
  let n = payload.length()
  if n < 128 {
    out.push(n.to_byte())
  } else {
    out.push((0x80 | (n & 0x7F)).to_byte())
    out.push((n >> 7).to_byte())
  }
  for b in payload {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
/// av1C 固定头 4 字节 + configOBUs。
fn av1w_av1c(
  profile : Int32,
  level : Int32,
  tier : Int32,
  high : Int32,
  twelve : Int32,
  mono : Int32,
  ssx : Int32,
  ssy : Int32,
  pos : Int32,
  b3~ : Int32 = 0,
  obus~ : Bytes = b"",
) -> Bytes {
  Bytes::from_array([
    b'\x81',
    ((profile << 5) | level).to_byte(),
    ((tier << 7) |
    (high << 6) |
    (twelve << 5) |
    (mono << 4) |
    (ssx << 3) |
    (ssy << 2) |
    pos).to_byte(),
    b3.to_byte(),
  ]) +
  obus
}

///|
fn av1w_some(info : Av1Info?) -> Av1Info raise {
  match info {
    Some(i) => i
    None => fail("应 Some")
  }
}

///|
fn av1w_seq_of(r : Av1SeqResult) -> Av1Seq raise {
  match r {
    Av1SeqFound(s) => s
    _ => fail("应 Av1SeqFound")
  }
}

///|
/// 真样本 17 字节 CodecPrivate（验证记录/25）：av1_8bit / av1_10bit / av1_pc；tv 与 8bit 逐字节同。
fn av1w_real8() -> Bytes {
  avc_hex("81000c000a0b02000005157ffc02f80040")
}

///|
fn av1w_real10() -> Bytes {
  avc_hex("81004c000a0b02000005157ffc02f84040")
}

///|
fn av1w_real_pc() -> Bytes {
  avc_hex("81000c000a0b02000005157ffc02f80840")
}

///|
test "av1_1 真记录 17 字节：av1_8bit / av1_10bit / av1_pc → 8 / 10 位、4:2:0、无色彩描述（真文件没有该字段）、range 0 / 0 / 1" {
  let r8 = av1w_some(av1_parse_config(av1w_real8()))
  assert_eq(
    (r8.chroma, r8.bit_depth, r8.primaries, r8.transfer, r8.matrix),
    (1, 8, -1, -1, -1),
  )
  assert_eq(r8.full_range, Some(false))
  let r10 = av1w_some(av1_parse_config(av1w_real10()))
  assert_eq((r10.chroma, r10.bit_depth, r10.full_range), (1, 10, Some(false)))
  let rpc = av1w_some(av1_parse_config(av1w_real_pc()))
  assert_eq((rpc.chroma, rpc.bit_depth, rpc.full_range), (1, 8, Some(true)))
  // 序列头逐字段（8bit）：profile 0 / level 0 / tier 0 / 非 reduced / 1 个 operating point / ss (1,1) / csp 0
  let s = av1w_seq_of(av1_seq_from_obus(av1w_real8()[4:].to_owned()))
  assert_eq(
    (
      s.profile,
      s.level_idx,
      s.tier,
      s.mono,
      s.ss_x,
      s.ss_y,
      s.chroma_pos,
      s.color_desc,
    ),
    (0, 0, 0, false, true, true, 0, false),
  )
  // 造数器默认值与真字节逐字节交叉
  assert_eq(av1w_obu(1, av1w_seq(av1w_default())), av1w_real8()[4:].to_owned())
}

///|
test "av1_1 手算字面量：色彩描述（BT.709 ×3，range 0，csp 2）/ sRGB 特例（不读 range、强制 4:4:4）/ reduced 单色" {
  // 色彩：av1C 81 00 0e 00（pos 2，与序列头 csp 一致——写成 0e 之前的 0c 被 SHALL 相等规则拒掉，logs/13）+ 0a 0e + 02 00 00 05 15 7f fc 02 f8 10 10 10 14 40
  //（byte9 = 0x10：restoration 0 / high 0 / mono 0 / color_description_present 1；24 位三元组从 bit 76 起跨字节：
  //  primaries 1 → byte10 0x10、transfer 1 → byte11 0x10、matrix 1 → byte12 高半 0x10；range 0、csp 2（0x04）、sep 0 → byte12 0x14；film 0 / trailing 1 → 0x40。
  //  首版两处排错（0x20 当 desc 位；三元组按字节对齐）→ logs/11、12 首败）
  let col = av1w_some(
    av1_parse_config(avc_hex("81000e000a0e02000005157ffc02f81010101440")),
  )
  assert_eq(
    (
      col.chroma,
      col.bit_depth,
      col.primaries,
      col.transfer,
      col.matrix,
      col.full_range,
    ),
    (1, 8, 1, 1, 1, Some(false)),
  )
  let s = av1w_seq_of(
    av1_seq_from_obus(avc_hex("0a0e02000005157ffc02f81010101440")),
  )
  assert_eq((s.chroma_pos, s.full_range), (2, false))
  // sRGB：av1C 写 ss (0,0)（profile 0 单独看固定头不合法，只有序列头能证）+ 0a 0d + 02 00 00 05 15 7f fc 02 f8 10 10 d0 02
  //（primaries 1 / transfer 13 → byte11 0xd0 / matrix 0；不读 range；sep 0 / film 0 / trailing 1 → byte12 0x02；首版多写一个 00 → 第 14 字节成了下一条 OBU 头，Truncated）
  // av1_2 ②：profile 0 + sRGB 强制 4:4:4，与 seq_profile 表（profile 0 只许 4:2:0）不符 → 序列头语义非法 → 整条不采信
  //（av1_1 曾当正例；合法的 sRGB 正例 = profile 1 / profile 2 12 位，见 av1_2 ② 用例）
  assert_true(
    av1_parse_config(avc_hex("810000000a0d02000005157ffc02f81010d002")) is None,
  )
  assert_true(
    av1_seq_from_obus(avc_hex("0a0d02000005157ffc02f81010d002"))
    is Av1SeqConflict,
  )
  // 同样的 ss (0,0) 没有序列头 → 固定头单独不合法
  assert_true(av1_parse_config(avc_hex("81000000")) is None)
  // reduced 单色：av1C 81 00 1c 00 + 0a 06 + 18 15 7f fc 04 40
  //（byte0 18：profile 0 / still 1 / reduced 1 / level 高 3 位；byte1 15：level 低 2 位 00 / wb−1 0101 / hb−1 高 2 位；byte2 7f：hb 低 2 位 + max_w 6 位；
  //  byte3 fc：max_h 6 位 / use_128 0 / filter 0；byte4 04：edge 0 / superres 0 / cdef 0 / restoration 0 / high 0 / mono 1 / desc 0 / range 0；
  //  byte5 40：film 0 / trailing 1（单色不读 csp、不读 sep）。av1_1 首版把末字节写成 0x20（trailing 落在 bit 42），当时不核收尾才「过」；
  //  av1_2 ③ 按 obu_size 核后抓出 → 改夹具（先改 0x08 仍错一版，logs/14 → 0x40）
  //（更早首版先写 0x02 再写 0x01 都把 mono 位排错 → 与 av1C 单色不符 / Truncated，logs/14、15）
  let mono = av1w_some(av1_parse_config(avc_hex("81001c000a0618157ffc0440")))
  assert_eq((mono.chroma, mono.bit_depth, mono.full_range), (0, 8, Some(false)))
  let ms = av1w_seq_of(av1_seq_from_obus(avc_hex("0a0618157ffc0440")))
  assert_eq(
    (ms.profile, ms.level_idx, ms.mono, ms.ss_x, ms.ss_y, ms.chroma_pos),
    (0, 0, true, true, true, 0),
  )
}

///|
test "av1_1 造数器：timing / uvlc / decoder model / 多 operating point（tier 条件位）/ delay 条件位 / frame_id / 12 位 profile 2 子采样——解析与交叉核" {
  // timing + equal_interval(uvlc 3 个前导零) + decoder model + 2 个 operating point（op1 level 9 → 读 tier）
  let s = av1w_default()
  s.timing = true
  s.equal_interval = true
  s.uvlc_zeros = 3
  s.decoder_model = true
  s.levels = [0, 9]
  s.delay_present = [true, false]
  s.delay_minus1 = [2, 0]
  s.frame_id = true
  s.order_hint = false
  let cp = av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 0, obus=av1w_obu(1, av1w_seq(s)))
  let info = av1w_some(av1_parse_config(cp))
  assert_eq((info.chroma, info.bit_depth), (1, 8))
  // level 与 av1C 不符（av1C 写 1）→ None
  assert_true(
    av1_parse_config(
      av1w_av1c(0, 1, 0, 0, 0, 0, 1, 1, 0, obus=av1w_obu(1, av1w_seq(s))),
    )
    is None,
  )
  // profile 2 12 位 4:2:0 / 4:4:4 / 4:2:2：序列头里读 ss_x / ss_y；av1C 必须一致
  let p2 = av1w_default()
  p2.profile = 2
  p2.high = true
  p2.twelve = true
  p2.ss_x = false
  p2.ss_y = false
  let i444 = av1w_some(
    av1_parse_config(
      av1w_av1c(2, 0, 0, 1, 1, 0, 0, 0, 0, obus=av1w_obu(1, av1w_seq(p2))),
    ),
  )
  assert_eq((i444.chroma, i444.bit_depth), (3, 12))
  assert_true(
    av1_parse_config(
      av1w_av1c(2, 0, 0, 1, 1, 0, 1, 1, 0, obus=av1w_obu(1, av1w_seq(p2))),
    )
    is None,
  )
  // 造数器与解析器同一张表不算证据：位串以手算的 8bit 真字节为锚（上一条），这里只核分支能走通
  let p2seq = av1w_seq_of(av1_seq_from_obus(av1w_obu(1, av1w_seq(p2))))
  assert_eq(
    (p2seq.bit_depth, p2seq.ss_x, p2seq.ss_y, p2seq.chroma_pos),
    (12, false, false, -1),
  )
}

///|
test "av1_1 OBU 走法：重复序列头 / 不在首位 / has_size=0 / forbidden / 序列头带 extension / leb128 续位 → 冲突；非最短 leb128 合法；截断" {
  let seq = av1w_obu(1, av1w_seq(av1w_default()))
  let cfg = av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 0)
  assert_true(av1_seq_from_obus(seq) is Av1SeqFound(_))
  assert_true(av1_seq_from_obus(seq + seq) is Av1SeqConflict)
  assert_true(av1_seq_from_obus(av1w_obu(2, b"") + seq) is Av1SeqConflict)
  assert_true(av1_seq_from_obus(Bytes::from_array([b'\x08'])) is Av1SeqConflict) // has_size=0
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x8A', b'\x0B'])) is Av1SeqConflict,
  ) // forbidden
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x0C', b'\x0B'])) is Av1SeqConflict,
  ) // ext=1 的序列头
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x0A', b'\x8B', b'\x0B']))
    is Av1SeqTruncated,
  ) // leb128 续位后没字节
  // 非最短 leb128：0x8B 0x00 = 11
  let long = Bytes::from_array([b'\x0A', b'\x8B', b'\x00']) +
    av1w_seq(av1w_default())
  assert_true(av1_seq_from_obus(long) is Av1SeqFound(_))
  // 截断：头 / 尺寸 / payload
  assert_true(av1_seq_from_obus(seq[:1].to_owned()) is Av1SeqTruncated)
  assert_true(av1_seq_from_obus(seq[:2].to_owned()) is Av1SeqTruncated)
  assert_true(av1_seq_from_obus(seq[:6].to_owned()) is Av1SeqTruncated)
  // 序列头本身位不够（obu_size 正好但截在 color_config 前）→ 冲突？不：位不够是 Truncated
  assert_true(av1_parse_config(cfg + seq[:6].to_owned()) is Some(_)) // 截断保留固定头
  assert_true(av1_parse_config(cfg + seq + seq) is None)
  // 只有 TD 等非序列头 OBU → Absent；空 → Absent
  assert_true(av1_seq_from_obus(av1w_obu(2, b"")) is Av1SeqAbsent)
  assert_true(av1_seq_from_obus(b"") is Av1SeqAbsent)
  // 真字节 17 的序列头后面接别的 OBU（metadata 0x2A）→ 仍 Found
  let tail = Bytes::from_array([b'\x2A', b'\x02', b'\x00', b'\x01'])
  assert_true(av1_seq_from_obus(seq + tail) is Av1SeqFound(_))
}

///|
test "av1_1 配置头与序列头冲突不猜：profile / level / tier / 位深 / 单色 / 子采样 / 采样位置任一不符 → None；固定头单独不合法但有序列头能证 → 采信" {
  let seq = av1w_obu(1, av1w_seq(av1w_default()))
  assert_true(
    av1_parse_config(av1w_av1c(1, 0, 0, 0, 0, 0, 0, 0, 0, obus=seq)) is None,
  ) // profile
  assert_true(
    av1_parse_config(av1w_av1c(0, 3, 0, 0, 0, 0, 1, 1, 0, obus=seq)) is None,
  ) // level
  assert_true(
    av1_parse_config(av1w_av1c(0, 8, 1, 0, 0, 0, 1, 1, 0, obus=seq)) is None,
  ) // tier/level 与序列头（level 0）不符
  assert_true(
    av1_parse_config(av1w_av1c(0, 0, 0, 1, 0, 0, 1, 1, 0, obus=seq)) is None,
  ) // 位深
  assert_true(
    av1_parse_config(av1w_av1c(0, 0, 0, 0, 0, 1, 1, 1, 0, obus=seq)) is None,
  ) // 单色
  assert_true(
    av1_parse_config(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 0, 0, obus=seq)) is None,
  ) // 子采样
  assert_true(
    av1_parse_config(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 1, obus=seq)) is None,
  ) // 采样位置（序列头 0）
  assert_true(
    av1_parse_config(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 0, b3=0x20, obus=seq))
    is None,
  ) // 第 4 字节保留位
  assert_true(
    av1_parse_config(av1w_av1c(7, 0, 0, 0, 0, 0, 1, 1, 0, obus=seq)) is None,
  ) // 保留 profile
}

///|
test "av1_1 固定头单独合法组合（没有序列头）：profile 2 high=0 → 8、12 位 420/444、profile 2 单色；单色 ss/pos、tier/level、twelve 位" {
  let f = fn(cp) {
    match av1_parse_config(cp) {
      Some(i) => Some((i.chroma, i.bit_depth, i.full_range))
      None => None
    }
  }
  assert_eq(f(av1w_av1c(2, 0, 0, 0, 0, 0, 1, 0, 0)), Some((2, 8, None)))
  assert_eq(f(av1w_av1c(2, 0, 0, 1, 0, 0, 1, 0, 0)), Some((2, 10, None)))
  assert_eq(f(av1w_av1c(2, 0, 0, 1, 1, 0, 1, 1, 0)), Some((1, 12, None)))
  assert_eq(f(av1w_av1c(2, 0, 0, 1, 1, 0, 0, 0, 0)), Some((3, 12, None)))
  assert_eq(f(av1w_av1c(2, 0, 0, 0, 0, 1, 1, 1, 0)), Some((0, 8, None)))
  assert_eq(f(av1w_av1c(2, 0, 0, 1, 1, 1, 1, 1, 0)), Some((0, 12, None)))
  assert_true(f(av1w_av1c(2, 0, 0, 0, 0, 0, 1, 1, 0)) is None) // 8 位 profile 2 写 4:2:0
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 0, 0, 0, 0)) is None) // profile 0 写 4:4:4（无序列头不可证）
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 1, 0, 1, 0)) is None) // 单色 ss 非 (1,1)
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 1, 1, 1, 1)) is None) // 单色 pos 非 0
  assert_true(f(av1w_av1c(1, 0, 0, 0, 0, 1, 0, 0, 0)) is None) // profile 1 单色
  assert_true(f(av1w_av1c(0, 0, 1, 0, 0, 0, 1, 1, 0)) is None) // tier=1 level 0
  assert_eq(f(av1w_av1c(0, 8, 1, 0, 0, 0, 1, 1, 0)), Some((1, 8, None))) // level 8 tier 1
  assert_true(f(av1w_av1c(0, 0, 0, 0, 1, 0, 1, 1, 0)) is None) // twelve 只在 profile 2 high=1
  assert_true(f(av1w_av1c(2, 0, 0, 0, 1, 0, 1, 0, 0)) is None)
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 3)) is None) // pos 3 保留
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 0, 0, 1, 0)) is None) // (0,1) 不存在
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 0, b3=0x1F)) is Some(_)) // delay_present=1 低 4 位任意
  assert_true(f(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 0, b3=0x10)) is Some(_))
}

///|
/// av1_2 ① 白盒：OBU 走法的判定顺序——只凭头字节就能判的冲突（重复 / 不在首位 / 序列头带 extension / forbidden / has_size=0）
/// 先于任何截断判定；已读出的序列头不被后面的截断吞掉； leb128 尺寸按 Int64 与剩余量先比再转。
test "av1_2 ①：av1_seq_from_obus——冲突先于截断、已证头不被后截断吞、Int64 先比再转" {
  let seq = av1w_obu(1, av1w_seq(av1w_default()))
  let td = av1w_obu(2, b"")
  // 已读出的头 + 后面截断 → Found（交给调用方与配置交叉核）
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2A'])) is Av1SeqFound(_),
  ) // Metadata 缺长度
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2A', b'\x04']))
    is Av1SeqFound(_),
  ) // Metadata 缺体
  // 第二条序列头（哪怕截断）/ 不在首位的序列头（哪怕截断）→ Conflict，不因截断降级
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x0A'])) is Av1SeqConflict,
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x0A', b'\x0B', b'\x00']))
    is Av1SeqConflict,
  )
  assert_true(
    av1_seq_from_obus(td + Bytes::from_array([b'\x0A', b'\x0B', b'\x00']))
    is Av1SeqConflict,
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x0C', b'\x0B']))
    is Av1SeqConflict,
  ) // 序列头带 extension
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x8A', b'\x00']))
    is Av1SeqConflict,
  ) // forbidden
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x08'])) is Av1SeqConflict,
  ) // has_size=0
  // 序列头自身截断（没有已读出的头）→ Truncated
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x0A', b'\x0B', b'\x02', b'\x00']))
    is Av1SeqTruncated,
  )
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x0A'])) is Av1SeqTruncated,
  )
  // leb128 尺寸 2^32−1、无体 → Truncated（Int64 先比再转，不回绕成负数）
  assert_true(
    av1_seq_from_obus(
      Bytes::from_array([b'\x0A', b'\xFF', b'\xFF', b'\xFF', b'\xFF', b'\x0F']),
    )
    is Av1SeqTruncated,
  )
  // leb128 续位 8 字节未结 / 第 8 字节最高位为 1 → Conflict
  assert_true(
    av1_seq_from_obus(
      Bytes::from_array([
        b'\x0A', b'\x80', b'\x80', b'\x80', b'\x80', b'\x80', b'\x80', b'\x80', b'\x80',
      ]),
    )
    is Av1SeqConflict,
  )
  // 合法的 Metadata 缺体但没头 → Truncated；空 → Absent；只有 TD → Absent
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x2A', b'\x04'])) is Av1SeqTruncated,
  )
  assert_true(av1_seq_from_obus(b"") is Av1SeqAbsent)
  assert_true(av1_seq_from_obus(td) is Av1SeqAbsent)
}

///|
/// av1_2 ② 白盒：color_config 按规范原文核——sRGB 特例强制 4:4:4，所以 profile 0（只许 420）/ profile 2 的 8、10 位（只许 422）
/// 不能走 sRGB；identity 矩阵 + 任何子采样不合规；非 420 时序列头不读采样位置，av1C 的 pos SHALL 为 0。
/// 手排字面量与造数器各出一组，互不反推。
test "av1_2 ②：sRGB 只许 profile 1 / profile 2 12 位；identity + 子采样非法；非 420 时 av1C pos 必须 0" {
  let srgb_p1 = avc_hex("0a0d22000005157ffc02f82021a004")
  let srgb_p2_10 = avc_hex("0a0d42000005157ffc02f848086801")
  let srgb_p2_12 = avc_hex("0a0d42000005157ffc02f868086801")
  let srgb_p0 = avc_hex("0a0d02000005157ffc02f81010d002")
  let ident_420 = avc_hex("0a0e02000005157ffc02f81020200040")
  let bt2020_420 = avc_hex("0a0e02000005157ffc02f81020209040")
  let p1 = av1w_seq_of(av1_seq_from_obus(srgb_p1))
  assert_eq(
    (
      p1.profile,
      p1.mono,
      p1.ss_x,
      p1.ss_y,
      p1.chroma_pos,
      p1.primaries,
      p1.transfer,
      p1.matrix,
      p1.full_range,
    ),
    (1, false, false, false, -1, 1, 13, 0, true),
  )
  let p2 = av1w_seq_of(av1_seq_from_obus(srgb_p2_12))
  assert_eq(
    (p2.profile, p2.bit_depth, p2.ss_x, p2.ss_y, p2.matrix, p2.full_range),
    (2, 12, false, false, 0, true),
  )
  assert_true(av1_seq_from_obus(srgb_p0) is Av1SeqConflict)
  assert_true(av1_seq_from_obus(srgb_p2_10) is Av1SeqConflict)
  assert_true(av1_seq_from_obus(ident_420) is Av1SeqConflict)
  let bt = av1w_seq_of(av1_seq_from_obus(bt2020_420))
  assert_eq(
    (bt.matrix, bt.ss_x, bt.ss_y, bt.chroma_pos, bt.full_range),
    (9, true, true, 0, false),
  )
  // 造数器独立一组
  let g = av1w_default()
  g.color_desc = true // 首版漏了这行：不写描述则 matrix 缺省 2，头合法 → Found（logs/14）
  g.primaries = 2
  g.transfer = 2
  g.matrix = 0
  assert_true(av1_seq_from_obus(av1w_obu(1, av1w_seq(g))) is Av1SeqConflict)
  let g1 = av1w_default()
  g1.profile = 1
  g1.color_desc = true
  g1.primaries = 1
  g1.transfer = 13
  g1.matrix = 0
  let g1s = av1w_seq_of(av1_seq_from_obus(av1w_obu(1, av1w_seq(g1))))
  assert_eq(
    (g1s.profile, g1s.ss_x, g1s.matrix, g1s.full_range),
    (1, false, 0, true),
  )
  // 固定头与头交叉核 / 固定头单独：非 420 时 pos≠0 → None；420 时 pos 1 / 2 合法
  let ok = av1w_some(
    av1_parse_config(av1w_av1c(1, 0, 0, 0, 0, 0, 0, 0, 0, obus=srgb_p1)),
  )
  assert_eq(
    (ok.chroma, ok.bit_depth, ok.primaries, ok.full_range),
    (3, 8, 1, Some(true)),
  )
  assert_true(
    av1_parse_config(av1w_av1c(1, 0, 0, 0, 0, 0, 0, 0, 1, obus=srgb_p1)) is None,
  )
  assert_true(av1_parse_config(av1w_av1c(1, 0, 0, 0, 0, 0, 0, 0, 1)) is None)
  assert_true(av1_parse_config(av1w_av1c(2, 0, 0, 1, 1, 0, 0, 0, 2)) is None)
  assert_true(av1_parse_config(av1w_av1c(2, 0, 0, 0, 0, 0, 1, 0, 1)) is None)
  let c1 = av1w_some(av1_parse_config(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 1)))
  assert_eq((c1.chroma, c1.bit_depth), (1, 8))
  let c2 = av1w_some(av1_parse_config(av1w_av1c(0, 0, 0, 0, 0, 0, 1, 1, 2)))
  assert_eq((c2.chroma, c2.bit_depth), (1, 8))
}

///|
/// av1_2 ③ 白盒：trailing bits 按 obu_size 边界核。真 4 件 / 旧手算字面量 / 造数器默认值都带合法收尾（必须仍成立）；
/// 单点翻转（缺 1 / 后续置 1）、恰好填满（nbBits = 0）、补非零 → 序列头语义非法 → Conflict；补零 → 合法。
/// 造数器只在「恰好填满」这一例用（frame_id 加 7 + 1 位把 film 顶到字节末位），其余都是独立手排或真字节。
test "av1_2 ③：trailing bits——真头 / 手算 / 造数器合法；缺 1 / 后续 1 / nbBits=0 / 补非零 → Conflict；补零 → Found" {
  let real8 = av1w_real8()[4:].to_owned() // 0a 0b + 11 字节
  let real10 = av1w_real10()[4:].to_owned()
  let realpc = av1w_real_pc()[4:].to_owned()
  assert_true(av1_seq_from_obus(real8) is Av1SeqFound(_))
  assert_true(av1_seq_from_obus(real10) is Av1SeqFound(_))
  assert_true(av1_seq_from_obus(realpc) is Av1SeqFound(_))
  assert_true(
    av1_seq_from_obus(av1w_obu(1, av1w_seq(av1w_default()))) is Av1SeqFound(_),
  )
  assert_true(
    av1_seq_from_obus(avc_hex("0a0e02000005157ffc02f81010101440"))
    is Av1SeqFound(_),
  )
  assert_true(
    av1_seq_from_obus(avc_hex("0a0d22000005157ffc02f82021a004"))
    is Av1SeqFound(_),
  )
  assert_true(av1_seq_from_obus(avc_hex("0a0618157ffc0440")) is Av1SeqFound(_))
  // 单点翻转（真 av1_8bit 末字节 0x40）
  let flip = fn(last : Int32) {
    let b = real8.to_array()
    b[12] = last.to_byte()
    av1_seq_from_obus(Bytes::from_array(b))
  }
  assert_true(flip(0x00) is Av1SeqConflict)
  assert_true(flip(0x41) is Av1SeqConflict)
  assert_true(flip(0x60) is Av1SeqConflict)
  assert_true(flip(0x44) is Av1SeqConflict)
  assert_true(flip(0xC0) is Av1SeqFound(_)) // film_grain=1 + trailing 1（合法）
  // 补零（obu_size +1，尾全 0）→ 合法；补非零 → Conflict
  assert_true(
    av1_seq_from_obus(avc_hex("0a0c02000005157ffc02f8004000")) is Av1SeqFound(_),
  )
  assert_true(
    av1_seq_from_obus(avc_hex("0a0c02000005157ffc02f8004001")) is Av1SeqConflict,
  )
  // 恰好填满（nbBits = 0）：造数器（非 reduced，max_w 默认 6 位）开 frame_id（+8 位）、关 order_hint（−5）、关 delay_present（−4）、max_w 宽 7 位（+1），
  // 实测 film 落 bit 79、trailing 1 落第 11 字节 0x80；截掉第 11 字节并把 obu_size 改 10 → nbBits = 0 → Conflict；不截 → Found。
  // 另一组（max_w 仍 6 位）trailing 1 恰在第 10 字节末位 → nbBits = 1 → Found（最小合法收尾）。
  //（首版只开 frame_id 算成 +8 → 14 字节，logs/15 首败；二版把 width_bits 当 2 写成 3（默认 6）→ 12 字节，logs/16、18；各组实测位数见临时探针，已删）
  let g = av1w_default()
  g.frame_id = true
  g.order_hint = false
  g.delay_present[0] = false
  g.width_bits = 7
  let full = av1w_obu(1, av1w_seq(g))
  assert_eq(full.length(), 13)
  assert_eq(full[12], 0x80)
  assert_true(av1_seq_from_obus(full) is Av1SeqFound(_))
  let cut = Bytes::from_array([b'\x0A', b'\x0A']) + full[2:12].to_owned()
  assert_true(av1_seq_from_obus(cut) is Av1SeqConflict)
  let g2 = av1w_default()
  g2.frame_id = true
  g2.order_hint = false
  g2.delay_present[0] = false
  let one = av1w_obu(1, av1w_seq(g2))
  assert_eq(one.length(), 12)
  assert_eq(one[11], 0x01)
  assert_true(av1_seq_from_obus(one) is Av1SeqFound(_))
}

///|
/// av1_3 白盒：①单色 + 显式 identity → Conflict（子采样置 (1,1) 的单色同样受 MC_IDENTITY 约束）；单色 + BT.709 ×3 → Found。
/// ②`has_size=0` 先于扩展头判定：`2C` / `2C 00` 单独或接在合法头后 → Conflict；`2E` 缺扩展字节 / 缺长度 → Truncated，
/// 头已读出时仍 Found。手排字面量与黑盒同源但不互证（黑盒走 probe，这里直接看 Av1SeqResult）。
test "av1_3：单色 identity 冲突 / 单色 BT.709 成立；has_size=0 先于扩展头" {
  // ①
  assert_true(
    av1_seq_from_obus(avc_hex("0a0918157ffc06021a0040")) is Av1SeqConflict,
  )
  let m709 = av1w_seq_of(av1_seq_from_obus(avc_hex("0a0918157ffc06021a0240")))
  assert_eq(
    (
      m709.mono,
      m709.bit_depth,
      m709.ss_x,
      m709.ss_y,
      m709.primaries,
      m709.transfer,
      m709.matrix,
      m709.full_range,
    ),
    (true, 8, true, true, 1, 13, 1, false),
  )
  assert_true(
    av1_parse_config(avc_hex("81001c000a0918157ffc06021a0040")) is None,
  )
  let ok = av1w_some(
    av1_parse_config(avc_hex("81001c000a0918157ffc06021a0240")),
  )
  assert_eq((ok.chroma, ok.bit_depth, ok.primaries, ok.matrix), (0, 8, 1, 1))
  // ②
  let seq = av1w_obu(1, av1w_seq(av1w_default()))
  assert_true(av1_seq_from_obus(Bytes::from_array([b'\x2C'])) is Av1SeqConflict)
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x2C', b'\x00'])) is Av1SeqConflict,
  )
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x2E'])) is Av1SeqTruncated,
  )
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x2E', b'\x00'])) is Av1SeqTruncated,
  )
  assert_true(
    av1_seq_from_obus(Bytes::from_array([b'\x2E', b'\x00', b'\x00']))
    is Av1SeqAbsent,
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2C'])) is Av1SeqConflict,
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2C', b'\x00']))
    is Av1SeqConflict,
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2E'])) is Av1SeqFound(_),
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2E', b'\x00']))
    is Av1SeqFound(_),
  )
  assert_true(
    av1_seq_from_obus(seq + Bytes::from_array([b'\x2E', b'\x00', b'\x00']))
    is Av1SeqFound(_),
  )
}
