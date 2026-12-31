///|
// ts_avc_color1 · TS 里 0x1B AVC 的 VUI 色彩在 CLI 文本报告与 JSON 里（cmd/main 只在 native 构建）。
// 夹具独立于 src 测试：PAT 复用 ts_adts_report_wbtest.mbt 的 tsa_pat / tsa_section / tsc_hex / tsc_psi_packet / tsc_null_packet；
// PMT 节目 1、PCR 0x0100、流 0x1B → PID 0x0101（CRC 在本文件算）；PES（stream_id 0xE0、无界、PTS 90000）负载 = AUD + BT.709 有限范围 SPS（24 B，本实现
// 验证记录/05b_vectors.txt 的 bt709_limited）+ PPS + IDR → 一个 188 包装得下。

///|
/// PMT 节目 1：版本 0、PCR 0x0100、流 0x1B → PID 0x0101（无描述符）
fn tvc_pmt() -> Bytes {
  tsa_section(tsc_hex("02B0120001C10000E100F0001BE101F000"))
}

///|
/// PES 包（PID 0x0101、PUSI、无界、PTS 90000 = 21 00 05 BF 91）
fn tvc_pes_packet() -> Bytes raise {
  let payload = tsc_hex("000000010910") +
    tsc_hex("000000016764c00aacb4213602d40404050000030001000003001484") +
    tsc_hex("0000000168CE3880") +
    tsc_hex("000000016588840021")
  let pes = Bytes::from_array([
      0x00, 0x00, 0x01, 0xE0, 0x00, 0x00, 0x80, 0x80, 0x05, 0x21, 0x00, 0x05, 0xBF,
      0x91,
    ]) +
    payload
  assert_true(pes.length() <= 184, msg="pes \{pes.length()}")
  // PID 0x0101 = b1 0x41（PUSI 0x40 | 0x01）+ b2 0x01；b3 0x11 = afc 01 + cc 1（初版写成 0x01 = afc 00 非法 → 包被记 error）
  Bytes::from_array([0x47, 0x41, 0x01, 0x11]) +
  pes +
  Bytes::make(184 - pes.length(), 0xFF)
}

///|
async test "ts_avc_color1 CLI 文本与 JSON：TS 188、PMT 0x1B → 视频轨 h264，「原色代码：1」「传递特性代码：1」「矩阵系数代码：1」「范围：有限范围」；JSON color 四键 1 / 1 / 1 / false" {
  let f = tsc_null_packet() +
    tsc_psi_packet(0x0000, tsa_pat()) +
    tsc_psi_packet(0x0100, tvc_pmt()) +
    tvc_pes_packet()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let j0 = r.to_json_string(indent=0)
  assert_eq(r.tracks.length(), 1, msg=j0)
  let t = text_report("avc_color.ts", r)
  assert_true(t.contains("容器：MPEG-TS"), msg=t)
  assert_true(t.contains("编码：h264"), msg=t)
  assert_true(t.contains("原色代码：1"), msg=t)
  assert_true(t.contains("传递特性代码：1"), msg=t)
  assert_true(t.contains("矩阵系数代码：1"), msg=t)
  assert_true(t.contains("范围：有限范围"), msg=t)
  assert_false(t.contains("母版"), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"primaries\":1") || j.contains("\"primaries\": 1"),
    msg=j,
  )
  assert_true(
    j.contains("\"transfer\":1") || j.contains("\"transfer\": 1"),
    msg=j,
  )
  assert_true(j.contains("\"matrix\":1") || j.contains("\"matrix\": 1"), msg=j)
  assert_true(
    j.contains("\"full_range\":false") || j.contains("\"full_range\": false"),
    msg=j,
  )
}
