///|
// PS 0xBD AC-3 计时的文本报告与 JSON（ps_audio_clock1；cmd/main 只在 native 构建）：无 PSM 文件 = pack + 系统头 + 两个 0xBD 包
// （各一帧 768 B：帧头 0B77FB79144043E1 = 48 kHz / frmsizecod 20 / acmod 2）+ 终止码 → 两帧 3072 采样、源时长 3072/48000。
// 助手 psc_pack / psc_sys / psc_hex 在 ps_report_wbtest.mbt。

///|
/// 一帧 AC-3（768 B）：帧头 + 760 零
fn pscc_frame() -> Bytes {
  psc_hex("0B77FB79144043E1") + Bytes::make(760, 0x00)
}

///|
/// 0xBD PES：无时间戳头 80 00 00 + 前缀 [0x80, 1, 0x00, 0x01] + 一帧
fn pscc_pes_bd(frame : Bytes) -> Bytes {
  let body = Bytes::from_array([0x80, 0x00, 0x00, 0x80, 0x01, 0x00, 0x01]) +
    frame
  psc_hex("000001BD") +
  Bytes::from_array([
    (body.length() >> 8).to_byte(),
    (body.length() & 0xFF).to_byte(),
  ]) +
  body
}

///|
/// 无 PSM 文件：pack + 系统头 + 两个 0xBD 包 + 终止码（恰在文件尾）
fn pscc_file() -> Bytes {
  psc_pack() +
  psc_sys() +
  pscc_pes_bd(pscc_frame()) +
  pscc_pes_bd(pscc_frame()) +
  psc_hex("000001B9")
}

///|
async test "PS 0xBD AC-3 计时文本报告与 JSON（ps_audio_clock1）：音频 #189 ac3 48000 Hz 2 声道 → 「源时长：约 0.064 秒（3072/48000 秒）」「每声道采样数：3072」；JSON samples 3072、duration units 3072 / timescale 48000、bitrate 192000（声明码率）、playback_duration null、bitrate null" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(pscc_file()))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("clock1.vob", r)
  assert_true(
    t.contains("源时长：约 0.064 秒（3072/48000 秒）"),
    msg=t,
  )
  assert_true(t.contains("每声道采样数：3072"), msg=t)
  assert_false(t.contains("播放时长"), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"samples\":3072"), msg=j)
  assert_true(
    j.contains("\"duration\":{\"units\":3072,\"timescale\":48000}"),
    msg=j,
  )
  assert_true(j.contains("\"playback_duration\":null"), msg=j)
  // 声明码率：首帧头帧长 × 8 × 48000 ÷ 1536 = 192000
  assert_true(j.contains("\"bitrate\":192000"), msg=j)
}

///|
async test "PS 0xBD AC-3 计时文本报告·终止码后拼接尾数据（ps_audio_clock1）：轨照出但无「源时长」行、无「每声道采样数」行；JSON samples null、duration null" {
  let f = pscc_file() + Bytes::make(100, 0xA5)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  assert_eq(r.tracks.length(), 1)
  let t = text_report("clock2.vob", r)
  assert_false(t.contains("源时长"), msg=t)
  assert_false(t.contains("每声道采样数"), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"samples\":null"), msg=j)
  assert_true(j.contains("\"duration\":null"), msg=j)
}
