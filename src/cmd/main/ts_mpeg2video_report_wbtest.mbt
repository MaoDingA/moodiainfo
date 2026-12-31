///|
// ts_mpeg2video1 · TS 里 0x02 MPEG-2 视频的宽高在 CLI 文本报告与 JSON 里（cmd/main 只在 native 构建）。
// 夹具独立于 src 测试：PAT 复用 ts_adts_report_wbtest.mbt 的 tsa_pat / tsa_section / tsc_hex / tsc_psi_packet / tsc_null_packet；
// PMT 节目 1、PCR 0x0100、流 0x02 → PID 0x0101（CRC 在本文件算）；PES（stream_id 0xE0、有界、PTS 90000）负载 = 序列头 720×576（按位写：
// 00 00 01 B3 2D 02 40 23 FF FF E1 18 + 扩展 00 00 01 B5 14 8A 00 01 00 00）+ GOP 头 + 图像头 → 一个 188 包装得下。
// 序列头 12 B 手算（与 ps_video_test 的 psv_seq_hdr 同算法：b4 = w >> 4、b5 = (w & 0xF) << 4 | h >> 8、b6 = h & 0xFF）：
// b4 = 720 >> 4 = 0x2D；b5 = (720 & 0xF = 0) << 4 | 576 >> 8 = 0x02；b6 = 576 & 0xFF = 0x40；b7 = aspect 2 | frc 3 = 0x23；b8–9 = FF FF（bit_rate 全 1）；
// b10 = 码率低 2 位 11（0xC0）| marker 1（bit5 = 0x20）| vbv 35 = 0b0000100110 高 5 位 00001 = 0xE1；
// b11 = vbv 低 5 位 00011（bit7–3 = 0x18）| constrained 0 | load 00 = 0x18。
//（初版两回手算错：02 D0 23 按十六进制位切 → aspect 15 被拒；02 02 40 把 12 位宽写成了 32。最后按 psv_seq_hdr 的算法核对）
// 扩展 10 B：00 00 01 B5 | ident 1 + profile 4 = 0x14 | progressive 1 / chroma 01 / h_ext 0 = 0x8A | v_ext 0 = 0x00 | marker 1 = 0x01 | 00 00。

///|
/// PMT 节目 1：版本 0、PCR 0x0100、流 0x02 → PID 0x0101（无描述符）
fn tmgc_pmt() -> Bytes {
  tsa_section(tsc_hex("02B0120001C10000E100F00002E101F000"))
}

///|
/// PES 包（PID 0x0101、PUSI、有界、PTS 90000）
fn tmgc_pes_packet() -> Bytes raise {
  let payload = tsc_hex("000001B32D024023FFFFE118") +
    tsc_hex("000001B5148A00010000") +
    tsc_hex("000001B800000800") +
    tsc_hex("00000100000100")
  let body = Bytes::from_array([0x80, 0x80, 0x05, 0x21, 0x00, 0x05, 0xBF, 0x91]) +
    payload
  let pes = Bytes::from_array([
      0x00,
      0x00,
      0x01,
      0xE0,
      ((body.length() >> 8) & 0xFF).to_byte(),
      (body.length() & 0xFF).to_byte(),
    ]) +
    body
  assert_true(pes.length() <= 184, msg="pes \{pes.length()}")
  Bytes::from_array([0x47, 0x41, 0x01, 0x10]) +
  pes +
  Bytes::make(184 - pes.length(), 0xFF)
}

///|
async test "ts_mpeg2video1 CLI 文本与 JSON：TS 188、PMT 0x02 → 视频轨 mpeg2video / stream_type 0x02，「分辨率：720 × 576 像素」；JSON width 720 / height 576；无帧率 / 时长 / 码率 / 色度行" {
  let f = tsc_null_packet() +
    tsc_psi_packet(0x0000, tsa_pat()) +
    tsc_psi_packet(0x0100, tmgc_pmt()) +
    tmgc_pes_packet()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("mpeg2.ts", r)
  assert_true(t.contains("容器：MPEG-TS"), msg=t)
  assert_true(t.contains("编码：mpeg2video"), msg=t)
  assert_true(t.contains("stream_type 0x02"), msg=t)
  assert_true(t.contains("分辨率：720 × 576 像素"), msg=t)
  assert_false(t.contains("帧率："), msg=t)
  assert_false(t.contains("时长："), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"width\":720") || j.contains("\"width\": 720"),
    msg=j,
  )
  assert_true(
    j.contains("\"height\":576") || j.contains("\"height\": 576"),
    msg=j,
  )
  assert_true(
    j.contains("\"chroma_subsampling\":null") ||
    j.contains("\"chroma_subsampling\": null"),
    msg=j,
  )
  assert_true(
    j.contains("\"frame_rate\":null") || j.contains("\"frame_rate\": null"),
    msg=j,
  )
}
