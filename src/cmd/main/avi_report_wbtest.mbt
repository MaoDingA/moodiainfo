///|
// AVI 经真实 probe 入口到文本报告和 JSON：锁住容器、视频 / 音频轨事实的展示、帧率有理数、INFO 标签。
// cmd/main 只在 native 构建，这些测试也只在 native 跑。

///|
fn avit_le32(v : Int64) -> Bytes {
  Bytes::from_array([
    (v & 0xFFL).to_int().to_byte(),
    ((v >> 8) & 0xFFL).to_int().to_byte(),
    ((v >> 16) & 0xFFL).to_int().to_byte(),
    ((v >> 24) & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn avit_chunk(id : Bytes, body : Bytes) -> Bytes {
  let padded = if body.length() % 2 == 1 { body + b"\x00" } else { body }
  id + avit_le32(body.length().to_int64()) + padded
}

///|
/// avih：每帧 40000 μs、总 50 帧、2 条流、320 × 240
fn avit_avih() -> Bytes {
  avit_le32(40000L) +
  avit_le32(0L) +
  avit_le32(0L) +
  avit_le32(0L) +
  avit_le32(50L) +
  avit_le32(0L) +
  avit_le32(2L) +
  avit_le32(0L) +
  avit_le32(320L) +
  avit_le32(240L) +
  Bytes::make(16, b'\x00')
}

///|
/// strh：vids H264、25 fps（scale 1 / rate 25）、50 帧
fn avit_strh_video() -> Bytes {
  b"vids" +
  b"H264" +
  avit_le32(0L) +
  Bytes::make(4, b'\x00') +
  avit_le32(0L) +
  avit_le32(1L) +
  avit_le32(25L) +
  avit_le32(0L) +
  avit_le32(50L) +
  avit_le32(0L) +
  avit_le32(0L) +
  avit_le32(0L) +
  Bytes::make(8, b'\x00')
}

///|
/// strh：auds、scale 1 / rate 48000、48000 采样、每采样 4 字节
fn avit_strh_audio() -> Bytes {
  b"auds" +
  Bytes::make(4, b'\x00') +
  avit_le32(0L) +
  Bytes::make(4, b'\x00') +
  avit_le32(0L) +
  avit_le32(1L) +
  avit_le32(48000L) +
  avit_le32(0L) +
  avit_le32(48000L) +
  avit_le32(0L) +
  avit_le32(0L) +
  avit_le32(4L) +
  Bytes::make(8, b'\x00')
}

///|
/// strf 视频：BITMAPINFOHEADER 320 × 240、24 位像素、H264
fn avit_strf_video() -> Bytes {
  avit_le32(40L) +
  avit_le32(320L) +
  avit_le32(240L) +
  Bytes::from_array([1, 0]) +
  Bytes::from_array([24, 0]) +
  b"H264" +
  Bytes::make(20, b'\x00')
}

///|
/// strf 音频：WAVEFORMATEX PCM 2 声道 48000 Hz 16 位（块长 4）
fn avit_strf_audio() -> Bytes {
  Bytes::from_array([1, 0]) +
  Bytes::from_array([2, 0]) +
  avit_le32(48000L) +
  avit_le32(48000L * 4L) +
  Bytes::from_array([4, 0]) +
  Bytes::from_array([16, 0])
}

///|
/// 整文件：RIFF "AVI " + LIST hdrl（avih + strl 视频 + strl 音频）+ LIST movi（空）+ LIST INFO（INAM）。
/// 尺寸手算：avih 块 64；视频 strl 体 = "strl" 4 + strh 块 64 + strf 块 48 = 116 → LIST 块 124；
/// 音频 strl 体 = 4 + 64 + 24 = 92 → 块 100；hdrl 体 = "hdrl" 4 + 64 + 124 + 100 = 292 → 块 300；movi 体 4 → 块 12；
/// INFO 体 "INFO" 4 + INAM 块（体 "clip\0" 5 补到 6）14 = 18 → 块 26；RIFF 长度字段 = "AVI " 4 + 300 + 12 + 26 = 342；文件 8 + 342 = 350。
fn avit_file() -> Bytes {
  let video = avit_chunk(b"strh", avit_strh_video()) +
    avit_chunk(b"strf", avit_strf_video())
  let audio = avit_chunk(b"strh", avit_strh_audio()) +
    avit_chunk(b"strf", avit_strf_audio())
  let hdrl = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(b"LIST", b"strl" + video) +
    avit_chunk(b"LIST", b"strl" + audio),
  )
  let movi = avit_chunk(b"LIST", b"movi")
  let info = avit_chunk(b"LIST", b"INFO" + avit_chunk(b"INAM", b"clip\x00"))
  b"RIFF" + avit_le32(342L) + b"AVI " + hdrl + movi + info
}

///|
async test "AVI 文本报告与 JSON：h264 320 × 240 25 fps 50 帧 + pcm_s16le 48 kHz 立体声 1 秒、容器时长 2 秒、总码率按文件字节、INFO 标签" {
  let data = avit_file()
  assert_eq(data.length(), 350)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, 350L)
  // 总码率 = 350 × 8 × 1000000 ÷ 2000000 = 1400（不是 avih 的上限估计）
  inspect(
    text_report("a.avi", report),
    content=(
      #|文件：a.avi
      #|容器：AVI  窗体类型：「AVI 」
      #|文件大小：350 字节  容器时长：2 秒（2000000/1000000）  总码率：1400 bit/s
      #|视频轨 #1  编码：h264  编码标识：「H264」
      #|  分辨率：320 × 240 像素  帧率：25 帧/秒
      #|  源时长：2 秒（50/25）  播放时长：2 秒（50/25）
      #|音频轨 #2  编码：pcm_s16le  编码标识：「0001」
      #|  采样率：48000 Hz  声道数：2  位深：16 位
      #|  源时长：1 秒（48000/48000）  播放时长：1 秒（48000/48000）  码率：1536000 bit/s
      #|标签：INAM = clip
    ),
  )
  let json = report.to_json_string(indent=0)
  // 容器 JSON 沿用 RIFF 的既有形状：kind riff + label + form_type（公共类型未改）
  assert_true(
    json.contains("\"kind\":\"riff\",\"label\":\"AVI\",\"form_type\":\"AVI \""),
  )
  assert_true(
    json.contains(
      "\"kind\":\"video\",\"id\":1,\"codec\":\"h264\",\"codec_id\":\"H264\"",
    ),
  )
  assert_true(json.contains("\"width\":320,\"height\":240"))
  assert_true(json.contains("\"frame_rate\":{\"num\":25,\"den\":1}"))
  assert_true(json.contains("\"duration\":{\"units\":50,\"timescale\":25}"))
  assert_true(
    json.contains(
      "\"kind\":\"audio\",\"id\":2,\"codec\":\"pcm_s16le\",\"codec_id\":\"0001\"",
    ),
  )
  assert_true(json.contains("\"bitrate\":1536000"))
  assert_true(
    json.contains("\"duration\":{\"units\":2000000,\"timescale\":1000000}"),
  )
  assert_true(json.contains("\"key\":\"INAM\",\"value\":\"clip\""))
}

///|
async test "AVI 文本报告：没有 strh 的流不报、只有 avih 时容器时长照给；dmlh 少于 avih → 容器时长与总码率留空" {
  // 只有 avih + 一条空 strl（只有 strn）
  let hdrl = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(b"LIST", b"strl" + avit_chunk(b"strn", b"x")),
  )
  let body = hdrl + avit_chunk(b"LIST", b"movi")
  let data = b"RIFF" + avit_le32(body.length().to_int64() + 4L) + b"AVI " + body
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.tracks.length(), 0)
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  let text = text_report("b.avi", report)
  assert_true(text.contains("容器：AVI"))
  assert_true(text.contains("容器时长：2 秒（2000000/1000000）"))
  assert_false(text.contains("轨 #"))
  // dmlh 30 < avih 50：矛盾 → 时长留空 → 总码率留空
  let hdrl2 = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(
      b"LIST",
      b"odml" + avit_chunk(b"dmlh", avit_le32(30L) + avit_le32(0L)),
    ),
  )
  let body2 = hdrl2 + avit_chunk(b"LIST", b"movi")
  let data2 = b"RIFF" +
    avit_le32(body2.length().to_int64() + 4L) +
    b"AVI " +
    body2
  let report2 = @moodiainfo.probe(@moodiainfo.memory_reader(data2))
  assert_eq(report2.duration, None)
  assert_eq(report2.bitrate, None)
  let text2 = text_report("c.avi", report2)
  assert_true(text2.contains("文件大小："))
  assert_false(text2.contains("总码率"))
}

///|
/// ODML 续段：RIFF AVI（avih 50、dmlh 100）+ RIFF AVIX（LIST movi 空）→ 容器时长按 dmlh 4 秒、总码率按整片字节；
/// 有续段没 dmlh → 没有容器时长也没有总码率（不退到轨时长），轨照报。
/// 尺寸手算：视频 strl 体 = "strl" 4 + strh 块 64 + strf 块 48 = 116 → 块 124；odml LIST 体 = "odml" 4 + dmlh 块 16 = 20 → 块 28；
/// hdrl 体（含 odml）= "hdrl" 4 + avih 块 64 + 124 + 28 = 220 → 块 228；首段体 = 228 + movi 块 12 = 240 → RIFF 长 244，首段 252；
/// AVIX 块 24（长 16）→ 文件 276；总码率 = 276 × 8 ÷ 4 = 552。没有 odml 的 hdrl 体 = 192 → 块 200 → 首段 224 → 文件 248。
async test "AVI 文本报告与 JSON（ODML）：RIFF AVIX 续段在文件里 → 按 dmlh 报 4 秒与整片总码率；有续段没 dmlh → 无容器时长 / 总码率" {
  let video = avit_chunk(b"strh", avit_strh_video()) +
    avit_chunk(b"strf", avit_strf_video())
  let dmlh = avit_chunk(
    b"LIST",
    b"odml" + avit_chunk(b"dmlh", avit_le32(100L) + avit_le32(0L)),
  )
  let with_dmlh = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(b"LIST", b"strl" + video) +
    dmlh,
  )
  let no_dmlh = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(b"LIST", b"strl" + video),
  )
  let movi = avit_chunk(b"LIST", b"movi")
  let avix = b"RIFF" + avit_le32(16L) + b"AVIX" + movi
  let body = with_dmlh + movi
  let data = b"RIFF" +
    avit_le32(body.length().to_int64() + 4L) +
    b"AVI " +
    body +
    avix
  assert_eq(data.length(), 276)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  inspect(
    text_report("d.avi", report),
    content=(
      #|文件：d.avi
      #|容器：AVI  窗体类型：「AVI 」
      #|文件大小：276 字节  容器时长：4 秒（4000000/1000000）  总码率：552 bit/s
      #|视频轨 #1  编码：h264  编码标识：「H264」
      #|  分辨率：320 × 240 像素  帧率：25 帧/秒
      #|  源时长：2 秒（50/25）  播放时长：2 秒（50/25）
    ),
  )
  let json = report.to_json_string(indent=0)
  assert_true(
    json.contains("\"duration\":{\"units\":4000000,\"timescale\":1000000}"),
  )
  assert_true(json.contains("\"bitrate\":552"))
  // 有续段没 dmlh：缺证 → 没有容器时长、没有总码率；轨照报（视频 2 秒）
  let body2 = no_dmlh + movi
  let data2 = b"RIFF" +
    avit_le32(body2.length().to_int64() + 4L) +
    b"AVI " +
    body2 +
    avix
  let report2 = @moodiainfo.probe(@moodiainfo.memory_reader(data2))
  assert_eq(report2.duration, None)
  assert_eq(report2.bitrate, None)
  assert_eq(report2.tracks.length(), 1)
  inspect(
    text_report("e.avi", report2),
    content=(
      #|文件：e.avi
      #|容器：AVI  窗体类型：「AVI 」
      #|文件大小：248 字节
      #|视频轨 #1  编码：h264  编码标识：「H264」
      #|  分辨率：320 × 240 像素  帧率：25 帧/秒
      #|  源时长：2 秒（50/25）  播放时长：2 秒（50/25）
    ),
  )
}

///|
/// 帧率 0（dwRate 0、dwScale 25）与 avih 物理截断（#23）：文本报告不出「帧率」也不出「源时长」行；RIFF 声明超出文件时
/// 总码率不出（文件大小不是整片大小）。尺寸手算：视频 strl 体 116 → 块 124；hdrl 体 = 4 + 64 + 124 = 192 → 块 200；
/// 首段体 200 + movi 12 = 212 → RIFF 长 216；文件 224；声明写 999999 超出文件。
async test "AVI 文本报告：帧率 0 → 无「帧率」「源时长」行；RIFF 声明超出文件（真截断）→ 容器时长照声明、无「总码率」" {
  let strh0 = b"vids" +
    b"H264" +
    avit_le32(0L) +
    Bytes::make(4, b'\x00') +
    avit_le32(0L) +
    avit_le32(25L) +
    avit_le32(0L) +
    avit_le32(0L) +
    avit_le32(50L) +
    avit_le32(0L) +
    avit_le32(0L) +
    avit_le32(0L) +
    Bytes::make(8, b'\x00')
  assert_eq(strh0.length(), 56)
  let hdrl = avit_chunk(
    b"LIST",
    b"hdrl" +
    avit_chunk(b"avih", avit_avih()) +
    avit_chunk(
      b"LIST",
      b"strl" +
      avit_chunk(b"strh", strh0) +
      avit_chunk(b"strf", avit_strf_video()),
    ),
  )
  assert_eq(hdrl.length(), 200)
  let body = hdrl + avit_chunk(b"LIST", b"movi")
  let data = b"RIFF" + avit_le32(999999L) + b"AVI " + body
  assert_eq(data.length(), 224)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  assert_eq(report.bitrate, None)
  inspect(
    text_report("f.avi", report),
    content=(
      #|文件：f.avi
      #|容器：AVI  窗体类型：「AVI 」
      #|文件大小：224 字节  容器时长：2 秒（2000000/1000000）
      #|视频轨 #1  编码：h264  编码标识：「H264」
      #|  分辨率：320 × 240 像素
    ),
  )
}

///|
/// 容量足够的正例（bounds1）：同头、movi 带 01wb 192000 B（avit_file_sized，见 avi_pcm_samples_wbtest）→
/// 「每声道采样数：48000」行回来；其余行与空 movi 件一致（文件大小 / 总码率按实际字节变）。
/// 空 movi 的 avit_file 已是反例：上面主测试里那行撤掉、其余断言不动。
async test "AVI 文本报告：movi 容量够（01wb 192000 B）→ 出「每声道采样数：48000」；时长 / 码率行不变" {
  let data = avit_file_sized()
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.file_size, data.length().to_int64())
  let text = text_report("s.avi", report)
  assert_true(
    text.contains(
      "音频轨 #2  编码：pcm_s16le  编码标识：「0001」\n  采样率：48000 Hz  声道数：2  位深：16 位\n  每声道采样数：48000\n  源时长：1 秒（48000/48000）  播放时长：1 秒（48000/48000）  码率：1536000 bit/s",
    ),
  )
  assert_eq(report.duration, Some({ units: 2000000, timescale: 1000000, }))
  let empty = @moodiainfo.probe(@moodiainfo.memory_reader(avit_file()))
  assert_false(text_report("e.avi", empty).contains("每声道采样数"))
}
