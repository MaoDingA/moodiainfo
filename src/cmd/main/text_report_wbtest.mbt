///|
test "完整音视频报告：精确帧率、色彩、源和播放时长、原始品牌" {
  let report : @moodiainfo.Report = {
    container: Isobmff(["qt  ", "isom"]),
    file_size: 9007199254740993L,
    duration: Some({ units: 2, timescale: 1, }),
    bitrate: Some(5000000),
    tags: [],
    chapters: [],
    tracks: [
      Video({
        id: 7,
        codec: Some("h264"),
        codec_id: Some("avc1"),
        title: Some("主画面"),
        language: Some("zho"),
        duration: Some({ units: 5, timescale: 2, }),
        playback_duration: Some({ units: 2000, timescale: 1000, }),
        bitrate: Some(4500000),
        width: 1920,
        height: 1080,
        frame_rate: Some({ num: 30000, den: 1001, }),
        bit_depth: Some(10),
        chroma_subsampling: Some(Yuv422),
        color: Some({
          primaries: Some(9),
          transfer: Some(16),
          matrix: Some(9),
          full_range: Some(false),
        }),
        rotation: Some(90),
        interlaced: Some(false),
      }),
      Audio({
        id: 9,
        codec: Some("pcm_s24le"),
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        channels: Some(2),
        sample_rate: Some(48000),
        bit_depth: Some(24),
      }),
    ],
  }
  inspect(
    text_report("示例.mov", report),
    content=(
      #|文件：示例.mov
      #|容器：QuickTime  主品牌：「qt  」  兼容品牌：「isom」
      #|文件大小：9007199254740993 字节  容器时长：2 秒  总码率：5000000 bit/s
      #|视频轨 #7  编码：h264  编码标识：「avc1」
      #|  分辨率：1920 × 1080 像素  帧率：约 29.97 帧/秒（30000/1001 帧/秒）  位深：10 位  色度采样：4:2:2  顺时针旋转：90°  扫描：逐行  原色代码：9  传递特性代码：16  矩阵系数代码：9  范围：有限范围
      #|  标题：主画面  语言：zho
      #|  源时长：约 2.5 秒（5/2 秒）  播放时长：2 秒（2000/1000）  码率：4500000 bit/s
      #|音频轨 #9  编码：pcm_s24le
      #|  采样率：48000 Hz  声道数：2  位深：24 位
    ),
  )
}

///|
test "其他轨种、重复标签和开放章节：保留零值，转义控制字符，不补播放时长" {
  let report : @moodiainfo.Report = {
    container: Matroska("matroska"),
    file_size: 99,
    duration: None,
    bitrate: None,
    tags: [
      { key: "标题", value: "一\n二", },
      { key: "标题", value: "\u001b[2J", },
    ],
    chapters: [
      {
        title: Some("序\u2028章"),
        start: { units: 0, timescale: 1, },
        end: Some({ units: 1, timescale: 1, }),
      },
      { title: None, start: { units: 1, timescale: 1, }, end: None, },
    ],
    tracks: [
      Subtitle({
        id: 1,
        codec: None,
        codec_id: Some("tx3g"),
        title: None,
        language: Some("eng"),
        duration: Some({ units: 12, timescale: 1, }),
        playback_duration: None,
        bitrate: None,
      }),
      Data({
        id: 2,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        handler: Some("a\rbc"),
      }),
      Timecode({
        id: 3,
        codec: None,
        codec_id: Some("tmcd"),
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        start_frame: Some(0),
        timescale: Some(30000),
        frame_duration: Some(1001),
        frame_count: Some(60),
        flags: Some(0),
      }),
      Chapter({
        id: 4,
        codec: None,
        codec_id: None,
        title: Some("章\u202e节"),
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
      }),
    ],
  }
  inspect(
    text_report("a\tb", report),
    content=(
      #|文件：a\u{9}b
      #|容器：Matroska  文档类型：matroska
      #|文件大小：99 字节
      #|字幕轨 #1  编码：未知  编码标识：「tx3g」  语言：eng
      #|  源时长：12 秒
      #|数据轨 #2  编码：未知  处理器：「a\u{d}bc」
      #|时间码轨 #3  编码：未知  编码标识：「tmcd」
      #|  起始帧号：0  时间基：30000 tick/秒  每帧时长：1001 tick/帧  帧数：60 帧  标志位：0
      #|章节轨 #4  编码：未知
      #|  标题：章\u{202e}节
      #|标签：标题 = 一\u{a}二
      #|标签：标题 = \u{1b}[2J
      #|章节 1  开始：0 秒  结束：1 秒  标题：序\u{2028}章
      #|章节 2  开始：1 秒
    ),
  )
}

///|
test "空报告没有轨道信息，不推算时长和码率" {
  let report : @moodiainfo.Report = {
    container: Unknown,
    file_size: 0,
    duration: None,
    bitrate: None,
    tracks: [],
    tags: [],
    chapters: [],
  }
  inspect(
    text_report("empty", report),
    content=(
      #|文件：empty
      #|容器：未知（Unknown）
      #|文件大小：0 字节
      #|未读到轨道信息
    ),
  )
}
