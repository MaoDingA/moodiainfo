///|
// WAV 经真实 probe 入口到文本报告：锁住窗体、音频轨事实、时长和码率的展示形状，
// 以及标签里的换行被转义（控制序列不进终端）。cmd/main 只在 native 构建，这些测试也只在 native 跑。

///|
async test "WAV 文本报告：窗体类型、音频轨事实、data 证出的时长、码率；标签换行转义" {
  // RIFF(12) + fmt(24) + LIST/INFO(40) + data(1608) = 1684 → RIFF 根块体长 1684 − 8 = 1676 = 0x068C；400 帧 × 4 字节
  let data = b"RIFF" +
    b"\x8C\x06\x00\x00" +
    b"WAVE" +
    b"fmt " +
    b"\x10\x00\x00\x00" +
    b"\x01\x00" +
    b"\x02\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\xEE\x02\x00" +
    b"\x04\x00" +
    b"\x10\x00" +
    b"LIST" +
    b"\x20\x00\x00\x00" +
    b"INFO" +
    b"INAM" +
    b"\x13\x00\x00\x00" +
    b"\xE7\xAC\xAC\xE4\xB8\x80\xE8\xA1\x8C\x0A\xE7\xAC\xAC\xE4\xBA\x8C\xE8\xA1\x8C" +
    b"\x00" +
    b"data" +
    b"\x40\x06\x00\x00" +
    Bytes::make(1600, b'\x00')
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 1684L)
  inspect(
    text_report("a.wav", report),
    content=(
      #|文件：a.wav
      #|容器：WAV  窗体类型：「WAVE」
      #|文件大小：1684 字节  容器时长：约 0.008 秒（400/48000 秒）  总码率：1616640 bit/s
      #|音频轨 #1  编码：pcm_s16le  编码标识：「0001」
      #|  采样率：48000 Hz  声道数：2  位深：16 位
      #|  每声道采样数：400
      #|  源时长：约 0.008 秒（400/48000 秒）  播放时长：约 0.008 秒（400/48000 秒）  码率：1536000 bit/s
      #|标签：INAM = 第一行\u{a}第二行
    ),
  )
}

///|
async test "WAV 文本报告：认不出编码的 extensible 显示未知，压缩格式没 fact 不显示时长和码率" {
  let fmt = b"fmt " +
    b"\x12\x00\x00\x00" +
    b"\x06\x00" +
    b"\x01\x00" +
    b"\x40\x1F\x00\x00" +
    b"\x40\x1F\x00\x00" +
    b"\x01\x00" +
    b"\x08\x00" +
    b"\x00\x00"
  // RIFF(12) + fmt(8+18) + data(8+8) = 54；RIFF 长度 46
  let data = b"RIFF" +
    b"\x2E\x00\x00\x00" +
    b"WAVE" +
    fmt +
    b"data" +
    b"\x08\x00\x00\x00" +
    b"\x55\x55\x55\x55\x55\x55\x55\x55"
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  inspect(
    text_report("b.wav", report),
    content=(
      #|文件：b.wav
      #|容器：WAV  窗体类型：「WAVE」
      #|文件大小：54 字节
      #|音频轨 #1  编码：pcm_alaw  编码标识：「0006」
      #|  采样率：8000 Hz  声道数：1  位深：8 位
    ),
  )
  // 非标准 GUID 的 extensible：编码未知，标识是 GUID 文本
  let guid = b"\x01\x00\x00\x00\xFF\xFF\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"
  let ext = b"fmt " +
    b"\x28\x00\x00\x00" +
    b"\xFE\xFF" +
    b"\x02\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\xEE\x02\x00" +
    b"\x06\x00" +
    b"\x18\x00" +
    b"\x16\x00" +
    b"\x14\x00" +
    b"\x03\x00\x00\x00" +
    guid
  // RIFF(12) + fmt(8+40) + data(8+0) = 68；RIFF 长度 60
  let data = b"RIFF" +
    b"\x3C\x00\x00\x00" +
    b"WAVE" +
    ext +
    b"data" +
    b"\x00\x00\x00\x00"
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  // 认不出子格式的 extensible 不算 PCM / float，data 不证样本数，没有 fact 就不显示时长
  inspect(
    text_report("c.wav", report),
    content=(
      #|文件：c.wav
      #|容器：WAV  窗体类型：「WAVE」
      #|文件大小：68 字节
      #|音频轨 #1  编码：未知  编码标识：「00000001-ffff-0010-8000-00aa00389b71」
      #|  采样率：48000 Hz  声道数：2  位深：20 位
    ),
  )
}
