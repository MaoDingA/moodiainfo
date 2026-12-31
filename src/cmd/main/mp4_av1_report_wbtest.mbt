///|
// MP4 av01 + av1C 的文本报告与 JSON（mp4av1_1；cmd/main 只在 native 构建）。记录体是 av1_8bit 真样本的 17 字节字面量
// （AV1CodecConfigurationRecord，与 mkv_av1_test 同源），不带来编码器参数。助手 stc_* 在 mp4_stts_report_wbtest.mbt / mp4_colr_report_wbtest.mbt。

///|
/// 手算 av1C 体（av1_8bit：marker·version 0x81、profile 0、level 0、8 位 4:2:0、full_range 0）
fn stc_av1c_body() -> Bytes {
  Bytes::from_array([
    b'\x81', b'\x00', b'\x0C', b'\x00', b'\x0A', b'\x0B', b'\x02', b'\x00', b'\x00',
    b'\x05', b'\x15', b'\x7F', b'\xFC', b'\x02', b'\xF8', b'\x00', b'\x40',
  ])
}

///|
/// 一条 av01 视频轨（stsd 首条目 = av01 + 自定子盒；stsc 描述索引 1）+ mdat
fn stc_av01_file(children : Bytes) -> Bytes {
  let entry = stc_box(
    b"av01",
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
async test "MP4 av1C 文本报告与 JSON（mp4av1_1）：av01 + av1C → 「编码：av1」「位深：8 位」「色度采样：4:2:0」、JSON codec av1 / bit_depth 8 / chroma 420 / full_range false、primaries null（真样本无色彩描述）；没有 av1C → 无位深行、codec 仍 av1" {
  let av1c = stc_box(b"av1C", stc_av1c_body())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(stc_av01_file(av1c)))
  let t = text_report("a1.mp4", r)
  assert_true(t.contains("编码：av1"))
  assert_true(t.contains("位深：8 位"))
  assert_true(t.contains("色度采样：4:2:0"))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"codec\": \"av1\"") || j.contains("\"codec\":\"av1\""),
  )
  assert_true(j.contains("\"bit_depth\": 8") || j.contains("\"bit_depth\":8"))
  assert_true(
    j.contains("\"full_range\": false") || j.contains("\"full_range\":false"),
  )
  match r.tracks[0] {
    Video(v) => {
      assert_eq((v.bit_depth, v.codec), (Some(8), Some("av1")))
      assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
      assert_eq(
        v.color,
        Some({
          primaries: None,
          transfer: None,
          matrix: None,
          full_range: Some(false),
        }),
      )
    }
    _ => fail("应视频轨")
  }
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(stc_av01_file(b"")))
  let t0 = text_report("a0.mp4", r0)
  assert_false(t0.contains("位深："))
  assert_true(t0.contains("编码：av1"))
  match r0.tracks[0] {
    Video(v) =>
      assert_eq(
        (v.bit_depth, v.chroma_subsampling, v.color),
        (None, None, None),
      )
    _ => fail("应视频轨")
  }
}
