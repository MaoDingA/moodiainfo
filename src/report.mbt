///|
/// 自家输出格式的 schema 版本。0.x 不稳，改了就升；1.0 冻结，之后改格式走大版本。
pub let schema_version : String = "0.1"

///|
/// 一个文件的读取结果：容器、文件级的事实、标签、轨道、章节。
///
/// 读不到的项是 `None`，不是空串；列表没有就是空数组。
/// JSON 输出按自家 schema，见 `to_json`。
#derive(Debug, Eq)
pub(all) struct Report {
  /// 容器类型。
  container : Container
  /// 文件大小，字节。来自读取器的 `length`。
  file_size : Int64
  /// 容器层的时长。
  duration : Duration?
  /// 容器层声明的总码率，bit/s。文件里没写就是 `None`。
  bitrate : Int64?
  /// 容器层的标签，按文件里的顺序。
  tags : Array[Tag]
  /// 轨道，按文件里的顺序。
  tracks : Array[Track]
  /// 章节，按开始时间排。
  chapters : Array[Chapter]
}

///|
/// 键值对标签。`key` 是文件里存的原始键（例如 `©ART`、`TIT2`、`TITLE`），不翻译。
/// 同一个键可以出现多次，顺序按文件里的。
#derive(Debug, Eq)
pub(all) struct Tag {
  key : String
  value : String
}

///|
/// 章节。`start`、`end` 是容器时间基上的时长；最后一章的 `end` 文件里不一定有。
#derive(Debug, Eq)
pub(all) struct Chapter {
  title : String?
  start : Duration
  end : Duration?
}

///|
/// 轨道。类型由变体决定；每种轨道是一个结构，读不到的字段是 `None`，不是空串。
///
/// 所有轨道都有的字段：`id`、`codec`、`codec_id`、`title`、`language`、`duration`、`playback_duration`、`bitrate`。
/// `duration` 是源时长，`playback_duration` 是播放时间线上的总长（有编辑表时两者不等，见字段说明）。
/// `codec` 是自家的编码名（`h264`、`hevc`、`prores`、`aac`、`pcm_s16le` …），认不出就是 `None`；
/// `codec_id` 是容器里的原始标识（MP4 的 `avc1`、MKV 的 `V_MPEG4/ISO/AVC`），容器没有标识就是 `None`。
/// `language` 是文件里存的语言代码（MP4、MKV 都是 ISO 639-2 三字母），不翻译。
#derive(Debug, Eq)
pub(all) enum Track {
  Video(VideoTrack)
  Audio(AudioTrack)
  Subtitle(SubtitleTrack)
  Data(DataTrack)
  Timecode(TimecodeTrack)
  Chapter(ChapterTrack)
}

///|
/// 轨道种类的小写名字：`video`、`audio`、`subtitle`、`data`、`timecode`、`chapter`。
/// JSON 的 `kind` 字段用它。
pub fn Track::kind(self : Track) -> String {
  match self {
    Video(_) => "video"
    Audio(_) => "audio"
    Subtitle(_) => "subtitle"
    Data(_) => "data"
    Timecode(_) => "timecode"
    Chapter(_) => "chapter"
  }
}

///|
/// 视频轨。`width`、`height` 是采样描述里的编码尺寸（清 aperture 之前），单位像素。
#derive(Debug, Eq)
pub(all) struct VideoTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 编码宽度，像素。
  width : Int32
  /// 编码高度，像素。
  height : Int32
  /// 帧率。MP4 从采样表算（时间基 / 常见增量）；变帧率的文件这里是常见值。
  frame_rate : Rational?
  /// 位深，位。
  bit_depth : Int32?
  chroma_subsampling : ChromaFormat?
  color : ColorInfo?
  /// 显示时要顺时针转多少度：0、90、180、270。来自 tkhd 的矩阵。
  rotation : Int32?
  interlaced : Bool?
}

///|
/// 音频轨。
#derive(Debug, Eq)
pub(all) struct AudioTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 声道数。
  channels : Int32?
  /// 采样率，Hz。
  sample_rate : Int32?
  /// 位深，位。
  bit_depth : Int32?
}

///|
/// 字幕轨。
#derive(Debug, Eq)
pub(all) struct SubtitleTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
}

///|
/// 数据轨：不是视频、音频、字幕、时间码的轨道。`handler` 是容器的处理器名（MP4 的 `hdlr`，例如 `meta`、`url `）。
#derive(Debug, Eq)
pub(all) struct DataTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  handler : String?
}

///|
/// 时间码轨（MP4 的 `tmcd`）。字段都是 `tmcd` 盒里的原值。
#derive(Debug, Eq)
pub(all) struct TimecodeTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
  /// 起始帧号。
  start_frame : Int32?
  /// 每秒多少 tick。
  timescale : Int64?
  /// 一帧多少 tick；帧率是 `timescale / frame_duration`。
  frame_duration : Int32?
  /// 轨道里的帧数。
  frame_count : Int32?
  /// `tmcd` 的标志位，原样。
  flags : Int32?
}

///|
/// 章节轨：容器用一条轨道存章节时出现（例如 MKV 的 chapter track）。
#derive(Debug, Eq)
pub(all) struct ChapterTrack {
  id : Int32
  codec : String?
  codec_id : String?
  title : String?
  language : String?
  /// 源时长：容器时间基上这条轨的媒体时长（MP4 的 `mdhd`），不变。
  duration : Duration?
  /// 播放时长：按有效编辑表（MP4 的 `elst`）在影片时间基上求出的这条轨在播放时间线上的总长。
  /// 没有编辑表时等于已知源时长；编辑表损坏、无法可靠判断、或容器没有这个概念时是 `None`。
  /// 序列化层不拿 `duration` 顶替，`None` 就写 `null`。总时长（`Report.duration`）和轨码率的定义不变。
  playback_duration : Duration?
  bitrate : Int64?
}

///|
/// 色度采样。`label` 给常见的写法。
#derive(Debug, Eq)
pub(all) enum ChromaFormat {
  Monochrome
  Yuv420
  Yuv422
  Yuv444
}

///|
/// `4:0:0`、`4:2:0`、`4:2:2`、`4:4:4`。
pub fn ChromaFormat::label(self : ChromaFormat) -> String {
  match self {
    Monochrome => "4:0:0"
    Yuv420 => "4:2:0"
    Yuv422 => "4:2:2"
    Yuv444 => "4:4:4"
  }
}

///|
/// 色彩描述。`primaries`、`transfer`、`matrix` 是 ISO/IEC 23091-11（H.273）的整数代码，原样存；
/// `full_range` 为 true 是全范围。文件里没写的项是 `None`。
#derive(Debug, Eq)
pub(all) struct ColorInfo {
  primaries : Int32?
  transfer : Int32?
  matrix : Int32?
  full_range : Bool?
}
