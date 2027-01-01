///|
// MP3 经真实 probe 入口到文本报告和 JSON：锁住容器、音频轨事实、索引证出的时长和码率、ID3v2 / v1 标签的展示，
// 以及「矛盾索引不采信」时没有错误的时长 / 码率。cmd/main 只在 native 构建，这些测试也只在 native 跑。

///|
/// 一帧 417 字节的 MPEG1 Layer III 128 kbps / 44.1 kHz，边信息后带 Info 索引（帧数 100、字节 41700）
fn mp3t_frame_info() -> Bytes {
  b"\xFF\xFB\x90\x40" +
  Bytes::make(32, b'\x00') +
  b"Info" +
  b"\x00\x00\x00\x03" +
  b"\x00\x00\x00\x64" +
  b"\x00\x00\xA2\xE4" +
  Bytes::make(365, b'\x00')
}

///|
/// ID3v2.3：TIT2（UTF-8 标题）+ TPE1（ISO-8859-1 artist），标签 44 字节
fn mp3t_id3() -> Bytes {
  b"ID3\x03\x00\x00\x00\x00\x00\x22" +
  b"TIT2\x00\x00\x00\x07\x00\x00" +
  b"\x03\xE6\xA0\x87\xE9\xA2\x98" +
  b"TPE1\x00\x00\x00\x07\x00\x00" +
  b"\x00artist"
}

///|
/// ID3v1 尾标 128 字节
fn mp3t_v1() -> Bytes {
  b"TAG" +
  b"title1" +
  Bytes::make(24, b'\x00') +
  b"artist1" +
  Bytes::make(23, b'\x00') +
  Bytes::make(30, b'\x00') +
  b"2001" +
  b"cmt" +
  Bytes::make(25, b'\x00') +
  b"\x00\x07" +
  b"\x11"
}

///|
/// 100 帧自洽流：首帧带 Info（100 帧 / 41700 字节），其余 99 帧是同长的「头 + 零」
fn mp3t_stream_100() -> Bytes {
  let plain = b"\xFF\xFB\x90\x40" + Bytes::make(413, b'\x00')
  let mut out = mp3t_frame_info()
  let mut n = 1
  while n < 100 {
    out = out + plain
    n = n + 1
  }
  out
}

///|
async test "MP3 文本报告与 JSON：自洽的 Info 索引 + ID3v2 + ID3v1；时长和码率由索引证出" {
  let data = mp3t_id3() + mp3t_stream_100() + mp3t_v1()
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 41872L)
  inspect(
    text_report("a.mp3", report),
    content=(
      #|文件：a.mp3
      #|容器：MP3
      #|文件大小：41872 字节  容器时长：约 2.612 秒（115200/44100 秒）  总码率：128000 bit/s
      #|音频轨 #1  编码：mp3
      #|  采样率：44100 Hz  声道数：2
      #|  每声道采样数：115200
      #|  源时长：约 2.612 秒（115200/44100 秒）  播放时长：约 2.612 秒（115200/44100 秒）  码率：128000 bit/s
      #|标签：TIT2 = 标题
      #|标签：TPE1 = artist
      #|标签：ID3v1.TITLE = title1
      #|标签：ID3v1.ARTIST = artist1
      #|标签：ID3v1.YEAR = 2001
      #|标签：ID3v1.COMMENT = cmt
      #|标签：ID3v1.TRACK = 7
      #|标签：ID3v1.GENRE = 17
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"mpeg_audio\",\"label\":\"MP3\""))
  assert_true(json.contains("\"codec\":\"mp3\""))
  assert_true(
    json.contains("\"duration\":{\"units\":115200,\"timescale\":44100}"),
  )
  // 1.4：Info 索引 → 首帧头声明码率 128000（容器码率 = 轨码率）
  assert_true(json.contains("\"bitrate\":128000"))
  assert_true(json.contains("\"key\":\"TIT2\",\"value\":\"标题\""))
  assert_true(json.contains("\"key\":\"ID3v1.TRACK\",\"value\":\"7\""))
}

///|
/// 首帧带 Info（flags 0x0F：帧 / 字节 / TOC / quality）+ LAME 扩展（Lavc63.1.，延迟 576 + 填充 1404 = 1980）
fn mp3t_frame_info_lame() -> Bytes {
  b"\xFF\xFB\x90\x40" +
  Bytes::make(32, b'\x00') +
  b"Info" +
  b"\x00\x00\x00\x0F" +
  b"\x00\x00\x00\x64" +
  b"\x00\x00\xA2\xE4" +
  Bytes::make(100, b'\x00') +
  b"\x00\x00\x00\x00" +
  b"Lavc63.1." +
  Bytes::make(12, b'\x00') +
  b"\x24\x05\x7C" +
  Bytes::make(96, b'\x00') +
  Bytes::make(141, b'\x00')
}

///|
async test "MP3 文本报告：Info 后的 LAME 扩展给了延迟 / 填充——源时长和码率不变，播放时长扣 1980 采样" {
  let plain = b"\xFF\xFB\x90\x40" + Bytes::make(413, b'\x00')
  let mut data = mp3t_frame_info_lame()
  let mut n = 1
  while n < 100 {
    data = data + plain
    n = n + 1
  }
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 41700L)
  inspect(
    text_report("l.mp3", report),
    content=(
      #|文件：l.mp3
      #|容器：MP3
      #|文件大小：41700 字节  容器时长：约 2.612 秒（115200/44100 秒）  总码率：128000 bit/s
      #|音频轨 #1  编码：mp3
      #|  采样率：44100 Hz  声道数：2
      #|  每声道采样数：115200
      #|  源时长：约 2.612 秒（115200/44100 秒）  播放时长：约 2.567 秒（113220/44100 秒）  码率：128000 bit/s
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(
    json.contains(
      "\"duration\":{\"units\":115200,\"timescale\":44100},\"playback_duration\":{\"units\":113220,\"timescale\":44100}",
    ),
  )
}

///|
async test "MP3 矛盾索引不采信：593 字节文件声称 Info 100 帧 / 41700 字节——有轨、标签照收，不报时长和码率" {
  // 真实首败形状（M/验证记录/25）：ID3 44 + 帧 417 + 第二帧头 4 + ID3v1 128 = 593，音频区间只有 421 字节
  let data = mp3t_id3() + mp3t_frame_info() + b"\xFF\xFB\x90\x40" + mp3t_v1()
  assert_eq(data.length(), 593)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  inspect(
    text_report("neg.mp3", report),
    content=(
      #|文件：neg.mp3
      #|容器：MP3
      #|文件大小：593 字节
      #|音频轨 #1  编码：mp3
      #|  采样率：44100 Hz  声道数：2
      #|标签：TIT2 = 标题
      #|标签：TPE1 = artist
      #|标签：ID3v1.TITLE = title1
      #|标签：ID3v1.ARTIST = artist1
      #|标签：ID3v1.YEAR = 2001
      #|标签：ID3v1.COMMENT = cmt
      #|标签：ID3v1.TRACK = 7
      #|标签：ID3v1.GENRE = 17
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"codec\":\"mp3\""))
  assert_false(json.contains("\"units\":115200"))
  assert_true(json.contains("\"bitrate\":null"))
  assert_true(json.contains("\"duration\":null"))
}

///|
async test "MP3 尾标里伪造的第二帧头不算：首帧没装进有效音频区间，没有轨道行，标签照收" {
  // 500 字节：首帧 417，尾标从 372 起（首帧后 45 字节落在尾标里），尾标 artist 字段里塞一个帧头在 417
  let frame = mp3t_frame_info()[:372].to_owned()
  let v1 = b"TAG" +
    b"t1" +
    Bytes::make(28, b'\x00') +
    Bytes::make(12, b'\x00') +
    b"\xFF\xFB\x90\x40tail" +
    Bytes::make(10, b'\x00') +
    Bytes::make(30, b'\x00') +
    b"2001" +
    Bytes::make(28, b'\x00') +
    b"\x00\x07" +
    b"\xFF"
  let data = frame + v1
  assert_eq(data.length(), 500)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  inspect(
    text_report("fake.mp3", report),
    content=(
      #|文件：fake.mp3
      #|容器：MP3
      #|文件大小：500 字节
      #|未读到轨道信息
      #|标签：ID3v1.TITLE = t1
      #|标签：ID3v1.YEAR = 2001
      #|标签：ID3v1.TRACK = 7
    ),
  )
}

///|
async test "MP3 文本报告：没有索引就不显示时长和码率；v2.4 多值同键分行" {
  // ID3v2.4：TPE1 两个值（UTF-8 用 0 分隔），帧体 4 字节
  let id3 = b"ID3\x04\x00\x00\x00\x00\x00\x0e" +
    b"TPE1\x00\x00\x00\x04\x00\x00" +
    b"\x03a\x00b"
  let data = id3 +
    b"\xFF\xFB\x90\x40" +
    Bytes::make(413, b'\x00') +
    b"\xFF\xFB\x90\x40"
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 445L)
  inspect(
    text_report("b.mp3", report),
    content=(
      #|文件：b.mp3
      #|容器：MP3
      #|文件大小：445 字节
      #|音频轨 #1  编码：mp3
      #|  采样率：44100 Hz  声道数：2
      #|标签：TPE1 = a
      #|标签：TPE1 = b
    ),
  )
}
