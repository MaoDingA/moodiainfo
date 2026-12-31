///|
// AAC ADTS 经真实 probe 入口到文本报告和 JSON：锁住容器、一条 aac 轨（profile 原名、采样率、声道）、
// 「时长 / 码率留空」的展示，以及 ID3v2 前缀 + ADTS 改报 ADTS 容器。cmd/main 只在 native 构建。

///|
/// AAC LC 44.1 kHz 立体声 200 字节帧（无 CRC）
fn adtst_frame() -> Bytes {
  b"\xFF\xF1\x50\x80\x19\x1F\xFC" + Bytes::make(193, b'\x00')
}

///|
async test "ADTS 文本报告与 JSON：两帧一致的 AAC LC——容器 ADTS、一条轨、不显示时长和码率" {
  let f = adtst_frame()
  let data = f + f + Bytes::make(16, b'\x00')
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 416L)
  inspect(
    text_report("a.aac", report),
    content=(
      #|文件：a.aac
      #|容器：ADTS
      #|文件大小：416 字节
      #|音频轨 #1  编码：aac
      #|  采样率：44100 Hz  声道数：2
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"adts\",\"label\":\"ADTS\""))
  assert_true(json.contains("\"codec\":\"aac\",\"codec_id\":null"))
  assert_true(
    json.contains(
      "\"duration\":null,\"playback_duration\":null,\"bitrate\":null,\"created\":null,\"modified\":null,\"channels\":2,\"sample_rate\":44100",
    ),
  )
}

///|
async test "ADTS 文本报告：带 CRC 的两帧认轨；ID3v2 前缀后接 ADTS 改报 ADTS，标签照收" {
  // CRC 用逐位算法独立算出（FF F0 50 80 1A 3F FC → 0x? 由测试里算），这里直接给一帧带正确 CRC 的头
  let head = b"\xFF\xF0\x50\x80\x1A\x3F\xFC"
  let mut crc = 0xFFFF
  for i in 0..<7 {
    let mut b = head[i].to_int()
    for _ in 0..<8 {
      let top = (crc >> 15) & 1
      crc = (crc << 1) & 0xFFFF
      if ((b >> 7) & 1) != top {
        crc = crc ^ 0x8005
      }
      b = (b << 1) & 0xFF
    }
  }
  let f = head +
    Bytes::from_array([(crc >> 8).to_byte(), (crc & 0xFF).to_byte()]) +
    Bytes::make(200, b'\x00')
  assert_eq(f.length(), 209)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(f + f))
  assert_eq(report.tracks.length(), 1)
  // ID3v2.3：两帧各 17 字节，标签体 34（syncsafe 0x22）；两帧正好铺满音频区间 → 源时长 2048/44100，播放时长无信令不显示
  let id3 = b"ID3\x03\x00\x00\x00\x00\x00\x22" +
    b"TIT2\x00\x00\x00\x07\x00\x00" +
    b"\x03\xE6\xA0\x87\xE9\xA2\x98" +
    b"TPE1\x00\x00\x00\x07\x00\x00" +
    b"\x00artist"
  let plain = adtst_frame()
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(id3 + plain + plain))
  inspect(
    text_report("b.aac", report),
    content=(
      #|文件：b.aac
      #|容器：ADTS
      #|文件大小：444 字节  容器时长：约 0.046 秒（2048/44100 秒）  总码率：76485 bit/s
      #|音频轨 #1  编码：aac
      #|  采样率：44100 Hz  声道数：2
      #|  每声道采样数：2048
      #|  源时长：约 0.046 秒（2048/44100 秒）  码率：68906 bit/s
      #|标签：TIT2 = 标题
      #|标签：TPE1 = artist
    ),
  )
  // 帧 + 16 字节尾巴：链铺不满，有轨无时长，文本里不出时长 / 码率行
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(plain + plain + Bytes::make(16, b'\x00')),
  )
  inspect(
    text_report("c.aac", report),
    content=(
      #|文件：c.aac
      #|容器：ADTS
      #|文件大小：416 字节
      #|音频轨 #1  编码：aac
      #|  采样率：44100 Hz  声道数：2
    ),
  )
}
