///|
// gxf_boundary_test（黑盒；gxf_media_verify1 独立边界补测，与 gxf_test.mbt 平行、不复用其助手）。
// 依据 ST 360:2009（pub.smpte.org 公开正文，见 gxf_recognition1/验证记录/40_spec_gxf.md）手推，期望一律按原文定；
// 不改产品、不改旧测、不调期望：产品与原文不符处，失败原样保留为发现。
// · §5.1：流以 map 包开头；包长为 4 的倍数。
// · §6 Table 2：16 字节包头 = leader 00 00 00 00 01 + 类型（BC map / BF media / FB EOS / FC FLT / FD UMF）+ 32 位大端长度（含 16 字节头）
//   + 保留 00 + 尾 E1 E2；FA / FE / FF 为保留类型：「Receivers shall ignore packets with these packet types」。
// · §7.1.2：map 载荷 = preamble(2) + 材料数据段（16 位长度，不含自身）+ 轨描述段（16 位长度，不含自身），
//   「The size of all payload components shall be less than or equal to the map packet payload length」。
// · §7.1.3：轨描述段条目 = 媒体类型 + 0x80、轨号 + 0xC0、16 位值长。
// 手推：16 + 2 + 2 + 2 = 22 字节是 map 包的必要内容，对齐到 4 的倍数 → 最少 24。20 字节即便两段都空也容不下两个必填长度
// → 不能作正例（gxf_test:149 / 190 / 197 用的 20 不作依据）。本文件用 24 作类型隔离。

///|
/// 16 字节包头：类型 ty、长度 len（含头，32 位大端）、保留 00、尾 E1 E2。
fn gb_hdr(ty : Int32, len : Int32) -> Bytes {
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
fn gb_eos() -> Bytes {
  gb_hdr(0xFB, 16)
}

///|
/// 两个字节的 16 位大端长度。
fn gb_len2(n : Int32) -> Bytes {
  Bytes::from_array([((n >> 8) & 0xFF).to_byte(), (n & 0xFF).to_byte()])
}

///|
/// map 包原样拼：头（声明 len）+ preamble E0 FF + [材料段声明 m_len][m_bytes] + [轨段声明 t_len][t_bytes]；
/// 不足 len 补 0 填充，超过 len（越包）不截。调用方保证声明值与字节数一致，除非刻意越包。
fn gb_map_raw(
  len : Int32,
  m_len : Int32,
  m_bytes : Bytes,
  t_len : Int32,
  t_bytes : Bytes,
) -> Bytes {
  let body = gb_hdr(0xBC, len) +
    b"\xE0\xFF" +
    gb_len2(m_len) +
    m_bytes +
    gb_len2(t_len) +
    t_bytes
  if body.length() < len {
    body + Bytes::make(len - body.length(), b'\x00')
  } else {
    body
  }
}

///|
/// 合规 map：材料段 = 一条 tag 40 / len 00（媒体文件名空串）→ 2 字节；轨描述段 = 0 字节；16 + 2 + 2 + 2 + 2 = 24，恰满无填充。
fn gb_map24() -> Bytes {
  gb_map_raw(24, 2, b"\x40\x00", 0, b"")
}

///|
/// 合规 map 的另一形态：材料段 2（40 00）+ 轨描述段一条（媒体类型 12 + 0x80 = 8C、轨 0 + 0xC0 = C00、值长 0 = 4 字节）
/// → 16 + 2 + 2 + 2 + (2 + 4) = 28，恰满无填充（一条轨条目至少 4 字节，24 装不下）。
fn gb_map28_track() -> Bytes {
  gb_map_raw(28, 2, b"\x40\x00", 4, b"\x8C\xC0\x00\x00")
}

///|
/// 前缀。
fn gb_pre(b : Bytes, k : Int32) -> Bytes {
  b[0:k].to_owned()
}

///|
fn gb_sniff(b : Bytes) -> @moodiainfo.Container {
  @moodiainfo.sniff(b)
}

///|
test "边界① 20 字节 map 不是合规首包（必要内容 22 → 对齐最少 24）：声明 20（20 字节）/ 声明 20 却摆了两个长度（22 字节，长度在包外）/ 声明 20 后紧跟 EOS —— 都不该认" {
  // 声明 20，只见头 16 + preamble 2 = 18 字节（没有两个必填长度）
  let m20 = gb_hdr(0xBC, 20) + b"\xE0\xFF"
  assert_eq(m20.length(), 18)
  assert_eq(
    gb_sniff(m20),
    @moodiainfo.Container::Unknown,
    msg="声明 20：容不下两个必填长度",
  )
  let m20x = m20 + b"\x00\x00\x00\x00"
  assert_eq(
    gb_sniff(m20x),
    @moodiainfo.Container::Unknown,
    msg="声明 20：两个长度落在包外",
  )
  assert_eq(
    gb_sniff(m20 + gb_eos()),
    @moodiainfo.Container::Unknown,
    msg="声明 20 后接 EOS：首包本身不合规，不能当正例（gxf_test:149 的形态）",
  )
}

///|
test "边界② 恰满与填充：24 恰满（材料 2 + 轨段 0）→ 认；28 恰满（材料 2 + 轨段一条 4 字节）→ 认；28 带填充（两段皆空，补 6）→ 认" {
  assert_eq(gb_map24().length(), 24)
  assert_eq(gb_sniff(gb_map24()), @moodiainfo.Container::Gxf)
  assert_eq(gb_map28_track().length(), 28)
  assert_eq(gb_sniff(gb_map28_track() + gb_eos()), @moodiainfo.Container::Gxf)
  let padded28 = gb_map_raw(28, 0, b"", 0, b"")
  assert_eq(padded28.length(), 28)
  assert_eq(gb_sniff(padded28 + gb_eos()), @moodiainfo.Container::Gxf)
}

///|
test "边界③ 段越包：声明 24 但材料段声明 10（2+2+10+2 已 26 > 24）/ 轨段声明 10 → §7.1.2 分量之和不得超过载荷，不该认" {
  let over_m = gb_map_raw(24, 10, Bytes::make(10, b'\x11'), 0, b"")
  assert_eq(over_m.length(), 32, msg="实际 32 > 声明 24")
  assert_eq(
    gb_sniff(over_m),
    @moodiainfo.Container::Unknown,
    msg="材料段越包",
  )
  let over_t = gb_map_raw(24, 0, b"", 10, Bytes::make(10, b'\x22'))
  assert_eq(over_t.length(), 32)
  assert_eq(
    gb_sniff(over_t),
    @moodiainfo.Container::Unknown,
    msg="轨段越包",
  )
}

///|
test "边界④ 段越界但后包貌似合法：声明 24、材料段声明 10（越包），24 处摆合法 EOS 头 → 仍不该认（分量越界在先）" {
  // 头 16 + preamble 2 + 材料长 2 = 20；材料段声明 10 → 轨段长应 @30；24 处放 EOS 头，看起来像下一包
  let b = gb_hdr(0xBC, 24) +
    b"\xE0\xFF" +
    gb_len2(10) +
    Bytes::make(4, b'\x11') +
    gb_eos()
  assert_eq(b.length(), 40)
  assert_eq(
    gb_sniff(b),
    @moodiainfo.Container::Unknown,
    msg="越包不能被 24 处的合法 EOS 头掩盖",
  )
}

///|
test "边界⑤ 已知短文件 vs 仅窗口短：同一 22 字节（头 24 + preamble + 两个长度 0）——文件全长 22 与长文件只给 22 窗口，结果一致；两长度可见、下一包不可见 → 认" {
  let full = gb_map_raw(24, 0, b"", 0, b"") + gb_eos()
  let win22 = gb_pre(full, 22)
  let short22 = gb_hdr(0xBC, 24) + b"\xE0\xFF\x00\x00\x00\x00"
  assert_eq(short22.length(), 22)
  assert_eq(win22, short22, msg="窗口 22 与短文件 22 字节相同")
  assert_eq(
    gb_sniff(short22),
    @moodiainfo.Container::Gxf,
    msg="短文件 22：两个必填长度可见",
  )
  assert_eq(
    gb_sniff(win22),
    gb_sniff(short22),
    msg="同字节同结果，嗅探分不出文件短与窗口短",
  )
}

///|
test "边界⑥ 首包只见 18 / 19 / 20 / 21 字节：preamble 可见但两个必填 16 位长度不全 → 不该认；gb_map24 的材料段长 2（18 / 19 = 00 02、20 / 21 = 40 00）把轨段长度推到 22 / 23 → 22 / 23 仍不见轨段长、不认，24 才认；材料段长 0、轨段长 0、声明 24 的独立固定字节（18–21 = 00 00 00 00）→ 21 不认、22 即认（裁定口径：原「22 两长度齐」与自身夹具矛盾，只改本条）" {
  // 样本 A：gb_map24 = 头 16 + preamble E0 FF（16 / 17）+ 材料段长 00 02（18 / 19）+ 材料数据 40 00（20 / 21）+ 轨段长 00 00（22 / 23）
  let m24 = gb_map24()
  assert_eq(gb_pre(m24, 18).length(), 18)
  assert_eq(
    gb_sniff(gb_pre(m24, 18)),
    @moodiainfo.Container::Unknown,
    msg="18：只有 preamble",
  )
  assert_eq(gb_sniff(gb_pre(m24, 19)), @moodiainfo.Container::Unknown, msg="19")
  assert_eq(gb_sniff(gb_pre(m24, 20)), @moodiainfo.Container::Unknown, msg="20")
  assert_eq(
    gb_sniff(gb_pre(m24, 21)),
    @moodiainfo.Container::Unknown,
    msg="21：材料段长度刚齐、轨段长度缺",
  )
  assert_eq(
    gb_sniff(gb_pre(m24, 22)),
    @moodiainfo.Container::Unknown,
    msg="22：材料数据 40 00 刚齐，轨段长度在 22 / 23 还不见",
  )
  assert_eq(
    gb_sniff(gb_pre(m24, 23)),
    @moodiainfo.Container::Unknown,
    msg="23：轨段长度只见一字节",
  )
  assert_eq(
    gb_sniff(gb_pre(m24, 24)),
    @moodiainfo.Container::Gxf,
    msg="24：两长度齐，22 + 2 + 0 = 24 恰满",
  )
  // 样本 B：独立固定字节 = 头 16（声明 24）+ preamble E0 FF（16 / 17）+ 材料段长 00 00（18 / 19）+ 轨段长 00 00（20 / 21）+ 填充 00 00（22 / 23）
  let m24_empty = gb_hdr(0xBC, 24) + b"\xE0\xFF\x00\x00\x00\x00\x00\x00"
  assert_eq(m24_empty.length(), 24)
  assert_eq(
    gb_sniff(gb_pre(m24_empty, 21)),
    @moodiainfo.Container::Unknown,
    msg="样本 B 21：轨段长度缺",
  )
  assert_eq(
    gb_sniff(gb_pre(m24_empty, 22)),
    @moodiainfo.Container::Gxf,
    msg="样本 B 22：两长度齐，22 + 0 + 0 = 22 ≤ 24",
  )
  assert_eq(gb_sniff(m24_empty), @moodiainfo.Container::Gxf, msg="样本 B 24")
}

///|
test "边界⑦ 下一包只见 0..5 字节（总可见 24..29）：无法核下一包头 → 认（不构成反证）；恰见 6 字节（30）：leader + 类型可核 → 有效类型认、保留类型按 §6 应忽略也认、未定义类型不认；7..15 字节与完整 16 字节行为同 6" {
  let m24 = gb_map24()
  for k in 0..<=5 {
    assert_eq(
      gb_sniff(m24 + gb_pre(gb_eos(), k)),
      @moodiainfo.Container::Gxf,
      msg="下一包只见 \{k} 字节",
    )
  }
  // 恰 6 字节：leader 00 00 00 00 01 + 类型
  for ty in [0xBF, 0xFC, 0xFD, 0xBC, 0xFB] {
    assert_eq(
      gb_sniff(m24 + gb_pre(gb_hdr(ty, 16), 6)),
      @moodiainfo.Container::Gxf,
      msg="6 字节可见，有效类型 \{ty}",
    )
  }
  for ty in [0xFA, 0xFE, 0xFF] {
    assert_eq(
      gb_sniff(m24 + gb_pre(gb_hdr(ty, 16), 6)),
      @moodiainfo.Container::Gxf,
      msg="6 字节可见，保留类型 \{ty} 应被忽略（§6）",
    )
  }
  assert_eq(
    gb_sniff(m24 + gb_pre(gb_hdr(0x50, 16), 6)),
    @moodiainfo.Container::Unknown,
    msg="6 字节可见，未定义类型 50",
  )
  // 7..15 字节：有效类型认、保留类型应忽略、坏 leader 不认
  for k in 7..<=15 {
    assert_eq(
      gb_sniff(m24 + gb_pre(gb_eos(), k)),
      @moodiainfo.Container::Gxf,
      msg="下一包见 \{k} 字节，EOS",
    )
    assert_eq(
      gb_sniff(m24 + gb_pre(gb_hdr(0xFA, 16), k)),
      @moodiainfo.Container::Gxf,
      msg="下一包见 \{k} 字节，保留 FA 应忽略",
    )
    assert_eq(
      gb_sniff(
        m24 +
        gb_pre(
          b"\x00\x00\x00\x00\x02\xFB\x00\x00\x00\x10\x00\x00\x00\x00\xE1\xE2", k,
        ),
      ),
      @moodiainfo.Container::Unknown,
      msg="下一包见 \{k} 字节，坏 leader",
    )
  }
  // 完整 16 字节：同上三类
  assert_eq(gb_sniff(m24 + gb_eos()), @moodiainfo.Container::Gxf)
  assert_eq(
    gb_sniff(m24 + gb_hdr(0xFA, 16)),
    @moodiainfo.Container::Gxf,
    msg="完整保留包 FA：应忽略",
  )
  assert_eq(
    gb_sniff(
      m24 + b"\x00\x00\x00\x00\x02\xFB\x00\x00\x00\x10\x00\x00\x00\x00\xE1\xE2",
    ),
    @moodiainfo.Container::Unknown,
    msg="完整坏 leader",
  )
}

///|
test "边界⑧ 保留包是否误杀：同一合规首包（24）+ 保留类型包（FA / FE / FF，各 16 字节头）+ 正常 EOS → §6「接收器应忽略」→ 仍认；对照：首包不是 map（BF 在前、BC 在后）→ 不认；第二包坏 leader → 不认" {
  for ty in [0xFA, 0xFE, 0xFF] {
    assert_eq(
      gb_sniff(gb_map24() + gb_hdr(ty, 16) + gb_eos()),
      @moodiainfo.Container::Gxf,
      msg="保留包 \{ty} 应被忽略，不杀流",
    )
  }
  // 对照 1：首包不是 map
  assert_eq(
    gb_sniff(gb_hdr(0xBF, 16) + gb_map24() + gb_eos()),
    @moodiainfo.Container::Unknown,
    msg="§5.1 流以 map 开头",
  )
  // 对照 2：第二包坏 leader（第 5 字节 02）
  assert_eq(
    gb_sniff(
      gb_map24() +
      b"\x00\x00\x00\x00\x02\xFB\x00\x00\x00\x10\x00\x00\x00\x00\xE1\xE2",
    ),
    @moodiainfo.Container::Unknown,
    msg="包应以 leader 起",
  )
}

///|
test "边界⑨ 未知版本单列：preamble 低 5 位 = 1 / 30 / 31（E1 / FE / FF）→ 本标准只描述版本 0；这里只记录产品行为（照认），不编规范；高 3 位非全 1 → 不认" {
  let v1 = gb_hdr(0xBC, 24) +
    b"\xE1\xFF" +
    b"\x00\x00\x00\x00" +
    Bytes::make(2, b'\x00')
  assert_eq(v1.length(), 24)
  assert_eq(
    gb_sniff(v1),
    @moodiainfo.Container::Gxf,
    msg="版本 1：记录为「照认」，规范未描述",
  )
  let v30 = gb_hdr(0xBC, 24) +
    b"\xFE\xFF" +
    b"\x00\x00\x00\x00" +
    Bytes::make(2, b'\x00')
  assert_eq(gb_sniff(v30), @moodiainfo.Container::Gxf, msg="版本 30：照认")
  let v31 = gb_hdr(0xBC, 24) +
    b"\xFF\xFF" +
    b"\x00\x00\x00\x00" +
    Bytes::make(2, b'\x00')
  assert_eq(gb_sniff(v31), @moodiainfo.Container::Gxf, msg="版本 31：照认")
  let hi = gb_hdr(0xBC, 24) +
    b"\x60\xFF" +
    b"\x00\x00\x00\x00" +
    Bytes::make(2, b'\x00')
  assert_eq(
    gb_sniff(hi),
    @moodiainfo.Container::Unknown,
    msg="高 3 位 011 ≠ 111（Table 3）",
  )
}
