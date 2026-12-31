///|
/// hevc1 · 真配置头交叉验证（白盒；数据常量在 mkv_hevc_real_hvcc_wbtest.mbt，由限权 .mbtx 生成，不手抄）。
/// 样本：仓库自制 `tests/corpus/samples/hevc_mp4.mp4`（MANIFEST.md:52，81678 B，SHA256 1abe0e25…；样本不入库，需用生成脚本重建）。
/// 取法：限权 .mbtx（tools/extract_hvcc.mbtx + policy_extract_hvcc.json，只许读该样本、写 real_hvcc/）按 MP4 盒边界
/// moov>trak>mdia>minf>stbl>stsd>hvc1(VisualSampleEntry +86)>hvcC，取盒体 2438 B（real_hvcc/hvcC.bin，sha 3152d3ab…，logs/19）。
/// 这是 **MP4 的 hvcC**（= HEVCDecoderConfigurationRecord），不是 MKV；真 MKV 本批没有样本（列未验证）。
/// 第三方事实对照：记录里 SEI 数组带的 x265 参数串「input-res=320x240 … bitdepth=8 … level-idc=0 high-tier=1 … no-hrd」。
/// 手贴 2438 字节的初稿三轮都不一致（验证记录/21–25），改为 .mbtx 从 hvcC.bin 生成常量并还原比对（logs/27、验证记录/27）。
/// probe → JSON 那半在黑盒 mkv_hevc_real_test.mbt（白盒包没 import async，不能 async test）。
test "hevc1 真配置头解析：仓库自制 hevc_mp4.mp4 的 hvcC（2438 B）→ Main / 4:2:0 / 8 位 / 320×240；真头保留位与层数全过" {
  let cp = hevc_real_hvcc()
  assert_eq(cp.length(), 2438)
  // 固定头偏移：[12] level_idc 0x3c（60）、[13] f0、[15] fc、[16] fd（4:2:0）、[17] f8、[18] f8、[21] 0f（numTemporalLayers 1 / nested 1 / lengthSize 4）、[22] 4 个数组
  assert_eq(
    (
      cp[0],
      cp[1],
      cp[12],
      cp[13],
      cp[15],
      cp[16],
      cp[17],
      cp[18],
      cp[21],
      cp[22],
    ),
    (
      b'\x01', b'\x01', b'\x3C', b'\xF0', b'\xFC', b'\xFD', b'\xF8', b'\xF8', b'\x0F',
      b'\x04',
    ),
  )
  // 数组：[23] a0 VPS（24 B）/ [52] a1 SPS（42 B，长度在 [55..56]）/ [99] a2 PPS（6 B）/ [110] 27 SEI（array_completeness 0、类型 39 PREFIX_SEI，
  // numNalus 在 [111..112] = 0001、长度在 [113..114] = 0913 = 2323 B；我初写 a3 是猜的，logs/34–35 首败改正）
  assert_eq(
    (
      cp[23],
      cp[52],
      cp[56],
      cp[99],
      cp[110],
      cp[111],
      cp[112],
      cp[113],
      cp[114],
    ),
    (
      b'\xA0', b'\xA1', b'\x2A', b'\xA2', b'\x27', b'\x00', b'\x01', b'\x09', b'\x13',
    ),
  )
  // 真 SPS：42 01 头（tid+1 = 1）、r1 01（vps_id 0 / max_sub 0 / nesting 1）、r2 01（Main）；兼容 / 约束标志里的 00 00 序列带 3 个防竞争字节
  //（[64] [69] [72] = 03），去防竞争后 r13 = 3c（level 60）落在 NAL 偏移 74（我初按无防竞争算成 69，logs/37–38 首败改正）
  assert_eq(
    (cp[57], cp[58], cp[59], cp[60], cp[64], cp[69], cp[72], cp[74]),
    (b'\x42', b'\x01', b'\x01', b'\x01', b'\x03', b'\x03', b'\x03', b'\x3C'),
  )
  let info = hevcw_some(hevc_parse_config(cp))
  assert_eq(
    (info.chroma, info.bit_depth, info.width, info.height),
    (1, 8, 320, 240),
  )
  // 只验证到 bit_depth_chroma_minus8 为止：VUI / 子层 ordering / ref pic set 不读，不声称整条 SPS 已验证
}
