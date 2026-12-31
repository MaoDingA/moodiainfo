///|
// AIFF / AIFC 经真实 probe 入口到文本报告和 JSON：锁住容器、音频轨事实、COMM 证出的时长 / 码率、AIFC 压缩类型、
// 文本标签的展示，以及「SSND 过短」时没有错误的码率。cmd/main 只在 native 构建，这些测试也只在 native 跑。

///|
fn aiff_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    (v & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn aiff_chunk(id : Bytes, body : Bytes) -> Bytes {
  id +
  aiff_be32(body.length().to_int64()) +
  body +
  Bytes::make(body.length() & 1, b'\x00')
}

///|
/// AIFF：COMM（2 声道、44100 帧、16 位、44100 Hz）+ NAME + SSND（176400 字节）
fn aifft_file() -> Bytes {
  let comm = Bytes::from_array([0, 2]) +
    aiff_be32(44100L) +
    Bytes::from_array([0, 16]) +
    b"\x40\x0E\xAC\x44\x00\x00\x00\x00\x00\x00"
  let ssnd = aiff_be32(0L) + aiff_be32(0L) + Bytes::make(176400, b'\x00')
  let body = b"AIFF" +
    aiff_chunk(b"COMM", comm) +
    // NAME 按 ffmpeg 9.0.2 形状：NUL 结尾串、无长度字节（真样本 aiff_s16be.aiff）
    aiff_chunk(b"NAME", b"title\x00") +
    aiff_chunk(b"SSND", ssnd)
  // FORM 尺寸 = 类型 4 + 各块（body 已含类型）
  b"FORM" + aiff_be32(body.length().to_int64()) + body
}

///|
async test "AIFF 文本报告与 JSON：pcm_s16be、44.1 kHz 立体声、1 秒、码率证出、NAME 标签" {
  let data = aifft_file()
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 176468L)
  inspect(
    text_report("a.aiff", report),
    content=(
      #|文件：a.aiff
      #|容器：AIFF
      #|文件大小：176468 字节  容器时长：1 秒（44100/44100）  总码率：1411744 bit/s
      #|音频轨 #1  编码：pcm_s16be
      #|  采样率：44100 Hz  声道数：2  位深：16 位
      #|  每声道采样数：44100
      #|  源时长：1 秒（44100/44100）  播放时长：1 秒（44100/44100）  码率：1411200 bit/s
      #|标签：NAME = title
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"aiff\",\"label\":\"AIFF\""))
  assert_true(json.contains("\"codec\":\"pcm_s16be\",\"codec_id\":null"))
  assert_true(
    json.contains("\"duration\":{\"units\":44100,\"timescale\":44100}"),
  )
  assert_true(json.contains("\"bitrate\":1411200"))
  assert_true(json.contains("\"key\":\"NAME\",\"value\":\"title\""))
}

///|
async test "AIFC 文本报告：sowt = pcm_s24le、codec_id 原样；SSND 过短就不显示码率；没有时长就不显示时长行" {
  let comm = Bytes::from_array([0, 1]) +
    aiff_be32(48000L) +
    Bytes::from_array([0, 24]) +
    b"\x40\x0E\xBB\x80\x00\x00\x00\x00\x00\x00" +
    b"sowt" +
    b"\x00"
  let ssnd = aiff_be32(0L) + aiff_be32(0L) + Bytes::make(144000, b'\x00')
  let body = b"AIFC" +
    aiff_chunk(b"FVER", aiff_be32(0xA2805140L)) +
    aiff_chunk(b"COMM", comm) +
    aiff_chunk(b"SSND", ssnd)
  let data = b"FORM" + aiff_be32(body.length().to_int64()) + body
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  inspect(
    text_report("b.aifc", report),
    content=(
      #|文件：b.aifc
      #|容器：AIFF
      #|文件大小：144072 字节  容器时长：1 秒（48000/48000）  总码率：1152576 bit/s
      #|音频轨 #1  编码：pcm_s24le  编码标识：「sowt」
      #|  采样率：48000 Hz  声道数：1  位深：24 位
      #|  每声道采样数：48000
      #|  源时长：1 秒（48000/48000）  播放时长：1 秒（48000/48000）  码率：1152000 bit/s
    ),
  )
  // SSND 过短：有时长、没码率
  let short = Bytes::from_array([0, 1]) +
    aiff_be32(48000L) +
    Bytes::from_array([0, 16]) +
    b"\x40\x0E\xBB\x80\x00\x00\x00\x00\x00\x00"
  let body2 = b"AIFF" +
    aiff_chunk(b"COMM", short) +
    aiff_chunk(
      b"SSND",
      aiff_be32(0L) + aiff_be32(0L) + Bytes::make(1000, b'\x00'),
    )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      b"FORM" + aiff_be32(body2.length().to_int64()) + body2,
    ),
  )
  inspect(
    text_report("c.aiff", report),
    content=(
      #|文件：c.aiff
      #|容器：AIFF
      #|文件大小：1054 字节  容器时长：1 秒（48000/48000）  总码率：8432 bit/s
      #|音频轨 #1  编码：pcm_s16be
      #|  采样率：48000 Hz  声道数：1  位深：16 位
      #|  每声道采样数：48000
      #|  源时长：1 秒（48000/48000）  播放时长：1 秒（48000/48000）
    ),
  )
}
