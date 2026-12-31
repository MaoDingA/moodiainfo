///|
// ts_hevc1 · TS 里 0x24 HEVC 的画面尺寸 / 位深 / 色度在 CLI 文本报告与 JSON 里（cmd/main 只在 native 构建）。
// 夹具独立于 src 测试：PAT 复用 ts_adts_report_wbtest.mbt 的 tsa_pat / tsa_section / tsc_hex / tsc_psi_packet / tsc_null_packet；
// PMT 节目 1、PCR 0x0100、流 0x24 → PID 0x0102（CRC 在本文件算）；PES（stream_id 0xE0、无 PTS、有界）负载 = 4 字节起始码 + SPS（hevcw_sps 造数器
// 产出的 plain64 向量，与本实现 src/ts_hevc_test.mbt 同字节）+ 3 字节起始码 + PPS 哑 + 4 字节起始码 + IDR 哑；一个 188 包装得下。

///|
/// PMT 节目 1：版本 0、PCR 0x0100、流 0x24 → PID 0x0102（无描述符）
fn tsh_pmt() -> Bytes {
  tsa_section(tsc_hex("02B0120001C10000E100F00024E102F000"))
}

///|
/// HEVC PES 包（PID 0x102、PUSI、afc 01）：起始码 + SPS + 起始码 + PPS + 起始码 + IDR；尾填 0xFF
fn tsh_pes_packet() -> Bytes {
  let payload = b"\x00\x00\x00\x01" +
    tsc_hex("420101014000000300b0000003000003001ea0208105eb924dac80") +
    b"\x00\x00\x01" +
    Bytes::from_array([0x44, 0x01, 0xC0, 0x00, 0x00]) +
    b"\x00\x00\x00\x01" +
    Bytes::from_array([0x26, 0x01, 0xAF, 0x06, 0x00, 0x40, 0x00])
  let lf = 3 + payload.length()
  let pes = Bytes::from_array([
      0x00,
      0x00,
      0x01,
      0xE0,
      ((lf >> 8) & 0xFF).to_byte(),
      (lf & 0xFF).to_byte(),
      0x80,
      0x00,
      0x00,
    ]) +
    payload
  let b1 = 0x40 | ((0x102 >> 8) & 0x1F)
  Bytes::from_array([0x47, b1.to_byte(), (0x102 & 0xFF).to_byte(), 0x10]) +
  pes +
  Bytes::make(184 - pes.length(), 0xFF)
}

///|
async test "ts_hevc1 CLI 文本与 JSON：TS 188、PMT 0x24 → 视频轨 hevc / stream_type 0x24，「分辨率：64 × 64 像素」「位深：8 位」「色度采样：4:2:0」；JSON width 64 / height 64 / bit_depth 8 / chroma 420；无帧率 / 时长" {
  let f = tsc_null_packet() +
    tsc_psi_packet(0x0000, tsa_pat()) +
    tsc_psi_packet(0x0100, tsh_pmt()) +
    tsh_pes_packet()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("hevc.ts", r)
  assert_true(t.contains("容器：MPEG-TS"), msg=t)
  assert_true(t.contains("编码：hevc"), msg=t)
  assert_true(t.contains("stream_type 0x24"), msg=t)
  assert_true(t.contains("分辨率：64 × 64 像素"), msg=t)
  assert_true(t.contains("位深：8 位"), msg=t)
  assert_true(t.contains("色度采样：4:2:0"), msg=t)
  assert_false(t.contains("帧率："), msg=t)
  assert_false(t.contains("时长："), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"width\":64") || j.contains("\"width\": 64"), msg=j)
  assert_true(
    j.contains("\"height\":64") || j.contains("\"height\": 64"),
    msg=j,
  )
  assert_true(
    j.contains("\"bit_depth\":8") || j.contains("\"bit_depth\": 8"),
    msg=j,
  )
}
