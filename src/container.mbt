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
  /// AC-3 裸流（ATSC A/52）：每帧以 16 位同步字 0x0B77 起，帧长由采样率码与帧长码查表定。
  Ac3
  /// E-AC-3 裸流（ATSC A/52 Annex E）：同步字同为 0x0B77，bsid = 16，一帧含一个独立子流及其依赖子流。
  Eac3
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
  /// DPX 图像。
  Dpx
  /// IVF：VP8、VP9、AV1 的简单封装。
  Ivf
  /// Y4M：YUV4MPEG2 裸流（mjpegtools 管道格式，头行 + 逐帧头 + 平面数据）。
  Y4m
  /// GXF：General Exchange Format（SMPTE ST 360）——识别只看包头（首包须为 map 包）；轨由 probe 的 gxf.mbt 从 map / UMF 出（gxf_tracks1 起，不再「不出轨」）。
  Gxf
  /// LXF：Leitch / Harris broadcast 录像交换格式（SMPTE ST 367 系）——文件以 ident `LEITCH\0\0` 起，后接包头的版本与头长（container_recognition1）。
  /// 本版只识别，不出轨。
  Lxf
  /// WTV：Windows Media Center 录制的电视节目（ASF 派生的扇区文件系统）——文件头 16 字节 GUID `B7D80020-3749-DA11-A64E-0007E95EAD8D`（container_recognition1）。
  /// 本版只识别，不出轨。
  Wtv
  /// JPEG 2000 图像：JP2 容器以 12 字节签名盒 `00 00 00 0C 6A 50 20 20 0D 0A 87 0A` 起；原始码流以 SOC + SIZ `FF 4F FF 51` 起。只识别，不出轨。
  Jpeg2000
  /// 独立 SubRip 字幕文件（`.srt`）：去 BOM 与前导空白后，首个含 `-->` 的行呈 `时:分:秒,毫秒 --> …` 时间轴形态。只识别，不出轨；内容经 captions 子包解析。
  Subrip
  /// 独立 ASS / SSA 字幕文件（`.ass` / `.ssa`）：去 BOM 与前导空白后以 `[Script Info]` 或 `[Events]` 起（大小写无关）。只识别，不出轨。
  Ass
  /// 独立 WebVTT 字幕文件（`.vtt`）：去 BOM 与前导空白后以 `WEBVTT` 起。只识别，不出轨。
  WebVtt
  /// DTS 裸流（ETSI TS 102 114 核心流）：每帧以 32 位同步字 0x7FFE8001 起，帧头按 Table 5-1 校验（container_recognition1）。本版只识别，不出轨。
  Dts
  /// TrueHD 裸流（Dolby MLP FBA，stream_type 0xBA）：access unit 头 + major sync 0xF8726FBA + 校验和（container_recognition1）。本版只识别，不出轨。
  Truehd
  /// MPEG-1/2 Video 裸流（ISO/IEC 11172-2 / 13818-2 视频基本流）：文件以序列头 `00 00 01 B3` 起，序列头合法且矩阵后紧跟
  /// 序列扩展 / 图像 / user_data / GOV，首窗内有图像起始码（mpeg_es_recognition1）。MPEG-1 与 MPEG-2 共用本变体，label 区分由
  /// 序列扩展存在与否决定但不在此暴露。本版只识别，不出轨。
  Mpeg12Video
  /// MPEG-4 Visual 裸流（ISO/IEC 14496-2 视频对象层基本流）：首窗内有合法 VOL（`00 00 01 2x`，marker / 时基 / 尺寸核过）与 VOP
  /// （`00 00 01 B6`），无 reserved 起始码（mpeg_es_recognition1）。本版只识别，不出轨。
  Mpeg4Visual
  /// BDMV 入口文件（Blu-ray 的 index.bdmv / MovieObject.bdmv / .mpls / .clpi 单文件）：type_indicator INDX/MOBJ/MPLS/CLPI + version
  /// 高 2 字节 ASCII "01"/"02"/"03"（disc_recognition1；MediaInfo File_Bdmv.cpp）。只识别入口文件，不出轨；目录识别另走 `disc_sniff`。
  Bdmv
  /// DVD-Video 的 IFO（VIDEO_TS.IFO = VMG / VTS_nn_n.IFO = VTS 单文件）：首 12 字节 `DVDVIDEO-VMG` / `DVDVIDEO-VTS`、文件 ≥ 2048
  /// （disc_recognition1；MediaInfo File_Dvdv.cpp）。只识别入口文件，不出轨；目录识别另走 `disc_sniff`。
  DvdVideo
  /// Sun/NeXT AU（.snd）：文件以魔数 `.snd` 起，后接五个大端 u32（header size / data size / encoding / sample rate / channels），
  /// info 字段填到 header size（au_recognition1；字节依据见 sniff.mbt `au_header_ok`）。本版只识别，不出轨。
  Au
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
    Ac3 => "AC-3"
    Eac3 => "E-AC-3"
    MpegPs => "MPEG-PS"
    MpegTs(true) => "M2TS"
    MpegTs(false) => "MPEG-TS"
    Mxf => "MXF"
    Asf => "ASF"
    RealMedia => "RealMedia"
    Flv => "FLV"
    Aiff => "AIFF"
    Caff => "CAF"
    Dpx => "DPX"
    Ivf => "IVF"
    Y4m => "Y4M"
    Gxf => "GXF"
    Lxf => "LXF"
    Wtv => "WTV"
    Dts => "DTS"
    Truehd => "TrueHD"
    Jpeg2000 => "JPEG 2000"
    Subrip => "SubRip"
    Ass => "ASS"
    WebVtt => "WebVTT"
    Mpeg12Video => "MPEG Video"
    Mpeg4Visual => "MPEG-4 Visual"
    Bdmv => "BDMV"
    DvdVideo => "DVD-Video"
    Au => "AU"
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
