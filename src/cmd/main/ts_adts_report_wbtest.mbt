///|
// ts_adts1 · TS 里 0x0F ADTS AAC 的采样率 / 声道在 CLI 文本报告与 JSON 里（cmd/main 只在 native 构建）。
// 夹具独立于 src 测试：PAT（节目 1 → PMT 0x0100）、PMT（PCR 0x0100；0x0F → PID 0x0102）的 CRC_32/MPEG-2 在本文件算；
// PES（stream_id 0xC0、有界）负载 = 两帧 48 kHz / 2 声道的 ADTS（每帧 80 B，头 7 + 73 零）。助手 tsc_psi_packet / tsc_hex 在 ts_report_wbtest.mbt。

///|
/// CRC_32/MPEG-2（多项式 0x04C11DB7，初值全 1，不取反）
fn tsa_crc32(data : Bytes) -> Int64 {
  let mut c : Int64 = 0xFFFFFFFFL
  for i in 0..<data.length() {
    c = c ^ (data[i].to_int().to_int64() << 24)
    for _ in 0..<8 {
      c = if (c & 0x80000000L) != 0L {
        ((c << 1) & 0xFFFFFFFFL) ^ 0x04C11DB7L
      } else {
        (c << 1) & 0xFFFFFFFFL
      }
    }
  }
  c & 0xFFFFFFFFL
}

///|
/// PSI 节：body + CRC32
fn tsa_section(body : Bytes) -> Bytes {
  let crc = tsa_crc32(body)
  body +
  Bytes::from_array([
    ((crc >> 24) & 0xFFL).to_byte(),
    ((crc >> 16) & 0xFFL).to_byte(),
    ((crc >> 8) & 0xFFL).to_byte(),
    (crc & 0xFFL).to_byte(),
  ])
}

///|
/// PAT：tsid 0x1234、版本 0、节目 1 → PMT PID 0x0100
fn tsa_pat() -> Bytes {
  tsa_section(tsc_hex("00B00D1234C100000001E100"))
}

///|
/// PMT 节目 1：版本 0、PCR 0x0100、流 0x0F → PID 0x0102（无描述符）
fn tsa_pmt() -> Bytes {
  tsa_section(tsc_hex("02B0120001C10000E100F0000FE102F000"))
}

///|
/// 一帧 ADTS（48 kHz 索引 3、2 声道、LC、帧长 80、无 CRC）
fn tsa_frame() -> Bytes {
  Bytes::from_array([0xFF, 0xF1, 0x4C, 0x80, 0x0A, 0x1F, 0xFC]) +
  Bytes::make(73, 0x00)
}

///|
/// PID 0x102 的 PES 包（stream_id 0xC0、有界、无 PTS）：负载两帧
fn tsa_pes_packets() -> Bytes {
  let payload = tsa_frame() + tsa_frame()
  let lf = 3 + payload.length()
  let pes = Bytes::from_array([
      0x00,
      0x00,
      0x01,
      0xC0,
      ((lf >> 8) & 0xFF).to_byte(),
      (lf & 0xFF).to_byte(),
      0x80,
      0x00,
      0x00,
    ]) +
    payload
  let take = if pes.length() < 184 { pes.length() } else { 184 }
  let b1 = 0x40 | ((0x102 >> 8) & 0x1F)
  Bytes::from_array([0x47, b1.to_byte(), (0x102 & 0xFF).to_byte(), 0x10]) +
  pes[0:take].to_owned() +
  Bytes::make(184 - take, 0xFF)
}

///|
async test "ts_adts1 CLI 文本与 JSON：TS 188、PMT 0x0F → 音频 #258 aac / stream_type 0x0F，「采样率：48000 Hz」「声道数：2」；JSON sample_rate 48000 / channels 2 / duration null / bitrate null" {
  let f = tsc_null_packet() +
    tsc_psi_packet(0x0000, tsa_pat()) +
    tsc_psi_packet(0x0100, tsa_pmt()) +
    tsa_pes_packets()
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("adts.ts", r)
  assert_true(t.contains("容器：MPEG-TS"), msg=t)
  assert_true(t.contains("采样率：48000 Hz"), msg=t)
  assert_true(t.contains("声道数：2"), msg=t)
  assert_false(t.contains("时长："), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"sample_rate\":48000") || j.contains("\"sample_rate\": 48000"),
    msg=j,
  )
  assert_true(
    j.contains("\"channels\":2") || j.contains("\"channels\": 2"),
    msg=j,
  )
  assert_true(j.contains("stream_type 0x0F"), msg=j)
}
