///|
// ts_mpa1 · TS 里 0x03 MPEG-1 音频的采样率 / 声道数在 CLI 文本报告与 JSON 里（cmd/main 只在 native 构建）。
// 夹具独立于 src 测试：PAT 复用 ts_adts_report_wbtest.mbt 的 tsa_pat / tsa_section / tsc_hex / tsc_psi_packet / tsc_null_packet；
// PMT 节目 1、PCR 0x0100、流 0x03 → PID 0x0110（CRC 在本文件算）；PES（stream_id 0xC0、有界 842、PTS 90000）负载 = 两帧 MPEG-1 Layer III
// 44100 立体声 128k（FF FB 90 00 + 413 零 = 417 B × 2）→ 5 个 188 包（184/184/184/184/112，首包 PUSI，cc 0–4）。

///|
/// PMT 节目 1：版本 0、PCR 0x0100、流 0x03 → PID 0x0110（无描述符）
fn tmh_pmt() -> Bytes {
  tsa_section(tsc_hex("02B0120001C10000E100F00003E110F000"))
}

///|
/// 一帧（417 B）
fn tmh_frame() -> Bytes {
  tsc_hex("FFFB9000") + Bytes::make(413, 0x00)
}

///|
/// PES 包：有界、带 PTS 90000，按 184 切包，首包 PUSI，cc 从 0 起
fn tmh_pes_packets() -> Bytes raise {
  let payload = tmh_frame() + tmh_frame()
  let lf = 3 + 5 + payload.length()
  let pes = Bytes::from_array([
      0x00,
      0x00,
      0x01,
      0xC0,
      ((lf >> 8) & 0xFF).to_byte(),
      (lf & 0xFF).to_byte(),
      0x80,
      0x80,
      0x05,
      0x21,
      0x00,
      0x05,
      0xBF,
      0x91,
    ]) +
    payload
  let mut out = b""
  let mut off = 0
  let mut cc = 0
  while off < pes.length() {
    let take = if pes.length() - off < 184 { pes.length() - off } else { 184 }
    let b1 = (if off == 0 { 0x40 } else { 0 }) | ((0x110 >> 8) & 0x1F)
    let pkt = Bytes::from_array([
        0x47,
        b1.to_byte(),
        (0x110 & 0xFF).to_byte(),
        (0x10 | (cc & 0x0F)).to_byte(),
      ]) +
      pes[off:off + take].to_owned() +
      Bytes::make(184 - take, 0xFF)
    out = out + pkt
    off = off + take
    cc = cc + 1
  }
  assert_eq(cc, 5)
  out
}

///|
async test "ts_mpa1 CLI 文本与 JSON：TS 188、PMT 0x03 → 音频轨 mpeg1audio / stream_type 0x03，「采样率：44100 Hz」「声道数：2」；JSON sample_rate 44100 / channels 2；无时长 / 码率" {
  let f = tsc_null_packet() +
    tsc_psi_packet(0x0000, tsa_pat()) +
    tsc_psi_packet(0x0100, tmh_pmt()) +
    tmh_pes_packets()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("mpa.ts", r)
  assert_true(t.contains("容器：MPEG-TS"), msg=t)
  assert_true(t.contains("编码：mpeg1audio"), msg=t)
  assert_true(t.contains("stream_type 0x03"), msg=t)
  assert_true(t.contains("采样率：44100 Hz"), msg=t)
  assert_true(t.contains("声道数：2"), msg=t)
  assert_false(t.contains("时长："), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"sample_rate\":44100") || j.contains("\"sample_rate\": 44100"),
    msg=j,
  )
  assert_true(
    j.contains("\"channels\":2") || j.contains("\"channels\": 2"),
    msg=j,
  )
}
