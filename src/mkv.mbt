// mkv.mbt — Matroska / WebM（EBML）元数据读取：段内 Info（时间基、时长）与 Tracks
// （轨号、类型、语言、名称、编码、像素尺寸、采样率、声道、位深、隔行标志、Colour 里的色彩原色 /
// 传递 / 矩阵 / 范围 / 每通道位数）。
//
// 分两层，都只读元数据、不解码、不碰媒体载荷：
//   1. 同步纯函数（本文件主体）：EBML 变长 ID / 尺寸、元素头、Info / Tracks / SeekHead 解析，
//      以及「遍历计划」——只决定下一次读哪里、读多少、读到的字节怎么解释，不做 I/O；
//   2. 异步入口 probe_mkv（文件末尾）：按计划给的 (at, want) 经 reader 读窗口，把字节喂回计划，
//      结束后把事实装进 Report。所有 I/O 只在这一层，复用 probe.mbt 的读窗口和同一份读量预算。
// 媒体载荷（Cluster、Cues 的体、Attachments、CodecPrivate 之外的码流数据）一律不读：已知尺寸的按声明
// 跳过，未知尺寸的保守停止；Info / Tracks 排在 Cluster 之后时按段内 SeekHead 定位，越界、指向自己、
// 成环的定位不跟（已访问位置不重复、跟进步数有上限）。
// 所有读取以文件长度、段边界、各窗口上限、元素数上限为界：元素头分段精确读（先 2 字节定 ID 长度，
// 再按头长补读，最多 16 字节），到文件尾 / 段尾按剩余量夹住、剩 0 不发请求；读不到、越界、非法的值一律按
// 缺值处理（None / 0 / 空数组），不抛错、不 panic、不按样本硬编码。
// Info / Tracks 读完不立刻停：线性走继续找段尾的 Tags / Chapters（Cluster 按声明跳过，最多跳
// mkv_max_cluster_skips 个，或 SeekHead 有可用条目就改跳读），跳读完接着线性走；段里可以有多个 Tags，
// 四类都齐了也不停，所以排在最后的 Tags / Chapters 也能读到；读过的位置不重读。
// 规范给了缺省值的元素，缺省时按规范取：TimestampScale 1_000_000、Language "eng"、
// SamplingFrequency 8000、Channels 1；Colour 的各项缺省或「未定义」一律留 None，不猜 HDR。
// 标签：Info 的 Title 以键 "Title"、MuxingApp / WritingApp 以键 "MuxingApp" / "WritingApp" 进 `tags`（三者各按自己在
// Info 体内的文件位置排，mkvapps1；三项都走文本总预算——Title 自 mkv_info_guard1 起）：单串超 64 KiB 或放不进剩余预算的整条不报；
// 段级 Tags 里只收归属能证实是文件级的 Tag（Targets 全 0 或
// 完整且没有 Targets；Targets / Tag 被截断、UID 空体 / 非法 / 读不出、子元素头读不出都算归属不明，不收），
// SimpleTag 按顺序、同键多值和重复都留，嵌套用「父/子」键，TagBinary / 空名 / 空值 / 半截值不收；
// 报告里标签按文件顺序、章节按开始时间排（report.mbt 的约定）。
// 章节：只取第一个 EditionFlagDefault=1 的 EditionEntry（没有就取第一个），ChapterAtom 深度优先摊平，
// 起点按纳秒，终点缺或早于起点留 None，标题取第一个有 ChapString 的 ChapterDisplay；多版本、有序、
// ChapterTranslate、ChapterProcess 都不解释、不外联。标签和章节的内容只当文本，不解析、不跟随链接。
// 字符串用标准库 `@utf8.decode_lossy` 解码（需要包里导入 moonbitlang/core/encoding/utf8）。
// 本批不读：DefaultDuration（不拿它估帧率，变帧率文件会报假值）、
// 码流头、轨时长（要扫块）、Tags 里针对轨 / 章节 / 附件的标签、附件。

// ---------- 读量与数量上限 ----------

///|
/// 每个元素头的读量：ID 最多 4 字节 + 尺寸最多 8 字节；多读几字节无妨，只解析头。
let mkv_head_len : Int32 = 16

///|
/// SeekHead 体的读量上限：条目超出部分不记。
let mkv_seekhead_cap : Int32 = 1048576

///|
/// Info 体的读量上限。
let mkv_info_cap : Int32 = 1048576

///|
/// Tracks 体的读量上限：CodecPrivate 很大的轨，后面的轨读不到就不报。
let mkv_tracks_cap : Int32 = 4194304

///|
/// EBML 头到 Segment 之间的顶层元素数上限（Void、CRC-32 之类），超过就停。
let mkv_max_top : Int32 = 8

///|
/// 段内线性遍历最多处理的元素数：Info / Tracks 前面堆了很多 Cluster 时，跳到上限就停，改走 SeekHead。
let mkv_max_elements : Int32 = 4096

///|
/// 记下的 Seek 条目数上限。
let mkv_max_seeks : Int32 = 256

///|
/// 按 SeekHead 跳转最多跟几步（含链式 SeekHead）。
let mkv_max_follows : Int32 = 16

///|
/// 最多解析的 TrackEntry 数。
let mkv_max_tracks : Int32 = 1024

///|
/// 单个字符串元素最多解码的字节数，防恶意大分配。
let mkv_max_string : Int32 = 65536

// ---------- 第三批：标签 / 章节的读量与数量上限 ----------

///|
/// Tags 体最多读这么多字节。
let mkv_tags_cap : Int32 = 4194304

///|
/// Chapters 体最多读这么多字节。
let mkv_chapters_cap : Int32 = 16777216

///|
/// 收进报告的标签条数上限（Info Title 也算一条）。
let mkv_max_tags : Int32 = 1024

///|
/// 收进报告的章节数上限（含摊平的嵌套章节）。
let mkv_max_chapters : Int32 = 4096

///|
/// SimpleTag / ChapterAtom 的嵌套深度上限。
let mkv_max_depth : Int32 = 8

///|
/// 线性走时最多连续跳过多少个 Cluster 去找段尾的 Tags / Chapters；到了就改按 SeekHead 跳或停。
let mkv_max_cluster_skips : Int32 = 1024

///|
/// 所有文本字段（标签、章节标题、Info Title）加起来最多解码这么多字节。
let mkv_max_text_total : Int32 = 4194304

///|
/// Tags 解析时最多访问的子元素数（含 SimpleTag / TagName / TagString…），防时间开销无界。
let mkv_max_tag_elems : Int32 = 65536

///|
/// Chapters 解析时最多访问的子元素数。
let mkv_max_chapter_elems : Int32 = 65536

// ---------- 元素 ID（含标记位） ----------

///|
let mkv_id_ebml : Int32 = 0x1A45DFA3

///|
let mkv_id_void : Int32 = 0xEC

///|
let mkv_id_crc32 : Int32 = 0xBF

///|
let mkv_id_segment : Int32 = 0x18538067

///|
let mkv_id_seekhead : Int32 = 0x114D9B74

///|
let mkv_id_seek : Int32 = 0x4DBB

///|
let mkv_id_seek_id : Int32 = 0x53AB

///|
let mkv_id_seek_position : Int32 = 0x53AC

///|
let mkv_id_info : Int32 = 0x1549A966

///|
/// 1.3：Info > DocTypeVersion（uint；Matroska / WebM 的文档类型版本，报告 container_version）
let mkv_id_doctype_version : Int32 = 0x4287

///|
let mkv_id_timestamp_scale : Int32 = 0x2AD7B1

///|
/// TrackEntry > DefaultDuration：每帧默认时长，**纳秒**，不随 TimestampScale 缩放（mkv_timing1）
let mkv_id_default_duration : Int32 = 0x23E383

///|
let mkv_id_duration : Int32 = 0x4489

///|
let mkv_id_tracks : Int32 = 0x1654AE6B

///|
let mkv_id_track_entry : Int32 = 0xAE

///|
let mkv_id_track_number : Int32 = 0xD7

///|
let mkv_id_track_type : Int32 = 0x83

///|
/// 1.3：TrackEntry > FlagDefault / FlagForced（uint；规范缺省 1 / 0，但元素缺省时不假设，只有写了才给）
let mkv_id_flag_default : Int32 = 0x88

///|
let mkv_id_flag_forced : Int32 = 0x89

///|
let mkv_id_name : Int32 = 0x536E

///|
let mkv_id_language : Int32 = 0x22B59C

///|
let mkv_id_language_ietf : Int32 = 0x22B59D

///|
let mkv_id_codec_id : Int32 = 0x86

///|
let mkv_id_video : Int32 = 0xE0

///|
let mkv_id_flag_interlaced : Int32 = 0x9A

///|
let mkv_id_pixel_width : Int32 = 0xB0

///|
let mkv_id_pixel_height : Int32 = 0xBA

///|
let mkv_id_audio : Int32 = 0xE1

///|
let mkv_id_sampling_frequency : Int32 = 0xB5

///|
let mkv_id_output_sampling_frequency : Int32 = 0x78B5

///|
let mkv_id_channels : Int32 = 0x9F

///|
let mkv_id_bit_depth : Int32 = 0x6264

// ---------- Video > Colour 的元素 ID ----------

///|
let mkv_id_colour : Int32 = 0x55B0

///|
let mkv_id_matrix_coefficients : Int32 = 0x55B1

///|
let mkv_id_bits_per_channel : Int32 = 0x55B2

///|
let mkv_id_range : Int32 = 0x55B9

///|
let mkv_id_transfer_characteristics : Int32 = 0x55BA

///|
let mkv_id_primaries : Int32 = 0x55BB

// ---------- Info > Title、Tags、Chapters 的元素 ID ----------

///|
let mkv_id_title : Int32 = 0x7BA9

///|
/// Info > MuxingApp（UTF-8：封装软件或库，Matroska 元素表 0x4D80；RFC 9559 §5.1.2.13）。
let mkv_id_muxing_app : Int32 = 0x4D80

///|
/// Info > WritingApp（UTF-8：写入软件，Matroska 元素表 0x5741；RFC 9559 §5.1.2.14）。
let mkv_id_writing_app : Int32 = 0x5741

///|
let mkv_id_cluster : Int32 = 0x1F43B675

///|
let mkv_id_tags : Int32 = 0x1254C367

///|
let mkv_id_tag : Int32 = 0x7373

///|
let mkv_id_targets : Int32 = 0x63C0

///|
let mkv_id_tag_track_uid : Int32 = 0x63C5

///|
/// Targets > TargetTypeValue（RFC 9559 §5.1.8.1.1.1，uint，默认 50；mkv_track_bps1 只用于层级口径）。
let mkv_id_target_type_value : Int32 = 0x68CA

///|
/// TrackEntry > TrackUID（0x73C5，uint，mkv_track_bps1）：注意与 Targets > TagTrackUID（0x63C5）是两个元素。
let mkv_id_track_uid : Int32 = 0x73C5

///|
let mkv_id_tag_edition_uid : Int32 = 0x63C9

///|
let mkv_id_tag_chapter_uid : Int32 = 0x63C4

///|
let mkv_id_tag_attachment_uid : Int32 = 0x63C6

///|
let mkv_id_simple_tag : Int32 = 0x67C8

///|
let mkv_id_tag_name : Int32 = 0x45A3

///|
let mkv_id_tag_string : Int32 = 0x4487

///|
let mkv_id_tag_binary : Int32 = 0x4485

///|
let mkv_id_chapters : Int32 = 0x1043A770

///|
let mkv_id_edition_entry : Int32 = 0x45B9

///|
let mkv_id_edition_flag_default : Int32 = 0x45DB

///|
let mkv_id_chapter_atom : Int32 = 0x00B6

///|
let mkv_id_chapter_time_start : Int32 = 0x91

///|
let mkv_id_chapter_time_end : Int32 = 0x92

///|
let mkv_id_chapter_display : Int32 = 0x80

///|
let mkv_id_chap_string : Int32 = 0x85

// ---------- 字节原语 ----------

///|
/// 读 `data[at]`，越界返回 -1。
fn mkv_byte(data : Bytes, at~ : Int32) -> Int32 {
  match data.get(at) {
    Some(b) => b.to_int()
    None => -1
  }
}

///|
/// 读一个 EBML 变长整数：首字节里第一个 1 既是标记位也定长度（最多 `max_len` 字节）。
/// 返回 (值, 长度, 值位是否全 1)；`keep_marker` 为 true 保留标记位（元素 ID），false 去掉（尺寸）。
/// 数据不够、首字节为 0、长度超过 `max_len` 时返回 None。
fn mkv_vint(
  data : Bytes,
  at~ : Int32,
  keep_marker~ : Bool,
  max_len~ : Int32,
) -> (Int64, Int32, Bool)? {
  let first = mkv_byte(data, at~)
  if first < 0 {
    return None
  }
  let mut width = 1
  let mut mask = 0x80
  while width <= 8 && (first & mask) == 0 {
    width = width + 1
    mask = mask >> 1
  }
  if width > max_len || at + width > data.length() {
    return None
  }
  let value_mask = mask - 1
  // 值在 Int64 上累加：8 字节尺寸的值位有 56 位，Int32 装不下
  let mut value : Int64 = (if keep_marker { first } else { first & value_mask }).to_int64()
  let mut all_ones = (first & value_mask) == value_mask
  for i = at + 1; i < at + width; i = i + 1 {
    let b = mkv_byte(data, at=i)
    value = (value << 8) | b.to_int64()
    all_ones = all_ones && b == 0xFF
  }
  Some((value, width, all_ones))
}

///|
/// 元素头（私有）：`id` 含标记位，`size` 是体长，`known` 为 false 是未知尺寸，`len` 是头长。
priv struct MkvHeader {
  id : Int32
  size : Int64
  known : Bool
  len : Int32
}

///|
/// 从 `data[at..]` 读元素头。数据不够、ID 超过 4 字节、尺寸超过 8 字节、首字节为 0 都返回 None。
fn mkv_read_header(data : Bytes, at~ : Int32) -> MkvHeader? {
  guard mkv_vint(data, at~, keep_marker=true, max_len=4)
    is Some((id, id_width, _)) else {
    return None
  }
  guard mkv_vint(data, at=at + id_width, keep_marker=false, max_len=8)
    is Some((size, size_width, all_ones)) else {
    return None
  }
  Some({ id: id.to_int(), size, known: !all_ones, len: id_width + size_width, })
}

///|
/// 元素体终点（绝对，64 位）：已知尺寸取 `body_start + size` 与 `limit` 的较小者——先比后加，
/// 不让恶意大尺寸把偏移加溢出；未知尺寸取 `limit`。调用方保证 `body_start` 不超过 `limit`。
fn mkv_body_end(
  body_start : Int64,
  size~ : Int64,
  known~ : Bool,
  limit~ : Int64,
) -> Int64 {
  if known && size <= limit - body_start {
    body_start + size
  } else {
    limit
  }
}

///|
/// 无符号整数元素体（1..8 字节大端）。长度 0、超过 8 字节、越界、放不进 Int64 返回 None。
fn mkv_uint(data : Bytes, start : Int32, end : Int32) -> Int64? {
  let n = end - start
  if n < 1 || n > 8 || start < 0 || end > data.length() {
    return None
  }
  if n == 8 && mkv_byte(data, at=start) > 0x7F {
    return None
  }
  let mut v = 0L
  for i = start; i < end; i = i + 1 {
    v = v * 256L + mkv_byte(data, at=i).to_int64()
  }
  Some(v)
}

///|
/// UID 元素体（1..8 字节大端，UInt64 **全宽按位存** Int64，mkv_track_bps1）：TrackUID / TagTrackUID 的规范类型是 uint，
/// 值域到 2^64−1，不能用 mkv_uint（≥ 2^63 会拒）。长度 0、超过 8、越界返回 None。只做位级相等比较，绝不当有符号数排序。
fn mkv_uid64(data : Bytes, start : Int32, end : Int32) -> Int64? {
  let n = end - start
  if n < 1 || n > 8 || start < 0 || end > data.length() {
    return None
  }
  let mut v = 0L
  for i = start; i < end; i = i + 1 {
    v = (v << 8) | mkv_byte(data, at=i).to_int64()
  }
  Some(v)
}

///|
/// 浮点元素体：4 字节是 Float、8 字节是 Double，其余长度返回 None。
fn mkv_float(data : Bytes, start : Int32, end : Int32) -> Double? {
  let n = end - start
  if start < 0 || end > data.length() {
    return None
  }
  if n == 4 {
    let mut bits : Int32 = 0
    for i = start; i < end; i = i + 1 {
      bits = (bits << 8) | mkv_byte(data, at=i)
    }
    Some(Float::reinterpret_from_int(bits).to_double())
  } else if n == 8 {
    let mut bits : Int64 = 0L
    for i = start; i < end; i = i + 1 {
      bits = (bits << 8) | mkv_byte(data, at=i).to_int64()
    }
    Some(bits.reinterpret_as_uint64().reinterpret_as_double())
  } else {
    None
  }
}

///|
/// 字符串元素体按 UTF-8 解码，用标准库 `@utf8.decode_lossy`：非法序列（截断、长编码、代理区、超范围）
/// 由标准库换成 U+FFFD（替换个数按标准库口径，可能一个坏序列只换一个，不再逐字节换）。
/// 最多解码 `mkv_max_string` 字节，防恶意大分配；起点为负、范围为空或越界返回空串。
fn mkv_utf8(data : Bytes, start : Int32, end~ : Int32) -> String {
  if start < 0 || end <= start || start >= data.length() {
    return ""
  }
  let capped = if end - start > mkv_max_string {
    start + mkv_max_string
  } else {
    end
  }
  let stop = if capped > data.length() { data.length() } else { capped }
  @utf8.decode_lossy(data[start:stop])
}

///|
/// `pos` 处的子元素范围（同步，32 位）：头读不出、尺寸未知、体起点越过 `end` 返回 None。
/// 返回 (ID, 体起点, 体终点, 头长, 是否完整)。体终点取声明终点与 `end` 的较小者；
/// 完整表示声明终点没有超过 `end`（没被截断）。
fn mkv_child(
  data : Bytes,
  pos : Int32,
  end~ : Int32,
) -> (Int32, Int32, Int32, Int32, Bool)? {
  guard mkv_read_header(data, at=pos) is Some(h) else { return None }
  if !h.known {
    return None
  }
  let bs = pos + h.len
  if bs > end {
    return None
  }
  let declared_end = bs.to_int64() + h.size
  let be = if declared_end > end.to_int64() {
    end
  } else {
    declared_end.to_int()
  }
  Some((h.id, bs, be, h.len, declared_end <= end.to_int64()))
}

// ---------- 编解码器命名 ----------

///|
fn mkv_video_codec(codec_id : String) -> String? {
  match codec_id {
    "V_MPEG4/ISO/AVC" => Some("h264")
    "V_MPEGH/ISO/HEVC" => Some("hevc")
    "V_MPEGI/ISO/VVC" => Some("vvc")
    "V_AV1" => Some("av1")
    "V_VP8" => Some("vp8")
    "V_VP9" => Some("vp9")
    "V_MPEG4/ISO/ASP" => Some("mpeg4")
    "V_MPEG2" => Some("mpeg2video")
    "V_MPEG1" => Some("mpeg1video")
    "V_THEORA" => Some("theora")
    "V_PRORES" => Some("prores")
    "V_FFV1" => Some("ffv1")
    "V_MJPEG" => Some("mjpeg")
    "V_DIRAC" => Some("dirac")
    _ => None
  }
}

///|
/// `A_AAC/…`、`A_DTS/…` 这些带后缀的一律归到同一家族；PCM 按位深和小端 / 大端分。
fn mkv_audio_codec(codec_id : String, bit_depth~ : Int32?) -> String? {
  if codec_id == "A_AAC" || codec_id.has_prefix("A_AAC/") {
    return Some("aac")
  }
  if codec_id == "A_DTS" || codec_id.has_prefix("A_DTS/") {
    return Some("dts")
  }
  if codec_id == "A_MPEG/L3" {
    return Some("mp3")
  }
  if codec_id == "A_MPEG/L2" {
    return Some("mp2")
  }
  if codec_id == "A_MPEG/L1" {
    return Some("mp1")
  }
  if codec_id == "A_PCM/INT/LIT" || codec_id == "A_PCM/INT/BIG" {
    let be = codec_id == "A_PCM/INT/BIG"
    return match bit_depth {
      Some(8) => Some("pcm_u8")
      Some(16) => Some(if be { "pcm_s16be" } else { "pcm_s16le" })
      Some(24) => Some(if be { "pcm_s24be" } else { "pcm_s24le" })
      Some(32) => Some(if be { "pcm_s32be" } else { "pcm_s32le" })
      _ => None
    }
  }
  if codec_id == "A_PCM/FLOAT/IEEE" {
    return match bit_depth {
      Some(32) => Some("pcm_f32le")
      Some(64) => Some("pcm_f64le")
      _ => None
    }
  }
  match codec_id {
    "A_AC3" => Some("ac3")
    "A_EAC3" => Some("eac3")
    "A_TRUEHD" => Some("truehd")
    "A_OPUS" => Some("opus")
    "A_VORBIS" => Some("vorbis")
    "A_FLAC" => Some("flac")
    "A_ALAC" => Some("alac")
    "A_MLP" => Some("mlp")
    "A_WAVPACK4" => Some("wavpack")
    "A_TTA1" => Some("tta")
    _ => None
  }
}

///|
fn mkv_subtitle_codec(codec_id : String) -> String? {
  match codec_id {
    "S_TEXT/UTF8" => Some("subrip")
    "S_TEXT/SSA" | "S_TEXT/ASS" => Some("ass")
    "S_TEXT/WEBVTT" => Some("webvtt")
    "S_VOBSUB" => Some("dvdsub")
    "S_DVBSUB" => Some("dvbsub")
    "S_HDMV/PGS" => Some("pgssub")
    _ => None
  }
}

///|
/// TrackType 原值里不是视频 / 音频 / 字幕的几种，给数据轨一个处理器名；认不出返回 None。
fn mkv_type_name(track_type : Int32) -> String? {
  match track_type {
    3 => Some("complex")
    16 => Some("logo")
    18 => Some("buttons")
    32 => Some("control")
    33 => Some("metadata")
    _ => None
  }
}

///|
fn mkv_opt_str(s : String?) -> String? {
  match s {
    Some(v) => if v == "" { None } else { Some(v) }
    None => None
  }
}

// ---------- Info ----------

///|
/// Info 里读到的事实（私有，不进报告接口）。
priv struct MkvInfo {
  /// TimestampScale：每 tick 多少纳秒；缺省按规范默认 1_000_000。
  mut scale : Int64
  /// TimestampScale 写了但非法（0、放不进 Int64）：有时长也不报。
  mut scale_bad : Bool
  /// TimestampScale 已有一份完整（非空）的声明（哪怕值非法）：之后再来截断的重复项不碰它（mkv_info_guard1）
  mut scale_seen : Bool
  /// Duration 的原值（tick 数）；None 表示没有或不是 4 / 8 字节浮点。
  mut ticks : Double?
  /// 1.3：Info > DocTypeVersion 原值；没写 / 截断 / 非法 → None
  mut doc_type_version : Int64?
  /// Info > Title 的文本；没有或为空是 None。
  mut title : String?
  /// Info 直系文本字段各自在 Info 体内的偏移（报告按文件位置排序；-1 = 没记到）：Title / MuxingApp / WritingApp。
  mut title_pos : Int32
  mut muxing_pos : Int32
  mut writing_pos : Int32
  /// Info > MuxingApp / WritingApp 的文本（mkvapps1）：没有、空体、不完整、超过 mkv_max_string 都是 None；
  /// 第一个非空为准（与 Title 同口径），非法 UTF-8 按既有 decode_lossy 换 U+FFFD；不由它猜软件角色。
  mut muxing : String?
  mut writing : String?
  /// Info > SegmentUID（16 字节二进制的副本）：ChapterSegmentUID 要和它比才知道章是不是本段的。
  /// 没写、或不是完整的 16 字节就是 None。
  mut seg_uid : Bytes?
  /// Info > DateUTC 的原值（有符号 64 位大端，纳秒，自 2001-01-01T00:00:00Z）；只认完整的 8 字节，否则 None。
  mut date_utc_ns : Int64?
}

///|
/// Info > DateUTC（Matroska 规范 §7.2.4：有符号 64 位整数，纳秒，起点 2001-01-01T00:00:00Z）。
let mkv_id_date_utc : Int32 = 0x4461

///|
/// 2001-01-01T00:00:00Z 的 Unix 秒（DateUTC 的原点换算到 Unix）。
let mkv_date_utc_epoch : Int64 = 978307200L

///|
/// DateUTC 原值 → Unix 秒：按纳秒向负无穷取整（负原值时先减去余数再除），原点偏移 978307200；换算放不进 Int64 → None。
fn mkv_date_utc_unix(ns : Int64) -> Int64? {
  let secs = if ns < 0L && ns % 1000000000L != 0L {
    ns / 1000000000L - 1L
  } else {
    ns / 1000000000L
  }
  if secs > 9223372036854775807L - mkv_date_utc_epoch ||
    secs < -9223372036854775807L - 1L + mkv_date_utc_epoch {
    None
  } else {
    Some(secs + mkv_date_utc_epoch)
  }
}

///|
/// 恰 8 字节的有符号大端整数（DateUTC 专用；mkv_uint 对 ≥ 2^63 的 8 字节值会拒，这里按位模式当 Int64 读）。
fn mkv_date_utc_ns(data : Bytes, start : Int32, end : Int32) -> Int64? {
  if end - start != 8 || start < 0 || end > data.length() {
    return None
  }
  let mut v : Int64 = 0L
  for i = start; i < end; i = i + 1 {
    v = (v << 8) | mkv_byte(data, at=i).to_int64()
  }
  Some(v)
}

///|
/// Info > SegmentUID（16 字节）。
let mkv_id_segment_uid : Int32 = 0x73A4

///|
/// 解析 Info 体：TimestampScale、Duration、SegmentUID、Title，以及 MuxingApp / WritingApp（mkvapps1，走文本总预算），
/// 其余子元素跳过。单个字段解析失败不中止，按缺值处理。
fn mkv_parse_info(
  data : Bytes,
  start : Int32,
  end : Int32,
  p : MkvPlan,
) -> Unit {
  // MuxingApp / WritingApp 走文本总预算（与 SimpleTag / Chapters 共用 p.text_left），所以要拿整个计划
  let info = p.info
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= pos {
      break
    }
    if id == mkv_id_doctype_version {
      // 1.3：只认完整体（截断 / 空体 / 放不进 Int64 → 不给）；重复出现以首份合法值为准（与 TimestampScale 的「先到不碰」同口径）
      if ok && be > bs && info.doc_type_version is None {
        match mkv_uint(data, bs, be) {
          Some(v) => if v >= 0L { info.doc_type_version = Some(v) }
          None => ()
        }
      }
    }
    if id == mkv_id_timestamp_scale {
      // 只认完整的（mkv_info_guard1）：声明体没读全时 mkv_child 把终点夹到父体末，残字节会被 mkv_uint 当成短合法值
      //（声明 2 剩 0F → 假的 15 ns/tick → 假时长 / 假码率）。截断 = 写了但坏：不偷补规范缺省 1_000_000 → scale_bad；
      // 先前已有完整声明（哪怕值非法）则保留、不被截断的重复项碰。完整空体既有语义不动（空元素取缺省，RFC 8794 §6.1）。
      if !ok {
        if !info.scale_seen {
          info.scale_bad = true
        }
      } else if be > bs {
        info.scale_seen = true
        match mkv_uint(data, bs, be) {
          Some(v) => if v > 0 { info.scale = v } else { info.scale_bad = true }
          None => info.scale_bad = true
        }
      }
    } else if id == mkv_id_segment_uid && be > bs && ok && be - bs == 16 {
      // 只认完整的 16 字节；其它长度当没写
      info.seg_uid = Some(data[bs:be].to_owned())
    } else if id == mkv_id_duration {
      // 只认完整的：声明 8 剩 4 会被 mkv_float 当成合法 f32（f64 1000.0 的前 4 字节≈2.12）→ 假时长。
      // 截断 = 写了但坏 → 忽略（保留先前的完整值）；空体既有口径不动。
      // 原始 tick 按规范 range > 0 只收正数（§5.1.2.10）：显式 +0 / −0 不是合法时长 → 无可靠时长、无派生码率
      //（旧行为报 0/1e9，mkv_info_guard1 改）；NaN 比较为假自然落空；正的小值照旧交给 mkv_duration_ns 舍入。
      if ok && be > bs {
        match mkv_float(data, bs, be) {
          Some(f) => if f > 0.0 { info.ticks = Some(f) }
          None => ()
        }
      }
    } else if id == mkv_id_date_utc && be > bs && ok && be - bs == 8 {
      // DateUTC：只认完整的 8 字节有符号整数；截断 / 其它长度当没写
      match mkv_date_utc_ns(data, bs, be) {
        Some(ns) => info.date_utc_ns = Some(ns)
        None => ()
      }
    } else if id == mkv_id_title && be > bs && ok && info.title is None {
      // 只认第一个非空 Title；控制字符原样保留（输出层负责转义）；记它在 Info 体内的偏移供报告按位置排。
      // 文本走总预算 mkv_utf8_capped（mkv_info_guard1，与软件标签 / SimpleTag / 章节共享 p.text_left）：
      // 初版用裸 mkv_utf8——超 64 KiB 会静默留前缀、且不扣预算；现在单串超上限整条不报、预算不扣、不出半截值。
      let (s, used) = mkv_utf8_capped(data, bs, end=be, p)
      if used > 0 {
        info.title = Some(s)
        info.title_pos = pos
      }
    } else if (id == mkv_id_muxing_app || id == mkv_id_writing_app) &&
      be > bs &&
      ok &&
      (if id == mkv_id_muxing_app {
        info.muxing is None
      } else {
        info.writing is None
      }) {
      // MuxingApp / WritingApp（mkvapps1）：只认 Info 直系、完整、非空的元素；文本走总预算 mkv_utf8_capped
      //（与 SimpleTag / Chapters 共用 p.text_left）：单串超过 mkv_max_string 或放不进剩余预算的整条不报
      //（不把封顶截出来的半截值当事实）；两条分支不同：单串超过 mkv_max_string 直接不报、预算不扣；
      // 放不进剩余预算才整条不报并把预算归零。坏 UTF-8 换 U+FFFD 后的膨胀也扣；第一个非空为准。
      let (s, used) = mkv_utf8_capped(data, bs, end=be, p)
      if used > 0 {
        if id == mkv_id_muxing_app {
          info.muxing = Some(s)
          info.muxing_pos = pos
        } else {
          info.writing = Some(s)
          info.writing_pos = pos
        }
      }
    }
    pos = be
  }
}

///|
/// Info 的时长换成整数纳秒：Duration(tick) × TimestampScale(ns/tick)，按 Double 相乘后四舍五入。
/// 任一项缺失或非法（非有限、负数、≥ 2^63）返回 None。
fn mkv_duration_ns(info : MkvInfo) -> Int64? {
  if info.scale_bad || info.scale <= 0L {
    return None
  }
  let ticks = match info.ticks {
    None => return None
    Some(v) => v
  }
  let ns = ticks * info.scale.to_double()
  if ns.is_finite() && ns >= 0.0 && ns < 9223372036854775808.0 {
    Some(ns.round().to_int64())
  } else {
    None
  }
}

// ---------- Tracks ----------

///|
/// TrackEntry 里读到的事实（私有，不进报告接口）。子元素顺序随意，全部先存原值、装报告时再解释。
priv struct MkvTrack {
  /// 轨号；0 表示没读到或非法，这样的轨不进报告。
  mut number : Int32
  /// TrackUID（0x73C5，UInt64 全宽按位存 Int64，mkv_track_bps1）；None = 没写 / 空体 / 长度非 1..8 / 截断 / 重复（mkv_track_bps2/3）。
  /// 只用于与轨级 Tag 的 TagTrackUID 精确匹配（mkv_uid64），不进报告。
  mut uid : Int64?
  /// TrackEntry 里 TrackUID 元素出现过（mkv_track_bps3，按出现计数——不问完整性；出现 >1 次 → uid 永久 None）。
  mut uid_seen : Bool
  /// TrackType 原值（1 视频、2 音频、17 字幕）；0 表示没读到。
  mut track_type : Int32
  mut name : String?
  mut language : String?
  mut language_ietf : String?
  /// Language 写了但体被截断（mkv_entry_trunc1）：不拿残字节当语种，装配时也不强补缺省 eng
  mut language_bad : Bool
  mut codec_id : String?
  mut width : Int32
  mut height : Int32
  /// 1.7：SPS 编码尺寸（只在 ≠ 显示尺寸时给；None = 无裁剪 / 未读到）
  mut stored_width : Int32?
  mut stored_height : Int32?
  /// FlagInterlaced 规范：0 未指定、1 隔行、2 逐行；缺省或非法为 None。1 → Some(true)、2 → Some(false)。
  mut interlaced : Bool?
  /// SamplingFrequency / OutputSamplingFrequency 的原值（Hz）。
  mut sampling_hz : Double?
  mut output_hz : Double?
  /// SamplingFrequency 写了但不是 4 / 8 字节浮点。
  mut sampling_bad : Bool
  /// 声道数：-1 缺省（按规范默认 1）、-2 写了但非法、≥ 0 是原值。
  mut channels : Int32
  mut bit_depth : Int32?
  // Video > Colour 的原值：-1 缺省、-2 规范值 2（未定义）或非法、0..255 是原值；
  // full_range 的 None 是缺省或值不是 1 / 2（0 未指定、3 由其他信息决定、非法），1（有限）→ false、2（全）→ true。
  mut primaries : Int32
  mut transfer : Int32
  mut matrix : Int32
  mut full_range : Bool?
  // BitsPerChannel：-1 缺省或非法（0），≥ 1 是原值。
  mut bits_per_channel : Int32
  // Video > Colour > MaxCLL / MaxFALL（cd/m²，uint 原值；mkvhdr1，见 mkv_hdr.mbt）：None 没写 / 非法 / 截断 / 重复冲突，
  // Some 是原值（零长与显式零都是 0，RFC 8794 §6.1 / §7.2）；*_blocked 置位后该槽不再采信。只到私有轨，报告 / JSON 在合流版另做。
  mut max_cll : Int64?
  mut max_fall : Int64?
  mut cll_blocked : Bool
  mut fall_blocked : Bool
  /// Video > Colour > MasteringMetadata 十项原值（槽序见 mkv_hdr.mbt）；None = 这个元素没出现（或出现时已不完整且未建槽）。
  mut mastering : MkvMastering?
  // CodecPrivate（TrackEntry 直接子元素，≤ mkv_codec_private_cap 字节的副本）与从中可证的事实：
  // -2 表示不采信（坏 magic / 版本不符 / 截断 / 位深映射未核），-1 表示没有。
  mut codec_private : Bytes?
  /// AV1 配置记录：色度 0=Monochrome 1=4:2:0 2=4:2:2 3=4:4:4。
  mut cp_chroma : Int32
  /// AV1 / Opus / Vorbis 里可证的位深（目前只有 AV1 profile 0）。
  mut cp_bit_depth : Int32
  /// Vorbis 识别头的标称码率（bit/s，>0 才记）。
  mut cp_bitrate : Int64?
  /// TrackEntry > DefaultDuration（纳秒，不随 TimestampScale 缩放）：None 没写、0 / 空体 / 截断 / 放不进 Int64 / 重复冲突；
  /// Some 是 > 0 的原值。音频轨的 DefaultDuration 是包时长，只给视频轨用（mkv_timing1）。
  mut default_duration_ns : Int64?
  /// DefaultDuration 出现过非法值或重复冲突：置位后整个槽不采信（后面的合法值也不补）。
  mut dd_conflict : Bool
  /// 1.3：TrackEntry > FlagDefault / FlagForced 原值（0 / 1；元素缺省 / 截断 / 非法 → None，不按规范缺省假设）
  mut flag_default : Int64?
  mut flag_forced : Int64?
  /// 帧率槽（轨声明的默认帧间隔 1e9 / DefaultDuration；SPS VUI timing 只在轨没写时补，冲突则清空）。
  mut frame_rate : Rational?
  /// 轨写了时序但不可信（DD 重复冲突 / 0 / 空体 / 截断 / 溢出，或 FlagInterlaced=1 分不清帧 / 场）：
  /// 置位后 SPS VUI timing 也不许回填——「没写」和「写了不可信」分开（mkv_timing2）。
  mut frame_rate_blocked : Bool
  /// FlagInterlaced 重复出现且语义不同（1 后 2 / 2 后 1）：分不清帧还是场，interlaced 留 None、帧率也不给（mkv_timing3）。
  mut interlaced_conflict : Bool
  /// Cluster 载荷累计（mkv_cluster.mbt）；没读到块时是 None
  mut payload : MkvTrackPayload?
  /// CodecPrivate 里可证的编码档位原值（AVC / HEVC 的 SPS、AV1 的序列头）；没有 → None。装报告时按 codec_id 换规范名
  mut grade : MkvGrade?
}

///|
/// CodecPrivate 里读到的编码档位原值（私有）：profile 是 AVC / HEVC 的 profile_idc、AV1 的 seq_profile；
/// constraints 是 AVC 的 constraint_set 标志；level 是 AVC / HEVC 的 level_idc、AV1 的 seq_level_idx；
/// tier 是 HEVC 的 general_tier_flag / AV1 的 seq_tier（-1 = 没有）；compat_rext 是 HEVC 的兼容标志 flag[4]。
priv struct MkvGrade {
  profile : Int32
  constraints : Int32
  level : Int32
  tier : Int32
  compat_rext : Bool
  /// AVC 的 SPS max_num_ref_frames（ue(v) 原值）；HEVC / 未读为 -1。1.1 起外露为视频轨 ref_frames
  ref_frames : Int64
  /// 1.3：AVC 的 PPS entropy_coding_mode_flag（avc_parse_config 读；未读 / 多条不一致 → None）
  cabac : Bool?
}

///|
/// CodecPrivate 最多保留这么多字节的副本。
let mkv_codec_private_cap : Int32 = 65536

///|
/// ChapterAtom > ChapterSegmentUID：非 0 表示这一章（含其子章）属于别的段的 timeline，不登记成本段章节。
/// ChapterSegmentUUID（RFC 9559 §5.1.7.1.4.6，行 3213；登记表行 6945）。初版写成 0x63E4（RFC 里不存在），
/// 真实文件的外段引用从未被识别；mkv_chapter_uuid1 纠正，旧编号按未知字段跳过。
let mkv_id_chapter_segment_uid : Int32 = 0x6E67

///|
/// TrackEntry > CodecPrivate。
let mkv_id_codec_private : Int32 = 0x63A2

///|
fn mkv_track_default() -> MkvTrack {
  {
    number: 0,
    uid: None,
    uid_seen: false,
    track_type: 0,
    name: None,
    language: None,
    language_ietf: None,
    language_bad: false,
    codec_id: None,
    width: 0,
    height: 0,
    interlaced: None,
    sampling_hz: None,
    output_hz: None,
    sampling_bad: false,
    channels: -1,
    bit_depth: None,
    primaries: -1,
    transfer: -1,
    matrix: -1,
    full_range: None,
    bits_per_channel: -1,
    max_cll: None,
    max_fall: None,
    cll_blocked: false,
    fall_blocked: false,
    mastering: None,
    codec_private: None,
    cp_chroma: -1,
    cp_bit_depth: -1,
    cp_bitrate: None,
    default_duration_ns: None,
    dd_conflict: false,
    flag_default: None,
    flag_forced: None,
    frame_rate: None,
    frame_rate_blocked: false,
    interlaced_conflict: false,
    payload: None,
    grade: None,
    stored_width: None,
    stored_height: None,
  }
}

///|
/// DefaultDuration 合法值（> 0、完整元素、放得进 Int64）：第一次记下，重复且相同不动，重复且不同 → 整个槽不采信。
fn mkv_set_default_duration(t : MkvTrack, d : Int64) -> Unit {
  match t.default_duration_ns {
    None => if !t.dd_conflict { t.default_duration_ns = Some(d) }
    Some(prev) => if prev != d { mkv_bad_default_duration(t) }
  }
}

///|
/// DefaultDuration 出现 0 / 空体 / 截断 / 非法：整个槽不采信，后面的合法值也不补；并禁止 VUI 回填。
fn mkv_bad_default_duration(t : MkvTrack) -> Unit {
  t.dd_conflict = true
  t.default_duration_ns = None
  t.frame_rate_blocked = true
}

///|
/// 把轨声明的默认帧间隔换算成帧率：1 000 000 000 / DefaultDuration（纳秒，不随 TimestampScale 缩放），精确有理数约分，
/// 不把舍入纳秒吸到最近整数或常见分数。只给视频轨；FlagInterlaced=1 时分不清是帧还是场的时长 → 不猜，且 VUI 也不许补
///（容器说隔行、SPS 时钟说逐行固定，两边对不上，不替任何一方下结论）；DD 不可信同理。
/// 这是轨声明的默认间隔，不是测量值，不证明 CFR 或总帧数。轨没写 DD 也不隔行 → 槽空且不锁，留给 avc_apply 用 VUI 补。
fn mkv_apply_default_duration(t : MkvTrack) -> Unit {
  if t.track_type != 1 {
    return
  }
  if t.dd_conflict {
    t.frame_rate_blocked = true
    return
  }
  if t.interlaced == Some(true) || t.interlaced_conflict {
    t.frame_rate_blocked = true
    return
  }
  let dd = match t.default_duration_ns {
    Some(d) => d
    None => return
  }
  match Rational::make(num=1000000000L, den=dd) {
    Some(r) => t.frame_rate = Some(r)
    None => t.frame_rate_blocked = true
  }
}

///|
/// 解析 Tracks 体：逐个 TrackEntry，只解析完整读到的；其余子元素跳过。
fn mkv_parse_tracks(
  data : Bytes,
  start : Int32,
  end : Int32,
  out : Array[MkvTrack],
) -> Unit {
  let mut pos = start
  while pos + 2 <= end && out.length() < mkv_max_tracks {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      break
    }
    if be <= pos {
      break
    }
    if id == mkv_id_track_entry && complete {
      let t = mkv_track_default()
      mkv_parse_track_entry(data, bs, be, t)
      // 轨声明的默认帧间隔先落槽，CodecPrivate（SPS VUI timing）只在槽空时补、冲突则清空
      mkv_apply_default_duration(t)
      mkv_apply_codec_private(t)
      out.push(t)
    }
    pos = be
  }
}

///|
/// 解析一个 TrackEntry：轨号、类型、名称、语言、编码 ID，以及 Video / Audio 子元素的可靠字段。
fn mkv_parse_track_entry(
  data : Bytes,
  start : Int32,
  end : Int32,
  t : MkvTrack,
) -> Unit {
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else {
      // 子元素头读不全（完整 ID 后缺尺寸 / 尺寸截半）：开头要是 DefaultDuration 的 ID，这就是一条非法的时序声明——
      // 放在 CodecPrivate 之后也一样，整个 DD 槽不采信、VUI 不得回填（mkv_timing3）；别的元素照旧停。
      if pos + 3 <= end &&
        data[pos] == b'\x23' &&
        data[pos + 1] == b'\xE3' &&
        data[pos + 2] == b'\x83' {
        mkv_bad_default_duration(t)
      }
      break
    }
    if be <= pos {
      break
    }
    if id == mkv_id_default_duration {
      // DefaultDuration：纳秒、不随 TimestampScale 缩放；只认完整元素里 > 0 且放得进 Int64 的值；
      // 0 / 空体 / 截断 / 非法 / 重复冲突 → 整个槽不采信（mkv_timing1）
      let v = if ok && be > bs { mkv_uint(data, bs, be) } else { None }
      match v {
        Some(d) =>
          if d > 0L {
            mkv_set_default_duration(t, d)
          } else {
            mkv_bad_default_duration(t)
          }
        None => mkv_bad_default_duration(t)
      }
      // 直属原子子元素只认完整的（mkv_entry_trunc1）：声明体没读全时 mkv_child 把终点夹到父体末，
      // 残字节会被当成短合法值 / 字符串前缀——轨号残 01 会造出假轨、类型残 02 会被猜成音频。
      // 截断 = 写了但坏：轨号 / 类型不设（既有回退：轨号 ≤ 0 不收、类型 0 走 Data），其它见各分支。
    } else if id == mkv_id_track_number && ok && be > bs {
      match mkv_uint(data, bs, be) {
        Some(v) => if v >= 1L && v <= 2147483647L { t.number = v.to_int() }
        None => ()
      }
    } else if id == mkv_id_track_uid {
      // TrackUID（0x73C5，mkv_track_bps1）：全宽按位存，只给轨级 Tag 的 TagTrackUID 精确匹配用。
      // mkv_track_bps3：**按出现计数**（规范 maxOccurs 1）——先判 ID 再看完整性 / 长度：空体、9 字节、截断、有效值，
      // 任意次序出现 >1 次 → uid 永久 None；只有恰一次且完整可读才采信。
      if t.uid_seen {
        t.uid = None
      } else {
        t.uid_seen = true
        if ok && be > bs {
          t.uid = mkv_uid64(data, bs, be)
        } else {
          t.uid = None
        }
      }
    } else if id == mkv_id_track_type && ok && be > bs {
      match mkv_uint(data, bs, be) {
        Some(v) => if v >= 0L && v <= 2147483647L { t.track_type = v.to_int() }
        None => ()
      }
      // 字符串子元素同理（mkv_entry_trunc1）：截断的前缀不当名称 / 语种 / BCP 47 标签 / 编码 ID；
      // 完整空体（声明 0）既有语义不动（空串 → 装配时按「没写」处理）。
    } else if id == mkv_id_name {
      if ok {
        t.name = Some(mkv_utf8(data, bs, end=be))
      }
    } else if id == mkv_id_language {
      if ok {
        t.language = Some(mkv_utf8(data, bs, end=be))
      } else {
        t.language_bad = true
      }
    } else if id == mkv_id_language_ietf {
      if ok {
        t.language_ietf = Some(mkv_utf8(data, bs, end=be))
      }
    } else if id == mkv_id_codec_id {
      if ok {
        t.codec_id = Some(mkv_utf8(data, bs, end=be))
      }
    } else if (id == mkv_id_flag_default || id == mkv_id_flag_forced) &&
      be > bs &&
      ok {
      // 1.3：FlagDefault / FlagForced 只认完整体的 0 / 1；其它值 / 截断 / 空体不采信（不按规范缺省假设）；重复以首份为准
      let v = mkv_uint(data, bs, be)
      match v {
        Some(0L) | Some(1L) =>
          if id == mkv_id_flag_default {
            if t.flag_default is None {
              t.flag_default = v
            }
          } else if t.flag_forced is None {
            t.flag_forced = v
          }
        _ => ()
      }
    } else if id == mkv_id_video {
      mkv_parse_video(data, bs, be, t)
    } else if id == mkv_id_audio {
      mkv_parse_audio(data, bs, be, t)
    } else if id == mkv_id_codec_private &&
      ok &&
      be > bs &&
      t.codec_private is None &&
      be - bs <= mkv_codec_private_cap {
      // 只留第一份、有界的副本；CodecID 可能排在它后面，所以等 TrackEntry 读完再解释。
      // 只存完整的（mkv_entry_trunc1）：声明超长的残体哪怕恰是可解析的 OpusHead / Vorbis 头，也不产生派生字段
      t.codec_private = Some(data[bs:be].to_owned())
    }
    pos = be
  }
}

///|
/// Video 子元素：PixelWidth、PixelHeight、FlagInterlaced、Colour（色彩代码 / 范围 / 每通道位数）。
fn mkv_parse_video(
  data : Bytes,
  start : Int32,
  end : Int32,
  t : MkvTrack,
) -> Unit {
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= pos {
      break
    }
    // 整数子元素只认完整的（mkv_trunc1）：声明体没读全时 mkv_child 把终点夹到父体末，
    // 残字节会被 mkv_uint 当成短合法值——那不是文件里写的那个值；截断的一律不当值。
    if be > bs && ok && (id == mkv_id_pixel_width || id == mkv_id_pixel_height) {
      match mkv_uint(data, bs, be) {
        Some(v) =>
          if v >= 1L && v <= 2147483647L {
            if id == mkv_id_pixel_width {
              t.width = v.to_int()
            } else {
              t.height = v.to_int()
            }
          }
        None => ()
      }
    } else if id == mkv_id_flag_interlaced && be > bs && ok {
      // FlagInterlaced 规范：0 未指定（不能当「不隔行」，也不抹掉已有值）、1 隔行、2 逐行；其它留 None。
      // 重复出现且语义不同（1 后 2 / 2 后 1）→ 分不清帧还是场 → interlaced_conflict、interlaced 留 None；
      // 冲突之后再来的标志一律不采信（mkv_timing3）。
      let v = match mkv_uint(data, bs, be) {
        Some(1L) => Some(true)
        Some(2L) => Some(false)
        _ => None
      }
      match v {
        Some(now) =>
          if t.interlaced_conflict {
            // 已经冲突：再来第三个、第四个有效标志也不采信，interlaced 保持 None（报告直接取这个值）
            ()
          } else if t.interlaced is Some(prev) && prev != now {
            t.interlaced_conflict = true
            t.interlaced = None
          } else if t.interlaced is None {
            t.interlaced = Some(now)
          }
        None => ()
      }
    } else if id == mkv_id_colour {
      mkv_parse_colour(data, bs, be, t)
    }
    pos = be
  }
}

///|
/// Video > Colour 子元素：MatrixCoefficients、BitsPerChannel、Range、TransferCharacteristics、Primaries。
/// 只记文件里写了且能核实的值：原色 / 传递 / 矩阵是 H.273 整数代码，缺省或规范值 2（未定义）留 -2 → None；
/// Range 按规范 0 未指定 / 1 Broadcast Limited → false / 2 Full → true / 3 由 MatrixCoefficients 与
/// TransferCharacteristics 决定 → None，其它值也留 None；BitsPerChannel 是 Colour 的子元素，0 非法留 -1。
/// 子元素顺序随意、认不出的子元素跳过；元素被截断时只记读到的部分。
fn mkv_parse_colour(
  data : Bytes,
  start : Int32,
  end : Int32,
  t : MkvTrack,
) -> Unit {
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      break
    }
    if be <= pos {
      break
    }
    // 整数子元素只认完整的（mkv_trunc1，与 mkv_parse_video 同口径）：截断体的残字节不当成短合法值
    if be > bs &&
      complete &&
      (
        id == mkv_id_matrix_coefficients ||
        id == mkv_id_transfer_characteristics ||
        id == mkv_id_primaries
      ) {
      match mkv_uint(data, bs, be) {
        Some(v) =>
          // 规范值 2 是「未定义」，不当成代码报；放不进一个字节的是非法值
          if v == 2L {
            mkv_set_colour_code(t, id, -2)
          } else if v <= 255L {
            mkv_set_colour_code(t, id, v.to_int())
          } else {
            mkv_set_colour_code(t, id, -2)
          }
        None => mkv_set_colour_code(t, id, -2)
      }
    } else if id == mkv_id_range && be > bs && complete {
      // 规范：0 未指定、1 Broadcast Limited（有限）、2 Full（全）、3 由 MatrixCoefficients /
      // TransferCharacteristics 决定。只有 1 / 2 能证实；0 / 3 / 其它 / 放不进 Int64 都留空。
      match mkv_uint(data, bs, be) {
        Some(1L) => t.full_range = Some(false)
        Some(2L) => t.full_range = Some(true)
        _ => t.full_range = None
      }
    } else if id == mkv_id_bits_per_channel && be > bs && complete {
      // Video > Colour > BitsPerChannel（规范路径）：0 非法、>255 不认
      match mkv_uint(data, bs, be) {
        Some(v) => if v >= 1L && v <= 255L { t.bits_per_channel = v.to_int() }
        None => ()
      }
    } else if mkv_hdr_id(id) {
      // 静态亮度与母版元数据（mkvhdr1，见 mkv_hdr.mbt）：complete 来自 mkv_child，截断体不当成短合法值
      mkv_parse_hdr(data, id, bs, be, complete~, t)
    }
    pos = be
  }
}

///|
/// 把 MatrixCoefficients / TransferCharacteristics / Primaries 之一写进对应的槽。
fn mkv_set_colour_code(t : MkvTrack, id : Int32, value : Int32) -> Unit {
  if id == mkv_id_matrix_coefficients {
    t.matrix = value
  } else if id == mkv_id_transfer_characteristics {
    t.transfer = value
  } else {
    t.primaries = value
  }
}

///|
/// Audio 子元素：SamplingFrequency、OutputSamplingFrequency、Channels、BitDepth。
/// 四个数值子元素只认完整的（mkv_audio_trunc1）：声明体没读全时 mkv_child 把终点夹到父体末，残字节会被
/// mkv_uint / mkv_float 当成短合法值（1 字节 uint、4 字节 f32 都是合法正数）。截断按「写了但坏」：
/// SamplingFrequency → sampling_bad（不报，也不给规范缺省 8000）、Channels → -2（不给缺省 1）、
/// OutputSamplingFrequency / BitDepth → 不采信（PCM 编码不从坏值派生）。在先的完整值保留。
/// 完整空体（声明 0）不在「坏」列，既有语义不动：按 RFC 8794 §6.1 空元素取缺省（Channels 1、SamplingFrequency 8000），
/// RFC 9559 §4.4（行 411–418）「非零缺省的元素禁写空体」只是写入端约束，读取端不据此改判。
fn mkv_parse_audio(
  data : Bytes,
  start : Int32,
  end : Int32,
  t : MkvTrack,
) -> Unit {
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= pos {
      break
    }
    if id == mkv_id_sampling_frequency {
      if !ok {
        // 截断 = 写了但坏：不当缺省 8000。完整空体（声明 0）不在此列——既有语义不动：
        // RFC 8794 §6.1 空元素取缺省；RFC 9559 §4.4（行 411–418）「非零缺省的元素禁写空体」是写入端约束
        if t.sampling_hz is None {
          t.sampling_bad = true
        }
      } else if be > bs {
        match mkv_float(data, bs, be) {
          Some(f) => t.sampling_hz = Some(f)
          None => t.sampling_bad = true
        }
      }
    } else if id == mkv_id_output_sampling_frequency {
      if ok && be > bs {
        match mkv_float(data, bs, be) {
          Some(f) => t.output_hz = Some(f)
          None => ()
        }
      }
    } else if id == mkv_id_channels {
      if !ok {
        // 截断 = 写了但坏 → -2，不当缺省 1；完整空体（声明 0）既有语义不动（RFC 8794 §6.1 空元素取缺省 1）
        if t.channels == -1 {
          t.channels = -2
        }
      } else if be > bs {
        match mkv_uint(data, bs, be) {
          Some(v) =>
            t.channels = if v >= 1L && v <= 2147483647L {
              v.to_int()
            } else {
              -2
            }
          None => t.channels = -2
        }
      }
    } else if id == mkv_id_bit_depth {
      if ok && be > bs {
        match mkv_uint(data, bs, be) {
          Some(v) =>
            if v >= 1L && v <= 2147483647L {
              t.bit_depth = Some(v.to_int())
            }
          None => ()
        }
      }
    }
    pos = be
  }
}

// ---------- SeekHead ----------

///|
/// Seek 条目（私有）：目标元素 ID（含标记位）和相对 Segment 体起点的偏移。
priv struct MkvSeek {
  id : Int32
  pos : Int64
}

///|
/// 解析 SeekHead 体：逐个 Seek 取 SeekID 与 SeekPosition，两者都有效的才记。
/// SeekID 只认完整且恰好 4 字节、vint 宽度 4 的体（mkv_seek_guard1，规范 §5.1.1.1.1 binary length 4）：
/// 初版直接从体起点读 4 字节、不看体终点——短体会借相邻元素的字节拼出假 ID（15 49 A9 + 填充 66 → Info ID），
/// 8 字节的合法前缀也会被采信。SeekPosition 只认完整非空的体（残字节不当 Segment Position）。
/// Seek 元素本身声明超父界但两个子项完整的，照记（子项完整才算有效）。跟随 / 去重 / 段内边界都不在这里，不动。
fn mkv_parse_seekhead(
  data : Bytes,
  start : Int32,
  end : Int32,
  out : Array[MkvSeek],
) -> Unit {
  let mut pos = start
  while pos + 2 <= end && out.length() < mkv_max_seeks {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, _)) else { break }
    if be <= pos {
      break
    }
    if id == mkv_id_seek {
      let mut seek_id = 0
      let mut seek_pos = -1L
      let mut p = bs
      while p + 2 <= be {
        guard mkv_child(data, p, end=be) is Some((id2, b2, e2, _, ok2)) else {
          break
        }
        if e2 <= p {
          break
        }
        if id2 == mkv_id_seek_id {
          if ok2 && e2 - b2 == 4 {
            match mkv_vint(data, at=b2, keep_marker=true, max_len=4) {
              Some((v, 4, _)) => seek_id = v.to_int()
              _ => ()
            }
          }
        } else if id2 == mkv_id_seek_position && ok2 && e2 > b2 {
          match mkv_uint(data, b2, e2) {
            Some(v) => seek_pos = v
            None => ()
          }
        }
        p = e2
      }
      if seek_id != 0 && seek_pos >= 0L {
        out.push({ id: seek_id, pos: seek_pos, })
      }
    }
    pos = be
  }
}

// ---------- 遍历计划（同步，不做 I/O） ----------

///|
/// 遍历阶段（私有）：顶层找 Segment → 段内线性走 → 按 SeekHead 跳 → 完成。
priv enum MkvStage {
  Top
  Walk
  Follow
  Done
}

///|
/// 体读取的用途（私有）。
priv enum MkvBodyKind {
  SeekHead
  Info
  Tracks
  Tags
  Chapters
  // Cluster 体（mkv_cluster.mbt）：只在 Info / Tracks 齐备后读，给载荷事实
  Cluster
}

///|
/// 一次待读的体（私有）：用途、绝对起点、读量、元素终点。
priv struct MkvBody {
  kind : MkvBodyKind
  at : Int64
  len : Int32
  after : Int64
  /// 线性遍历里读的体：读完后游标回到 `after` 继续走；按 SeekHead 跳转读的体：读完后继续跟下一条。
  from_walk : Bool
}

///|
/// 遍历计划（私有，同步）：只决定下一次读哪里、读多少、读到的字节怎么解释，不做 I/O。
/// 异步入口按 `mkv_next_read` 给的 (at, want) 读、用 `mkv_feed` 喂回来，直到返回 None。
priv struct MkvPlan {
  mut stage : MkvStage
  file_size : Int64
  /// 下一次读元素头的绝对位置。
  mut pos : Int64
  mut top_elements : Int32
  mut elements : Int32
  /// Segment 体范围（绝对）；`seg_start` 为负表示还没找到。
  mut seg_start : Int64
  mut seg_end : Int64
  mut pending : MkvBody?
  /// 按 SeekHead 跳转时期望的目标元素 ID。
  mut target_id : Int32
  info : MkvInfo
  mut have_info : Bool
  tracks : Array[MkvTrack]
  mut have_tracks : Bool
  seeks : Array[MkvSeek]
  mut seek_i : Int32
  mut follows : Int32
  /// 已按 SeekHead 跳过的位置（相对段起点），防成环。
  visited : Array[Int64]
  /// 文件级标签（段内 Tags 里 Targets 全 0 的 SimpleTag），按收进来的顺序；报告时按 `tag_pos` 排成文件顺序。
  tags : Array[Tag]
  /// 与 `tags` 平行：每条标签来自哪个元素体的绝对起点（Title 用 Info 的体起点）。
  tag_pos : Array[Int64]
  /// 正在解析的 Tags 元素体的绝对起点。
  mut cur_tag_pos : Int64
  /// 轨级 BPS 声明（mkv_track_bps1）：(TagTrackUID 位存, BPS 值或 -1 表示该声明不可解析 / 非 ASCII 正十进制, 体起点)。
  /// 只收「恰一个非零 TagTrackUID、无其它目标 UID、层级为省略 / 50 / 30、顶层 BPS SimpleTag」的 Tag；装配时按 UID 匹配恰一轨、
  /// 同轨多条声明值不同 → 冲突留空（缺证原则）；同值重复可给；轨已有独立码率不覆盖。
  track_bps : Array[(Int64, Int64, Int64)]
  /// mkv_track_bps3：某个 Tags 元素体因预算（文件级标签 1024 / 全局元素 65536）或子元素头读不出而**未扫完**——
  /// 未扫部分可能含任意轨的 BPS 声明，装配时整体放弃轨级 BPS（不提限、不越原读取边界）。
  mut tags_truncated : Bool
  /// Info 元素体的绝对起点；-1 表示没读到 Info。
  mut info_pos : Int64
  mut have_tags : Bool
  /// 章节（第一个默认 EditionEntry，ChapterAtom 深度优先摊平）；报告时按 `chapters_ns` 稳定排序。
  chapters : Array[Chapter]
  /// 与 `chapters` 平行：每章起点的纳秒数，排序用。
  chapters_ns : Array[Int64]
  mut have_chapters : Bool
  /// Tags / Chapters 解析已访问的子元素数。
  mut tag_elems : Int32
  mut chapter_elems : Int32
  /// 线性走里连续跳过的 Cluster 数；到上限就改按 SeekHead 跳或停。
  mut cluster_skips : Int32
  /// Cluster 载荷事实是否完整（mkv_cluster.mbt）：全部 Cluster 都读全、没有跳过才是 true；
  /// 体超上限 / 预算不足 / 截断 / Info 或 Tracks 之前就出现 Cluster / 有待跳条目时被跳过 → false，载荷事实不进报告
  mut payload_complete : Bool
  /// 已读入的 Cluster 体累计字节（上限 mkv_payload_total_cap）
  mut payload_bytes : Int64
  /// 线性走被跳读打断的位置（绝对）；跳读完回到这里接着走。-1 表示没被打断过。
  mut walk_pos : Int64
  /// 文本字段总预算（字节）：标签、章节标题、Info Title 共用。
  mut text_left : Int32
  /// 元素头分段读时已凑齐的字节（对应文件里 [pos, pos+len)）；空表示还没开始读头。
  mut head_buf : Bytes
}

///|
fn mkv_plan_new(file_size : Int64) -> MkvPlan {
  {
    stage: Top,
    file_size,
    pos: 0L,
    top_elements: 0,
    elements: 0,
    seg_start: -1L,
    seg_end: 0L,
    pending: None,
    target_id: 0,
    info: {
      scale: 1000000L,
      scale_bad: false,
      scale_seen: false,
      ticks: None,
      doc_type_version: None,
      title: None,
      title_pos: -1,
      muxing_pos: -1,
      writing_pos: -1,
      muxing: None,
      writing: None,
      seg_uid: None,
      date_utc_ns: None,
    },
    have_info: false,
    tracks: [],
    have_tracks: false,
    seeks: [],
    seek_i: 0,
    follows: 0,
    visited: [],
    tags: [],
    tag_pos: [],
    cur_tag_pos: 0L,
    track_bps: [],
    tags_truncated: false,
    info_pos: -1L,
    have_tags: false,
    chapters: [],
    chapters_ns: [],
    have_chapters: false,
    tag_elems: 0,
    chapter_elems: 0,
    cluster_skips: 0,
    payload_complete: true,
    payload_bytes: 0L,
    walk_pos: -1L,
    text_left: mkv_max_text_total,
    head_buf: b"",
  }
}

///|
/// 下一次读取：待读的体优先（长度已按剩余与上限夹过）；否则在 `pos` 分段读一个元素头——先要 2 字节
/// 定 ID 长度，再按「ID 长度 + 尺寸首字节」补，最后按尺寸长度补齐，每次只要还差的字节，不多读一个
/// 载荷字节（头最长 12，缓冲上限 16）。到文件尾 / 已知段尾按剩余量夹住，剩 0 不发请求：顶层到此结束，
/// 段内先看还有没有可跟的 SeekHead；头没凑齐就到边界按截断处理。剩余按 64 位算，窄化前先比大小。
/// None 表示计划完成。
fn mkv_next_read(p : MkvPlan) -> (Int64, Int32)? {
  match p.pending {
    Some(b) => return Some((b.at, b.len))
    None => ()
  }
  while !(p.stage is Done) {
    let limit = if p.seg_start < 0L { p.file_size } else { p.seg_end }
    let got = p.head_buf.length().to_int64()
    let remain = limit - p.pos - got
    let more = mkv_header_next(p.head_buf)
    if remain <= 0L || more <= 0 {
      if got > 0L && more > 0 {
        // 头没凑齐就到了边界：喂空，走「头读不出」的分支
        mkv_feed(p, b"")
        continue
      }
      if p.stage is Top {
        p.stage = Done
      } else {
        mkv_follow_next(p)
      }
      continue
    }
    let want = if remain < more.to_int64() { remain.to_int() } else { more }
    return Some((p.pos + got, want))
  }
  None
}

///|
/// 元素头还差几个字节：0 = 不用再要（缓冲为空时例外，先要 2 字节）或首字节就不是合法 ID / 尺寸；
/// 否则是下一次该请求的字节数。
fn mkv_header_next(buf : Bytes) -> Int32 {
  let n = buf.length()
  if n == 0 {
    return 2
  }
  let id_len = mkv_vint_len(buf[0].to_int())
  if id_len <= 0 {
    return 0
  }
  if n < id_len + 1 {
    return id_len + 1 - n
  }
  let size_len = mkv_vint_len(buf[id_len].to_int())
  if size_len <= 0 {
    return 0
  }
  id_len + size_len - n
}

///|
/// 变长整数首字节对应的长度（1..8）；0x00 不是合法首字节，返回 0。
fn mkv_vint_len(first : Int32) -> Int32 {
  if first >= 0x80 {
    1
  } else if first >= 0x40 {
    2
  } else if first >= 0x20 {
    3
  } else if first >= 0x10 {
    4
  } else if first >= 0x08 {
    5
  } else if first >= 0x04 {
    6
  } else if first >= 0x02 {
    7
  } else if first == 0x01 {
    8
  } else {
    0
  }
}

///|
fn mkv_body_cap(kind : MkvBodyKind) -> Int32 {
  match kind {
    SeekHead => mkv_seekhead_cap
    Info => mkv_info_cap
    Tracks => mkv_tracks_cap
    Tags => mkv_tags_cap
    Chapters => mkv_chapters_cap
    Cluster => mkv_cluster_cap
  }
}

///|
/// 标记这类元素已经处理（哪怕体是空的）；之后 SeekHead 再指向它也不跟（Tags 例外：段里可以有多个
/// Tags 元素，跳读时按位置去重，不按这个标记）。
fn mkv_mark_have(p : MkvPlan, kind : MkvBodyKind) -> Unit {
  if kind is Info {
    p.have_info = true
  } else if kind is Tracks {
    p.have_tracks = true
  } else if kind is Tags {
    p.have_tags = true
  } else if kind is Chapters {
    p.have_chapters = true
  }
}

///|
/// 安排读一个体：读量取 min(体长, 上限)；体长非正就不读（按全是缺省处理）。
fn mkv_schedule_body(
  p : MkvPlan,
  kind : MkvBodyKind,
  body_at : Int64,
  end : Int64,
  from_walk~ : Bool,
) -> Unit {
  mkv_mark_have(p, kind)
  if end <= body_at {
    if from_walk {
      p.pos = end
    } else {
      mkv_follow_next(p)
    }
    return
  }
  let cap = mkv_body_cap(kind).to_int64()
  let want = if end - body_at > cap { cap } else { end - body_at }
  p.pending = Some({
    kind,
    at: body_at,
    len: want.to_int(),
    after: end,
    from_walk,
  })
}

///|
/// 把读到的字节喂回计划：`got` 是上一次 `mkv_next_read` 要的那段（可以比要的短，甚至为空）。
/// 待读的体直接解释；元素头分段凑齐（或到边界 / 预算用尽 got 为空）才交给当前阶段解释。
fn mkv_feed(p : MkvPlan, got : Bytes) -> Unit {
  match p.pending {
    Some(b) => {
      p.pending = None
      match b.kind {
        SeekHead => mkv_parse_seekhead(got, 0, got.length(), p.seeks)
        Info => {
          // Info 的体起点：报告里 Title 按它排文件顺序
          p.info_pos = b.at
          mkv_parse_info(got, 0, got.length(), p)
        }
        Tracks => mkv_parse_tracks(got, 0, got.length(), p.tracks)
        Tags => mkv_parse_tags(got, 0, got.length(), b.at, p)
        Chapters => mkv_parse_chapters(got, 0, got.length(), p)
        Cluster => {
          // 读到的体恰是声明的全部（没被上限裁短、底层没短读）才算完整；累计字节按实得计
          p.payload_bytes = p.payload_bytes + got.length().to_int64()
          let full = got.length().to_int64() == b.after - b.at
          mkv_parse_cluster(got, 0, got.length(), p, full~)
        }
      }
      if b.from_walk {
        p.pos = b.after
      } else if mkv_has_pending_seek(p) {
        mkv_follow_next(p)
      } else {
        // 跳读完回到线性走被打断的地方接着走（有 Cluster 上限 / 元素上限兜底）：排在 Cluster 与跳读目标
        // 之间、没进 SeekHead 的 Tags / Chapters 也能读到；读过的位置靠 visited 不重读
        p.stage = Walk
        p.pos = if p.walk_pos >= 0L { p.walk_pos } else { b.after }
        p.walk_pos = -1L
      }
      return
    }
    None => ()
  }
  if got.length() > 0 {
    p.head_buf = p.head_buf + got
  }
  let more = mkv_header_next(p.head_buf)
  if got.length() > 0 &&
    more > 0 &&
    p.head_buf.length().to_int64() < mkv_head_len.to_int64() {
    return
  }
  let hdr = p.head_buf
  p.head_buf = b""
  match p.stage {
    Top => mkv_feed_top(p, hdr)
    Walk => mkv_feed_walk(p, hdr)
    Follow => mkv_feed_follow(p, hdr)
    Done => ()
  }
}

///|
/// 顶层：EBML 头、Void、CRC-32 按声明跳过，遇到 Segment 进段内遍历；其余（含未知尺寸）停止。
fn mkv_feed_top(p : MkvPlan, hdr : Bytes) -> Unit {
  guard mkv_read_header(hdr, at=0) is Some(h) else {
    p.stage = Done
    return
  }
  let body_at = p.pos + h.len.to_int64()
  p.top_elements = p.top_elements + 1
  if body_at > p.file_size {
    p.stage = Done
    return
  }
  let end = mkv_body_end(body_at, size=h.size, known=h.known, limit=p.file_size)
  if h.id == mkv_id_segment {
    if end <= body_at || p.top_elements > mkv_max_top {
      p.stage = Done
      return
    }
    p.seg_start = body_at
    p.seg_end = end
    p.pos = body_at
    p.stage = Walk
  } else if (h.id == mkv_id_ebml || h.id == mkv_id_void || h.id == mkv_id_crc32) &&
    h.known &&
    end > p.pos &&
    p.top_elements < mkv_max_top {
    p.pos = end
  } else {
    p.stage = Done
  }
}

///|
/// 段内线性走：SeekHead / Info / Tracks / Tags / Chapters 读体，其余元素（Cluster、Cues、Void、未知 ID）
/// 已知尺寸就按声明跳过、不读体；未知尺寸、头读不出、元素数到上限都停止线性走，改按 SeekHead 跳。
/// Info / Tracks 齐了之后遇到 Cluster：SeekHead 里还有可用条目就直接改跳读；否则继续线性跳，连续跳到
/// mkv_max_cluster_skips 个 Cluster 也改跳读（没有条目就停）。
fn mkv_feed_walk(p : MkvPlan, hdr : Bytes) -> Unit {
  if p.elements >= mkv_max_elements {
    mkv_follow_next(p)
    return
  }
  p.elements = p.elements + 1
  guard mkv_read_header(hdr, at=0) is Some(h) else {
    mkv_follow_next(p)
    return
  }
  let body_at = p.pos + h.len.to_int64()
  if body_at > p.seg_end {
    mkv_follow_next(p)
    return
  }
  let end = mkv_body_end(body_at, size=h.size, known=h.known, limit=p.seg_end)
  let kind : MkvBodyKind? = if h.id == mkv_id_seekhead {
    Some(SeekHead)
  } else if h.id == mkv_id_info && !p.have_info {
    Some(Info)
  } else if h.id == mkv_id_tracks && !p.have_tracks {
    Some(Tracks)
  } else if h.id == mkv_id_tags {
    Some(Tags)
  } else if h.id == mkv_id_chapters && !p.have_chapters {
    Some(Chapters)
  } else {
    None
  }
  match kind {
    Some(k) => {
      if !h.known {
        mkv_follow_next(p)
        return
      }
      // 读过的位置（线性或按定位）不再读体：Tags 可能有多处，按位置去重，不重不漏
      let rel = p.pos - p.seg_start
      if p.visited.contains(rel) {
        p.pos = end
        return
      }
      p.visited.push(rel)
      mkv_schedule_body(p, k, body_at, end, from_walk=true)
    }
    None => {
      if !h.known || end <= p.pos {
        mkv_follow_next(p)
        return
      }
      if h.id == mkv_id_cluster {
        // Cluster 体：Info / Tracks 齐备、有需要载荷事实的轨、体长在单 Cluster 与累计上限内 → 读体
        //（有界一次读，走预算；mkv_schedule_body 的 from_walk 读完接着线性走）。
        // 还有待跳条目（Tags / Chapters / SeekHead）时先去跳读，但打断点记在这个 Cluster 的起点：跳读完回到这里
        // 再读体，不把第一个 Cluster 跳掉；其它情形按声明跳过并记不完整（半截累计不进报告）
        let body_len = end - body_at
        let readable = p.have_info &&
          p.have_tracks &&
          mkv_wants_payload(p) &&
          body_len > 0L &&
          body_len <= mkv_cluster_cap.to_int64() &&
          p.payload_bytes + body_len <= mkv_payload_total_cap
        if readable && !mkv_has_pending_seek(p) {
          mkv_schedule_body(p, Cluster, body_at, end, from_walk=true)
          return
        }
        if readable && mkv_has_pending_seek(p) {
          p.walk_pos = p.pos
          mkv_follow_next(p)
          return
        }
        p.payload_complete = false
      }
      // 已知尺寸的元素（Cluster 之外的 Cues / Void / 未知 ID，以及不读体的 Cluster）一律按声明跳过
      p.pos = end
      if h.id == mkv_id_cluster {
        p.cluster_skips = p.cluster_skips + 1
        if p.cluster_skips >= mkv_max_cluster_skips ||
          (p.have_info && p.have_tracks && mkv_has_pending_seek(p)) {
          // 有条目可跳才记打断位置：跳读完回到这里接着线性走，Cluster 与跳读目标之间没进 SeekHead 的
          // Tags / Chapters 不会因此漏掉；只是跳到上限又没条目时按原口径停（上限要有意义）
          if mkv_has_pending_seek(p) {
            p.walk_pos = p.pos
          }
          mkv_follow_next(p)
          return
        }
      }
    }
  }
}

///|
/// Seek 条目的目标现在还要不要跟：Info / Tracks / Chapters 只跟还缺的；Tags 每个位置都可以跟一次
/// （段里可能有多个 Tags 元素，按位置去重）；SeekHead 只在还有缺项时跟。
fn mkv_seek_kind(p : MkvPlan, id : Int32) -> MkvBodyKind? {
  if id == mkv_id_info && !p.have_info {
    Some(Info)
  } else if id == mkv_id_tracks && !p.have_tracks {
    Some(Tracks)
  } else if id == mkv_id_tags {
    Some(Tags)
  } else if id == mkv_id_chapters && !p.have_chapters {
    Some(Chapters)
  } else if id == mkv_id_seekhead &&
    (!p.have_info || !p.have_tracks || !p.have_tags || !p.have_chapters) {
    Some(SeekHead)
  } else {
    None
  }
}

///|
/// SeekHead 里是否还有能带的条目（位置在段内、没跟过、目标还要）。
fn mkv_has_pending_seek(p : MkvPlan) -> Bool {
  let seg_len = p.seg_end - p.seg_start
  let mut i = p.seek_i
  while i < p.seeks.length() {
    let s = p.seeks[i]
    if s.pos >= 0L &&
      s.pos < seg_len &&
      !p.visited.contains(s.pos) &&
      mkv_seek_kind(p, s.id) is Some(_) {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// 挑下一条要跟的 Seek 条目：只跟还缺的 Info / Tracks / Chapters、任一未访问位置的 Tags，以及能带出
/// 更多条目的 SeekHead；位置必须在段内、且没跟过。挑到就设 `pos` 与 `target_id`；挑不到就完成。
fn mkv_follow_next(p : MkvPlan) -> Unit {
  p.stage = Follow
  let seg_len = p.seg_end - p.seg_start
  while p.seek_i < p.seeks.length() && p.follows < mkv_max_follows {
    let s = p.seeks[p.seek_i]
    p.seek_i = p.seek_i + 1
    if s.pos < 0L || s.pos >= seg_len || p.visited.contains(s.pos) {
      continue
    }
    match mkv_seek_kind(p, s.id) {
      None => ()
      Some(_) => {
        p.visited.push(s.pos)
        p.follows = p.follows + 1
        p.target_id = s.id
        p.pos = p.seg_start + s.pos
        return
      }
    }
  }
  // 条目跟完（或全都不符）：线性走被打断过就回去接着走，后面没进 SeekHead 的元素还能读到；
  // 清掉 walk_pos，下次再跟完就是真的到头了，不会来回打转
  if p.walk_pos >= 0L {
    p.stage = Walk
    p.pos = p.walk_pos
    p.walk_pos = -1L
    return
  }
  p.stage = Done
}

///|
/// 按 SeekHead 跳到的位置读到的元素头：ID 必须和 Seek 条目说的一致，否则换下一条。
fn mkv_feed_follow(p : MkvPlan, hdr : Bytes) -> Unit {
  guard mkv_read_header(hdr, at=0) is Some(h) else {
    mkv_follow_next(p)
    return
  }
  if h.id != p.target_id || !h.known {
    mkv_follow_next(p)
    return
  }
  let kind : MkvBodyKind = if h.id == mkv_id_info {
    Info
  } else if h.id == mkv_id_tracks {
    Tracks
  } else if h.id == mkv_id_tags {
    Tags
  } else if h.id == mkv_id_chapters {
    Chapters
  } else {
    SeekHead
  }
  let body_at = p.pos + h.len.to_int64()
  if body_at > p.seg_end {
    mkv_follow_next(p)
    return
  }
  let end = mkv_body_end(body_at, size=h.size, known=h.known, limit=p.seg_end)
  mkv_schedule_body(p, kind, body_at, end, from_walk=false)
}

// ---------- 标签（段级 Tags）----------

///|
/// 解析 Tags 体（`at` 是这个 Tags 元素体的绝对起点，用来给标签排文件顺序）：一个或多个 Tag，按顺序；
/// 只收文件级的。元素数到上限就停。Tag 本身完不完整交给 mkv_parse_tag 按归属是否已证实处理。
fn mkv_parse_tags(
  data : Bytes,
  start : Int32,
  end : Int32,
  at : Int64,
  p : MkvPlan,
) -> Unit {
  p.have_tags = true
  p.cur_tag_pos = at
  let mut pos = start
  while pos + 2 <= end &&
        p.tags.length() < mkv_max_tags &&
        p.tag_elems < mkv_max_tag_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      break
    }
    if be <= pos {
      break
    }
    p.tag_elems = p.tag_elems + 1
    if id == mkv_id_tag && be > bs {
      mkv_parse_tag(data, bs, be, complete, p)
    }
    pos = be
  }
  // mkv_track_bps3：循环因预算 / 读不出而停、体尾还有未扫元素 → 标记（装配时整体放弃轨级 BPS）
  if pos + 2 <= end || pos != end {
    p.tags_truncated = true
  }
}

///|
/// 一个 Tag 的归属必须能证实，否则整个 Tag 不收：
/// - Targets 里任一 UID 非 0、空体、被截断、放不进 Int64 → 不是文件级；
/// - Targets 自己声明非零却没读全（含父体末尾实剩 0）→ 不是文件级；完整零长度 = 全 0 = 文件级（mkv_meta_guard1）；
/// - Targets 自己不完整 → 归属不明；
/// - 子元素头读不出 → 归属不明（除非前面已经读到完整的文件级 Targets）；
/// - Tag 本身不完整（外层被截断）→ 只有已经读到完整的文件级 Targets 才算文件级，否则归属不明；
/// - 完整的 Tag 没有 Targets → 按规范全 0（文件级）。
/// 证实是文件级后按顺序收 SimpleTag。
fn mkv_parse_tag(
  data : Bytes,
  start : Int32,
  end : Int32,
  complete : Bool,
  p : MkvPlan,
) -> Unit {
  let mut pos = start
  let mut file_level = true
  let mut seen_targets = false
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else {
      // 子元素头读不出：归属没证实过就不收
      if !(seen_targets && file_level) {
        return
      }
      break
    }
    if be <= pos {
      if !(seen_targets && file_level) {
        return
      }
      break
    }
    if id == mkv_id_targets {
      // Targets 只要出现就记（mkv_meta_guard1）：初版只在 be > bs 时看它——声明非零但父体末尾实剩 0 的
      // Targets 既不记也不判坏，Tag 若自洽完整就会被当文件级收 SimpleTag（损坏的轨级标签误报文件级）。
      // 不完整（含实剩 0）→ 非文件级；完整零长度 = 全 0 = 文件级（既有口径）。
      seen_targets = true
      if !ok || (be > bs && !mkv_targets_file_level(data, bs, be)) {
        file_level = false
      }
    }
    pos = be
  }
  // 体尾还剩凑不成一个元素的残字节（比如被截断的 Targets 头）：归属没证实过就不收
  if pos != end && !(seen_targets && file_level) {
    return
  }
  if !file_level {
    // mkv_track_bps1/2：非文件级 → 看是不是「恰一个非零 TagTrackUID、无其它目标 UID、层级唯一且省略 / 50 / 30」的轨级 Tag。
    // mkv_track_bps2：只接受**完整**的 Tag（外层被截断的 Tag 不提取——归属虽可证，但 SimpleTag 可能残缺）；
    // Targets 不完整 / 读不出 → 归属不可证 → 不收。
    if seen_targets && complete {
      mkv_track_bps_from_tag(data, start, end, p)
    }
    return
  }
  if !complete && !seen_targets {
    return
  }
  pos = start
  let parts : Array[(String, Int32)] = []
  while pos + 2 <= end &&
        p.tags.length() < mkv_max_tags &&
        p.tag_elems < mkv_max_tag_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, _)) else { break }
    if be <= pos {
      break
    }
    p.tag_elems = p.tag_elems + 1
    if id == mkv_id_simple_tag && be > bs {
      mkv_parse_simple_tag(data, bs, be, parts, 0, p)
    }
    pos = be
  }
}

///|
/// Targets 是否指向整个文件：TagTrackUID / TagEditionUID / TagChapterUID / TagAttachmentUID 都是 0
///（没写等于 0）；写了但读不出（空体、非法长度、被截断、放不进 Int64）就不能证明是文件级，按不是处理；
/// 子元素头读不出同样按不是处理。
fn mkv_targets_file_level(data : Bytes, start : Int32, end : Int32) -> Bool {
  let mut pos = start
  let mut ok = true
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      return false
    }
    if be <= pos {
      return false
    }
    let is_uid = id == mkv_id_tag_track_uid ||
      id == mkv_id_tag_edition_uid ||
      id == mkv_id_tag_chapter_uid ||
      id == mkv_id_tag_attachment_uid
    if is_uid {
      // 写了就得能读出 0 才算文件级：空体、被截断、放不进 Int64 都不能证明是文件级
      if be > bs {
        match mkv_uint(data, bs, be) {
          Some(0L) if complete => ()
          _ => ok = false
        }
      } else {
        ok = false
      }
    }
    pos = be
  }
  // 体尾剩凑不成一个元素的残字节：读不出就按不是文件级
  if pos != end {
    return false
  }
  ok
}

///|
/// mkv_track_bps1：轨级 Tag 的目标是否「恰一个非零 TagTrackUID、其它目标 UID 全 0、层级省略 / 50 / 30」。
/// 返回 Some(位存 UID)；任何歧义（两个 TagTrackUID、TagTrackUID=0、其它 UID 非 0 或读不出、层级 60/70/40/20/10 等、
/// Targets 不完整 / 子元素头读不出 / 体尾残字节）→ None。层级口径是本项目保守取值（裁定，非规范要求）：
/// RFC 9559 §5.1.8.1.1.1 的 50 是内容层级，与 §5.1.8.1.1.3 绑定实际轨的非零 UID 是两件事，省略 ≠ 30，也不把 50 当全轨。
fn mkv_track_bps_targets(data : Bytes, start : Int32, end : Int32) -> Int64? {
  let mut pos = start
  let mut track_uid : Int64? = None
  let mut dup_track_uid = false
  let mut ttv_ok = true
  let mut ttv_seen = false
  let mut ttv_dup = false
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      return None
    }
    if be <= pos {
      return None
    }
    if id == mkv_id_tag_track_uid {
      if !complete || be <= bs {
        return None
      }
      guard mkv_uid64(data, bs, be) is Some(u) else { return None }
      if u == 0L {
        return None // 全轨
      }
      if track_uid is Some(_) {
        dup_track_uid = true // OR 两个 → 多轨不明
      } else {
        track_uid = Some(u)
      }
    } else if id == mkv_id_tag_edition_uid ||
      id == mkv_id_tag_chapter_uid ||
      id == mkv_id_tag_attachment_uid {
      // 其它目标 UID：没写等于 0；写了必须能读出 0（空体 / 截断 / ≥2^63 放不进 → 读不出 → None）
      if be > bs {
        if !complete || mkv_uint(data, bs, be) != Some(0L) {
          return None
        }
      } else {
        return None
      }
    } else if id == mkv_id_target_type_value {
      // 层级：省略 = 50（规范默认）；写了必须完整可读、且只写一次（规范 maxOccurs 1）；只接受 50 / 30
      if !complete || be <= bs {
        return None
      }
      guard mkv_uint(data, bs, be) is Some(ttv) else { return None }
      if ttv_seen || ttv_dup {
        ttv_dup = true
      }
      ttv_seen = true
      if ttv != 50L && ttv != 30L {
        ttv_ok = false
      }
    }
    pos = be
  }
  if pos != end || !ttv_ok || ttv_dup || dup_track_uid {
    return None
  }
  track_uid
}

///|
/// mkv_track_bps2：轨级 BPS 的自用预算（不碰 p.tag_elems / p.text_left——那两项是文件级标签的预算，BPS 扫描不得挤占）。
/// 一个 Tag 内最多看这么多个直接子元素；超过 → 候选不完整 → 该 Tag 放弃 BPS。
let mkv_bps_max_elems : Int32 = 256

///|
/// BPS TagString 最长字节数（Int64 上界 19 位 + 可选 "." + 小数；再长一定不是合法值）
let mkv_bps_max_str : Int32 = 64

///|
/// mkv_track_bps2：从已证实为「轨级」且 complete 的 Tag 里收**顶层** BPS SimpleTag。
/// - 目标：mkv_track_bps_targets（恰一个非零 TagTrackUID、其它 UID 全 0、层级唯一且省略 / 50 / 30；重复 Targets / 重复 UID / 重复层级 → None）；
/// - 只扫**顶层** SimpleTag，不递归；子元素用有界字节匹配（mkv_bps_simple），不消耗 p.tag_elems / p.text_left；
/// - 同一 Tag 内多条 BPS：全部可解析且同值 → 该值；否则（任一不可解析 / 值不同 / 二进制 / 重复 TagName / 重复 TagString / 残片）→ -1；
/// - 没有 BPS SimpleTag（只有 ENCODER / DURATION 等）→ **不 push 任何声明**（不构成 -1 否决）；
/// - 自用预算耗尽（直接子元素 > mkv_bps_max_elems）或扫描不完整 → 不 push（保守放弃）。
fn mkv_track_bps_from_tag(
  data : Bytes,
  start : Int32,
  end : Int32,
  p : MkvPlan,
) -> Unit {
  guard mkv_track_bps_targets_find(data, start, end) is Some(uid) else {
    return
  }
  let mut pos = start
  let mut bps : Int64? = None
  let mut seen_bps = false
  let mut conflict = false
  let mut elems = 0
  let mut complete_scan = true
  while pos + 2 <= end {
    if elems >= mkv_bps_max_elems {
      complete_scan = false
      break
    }
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else {
      complete_scan = false
      break
    }
    if be <= pos {
      complete_scan = false
      break
    }
    elems = elems + 1
    if id == mkv_id_simple_tag && be > bs {
      // mkv_ts_slot_joint3：外层完整（ok）与不完整（!ok）走**同一套判定** mkv_bps_simple——它已能区分「无 BPS」「BPS 坏」「BPS 有值」，
      // 且对读不出 / 体尾残片按「已辨出 BPS 就 Some(None)、否则 None」处理；外层不完整时凡识别 BPS 都只否决不取值
      // （joint2 的 mkv_bps_discernible 遇空名 / TITLE 即返 false 会跳过后续完整 BPS，与正常路径不对称——已删）。
      let v : Int64?? = if ok {
        mkv_bps_simple(data, bs, be)
      } else {
        match mkv_bps_simple(data, bs, be) {
          None => None
          Some(_) => Some(None) // 不完整体：识别 BPS → 只否决不取值
        }
      }
      match v {
        None => () // 不是 BPS → 忽略（不构成否决）
        Some(vv) =>
          // vv : Int64? —— Some(x) 可解析；None 是「是 BPS 但不可提取」
          if bps is None && !seen_bps {
            bps = vv
            seen_bps = true
          } else {
            match (bps, vv) {
              (Some(prev), Some(now)) => if prev != now { conflict = true }
              _ => conflict = true
            }
          }
      }
    }
    pos = be
  }
  if pos != end {
    complete_scan = false
  }
  if !complete_scan {
    // mkv_track_bps3：目标已证为轨级但 BPS 扫描不完整（子元素超 mkv_bps_max_elems / 头读不出 / 体尾残片）→
    // 不能排除该 Tag 内藏着冲突 BPS → push -1（与同轨其它声明冲突 → 装配留空），不能静默放弃只保留先到值。
    p.track_bps.push((uid, -1L, p.cur_tag_pos))
    return
  }
  if !seen_bps {
    return
  }
  let decided : Int64 = if conflict {
    -1L
  } else {
    match bps {
      Some(v) => v
      None => -1L
    }
  }
  p.track_bps.push((uid, decided, p.cur_tag_pos))
}

///|
/// mkv_track_bps2：在 Tag 体内找 **唯一** 的 Targets；没写 / 写了多个 / 任一不合规 / 子元素头读不出 / 体尾残字节 → None。
fn mkv_track_bps_targets_find(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> Int64? {
  let mut pos = start
  let mut found : Int64? = None
  let mut dup = false
  while pos + 2 <= end {
    // mkv_ts_slot_joint1：接住 complete 位——Targets 自身长度声明与实际不符（被截 / 多出）→ 不可信 → None
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      return None
    }
    if be <= pos {
      return None
    }
    if id == mkv_id_targets {
      if found is Some(_) || be <= bs || !complete {
        dup = true
      } else {
        match mkv_track_bps_targets(data, bs, be) {
          Some(u) => found = Some(u)
          None => return None
        }
      }
    }
    pos = be
  }
  if pos != end || dup {
    return None
  }
  found
}

///|
/// mkv_track_bps2：一个顶层 SimpleTag 是不是 BPS、值是什么。
/// 返回 None = 不是 BPS（或第一个 TagName 被截断无法判定）；
/// Some(None) = 是 BPS 但值不可提取（TagBinary / 无 TagString / 重复 TagName / 重复 TagString / 残片 / 超长）；
/// Some(Some(v)) = 可解析的 ASCII 正十进制整数值。
/// 有界字节匹配：不调 mkv_utf8_capped（不消耗 p.text_left），不递增 p.tag_elems；只认完整（ok）的直接子元素。
fn mkv_bps_simple(data : Bytes, start : Int32, end : Int32) -> Int64?? {
  let mut name_count = 0
  let mut name_is_bps = false
  let mut str_count = 0
  let mut str_ok = true
  let mut str_at : Int32 = -1
  let mut str_end : Int32 = -1
  let mut bin_count = 0
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else {
      return if name_is_bps { Some(None) } else { None }
    }
    if be <= pos {
      return if name_is_bps { Some(None) } else { None }
    }
    // mkv_track_bps3：TagName / TagString / TagBinary 都**按出现计数**（不问完整性）——空体、截断、重复都算出现；
    // 只有完整（ok && be > bs）的才取值。任意 TagBinary（含空 / 截断）→ 值不可提取。
    // mkv_ts_slot_joint1：任一完整 TagName 为 "BPS" 即算疑似 BPS（name_is_bps 只置真不覆盖）——重复 TagName 由
    // name_count != 1 拒为不可提取；否则「BPS + TITLE」会被 TITLE 覆盖成「不是 BPS」而静默忽略，让同 Tag 内另一条正常 BPS 被采信。
    // mkv_ts_slot_joint2：空体 / 截断的 TagName 也**计一次出现**（规范 TagName minOccurs 1、非空），继续扫后续名字——
    // 否则「空名 + BPS」会被当成「不可判定」整个忽略而让同 Tag 内另一条正常 BPS 被采信，与「BPS + 空名」不对称。
    if id == mkv_id_tag_name {
      name_count = name_count + 1
      if ok && be > bs {
        if be - bs == 3 &&
          mkv_byte(data, at=bs) == 0x42 &&
          mkv_byte(data, at=bs + 1) == 0x50 &&
          mkv_byte(data, at=bs + 2) == 0x53 {
          name_is_bps = true
        }
      }
    } else if id == mkv_id_tag_string {
      str_count = str_count + 1
      if ok && be > bs {
        str_at = bs
        str_end = be
      } else {
        str_ok = false
      }
    } else if id == mkv_id_tag_binary {
      bin_count = bin_count + 1
    }
    pos = be
  }
  if pos != end {
    return if name_is_bps { Some(None) } else { None }
  }
  if !name_is_bps {
    return None
  }
  if name_count != 1 || str_count != 1 || !str_ok || bin_count > 0 {
    return Some(None)
  }
  let n = str_end - str_at
  if n < 1 || n > mkv_bps_max_str {
    return Some(None)
  }
  match mkv_bps_parse_bytes(data, str_at, str_end) {
    Some(v) => Some(Some(v))
    None => Some(None)
  }
}

///|
/// mkv_track_bps2：字节级 ASCII 正十进制 → Int64（0-9 与一个 "."，小数非 0 → None，0 → None，溢出 → None，
/// 任何其它字节（含 UTF-8 多字节、空格、符号、分组符）→ None；前导零允许；"." 前至少一位数字；"." 后至少一位数字）。
/// mkv_track_bps1 的 String 版 mkv_bps_parse 已删（产品路径改走本函数不消耗文本预算；白盒直接测本函数）。
fn mkv_bps_parse_bytes(data : Bytes, start : Int32, end : Int32) -> Int64? {
  let mut int_part = 0L
  let mut frac_nonzero = false
  let mut seen_dot = false
  let mut int_digits = 0
  let mut frac_digits = 0
  for i in start..<end {
    let c = mkv_byte(data, at=i).to_int()
    if c >= 0x30 && c <= 0x39 {
      if seen_dot {
        frac_digits = frac_digits + 1
        if c != 0x30 {
          frac_nonzero = true
        }
      } else {
        int_digits = int_digits + 1
        if int_part > 922337203685477580L ||
          (int_part == 922337203685477580L && c - 0x30 > 7) {
          return None
        }
        int_part = int_part * 10L + (c - 0x30).to_int64()
      }
    } else if c == 0x2E {
      if seen_dot || int_digits == 0 {
        return None
      }
      seen_dot = true
    } else {
      return None
    }
  }
  if frac_digits == 0 && seen_dot {
    return None
  }
  if frac_nonzero {
    return None
  }
  if int_part <= 0L {
    return None
  }
  Some(int_part)
}

///|
/// 一个 SimpleTag：TagName 必须非空；TagString 是文本才收，TagBinary 不是文本，不收（同时写了也不收）；
/// 半截的 TagName / TagString 不当值。子 SimpleTag 的键是「父/子」，排在父之后；深度到上限不再进。
/// 键不预拼前缀串：祖先名字放在 `parts` 里，压栈前先按字节数核剩余文本预算（祖先字节 + 分隔符），
/// 放得进才拼键——少量长父名配众多子项时，总量仍受 `mkv_max_text_total` 约束。
fn mkv_parse_simple_tag(
  data : Bytes,
  start : Int32,
  end : Int32,
  parts : Array[(String, Int32)],
  depth : Int32,
  p : MkvPlan,
) -> Unit {
  if depth >= mkv_max_depth {
    return
  }
  let mut name : String? = None
  let mut name_b = 0
  let mut value : String? = None
  let mut has_binary = false
  let mut pos = start
  while pos + 2 <= end && p.tag_elems < mkv_max_tag_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    p.tag_elems = p.tag_elems + 1
    // 被截断的值元素（声明体没读全）不当成值：半截字符串 / 半截整数都不是文件里写的那个值
    if be > bs && ok {
      if id == mkv_id_tag_name && name is None {
        let (s, b) = mkv_utf8_capped(data, bs, end=be, p)
        name = Some(s)
        name_b = b
      } else if id == mkv_id_tag_string && value is None {
        // 解码结果为空＝预算 / 单串上限放不下（或本来就空）：都不当有值
        let (s, _) = mkv_utf8_capped(data, bs, end=be, p)
        if s.length() > 0 {
          value = Some(s)
        }
      } else if id == mkv_id_tag_binary {
        has_binary = true
      }
    }
    pos = be
  }
  guard name is Some(n) else { return }
  if n.length() == 0 {
    return
  }
  if p.tags.length() < mkv_max_tags && !has_binary && value is Some(v) {
    // 键的字节数 = 各层名字字节 + 分隔符 + 本层名字字节；先核长度，放得进剩余预算才拼键
    let mut overhead = 0
    for (_, pb) in parts {
      overhead = overhead + pb + 1
    }
    if overhead <= p.text_left {
      p.text_left = p.text_left - overhead
      let sb = StringBuilder()
      for (part, _) in parts {
        sb.write_string(part)
        sb.write_char('/')
      }
      sb.write_string(n)
      p.tags.push({ key: sb.to_string(), value: v, })
      p.tag_pos.push(p.cur_tag_pos)
    }
  }
  // 子 SimpleTag：把本层名字压进路径再递归，不预拼前缀串
  parts.push((n, name_b))
  pos = start
  while pos + 2 <= end &&
        p.tags.length() < mkv_max_tags &&
        p.tag_elems < mkv_max_tag_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, _)) else { break }
    if be <= pos {
      break
    }
    p.tag_elems = p.tag_elems + 1
    if id == mkv_id_simple_tag && be > bs {
      mkv_parse_simple_tag(data, bs, be, parts, depth + 1, p)
    }
    pos = be
  }
  ignore(parts.pop())
}

// ---------- 章节（段级 Chapters）----------

///|
/// 解析 Chapters 体：只取第一个 EditionFlagDefault=1 的 EditionEntry，没有默认的就取第一个；
/// 其余 EditionEntry（多版本）忽略，EditionFlagOrdered（有序）不影响起止时间的读取。
fn mkv_parse_chapters(
  data : Bytes,
  start : Int32,
  end : Int32,
  p : MkvPlan,
) -> Unit {
  p.have_chapters = true
  let mut first : (Int32, Int32)? = None
  let mut default : (Int32, Int32)? = None
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, _)) else { break }
    if be <= pos {
      break
    }
    if id == mkv_id_edition_entry && be > bs {
      if first is None {
        first = Some((bs, be))
      }
      if default is None && mkv_edition_is_default(data, bs, be) {
        default = Some((bs, be))
      }
    }
    pos = be
  }
  let chosen = if default is Some(d) { Some(d) } else { first }
  match chosen {
    None => ()
    Some((bs, be)) => mkv_parse_edition(data, bs, be, p)
  }
}

///|
fn mkv_edition_is_default(data : Bytes, start : Int32, end : Int32) -> Bool {
  let mut pos = start
  let mut yes = false
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= pos {
      break
    }
    if id == mkv_id_edition_flag_default &&
      be > bs &&
      ok &&
      mkv_uint(data, bs, be) == Some(1L) {
      yes = true
    }
    pos = be
  }
  yes
}

///|
/// 一个 EditionEntry：按顺序收 ChapterAtom；原子自身的声明体是否收齐（短读 / 读窗切在章内）一并下传，
/// 由 mkv_parse_chapter_atom 决定登记与否。此前完整同级章各按自己的声明体判定，互不影响。
fn mkv_parse_edition(
  data : Bytes,
  start : Int32,
  end : Int32,
  p : MkvPlan,
) -> Unit {
  let mut pos = start
  while pos + 2 <= end &&
        p.chapters.length() < mkv_max_chapters &&
        p.chapter_elems < mkv_max_chapter_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      break
    }
    if be <= pos {
      break
    }
    p.chapter_elems = p.chapter_elems + 1
    if id == mkv_id_chapter_atom && be > bs {
      mkv_parse_chapter_atom(data, bs, be, 0, complete, p)
    }
    pos = be
  }
}

///|
/// 一个 ChapterAtom：ChapterTimeStart 必须是放得进 Int64 的纳秒数，否则整章不报；
/// ChapterTimeEnd 缺、读不出、或早于起点都留 None；标题取第一个有非空 ChapString 的 ChapterDisplay
///（多个语言版本按文件顺序取第一个，不按语言挑）；ChapterTranslate / ChapterProcess / ChapterTrack
/// 不解释、不外联。嵌套的子 ChapterAtom 深度优先摊平、排在本章之后。
/// 声明体未收齐（own_complete = false：短读 / 读窗切在章内）：截断处或其后可能还有没读到的 ChapterSegmentUUID
///（RFC 9559 §5.1.7.1.4.6：该元素至多出现一次），归属证明不了 → 本章与子章都不登记；已完整读到 ChapterSegmentUUID
///（全 0 或等于本段）则归属已定，照常登记（含收到的完整子章）；标题等内部字段受损不影响可证起点（只置 None）。
/// 子章按它自己的声明体判定：父章完整、子章被截 → 只不登记该子章及其子章。
fn mkv_parse_chapter_atom(
  data : Bytes,
  start : Int32,
  end : Int32,
  depth : Int32,
  own_complete : Bool,
  p : MkvPlan,
) -> Unit {
  if depth >= mkv_max_depth {
    return
  }
  let mut start_ns : Int64? = None
  let mut end_ns : Int64? = None
  let mut title : String? = None
  // ChapterSegmentUID 非 0（或写了却读不出 / 被截断）：这一章及其子章属于别的段的 timeline，不登记
  let mut external = false
  // 已完整读到 ChapterSegmentUID（全 0 / 等于本段 / 外部）：归属已定，后面不再有第二个
  let mut uid_seen = false
  let mut pos = start
  while pos + 2 <= end && p.chapter_elems < mkv_max_chapter_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    p.chapter_elems = p.chapter_elems + 1
    if be > bs && ok {
      if id == mkv_id_chapter_segment_uid {
        uid_seen = true
        // ChapterSegmentUID 是 16 字节 UID（指向别的段的 SegmentUID）：
        // 全 0 = 不引用（本段）；等于 Info > SegmentUID = 本段；不等 = 外部；
        // 长度不是 16 / 本段 UID 未知而它非 0 → 归属证明不了，按外部处理
        if be - bs != 16 {
          external = true
        } else if !mkv_bytes_all_zero(data, bs, 16) {
          match p.info.seg_uid {
            Some(own) => if !mkv_bytes_eq(data, bs, own) { external = true }
            None => external = true
          }
        }
      } else if id == mkv_id_chapter_time_start && start_ns is None {
        match mkv_uint(data, bs, be) {
          Some(v) => start_ns = Some(v)
          None => ()
        }
      } else if id == mkv_id_chapter_time_end && end_ns is None {
        match mkv_uint(data, bs, be) {
          Some(v) => end_ns = Some(v)
          None => ()
        }
      } else if id == mkv_id_chapter_display && title is None {
        title = mkv_chapter_display_title(data, bs, be, p)
      }
    } else if id == mkv_id_chapter_segment_uid {
      // 写了 ChapterSegmentUID 但体是空的 / 被截断：归属不明，按外部处理
      external = true
    }
    pos = be
  }
  // 子元素循环被元素计数上限截停、体却还没走完（mkv_chapter_uuid1）：后面可能还有没读到的 ChapterSegmentUID，
  // 这一章（含其子章）的归属证明不了，按外部处理；同级完整的章不受影响。头读不出导致的 break 不在此列（既有口径）。
  if pos + 2 <= end && p.chapter_elems >= mkv_max_chapter_elems {
    external = true
  }
  if external {
    return
  }
  // 声明体未收齐且还没完整读到 ChapterSegmentUUID：截断处或其后可能就是它，归属证明不了 → 本章与子章都不登记
  if !own_complete && !uid_seen {
    return
  }
  match start_ns {
    None => ()
    Some(s) =>
      if p.chapters.length() < mkv_max_chapters {
        // Duration::make 对合法的 (纳秒, 1e9) 不会失败；万一失败就当这章没有起点，不报、不 panic
        match Duration::make(units=s, timescale=1000000000L) {
          None => ()
          Some(sd) => {
            let e = match end_ns {
              Some(x) =>
                if x >= s {
                  Duration::make(units=x, timescale=1000000000L)
                } else {
                  None
                }
              None => None
            }
            p.chapters.push({ title, start: sd, end: e, })
            p.chapters_ns.push(s)
          }
        }
      }
  }
  pos = start
  while pos + 2 <= end &&
        p.chapters.length() < mkv_max_chapters &&
        p.chapter_elems < mkv_max_chapter_elems {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, complete)) else {
      break
    }
    if be <= pos {
      break
    }
    p.chapter_elems = p.chapter_elems + 1
    if id == mkv_id_chapter_atom && be > bs {
      mkv_parse_chapter_atom(data, bs, be, depth + 1, complete, p)
    }
    pos = be
  }
}

///|
/// ChapterDisplay 里第一个非空 ChapString；没有返回 None。
fn mkv_chapter_display_title(
  data : Bytes,
  start : Int32,
  end : Int32,
  p : MkvPlan,
) -> String? {
  let mut pos = start
  while pos + 2 <= end {
    guard mkv_child(data, pos, end~) is Some((id, bs, be, _, ok)) else { break }
    if be <= pos {
      break
    }
    if id == mkv_id_chap_string && be > bs && ok {
      let (s, _) = mkv_utf8_capped(data, bs, end=be, p)
      if s.length() > 0 {
        return Some(s)
      }
    }
    pos = be
  }
  None
}

// ---------- CodecPrivate：OpusHead / Vorbis 识别头 / AV1 配置记录 ----------
// 真实文件字节（ffmpeg 9.0.2 libopus / libsvtav1 产出，W/mkv5/samples）核对过的结构：
// - Opus：CodecPrivate = OpusHead：magic(8) version(1)=1 channels(1) pre-skip(2) 原始输入采样率(4) 增益(2) family(1)
//   [family≠0：stream count(1) coupled count(1) mapping[channels]]。
// - Vorbis（Matroska 口径）：CodecPrivate = 0x02 + Xiph lace(识别头长) + Xiph lace(注释头长) + 识别头(01 "vorbis"…)
//   + 注释头(03 "vorbis"…) + 设置头(05 …)。裸识别头不是 Matroska 的写法（旧夹具那种不采信）。
// - AV1：AV1CodecConfigurationRecord：marker(1)=1 version(7)=1 profile(3) level(5) | tier(1) high_bitdepth(1)
//   twelve_bit(1) monochrome(1) ss_x(1) ss_y(1) pos(2) | configOBUs…

///|
/// TrackEntry 读完后再解释 CodecPrivate（CodecID 可能排在它后面）。只取能核实的：
/// - A_OPUS：OpusHead → 声道（轨里没写 Channels 时才用）。family 0 只许 1 / 2 声道；family 1 的映射表必须完整、
///   stream 数 = ⌈声道/2⌉、coupled ≤ stream、每个映射索引 < stream + coupled；其它 family（含 255 环绕）不采信。
///   采样率不从它取——OpusHead 里的是编码前原始输入采样率，播放采样率由轨的 SamplingFrequency 声明。
/// - A_VORBIS：Xiph 三包封装里的识别头（01 "vorbis"、version 0、framing 1、blocksize 6..13）→ 声道、采样率
///   （轨里没写时才用）、标称码率（有符号，>0 才记；0 / 负数 / 未指定都不是码率）。
/// - V_AV1：AV1CodecConfigurationRecord → 色度与位深。profile 0 只许单色 / 4:2:0、profile 1 只许 4:4:4、
///   profile 2 只许 4:2:2；位深 profile 0/1 为 8 或 10（twelve_bit 必须为 0），profile 2 在 high_bitdepth=1 时为 10 或 12、
///   high_bitdepth=0 时没有能核实的位深信令 → 不采信；
///   保留 profile（≥3）与 chroma_sample_position 保留值 3 整条不采信（不凭无效配置报色度）；
///   第 4 字节：高 3 位是保留位必须为 0，initial_presentation_delay_present=0 时低 4 位也是保留位必须为 0。
/// - V_MPEG4/ISO/AVC：AVCDecoderConfigurationRecord（版本 1、保留位、长度都核）→ SPS 里能证实的
///   显示尺寸 / 位深 / 色度 / VUI 颜色 / 仅帧标志，只补轨里没写的（见 avc.mbt）。
/// 轨元素写了的值优先（容器事实），冲突时不覆盖；坏 magic、版本不符、长度声明越界、体截断一律不采信。
fn mkv_apply_codec_private(t : MkvTrack) -> Unit {
  let cp = match t.codec_private {
    Some(b) => b
    None => return
  }
  let codec = match t.codec_id {
    Some(c) => c
    None => ""
  }
  if codec == "A_OPUS" {
    match mkv_opus_channels(cp) {
      Some(ch) => if t.channels == -1 { t.channels = ch }
      None => ()
    }
  } else if codec == "A_VORBIS" {
    match mkv_vorbis_ident(cp) {
      Some((ch, rate, nominal)) => {
        if t.channels == -1 {
          t.channels = ch
        }
        if rate >= 1L &&
          rate <= 2147483647L &&
          t.sampling_hz is None &&
          !t.sampling_bad {
          t.sampling_hz = Some(rate.to_double())
        }
        if nominal > 0L {
          t.cp_bitrate = Some(nominal)
        }
      }
      None => ()
    }
  } else if codec == "V_AV1" {
    // AV1：CodecPrivate 是 av1C 记录 + configOBUs（序列头交叉核、色彩可证才补，见 av1.mbt / av1_seq.mbt）
    match av1_parse_config(cp) {
      Some(info) => av1_apply(t, info)
      None => ()
    }
  } else if codec == "V_MPEG4/ISO/AVC" {
    // H.264：CodecPrivate 是 AVCDecoderConfigurationRecord，SPS 里能核实的值补轨缺的（见 avc.mbt）
    match avc_parse_config(cp) {
      Some(info) => avc_apply(t, info)
      None => ()
    }
  } else if codec == "V_MPEGH/ISO/HEVC" {
    // H.265：CodecPrivate 是 HEVCDecoderConfigurationRecord，SPS 里能核实的色度 / 位深 / 显示尺寸补轨缺的（见 hevc.mbt / hevc_sps.mbt）
    match hevc_parse_config(cp) {
      Some(info) => hevc_apply(t, info)
      None => ()
    }
  }
}

///|
/// OpusHead 里能采信的声道数（结构不合法就 None）。
fn mkv_opus_channels(cp : Bytes) -> Int32? {
  if cp.length() < 19 || !mkv_bytes_is(cp, 0, b"OpusHead") || cp[8] != b'\x01' {
    return None
  }
  let ch = cp[9].to_int()
  if ch < 1 {
    return None
  }
  let family = cp[18].to_int()
  if family == 0 {
    // family 0：只许单声道 / 立体声
    if ch > 2 {
      return None
    }
    return Some(ch)
  }
  // 只解释 family 1（Vorbis 顺序环绕）；其它（含 255 环绕要解混矩阵）不采信
  if family != 1 {
    return None
  }
  // 映射表必须完整：stream count(1) coupled count(1) mapping[channels]；family 1 最多 8 声道；
  // 声道数 = stream + coupled（每条耦合流多带一声道；libopus 的 5.1 是 4 流 2 耦合）、coupled ≤ stream、
  // 每个映射索引 < stream + coupled
  if ch > 8 || cp.length() < 21 + ch {
    return None
  }
  let streams = cp[19].to_int()
  let coupled = cp[20].to_int()
  if streams < 1 || coupled > streams || streams + coupled != ch {
    return None
  }
  for i = 0; i < ch; i = i + 1 {
    if cp[21 + i].to_int() >= streams + coupled {
      return None
    }
  }
  Some(ch)
}

///|
/// Xiph 长度编码（从 `pos` 起）：255 连续若干个 + 一个 <255 的余数；返回 (长度, 新位置)。越界 / 过大就 None。
fn mkv_xiph_len(data : Bytes, pos : Int32) -> (Int32, Int32)? {
  let mut n = 0
  let mut p = pos
  while p < data.length() {
    let b = data[p].to_int()
    p = p + 1
    n = n + b
    if n > mkv_codec_private_cap {
      return None
    }
    if b < 255 {
      return Some((n, p))
    }
  }
  None
}

///|
/// Matroska 的 Vorbis CodecPrivate：0x02 + 两段 Xiph 长度 + 01/03/05 三个头。返回 (声道, 采样率, 标称码率[有符号])。
fn mkv_vorbis_ident(cp : Bytes) -> (Int32, Int64, Int64)? {
  if cp.length() < 1 || cp[0] != b'\x02' {
    return None
  }
  let (n1, lace_end) = match mkv_xiph_len(cp, 1) {
    Some(x) => x
    None => return None
  }
  let (n2, head_at) = match mkv_xiph_len(cp, lace_end) {
    Some(x) => x
    None => return None
  }
  // 识别头 30 字节起；注释头紧跟；设置头至少 1 字节且以 05 开头——声明长度越过实际体就当截断
  if n1 < 30 {
    return None
  }
  let comment_at = head_at + n1
  let setup_at = comment_at + n2
  if setup_at >= cp.length() || n2 < 7 {
    return None
  }
  // 三个包的头标记
  if cp[head_at] != b'\x01' ||
    cp[comment_at] != b'\x03' ||
    !mkv_bytes_is(cp, comment_at + 1, b"vorbis") ||
    cp[setup_at] != b'\x05' ||
    !mkv_bytes_is(cp, head_at + 1, b"vorbis") ||
    mkv_le32(cp, head_at + 7) != 0L {
    return None
  }
  // 块长字节（第 28 字节）：高 / 低半字节都得在 6..13（64..8192）；framing 字节（第 29 字节）最低位必须是 1
  let blk = cp[head_at + 28].to_int()
  let bs0 = blk >> 4
  let bs1 = blk & 0x0F
  if bs0 < 6 ||
    bs0 > 13 ||
    bs1 < 6 ||
    bs1 > 13 ||
    (cp[head_at + 29].to_int() & 1) != 1 {
    return None
  }
  let ch = cp[head_at + 11].to_int()
  if ch < 1 {
    return None
  }
  let rate = mkv_le32(cp, head_at + 12)
  // 标称码率是有符号 32 位：负数 / 0 / 未指定都不是码率
  let raw_nominal = mkv_le32(cp, head_at + 20)
  let nominal = if raw_nominal >= 0x80000000L {
    raw_nominal - 0x100000000L
  } else {
    raw_nominal
  }
  Some((ch, rate, nominal))
}

///|
/// `data[at:]` 是否以 `prefix` 开头（不复制）。
fn mkv_bytes_is(data : Bytes, at : Int32, prefix : Bytes) -> Bool {
  if at < 0 || at + prefix.length() > data.length() {
    return false
  }
  for i, b in prefix {
    if data[at + i] != b {
      return false
    }
  }
  true
}

///|
/// `data[at..at+len)` 是否全 0。
fn mkv_bytes_all_zero(data : Bytes, at : Int32, len : Int32) -> Bool {
  if at < 0 || at + len > data.length() {
    return false
  }
  for i = 0; i < len; i = i + 1 {
    if data[at + i] != b'\x00' {
      return false
    }
  }
  true
}

///|
/// `data[at..at+other.length())` 与 `other` 逐字节相同。
fn mkv_bytes_eq(data : Bytes, at : Int32, other : Bytes) -> Bool {
  mkv_bytes_is(data, at, other)
}

///|
/// 小端 32 位无符号（`at` 起够 4 字节才调）。
fn mkv_le32(data : Bytes, at : Int32) -> Int64 {
  data[at].to_int64() |
  (data[at + 1].to_int64() << 8) |
  (data[at + 2].to_int64() << 16) |
  (data[at + 3].to_int64() << 24)
}

///|
/// AV1 色度代码装报告：0 Monochrome、1 4:2:0、2 4:2:2、3 4:4:4；-1 没有。
fn mkv_chroma_format(code : Int32) -> ChromaFormat? {
  if code == 0 {
    Some(ChromaFormat::Monochrome)
  } else if code == 1 {
    Some(ChromaFormat::Yuv420)
  } else if code == 2 {
    Some(ChromaFormat::Yuv422)
  } else if code == 3 {
    Some(ChromaFormat::Yuv444)
  } else {
    None
  }
}

///|
/// 文本字段按剩余文本预算截断解码，返回 (文本, 实际 UTF-8 字节数)。预算按**最终字节**算：
/// 非法序列换成 U+FFFD 后字节数可能比喂进去的多（1 字节坏码 → 3 字节），差额也扣；
/// 单串超过 mkv_max_string 的整条不报、预算不扣（那条分支在扣预算之前就返回）；放不进剩余预算的整条不报并把预算归零
///（不把被预算截断的半截值当事实）。
fn mkv_utf8_capped(
  data : Bytes,
  start : Int32,
  end~ : Int32,
  p : MkvPlan,
) -> (String, Int32) {
  if end <= start {
    return ("", 0)
  }
  let want = end - start
  if want > mkv_max_string {
    return ("", 0)
  }
  if want > p.text_left {
    p.text_left = 0
    return ("", 0)
  }
  p.text_left = p.text_left - want
  let s = mkv_utf8(data, start, end~)
  let actual = mkv_utf8_bytes(s)
  if actual > want {
    let extra = actual - want
    if extra > p.text_left {
      p.text_left = 0
      return ("", 0)
    }
    p.text_left = p.text_left - extra
  }
  (s, actual)
}

///|
/// 字符串的 UTF-8 字节数（按码点算，不分配）。
fn mkv_utf8_bytes(s : String) -> Int32 {
  let mut n = 0
  for c in s {
    let cp = c.to_int()
    if cp < 0x80 {
      n = n + 1
    } else if cp < 0x800 {
      n = n + 2
    } else if cp < 0x10000 {
      n = n + 3
    } else {
      n = n + 4
    }
  }
  n
}

// ---------- 装报告 ----------

///|
/// 语言：LanguageIETF（BCP 47）有效时优先——规范写明两者并存以 LanguageIETF 为准，不是猜；
/// 它缺省或无效时用 Language；都没有按规范默认 "eng"。
/// 「有效」= 非空、不超过 35 个字符、只含 ASCII 字母 / 数字 / 连字符。
/// Language 写了但体被截断（mkv_entry_trunc1）：不拿残字节当语种，也不强补 eng → None；LanguageIETF 有效时照常优先。
fn mkv_track_language(t : MkvTrack) -> String? {
  match mkv_opt_str(t.language_ietf) {
    Some(tag) => if mkv_valid_bcp47(tag) { return Some(tag) }
    None => ()
  }
  match mkv_opt_str(t.language) {
    Some(l) => Some(l)
    None => if t.language_bad { None } else { Some("eng") }
  }
}

///|
/// 像样的 BCP 47 语言标签：非空、≤ 35 字符、只含 ASCII 字母 / 数字 / 连字符。
fn mkv_valid_bcp47(tag : String) -> Bool {
  let n = tag.length()
  if n == 0 || n > 35 {
    return false
  }
  for c in tag {
    let ok = (c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      (c >= '0' && c <= '9') ||
      c == '-'
    if !ok {
      return false
    }
  }
  true
}

///|
/// 采样率：OutputSamplingFrequency 优先，其次 SamplingFrequency；都没有按规范默认 8000；
/// 写了但读不出为 None。取整后才核范围：非有限、非正不报；取整后必须是 1..=Int32 最大值，
/// 否则不报——(0, 0.5) 取整会成 0，[2^31 − 0.5, 2^31) 取整后 `to_int` 会饱和成 Int32 最大值。
fn mkv_track_sample_rate(t : MkvTrack) -> Int32? {
  let hz : Double? = if t.output_hz is Some(o) {
    Some(o)
  } else if t.sampling_hz is Some(s) {
    Some(s)
  } else if t.sampling_bad {
    None
  } else {
    Some(8000.0)
  }
  match hz {
    None => None
    Some(v) =>
      if v.is_finite() && v > 0.0 {
        let r = v.round()
        if r >= 1.0 && r <= 2147483647.0 {
          Some(r.to_int())
        } else {
          None
        }
      } else {
        None
      }
  }
}

///|
/// Colour 原值装成 `ColorInfo`：代码 -1（缺省）/ -2（未定义或非法）留 None，0..255 原样；
/// 四项都缺省时整个 `color` 为 None，不拿规范缺省值凑（不猜 HDR）。
fn mkv_colour_info(t : MkvTrack) -> ColorInfo? {
  let primaries = if t.primaries >= 0 { Some(t.primaries) } else { None }
  let transfer = if t.transfer >= 0 { Some(t.transfer) } else { None }
  let matrix = if t.matrix >= 0 { Some(t.matrix) } else { None }
  let full_range = t.full_range
  if primaries is None &&
    transfer is None &&
    matrix is None &&
    full_range is None {
    None
  } else {
    Some({ primaries, transfer, matrix, full_range, })
  }
}

///|
/// 把私有槽装成公开的 `StaticHdr`：三项都没有可证值时整个 `None`；
/// 显式零是 0、缺 / 非法 / 冲突是 `None`（mkv_hdr.mbt 的锁死槽）；母版十项按槽序映射、不互换，
/// 十项没有一个可证时 `mastering` 留 `None`。不由它推断 HDR 标志。
fn mkv_static_hdr(t : MkvTrack) -> StaticHdr? {
  let mastering = match t.mastering {
    None => None
    Some(m) =>
      if mkv_mastering_any(m) {
        Some({
          red_x: m.v[0],
          red_y: m.v[1],
          green_x: m.v[2],
          green_y: m.v[3],
          blue_x: m.v[4],
          blue_y: m.v[5],
          white_x: m.v[6],
          white_y: m.v[7],
          max_luminance: m.v[8],
          min_luminance: m.v[9],
        })
      } else {
        None
      }
  }
  if t.max_cll is None && t.max_fall is None && mastering is None {
    None
  } else {
    Some({ max_cll: t.max_cll, max_fall: t.max_fall, mastering, })
  }
}

///|
/// 母版十槽里至少一项可证。
fn mkv_mastering_any(m : MkvMastering) -> Bool {
  let mut any = false
  for k in 0..<mkv_mastering_slots {
    any = any || m.v[k] is Some(_)
  }
  any
}

///|
/// 轨码率：Vorbis 识别头标称码率（>0）优先，已有独立码率不受 BPS 影响；否则空槽由轨级 BPS 补。
fn mkv_track_bitrate(
  t : MkvTrack,
  all~ : Array[MkvTrack] = [],
  bps_decls~ : Array[(Int64, Int64, Int64)] = [],
  tags_truncated~ : Bool = false,
) -> Int64? {
  match t.cp_bitrate {
    Some(v) => Some(v)
    None =>
      // mkv_track_bps3：Tags 体未扫完（预算 / 读不出）→ 未扫部分可能藏任意轨的冲突声明 → 整体放弃 BPS（缺证）
      if tags_truncated {
        None
      } else {
        mkv_track_bps_lookup(t, all, bps_decls)
      }
  }
}

///|
/// mkv_track_bps1：按轨 UID 从声明表取可填的 BPS。规则（缺证原则）：
/// - 匹配该 UID 的声明里任一条为 -1（不可解析 / 同 Tag 内冲突）或两条值不同 → 冲突 → None（留空，不先到先得）；
/// - 全部同值 → 给该值；没有声明 → None。
/// 轨 UID 为 None 的轨（TrackEntry 没写 / 截断）不匹配任何声明（规范 MUST 匹配 TrackUID，不能按轨号）。
fn mkv_track_bps_lookup(
  t : MkvTrack,
  ts : Array[MkvTrack],
  decls : Array[(Int64, Int64, Int64)],
) -> Int64? {
  guard t.uid is Some(u) else { return None }
  // 同 UID 的轨恰一（两轨同 UID = 歧义，不猜）
  let mut same = 0
  for o in ts {
    if o.uid is Some(ou) && ou == u {
      same = same + 1
    }
  }
  if same != 1 {
    return None
  }
  let mut found : Int64? = None
  for d in decls {
    let (du, dv, _) = d
    if du == u {
      if dv < 0L {
        return None
      }
      match found {
        None => found = Some(dv)
        Some(prev) => if prev != dv { return None }
      }
    }
  }
  found
}

///|
/// MkvGrade 里 AVC 的 SPS max_num_ref_frames → 公开 Int32（HEVC / 未读为 -1 → None；超出 Int32 不猜）
fn mkv_ref_frames(g : MkvGrade?) -> Int32? {
  match g {
    None => None
    Some(x) =>
      if x.ref_frames >= 0L && x.ref_frames <= 2147483647L {
        Some(x.ref_frames.to_int())
      } else {
        None
      }
  }
}

///|
/// MkvGrade 里 AVC 的 PPS entropy_coding_mode_flag → 公开 Bool（未读 / 多条不一致 → None）
fn mkv_cabac(g : MkvGrade?) -> Bool? {
  match g {
    None => None
    Some(x) => x.cabac
  }
}

///|
/// 1.3：TrackEntry 的 FlagDefault / FlagForced 原值 → 公开 Bool（元素缺省 / 非法 → None，不按规范缺省假设）
fn mkv_flag_bool(v : Int64?) -> Bool? {
  match v {
    Some(0L) => Some(false)
    Some(1L) => Some(true)
    _ => None
  }
}

///|
/// MKV 视频轨的编码档位 (profile, level, tier)：只按这条轨的 CodecID 用对应编码的规范名函数换算，
/// CodecPrivate 没证出档位原值（grade 为 None）→ 全 None；VP9 的档位由首 Block 关键帧头补进 grade（mkv_cluster.mbt）。
fn mkv_grade_names(t : MkvTrack) -> (String?, String?, String?) {
  let g = match t.grade {
    None => return (None, None, None)
    Some(g) => g
  }
  match t.codec_id {
    Some("V_MPEG4/ISO/AVC") =>
      (
        avc_profile_name(g.profile, g.constraints),
        avc_level_name(g.level, g.constraints),
        None,
      )
    Some("V_MPEGH/ISO/HEVC") =>
      (
        hevc_profile_name(g.profile, g.compat_rext),
        hevc_level_name(g.level),
        if g.tier >= 0 {
          Some(hevc_tier_name(g.tier == 1))
        } else {
          None
        },
      )
    Some("V_VP9") =>
      // VP9 的档位来自首块关键帧头（mkv_cluster.mbt）：0–3 原值 → Profile 0–3；没有级别 / 层级
      (
        if g.profile >= 0 && g.profile <= 3 {
          Some("Profile \{g.profile}")
        } else {
          None
        },
        None,
        None,
      )
    Some("V_AV1") =>
      (
        match g.profile {
          0 => Some("Main")
          1 => Some("High")
          2 => Some("Professional")
          _ => None
        },
        av1_level_name(g.level),
        if g.level > 7 && g.tier >= 0 {
          Some(if g.tier == 1 { "High" } else { "Main" })
        } else {
          None
        },
      )
    _ => (None, None, None)
  }
}

///|
/// 把 TrackEntry 的事实按类型装成轨道。轨号无效的不进报告；类型认不出的装成数据轨。
fn mkv_make_tracks(
  ts : Array[MkvTrack],
  bps_decls~ : Array[(Int64, Int64, Int64)] = [],
  tags_truncated~ : Bool = false,
  payload_ok~ : Bool = false,
) -> Array[Track] {
  let out : Array[Track] = []
  for t in ts {
    if t.number <= 0 {
      continue
    }
    // Cluster 首块帧头能证的编码事实（VP9 关键帧：档位 / 位深 / 色度）只在轨还没写时补
    if t.track_type == 1 {
      mkv_apply_first_frame(t)
    }
    let codec_id = mkv_opt_str(t.codec_id)
    let raw_codec_id = match t.codec_id {
      Some(v) => v
      None => ""
    }
    let title = mkv_opt_str(t.name)
    let language = mkv_track_language(t)
    let bit_depth = t.bit_depth
    if t.track_type == 1 {
      out.push(
        Track::Video({
          id: t.number,
          codec: mkv_video_codec(raw_codec_id),
          codec_id,
          title,
          language,
          // 源时长：Cluster 块时间戳跨度 + 间隔（mkv_cluster.mbt；只在全部 Cluster 读全时给）
          duration: mkv_payload_duration(t, payload_ok~),
          playback_duration: None,
          // 码率：Vorbis 标称 / 轨级 BPS 标签优先；都没有时按块字节 × 8 ÷ 轨时长
          bitrate: match
            mkv_track_bitrate(t, all=ts, bps_decls~, tags_truncated~) {
            Some(v) => Some(v)
            None => mkv_payload_bitrate(t, payload_ok~)
          },
          width: t.width,
          height: t.height,
          // 1.7：SPS 编码尺寸（只在 ≠ 显示尺寸时给）
          stored_width: t.stored_width,
          stored_height: t.stored_height,
          // 帧率：轨声明的 DefaultDuration（1e9 / 纳秒，精确有理数）；轨没写时 SPS VUI timing 补；冲突则 None
          frame_rate: t.frame_rate,
          // 位深：Video > Colour > BitsPerChannel 优先，其次 CodecPrivate 里可证的（AV1 配置记录 / H.264 SPS）；都没有 None
          bit_depth: if t.bits_per_channel >= 1 {
            Some(t.bits_per_channel)
          } else if t.cp_bit_depth >= 1 {
            Some(t.cp_bit_depth)
          } else {
            None
          },
          chroma_subsampling: mkv_chroma_format(t.cp_chroma),
          color: mkv_colour_info(t),
          // 静态亮度与母版元数据：Video > Colour > MaxCLL / MaxFALL / MasteringMetadata 的原值（mkv_hdr.mbt 解析，这里对外）
          static_hdr: mkv_static_hdr(t),
          rotation: None,
          interlaced: t.interlaced,
          // 采样计时事实：Cluster 块数 / 块间隔是否固定 / 末块间隔（mkv_cluster.mbt）；半截累计不给
          sampling: mkv_payload_sampling(t, payload_ok~),
          // 编码档位：CodecPrivate 里 SPS / 序列头的原值换规范名（mkv_grade_names）
          profile: mkv_grade_names(t).0,
          level: mkv_grade_names(t).1,
          tier: mkv_grade_names(t).2,
          created: None,
          modified: None,
          ref_frames: mkv_ref_frames(t.grade),
          matrix_default: None,
          alternate_group: None,
          stream_size: None,
          // 1.3：FlagDefault / FlagForced 只在元素写了 0 / 1 时给
          default: mkv_flag_bool(t.flag_default),
          cabac: mkv_cabac(t.grade),
          forced: mkv_flag_bool(t.flag_forced),
          bitrate_mode: None,
          mpeg2_gop_timecode: None,
          mpeg2_first_gop_closed: None,
          vbv_buffer_size: None,
          mpeg2_gop_length: None,
          mpeg2_b_frames: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    } else if t.track_type == 2 {
      let channels = if t.channels >= 0 {
        Some(t.channels)
      } else if t.channels == -1 {
        Some(1)
      } else {
        None
      }
      out.push(
        Track::Audio({
          id: t.number,
          codec: mkv_audio_codec(raw_codec_id, bit_depth~),
          codec_id,
          title,
          language,
          // 源时长：Cluster 块时间戳跨度 + 间隔（mkv_cluster.mbt；只在全部 Cluster 读全时给）
          duration: mkv_payload_duration(t, payload_ok~),
          playback_duration: None,
          // 轨码率：Vorbis 识别头里写了标称码率（>0）优先；否则轨级 BPS 标签；都没有时按块字节 × 8 ÷ 轨时长
          bitrate: match
            mkv_track_bitrate(t, all=ts, bps_decls~, tags_truncated~) {
            Some(v) => Some(v)
            None => mkv_payload_bitrate(t, payload_ok~)
          },
          channels,
          sample_rate: mkv_track_sample_rate(t),
          bit_depth,
          // 每声道源采样数：只在每块恰一个 AC-3 同步帧（帧长与块长逐一相等）时按块数 × 1536 给；其它不推
          samples: mkv_payload_samples(t, payload_ok~),
          created: None,
          modified: None,
          // 1.5：首块副本能解出 AC-3 同步帧头时给服务类型（E-AC-3 无 bsmod → None）
          ac3_service_kind: mkv_payload_ac3_service_kind(t, payload_ok~),
          ac3_acmod: None,
          ac3_lfeon: None,
          ac3_bsid: None,
          mp3_version: None,
          mp3_layer: None,
          aac_profile: None,
          samples_per_frame: None,
          block_align: None,
          default: mkv_flag_bool(t.flag_default),
          alternate_group: None,
          stream_size: None,
          aac_object_type: None,
          sbr: None,
          bitrate_mode: None,
          encoder: None,
          mxf_wrapping: None,
          first_packet_order: None,
        }),
      )
    } else if t.track_type == 17 {
      out.push(
        Track::Subtitle({
          id: t.number,
          codec: mkv_subtitle_codec(raw_codec_id),
          codec_id,
          title,
          language,
          // 字幕轨时长 = 末块时间戳 + 末块 BlockDuration − 首块时间戳（Cluster 载荷事实完整时才有）
          duration: mkv_payload_duration(t, payload_ok~),
          playback_duration: None,
          bitrate: mkv_track_bitrate(t, all=ts, bps_decls~, tags_truncated~),
          created: None,
          modified: None,
        }),
      )
    } else {
      out.push(
        Track::Data({
          id: t.number,
          codec: None,
          codec_id,
          title,
          language,
          duration: None,
          playback_duration: None,
          bitrate: mkv_track_bitrate(t, all=ts, bps_decls~, tags_truncated~),
          handler: mkv_type_name(t.track_type),
          created: None,
          modified: None,
        }),
      )
    }
  }
  out
}

///|
/// 总平均码率：文件字节 × 8 ÷ 秒数，与 ISO 路径同一定义（复用 iso_total_bitrate）。
/// 纳秒时长先约分再交给它：它的溢出检查按 timescale 算，1e9 的 timescale 会在 1 GiB 以上的文件上误判放不下。
fn mkv_total_bitrate(
  file_size : Int64,
  duration : Duration?,
  tracks : Array[Track],
) -> Int64? {
  match duration {
    None => None
    Some(d) =>
      match d.seconds() {
        None => None
        Some(r) =>
          iso_total_bitrate(
            file_size,
            Some({ units: r.num, timescale: r.den, }),
            tracks,
          )
      }
  }
}

///|
/// 把计划里的事实装进报告：时长按纳秒计（MKV 的 Duration × TimestampScale 就是纳秒）。
fn mkv_report(p : MkvPlan, container : Container, file_size : Int64) -> Report {
  let duration = match mkv_duration_ns(p.info) {
    None => None
    Some(ns) => Duration::make(units=ns, timescale=1000000000L)
  }
  let tracks = mkv_make_tracks(
    p.tracks,
    bps_decls=p.track_bps,
    tags_truncated=p.tags_truncated,
    payload_ok=p.payload_complete,
  )
  // 标签按文件顺序（report.mbt 的约定）：每条段级标签按它所在 Tags 元素体的起点排，Info 的 Title 按 Info
  // 元素体的起点排、键名用原元素名 "Title"；同起点保持收进来的先后。不同位置的真重复都留。
  let order : Array[Int32] = []
  for i, _ in p.tags {
    order.push(i)
  }
  // 稳定插入排序（按 tag_pos）
  for i = 1; i < order.length(); i = i + 1 {
    let cur = order[i]
    let cur_pos = p.tag_pos[cur]
    let mut j = i - 1
    while j >= 0 && p.tag_pos[order[j]] > cur_pos {
      order[j + 1] = order[j]
      j = j - 1
    }
    order[j + 1] = cur
  }
  let tags : Array[Tag] = []
  // Info 直系的文本字段（Title / MuxingApp / WritingApp，mkvapps1）各按自己在文件里的位置（Info 体起点 + 体内偏移）
  // 排进文件顺序，键名用原元素名；Title 没记到偏移时退回 Info 体起点（旧口径）。Info 位置未知时它们都不出（旧口径）。
  // 同位置保持 Title → MuxingApp → WritingApp 的先后；不按名字与 SimpleTag 合并、不去重。
  let info_texts : Array[(Int64, String, String)] = []
  if p.info_pos >= 0L {
    let base = p.info_pos
    match p.info.title {
      Some(t) =>
        info_texts.push(
          (
            base +
            (if p.info.title_pos >= 0 {
              p.info.title_pos.to_int64()
            } else {
              0L
            }),
            "Title",
            t,
          ),
        )
      None => ()
    }
    match p.info.muxing {
      Some(m) =>
        info_texts.push((base + p.info.muxing_pos.to_int64(), "MuxingApp", m))
      None => ()
    }
    match p.info.writing {
      Some(w) =>
        info_texts.push((base + p.info.writing_pos.to_int64(), "WritingApp", w))
      None => ()
    }
    // 稳定插入排序（按位置）
    for i = 1; i < info_texts.length(); i = i + 1 {
      let cur = info_texts[i]
      let mut j = i - 1
      while j >= 0 && info_texts[j].0 > cur.0 {
        info_texts[j + 1] = info_texts[j]
        j = j - 1
      }
      info_texts[j + 1] = cur
    }
  }
  let mut next_info = 0
  for k in order {
    while next_info < info_texts.length() &&
          info_texts[next_info].0 < p.tag_pos[k] &&
          tags.length() < mkv_max_tags {
      let info_tag = info_texts[next_info]
      tags.push({ key: info_tag.1, value: info_tag.2, })
      next_info = next_info + 1
    }
    if tags.length() < mkv_max_tags {
      tags.push(p.tags[k])
    }
  }
  while next_info < info_texts.length() && tags.length() < mkv_max_tags {
    let info_tag = info_texts[next_info]
    tags.push({ key: info_tag.1, value: info_tag.2, })
    next_info = next_info + 1
  }
  // 章节按开始时间排（report.mbt 的约定）；同起点保持摊平顺序（稳定插入排序，按纳秒）
  let corder : Array[Int32] = []
  for i, _ in p.chapters {
    corder.push(i)
  }
  for i = 1; i < corder.length(); i = i + 1 {
    let cur = corder[i]
    let cur_ns = p.chapters_ns[cur]
    let mut j = i - 1
    while j >= 0 && p.chapters_ns[corder[j]] > cur_ns {
      corder[j + 1] = corder[j]
      j = j - 1
    }
    corder[j + 1] = cur
  }
  let chapters : Array[Chapter] = []
  for k in corder {
    chapters.push(p.chapters[k])
  }
  Report::{
    container,
    file_size,
    duration,
    bitrate: mkv_total_bitrate(file_size, duration, tracks),
    // Matroska / WebM 的元数据（EBML 头 / Info / Tracks）在 Segment 头部、媒体数据（Cluster）在后：找到 Segment 就是流式布局；
    // 连 Segment 头都没读到（截断到只剩 EBML 头）→ None
    is_streamable: if p.seg_start >= 0L {
      Some(true)
    } else {
      None
    },
    // Info > DateUTC（纳秒，2001 纪元）换 Unix 秒；没写 → None
    created: match p.info.date_utc_ns {
      None => None
      Some(ns) => mkv_date_utc_unix(ns)
    },
    tags,
    tracks,
    chapters,
    profile: None,
    modified: None,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,

    // 1.3：Info > DocTypeVersion（MKV / WebM；没写 / 坏 → None）
    container_version: match p.info.doc_type_version {
      Some(v) => Some(v.to_string())
      None => None
    },
    bitrate_mode: None,
  }
}

// ---------- 异步入口 ----------

///|
/// Matroska / WebM 的探测入口（包内，供 `probe` 按 sniff 结果分派）：`r`、`file_size`、`container`
/// 与 `budget` 都沿用调用方已有的——读的是同一份剩余预算。返回装了容器、时长、总码率、轨道、
/// 文件级标签（Info Title + 段级 Tags）和章节的报告。
///
/// 读取范围：每个元素头分段精确读（先 2 字节定 ID 长度，再按头长补齐，最多 16 字节，不读头外字节；
/// 到文件尾 / 段尾按剩余量夹住，剩 0 不发请求）；SeekHead / Info / Tracks / Tags / Chapters 各读一段
/// 有界窗口；Cluster 等载荷按声明跳过、体不读；Info / Tracks 读完继续找段尾的 Tags / Chapters，
/// SeekHead 有可用条目就跳读，否则最多线性跳 mkv_max_cluster_skips 个 Cluster；预算用尽后的读取
/// 返回空、按截断处理。reader 的 I/O 错误原样抛出。
///
/// 交接（接线归 probe.mbt 的所有者，已落地）：`probe` 的 match 里一臂
/// `Container::Matroska(_) => probe_mkv(r, size, container, budget)`；包里需导入
/// moonbitlang/core/encoding/utf8（字符串解码用）。后来读取序列有两处变化，按请求序列写断言的
/// 测试要跟着核：①元素头不再一次读 16 字节，而是 2 → (ID 长度 + 1 − 已读) → 余下尺寸字节，每个
/// 顶层元素头 2–3 次小读、总读量等于头长；②Info / Tracks 读完不立刻停，遇到 Cluster 时若 SeekHead
/// 还有 Tags / Chapters / SeekHead 条目就跳过去读，没有就继续线性跳 Cluster 头（最多 1024 个）。
/// 所有读取按完整区间都不会落进 Cluster 载荷（头只读到头长为止）。
async fn probe_mkv(
  r : &Reader,
  file_size : Int64,
  container : Container,
  budget : ProbeBudget,
) -> Report {
  let plan = mkv_plan_new(file_size)
  let mut more = true
  while more {
    match mkv_next_read(plan) {
      None => more = false
      Some((at, want)) => mkv_feed(plan, probe_read_window(r, at, want, budget))
    }
  }
  mkv_report(plan, container, file_size)
}
