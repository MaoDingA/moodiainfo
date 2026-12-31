///|
// y4m_wire_test（y4mwire1 接线，黑盒）：Y4M 流头事实接到公开 probe 后的真实行为。
// 输入全部是内存字节：真实样本的流头 + 第一帧行原字节（C/samples/testsrc2_320x240.y4m 前 64 字节 =
// 「YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg XYSCSS=420JPEG\n」58 B + 「FRAME\n」6 B），其余按标签逐项构造。
// 口径：只有可信 W/H（正数、可无损转 Int32、无冲突）+ 可见的完整首帧行（FRAME\n 或 FRAME + 合法变长标签 + \n）
// 才出一条视频轨；仅流头 / 首帧行截断无换行 / 空标签 / 控制符 / 冲突或越界尺寸 → 仍识别为 Y4M、不出轨。
// F 正分数才出 frame_rate；Ip → 逐行、It/Ib → 隔行、Im/未知/冲突 → 空；C 420 族 → 4:2:0、422 → 4:2:2、444 → 4:4:4、
// mono → 4:0:0（勘误：现有 ChromaFormat 已有 Monochrome），411 / 未知 / 冲突 → 空。位深 / 帧数 / 时长 / 码率 / 编码流头不声明，一律不猜。

///|
/// 真实流头 + 完整 FRAME 行（样本前 64 字节，原字节）
fn y4mw_real() -> Bytes {
  b"YUV4MPEG2 W320 H240 F25:1 Ip A1:1 C420jpeg XYSCSS=420JPEG\nFRAME\n"
}

///|
/// 流头 + 完整固定首帧行 + 16 字节帧数据占位（不解析）
fn y4mw_stream(header~ : Bytes) -> Bytes {
  header + b"FRAME\n" + Bytes::make(16, b'\x80')
}

///|
async fn y4mw_probe(data : Bytes) -> @moodiainfo.Report {
  @moodiainfo.probe(@moodiainfo.memory_reader(data))
}

///|
fn y4mw_video(r : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  if r.tracks.length() != 1 {
    fail("expected exactly 1 track, got \{r.tracks.length()}")
  }
  match r.tracks[0] {
    @moodiainfo.Track::Video(v) => v
    _ => fail("expected video track")
  }
}

///|
async test "y4m 接线·真实流头：320×240、25/1、逐行、4:2:0；编码 rawvideo；首帧数据区不完整 → 时长 / 采样空、码率按头可算；轨号 1" {
  let data = y4mw_real()
  let r = y4mw_probe(data)
  assert_eq(r.container, @moodiainfo.Container::Y4m)
  assert_eq(r.tracks.length(), 1)
  let v = y4mw_video(r)
  assert_eq(v.id, 1)
  assert_eq((v.width, v.height), (320, 240))
  assert_eq(v.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  assert_eq(v.interlaced, Some(false))
  assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq(v.bit_depth, None)
  assert_eq((v.codec, v.codec_id), (Some("rawvideo"), None))
  // 夹具只有首帧行、没有帧数据：帧数不完整 → 时长 / 采样计时空；码率 = 帧字节数（115200）× 8 × 25 由头可算
  assert_eq(
    (v.duration, v.playback_duration, v.bitrate),
    (None, None, Some(23040000L)),
  )
  assert_eq(v.sampling, None)
  assert_eq((v.rotation, v.color), (None, None))
  assert_eq((r.duration, r.bitrate), (None, None))
  assert_eq(r.file_size, data.length().to_int64())
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"kind\":\"y4m\",\"label\":\"Y4M\""))
  assert_true(j.contains("\"duration\":null,\"bitrate\":null"))
  assert_true(
    j.contains(
      "\"kind\":\"video\",\"id\":1,\"codec\":\"rawvideo\",\"codec_id\":null,\"title\":null,\"language\":null",
    ),
  )
  assert_true(
    j.contains(
      "\"width\":320,\"height\":240,\"frame_rate\":{\"num\":25,\"den\":1}",
    ),
  )
  assert_true(j.contains("\"bit_depth\":null,\"chroma_subsampling\":\"4:2:0\""))
  assert_true(j.contains("\"interlaced\":false"))
  assert_false(j.contains("\"sample_rate\""))
}

///|
async test "y4m 接线·尺寸边界：2147483647 可转；2147483648 / 9999999999 / 11 位以上 / 冲突尺寸不出轨；前导零照常" {
  let max = y4mw_probe(
    y4mw_stream(header=b"YUV4MPEG2 W2147483647 H2147483647 F25:1 Ip C420jpeg\n"),
  )
  let v = y4mw_video(max)
  assert_eq((v.width, v.height), (2147483647, 2147483647))
  for
    bad in [
      b"YUV4MPEG2 W2147483648 H240\n", b"YUV4MPEG2 W320 H9999999999\n", b"YUV4MPEG2 W10000000000 H240\n",
      b"YUV4MPEG2 W320 H99999999999999999999\n", b"YUV4MPEG2 W320 W640 H240\n", b"YUV4MPEG2 W320 H240 H480\n",
    ] {
    let r = y4mw_probe(bad + b"FRAME\n" + Bytes::make(16, b'\x80'))
    assert_eq(r.container, @moodiainfo.Container::Y4m)
    if r.tracks.length() != 0 {
      fail("尺寸 \{bad} 应不出轨，实得 \{r.tracks.length()} 轨")
    }
  }
  // 同值重复不算冲突；前导零允许（值仍是 320）
  let same = y4mw_video(
    y4mw_probe(
      y4mw_stream(header=b"YUV4MPEG2 W320 W320 H000000000000000000240\n"),
    ),
  )
  assert_eq((same.width, same.height), (320, 240))
  // 恰好 10^9（10 位、无溢出）仍可无损转 Int32；解析器对 11 位以上在 10^9 封顶，值一样但位数不同 → 不可信
  let exact = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W1000000000 H240\n")),
  )
  assert_eq(exact.width, 1000000000)
}

///|
async test "y4m 接线·帧率：正分数精确；0:0 / 0:1 / 分母 0 / 非法 / 冲突不出该值，轨仍在" {
  let odd = y4mw_video(
    y4mw_probe(
      y4mw_stream(header=b"YUV4MPEG2 W320 H240 F30000:1001 Ip C420jpeg\n"),
    ),
  )
  assert_eq(odd.frame_rate, @moodiainfo.Rational::make(num=30000, den=1001))
  let half = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F50:2 Ip\n")),
  )
  assert_eq(half.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  for
    f in [
      b"F0:0", b"F0:1", b"F25:0", b"F25", b"F25:1:2", b"F25:1 F30:1", b"F25:1 F25:1x",
    ] {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 " +
      f +
      b" Ip C420jpeg\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    assert_eq(r.tracks.length(), 1)
    assert_eq(y4mw_video(r).frame_rate, None)
  }
  // 同值重复不算冲突
  let dup = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F25:1 F25:1\n")),
  )
  assert_eq(dup.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  // 没有 F 也出轨，帧率空
  let none = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240\n")),
  )
  assert_eq(none.frame_rate, None)
}

///|
async test "y4m 接线·扫描：Ip 逐行、It / Ib 隔行；Im / 未知 / 冲突 / 缺省为空" {
  let cases : Array[(Bytes, Bool?)] = [
    (b"Ip", Some(false)),
    (b"It", Some(true)),
    (b"Ib", Some(true)),
    (b"Im", None),
    (b"Ix", None),
    (b"Ip It", None),
  ]
  for (tag, want) in cases {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 F25:1 " +
      tag +
      b" C420jpeg\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    assert_eq(r.tracks.length(), 1)
    assert_eq(y4mw_video(r).interlaced, want)
  }
  let absent = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240\n")),
  )
  assert_eq(absent.interlaced, None)
}

///|
async test "y4m 接线·色度：420 族 / 422 / 444；mono → Monochrome（4:0:0，勘误：现有枚举已有）；411 / 未知 / 冲突留空；不从 X 推断" {
  let cases : Array[(Bytes, @moodiainfo.ChromaFormat?)] = [
    (b"C420jpeg", Some(@moodiainfo.ChromaFormat::Yuv420)),
    (b"C420mpeg2", Some(@moodiainfo.ChromaFormat::Yuv420)),
    (b"C420paldv", Some(@moodiainfo.ChromaFormat::Yuv420)),
    (b"C422", Some(@moodiainfo.ChromaFormat::Yuv422)),
    (b"C444", Some(@moodiainfo.ChromaFormat::Yuv444)),
    (b"Cmono", Some(@moodiainfo.ChromaFormat::Monochrome)),
    (b"C411", None),
    (b"Cxyz", None),
    (b"C420jpeg C422", None),
  ]
  for (tag, want) in cases {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 F25:1 Ip " +
      tag +
      b"\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    assert_eq(r.tracks.length(), 1)
    assert_eq(y4mw_video(r).chroma_subsampling, want)
  }
  // 勘误·独立断言 1：Cmono 明示 → Monochrome，标签 4:0:0
  let mono = y4mw_video(
    y4mw_probe(
      y4mw_stream(header=b"YUV4MPEG2 W320 H240 F25:1 Ip Cmono XYSCSS=420JPEG\n"),
    ),
  )
  assert_eq(mono.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Monochrome))
  assert_eq(mono.chroma_subsampling.unwrap().label(), "4:0:0")
  assert_true(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F25:1 Ip Cmono\n"))
    .to_json_string(indent=0)
    .contains("\"chroma_subsampling\":\"4:0:0\""),
  )
  // 勘误·独立断言 2：C411 明示也留空（现有类型不支持）
  let c411 = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F25:1 Ip C411\n")),
  )
  assert_eq(c411.chroma_subsampling, None)
  assert_true(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F25:1 Ip C411\n"))
    .to_json_string(indent=0)
    .contains("\"chroma_subsampling\":null"),
  )
  // 没有 C、只有 X：不从 X 推断
  let only_x = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F25:1 Ip XYSCSS=422\n")),
  )
  assert_eq(only_x.chroma_subsampling, None)
}

///|
async test "y4m 接线·头行之后：空流 / 只看到 FRAME 前缀 → 仍识别、不出轨；FRAME 后接非分隔 → Unknown（空标签 / 截断 / 控制符另测）" {
  let empty = y4mw_probe(b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg\n")
  assert_eq(
    (empty.container, empty.tracks.length()),
    (@moodiainfo.Container::Y4m, 0),
  )
  for tail in [b"FRAM", b"FRAME", b"FRAME Ix200" + Bytes::make(16, b'\x10')] {
    let r = y4mw_probe(b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg\n" + tail)
    assert_eq(r.container, @moodiainfo.Container::Y4m)
    if r.tracks.length() != 0 {
      fail("首帧行 \{tail} 应不出轨，实得 \{r.tracks.length()} 轨")
    }
  }
  let bad = y4mw_probe(b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg\nFRAMEX\n")
  assert_eq(
    (bad.container, bad.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
}

///|
async test "y4m 接线·伪头 / 超长头行：Unknown 不出轨（识别规则未动）" {
  for
    head in [
      b"YUV4MPEG2X W320 H240\nFRAME\n",
      b"YUV4MPEG2 is a stream format\nFRAME\n",
      b"YUV4MPEG2 W320 H240 " + Bytes::make(240, b'x') + b"\nFRAME\n",
      b"YUV4MPEG2 W0 H240\nFRAME\n",
    ] {
    let r = y4mw_probe(head)
    assert_eq(r.container, @moodiainfo.Container::Unknown)
    assert_eq(r.tracks.length(), 0)
  }
}

///|
async test "y4m 接线·读窗与实读：头窗 16 + 512 两次，再在首帧数据区之后读一次 80 字节找下一帧标记（不碰帧数据区）；短读 / 0 字节头 → Unknown 不出轨" {
  let head = y4mw_real()
  let r = avr_new(length=head.length().to_int64() + 2000000L, chunks=[
    (0L, head),
  ])
  let report = @moodiainfo.probe(r)
  assert_eq(report.tracks.length(), 1)
  assert_eq(y4mw_video(report).width, 320)
  assert_eq((r.log[0].at, r.log[0].want, r.log[0].got), (0L, 16, 16))
  assert_eq((r.log[1].at, r.log[1].want, r.log[1].got), (0L, 512, 512))
  // 第 3 次：首帧数据区（头 + FRAME 行之后 115200 字节）之后找下一帧 FRAME 标记，≤ 80 字节；
  // 替身没有那一块 → 空读 → 帧数不完整
  let first_data_at = head.length().to_int64()
  assert_eq(r.log.length(), 3)
  assert_eq((r.log[2].at, r.log[2].want), (first_data_at + 115200L, 80))
  assert_true(r.log[2].at >= first_data_at + 115200L)
  assert_eq((report.duration, report.bitrate), (None, None))
  // 短读：两次都只回 6 字节 → 头窗不足、Unknown
  let s = avr_new(length=head.length().to_int64(), chunks=[(0L, head)])
  s.short_at = 0L
  s.short_cap = 6
  let short = @moodiainfo.probe(s)
  assert_eq(
    (short.container, short.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
  assert_eq(s.log.length(), 2)
  assert_eq((s.log[0].got, s.log[1].got), (6, 6))
  // 0 字节头
  let z = avr_new(length=head.length().to_int64(), chunks=[(0L, head)])
  z.short_at = 0L
  z.short_cap = 0
  let zero = @moodiainfo.probe(z)
  assert_eq(
    (zero.container, zero.tracks.length()),
    (@moodiainfo.Container::Unknown, 0),
  )
}

///|
async test "y4m 接线·错误透传：头窗第 1 / 第 2 次读抛 I/O → 原样抛出" {
  let head = y4mw_real()
  for n in [1, 2] {
    // fail_at_read 在记录 Reader 里是不可变字段，只能构造时给
    let r : AviRecReader = {
      length: head.length().to_int64(),
      chunks: [(0L, head)],
      log: [],
      short_at: -1L,
      short_cap: -1,
      fail_at_read: n,
      fail_at: -1L,
    }
    try {
      let _ = @moodiainfo.probe(r)
      fail("expected Io")
    } catch {
      @moodiainfo.ReaderError::Io(source~) =>
        assert_eq(source, "virtual read failure")
      _ => fail("expected Io")
    }
  }
}

///|
/// 在途校核 1：-1 同时代表「未见」和「非法」——非法与有效的重复不能按出现顺序换结果，同值重复按既定口径保留。
async test "y4m 接线·重复与非法不按顺序：F25:1x F25:1 / Fx:1 F25:1 / Ix Ip / Cxyz C422 及反序都为空；同值重复保留；只影响本字段" {
  let pairs : Array[Bytes] = [
    b"F25:1x F25:1", b"F25:1 F25:1x", b"Fx:1 F25:1", b"F25:1 Fx:1", b"F25:1 F25:2",
    b"F25:2 F25:1",
  ]
  for f in pairs {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 " +
      f +
      b" Ip C420jpeg\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    assert_eq(r.tracks.length(), 1)
    let v = y4mw_video(r)
    if v.frame_rate is Some(_) {
      fail(
        "帧率 \{f} 应为空，实得 \{v.frame_rate.unwrap().num}/\{v.frame_rate.unwrap().den}",
      )
    }
    // 只影响本字段
    assert_eq(v.interlaced, Some(false))
    assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
    assert_eq((v.width, v.height), (320, 240))
  }
  for i in [b"Ix Ip", b"Ip Ix", b"It Ib"] {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 F25:1 " +
      i +
      b" C420jpeg\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    let v = y4mw_video(r)
    if v.interlaced is Some(b) {
      fail("扫描 \{i} 应为空，实得 \{b}")
    }
    assert_eq(v.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  }
  for c in [b"Cxyz C422", b"C422 Cxyz", b"C420jpeg C422"] {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 F25:1 Ip " +
      c +
      b"\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    let v = y4mw_video(r)
    if v.chroma_subsampling is Some(_) {
      fail(
        "色度 \{c} 应为空，实得 \{v.chroma_subsampling.unwrap().label()}",
      )
    }
    assert_eq(v.interlaced, Some(false))
  }
  // 同值重复按既定口径保留
  let same = y4mw_video(
    y4mw_probe(
      y4mw_stream(
        header=b"YUV4MPEG2 W320 W320 H240 H240 F25:1 F25:1 Ip Ip C422 C422\n",
      ),
    ),
  )
  assert_eq(same.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  assert_eq(same.interlaced, Some(false))
  assert_eq(same.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv422))
  assert_eq((same.width, same.height), (320, 240))
}

///|
/// 在途校核 2：F 的 11 位以上分子 / 分母会被解析器在 10^9 截短后落回 Int32 区间——不能发布错误帧率；
/// 恰 10 位的值是精确的；无关字段（A）溢出不能抹掉 F / 尺寸 / 扫描 / 色度。
async test "y4m 接线·帧率溢出：F10000000000:1 / F25:10000000000 为空；F1000000000:1 精确；A 溢出不抹其它字段" {
  for f in [b"F10000000000:1", b"F25:10000000000", b"F10000000000:10000000000"] {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 " +
      f +
      b" Ip C420jpeg\nFRAME\n" +
      Bytes::make(16, b'\x80'),
    )
    let v = y4mw_video(r)
    if v.frame_rate is Some(_) {
      fail(
        "帧率 \{f} 应为空（截短值），实得 \{v.frame_rate.unwrap().num}/\{v.frame_rate.unwrap().den}",
      )
    }
    assert_eq((v.width, v.height), (320, 240))
  }
  let exact = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F1000000000:1 Ip\n")),
  )
  assert_eq(
    exact.frame_rate,
    @moodiainfo.Rational::make(num=1000000000L, den=1L),
  )
  // 前导零不算位数：有效 2 位，精确
  let lz = y4mw_video(
    y4mw_probe(y4mw_stream(header=b"YUV4MPEG2 W320 H240 F000000000025:1 Ip\n")),
  )
  assert_eq(lz.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  // A 的分子溢出：F / I / C / W 都不受影响
  let a = y4mw_video(
    y4mw_probe(
      y4mw_stream(
        header=b"YUV4MPEG2 W1000000000 H240 A10000000000:1 F25:1 Ip C420jpeg\n",
      ),
    ),
  )
  assert_eq(a.width, 1000000000)
  assert_eq(a.frame_rate, @moodiainfo.Rational::make(num=25, den=1))
  assert_eq(a.interlaced, Some(false))
  assert_eq(a.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
}

///|
/// 在途校核 3：首帧行——FRAME 后有合法变长标签且换行完整是正例；无换行截断 / 空标签 / 控制符是反例；
/// 只用已读 head（换行不在头窗内 → 不出、不另读）。
async test "y4m 接线·首帧行：FRAME\\n / FRAME X…\\n / FRAME Ix200\\n / FRAME It\\n / 多标签 出轨；无换行 / 空标签 / 控制符 / 换行在头窗外 不出轨" {
  for
    line in [
      b"FRAME\n", b"FRAME XCOLORRANGE=FULL\n", b"FRAME Ix200\n", b"FRAME It\n", b"FRAME Xa Xb Yc\n",
    ] {
    let r = y4mw_probe(
      b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg\n" +
      line +
      Bytes::make(16, b'\x80'),
    )
    assert_eq(r.container, @moodiainfo.Container::Y4m)
    if r.tracks.length() != 1 {
      fail("首帧行 \{line} 应出轨，实得 \{r.tracks.length()} 轨")
    }
  }
  for
    line in [
      b"FRAME Xabc" + Bytes::make(16, b'\x80'),
      b"FRAME \n" + Bytes::make(16, b'\x80'),
      b"FRAME  \n" + Bytes::make(16, b'\x80'),
      b"FRAME Xab \n" + Bytes::make(16, b'\x80'),
      b"FRAME Xab\x01\n" + Bytes::make(16, b'\x80'),
      b"FRAME Xab\x7f\n" + Bytes::make(16, b'\x80'),
      b"FRAME I\n" + Bytes::make(16, b'\x80'),
    ] {
    let r = y4mw_probe(b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg\n" + line)
    assert_eq(r.container, @moodiainfo.Container::Y4m)
    if r.tracks.length() != 0 {
      fail("首帧行 \{line} 应不出轨，实得 \{r.tracks.length()} 轨")
    }
  }
  // 换行在 512 头窗之外：不出轨，且不多读（仍只 16 + 512 两次）
  let data = b"YUV4MPEG2 W320 H240 F25:1 Ip C420jpeg\nFRAME " +
    Bytes::make(600, b'x') +
    b"\n" +
    Bytes::make(16, b'\x80')
  let r = avr_new(length=data.length().to_int64(), chunks=[(0L, data)])
  let report = @moodiainfo.probe(r)
  assert_eq(
    (report.container, report.tracks.length()),
    (@moodiainfo.Container::Y4m, 0),
  )
  assert_eq(r.log.length(), 2)
  assert_eq((r.log[0].want, r.log[1].want), (16, 512))
}
