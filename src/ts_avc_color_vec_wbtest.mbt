///|
// ts_avc_color1 黑盒向量生成（一次性、只在本实现跑）：用既有白盒造数器 avcw_sps + avcw_vui_colour（avc_wbtest.mbt）产出本单黑盒测试要嵌的 SPS NAL 十六进制，
// 这里只打印；黑盒测试里嵌常量并注明出处。每个向量都带 timing（1 / 20 fixed）以便同时核旧字段（尺寸 / 位深 / 帧率）不受影响。

///|
fn tvc_hex(b : Bytes) -> String {
  wav_hex(b[0:b.length()])
}

///|
/// 造一条带 VUI 色彩的 SPS NAL（含 0x67 头）：64×64 High 档、8 位、逐行、固定帧率 10/1
fn tvc_nal(
  full_range~ : Bool = false,
  primaries~ : Int32 = 1,
  transfer~ : Int32 = 1,
  matrix~ : Int32 = 1,
  with_desc~ : Bool = true,
  cut~ : Int32 = 0,
) -> Bytes {
  let sps = avcw_sps(
    profile=100,
    vui=Some(
      avcw_vui_colour(
        full_range~,
        primaries~,
        transfer~,
        matrix~,
        with_desc~,
        timing_after=true,
      ),
    ),
  )
  let full = avcw_nal(sps)
  if cut > 0 {
    full[0:full.length() - cut].to_owned()
  } else {
    full
  }
}

///|
test "ts_avc_color1 向量打印：avcw_sps + avcw_vui_colour 各参数的 SPS NAL 十六进制" {
  println("VEC bt709_limited \{tvc_hex(tvc_nal())}")
  println(
    "VEC bt2020_pq_full \{tvc_hex(tvc_nal(full_range=true, primaries=9, transfer=16, matrix=9))}",
  )
  println("VEC range_only_limited \{tvc_hex(tvc_nal(with_desc=false))}")
  println(
    "VEC range_only_full \{tvc_hex(tvc_nal(with_desc=false, full_range=true))}",
  )
  println(
    "VEC unspec_unspec_identity0_full \{tvc_hex(tvc_nal(full_range=true, primaries=2, transfer=2, matrix=0))}",
  )
  println(
    "VEC unspec_all_limited \{tvc_hex(tvc_nal(primaries=2, transfer=2, matrix=2))}",
  )
  println(
    "VEC code0_0_1_limited \{tvc_hex(tvc_nal(primaries=0, transfer=0, matrix=1))}",
  )
  println("VEC vui_cut3 \{tvc_hex(tvc_nal(cut=3))}")
  println("VEC vui_cut6 \{tvc_hex(tvc_nal(cut=6))}")
  // 白盒交叉核：各向量过 avc_parse_sps 的色彩字段
  let a = avc_parse_sps(tvc_nal()).unwrap()
  assert_eq(
    (a.primaries, a.transfer, a.matrix, a.full_range),
    (1, 1, 1, Some(false)),
  )
  let b = avc_parse_sps(
    tvc_nal(full_range=true, primaries=9, transfer=16, matrix=9),
  ).unwrap()
  assert_eq(
    (b.primaries, b.transfer, b.matrix, b.full_range),
    (9, 16, 9, Some(true)),
  )
  let c = avc_parse_sps(tvc_nal(with_desc=false)).unwrap()
  assert_eq(
    (c.primaries, c.transfer, c.matrix, c.full_range),
    (-1, -1, -1, Some(false)),
  )
  let d = avc_parse_sps(
    tvc_nal(full_range=true, primaries=2, transfer=2, matrix=0),
  ).unwrap()
  assert_eq(
    (d.primaries, d.transfer, d.matrix, d.full_range),
    (-2, -2, 0, Some(true)),
  )
  let e = avc_parse_sps(tvc_nal(primaries=2, transfer=2, matrix=2)).unwrap()
  assert_eq(
    (e.primaries, e.transfer, e.matrix, e.full_range),
    (-2, -2, -2, Some(false)),
  )
  let f = avc_parse_sps(tvc_nal(primaries=0, transfer=0, matrix=1)).unwrap()
  assert_eq(
    (f.primaries, f.transfer, f.matrix, f.full_range),
    (0, 0, 1, Some(false)),
  )
  assert_true(avc_parse_sps(tvc_nal(cut=3)) is None)
  assert_true(avc_parse_sps(tvc_nal(cut=6)) is None)
  // 帧率 / 尺寸也核一遍（旧字段不受 VUI 色彩影响）
  assert_eq(
    (
      a.width,
      a.height,
      a.bit_depth,
      a.frame_rate.unwrap().num.to_string() +
      "/" +
      a.frame_rate.unwrap().den.to_string(),
    ),
    (64, 64, 8, "10/1"),
  )
}
