///|
// gxf_tracks2 黑盒（公开 probe，只用 G 已有的 gt_* 夹具 + 本文件的几个变体）：两条规范校核的缺陷各一组反证——
// ① 媒体包前缀与 EOS 的声明边界：BF 声明长 < 16 + 16（§7.4.2.1「preamble shall always be 16 bytes」）不得取前缀，FB 须恰 16（§7.5「consists of a header only」）；
//    头窗内 / 窗外、伪前缀跨包、短读、EOS 带载荷；map 版本、材料 / 轨段截断、多个 map 的同值重复 / 冲突 / 末场更新、越轨或错类型媒体——都不能把冲突描述或部分覆盖当可信时长，已证轨保留。
// ② UMF 音频采样率只按可证明的唯一关联赋值（Table 15 轨标识 + 段数、Table 16 轨信息 + 媒体名、Table 12 标志、Table 13 总长 / 偏移、采样率窄化）：
//    逆序、等数错名、错号、重复、冲突、截断、超范围、无效标志、分包、跨 map 变化都留空；唯一确证的单轨实样口径不变。

///|
/// 轨标签里的「packets N」（公开接口没有包数字段，证据在标签）
fn gt2_packets(r : @moodiainfo.Report, n : Int32) -> Int32 raise {
  let v = gt_tag_value(r, "track_" + n.to_string())
  // 「media_type N, packets M, …」→ 第二段「packets M」的数字
  let p1 = v.split(", ").collect()[1].to_owned()
  let digits = p1.split(" ").collect()[1].to_owned()
  let mut out = 0
  let mut j = 0
  while j < digits.length() {
    let c = digits[j]
    out = out * 10 + (c.to_int() - 48)
    j = j + 1
  }
  out
}

///|
/// 一条视频轨（MPEG-2 625，0x50 = fps、0x52 = fields，名 name）+ 材料首末场，整 map 包
fn gt2_map_v(
  first : Int32,
  last : Int32,
  name~ : String = "ES.M0",
  fps~ : Int32 = 6,
  fields~ : Int32 = 2,
) -> Bytes {
  let material = gt_tag(0x41, gt_u32(first)) + gt_tag(0x42, gt_u32(last))
  let video = gt_track(
    12,
    0,
    gt_tag(0x4C, gt_str(name)) +
    gt_tag(0x50, gt_i32(fps)) +
    gt_tag(0x52, gt_i32(fields)),
  )
  gt_pkt(0xBC, gt_map(material, [video]))
}

///|
/// n 个 64 字节保留类型包（FA），把后面的包推出 512 字节头窗
fn gt2_fill(n : Int32) -> Bytes {
  let mut out = b""
  let body = Bytes::makei(48, fn(_i) { 0 })
  let mut k = 0
  while k < n {
    out = out + gt_pkt(0xFA, body)
    k = k + 1
  }
  out
}

///|
/// 声明长 16 + body 的媒体包（body < 16 字节 → 不足前缀）；body 头 4 字节摆成像前缀的样子（0c 00 00 00 = 类型 12 轨 0）
fn gt2_short_media(body_len : Int32) -> Bytes {
  let head4 = if body_len >= 4 { b"\x0c\x00\x00\x00" } else { b"" }
  let mut body = head4
  let mut k = head4.length()
  while k < body_len {
    body = body + b"\x00"
    k = k + 1
  }
  gt_pkt(0xBF, body)
}

///|
/// UMF 变体：Table 12 标志、Table 15 轨描述（轨信息 + 段数）、媒体描述顺序都由调用方给
fn gt2_umf(
  flag : Int32,
  version : Int32,
  tds : Array[(Char, Char, Int32)],
  medias : Array[Bytes],
) -> Bytes {
  let mut td_full = b""
  // 轨信息按流序：先是类型内序号、再是类型字母（Table 15「A0 encoded as 0x4130」小端；实样 30 41）
  for t in tds {
    td_full = td_full +
      Bytes::from_array([t.1.to_int().to_byte(), t.0.to_int().to_byte()]) +
      gt_le(t.2)[0:2].to_owned()
  }
  let md = gt_join(medias)
  let ud_off = 48 + td_full.length() + md.length()
  let desc = gt_le(48 + td_full.length() + md.length()) +
    gt_le(version) +
    gt_le(tds.length()) +
    gt_le(48) +
    gt_le(td_full.length()) +
    gt_le(medias.length()) +
    gt_le(48 + td_full.length()) +
    gt_le(md.length()) +
    gt_le(ud_off) +
    gt_le(0) +
    gt_le(0) +
    gt_le(0)
  let payload = desc + td_full + md
  Bytes::from_array([flag.to_byte()]) + gt_u32(payload.length()) + payload
}

///|
/// 两条音频轨 + 一条 UMF（载荷由调用方给，这里包成 FD 包）+ EOS
fn gt2_two_audio(umf_payload : Bytes) -> Bytes {
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(1))
  let a0 = gt_track(10, 1, gt_tag(0x4C, gt_str("ES.A0")))
  let a1 = gt_track(10, 2, gt_tag(0x4C, gt_str("ES.A1")))
  gt_pkt(0xBC, gt_map(material, [a0, a1])) +
  gt_pkt(0xFD, umf_payload) +
  gt_pkt(0xFB, b"")
}

///|
async test "gxf_tracks2 ①短媒体包 16 / 20 / 24 / 28 字节：不取前缀（声明长 < 16 + 16）、不计媒体证据、流不完整（轨与容器时长留空）、已证轨保留；32 字节合法" {
  let base = gt2_map_v(0, 2)
  let map_total = base.length()
  for bl in [0, 4, 8, 12] {
    let short = gt2_short_media(bl)
    assert_eq(short.length(), 16 + bl, msg="夹具包长")
    let r = gt_probe(base + short + gt_pkt(0xFB, b""))
    assert_eq(r.container, @moodiainfo.Container::Gxf)
    assert_eq(r.tracks.length(), 1, msg="body \{bl}")
    let v = gt_video(r, 0)
    assert_eq(
      gt2_packets(r, 0),
      0,
      msg="body \{bl}：前缀不得取到下一包",
    )
    assert_eq((v.duration, r.duration), (None, None), msg="body \{bl}")
    let scan = gt_tag_value(r, "packet_scan")
    assert_true(
      scan.contains("bad_media@" + map_total.to_string()),
      msg="body \{bl}：" + scan,
    )
    assert_true(scan.contains("media 0"), msg="body \{bl}：" + scan)
    // 坏媒体包处停走：后面的 EOS 没走到（流不完整），不是漏数
    assert_true(scan.contains("eos 0"), msg="body \{bl}：" + scan)
  }
  // 32 字节 = 头 16 + 前缀 16：合法，一帧逐行 / 隔行按 0x52；材料末场 2 与场号 0 + 2 对上 → 时长可证
  let ok = gt_probe(
    base + gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) + gt_pkt(0xFB, b""),
  )
  assert_eq(gt2_packets(ok, 0), 1)
  assert_eq(
    gt_video(ok, 0).duration.unwrap().seconds(),
    Some({ num: 1L, den: 25L, }),
  )
  assert_false(
    gt_tag_value(ok, "packet_scan").contains("bad_media"),
    msg=gt_tag_value(ok, "packet_scan"),
  )
}

///|
async test "gxf_tracks2 ①头窗外（保留包推出 512 字节头窗）同样拒：20 字节媒体包 bad_media@窗外偏移；窗外 32 字节媒体包照常取前缀" {
  let base = gt2_map_v(0, 2)
  let fill = gt2_fill(10)
  let short_at = base.length() + fill.length()
  assert_true(
    short_at >= 512,
    msg="夹具应把短包推出头窗：\{short_at}",
  )
  let r = gt_probe(base + fill + gt2_short_media(4) + gt_pkt(0xFB, b""))
  assert_eq(gt2_packets(r, 0), 0)
  assert_eq((gt_video(r, 0).duration, r.duration), (None, None))
  let scan = gt_tag_value(r, "packet_scan")
  assert_true(scan.contains("bad_media@" + short_at.to_string()), msg=scan)
  let ok = gt_probe(
    base + fill + gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) + gt_pkt(0xFB, b""),
  )
  assert_eq(gt2_packets(ok, 0), 1)
  assert_eq(
    gt_video(ok, 0).duration.unwrap().seconds(),
    Some({ num: 1L, den: 25L, }),
  )
}

///|
async test "gxf_tracks2 ①伪前缀跨包：20 字节媒体包的 4 字节体 + 下一包 EOS 的 12 字节头拼起来恰像「类型 12 轨 0 场 0」的前缀，旧实现会当成一帧——现在不计、不取" {
  let base = gt2_map_v(0, 2)
  let short = gt2_short_media(4)
  let eos = gt_pkt(0xFB, b"")
  // 夹具自证：旧实现在 pos + 16 读 16 字节 = 短包体 4 字节 0c 00 00 00 + EOS 头前 12 字节 → 恰像「类型 12 轨 0 场 0」的前缀
  let fake = (short + eos)[16:32].to_owned()
  assert_eq(fake.length(), 16, msg="夹具切片")
  assert_eq(fake[0].to_int(), 0x0c, msg="夹具：伪前缀类型 12")
  assert_eq(
    fake[9].to_int(),
    0xFB,
    msg="夹具：第 10 字节已是 EOS 的类型码",
  )
  let r = gt_probe(base + short + eos)
  assert_eq(gt2_packets(r, 0), 0)
  assert_true(
    gt_tag_value(r, "packet_scan").contains(
      "bad_media@" + base.length().to_string(),
    ),
    msg=gt_tags(r).join(";"),
  )
}

///|
async test "gxf_tracks2 ①前缀短读：媒体包推出头窗、头读满、前缀读短 → truncated，不计媒体证据，时长留空" {
  let base = gt2_map_v(0, 2)
  let fill = gt2_fill(10)
  let media_at = base.length() + fill.length()
  assert_true(
    media_at >= 512,
    msg="夹具应把媒体包推出头窗：\{media_at}",
  )
  let media = gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0)
  let big = base + fill + media + gt_pkt(0xFB, b"")
  let rd = GtCounting::{
    data: big,
    calls: 0,
    requested: 0L,
    served: 0L,
    over32: 0,
    short_from: media_at.to_int64() + 16L,
    fail_from: -1L,
  }
  let r = @moodiainfo.probe(rd)
  assert_eq(gt2_packets(r, 0), 0)
  assert_true(
    gt_tag_value(r, "packet_scan").contains("truncated"),
    msg=gt_tags(r).join(";"),
  )
  assert_eq((gt_video(r, 0).duration, r.duration), (None, None))
}

///|
async test "gxf_tracks2 ①EOS 声明带载荷（§7.5 只有头）：eos_bad、流不完整、时长留空；已读的一帧保留为证据" {
  let base = gt2_map_v(0, 2)
  let r = gt_probe(
    base +
    gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_pkt(0xFB, b"\x00\x00\x00\x00"),
  )
  assert_eq(gt2_packets(r, 0), 1)
  assert_eq((gt_video(r, 0).duration, r.duration), (None, None))
  let scan = gt_tag_value(r, "packet_scan")
  assert_true(scan.contains("eos_bad"), msg=scan)
  assert_true(scan.contains("eos 1"), msg=scan)
}

///|
async test "gxf_tracks2 ①map 版本非 0（preamble 低 5 位）：sniff 照认、轨保留、记 map_version、字段含义未证 → 时长留空" {
  let base = gt_patch(gt2_map_v(0, 2), [(16, 0xE5)])
  let r = gt_probe(
    base + gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) + gt_pkt(0xFB, b""),
  )
  assert_eq(r.container, @moodiainfo.Container::Gxf)
  assert_eq(r.tracks.length(), 1)
  assert_eq(gt_video(r, 0).frame_rate, Some({ num: 25L, den: 1L, }))
  assert_eq((gt_video(r, 0).duration, r.duration), (None, None))
  assert_true(
    gt_tag_value(r, "packet_scan").contains("map_version 5"),
    msg=gt_tags(r).join(";"),
  )
}

///|
async test "gxf_tracks2 ①多个 map：尾 map 同值重复 → 可证时长并记 map_repeat；末场更新取最终值（覆盖仍须对上）；轨描述冲突 / 首场变 / 末场倒退 → 留空并记冲突，首条描述保留" {
  let map1 = gt2_map_v(0, 6)
  let m3 = gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 2, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 0, 4, b"\x0e\x00\x00\x10", 0)
  // 同值重复
  let same = gt_probe(map1 + m3 + map1 + gt_pkt(0xFB, b""))
  assert_eq(
    gt_video(same, 0).duration.unwrap().seconds(),
    Some({ num: 3L, den: 25L, }),
  )
  assert_true(
    gt_tag_value(same, "packet_scan").contains("map_repeat 1"),
    msg=gt_tag_value(same, "packet_scan"),
  )
  assert_false(
    gt_tag_value(same, "packet_scan").contains("conflict"),
    msg=gt_tag_value(same, "packet_scan"),
  )
  // 末场更新：尾 map 末场 8，媒体覆盖到 6 + 2 = 8 → 4 帧
  let grown = gt_probe(
    map1 +
    m3 +
    gt_media(12, 0, 6, b"\x0e\x00\x00\x10", 0) +
    gt2_map_v(0, 8) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(
    gt_video(grown, 0).duration.unwrap().seconds(),
    Some({ num: 4L, den: 25L, }),
  )
  assert_eq(grown.duration.unwrap().seconds(), Some({ num: 4L, den: 25L, }))
  // 末场更新但覆盖没跟上 → 留空
  let lag = gt_probe(map1 + m3 + gt2_map_v(0, 8) + gt_pkt(0xFB, b""))
  assert_eq((gt_video(lag, 0).duration, lag.duration), (None, None))
  // 轨描述冲突：尾 map 帧率代码 5
  let tc = gt_probe(map1 + m3 + gt2_map_v(0, 6, fps=5) + gt_pkt(0xFB, b""))
  assert_eq(
    gt_video(tc, 0).frame_rate,
    Some({ num: 25L, den: 1L, }),
    msg="首条描述保留",
  )
  assert_eq((gt_video(tc, 0).duration, tc.duration), (None, None))
  assert_true(
    gt_tag_value(tc, "packet_scan").contains("track_conflict"),
    msg=gt_tag_value(tc, "packet_scan"),
  )
  // 材料首场变 / 末场倒退
  let mf = gt_probe(map1 + m3 + gt2_map_v(2, 6) + gt_pkt(0xFB, b""))
  assert_eq((gt_video(mf, 0).duration, mf.duration), (None, None))
  assert_true(
    gt_tag_value(mf, "packet_scan").contains("map_conflict"),
    msg=gt_tag_value(mf, "packet_scan"),
  )
  let ml = gt_probe(map1 + m3 + gt2_map_v(0, 4) + gt_pkt(0xFB, b""))
  assert_eq((gt_video(ml, 0).duration, ml.duration), (None, None))
  assert_true(
    gt_tag_value(ml, "packet_scan").contains("map_conflict"),
    msg=gt_tag_value(ml, "packet_scan"),
  )
}

///|
async test "gxf_tracks2 ①越轨 / 错类型媒体：视频轨自身覆盖对上也不给时长（流里有 map 没描述的媒体），记 media_unknown_track，已证轨保留" {
  let base = gt2_map_v(0, 2)
  let stray = gt_probe(
    base +
    gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(12, 7, 0, b"\x0e\x00\x00\x10", 0) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(gt2_packets(stray, 0), 1)
  assert_eq((gt_video(stray, 0).duration, stray.duration), (None, None))
  assert_true(
    gt_tag_value(stray, "packet_scan").contains("media_unknown_track 1"),
    msg=gt_tag_value(stray, "packet_scan"),
  )
  let wrong = gt_probe(
    base +
    gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0) +
    gt_media(10, 0, 0, b"\x00\x00\x80\x00", 0) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(gt2_packets(wrong, 0), 1)
  assert_eq((gt_video(wrong, 0).duration, wrong.duration), (None, None))
  assert_true(
    gt_tag_value(wrong, "packet_scan").contains("media_unknown_track 1"),
    msg=gt_tag_value(wrong, "packet_scan"),
  )
}

///|
async test "gxf_tracks2 ②UMF 音频采样率只按可证明的唯一关联：两条音轨媒体描述逆序仍各自对上（按轨标识 + 段数 + 媒体名），等数错名 / 错号 / 重复 / 冲突 / 截断 / 超范围 / 无效标志 / 分包 → 留空" {
  let a0 = gt_umf_media('A', '0', 2, 48000, 16, "ES.A0")
  let a1 = gt_umf_media('A', '1', 2, 44100, 16, "ES.A1")
  let tds : Array[(Char, Char, Int32)] = [('A', '0', 1), ('A', '1', 1)]
  // 逆序
  let rev = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds, [a1, a0])))
  assert_eq(
    (gt_audio(rev, 0).sample_rate, gt_audio(rev, 1).sample_rate),
    (Some(48000), Some(44100)),
    msg=gt_tags(rev).join(";"),
  )
  // 等数错名
  let x0 = gt_umf_media('A', '0', 2, 48000, 16, "ES.X0")
  let x1 = gt_umf_media('A', '1', 2, 44100, 16, "ES.X1")
  let wrong_name = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds, [x0, x1])))
  assert_eq(
    (gt_audio(wrong_name, 0).sample_rate, gt_audio(wrong_name, 1).sample_rate),
    (None, None),
    msg="条数相同不证明归属",
  )
  // 错号：两条媒体都写 A0
  let wrong_num = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds, [a0, a0])))
  assert_eq(
    (gt_audio(wrong_num, 0).sample_rate, gt_audio(wrong_num, 1).sample_rate),
    (None, None),
  )
  // 重复：段数说 1、媒体有两条同名
  let dup = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds, [a0, a0, a1])))
  assert_eq(gt_audio(dup, 0).sample_rate, None)
  // 冲突：段数说 2、两条同名不同采样率
  let a0b = gt_umf_media('A', '0', 2, 44100, 16, "ES.A0")
  let tds2 : Array[(Char, Char, Int32)] = [('A', '0', 2), ('A', '1', 1)]
  let conflict = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds2, [a0, a0b, a1])))
  assert_eq(
    (gt_audio(conflict, 0).sample_rate, gt_audio(conflict, 1).sample_rate),
    (None, Some(44100)),
  )
  // Table 15 同一轨信息两条 → 归属不唯一
  let dup15 = gt_probe(
    gt2_two_audio(
      gt2_umf(3, 3, [('A', '0', 1), ('A', '0', 1), ('A', '1', 1)], [a0, a1]),
    ),
  )
  assert_eq(gt_audio(dup15, 0).sample_rate, None)
  // 截断：声明 2 段只给 1 条（载荷偏移 5 + 0x14 = nseg）
  let umf_trunc = gt_patch(gt2_umf(3, 3, tds, [a0]), [(25, 2)])
  let trunc = gt_probe(gt2_two_audio(umf_trunc))
  assert_eq(
    (gt_audio(trunc, 0).sample_rate, gt_audio(trunc, 1).sample_rate),
    (None, None),
  )
  assert_true(
    gt_tag_value(trunc, "packet_scan").contains("umf_bad_layout"),
    msg=gt_tag_value(trunc, "packet_scan"),
  )
  // 超范围：0 与 2^31（窄化不进 Int32）
  let z = gt_umf_media('A', '0', 2, 0, 16, "ES.A0")
  let big = gt_umf_media('A', '0', 2, -2147483648, 16, "ES.A0")
  let zero = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds, [z, a1])))
  assert_eq(gt_audio(zero, 0).sample_rate, None)
  let huge = gt_probe(gt2_two_audio(gt2_umf(3, 3, tds, [big, a1])))
  assert_eq(gt_audio(huge, 0).sample_rate, None)
  // 无效标志 7；分包标志 1 / 2（跨包载荷不拼）
  let badflag = gt_probe(gt2_two_audio(gt2_umf(7, 3, tds, [a0, a1])))
  assert_eq(
    (gt_audio(badflag, 0).sample_rate, gt_audio(badflag, 1).sample_rate),
    (None, None),
  )
  assert_true(
    gt_tag_value(badflag, "packet_scan").contains("umf_bad_flag"),
    msg=gt_tag_value(badflag, "packet_scan"),
  )
  for f in [1, 2] {
    let split = gt_probe(gt2_two_audio(gt2_umf(f, 3, tds, [a0, a1])))
    assert_eq(
      (gt_audio(split, 0).sample_rate, gt_audio(split, 1).sample_rate),
      (None, None),
      msg="flag \{f}",
    )
    assert_true(
      gt_tag_value(split, "packet_scan").contains("umf_split"),
      msg=gt_tag_value(split, "packet_scan"),
    )
  }
}

///|
async test "gxf_tracks2 ②跨 map 变化：尾 map 把音轨改名 → 媒体名对不上，采样率留空；唯一确证的单轨实样口径（名 + 轨标识 + 段数全对）不变" {
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(1))
  let a0 = gt_track(10, 1, gt_tag(0x4C, gt_str("ES.A0")))
  let b0 = gt_track(10, 1, gt_tag(0x4C, gt_str("ES.B0")))
  let tds : Array[(Char, Char, Int32)] = [('A', '0', 1)]
  let m0 = gt_umf_media('A', '0', 2, 48000, 16, "ES.A0")
  let umf = gt_pkt(0xFD, gt2_umf(3, 3, tds, [m0]))
  let single = gt_probe(
    gt_pkt(0xBC, gt_map(material, [a0])) + umf + gt_pkt(0xFB, b""),
  )
  assert_eq(
    gt_audio(single, 0).sample_rate,
    Some(48000),
    msg=gt_tags(single).join(";"),
  )
  let renamed = gt_probe(
    gt_pkt(0xBC, gt_map(material, [a0])) +
    umf +
    gt_pkt(0xBC, gt_map(material, [b0])) +
    gt_pkt(0xFB, b""),
  )
  assert_eq(gt_audio(renamed, 0).title, Some("ES.A0"), msg="首条描述保留")
  assert_eq(gt_audio(renamed, 0).sample_rate, None)
  assert_true(
    gt_tag_value(renamed, "packet_scan").contains("track_conflict"),
    msg=gt_tag_value(renamed, "packet_scan"),
  )
}

///|
async test "gxf_tracks2 补核：零长描述仍拒（empty_track）、空名轨不采用辅助信息、非零时间码起始值、无 EOS 不给时长" {
  let material = gt_tag(0x41, gt_u32(0)) + gt_tag(0x42, gt_u32(6))
  let zero = gt_probe(
    gt_pkt(0xBC, gt_map(material, [gt_track(12, 0, b"")])) + gt_pkt(0xFB, b""),
  )
  assert_eq(zero.tracks.length(), 0)
  assert_true(
    gt_tag_value(zero, "packet_scan").contains("empty_track 1"),
    msg=gt_tag_value(zero, "packet_scan"),
  )
  let null_named = gt_track(
    8,
    2,
    gt_tag(0x4D, Bytes::from_array([0x26, 0x3B, 0x22, 0x17, 0, 0, 0, 0])) +
    gt_tag(0x4C, b"\x00"),
  )
  let r = gt_probe(
    gt_pkt(0xBC, gt_map(material, [null_named])) + gt_pkt(0xFB, b""),
  )
  assert_false(
    gt_tags(r).exists(fn(t) { t.has_prefix("timecode_2_start") }),
    msg=gt_tags(r).join(";"),
  )
  let tc = gt_track(
    8,
    2,
    gt_tag(0x4C, gt_str("ES.T0")) +
    gt_tag(0x4D, Bytes::from_array([0x26, 0x3B, 0x22, 0x17, 0, 0, 0, 0])),
  )
  let r2 = gt_probe(gt_pkt(0xBC, gt_map(material, [tc])) + gt_pkt(0xFB, b""))
  assert_eq(gt_tag_value(r2, "timecode_2_start"), "23:34:59:19")
  let noeos = gt_probe(
    gt2_map_v(0, 2) + gt_media(12, 0, 0, b"\x0e\x00\x00\x10", 0),
  )
  assert_eq((gt_video(noeos, 0).duration, noeos.duration), (None, None))
}
