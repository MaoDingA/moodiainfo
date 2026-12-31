///|
// AC-3 / E-AC-3 文本报告与 JSON 的 CLI 用例（ac3wire1；cmd/main 只在 native 构建）。
// 夹具独立手排：AC-3 48k 码 16 四帧（512 × 4 = 2048、acmod 2 → 2 声道）+ ID3v1 尾标（genre 0）；
// E-AC-3 独立 512 + 依赖 400 + 独立 512（声道 null）。不复用 ac3_test / ac3_wbtest 的字节，值按规范含义独立算。

///|
fn ac3c_ac3_frame(code : Int32, frame_len : Int32) -> Bytes {
  Bytes::from_array([0x0B, 0x77, 0x00, 0x00, code.to_byte(), 0x40, 0x40, 0x00]) +
  Bytes::make(frame_len - 8, 0)
}

///|
fn ac3c_eac3_sub(strmtyp : Int32, frmsiz : Int32) -> Bytes {
  Bytes::from_array([
    0x0B,
    0x77,
    ((strmtyp << 6) | (frmsiz >> 8)).to_byte(),
    (frmsiz & 0xFF).to_byte(),
    0x34,
    0x80,
    0x00,
  ]) +
  Bytes::make((frmsiz + 1) * 2 - 7, 0)
}

///|
async test "AC-3 CLI 文本报告：容器 AC-3、文件大小 + 容器时长 + 总码率、音频轨 ac3 采样率 / 声道 / 源时长 / 码率、ID3v1 标签；无播放时长 / 帧率 / 位深" {
  let f = ac3c_ac3_frame(16, 512) +
    ac3c_ac3_frame(16, 512) +
    ac3c_ac3_frame(16, 512) +
    ac3c_ac3_frame(16, 512) +
    b"TAG" +
    Bytes::make(125, 0)
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("four.ac3", r)
  assert_true(t.contains("容器：AC-3"))
  assert_true(
    t.contains(
      "文件大小：2176 字节  容器时长：约 0.128 秒（6144/48000 秒）  总码率：136000 bit/s",
    ),
  )
  assert_true(t.contains("音频轨 #1  编码：ac3"))
  assert_true(
    t.contains(
      "源时长：约 0.128 秒（6144/48000 秒）  码率：128000 bit/s",
    ),
  )
  assert_true(t.contains("采样率：48000 Hz  声道数：2"))
  assert_true(t.contains("标签：ID3v1.GENRE = 0"))
  assert_false(t.contains("播放时长："))
  assert_false(t.contains("帧率："))
  assert_false(t.contains("位深："))
}

///|
async test "E-AC-3 CLI JSON（--json 出口）：kind e_ac3 / label E-AC-3、duration 对象、bitrate、轨 kind audio codec eac3 channels null、file_size；文本里没有声道数行" {
  let f = ac3c_eac3_sub(0, 255) + ac3c_eac3_sub(1, 199) + ac3c_eac3_sub(0, 255)
  let r = probe_report(@moodiainfo.memory_reader(f), json=true)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"e_ac3\",\"label\":\"E-AC-3\""))
  assert_true(j.contains("\"file_size\":1424"))
  assert_true(j.contains("\"duration\":{\"units\":3072,\"timescale\":48000}"))
  assert_true(j.contains("\"bitrate\":178000"))
  assert_true(
    j.contains(
      "\"kind\":\"audio\",\"id\":1,\"codec\":\"eac3\",\"codec_id\":null,\"title\":null,\"language\":null",
    ),
  )
  assert_true(j.contains("\"channels\":null,\"sample_rate\":48000"))
  assert_false(j.contains("\"frame_rate\""))
  let t = text_report("three.ec3", r)
  assert_true(t.contains("容器：E-AC-3"))
  assert_false(t.contains("声道数："))
}
