///|
/// hevc1 · 真配置头经公开 probe 的黑盒测试（数据常量在 mkv_hevc_real_hvcc_test.mbt，由限权 .mbtx 生成）。
/// 真配置头放进 MKV 轨（CodecID V_MPEGH/ISO/HEVC）→ JSON 与 x265 参数串 input-res=320x240 / bitdepth=8 一致；
/// 不猜的东西（帧率 / 隔行 / 色彩）仍空。真 MKV 本批没有样本：这里只是把真 hvcC 当 CodecPrivate 用，列「真配置头已核、真 MKV 未验证」。
async test "hevc1 真配置头 → probe：hevc / 320×240 / 8 位 / 4:2:0 / Main@L2；VUI 的 field_seq 判逐行、范围 limited；帧率为空；容器显式值仍优先" {
  let cp = hevc_real_hvcc()
  assert_eq(cp.length(), 2438)
  let data = mkbt_min_file(
    mkbt_track(1L, 1L, b"V_MPEGH/ISO/HEVC", mkbt_codec_private(cp)) +
    mkbt_hevc_track(2L, cp, wh=Some((100L, 50L)), bpc=Some(10L)),
  )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.tracks.length(), 2)
  let v = mkbt_video_of(report, 0)
  assert_eq((v.width, v.height, v.bit_depth), (320, 240, Some(8)))
  assert_eq(avcb_chroma(v), "420")
  assert_true(v.frame_rate is None)
  // 真 SPS 的 VUI 写了 field_seq_flag = 0（编码图像为帧）→ 逐行；video_signal_type 没写色彩描述 → 只有范围
  assert_eq(v.interlaced, Some(false))
  assert_eq(
    v.color,
    Some({
      primaries: None,
      transfer: None,
      matrix: None,
      full_range: Some(false),
    }),
  )
  assert_eq(
    (v.profile, v.level, v.tier),
    (Some("Main"), Some("2"), Some("Main")),
  )
  let v2 = mkbt_video_of(report, 1)
  assert_eq((v2.width, v2.height, v2.bit_depth), (100, 50, Some(10)))
  let json = report.to_json_string()
  assert_eq(json.contains("\"codec\": \"hevc\""), true)
  assert_eq(json.contains("\"width\": 320"), true)
  assert_eq(json.contains("\"height\": 240"), true)
  assert_eq(json.contains("\"bit_depth\": 8"), true)
  // 真 hvcC 截在固定头 / 截在 SPS 体 → 轨照报、字段空、不崩
  let bad = mkbt_min_file(
    mkbt_track(
      3L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_codec_private(cp[:12].to_owned()),
    ) +
    mkbt_track(
      4L,
      1L,
      b"V_MPEGH/ISO/HEVC",
      mkbt_codec_private(cp[:80].to_owned()),
    ),
  )
  let r2 = @moodiainfo.probe(@moodiainfo.memory_reader(bad))
  assert_eq(r2.tracks.length(), 2)
  for i in 0..<2 {
    assert_eq(
      (mkbt_video_of(r2, i).width, mkbt_video_of(r2, i).bit_depth),
      (0, None),
    )
  }
}
