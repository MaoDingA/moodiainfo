///|
// y4m_header_test（黑盒）：真实 Y4M 样本的流头原字节经公开 probe——容器识别与字段可用性分开。
// 样本 C/samples/testsrc2_320x240.y4m（2880208 B，SHA 4338d086…）前 64 字节 = 流头行「YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg
// XYSCSS=420JPEG\n」（58 B，含 \n）+ 第一帧行「FRAME\n」（6 B）。原字节逐字抄进 y4mb_head（与 python 直读一致，见 验证记录/31）。
// y4mwire1 同步：本单原为「公开行为不变：容器 Y4m、0 轨（probe 的 _ 兜底）」；接线后真实流头 + 完整固定首帧行出 1 条视频轨
// （旧依据 = 原底 `_` 兜底空轨，验证记录/10_base_y4m_header_test.txt；新依据 = y4m_wire_test / sniff_test 同口径 320×240、25/1、
// 逐行、4:2:0）。空流 / 变长帧标签仍 0 轨。不报帧数 / 时长 / 码率，不读像素。勘误：真实流头 58 + 帧行 6 = 64 字节（旧注释 60）。

///|
/// 真实流头 + 第一帧行（64 字节，原字节：58 + 6；旧注释写 60，勘误）。
fn y4mb_head() -> Bytes {
  b"YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg XYSCSS=420JPEG\nFRAME\n"
}

///|
async test "y4m 公开行为：真实流头 + 完整首帧行经 probe → 容器 Y4m、1 条视频轨（320×240、25/1、逐行、4:2:0）、无时长无码率；label / kind 不变" {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(y4mb_head()))
  assert_eq(
    (r.container, r.tracks.length(), r.duration, r.bitrate),
    (@moodiainfo.Container::Y4m, 1, None, None),
  )
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => {
      assert_eq((v.width, v.height), (320, 240))
      assert_eq(v.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
      assert_eq(v.interlaced, Some(false))
      assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
    }
    _ => fail("expected video")
  }
  assert_eq(r.container.label(), "Y4M")
  assert_eq(
    r.container.to_json().stringify(),
    "{\"kind\":\"y4m\",\"label\":\"Y4M\"}",
  )
  // 只有头行的空流：识别同、仍 0 轨。带变长帧标签的首帧（FRAME Ix200\n，换行完整）：在途校核 3 后是正例 → 1 轨
  // （旧期望 0 轨的依据 = Y 单「首帧头不是固定步长，不解析帧」；新依据 = 首帧行只核合法性、不解释标签语义，y4m_wire_test 同口径）
  let empty = @moodiainfo.probe(
    @moodiainfo.memory_reader(b"YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg\n"),
  )
  assert_eq(
    (empty.container, empty.tracks.length()),
    (@moodiainfo.Container::Y4m, 0),
  )
  let fr = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      b"YUV4MPEG2 W320 H240\nFRAME Ix200\n" + Bytes::make(16, b'\x10'),
    ),
  )
  assert_eq((fr.container, fr.tracks.length()), (@moodiainfo.Container::Y4m, 1))
}
