///|
// gxf_test（黑盒）：SMPTE ST 360（General Exchange Format）首次有界识别——按 pub.smpte.org 公开正文手排
//（ST 360:2009，Publication 2009-02-11，状态 stabilized、文件名 stable 2016；验证记录/40_spec_gxf.md）：
// §5.1 流以 map 包开头、包长为 4 的倍数；§6 Table 2：16 字节包头 = 5 字节 leader 00 00 00 00 01 + 类型
//（BC map / BF media / FB EOS / FC FLT / FD UMF；FA FE FF 保留）+ 32 位大端长度（含 16 字节头）+ 4 字节保留 00 + 尾 E1 E2；
// §7.1.2.1 Table 3：map 包 preamble = 0xE0（高 3 位为 1、低 5 位版本 0）+ 0xFF；§7.1.2.2 材料段 16 位 BE 长度不含自身；
// §7.1.3 轨描述段 16 位 BE 长度、条目 = 媒体类型 + 0x80、轨号 + 0xC0、16 位值长；Table 5 类型 12 = MPEG-2 625；§7.5 EOS 只有头（长 16）。
// 本单只识别容器：不出轨、不猜时长码率、不解析 UMF / 媒体包。无真实样本（未验证）。

///|
/// 手排最小 GXF：map 包（28 字节 = 16 头 + 2 preamble + 2 材料段长 0 + 2 轨段长 + 4 一条轨 + 2 填充）+ EOS 包（16 字节）。
fn gxf_sample() -> Bytes {
  b"\x00\x00\x00\x00\x01\xBC\x00\x00\x00\x1C\x00\x00\x00\x00\xE1\xE2" +
  b"\xE0\xFF" +
  b"\x00\x00" +
  b"\x00\x04" +
  b"\x8C\xC0\x00\x00" +
  b"\x00\x00" +
  b"\x00\x00\x00\x00\x01\xFB\x00\x00\x00\x10\x00\x00\x00\x00\xE1\xE2"
}

///|
/// 一个 16 字节包头：类型 ty、长度 len（含头，32 位 BE）、保留 00、尾 E1 E2。
fn gxf_hdr(ty : Int32, len : Int32) -> Bytes {
  let a : Array[Byte] = [
    0,
    0,
    0,
    0,
    1,
    ty.to_byte(),
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    b'\xE1',
    b'\xE2',
  ]
  a[6] = ((len >> 24) & 0xFF).to_byte()
  a[7] = ((len >> 16) & 0xFF).to_byte()
  a[8] = ((len >> 8) & 0xFF).to_byte()
  a[9] = (len & 0xFF).to_byte()
  Bytes::from_array(a)
}

///|
/// EOS 包（只有头，长 16）。
fn gxf_eos() -> Bytes {
  gxf_hdr(0xFB, 16)
}

///|
/// map 包头 + preamble，按长度补 0 填充到包尾（len − 18 字节），后面接 next（第二个包，起点 = len）。
fn gxf_map_then(len : Int32, next : Bytes) -> Bytes {
  gxf_hdr(0xBC, len) + b"\xE0\xFF" + Bytes::make(len - 18, b'\x00') + next
}

///|
fn gxf_sniff(b : Bytes) -> @moodiainfo.Container {
  @moodiainfo.sniff(b)
}

///|
/// gxf_tracks1 核对：夹具的轨描述条目 8C C00 00 00 值长为 0——连 0x4C 都没有，不是空名条款（1055–1058 说的是 0x4C 首字节 00），
/// 证不出有效轨，probe 拒之（packet_scan 记 empty_track 1），仍 0 轨。gxf_tracks1 首版把它改成「出 1 条轨」是误判，
/// 旧断言按原样恢复（误判证据：gxf_tracks1/logs/33–35 与 DEVIATION）。空名 / 缺名有事实 / 零长的分列对照在 gxf_tracks_test.mbt。
async test "GXF 公开行为：手排最小 GXF（map + EOS）→ Container::Gxf、label GXF、JSON kind gxf；probe 只认容器：0 轨、无时长无码率（不解析 UMF / 媒体包）" {
  let c = gxf_sniff(gxf_sample())
  assert_eq(c, @moodiainfo.Container::Gxf)
  assert_eq(c.label(), "GXF")
  assert_eq(c.to_json().stringify(), "{\"kind\":\"gxf\",\"label\":\"GXF\"}")
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(gxf_sample()))
  assert_eq(
    (r.container, r.tracks.length(), r.duration, r.bitrate),
    (@moodiainfo.Container::Gxf, 0, None, None),
  )
  assert_eq(
    r.container.to_json().stringify(),
    "{\"kind\":\"gxf\",\"label\":\"GXF\"}",
  )
}

///|
/// 旧测纠正——依据 ST 360 §5.1 / §6 Table 2 / §7.1.2、§7.1.3 原文：
/// · 头截点：必要内容 = 头 16 + preamble 2 + 材料段长 2 + 轨段长 2 = 22（两个必填 16 位长度）→ 0..21 不认、22 起认；
///   原「恰 18 即认」（只见 preamble）改——两长度未齐不认，读窗短与文件截断在嗅探层分不开，不猜。
/// · 包长：声明含 16 字节头，最少 22 且 4 的倍数 → 最少 24；原「20 → 认」改拒；极大长度 / LE 写法原只给 18 字节前缀，
///   给齐有效前缀（两个段长 0）后仍照认——包尾在读窗外不是已证坏文件；头识别分不出的端序错误如实列。
/// · 下一包核：保留类型 FA / FE / FF 按 §6「Receivers shall ignore packets with these packet types」→ 认（原当坏包拒是误判）；
///   首包改用合法 24（20 不作依据）。
/// · preamble / 版本：原夹具只有 18 字节，补齐两个段长 0（22 字节）后只差 preamble 一处：高 3 位 / 字节 1 / 版本位。
test "GXF 头截点：0..21 字节都认不出（头 16 + preamble 2 + 两个必填 16 位段长 = 22，缺一不猜，读窗短与文件截断在这里分不开）；恰 22 字节即认；23..43 每个截点都认" {
  let s = gxf_sample()
  assert_eq(s.length(), 44)
  for k in 0..<22 {
    assert_eq(
      gxf_sniff(s[0:k].to_owned()),
      @moodiainfo.Container::Unknown,
      msg="前 " + k.to_string() + " 字节",
    )
  }
  assert_eq(
    gxf_sniff(s[0:22].to_owned()),
    @moodiainfo.Container::Gxf,
    msg="恰 22：材料段长 0（18 / 19）与轨段长 4（20 / 21）都可见，22 + 0 + 4 = 26 ≤ 28",
  )
  for k in 23..<=43 {
    assert_eq(
      gxf_sniff(s[0:k].to_owned()),
      @moodiainfo.Container::Gxf,
      msg="前 " + k.to_string() + " 字节",
    )
  }
  assert_eq(gxf_sniff(s), @moodiainfo.Container::Gxf)
}

///|
test "GXF leader / 类型 / 偏移 / 伪同步：首字节错、4 字节 leader（00 00 01 BC 像 NAL 起始码）、首包非 map（BF / FB / FC / FD / 保留 FA·FF）、前导 1 字节、同步字不在 0 → Unknown" {
  let s = gxf_sample()
  let bad0 = s.to_array()
  bad0[0] = b'\x01'
  assert_eq(gxf_sniff(Bytes::from_array(bad0)), @moodiainfo.Container::Unknown)
  assert_eq(
    gxf_sniff(
      b"\x00\x00\x01\xBC\x00\x00\x00\x1C\x00\x00\x00\x00\xE1\xE2\xE0\xFF",
    ),
    @moodiainfo.Container::Unknown,
  )
  for ty in [0xBF, 0xFB, 0xFC, 0xFD, 0xFA, 0xFE, 0xFF, 0x00] {
    assert_eq(
      gxf_sniff(gxf_hdr(ty, 28) + b"\xE0\xFF" + gxf_eos()),
      @moodiainfo.Container::Unknown,
      msg="首包类型 " + ty.to_string(),
    )
  }
  assert_eq(
    gxf_sniff(b"\x00" + s),
    @moodiainfo.Container::Unknown,
    msg="偏移 1",
  )
  // 伪同步：同步字 + BC 出现在载荷里（偏移 4），首字节不是 leader
  assert_eq(gxf_sniff(b"\x00\x00\x00\x00" + s), @moodiainfo.Container::Unknown)
}

///|
test "GXF 包长：0 / 12 / 16 / 18 / 20 / 22 → Unknown（< 22 或非 4 的倍数；20 容不下两个必填长度）；24 / 28 → 认；FFFFFFFF（非 4 倍数）→ Unknown；极大但 4 的倍数（7FFFFFFC / FFFFFFFC）落在读窗外 → 两个段长齐、分量在包内、只是包尾超窗 → 无上限可核、照认；LE 写法 20 = 14 00 00 00 → 给齐段长后同理照认（头识别分不出的端序错误如实列）" {
  for len in [0, 12, 16, 18, 20, 22] {
    // 这些长度在包头就拒（< 22 或非 4 的倍数），不到段长核；直接接 EOS 不补填充
    assert_eq(
      gxf_sniff(gxf_hdr(0xBC, len) + b"\xE0\xFF" + gxf_eos()),
      @moodiainfo.Container::Unknown,
      msg="len " + len.to_string(),
    )
  }
  // len 24：preamble 后 6 字节填充到包尾（两个段长 0 + 填充 2），下一包（EOS）恰在 24
  assert_eq(gxf_sniff(gxf_map_then(24, gxf_eos())), @moodiainfo.Container::Gxf)
  assert_eq(gxf_sniff(gxf_map_then(28, gxf_eos())), @moodiainfo.Container::Gxf)
  assert_eq(gxf_sniff(gxf_sample()), @moodiainfo.Container::Gxf)
  // 极大长度：只给头 16 + preamble 2 + 两个段长 0（22 字节），包尾在读窗外——不是已证坏文件，照认
  let big = b"\x00\x00\x00\x00\x01\xBC\x7F\xFF\xFF\xFC\x00\x00\x00\x00\xE1\xE2\xE0\xFF\x00\x00\x00\x00"
  assert_eq(
    gxf_sniff(big),
    @moodiainfo.Container::Gxf,
    msg="0x7FFFFFFC 落在读窗外",
  )
  let huge = b"\x00\x00\x00\x00\x01\xBC\xFF\xFF\xFF\xFC\x00\x00\x00\x00\xE1\xE2\xE0\xFF\x00\x00\x00\x00"
  assert_eq(
    gxf_sniff(huge),
    @moodiainfo.Container::Gxf,
    msg="0xFFFFFFFC 落在读窗外",
  )
  let odd = b"\x00\x00\x00\x00\x01\xBC\xFF\xFF\xFF\xFF\x00\x00\x00\x00\xE1\xE2\xE0\xFF\x00\x00\x00\x00"
  assert_eq(
    gxf_sniff(odd),
    @moodiainfo.Container::Unknown,
    msg="0xFFFFFFFF 不是 4 的倍数",
  )
  let le = b"\x00\x00\x00\x00\x01\xBC\x14\x00\x00\x00\x00\x00\x00\x00\xE1\xE2\xE0\xFF\x00\x00\x00\x00"
  assert_eq(
    gxf_sniff(le),
    @moodiainfo.Container::Gxf,
    msg="LE 写法变成 335544320，落在读窗外，头识别分不出",
  )
}

///|
test "GXF 下一包核（包长落在读窗内）：包尾必须是新包头 leader + Table 2 类型；差 2 字节（EOS 在 30 而长度说 28）→ Unknown；保留类型 FA / FE / FF 按 §6 忽略 → 认；未定义类型 → Unknown；BF / FC / FD / BC / FB → 认（首包一律用合法 24）" {
  // 长度说 28，EOS 却放在 30（preamble 后填 12 字节，两个段长 0）：28 处不是 leader → Unknown
  assert_eq(
    gxf_sniff(
      gxf_hdr(0xBC, 28) + b"\xE0\xFF" + Bytes::make(12, b'\x00') + gxf_eos(),
    ),
    @moodiainfo.Container::Unknown,
    msg="EOS 应在 28，却放在 30",
  )
  for ty in [0xFA, 0xFE, 0xFF] {
    assert_eq(
      gxf_sniff(gxf_map_then(24, gxf_hdr(ty, 16))),
      @moodiainfo.Container::Gxf,
      msg="下一包保留类型 " + ty.to_string() + " 应被忽略（§6）",
    )
  }
  assert_eq(
    gxf_sniff(gxf_map_then(24, gxf_hdr(0x50, 16))),
    @moodiainfo.Container::Unknown,
    msg="下一包未定义类型 50",
  )
  for ty in [0xBF, 0xFC, 0xFD, 0xBC, 0xFB] {
    assert_eq(
      gxf_sniff(gxf_map_then(24, gxf_hdr(ty, 16))),
      @moodiainfo.Container::Gxf,
      msg="下一包类型 " + ty.to_string(),
    )
  }
}

///|
test "GXF 保留字节 / 尾标 / preamble：保留字节非 0 → Unknown；尾非 E1 E2 → Unknown；preamble 高 3 位非 1（0x60）→ Unknown；字节 1 非 FF → Unknown；低 5 位是版本：E1 / FF（版本 1 / 31）→ 照认（本标准只描述版本 0，其它版本不拒）。preamble 夹具一律给齐两个段长 0（22 字节），只差 preamble 一处" {
  let s = gxf_sample()
  let r1 = s.to_array()
  r1[10] = b'\x01'
  assert_eq(gxf_sniff(Bytes::from_array(r1)), @moodiainfo.Container::Unknown)
  let r2 = s.to_array()
  r2[13] = b'\x80'
  assert_eq(gxf_sniff(Bytes::from_array(r2)), @moodiainfo.Container::Unknown)
  let t1 = s.to_array()
  t1[15] = b'\xE3'
  assert_eq(gxf_sniff(Bytes::from_array(t1)), @moodiainfo.Container::Unknown)
  let t2 = s.to_array()
  t2[14] = b'\x00'
  t2[15] = b'\x00'
  assert_eq(gxf_sniff(Bytes::from_array(t2)), @moodiainfo.Container::Unknown)
  assert_eq(
    gxf_sniff(gxf_hdr(0xBC, 28) + b"\x60\xFF\x00\x00\x00\x00"),
    @moodiainfo.Container::Unknown,
    msg="高 3 位 011（段长已齐，只差 preamble）",
  )
  assert_eq(
    gxf_sniff(gxf_hdr(0xBC, 28) + b"\xE0\x00\x00\x00\x00\x00"),
    @moodiainfo.Container::Unknown,
    msg="preamble 字节 1 须 FF",
  )
  assert_eq(
    gxf_sniff(gxf_hdr(0xBC, 28) + b"\xE1\xFF\x00\x00\x00\x00"),
    @moodiainfo.Container::Gxf,
    msg="版本 1",
  )
  assert_eq(
    gxf_sniff(gxf_hdr(0xBC, 28) + b"\xFF\xFF\x00\x00\x00\x00"),
    @moodiainfo.Container::Gxf,
    msg="版本 31",
  )
}

///|
test "GXF 近邻格式回归：MPEG-PS（00 00 01 BA）/ Y4M / 裸 MPEG 视频（00 00 01 B3）→ 各自结果不变；GXF 的 5 字节 leader 与它们首字节都不同（TS 以 47 同步、MXF 以 06 0E 起头，与 GXF 首字节 00 不同，全量回归里各自用例照跑）" {
  assert_eq(
    gxf_sniff(b"\x00\x00\x01\xBA\x44\x00\x04\x00\x04\x01\x01\x00\x00\x00\x00"),
    @moodiainfo.Container::MpegPs,
  )
  assert_eq(
    gxf_sniff(b"YUV4MPEG2 W176 H144\nFRAME\n"),
    @moodiainfo.Container::Y4m,
  )
  assert_eq(
    gxf_sniff(b"\x00\x00\x01\xB3\x14\x00\xF0\x23\xFF\xFF\xE1\x18"),
    @moodiainfo.Container::Unknown,
  )
}
