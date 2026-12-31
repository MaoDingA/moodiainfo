///|
// MP4 avcC / hvcC → 位深 / 色度 / 尺寸 的文本报告与 JSON（mp4vc1；cmd/main 只在 native 构建）。hvcC 用黑盒同形的手算字节
// （固定头 23 + SPS 数组 + PPS 数组，64×64 / 8 位 / 4:2:0），不带来编码器参数或 SEI。助手 stc_* 在 mp4_stts_report_wbtest.mbt /
// mp4_colr_report_wbtest.mbt。

///|
/// 手算 hvcC 体（与 mkbt_hevc_record(mkbt_hevc_sps1()) 同字节）
fn stc_hvcc_body() -> Bytes {
  stc_zeros(0) +
  Bytes::from_array([
    b'\x01', b'\x01', b'\x40', b'\x00', b'\x00', b'\x00', b'\xB0', b'\x00', b'\x00',
    b'\x00', b'\x00', b'\x00', b'\x1E', b'\xF0', b'\x00', b'\xFC', b'\xFD', b'\xF8',
    b'\xF8', b'\x00', b'\x00', b'\x0F', b'\x02', b'\xA1', b'\x00', b'\x01', b'\x00',
    b'\x1B', b'\x42', b'\x01', b'\x01', b'\x01', b'\x40', b'\x00', b'\x00', b'\x03',
    b'\x00', b'\xB0', b'\x00', b'\x00', b'\x03', b'\x00', b'\x00', b'\x03', b'\x00',
    b'\x1E', b'\xA0', b'\x20', b'\x81', b'\x05', b'\xEB', b'\x92', b'\x4D', b'\xAC',
    b'\x80', b'\xA2', b'\x00', b'\x01', b'\x00', b'\x03', b'\x44', b'\x01', b'\x80',
  ])
}

///|
/// 一条 hvc1 视频轨（stsd 首条目 = hvc1 + 自定子盒；stsc 描述索引 1）+ mdat
fn stc_hvc_file(children : Bytes) -> Bytes {
  let entry = stc_box(
    b"hvc1",
    stc_zeros(24) + stc_zeros(4) + stc_zeros(50) + children,
  )
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(50) + stc_b32(1),
  )
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(0))
  let stbl = stc_box(b"stbl", stsd + stsc + stco)
  let mdia = stc_box(
    b"mdia",
    stc_box(
      b"mdhd",
      stc_zeros(4) +
      stc_zeros(8) +
      stc_b32(1000) +
      stc_b32(1000) +
      stc_b16v(0x55C4) +
      stc_zeros(2),
    ) +
    stc_box(
      b"hdlr",
      stc_zeros(4) + stc_zeros(4) + b"vide" + stc_zeros(12) + b"\x00",
    ) +
    stc_box(b"minf", stbl),
  )
  let tkhd = stc_box(
    b"tkhd",
    stc_b32(3) +
    stc_zeros(8) +
    stc_b32(1) +
    stc_zeros(4) +
    stc_b32(1000) +
    stc_zeros(8) +
    stc_zeros(8) +
    stc_zeros(36) +
    stc_b32(0) +
    stc_b32(0),
  )
  let mvhd = stc_box(
    b"mvhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(1000) +
    stc_b32(1000) +
    stc_b32(0x00010000) +
    stc_b16(0x0100) +
    stc_b16(0) +
    stc_zeros(8) +
    stc_zeros(36) +
    stc_zeros(24) +
    stc_b32(2),
  )
  stc_box(b"ftyp", b"isom" + stc_zeros(12)) +
  stc_box(b"moov", mvhd + stc_box(b"trak", tkhd + mdia))
}

///|
async test "MP4 hvcC 文本报告与 JSON（mp4vc1）：hvc1 条目 0×0 + hvcC → 「尺寸：64x64」「位深：8 位」「色度采样：4:2:0」、JSON width 64 / bit_depth 8 / chroma 420；没有配置盒 → 尺寸 0x0、无位深行" {
  let hvcc = stc_box(b"hvcC", stc_hvcc_body())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(stc_hvc_file(hvcc)))
  let t = text_report("v1.mp4", r)
  assert_true(t.contains("位深：8 位"))
  assert_true(t.contains("色度采样：4:2:0"))
  assert_true(r.to_json_string(indent=0).contains("\"bit_depth\":8"))
  match r.tracks[0] {
    Video(v) => {
      assert_eq((v.width, v.height), (64, 64))
      assert_eq(v.bit_depth, Some(8))
      assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
    }
    _ => fail("应视频轨")
  }
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(stc_hvc_file(b"")))
  assert_false(text_report("v0.mp4", r0).contains("位深："))
  match r0.tracks[0] {
    Video(v) => assert_eq((v.width, v.height, v.bit_depth), (0, 0, None))
    _ => fail("应视频轨")
  }
}
