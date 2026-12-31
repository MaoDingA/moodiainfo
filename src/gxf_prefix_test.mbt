///|
// gxf_prefix_test（黑盒；独立新测，自带助手，不复用 gxf_test / gxf_boundary_test）。
// 只修 GXF 首包识别与后继包误判；依据 ST 360:2009 原文：
// §5.1 包长为 4 的倍数、流以 map 开头、须含 UMF；§6 Table 2 包头与「Receivers shall ignore packets with these packet types」；
// §7.1.2「The size of all payload components shall be less than or equal to the map packet payload length」；
// §7.1.2.2 / §7.1.3 两段 16 位大端长度不含自身。手推：头 16 + preamble 2 + 两个段长 4 = 22，对齐后声明最少 24。
// 反证分组：越段但下一头合法、恰满差 1、段长跨窗、后继包 0..6 与完整 16 字节含坏头、未知版本、真短文件与读窗、map + EOS 非完整流。

///|
/// 16 字节包头：类型 ty、长度 len（含头，32 位 BE）、保留 00、尾 E1 E2。
fn gp_hdr(ty : Int32, len : Int32) -> Bytes {
  let a : Array[Byte] = [
    0,
    0,
    0,
    0,
    1,
    ty.to_byte(),
    ((len >> 24) & 0xFF).to_byte(),
    ((len >> 16) & 0xFF).to_byte(),
    ((len >> 8) & 0xFF).to_byte(),
    (len & 0xFF).to_byte(),
    0,
    0,
    0,
    0,
    b'\xE1',
    b'\xE2',
  ]
  Bytes::from_array(a)
}

///|
/// EOS 包：只有头，长 16。
fn gp_eos() -> Bytes {
  gp_hdr(0xFB, 16)
}

///|
/// 两个字节的 16 位大端长度。
fn gp_len2(n : Int32) -> Bytes {
  Bytes::from_array([((n >> 8) & 0xFF).to_byte(), (n & 0xFF).to_byte()])
}

///|
/// map 包原样拼（不补填充、不截）：头（声明 len）+ preamble E0 FF + [材料段长 m_len][m_bytes] + [轨段长 t_len][t_bytes]。
fn gp_map_raw(
  len : Int32,
  m_len : Int32,
  m_bytes : Bytes,
  t_len : Int32,
  t_bytes : Bytes,
) -> Bytes {
  gp_hdr(0xBC, len) +
  b"\xE0\xFF" +
  gp_len2(m_len) +
  m_bytes +
  gp_len2(t_len) +
  t_bytes
}

///|
/// 合规最小 map（材料段 0 / 轨段 0 / 声明 24）：头 16 + E0 FF（16 / 17）+ 00 00（18 / 19）+ 00 00（20 / 21）+ 填充 00 00（22 / 23）。
fn gp_map24_empty() -> Bytes {
  gp_hdr(0xBC, 24) + b"\xE0\xFF\x00\x00\x00\x00\x00\x00"
}

///|
fn gp_pre(b : Bytes, k : Int32) -> Bytes {
  b[0:k].to_owned()
}

///|
fn gp_sniff(b : Bytes) -> @moodiainfo.Container {
  @moodiainfo.sniff(b)
}

///|
test "前缀① 越段但下一头合法：声明 24、材料段 0、轨段 3（22 + 3 = 25 越包 1 字节），24 处摆合法 EOS 头 → Unknown；恰满（轨段 2 → 24）→ Gxf；差 1 的另一侧：声明 23 / 22（非 4 的倍数）→ Unknown" {
  let over = gp_map_raw(24, 0, b"", 3, b"\x11\x22\x33") + gp_eos()
  assert_eq(
    over.length(),
    41,
    msg="16 + 2 + 2 + 2 + 3 = 25 越出 1 字节，再接 EOS 16",
  )
  assert_eq(
    gp_sniff(over),
    @moodiainfo.Container::Unknown,
    msg="越段在先，24 处的合法 EOS 头不能掩盖",
  )
  // 轨段声明 3 但只给 2 字节再接 EOS：仍越包（按声明判，不按实给字节）
  let over2 = gp_map_raw(24, 0, b"", 3, b"\x11\x22") + gp_eos()
  assert_eq(
    gp_sniff(over2),
    @moodiainfo.Container::Unknown,
    msg="声明 3 越包，实给多少不改变判定",
  )
  let exact = gp_map_raw(24, 0, b"", 2, b"\x11\x22") + gp_eos()
  assert_eq(exact.length(), 40, msg="22 + 2 = 24 恰满")
  assert_eq(
    gp_sniff(exact),
    @moodiainfo.Container::Gxf,
    msg="恰满 → 下一包 EOS 在 24 合法",
  )
  assert_eq(
    gp_sniff(gp_hdr(0xBC, 23) + b"\xE0\xFF\x00\x00\x00\x00"),
    @moodiainfo.Container::Unknown,
    msg="声明 23 非 4 的倍数",
  )
  assert_eq(
    gp_sniff(gp_hdr(0xBC, 22) + b"\xE0\xFF\x00\x00\x00\x00"),
    @moodiainfo.Container::Unknown,
    msg="声明 22 非 4 的倍数",
  )
  // 材料段越包：声明 24、材料段 3（22 + 3 = 25 > 24）→ 轨段长度字段已在包外
  let mover = gp_hdr(0xBC, 24) +
    b"\xE0\xFF" +
    gp_len2(3) +
    b"\x11\x22\x33\x00\x00" +
    gp_eos()
  assert_eq(
    gp_sniff(mover),
    @moodiainfo.Container::Unknown,
    msg="材料段越包",
  )
}

///|
test "前缀② 段长跨窗：声明 0x7FFFFFFC（远超读窗）+ 两个段长 0 → 只是包尾超窗、不是已证坏文件 → Gxf；声明 100000、材料段 600 → 22 字节里看不到轨段长度（在 620 / 621）→ 两长度未齐、不认；给到 622 字节（轨段长 0 可见）→ Gxf" {
  let far = gp_hdr(0xBC, 0x7FFFFFFC) + b"\xE0\xFF\x00\x00\x00\x00"
  assert_eq(far.length(), 22)
  assert_eq(
    gp_sniff(far),
    @moodiainfo.Container::Gxf,
    msg="包尾在读窗外照认",
  )
  let wide = gp_hdr(0xBC, 100000) + b"\xE0\xFF" + gp_len2(600)
  assert_eq(wide.length(), 20)
  assert_eq(
    gp_sniff(wide),
    @moodiainfo.Container::Unknown,
    msg="材料段长度 600：轨段长度字段在 620 / 621，22 字节内不可见",
  )
  let wide22 = gp_hdr(0xBC, 100000) + b"\xE0\xFF" + gp_len2(600) + b"\x11\x22"
  assert_eq(wide22.length(), 22)
  assert_eq(
    gp_sniff(wide22),
    @moodiainfo.Container::Unknown,
    msg="22 字节：材料数据刚开头，轨段长度仍不可见",
  )
  let wide622 = gp_hdr(0xBC, 100000) +
    b"\xE0\xFF" +
    gp_len2(600) +
    Bytes::make(600, b'\x11') +
    gp_len2(0)
  assert_eq(wide622.length(), 622)
  assert_eq(
    gp_sniff(wide622),
    @moodiainfo.Container::Gxf,
    msg="622 字节：两长度齐、22 + 600 + 0 = 622 ≤ 100000",
  )
  let wide623 = wide622 + gp_len2(1) + b"\x22"
  assert_eq(
    gp_sniff(wide623),
    @moodiainfo.Container::Gxf,
    msg="轨段 1：22 + 600 + 1 = 623 ≤ 100000",
  )
}

///|
test "前缀③ 后继包 0..6 字节与完整 16 字节：坏 leader 的包只见 0..5 字节 → 认（无法核）；恰 6 字节 → 坏 leader 不认；完整 16 字节可见时保留字节非 0 / 长度 < 16 / 长度非 4 倍数 / 尾标损坏 → 不认（损坏的包头不是完整有效的包）；7..15 字节行为同 6（不核保留 / 长度 / 尾标）" {
  let m = gp_map24_empty()
  let bad_leader = b"\x00\x00\x00\x00\x02\xFB\x00\x00\x00\x10\x00\x00\x00\x00\xE1\xE2"
  for k in 0..<=5 {
    assert_eq(
      gp_sniff(m + gp_pre(bad_leader, k)),
      @moodiainfo.Container::Gxf,
      msg="坏 leader 包只见 " + k.to_string() + " 字节",
    )
  }
  assert_eq(
    gp_sniff(m + gp_pre(bad_leader, 6)),
    @moodiainfo.Container::Unknown,
    msg="6 字节：leader 可核",
  )
  // 完整 16 字节：保留字节非 0
  let res = gp_eos().to_array()
  res[10] = b'\x01'
  assert_eq(
    gp_sniff(m + Bytes::from_array(res)),
    @moodiainfo.Container::Unknown,
    msg="后继包保留字节非 0",
  )
  // 完整 16 字节：长度 15（< 16）
  assert_eq(
    gp_sniff(m + gp_hdr(0xFB, 15)),
    @moodiainfo.Container::Unknown,
    msg="后继包长度 15 < 16",
  )
  // 完整 16 字节：长度 18（非 4 的倍数）
  assert_eq(
    gp_sniff(m + gp_hdr(0xFB, 18)),
    @moodiainfo.Container::Unknown,
    msg="后继包长度 18 非 4 的倍数",
  )
  // 完整 16 字节：尾标损坏
  let tr = gp_eos().to_array()
  tr[14] = b'\x00'
  assert_eq(
    gp_sniff(m + Bytes::from_array(tr)),
    @moodiainfo.Container::Unknown,
    msg="后继包尾标损坏",
  )
  // 完整 16 字节：合法 EOS / 保留包 FA / 媒体包 BF 长 65568 → 认
  assert_eq(gp_sniff(m + gp_eos()), @moodiainfo.Container::Gxf)
  assert_eq(
    gp_sniff(m + gp_hdr(0xFA, 16)),
    @moodiainfo.Container::Gxf,
    msg="保留包完整头合法 → 忽略",
  )
  assert_eq(gp_sniff(m + gp_hdr(0xBF, 65568)), @moodiainfo.Container::Gxf)
  // 7..15 字节：保留字节 / 长度 / 尾标损坏的包只见 7..15 字节 → 不核，同 6（认）
  let damaged = gp_hdr(0xFB, 18).to_array()
  damaged[10] = b'\x7F'
  damaged[14] = b'\x00'
  for k in 7..<=15 {
    assert_eq(
      gp_sniff(m + gp_pre(Bytes::from_array(damaged), k)),
      @moodiainfo.Container::Gxf,
      msg="损坏包只见 " +
        k.to_string() +
        " 字节：只核 leader + 类型",
    )
  }
  assert_eq(
    gp_sniff(m + Bytes::from_array(damaged)),
    @moodiainfo.Container::Unknown,
    msg="同一损坏包给满 16 字节 → 不认",
  )
}

///|
test "前缀④ 未知版本单列：preamble 低 5 位 = 1 / 30 / 31（E1 / FE / FF，段长已齐）→ 本标准只描述版本 0，记录为照认；高 3 位非全 1 → Unknown；首包不是 map（BF / FA 在前）→ Unknown" {
  for pre in [b"\xE1\xFF", b"\xFE\xFF", b"\xFF\xFF"] {
    let v = gp_hdr(0xBC, 24) + pre + b"\x00\x00\x00\x00\x00\x00"
    assert_eq(v.length(), 24)
    assert_eq(
      gp_sniff(v),
      @moodiainfo.Container::Gxf,
      msg="版本位 " + pre[0].to_int().to_string() + "：照认",
    )
  }
  assert_eq(
    gp_sniff(gp_hdr(0xBC, 24) + b"\x60\xFF\x00\x00\x00\x00\x00\x00"),
    @moodiainfo.Container::Unknown,
    msg="高 3 位 011",
  )
  assert_eq(
    gp_sniff(gp_hdr(0xBC, 24) + b"\x7F\xFF\x00\x00\x00\x00\x00\x00"),
    @moodiainfo.Container::Unknown,
    msg="高 3 位 011（7F）",
  )
  for ty in [0xBF, 0xFA, 0xFC, 0xFD, 0xFB] {
    assert_eq(
      gp_sniff(gp_hdr(ty, 24) + b"\xE0\xFF\x00\x00\x00\x00\x00\x00"),
      @moodiainfo.Container::Unknown,
      msg="首包类型 " + ty.to_string(),
    )
  }
}

///|
test "前缀⑤ 真短文件与读窗：同一 22 字节（头 24 + preamble + 两个段长 0）——文件全长 22 与长文件只给 22 窗口，嗅探结果一致（Gxf）；21 字节 → Unknown；文件长可知时的尾包截断判定属 probe 接线，本层不越权" {
  let short22 = gp_map24_empty()[0:22].to_owned()
  assert_eq(short22.length(), 22)
  assert_eq(
    gp_sniff(short22),
    @moodiainfo.Container::Gxf,
    msg="22 字节文件：两个必填长度齐",
  )
  assert_eq(
    gp_sniff(gp_pre(short22, 21)),
    @moodiainfo.Container::Unknown,
    msg="21 字节：轨段长度缺",
  )
  let long = gp_map24_empty() + gp_eos() + gp_eos()
  assert_eq(
    gp_pre(long, 22),
    short22,
    msg="长文件只给 22 窗口 = 同字节",
  )
  assert_eq(
    gp_sniff(gp_pre(long, 22)),
    gp_sniff(short22),
    msg="同字节同结果",
  )
}

///|
test "前缀⑥ sniff 只认前缀：map + EOS 不是完整流（§5.1 须含 UMF），嗅探仍认前缀 Gxf——这是识别口径不是完整流判定；map + FLT + UMF + EOS 各包头合法 → Gxf；真样本布局（map 368 = 22 + 80 + 266 恰满，后接 FLT 头）→ Gxf；轨段 267 差 1 → Unknown" {
  let prefix_only = gp_map24_empty() + gp_eos()
  assert_eq(
    gp_sniff(prefix_only),
    @moodiainfo.Container::Gxf,
    msg="只认前缀：map + EOS 不含 UMF，嗅探层不判",
  )
  let full = gp_map24_empty() +
    gp_hdr(0xFC, 4024) +
    gp_hdr(0xFD, 620) +
    gp_eos()
  assert_eq(
    gp_sniff(full),
    @moodiainfo.Container::Gxf,
    msg="map + FLT + UMF + EOS",
  )
  let real = gp_hdr(0xBC, 368) +
    b"\xE0\xFF" +
    gp_len2(80) +
    Bytes::make(80, b'\x40') +
    gp_len2(266) +
    Bytes::make(266, b'\x8C') +
    gp_hdr(0xFC, 4024)
  assert_eq(real.length(), 368 + 16)
  assert_eq(
    gp_sniff(real),
    @moodiainfo.Container::Gxf,
    msg="真样本布局：22 + 80 + 266 = 368 恰满",
  )
  let real_over = gp_hdr(0xBC, 368) +
    b"\xE0\xFF" +
    gp_len2(80) +
    Bytes::make(80, b'\x40') +
    gp_len2(267) +
    Bytes::make(266, b'\x8C') +
    gp_hdr(0xFC, 4024)
  assert_eq(
    gp_sniff(real_over),
    @moodiainfo.Container::Unknown,
    msg="轨段 267：22 + 80 + 267 = 369 > 368",
  )
}
