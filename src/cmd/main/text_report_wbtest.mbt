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
        static_hdr: None,
        rotation: Some(90),
        interlaced: Some(false),
        // mp4_timing1：0.5 起视频轨多一个可选键；本例没有采样表 → None（不出「采样计时」行）
        sampling: None,
        profile: None,
        level: None,
        tier: None,
        created: None,
        modified: None,
        ref_frames: None,
        matrix_default: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        cabac: None,
        forced: None,
        bitrate_mode: None,
        mpeg2_gop_timecode: None,
        mpeg2_first_gop_closed: None,
        vbv_buffer_size: None,
        mpeg2_gop_length: None,
        mpeg2_b_frames: None,
        stored_width: None,
        stored_height: None,
        mxf_wrapping: None,
        first_packet_order: None,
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
        samples: None,
        created: None,
        modified: None,
        ac3_acmod: None,
        ac3_lfeon: None,
        ac3_bsid: None,
        mp3_version: None,
        mp3_layer: None,
        aac_profile: None,
        samples_per_frame: None,
        block_align: None,
        default: None,
        alternate_group: None,
        stream_size: None,
        aac_object_type: None,
        sbr: None,
        bitrate_mode: None,
        encoder: None,
        ac3_service_kind: None,
        mxf_wrapping: None,
        first_packet_order: None,
      }),
    ],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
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
        created: None,
        modified: None,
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
        created: None,
        modified: None,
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
        mxf: None,
        created: None,
        modified: None,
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
        created: None,
        modified: None,
      }),
    ],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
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
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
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

///|
/// 一条 MXF 时间码轨：tmcd 五项全空、codec 固定 mxf_tc、id 用轨号；mxf 字段按给定值
fn mxf_tc_track(
  id~ : Int32 = 1,
  role~ : String,
  uid~ : String,
  rate_num~ : Int64 = 25L,
  rate_den~ : Int64 = 1L,
  origin~ : Int64? = Some(0L),
  segments~ : Array[@moodiainfo.MxfTimecodeSegment],
) -> @moodiainfo.Track {
  Timecode({
    id,
    codec: Some("mxf_tc"),
    codec_id: Some("060E2B34.04010101.01040200.00000000"),
    title: None,
    language: None,
    duration: None,
    playback_duration: None,
    bitrate: None,
    start_frame: None,
    timescale: None,
    frame_duration: None,
    frame_count: None,
    flags: None,
    mxf: Some({
      package_role: role,
      package_instance_uid: uid,
      edit_rate: { num: rate_num, den: rate_den, },
      origin,
      segments,
    }),
    created: None,
    modified: None,
  })
}

///|
test "MXF 时间码：材料包 / 源包同号两轨（都是 #1）、编辑率 25/1、Origin 0、每包一段 0 / 25 / 不丢帧 / 50；tmcd 五项全空 → 只报包与段，不换算时分秒" {
  let report : @moodiainfo.Report = {
    container: Mxf,
    file_size: 4096,
    duration: None,
    bitrate: None,
    tags: [],
    chapters: [],
    tracks: [
      mxf_tc_track(role="material", uid="0123456789ABCDEF0123456789ABCDEF", segments=[
        { start_frame: 0L, base: 25, drop_frame: false, duration_units: 50L, },
      ]),
      mxf_tc_track(role="source", uid="FEDCBA9876543210FEDCBA9876543210", segments=[
        { start_frame: 0L, base: 25, drop_frame: false, duration_units: 50L, },
      ]),
    ],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
  inspect(
    text_report("tc.mxf", report),
    content=(
      #|文件：tc.mxf
      #|容器：MXF
      #|文件大小：4096 字节
      #|时间码轨 #1  编码：mxf_tc  编码标识：「060E2B34.04010101.01040200.00000000」
      #|  包角色：材料包（material）  包 Instance UID：0123456789ABCDEF0123456789ABCDEF
      #|  编辑率：25/1  Origin：0
      #|  段 1  起始帧：0  基数：25  丢帧：否  持续编辑单位：50
      #|时间码轨 #1  编码：mxf_tc  编码标识：「060E2B34.04010101.01040200.00000000」
      #|  包角色：源包（source）  包 Instance UID：FEDCBA9876543210FEDCBA9876543210
      #|  编辑率：25/1  Origin：0
      #|  段 1  起始帧：0  基数：25  丢帧：否  持续编辑单位：50
    ),
  )
}

///|
test "MXF 时间码：非连续多段、负起始帧与超 2^53 起始帧原样、无 Origin 不报该字段、精确分数编辑率不取近似" {
  let report : @moodiainfo.Report = {
    container: Mxf,
    file_size: 1,
    duration: None,
    bitrate: None,
    tags: [],
    chapters: [],
    tracks: [
      mxf_tc_track(
        id=7,
        role="source",
        uid="00000000000000000000000000000001",
        rate_num=30000L,
        rate_den=1001L,
        origin=None,
        segments=[
          {
            start_frame: -5L,
            base: 25,
            drop_frame: false,
            duration_units: 40L,
          },
          {
            start_frame: 9007199254740993L,
            base: 30,
            drop_frame: true,
            duration_units: 0L,
          },
        ],
      ),
    ],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
  inspect(
    text_report("seg.mxf", report),
    content=(
      #|文件：seg.mxf
      #|容器：MXF
      #|文件大小：1 字节
      #|时间码轨 #7  编码：mxf_tc  编码标识：「060E2B34.04010101.01040200.00000000」
      #|  包角色：源包（source）  包 Instance UID：00000000000000000000000000000001
      #|  编辑率：30000/1001
      #|  段 1  起始帧：-5  基数：25  丢帧：否  持续编辑单位：40
      #|  段 2  起始帧：9007199254740993  基数：30  丢帧：是  持续编辑单位：0
    ),
  )
}

///|
test "MXF 时间码：换行 / 终端控制字符注入到包角色与 Instance UID 一律转义；未知角色原样；零段不印段行" {
  let report : @moodiainfo.Report = {
    container: Mxf,
    file_size: 1,
    duration: None,
    bitrate: None,
    tags: [],
    chapters: [],
    tracks: [
      mxf_tc_track(
        role="material\n源包\u001b[2J",
        uid="AB\nCD\u001b[2J\u202e",
        segments=[],
      ),
    ],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
  inspect(
    text_report("inj.mxf", report),
    content=(
      #|文件：inj.mxf
      #|容器：MXF
      #|文件大小：1 字节
      #|时间码轨 #1  编码：mxf_tc  编码标识：「060E2B34.04010101.01040200.00000000」
      #|  包角色：material\u{a}源包\u{1b}[2J  包 Instance UID：AB\u{a}CD\u{1b}[2J\u{202e}
      #|  编辑率：25/1  Origin：0
    ),
  )
}

///|
test "MP4 时间码不变：mxf 留空 → 文本与以前逐字相同、不出现包 / 编辑率 / 段；tmcd 五项与 mxf 同时有值时 MXF 项接在同一行" {
  let mp4 : @moodiainfo.Report = {
    container: Isobmff(["isom"]),
    file_size: 100,
    duration: None,
    bitrate: None,
    tags: [],
    chapters: [],
    tracks: [
      Timecode({
        id: 3,
        codec: None,
        codec_id: Some("tmcd"),
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        start_frame: Some(1),
        timescale: Some(24),
        frame_duration: Some(1),
        frame_count: Some(48),
        flags: Some(0),
        mxf: None,
        created: None,
        modified: None,
      }),
      Timecode({
        id: 5,
        codec: None,
        codec_id: None,
        title: None,
        language: None,
        duration: None,
        playback_duration: None,
        bitrate: None,
        start_frame: Some(0),
        timescale: None,
        frame_duration: None,
        frame_count: None,
        flags: Some(1),
        mxf: Some({
          package_role: "source",
          package_instance_uid: "FF0000000000000000000000000000FF",
          edit_rate: { num: 25, den: 1, },
          origin: None,
          segments: [
            {
              start_frame: 12L,
              base: 25,
              drop_frame: false,
              duration_units: 3L,
            },
          ],
        }),
        created: None,
        modified: None,
      }),
    ],
    profile: None,
    is_streamable: None,
    created: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
    container_version: None,
    bitrate_mode: None,
  }
  inspect(
    text_report("mix.mov", mp4),
    content=(
      #|文件：mix.mov
      #|容器：MP4  主品牌：「isom」
      #|文件大小：100 字节
      #|时间码轨 #3  编码：未知  编码标识：「tmcd」
      #|  起始帧号：1  时间基：24 tick/秒  每帧时长：1 tick/帧  帧数：48 帧  标志位：0
      #|时间码轨 #5  编码：未知
      #|  起始帧号：0  标志位：1  包角色：源包（source）  包 Instance UID：FF0000000000000000000000000000FF
      #|  编辑率：25/1
      #|  段 1  起始帧：12  基数：25  丢帧：否  持续编辑单位：3
    ),
  )
}
