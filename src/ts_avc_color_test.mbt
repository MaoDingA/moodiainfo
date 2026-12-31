///|
// TS/M2TS 的 AVC（stream_type 0x1B）色彩：原色 / 传递 / 矩阵 / 全·有限范围黑盒：只走公开 probe。
// 口径：沿用 ts_es1 的 AVC 归属与「首个能解析的完整 SPS」取证时机——同一条 SPS 的 VUI（avc.mbt 已读 video_signal_type：video_full_range_flag、
// colour_description 的三个 H.273 代码；代码 2 = 未定义 → 不报）写回 color；与 MP4 / MKV 一致：video_signal_type 写了才报（full_range 为 Some），
// 代码 ≥ 0 原样（0 是合法码：矩阵 0 = Identity；保留码不判）、-1 / -2 → None；四项都没有 → color 整个 None。不凭分辨率 / 位深猜 HDR；
// 不跨 SPS 补拼、不跨包借流；映射撤回同步清空；旧尺寸 / 帧率 / 扫描策略 / 读量 / 槽位 / HEVC / 音频不变。
// 向量：本实现 验证记录/05b_vectors.txt（avcw_sps + avcw_vui_colour 产出，High 档 64×64、8 位、逐行、固定帧率 10/1，timing 在色彩之后）；
// 助手复用 ts_es_test.mbt（tse_* / tse_stream / tse_video / tse_pmt_es）、ts_test.mbt（tst_*）、ts_hevc2_test.mbt（tz_*）、ts_hevc_test.mbt（th_*）、
// ts_adts_test.mbt（tad_*）、ts_mpa_test.mbt（tmp_*）、ts_ac3reg_test.mbt（tar_*）、ts_hevc_slot_test.mbt（ths_*）。

///|
fn tvc(hex : String) -> Bytes {
  tst_hex(hex)
}

///|
/// BT.709 有限范围：primaries 1 / transfer 1 / matrix 1 / full_range 0
fn tvc_bt709_limited() -> Bytes {
  tvc("6764c00aacb4213602d40404050000030001000003001484")
}

///|
/// BT.2020 PQ 全范围：9 / 16 / 9 / 1
fn tvc_bt2020_pq_full() -> Bytes {
  tvc("6764c00aacb4213602dc2440250000030001000003001484")
}

///|
/// 只有 video_signal_type（无 colour_description）、有限范围
fn tvc_range_only_limited() -> Bytes {
  tvc("6764c00aacb4213602d10000030001000003001484")
}

///|
/// 只有 video_signal_type、全范围
fn tvc_range_only_full() -> Bytes {
  tvc("6764c00aacb4213602d90000030001000003001484")
}

///|
/// 未定义 / 未定义 / 矩阵 0（Identity）、全范围
fn tvc_unspec_identity0_full() -> Bytes {
  tvc("6764c00aacb4213602dc0808010000030001000003001484")
}

///|
/// 三个都未定义、有限范围
fn tvc_unspec_all_limited() -> Bytes {
  tvc("6764c00aacb4213602d40808090000030001000003001484")
}

///|
/// 代码 0 / 0 / 1、有限范围（0 原样保留，与 MKV / MP4 口径一致，不判保留码）
fn tvc_code0_limited() -> Bytes {
  tvc("6764c00aacb4213602d40000050000030001000003001484")
}

///|
/// VUI 尾部截 3 / 6 字节
fn tvc_cut(kind : Int32) -> Bytes {
  if kind == 3 {
    tvc("6764c00aacb4213602d40404050000030001000003")
  } else {
    tvc("6764c00aacb4213602d40404050000030001")
  }
}

///|
/// 轨 0x101 的 color 四项字串："p/t/m/r"，缺则 "none"
fn tvc_color(r : @moodiainfo.Report) -> String raise {
  let v = tse_video(r, 0x101)
  match v.color {
    Some(c) => {
      let p = match c.primaries {
        Some(n) => n.to_string()
        None => "none"
      }
      let t = match c.transfer {
        Some(n) => n.to_string()
        None => "none"
      }
      let m = match c.matrix {
        Some(n) => n.to_string()
        None => "none"
      }
      let fr = match c.full_range {
        Some(b) => b.to_string()
        None => "none"
      }
      p + "/" + t + "/" + m + "/" + fr
    }
    None => "absent"
  }
}

///|
/// 旧字段（尺寸 / 位深 / 色度 / 逐行 / 帧率 / 时长）字串
fn tvc_old(r : @moodiainfo.Report) -> String raise {
  let v = tse_video(r, 0x101)
  let fr = match v.frame_rate {
    Some(x) => x.num.to_string() + "/" + x.den.to_string()
    None => "none"
  }
  let il = match v.interlaced {
    Some(b) => b.to_string()
    None => "none"
  }
  v.width.to_string() +
  "x" +
  v.height.to_string() +
  "/" +
  v.bit_depth.unwrap().to_string() +
  "/" +
  tv_chroma(v.chroma_subsampling) +
  "/" +
  il +
  "/" +
  fr +
  "/" +
  (match v.duration {
    Some(d) => d.to_string()
    None => "none"
  })
}

///|
/// 文件：空包 → PAT → PMT（AVC 0x101 + 可选 HEVC 0x102 / AAC 0x110 / MPEG 0x111）→ AVC PES（含 SPS）→ 可选邻轨 PES；m2ts 可选
fn tvc_file(
  sps : Bytes,
  with_hevc~ : Bool = false,
  with_aac~ : Bool = false,
  with_mpa~ : Bool = false,
  m2ts~ : Bool = false,
) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  if with_hevc {
    streams.push((0x24, 0x102, b""))
  }
  if with_aac {
    streams.push((0x0F, 0x110, b""))
  }
  if with_mpa {
    streams.push((0x03, 0x111, b""))
  }
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)),
  ]
  let mut out = tse_cat(pkts)
  let mut cc = 3
  let vp = tse_pes(
    0xE0,
    payload=tse_annexb([
      b"\x09\x10", sps, b"\x68\xCE\x38\x80", b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(90000L),
  )
  for p in tse_split(0x101, vp, cc0=cc) {
    out = out + p
    cc = (cc + 1) & 0x0F
  }
  if with_hevc {
    for p in tse_split(0x102, th_pes(th_sps_plain64()), cc0=cc) {
      out = out + p
      cc = (cc + 1) & 0x0F
    }
  }
  if with_aac {
    for
      p in tse_split(
        0x110,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
        cc0=cc,
      ) {
      out = out + p
      cc = (cc + 1) & 0x0F
    }
  }
  if with_mpa {
    for
      p in tse_split(
        0x111,
        tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2)),
        cc0=cc,
      ) {
      out = out + p
      cc = (cc + 1) & 0x0F
    }
  }
  if m2ts {
    tst_m2ts(out)
  } else {
    out
  }
}

///|
async test "ts_avc_color1 正例 188：首个可信 SPS 的 VUI 写了 BT.709 有限范围 → color 1/1/1/false；旧字段 64×64 / 8 / 4:2:0 / 逐行 / 10/1 不变；JSON 带 color 四键；文本「原色代码：1」「传递特性代码：1」「矩阵系数代码：1」「范围：有限范围」" {
  let r = @moodiainfo.probe(tse_reader(tvc_file(tvc_bt709_limited())))
  assert_eq(tvc_color(r), "1/1/1/false")
  assert_eq(tvc_old(r), "64x64/8/420/false/10/1/none")
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"primaries\":1") || j.contains("\"primaries\": 1"),
    msg=j,
  )
  assert_true(
    j.contains("\"full_range\":false") || j.contains("\"full_range\": false"),
    msg=j,
  )
}

///|
async test "ts_avc_color1 不同代码 / 范围：BT.2020 PQ 全范围 → 9/16/9/true；只有 video_signal_type → none/none/none/false 与 …/true；未定义 ×2 + 矩阵 0（Identity，合法 0 保留）→ none/none/0/true；三个未定义 → none/none/none/false；代码 0/0/1 → 0/0/1/false（与 MKV / MP4 同口径，不判保留码）" {
  assert_eq(
    tvc_color(@moodiainfo.probe(tse_reader(tvc_file(tvc_bt2020_pq_full())))),
    "9/16/9/true",
  )
  assert_eq(
    tvc_color(@moodiainfo.probe(tse_reader(tvc_file(tvc_range_only_limited())))),
    "none/none/none/false",
  )
  assert_eq(
    tvc_color(@moodiainfo.probe(tse_reader(tvc_file(tvc_range_only_full())))),
    "none/none/none/true",
  )
  assert_eq(
    tvc_color(
      @moodiainfo.probe(tse_reader(tvc_file(tvc_unspec_identity0_full()))),
    ),
    "none/none/0/true",
  )
  assert_eq(
    tvc_color(@moodiainfo.probe(tse_reader(tvc_file(tvc_unspec_all_limited())))),
    "none/none/none/false",
  )
  assert_eq(
    tvc_color(@moodiainfo.probe(tse_reader(tvc_file(tvc_code0_limited())))),
    "0/0/1/false",
  )
}

///|
async test "ts_avc_color1 无描述 / 截断 / 换 SPS 不补拼：timing-only 的 mkt_sps（既有向量）→ color 整个 absent、旧字段照旧；VUI 尾截 3 / 6 字节 → 整条 SPS 解析不出（与 ts_es1 口径同：坏 SPS 跳过继续找，没有别的 SPS 就什么都不给）；两个 PES：第一个 SPS 带范围无代码、第二个 SPS 带代码无范围 → 只按首个可信 SPS，不跨 SPS 补拼" {
  let base = @moodiainfo.probe(
    tse_reader(tvc_file(mkt_sps(num_units=1L, time_scale=20L))),
  )
  assert_eq(tvc_color(base), "absent")
  assert_eq(tvc_old(base), "64x64/8/420/false/10/1/none")
  for k in [3, 6] {
    let r = @moodiainfo.probe(tse_reader(tvc_file(tvc_cut(k))))
    assert_eq(tvc_color(r), "absent", msg="cut\{k}")
    assert_eq(tse_video(r, 0x101).width, 0, msg="cut\{k}")
  }
  // 两个 PES：首 SPS 只有范围，次 SPS 只有代码（第二个 PES 不再补拼）
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  let mut out = tse_cat(pkts)
  let p1 = tse_pes(
    0xE0,
    payload=tse_annexb([
      b"\x09\x10",
      tvc_range_only_full(),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(90000L),
  )
  let p2 = tse_pes(
    0xE0,
    payload=tse_annexb([
      b"\x09\x10",
      tvc_bt709_limited(),
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(93600L),
  )
  for p in tse_split(0x101, p1, cc0=3) {
    out = out + p
  }
  for p in tse_split(0x101, p2, cc0=4) {
    out = out + p
  }
  let two = @moodiainfo.probe(tse_reader(out))
  assert_eq(tvc_color(two), "none/none/none/true")
}

///|
async test "ts_avc_color1 M2TS 192 与同一字节多种有效分包：BT.2020 PQ 向量（24 B）的 PES（前垫 120 B SEI → 189 B，SPS 在后半）在 PES 偏移 14 / 40 / 60 / 120 处切一刀（AF 分包、重组逐字同、CC 逐包 +1）与不切 → 结论都同；M2TS 同" {
  let m = @moodiainfo.probe(
    tse_reader(tvc_file(tvc_bt2020_pq_full(), m2ts=true)),
  )
  assert_eq(tvc_color(m), "9/16/9/true")
  let pes = tse_pes(
    0xE0,
    payload=tse_annexb([
      tse_sei(120),
      b"\x09\x10",
      tvc_bt2020_pq_full(),
      b"\x68\xCE\x38\x80",
      b"\x65\x88\x84\x00\x21",
    ]),
    len=0,
    pts=Some(90000L),
  )
  // PES 头 14 + SEI 124 + AUD 6 + SPS 28（24 + 4 起始码）+ PPS 8 + IDR 9 = 189
  assert_eq(pes.length(), 14 + 124 + 6 + 28 + 8 + 9)
  for cuts in [[14], [40], [60], [120], []] {
    let (pkts, sizes) = tz_split_at(pes, cuts, cc0=3, pid=0x101)
    tz_check_split(pes, pkts, sizes)
    let head : Array[Bytes] = [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(0x0100, 0, tse_pmt_es()),
    ]
    let r = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
    assert_eq(tvc_color(r), "9/16/9/true", msg="n=\{cuts.length()}")
    assert_eq(tvc_old(r), "64x64/8/420/false/10/1/none")
  }
}

///|
/// 长负载（SPS 落在第 2 个包）：[SEI 180][AUD][SPS 24][PPS][IDR]（各带 4 字节起始码）→ 负载 235 B → PES 249 B = 184 + 65
fn tvc_long_payload(sps : Bytes) -> Bytes {
  tse_annexb([
    tse_sei(180),
    b"\x09\x10",
    sps,
    b"\x68\xCE\x38\x80",
    b"\x65\x88\x84\x00\x21",
  ])
}

///|
async test "ts_avc_color1 反例·传输层与映射：PES 层加扰 → color absent（轨在）；TS 加扰（第 2 包，SPS 所在）→ absent；连续计数跳变（第 2 包）→ absent；PMT 换版把 0x101 改成 0x24 → 撤回（轨改 hevc、color 与尺寸全清）；包发到未映射 PID → absent" {
  let f = tvc_bt709_limited()
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tse_pmt_es()),
  ]
  let good = tse_pes(0xE0, payload=tvc_long_payload(f), len=0, pts=Some(90000L))
  assert_eq(tse_split(0x101, good, cc0=3).length(), 2)
  let scr = tse_pes(
    0xE0,
    payload=tvc_long_payload(f),
    len=0,
    pts=Some(90000L),
    pes_scramble=true,
  )
  assert_eq(
    tvc_color(
      @moodiainfo.probe(
        tse_reader(tse_cat(head) + tse_cat(tse_split(0x101, scr, cc0=3))),
      ),
    ),
    "absent",
  )
  assert_eq(
    tvc_color(
      @moodiainfo.probe(
        tse_reader(
          tse_cat(head) + tse_cat(tse_split(0x101, good, cc0=3, scramble_at=1)),
        ),
      ),
    ),
    "absent",
  )
  assert_eq(
    tvc_color(
      @moodiainfo.probe(
        tse_reader(
          tse_cat(head) + tse_cat(tse_split(0x101, good, cc0=3, cc_jump_at=1)),
        ),
      ),
    ),
    "absent",
  )
  // 对照：不打扰时长负载本身给数（证明上面三条是被打断而不是夹具本身无 SPS）
  assert_eq(
    tvc_color(
      @moodiainfo.probe(
        tse_reader(tse_cat(head) + tse_cat(tse_split(0x101, good, cc0=3))),
      ),
    ),
    "1/1/1/false",
  )
  let file = tvc_file(f)
  let v1 = tse_psi(
    0x0100,
    1,
    tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x24, 0x101, b"")]),
  )
  let rv = @moodiainfo.probe(tse_reader(file + v1))
  let v = tse_video(rv, 0x101)
  assert_eq(
    (v.codec.unwrap(), v.width, v.height, tv_chroma(v.chroma_subsampling)),
    ("hevc", 0, 0, "none"),
  )
  assert_eq(tvc_color(rv), "absent")
  let wrong = tse_split(0x103, good, cc0=3)
  assert_eq(
    tvc_color(@moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(wrong)))),
    "absent",
  )
}

///|
async test "ts_avc_color1 邻轨：AVC（带色）+ HEVC + AAC + MPEG 音频同在 → 四轨各有各的数，HEVC / AAC / MPEG 字段与本单前完全一致；HEVC 轨 color 仍 absent" {
  let r = @moodiainfo.probe(
    tse_reader(
      tvc_file(
        tvc_bt709_limited(),
        with_hevc=true,
        with_aac=true,
        with_mpa=true,
      ),
    ),
  )
  assert_eq(r.tracks.length(), 4)
  assert_eq(tvc_color(r), "1/1/1/false")
  let h = tse_video(r, 0x102)
  assert_eq(
    (h.codec.unwrap(), h.width, h.height, h.bit_depth.unwrap()),
    ("hevc", 64, 64, 8),
  )
  assert_eq(
    match h.color {
      Some(_) => "some"
      None => "absent"
    },
    "absent",
  )
  assert_eq(tad_sc(r, 0x110), "48000/2")
  assert_eq(tad_sc(r, 0x111), "44100/2")
}
