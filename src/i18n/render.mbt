///|
/// 本地化纯文本报告（确定性）：节标题顶格，字段行两空格缩进 `标签: 值`；有轨道的节标题带同类内序号 `#N`；
/// 标签单列一节（键原样）；没有任何事实的节不出现；缺失字段整行省略。
///
/// 各节的字段顺序固定（见 `tr_*_keys`），保证同一份 `Report` 同一语言渲染两次逐字节相同。

///|
fn tr_general_keys() -> Array[String] {
  [
    "Format", "Profile", "FileSize", "Duration", "DurationMs", "OverallBitRate",
    "Streamable", "Created", "Modified", "TrackCount", "ContainerVersion", "HeaderSize",
    "DataSize", "FooterSize", "StreamSize", "BitrateMode",
  ]
}

///|
fn tr_video_keys() -> Array[String] {
  [
    "ID", "Codec", "CodecID", "Title", "Language", "Width", "Height", "AspectRatio",
    "FrameRate", "FrameRateRatio", "ScanType", "BitDepth", "ChromaSubsampling", "ColorPrimaries",
    "Transfer", "Matrix", "ColorRange", "Profile", "Level", "Tier", "MaxCLL", "MaxFALL",
    "FrameCount", "ConstantFrameRate", "Rotation", "BitRate", "Duration", "DurationMs",
    "RefFrames", "MatrixDefault", "Default", "AlternateGroup", "StreamSize", "Cabac",
    "Forced", "BitrateMode", "Mpeg2GopTimecode", "Mpeg2FirstGopClosed", "VbvBufferSize",
    "Mpeg2GopLength", "Mpeg2BFrames", "StoredWidth", "StoredHeight", "MxfWrapping",
    "FirstPacketOrder",
  ]
}

///|
fn tr_audio_keys() -> Array[String] {
  [
    "ID", "Codec", "CodecID", "Title", "Language", "Channels", "SampleRate", "BitDepth",
    "Samples", "BitRate", "Duration", "DurationMs", "Default", "AlternateGroup",
    "StreamSize", "BitrateMode", "Ac3Acmod", "Ac3Lfeon", "Ac3Bsid", "MpegAudioVersion",
    "MpegAudioLayer", "AacProfile", "AacObjectType", "SamplesPerFrame", "BlockAlign",
    "Sbr", "Encoder", "Ac3ServiceKind", "MxfWrapping", "FirstPacketOrder",
  ]
}

///|
fn tr_text_track_keys() -> Array[String] {
  [
    "ID", "Kind", "Codec", "CodecID", "Title", "Language", "Handler", "BitRate",
    "Duration", "DurationMs",
  ]
}

///|
fn tr_timecode_keys() -> Array[String] {
  [
    "ID", "Codec", "CodecID", "StartTimecode", "TimecodeDropFrame", "StartFrame",
    "Timescale", "FrameDuration", "FrameCount", "Title", "Language", "BitRate", "Duration",
    "DurationMs",
  ]
}

///|
fn tr_chapter_keys() -> Array[String] {
  ["Index", "Title", "Start", "StartMs", "End", "EndMs"]
}

///|
/// 收集一个轨道 / 章节按固定键序的全部事实行（已缩进）。
fn tr_collect_lines(
  out : Array[String],
  keys : Array[String],
  locale : Locale,
  lookup : (String) -> String?,
) -> Unit {
  for key in keys {
    match lookup(key) {
      None => ()
      Some(value) => {
        let label = field_label(locale, key).unwrap_or(key)
        out.push("  \{label}: \{value}")
      }
    }
  }
}

///|
/// 本地化纯文本报告。格式：
/// ```
/// General
///   Format: MP4
///   ...
/// Video #1
///   ID: 1
///   ...
/// Audio #1
///   ...
/// Timecode #1
///   ...
/// Chapter #1
///   ...
/// Tags
///   ©nam: Title
/// ```
/// 中文用同一结构、术语一致的简体中文标签。没有轨道 / 章节 / 标签的节不出现；各节字段行缺失整行省略；
/// 视频宽高任一 `<= 0` 时不写宽高与宽高比。
pub fn render_text_localized(
  report : @moodiainfo.Report,
  locale : Locale,
) -> String {
  let lines : Array[String] = []
  // 文件级
  let general : Array[String] = []
  tr_collect_lines(general, tr_general_keys(), locale, fn(key) {
    tr_general_value(report, key, locale)
  })
  if general.length() > 0 {
    lines.push(section_label(locale, General))
    for l in general {
      lines.push(l)
    }
  }
  // 轨道：同类内编号
  let mut video_n = 0
  let mut audio_n = 0
  let mut sub_n = 0
  let mut data_n = 0
  let mut tc_n = 0
  for track in report.tracks {
    let body : Array[String] = []
    let title : String = match track {
      Video(v) => {
        video_n += 1
        tr_collect_lines(body, tr_video_keys(), locale, fn(key) {
          tr_video_value(v, key, locale)
        })
        "\{section_label(locale, Video)} #\{video_n}"
      }
      Audio(a) => {
        audio_n += 1
        tr_collect_lines(body, tr_audio_keys(), locale, fn(key) {
          tr_audio_value(a, key, locale)
        })
        "\{section_label(locale, Audio)} #\{audio_n}"
      }
      Subtitle(s) => {
        sub_n += 1
        tr_collect_lines(body, tr_text_track_keys(), locale, fn(key) {
          tr_subtitle_value(s, key, locale)
        })
        "\{section_label(locale, Subtitle)} #\{sub_n}"
      }
      Data(d) => {
        data_n += 1
        tr_collect_lines(body, tr_text_track_keys(), locale, fn(key) {
          tr_data_value(d, key, locale)
        })
        "\{section_label(locale, Data)} #\{data_n}"
      }
      Timecode(t) => {
        tc_n += 1
        tr_collect_lines(body, tr_timecode_keys(), locale, fn(key) {
          tr_timecode_value(t, key, locale)
        })
        "\{section_label(locale, Timecode)} #\{tc_n}"
      }
      Chapter(c) => {
        // 章节轨道（不是章节列表项）归数据节
        data_n += 1
        tr_collect_lines(body, tr_text_track_keys(), locale, fn(key) {
          tr_chapter_track_value(c, key, locale)
        })
        "\{section_label(locale, Data)} #\{data_n}"
      }
    }
    lines.push(title)
    for l in body {
      lines.push(l)
    }
  }
  // 章节列表
  let mut chapter_n = 0
  for chapter in report.chapters {
    chapter_n += 1
    let body : Array[String] = []
    let idx = chapter_n
    tr_collect_lines(body, tr_chapter_keys(), locale, fn(key) {
      tr_chapter_item_value(idx, chapter, key)
    })
    lines.push("\{section_label(locale, Chapter)} #\{chapter_n}")
    for l in body {
      lines.push(l)
    }
  }
  // 标签：键原样，值原样
  if report.tags.length() > 0 {
    lines.push(if locale is En { "Tags" } else { "标签" })
    for tag in report.tags {
      lines.push("  \{tag.key}: \{tag.value}")
    }
  }
  lines.join("\n")
}
