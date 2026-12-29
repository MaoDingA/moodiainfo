///|
/// 文件头的容器类型，由文件开头的字节判定。
///
/// 每个变体对应一个读取器。带参数的变体给出容器里的子类型。
#derive(Eq, Debug)
pub(all) enum Container {
  /// ISO 基础媒体文件格式：MP4、MOV、M4A、3GP、HEIC 等。
  /// 参数是 `ftyp` 盒里的品牌，第一个是主品牌。
  /// 文件开头没有 `ftyp` 盒（早期的 QuickTime 文件）时是空数组。
  Isobmff(Array[String])
  /// Matroska 或 WebM。参数是 EBML 头里的 DocType，读不到时是空字符串。
  Matroska(String)
  /// RIFF：AVI、WAV 等。参数是窗体类型，例如 "AVI "、"WAVE"。
  Riff(String)
  /// Ogg：Vorbis、Opus、FLAC、Theora。
  Ogg
  /// 原生 FLAC。
  Flac
  /// MPEG 音频裸流（MP3），或带 ID3v2 标签的 MPEG 音频。
  MpegAudio
  /// AAC 的 ADTS 裸流。
  Adts
  /// MPEG 程序流：MPG、VOB。
  MpegPs
  /// MPEG 传输流。参数为 true 时是 M2TS：每包 192 字节，比 TS 多 4 字节前缀。
  MpegTs(Bool)
  /// MXF（SMPTE 377M）。
  Mxf
  /// ASF：WMA、WMV。
  Asf
  /// RealMedia。
  RealMedia
  /// Flash Video。
  Flv
  /// AIFF 或 AIFC。
  Aiff
  /// Apple Core Audio Format。
  Caff
  /// Sun/NeXT AU（大端 .snd）。目前只识别容器。
  Au
  /// DPX 图像。
  Dpx
  /// IVF：VP8、VP9、AV1 的简单封装。
  Ivf
  /// 认不出。
  Unknown
}

///|
/// 给人看的容器名称，例如 "MP4"、"QuickTime"、"Matroska"、"M2TS"。
pub fn Container::label(self : Container) -> String {
  match self {
    Isobmff(brands) => isobmff_label(brands)
    Matroska("") => "EBML"
    Matroska("webm") => "WebM"
    Matroska(_) => "Matroska"
    Riff("AVI ") => "AVI"
    Riff("WAVE") => "WAV"
    Riff(form) => form
    Ogg => "Ogg"
    Flac => "FLAC"
    MpegAudio => "MP3"
    Adts => "ADTS"
    MpegPs => "MPEG-PS"
    MpegTs(true) => "M2TS"
    MpegTs(false) => "MPEG-TS"
    Mxf => "MXF"
    Asf => "ASF"
    RealMedia => "RealMedia"
    Flv => "FLV"
    Aiff => "AIFF"
    Caff => "CAF"
    Au => "AU"
    Dpx => "DPX"
    Ivf => "IVF"
    Unknown => "Unknown"
  }
}

///|
/// 按 `ftyp` 品牌判断 ISO 基础媒体文件属于哪一种。
fn isobmff_label(brands : Array[String]) -> String {
  if brands.is_empty() || brands.contains("qt  ") {
    return "QuickTime"
  }
  if brands.contains("avif") || brands.contains("avis") {
    return "AVIF"
  }
  for brand in brands {
    if brand.has_prefix("he") || brand == "mif1" || brand == "msf1" {
      return "HEIF"
    }
  }
  if brands.contains("M4A ") ||
    brands.contains("M4B ") ||
    brands.contains("M4P ") {
    return "M4A"
  }
  if brands.contains("M4V ") {
    return "M4V"
  }
  for brand in brands {
    if brand.has_prefix("3gp") {
      return "3GP"
    }
    if brand == "jp2 " || brand == "jpm " || brand == "jpx " {
      return "JPEG 2000"
    }
  }
  "MP4"
}
