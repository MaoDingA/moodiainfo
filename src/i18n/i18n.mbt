///|
/// 支持的语言：英文 / 简体中文。
#derive(Debug, Eq)
pub(all) enum Locale {
  En
  Zh
}

///|
/// 报告的七个节：文件级 + 六类轨道 / 章节列表。
#derive(Debug, Eq)
pub(all) enum Section {
  /// 文件级事实（容器、大小、时长、总码率、时间、标签）。
  General
  Video
  Audio
  Subtitle
  Data
  Timecode
  /// `Report.chapters` 章节列表（不是 `ChapterTrack` 轨道——那种轨道归 `Data` 节）。
  Chapter
}

///|
/// 语言代码：`"en"` / `"zh"`。
pub fn locale_code(locale : Locale) -> String {
  match locale {
    En => "en"
    Zh => "zh"
  }
}

///|
/// 语言名 → `Locale`：大小写无关、去首尾空白、`-` 与 `_` 视同。认 `en` / `en-US` / `en-GB` / `en_US` 等英文变体，
/// `zh` / `zh-CN` / `zh-Hans` / `zh-Hans-CN` / `zh_CN` 等简体中文变体；其它（含繁体 `zh-Hant` / `zh-TW`）→ `None`。
///
/// ```mbt check
/// test {
///   assert_eq(@i18n.parse_locale("en"), Some(En))
///   assert_eq(@i18n.parse_locale("zh-Hans-CN"), Some(Zh))
///   assert_eq(@i18n.parse_locale("zh_TW"), None)
///   assert_eq(@i18n.parse_locale("fr"), None)
///   assert_eq(@i18n.locale_code(Zh), "zh")
/// }
/// ```
pub fn parse_locale(name : String) -> Locale? {
  let lower = name.trim().to_lower().replace_all(old="_", new="-").to_owned()
  match lower {
    "en" | "en-us" | "en-gb" | "english" => Some(En)
    "zh" | "zh-cn" | "zh-hans" | "zh-hans-cn" | "zh-cn-hans" | "chinese" =>
      Some(Zh)
    _ => None
  }
}

///|
/// 节标题：`General` / `Video` / `Audio` / `Subtitle` / `Data` / `Timecode` / `Chapter`；中文 常规 / 视频 / 音频 / 字幕 / 数据 / 时间码 / 章节。
pub fn section_label(locale : Locale, section : Section) -> String {
  match (locale, section) {
    (En, General) => "General"
    (En, Video) => "Video"
    (En, Audio) => "Audio"
    (En, Subtitle) => "Subtitle"
    (En, Data) => "Data"
    (En, Timecode) => "Timecode"
    (En, Chapter) => "Chapter"
    (Zh, General) => "常规"
    (Zh, Video) => "视频"
    (Zh, Audio) => "音频"
    (Zh, Subtitle) => "字幕"
    (Zh, Data) => "数据"
    (Zh, Timecode) => "时间码"
    (Zh, Chapter) => "章节"
  }
}

///|
/// 字段键 → 标签。键是本包定义的 ASCII 标识符（见 README 字段键清单），英文标签是可读名词，中文是术语一致的简体中文；
/// 未知键 → `None`。两套标签一一对应：每个键要么两种语言都有，要么都没有。
///
/// ```mbt check
/// test {
///   assert_eq(@i18n.field_label(En, "FrameRate"), Some("Frame rate"))
///   assert_eq(@i18n.field_label(Zh, "FrameRate"), Some("帧率"))
///   assert_eq(@i18n.field_label(En, "NoSuchKey"), None)
///   assert_eq(@i18n.field_label(Zh, "NoSuchKey"), None)
/// }
/// ```
pub fn field_label(locale : Locale, key : String) -> String? {
  let en : String? = match key {
    // 通用（文件级）
    "Format" => Some("Format")
    "Profile" => Some("Profile")
    "FileSize" => Some("File size")
    "Duration" => Some("Duration")
    "DurationMs" => Some("Duration (ms)")
    "OverallBitRate" => Some("Overall bit rate")
    "Streamable" => Some("Streamable layout")
    "ContainerVersion" => Some("Container version")
    "HeaderSize" => Some("Header size")
    "DataSize" => Some("Data size")
    "FooterSize" => Some("Footer size")
    "StreamSize" => Some("Stream size")
    "BitrateMode" => Some("Bitrate mode")
    "Created" => Some("Creation time")
    "Modified" => Some("Modification time")
    "TrackCount" => Some("Track count")
    "Tag" => Some("Tag")
    // 轨道共有
    "ID" => Some("ID")
    "Codec" => Some("Codec")
    "CodecID" => Some("Codec ID")
    "Title" => Some("Title")
    "Language" => Some("Language")
    "BitRate" => Some("Bit rate")
    "Handler" => Some("Handler")
    "Kind" => Some("Source track kind")
    // 视频
    "Width" => Some("Width")
    "Height" => Some("Height")
    "FrameRate" => Some("Frame rate")
    "FrameRateRatio" => Some("Frame rate (ratio)")
    "BitDepth" => Some("Bit depth")
    "ChromaSubsampling" => Some("Chroma subsampling")
    "ScanType" => Some("Scan type")
    "ColorPrimaries" => Some("Color primaries")
    "Transfer" => Some("Transfer characteristics")
    "Matrix" => Some("Matrix coefficients")
    "ColorSpace" => Some("Color space")
    "ColorRange" => Some("Color range")
    "AspectRatio" => Some("Display aspect ratio")
    "FrameCount" => Some("Frame count")
    "ConstantFrameRate" => Some("Constant decode interval")
    "Rotation" => Some("Rotation")
    "Level" => Some("Level")
    "Tier" => Some("Tier")
    "MaxCLL" => Some("Maximum content light level")
    "RefFrames" => Some("Reference frames")
    "MatrixDefault" => Some("Default quantizer matrix")
    "Default" => Some("Default track")
    "AlternateGroup" => Some("Alternate group")
    "Cabac" => Some("CABAC")
    "Forced" => Some("Forced")
    "Mpeg2GopTimecode" => Some("First GOP timecode")
    "Mpeg2FirstGopClosed" => Some("First GOP closed")
    "VbvBufferSize" => Some("VBV buffer size")
    "Mpeg2GopLength" => Some("MPEG-2 GOP length")
    "Mpeg2BFrames" => Some("MPEG-2 B frames")
    "StoredWidth" => Some("Stored width")
    "StoredHeight" => Some("Stored height")
    "MxfWrapping" => Some("MXF essence wrapping")
    "FirstPacketOrder" => Some("First packet order")
    "Ac3Acmod" => Some("AC-3 acmod")
    "Ac3Lfeon" => Some("AC-3 lfeon")
    "Ac3Bsid" => Some("AC-3 bsid")
    "MpegAudioVersion" => Some("MPEG audio version")
    "MpegAudioLayer" => Some("MPEG audio layer")
    "AacProfile" => Some("AAC profile")
    "AacObjectType" => Some("AAC object type")
    "SamplesPerFrame" => Some("Samples per frame")
    "BlockAlign" => Some("Block alignment")
    "Sbr" => Some("SBR")
    "Encoder" => Some("Encoder")
    "Ac3ServiceKind" => Some("AC-3 service kind")
    "MaxFALL" => Some("Maximum frame-average light level")
    // 音频
    "Channels" => Some("Channel(s)")
    "SampleRate" => Some("Sampling rate")
    "Samples" => Some("Samples per channel")
    // 时间码
    "StartTimecode" => Some("Start timecode")
    "TimecodeDropFrame" => Some("Drop frame")
    "StartFrame" => Some("Start frame")
    "Timescale" => Some("Timescale")
    "FrameDuration" => Some("Frame duration")
    // 章节
    "Index" => Some("Index")
    "Start" => Some("Start")
    "End" => Some("End")
    "StartMs" => Some("Start (ms)")
    "EndMs" => Some("End (ms)")
    _ => None
  }
  let zh : String? = match key {
    "Format" => Some("格式")
    "Profile" => Some("档位")
    "FileSize" => Some("文件大小")
    "Duration" => Some("时长")
    "DurationMs" => Some("时长（毫秒）")
    "OverallBitRate" => Some("总码率")
    "Streamable" => Some("可流式布局")
    "ContainerVersion" => Some("容器版本")
    "HeaderSize" => Some("文件头大小")
    "DataSize" => Some("数据大小")
    "FooterSize" => Some("尾部大小")
    "StreamSize" => Some("结构字节数")
    "BitrateMode" => Some("码率模式")
    "Created" => Some("创建时间")
    "Modified" => Some("修改时间")
    "TrackCount" => Some("轨道数")
    "Tag" => Some("标签")
    "ID" => Some("编号")
    "Codec" => Some("编解码器")
    "CodecID" => Some("编解码器标识")
    "Title" => Some("标题")
    "Language" => Some("语言")
    "BitRate" => Some("码率")
    "Handler" => Some("处理器")
    "Kind" => Some("源轨道种类")
    "Width" => Some("宽度")
    "Height" => Some("高度")
    "FrameRate" => Some("帧率")
    "FrameRateRatio" => Some("帧率（分数）")
    "BitDepth" => Some("位深")
    "ChromaSubsampling" => Some("色度采样")
    "ScanType" => Some("扫描方式")
    "ColorPrimaries" => Some("色彩原色")
    "Transfer" => Some("传递特性")
    "Matrix" => Some("矩阵系数")
    "ColorSpace" => Some("色彩空间")
    "ColorRange" => Some("色彩范围")
    "AspectRatio" => Some("显示宽高比")
    "FrameCount" => Some("帧数")
    "ConstantFrameRate" => Some("固定解码间隔")
    "Rotation" => Some("旋转")
    "Level" => Some("层级")
    "Tier" => Some("档位层级")
    "MaxCLL" => Some("最大内容亮度")
    "RefFrames" => Some("参考帧数")
    "MatrixDefault" => Some("缺省量化矩阵")
    "Default" => Some("默认轨")
    "AlternateGroup" => Some("备用组")
    "Cabac" => Some("CABAC")
    "Forced" => Some("强制标志")
    "Mpeg2GopTimecode" => Some("首个 GOP 时间码")
    "Mpeg2FirstGopClosed" => Some("首个 GOP 闭合")
    "VbvBufferSize" => Some("VBV 缓冲区大小")
    "Mpeg2GopLength" => Some("MPEG-2 GOP 长度")
    "Mpeg2BFrames" => Some("MPEG-2 B 帧")
    "StoredWidth" => Some("编码宽度")
    "StoredHeight" => Some("编码高度")
    "MxfWrapping" => Some("MXF 本质封装")
    "FirstPacketOrder" => Some("首包顺序")
    "Ac3Acmod" => Some("AC-3 声道模式码")
    "Ac3Lfeon" => Some("AC-3 低频效应")
    "Ac3Bsid" => Some("AC-3 流标识")
    "MpegAudioVersion" => Some("MPEG 音频版本")
    "MpegAudioLayer" => Some("MPEG 音频层")
    "AacProfile" => Some("AAC 档位")
    "AacObjectType" => Some("AAC 对象类型")
    "SamplesPerFrame" => Some("每帧采样数")
    "BlockAlign" => Some("块对齐")
    "Sbr" => Some("SBR")
    "Encoder" => Some("编码器")
    "Ac3ServiceKind" => Some("AC-3 服务类型")
    "MaxFALL" => Some("最大帧平均亮度")
    "Channels" => Some("声道数")
    "SampleRate" => Some("采样率")
    "Samples" => Some("每声道采样数")
    "StartTimecode" => Some("起始时间码")
    "TimecodeDropFrame" => Some("丢帧")
    "StartFrame" => Some("起始帧")
    "Timescale" => Some("时间基")
    "FrameDuration" => Some("帧时长")
    "Index" => Some("序号")
    "Start" => Some("开始")
    "End" => Some("结束")
    "StartMs" => Some("开始（毫秒）")
    "EndMs" => Some("结束（毫秒）")
    _ => None
  }
  match locale {
    En => en
    Zh => zh
  }
}

///|
/// 本包认识的全部字段键（与 `field_label` 一一对应，按固定序）。
pub fn supported_field_keys() -> Array[String] {
  [
    "Format", "Profile", "FileSize", "Duration", "DurationMs", "OverallBitRate",
    "Streamable", "Created", "Modified", "TrackCount", "Tag", "ID", "Codec", "CodecID",
    "Title", "Language", "BitRate", "Handler", "Kind", "Width", "Height", "FrameRate",
    "FrameRateRatio", "BitDepth", "ChromaSubsampling", "ScanType", "ColorPrimaries",
    "Transfer", "Matrix", "ColorSpace", "ColorRange", "AspectRatio", "FrameCount",
    "ConstantFrameRate", "Rotation", "Level", "Tier", "MaxCLL", "MaxFALL", "Channels",
    "SampleRate", "Samples", "StartTimecode", "TimecodeDropFrame", "StartFrame",
    "Timescale", "FrameDuration", "Index", "Start", "End", "StartMs", "EndMs", "ContainerVersion",
    "HeaderSize", "DataSize", "FooterSize", "StreamSize", "BitrateMode", "RefFrames",
    "MatrixDefault", "Default", "AlternateGroup", "Cabac", "Forced", "Mpeg2GopTimecode",
    "Mpeg2FirstGopClosed", "VbvBufferSize", "Mpeg2GopLength", "Mpeg2BFrames", "StoredWidth",
    "StoredHeight", "MxfWrapping", "FirstPacketOrder", "Ac3Acmod", "Ac3Lfeon", "Ac3Bsid",
    "MpegAudioVersion", "MpegAudioLayer", "AacProfile", "AacObjectType", "SamplesPerFrame",
    "BlockAlign", "Sbr", "Encoder", "Ac3ServiceKind",
  ]
}
