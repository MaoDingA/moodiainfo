///|
// FLAC 经真实 probe 入口到文本报告：锁住容器、音频轨事实、按采样数证出的时长、总码率的展示形状，
// 以及 Vorbis 标签（含 vendor、UTF-8、换行转义）。cmd/main 只在 native 构建，这些测试也只在 native 跑。

///|
async test "FLAC 文本报告：容器、音频轨事实、采样数证出的时长、音频帧区码率、总码率、vendor 与标签" {
  // fLaC(4) + STREAMINFO 块(4+34) + VORBIS_COMMENT 块(4+54) + 音频占位(16) = 116
  let streaminfo = b"\x10\x00\x10\x00" +
    b"\x00\x00\x00\x00\x00\x00" +
    b"\x0B\xB8\x02\xF0" +
    b"\x00\x02\x32\x80" +
    Bytes::make(16, b'\x00')
  // vendor 13 字节、2 条：TITLE=标题一（15 字节）、ARTIST=甲（10 字节）
  let comment = b"\x0D\x00\x00\x00" +
    b"libFLAC 1.4.3" +
    b"\x02\x00\x00\x00" +
    b"\x0F\x00\x00\x00" +
    b"TITLE=\xE6\xA0\x87\xE9\xA2\x98\xE4\xB8\x80" +
    b"\x0A\x00\x00\x00" +
    b"ARTIST=\xE7\x94\xB2"
  let data = b"fLaC" +
    b"\x00\x00\x00\x22" +
    streaminfo +
    b"\x84\x00\x00\x36" +
    comment +
    Bytes::make(16, b'\x00')
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 116L)
  inspect(
    text_report("a.flac", report),
    content=(
      #|文件：a.flac
      #|容器：FLAC
      #|文件大小：116 字节  容器时长：3 秒（144000/48000）  总码率：309 bit/s
      #|音频轨 #1  编码：flac
      #|  采样率：48000 Hz  声道数：2  位深：16 位
      #|  每声道采样数：144000
      #|  源时长：3 秒（144000/48000）  播放时长：3 秒（144000/48000）  码率：42 bit/s
      #|标签：vendor = libFLAC 1.4.3
      #|标签：TITLE = 标题一
      #|标签：ARTIST = 甲
    ),
  )
}

///|
async test "FLAC 文本报告：总采样数未知就不显示时长和码率；标签里的换行转义" {
  // 总采样数 0：0B B8 02 F0 00 00 00 00；注释一条 COMMENT=a\nb
  let streaminfo = b"\x10\x00\x10\x00" +
    b"\x00\x00\x00\x00\x00\x00" +
    b"\x0B\xB8\x02\xF0" +
    b"\x00\x00\x00\x00" +
    Bytes::make(16, b'\x00')
  let comment = b"\x00\x00\x00\x00" +
    b"\x01\x00\x00\x00" +
    b"\x0B\x00\x00\x00" +
    b"COMMENT=a\x0Ab"
  // 块体 23 字节（vendor 长度 0 + 计数 + 11 字节条目）；文件 4+38+4+23 = 69
  let data = b"fLaC" +
    b"\x00\x00\x00\x22" +
    streaminfo +
    b"\x84\x00\x00\x17" +
    comment
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 69L)
  inspect(
    text_report("b.flac", report),
    content=(
      #|文件：b.flac
      #|容器：FLAC
      #|文件大小：69 字节
      #|音频轨 #1  编码：flac
      #|  采样率：48000 Hz  声道数：2  位深：16 位
      #|标签：COMMENT = a\u{a}b
    ),
  )
}
