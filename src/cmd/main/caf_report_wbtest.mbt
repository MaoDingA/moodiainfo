///|
// CAF 经真实 probe 入口到文本报告和 JSON：锁住容器、音频轨事实、PCM / 压缩的时长 / 码率口径、info 标签的展示，
// 以及「压缩没有 pakt」时没有错误的时长 / 码率。cmd/main 只在 native 构建，这些测试也只在 native 跑。

///|
fn caft_be32(v : Int64) -> Bytes {
  Bytes::from_array([
    ((v >> 24) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    (v & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn caft_be64(v : Int64) -> Bytes {
  caft_be32(v >> 32) + caft_be32(v & 0xFFFFFFFFL)
}

///|
fn caft_chunk(id : Bytes, body : Bytes) -> Bytes {
  id + caft_be64(body.length().to_int64()) + body
}

///|
/// desc：44100 Hz（f64 位模式 40 E5 88 80 00 00 00 00）、lpcm、小端（标志位 1，ffmpeg 真文件写 2）、每包 4 字节 1 帧、2 声道、16 位
fn caft_desc_pcm() -> Bytes {
  b"\x40\xE5\x88\x80\x00\x00\x00\x00" +
  b"lpcm" +
  caft_be32(2L) +
  caft_be32(4L) +
  caft_be32(1L) +
  caft_be32(2L) +
  caft_be32(16L)
}

///|
async test "CAF 文本报告与 JSON：pcm_s16le、44.1 kHz 立体声、100 帧、码率证出、info 标签" {
  let data = b"caff" +
    b"\x00\x01" +
    b"\x00\x00" +
    caft_chunk(b"desc", caft_desc_pcm()) +
    caft_chunk(b"data", caft_be32(0L) + Bytes::make(400, b'\x00')) +
    caft_chunk(
      b"info",
      caft_be32(2L) + b"title\x00caf title\x00artist\x00someone\x00",
    )
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 515L)
  inspect(
    text_report("a.caf", report),
    content=(
      #|文件：a.caf
      #|容器：CAF
      #|文件大小：515 字节  容器时长：约 0.002 秒（100/44100 秒）  总码率：1816920 bit/s
      #|音频轨 #1  编码：pcm_s16le  编码标识：「lpcm」
      #|  采样率：44100 Hz  声道数：2  位深：16 位
      #|  每声道采样数：100
      #|  源时长：约 0.002 秒（100/44100 秒）  播放时长：约 0.002 秒（100/44100 秒）  码率：1411200 bit/s
      #|标签：title = caf title
      #|标签：artist = someone
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"kind\":\"caf\",\"label\":\"CAF\""))
  assert_true(json.contains("\"codec\":\"pcm_s16le\",\"codec_id\":\"lpcm\""))
  assert_true(json.contains("\"duration\":{\"units\":100,\"timescale\":44100}"))
  assert_true(json.contains("\"key\":\"title\",\"value\":\"caf title\""))
}

///|
async test "CAF 文本报告：aac 压缩有 pakt 才有时长 / 码率；没有 pakt 就只有轨事实" {
  let desc = b"\x40\xE5\x88\x80\x00\x00\x00\x00" +
    b"aac " +
    caft_be32(0L) +
    caft_be32(0L) +
    caft_be32(1024L) +
    caft_be32(2L) +
    caft_be32(0L)
  // 变长格式（每包字节数 0）：包表 2 条 0x83 0x18 = 408、0x60 = 96，和 = 504 = data 字节
  let pakt = caft_be64(2L) +
    caft_be64(2048L) +
    caft_be32(0L) +
    caft_be32(0L) +
    b"\x83\x18\x60"
  let with_pakt = b"caff" +
    b"\x00\x01" +
    b"\x00\x00" +
    caft_chunk(b"desc", desc) +
    caft_chunk(b"pakt", pakt) +
    caft_chunk(b"data", caft_be32(0L) + Bytes::make(504, b'\x00'))
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(with_pakt))
  inspect(
    text_report("b.caf", report),
    content=(
      #|文件：b.caf
      #|容器：CAF
      #|文件大小：611 字节  容器时长：约 0.046 秒（2048/44100 秒）  总码率：105254 bit/s
      #|音频轨 #1  编码：aac  编码标识：「aac 」
      #|  采样率：44100 Hz  声道数：2
      #|  每声道采样数：2048
      #|  源时长：约 0.046 秒（2048/44100 秒）  播放时长：约 0.046 秒（2048/44100 秒）  码率：86821 bit/s
    ),
  )
  // 没有 pakt：没有时长 / 码率行
  let no_pakt = b"caff" +
    b"\x00\x01" +
    b"\x00\x00" +
    caft_chunk(b"desc", desc) +
    caft_chunk(b"data", caft_be32(0L) + Bytes::make(504, b'\x00'))
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(no_pakt))
  inspect(
    text_report("c.caf", report),
    content=(
      #|文件：c.caf
      #|容器：CAF
      #|文件大小：572 字节
      #|音频轨 #1  编码：aac  编码标识：「aac 」
      #|  采样率：44100 Hz  声道数：2
    ),
  )
}
