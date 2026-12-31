///|
// ts_avc_color1 留项（复核意见 / 后续任务）：V 的 ts_avc_color_test.mbt:296 那组固定 189 B PES 只切在 SEI 内，SPS 体内跨包未测。
// 本文件只新增测试、不改 V 原件。PES 189 B 布局（PES 偏移，左闭右开）：头 [0,14) / SEI 120 B NAL [14,138) / AUD [138,144) /
// SPS 起始码 [144,148) / SPS 24 B NAL 体 [148,172) / 下一起始码 [172,176) / PPS 体 [176,180) / IDR [180,189)。
// 真实切点：146（起始码内）、150 / 160 / 171（SPS 体内）、173 / 175（下一起始码内）——TS 188 与 M2TS 192、显式 PID 0x101 与错误 PID 对照、
// 切点前后字节核、有效载荷重组逐字同原件、CC 逐包 +1、断流 / 加扰反例；每条都核真实色彩（1/1/1/false）与原有尺寸 / 帧率。
// 向量与助手复用 ts_avc_color_test.mbt（tvc_bt709_limited / tvc_color / tvc_old）、ts_es_test.mbt（tse_*）、ts_hevc2_test.mbt（tz_*）。

///|
/// V:296 那组固定 189 B PES（前垫 SEI 120 → AUD → BT.709 SPS 24 B → PPS → IDR）
fn tvs_pes() -> Bytes raise {
  let pes = tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(120),
      b"\x09\x10",
      tvc_bt709_limited(),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(90000L),
  )
  assert_eq(pes.length(), 189)
  pes
}

///|
/// 切点语义核：切点 c 处恰是包边界；前包末字节 = pes[c−1]、后包首字节 = pes[c]；并核 c 落在声明的区段里
fn tvs_check_cut(
  pes : Bytes,
  pkts : Array[Bytes],
  sizes : Array[Int32],
  c : Int32,
) -> Unit raise {
  let mut acc = 0
  let mut hit = false
  for i, p in pkts {
    if acc + sizes[i] == c && i + 1 < pkts.length() {
      let afc = (p[3].to_int() >> 4) & 0x3
      let start = if afc == 1 { 4 } else { 5 + p[4].to_int() }
      assert_eq(188 - start, sizes[i])
      assert_eq(
        p[187].to_int(),
        pes[c - 1].to_int(),
        msg="c=\{c} 前包末字节",
      )
      let q = pkts[i + 1]
      let afc2 = (q[3].to_int() >> 4) & 0x3
      let s2 = if afc2 == 1 { 4 } else { 5 + q[4].to_int() }
      assert_eq(q[s2].to_int(), pes[c].to_int(), msg="c=\{c} 后包首字节")
      hit = true
    }
    acc = acc + sizes[i]
  }
  assert_true(hit, msg="c=\{c} 不是包边界")
  // 区段：起始码 [144,148) / SPS 体 [148,172) / 下一起始码 [172,176)
  let zone = if c < 148 {
    "start_code"
  } else if c < 172 {
    "sps_body"
  } else {
    "next_start_code"
  }
  let want = match c {
    146 => "start_code"
    150 => "sps_body"
    160 => "sps_body"
    171 => "sps_body"
    173 => "next_start_code"
    175 => "next_start_code"
    _ => "other"
  }
  assert_eq(zone, want, msg="c=\{c}")
}

///|
/// 起始码 / SPS 体字节事实（原件固定，核一次）：起始码 00 00 00 01 在 [144,148)，NAL 头 0x67 在 [148]，SPS 末字节 0x84 在 [171]，
/// 下一起始码 00 00 00 01 在 [172,176)，PPS NAL 头 0x68 在 [176]（05c 初版把起始码少写一个 0，是断言错不是原件错）
fn tvs_layout_facts(pes : Bytes) -> Unit raise {
  assert_eq(pes.length(), 189)
  assert_eq(
    (pes[144].to_int(), pes[145].to_int(), pes[146].to_int(), pes[147].to_int()),
    (0, 0, 0, 1),
  )
  assert_eq(pes[148].to_int(), 0x67)
  assert_eq(pes[149].to_int(), 0x64)
  assert_eq(pes[171].to_int(), 0x84)
  assert_eq(
    (pes[172].to_int(), pes[173].to_int(), pes[174].to_int(), pes[175].to_int()),
    (0, 0, 0, 1),
  )
  assert_eq(pes[176].to_int(), 0x68)
}

///|
async test "ts_avc_color1 留项 · SPS 体内跨包（TS 188）：固定 189 B PES 在 146 / 150 / 160 / 171 / 173 / 175 处切一刀（AF 分包、PID 0x101、重组逐字同、CC 逐包 +1、切前后字节核）→ 色彩 1/1/1/false、旧字段 64×64 / 8 / 4:2:0 / 逐行 / 10/1" {
  let pes = tvs_pes()
  tvs_layout_facts(pes)
  for c in [146, 150, 160, 171, 173, 175] {
    let (pkts, sizes) = tz_split_at(pes, [c], cc0=3, pid=0x101)
    tz_check_split(pes, pkts, sizes)
    tvs_check_cut(pes, pkts, sizes, c)
    let head : Array[Bytes] = [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(0x0100, 0, tse_pmt_es()),
    ]
    let r = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
    assert_eq(tvc_color(r), "1/1/1/false", msg="c=\{c}")
    assert_eq(tvc_old(r), "64x64/8/420/false/10/1/none", msg="c=\{c}")
  }
}

///|
async test "ts_avc_color1 留项 · SPS 体内跨包（M2TS 192）：同上六个切点，每包前加 4 B TP_extra_header → 色彩与旧字段同" {
  let pes = tvs_pes()
  for c in [146, 150, 160, 171, 173, 175] {
    let (pkts, sizes) = tz_split_at(pes, [c], cc0=3, pid=0x101)
    tz_check_split(pes, pkts, sizes)
    tvs_check_cut(pes, pkts, sizes, c)
    let head : Array[Bytes] = [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(0x0100, 0, tse_pmt_es()),
    ]
    let r = @moodiainfo.probe(
      tse_reader(tst_m2ts(tse_cat(head) + tse_cat(pkts))),
    )
    assert_eq(tvc_color(r), "1/1/1/false", msg="c=\{c}")
    assert_eq(tvc_old(r), "64x64/8/420/false/10/1/none", msg="c=\{c}")
  }
}

///|
async test "ts_avc_color1 留项 · 错误 PID 对照与断流 / 加扰反例：同六切点的包发到未映射 0x103 → 色彩 absent 且 unmapped 计数 = 包数；第 2 包 TS 加扰 / CC 跳变 → absent（切点 160）" {
  let pes = tvs_pes()
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  for c in [146, 150, 160, 171, 173, 175] {
    let (pkts, sizes) = tz_split_at(pes, [c], cc0=3, pid=0x103)
    tz_check_split(pes, pkts, sizes)
    let r = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
    assert_eq(tvc_color(r), "absent", msg="c=\{c}")
    let mut all = ""
    for t in r.tags {
      all = all + t.value + ";"
    }
    assert_true(all.contains("unmapped \{pkts.length()}"), msg="c=\{c} " + all)
  }
  // 第 2 包打断（切点 160 → 两个包，第 2 包含 SPS 尾 + 下一起始码）；TS 加扰 = b3 高 2 位（tsc）置 1
  let (pk2, sz2) = tz_split_at(pes, [160], cc0=3, pid=0x101)
  assert_eq(pk2.length(), 2)
  tz_check_split(pes, pk2, sz2)
  let scr = pk2.copy()
  scr[1] = Bytes::from_array([
      pk2[1][0],
      pk2[1][1],
      pk2[1][2],
      (pk2[1][3].to_int() | 0x80).to_byte(),
    ]) +
    pk2[1][4:188].to_owned()
  let rs = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(scr)))
  assert_eq(tvc_color(rs), "absent")
  assert_eq(tse_video(rs, 0x101).width, 0)
  let ccj = pk2.copy()
  ccj[1] = Bytes::from_array([
      pk2[1][0],
      pk2[1][1],
      pk2[1][2],
      ((pk2[1][3].to_int() & 0xF0) | ((pk2[1][3].to_int() + 2) & 0x0F)).to_byte(),
    ]) +
    pk2[1][4:188].to_owned()
  let rj = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(ccj)))
  assert_eq(tvc_color(rj), "absent")
  assert_eq(tse_video(rj, 0x101).width, 0)
}
