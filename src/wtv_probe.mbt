///|
// wtv_probe.mbt — WTV（Windows Recorded TV Show）只读解析。布局依据公开的解码器实现（libavformat/wtvdec.c、wtv_common.c、wtv.h，release/9.0）：
//   文件头：16 字节 GUID `B7D80020-3749-DA11-A64E-0007E95EAD8D`；+0x30 root_size u32 LE（≤ 4096）；+0x38 root_sector u32 LE（扇区 4096 字节）。
//   根目录（在 root_sector << 12）：若干目录项：dir_entry GUID 16 + dir_length u16 + … + file_length u64（bit63 = 小扇区标志，低 48 位长度）
//     + name_size u32（UTF-16LE 码元数）+ 名字 + first_sector u32 + depth u32（0：连续扇区；1：一层扇区表；2：两层）。
//   内嵌文件按 FAT 顺序拼扇区。本批只解三类：
//     「timeline」前段的流描述事件（SBE2_STREAM_DESC_EVENT：媒体类型 / 子类型 / 格式类型 + VIDEOINFOHEADER2 的 BMP 头 或 WAVEFORMATEX）；
//     「table.0.entries.legacy_attrib」的属性（metadata_guid 条目：键 UTF-16LE + 类型 + 值；字符串 / bool / u32 / u16 / u64）；
//     「table.0.entries.time」的 16 字节索引条目（timestamp u64 + frame u64，时间基 100 ns），时长 = 末条 − 首条。
//   嵌套的 MPEG-2 / AC-3 / DVB 流不解码；FAT 两层封顶、扇区数与读取字节都有上限；任何越界都只停不猜。

///|
/// 扇区位数（固定 4096 字节）
let wtv_sector_bits : Int32 = 12

///|
/// 大扇区位数（file_length bit63 = 0 时）
let wtv_bigsector_bits : Int32 = 18

///|
/// 目录项上限（根目录 ≤ 4096 字节，48 字节一项最多 85 项，留余量）
let wtv_dir_entries_cap : Int32 = 256

///|
/// 一个内嵌文件最多列出的扇区数
let wtv_sectors_cap : Int32 = 4096

///|
/// 两层 FAT 最多读的二级表个数
let wtv_fat2_tables_cap : Int32 = 64

///|
/// timeline / 属性各读前多少字节
let wtv_timeline_cap : Int32 = 65536

///|
let wtv_attrib_cap : Int32 = 65536

///|
/// 时间索引最多读多少字节（16 字节一条）
let wtv_time_index_cap : Int32 = 262144

///|
/// timeline 里最多走的 chunk 数
let wtv_chunks_cap : Int32 = 256

///|
/// 属性最多解析的条数
let wtv_attrib_entries_cap : Int32 = 256

///|
/// 时间基：100 ns
let wtv_time_base : Int64 = 10000000L

///|
let wtv_guid_dir_entry : Bytes = b"\x92\xB7\x74\x91\x59\x70\x70\x44\x88\xDF\x06\x3B\x82\xCC\x21\x3D"

///|
let wtv_guid_data : Bytes = b"\x95\xC3\xD2\xC2\x7E\x9A\xDA\x11\x8B\xF7\x00\x07\xE9\x5E\xAD\x8D"

///|
let wtv_guid_stream_desc : Bytes = b"\xED\xA4\x13\x23\x2D\xBF\x4F\x45\xAD\x8A\xD9\x5B\xA7\xF9\x1F\xEE"

///|
let wtv_guid_metadata : Bytes = b"\x5A\xFE\xD7\x6D\xC8\x1D\x8F\x4A\x99\x22\xFA\xB1\x1C\x38\x14\x53"

///|
let wtv_guid_mediatype_audio : Bytes = b"auds\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"

///|
let wtv_guid_mediatype_video : Bytes = b"vids\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"

///|
let wtv_guid_format_waveformatex : Bytes = b"\x81\x9F\x58\x05\x56\xC3\xCE\x11\xBF\x01\x00\xAA\x00\x55\x59\x5A"

///|
let wtv_guid_format_mpeg2_video : Bytes = b"\xE3\x80\x6D\xE0\x46\xDB\xCF\x11\xB4\xD1\x00\x80\x5F\x6C\xBB\xEA"

///|
let wtv_guid_format_videoinfo2 : Bytes = b"\xA0\x76\x2A\xF7\x0A\xEB\xD0\x11\xAC\xE4\x00\x00\xC0\xCC\x16\xBA"

///|
let wtv_guid_subtype_cpfilters : Bytes = b"\x28\xBD\xAD\x46\xD0\x6F\x96\x47\x93\xB2\x15\x5C\x51\xDC\x04\x8D"

///|
let wtv_guid_format_cpfilters : Bytes = b"\x6F\xB3\x39\x67\x5F\x1D\xC2\x4A\x81\x92\x28\xBB\x0E\x73\xD1\x6A"

///|
/// 基础媒体子类型 GUID 的后 12 字节（前 4 字节是格式 tag）
let wtv_guid_subtype_base_tail : Bytes = b"\x00\x00\x10\x00\x80\x00\x00\xAA\x00\x38\x9B\x71"

///|
let wtv_guid_video_mpeg2 : Bytes = b"\x26\x80\x6D\xE0\x46\xDB\xCF\x11\xB4\xD1\x00\x80\x5F\x6C\xBB\xEA"

///|
/// 根目录里的一个内嵌文件
priv struct WtvEntry {
  name : String
  /// 低 48 位长度
  length : Int64
  first_sector : Int64
  depth : Int64
  /// bit63：扇区 4096 而非 262144
  small_sector : Bool
}

///|
fn wtv_guid(buf : Bytes, at~ : Int32, guid : Bytes) -> Bool {
  has_bytes(buf[:], at~, guid[:])
}

///|
fn wtv_u64(buf : Bytes, at~ : Int32) -> Int64 {
  cf_le32(buf, at~) | (cf_le32(buf, at=at + 4) << 32)
}

///|
/// Int64 → Int32：超出范围按未读到（0），不截断
fn wtv_i32_or_unread(v : Int64) -> Int32 {
  if v < 0L || v > 2147483647L {
    0
  } else {
    v.to_int()
  }
}

///|
/// 解析根目录（`root` 是读到的目录字节）；任一项结构坏就停在那儿（已收到的保留）
fn wtv_parse_root(root : Bytes) -> Array[WtvEntry] {
  let out : Array[WtvEntry] = []
  let n = root.length()
  let mut p = 0
  while out.length() < wtv_dir_entries_cap && p + 48 <= n {
    if !wtv_guid(root, at=p, wtv_guid_dir_entry) {
      break
    }
    let dir_length = cf_le16(root, at=p + 16).to_int64()
    let raw_length = wtv_u64(root, at=p + 24)
    let name_units = cf_le32(root, at=p + 32)
    if dir_length <= 0L || name_units < 0L || name_units > 1048576L {
      break
    }
    let name_bytes = name_units * 2L
    // 名字在 +40，first_sector / depth 紧随名字：一项至少 48 + 名字字节
    if 48L + name_bytes > (n - p).to_int64() {
      break
    }
    let name_at = p + 40
    let nb = name_bytes.to_int()
    let name = match cf_utf16le(root, at=name_at, len=nb) {
      Some(s) => s
      None => break
    }
    let first_sector = cf_le32(root, at=name_at + nb)
    let depth = cf_le32(root, at=name_at + nb + 4)
    if depth > 2L {
      // 更深的 FAT 不支持：记下来但无法打开
      out.push({
        name,
        length: raw_length & 0xFFFFFFFFFFFFL,
        first_sector,
        depth,
        small_sector: false,
      })
      break
    }
    out.push({
      name,
      length: raw_length & 0xFFFFFFFFFFFFL,
      first_sector,
      depth,
      small_sector: raw_length >> 63 != 0L,
    })
    if dir_length < 48L + name_bytes {
      break
    }
    p = p + dir_length.to_int()
  }
  out
}

///|
/// 读一张扇区表（4096 字节，1024 个 u32 LE；0 表示表尾）；返回扇区号列表（上限 wtv_sectors_cap）
async fn wtv_read_fat_table(
  r : &Reader,
  sector : Int64,
  size : Int64,
  budget : ProbeBudget,
) -> Array[Int64] raise ReaderError {
  let out : Array[Int64] = []
  let at = sector << wtv_sector_bits
  if at < 0L || at >= size {
    return out
  }
  let buf = probe_read_window(r, at, 4096, budget)
  let mut p = 0
  while p + 4 <= buf.length() && out.length() < wtv_sectors_cap {
    let v = cf_le32(buf, at=p)
    if v == 0L {
      break
    }
    out.push(v)
    p += 4
  }
  out
}

///|
/// 按 depth 列出内嵌文件的扇区顺序（有界）；扇区超出文件 → 截到文件内
async fn wtv_list_sectors(
  r : &Reader,
  e : WtvEntry,
  size : Int64,
  budget : ProbeBudget,
) -> Array[Int64] raise ReaderError {
  let none : Array[Int64] = []
  if e.first_sector < 0L {
    return none
  }
  match e.depth {
    0L => [e.first_sector]
    1L => wtv_read_fat_table(r, e.first_sector, size, budget)
    2L => {
      let l1 = wtv_read_fat_table(r, e.first_sector, size, budget)
      let out : Array[Int64] = []
      let mut tables = 0
      for s in l1 {
        if tables >= wtv_fat2_tables_cap || out.length() >= wtv_sectors_cap {
          break
        }
        let l2 = wtv_read_fat_table(r, s, size, budget)
        for t in l2 {
          if out.length() >= wtv_sectors_cap {
            break
          }
          out.push(t)
        }
        tables += 1
      }
      out
    }
    _ => none
  }
}

///|
/// 读内嵌文件前 `cap` 字节（按扇区顺序拼；每扇区只读需要的部分；长度按声明裁）
async fn wtv_read_embedded(
  r : &Reader,
  e : WtvEntry,
  cap : Int32,
  size : Int64,
  budget : ProbeBudget,
) -> Bytes raise ReaderError {
  let sectors = wtv_list_sectors(r, e, size, budget)
  let sector_bytes = if e.small_sector {
    1L << wtv_sector_bits
  } else {
    1L << wtv_bigsector_bits
  }
  let want_total = if e.length > 0L && e.length < cap.to_int64() {
    e.length
  } else {
    cap.to_int64()
  }
  let out : Array[Byte] = []
  let mut remaining = want_total
  for s in sectors {
    if remaining <= 0L {
      break
    }
    let base = s << wtv_sector_bits
    if base < 0L || base >= size {
      break
    }
    let in_sector = if e.small_sector { 4096L } else { sector_bytes }
    let take = if remaining < in_sector { remaining } else { in_sector }
    let take_i = probe_clamp(take.to_int(), size - base)
    let got = probe_read_window(r, base, take_i, budget)
    if got.length() == 0 {
      break
    }
    for b in got {
      out.push(b)
    }
    remaining = remaining - got.length().to_int64()
  }
  Bytes::from_array(out)
}

///|
/// 流描述事件解析出的两条轨（只填证实字段）
priv struct WtvStreams {
  mut video : VideoTrack?
  mut audio : AudioTrack?
  /// 走过的 chunk 数
  mut chunks : Int32
  /// 停在首个数据块前（true）还是耗尽 / 坏结构（false）
  mut reached_data : Bool
}

///|
/// 解析 timeline 前段：按 chunk（GUID 16 + len u32 ≥ 32 + sid u32 + 8）走，流描述事件建轨，首个数据块停
fn wtv_parse_timeline(tl : Bytes) -> WtvStreams {
  let result : WtvStreams = {
    video: None,
    audio: None,
    chunks: 0,
    reached_data: false,
  }
  let n = tl.length()
  let mut p = 0
  while result.chunks < wtv_chunks_cap && p + 32 <= n {
    if wtv_guid(tl, at=p, wtv_guid_data) {
      result.reached_data = true
      break
    }
    let len = cf_le32(tl, at=p + 16)
    if len < 32L || len > 2147483647L - 7L {
      break
    }
    if wtv_guid(tl, at=p, wtv_guid_stream_desc) {
      wtv_parse_stream_desc(tl, p + 32, len - 32L, result)
    }
    let step = (len + 7L) & -8L
    if step <= 0L || p.to_int64() + step > n.to_int64() {
      break
    }
    p = p + step.to_int()
    result.chunks += 1
  }
  result
}

///|
/// 流描述事件体：跳 28 → mediatype GUID、subtype GUID、跳 12、formattype GUID、size u32、格式数据
fn wtv_parse_stream_desc(
  tl : Bytes,
  at : Int32,
  body : Int64,
  result : WtvStreams,
) -> Unit {
  let n = tl.length()
  if at.to_int64() + 92L > n.to_int64() || body < 92L {
    return
  }
  let mt = at + 28
  let st = mt + 16
  let ft = st + 16 + 12
  let size = cf_le32(tl, at=ft + 16)
  let data_at = ft + 20
  if size < 0L || data_at.to_int64() + size > n.to_int64() {
    return
  }
  // cpfilters_processed 包装：真实子类型 / 格式类型在数据末尾 32 字节
  let mut subtype_at = st
  let mut format_at = ft
  let mut data_len = size
  if wtv_guid(tl, at=st, wtv_guid_subtype_cpfilters) &&
    wtv_guid(tl, at=ft, wtv_guid_format_cpfilters) {
    if size < 32L {
      return
    }
    subtype_at = data_at + (size - 32L).to_int()
    format_at = subtype_at + 16
    data_len = size - 32L
  }
  let subtype_base = wtv_guid(tl, at=subtype_at + 4, wtv_guid_subtype_base_tail)
  if wtv_guid(tl, at=mt, wtv_guid_mediatype_video) {
    wtv_video_desc(
      tl, data_at, data_len, subtype_at, subtype_base, format_at, result,
    )
  } else if wtv_guid(tl, at=mt, wtv_guid_mediatype_audio) {
    wtv_audio_desc(
      tl, data_at, data_len, subtype_at, subtype_base, format_at, result,
    )
  }
}

///|
/// 视频流：VIDEOINFOHEADER2 / MPEG2_VIDEO 格式 → 跳 72 取 BMP 头（宽 i32、高 i32、位深 u16、压缩 fourcc）
fn wtv_video_desc(
  tl : Bytes,
  data_at : Int32,
  data_len : Int64,
  subtype_at : Int32,
  subtype_base : Bool,
  format_at : Int32,
  result : WtvStreams,
) -> Unit {
  if result.video is Some(_) {
    return
  }
  let has_fmt = wtv_guid(tl, at=format_at, wtv_guid_format_videoinfo2) ||
    wtv_guid(tl, at=format_at, wtv_guid_format_mpeg2_video)
  if !has_fmt || data_len < 112L {
    return
  }
  // BITMAPINFOHEADER：biSize +0、biWidth +4、biHeight +8（可为负）、biPlanes +12、biBitCount +14、biCompression +16
  let bmp = data_at + 72
  let width = cf_le32(tl, at=bmp + 4)
  let height_raw = cf_le32(tl, at=bmp + 8)
  let bits = cf_le16(tl, at=bmp + 14).to_int64()
  let compression = cf_fourcc(tl, at=bmp + 16)
  // 自下而上的位图高度为负（有符号 32 位）
  let height_signed = if height_raw > 0x7FFFFFFFL {
    height_raw - 0x100000000L
  } else {
    height_raw
  }
  let height = if height_signed < 0L { -height_signed } else { height_signed }
  // 压缩标记：子类型是 base GUID 时取子类型前 4 字节，否则 BMP 头里的 fourcc
  let tag = if subtype_base {
    cf_fourcc(tl, at=subtype_at)
  } else {
    compression
  }
  let is_mpeg2_guid = wtv_guid(tl, at=subtype_at, wtv_guid_video_mpeg2)
  let codec = if is_mpeg2_guid {
    Some("mpeg2video")
  } else {
    avi_video_codec("", tag)
  }
  let codec_id = if is_mpeg2_guid { "mpeg2-video-guid" } else { tag }
  // 宽高是 Int32 字段：超出范围按「未读到」记 0（库惯例）；编码名认不出就 None
  result.video = Some({
    ..cf_video(
      id=1,
      codec="",
      codec_id=Some(codec_id),
      // 宽高是 Int32 字段：超出 Int32 按「未读到」记 0（库惯例），不截成假值
      width=wtv_i32_or_unread(width),
      height=wtv_i32_or_unread(height),
      bit_depth=if bits > 0L { cf_i32(bits) } else { None },
    ),
    codec,
  })
}

///|
/// WTV 音频轨的编码名：有效 tag 先过 ASF 的名表（WMA 四种；其余回落 WAV 的 tag 表，MP3 / PCM 等），
/// 再认 WTV 常见的 AC-3（WAVE_FORMAT_DVM_AC3，0x2000——真样片的子类型 base 就是它，ffprobe 报 ac3）。
/// 读不到的 tag 不给，不猜
fn wtv_audio_codec(fmt : WavFmt) -> String? {
  match asf_audio_codec(fmt) {
    Some(c) => Some(c)
    None => if fmt.tag == 0x2000 { Some("ac3") } else { None }
  }
}

///|
/// 音频流：WAVEFORMATEX（tag u16、声道 u16、采样率 u32、字节率 u32、块对齐 u16、位深 u16）；子类型 base 时 tag 取子类型
fn wtv_audio_desc(
  tl : Bytes,
  data_at : Int32,
  data_len : Int64,
  subtype_at : Int32,
  subtype_base : Bool,
  format_at : Int32,
  result : WtvStreams,
) -> Unit {
  if result.audio is Some(_) {
    return
  }
  if !wtv_guid(tl, at=format_at, wtv_guid_format_waveformatex) || data_len < 16L {
    return
  }
  let tag = cf_le16(tl, at=data_at)
  let channels = cf_le16(tl, at=data_at + 2)
  let rate = cf_le32(tl, at=data_at + 4)
  let bytes_per_sec = cf_le32(tl, at=data_at + 8)
  let block_align = cf_le16(tl, at=data_at + 12)
  let bits = cf_le16(tl, at=data_at + 14)
  let effective_tag = if subtype_base {
    cf_le32(tl, at=subtype_at).to_int()
  } else {
    tag
  }
  let fmt : WavFmt = {
    tag: effective_tag,
    channels,
    sample_rate: rate,
    byte_rate: bytes_per_sec,
    block_align,
    bits,
    valid_bits: None,
    guid: None,
    sub_tag: None,
  }
  let bitrate = if bytes_per_sec > 0L &&
    bytes_per_sec <= 9223372036854775807L / 8L {
    Some(bytes_per_sec * 8L)
  } else {
    None
  }
  result.audio = Some({
    ..cf_audio(
      id=2,
      codec="",
      codec_id=Some(wav_hex_pad(effective_tag.to_int64(), width=4)),
      sample_rate=cf_i32(rate),
      channels=cf_i32(channels.to_int64()),
      bit_depth=if bits > 0 { Some(bits) } else { None },
      bitrate~,
    ),
    codec: wtv_audio_codec(fmt),
  })
}

///|
/// 属性：metadata_guid 条目（GUID 16 + type u32 + length u32 + 键 UTF-16LE 到 NUL + 值）；只认字符串 / bool / u32 / u16 / u64
fn wtv_parse_attrib(buf : Bytes) -> (Array[Tag], Int64?) {
  let tags : Array[Tag] = []
  let mut created = None
  let n = buf.length()
  let mut p = 0
  let mut entries = 0
  while entries < wtv_attrib_entries_cap && p + 24 <= n {
    if !wtv_guid(buf, at=p, wtv_guid_metadata) {
      break
    }
    let typ = cf_le32(buf, at=p + 16)
    let length = cf_le32(buf, at=p + 20)
    if length <= 0L {
      break
    }
    // 键：UTF-16LE 到 NUL（码元 0），上限 1024 码元
    let key_at = p + 24
    let mut units = 0
    let mut key_end = -1
    while units < 1024 && key_at + (units + 1) * 2 <= n {
      if cf_le16(buf, at=key_at + units * 2) == 0 {
        key_end = units
        break
      }
      units += 1
    }
    if key_end < 0 {
      break
    }
    let key = match cf_utf16le(buf, at=key_at, len=key_end * 2) {
      Some(k) => k
      None => break
    }
    let value_at = key_at + (key_end + 1) * 2
    if value_at.to_int64() + length > n.to_int64() {
      break
    }
    match wtv_tag_value(key, typ, length, buf, value_at) {
      Some(tag) => tags.push(tag)
      None => ()
    }
    if key == "WM/EncodingTime" && typ == 4L && length == 8L {
      let ft = wtv_u64(buf, at=value_at)
      // FILETIME：1601-01-01 起的 100 ns 数 → Unix 秒
      if ft > 0L && ft <= 9223372036854775807L / 1L {
        let secs = ft / wtv_time_base - 11644473600L
        if secs > 0L {
          created = Some(secs)
        }
      }
    }
    let step = 24L + ((key_end + 1) * 2).to_int64() + length
    if step <= 0L || p.to_int64() + step > n.to_int64() {
      break
    }
    p = p + step.to_int()
    entries += 1
  }
  (tags, created)
}

///|
/// 键名归一（解码器实现的元数据转换表子集：WM/ 前缀 → 库惯例小写键）
fn wtv_tag_key(key : String) -> String? {
  match key {
    "WM/Title" => Some("title")
    "WM/SubTitle" => Some("subtitle")
    "WM/Author" => Some("artist")
    "WM/AlbumArtist" => Some("album_artist")
    "WM/Genre" => Some("genre")
    "WM/Year" => Some("date")
    "WM/Description" => Some("comment")
    "WM/WMRVBitrate" => None // double，本批不解（不猜）
    "WM/MediaThumbType" => None
    _ => Some(key)
  }
}

///|
fn wtv_tag_value(
  key : String,
  typ : Int64,
  length : Int64,
  buf : Bytes,
  at : Int32,
) -> Tag? {
  let k = match wtv_tag_key(key) {
    Some(k) => k
    None => return None
  }
  let v = match typ {
    0L if length == 4L => cf_le32(buf, at~).to_string()
    1L =>
      match cf_utf16le(buf, at~, len=length.to_int()) {
        Some(s) => s
        None => return None
      }
    3L if length == 4L => if cf_le32(buf, at~) != 0L { "true" } else { "false" }
    4L if length == 8L => wtv_u64(buf, at~).to_string()
    5L if length == 2L => cf_le16(buf, at~).to_string()
    _ => return None
  }
  if v is "" {
    None
  } else {
    Some({ key: k, value: v, })
  }
}

///|
/// 时间索引（16 字节一条：timestamp u64、frame u64；时间基 100 ns）：(时长 = 末条 − 首条, 首条时间戳, 条数)。
/// 不足两条分不出起止；末条早于首条是坏数据：时长 None。首条时间戳与条数是事实，照记。
fn wtv_parse_time_index(buf : Bytes) -> (Duration?, Int64, Int32) {
  let n = buf.length()
  let mut p = 0
  let mut first = -1L
  let mut last = -1L
  let mut count = 0
  while p + 16 <= n {
    let ts = wtv_u64(buf, at=p)
    if ts < 0L {
      break
    }
    if count == 0 {
      first = ts
    }
    last = ts
    count += 1
    p += 16
  }
  if count < 2 || last < first {
    return (None, first, count)
  }
  (cf_dur(last - first, timescale=wtv_time_base), first, count)
}

///|
/// 目录里按名找内嵌文件
fn wtv_find(entries : Array[WtvEntry], name : String) -> WtvEntry? {
  for e in entries {
    if e.name == name {
      return Some(e)
    }
  }
  None
}

///|
async fn wtv_make_report(
  r : &Reader,
  head : Bytes,
  size : Int64,
  budget : ProbeBudget,
) -> Report raise ReaderError {
  if head.length() < 0x3C {
    return cf_empty_report(container=Wtv, file_size=size)
  }
  let root_size = cf_le32(head, at=0x30)
  let root_sector = cf_le32(head, at=0x38)
  if root_size < 1L || root_size > 4096L || root_sector < 0L {
    return cf_empty_report(container=Wtv, file_size=size)
  }
  let tags : Array[Tag] = []
  tags.push({ key: "wtv.root_sector", value: root_sector.to_string(), })
  tags.push({ key: "wtv.root_size", value: root_size.to_string(), })
  let root_at = root_sector << wtv_sector_bits
  if root_at < 0L || root_at + root_size > size {
    // 头里的扇区号 / 大小是证实的，但目录不在文件内：只报这两项
    return Report::{
      ..cf_empty_report(container=Wtv, file_size=size),
      tags,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
    }
  }
  let root = probe_read_window(r, root_at, root_size.to_int(), budget)
  if root.length() < 48 {
    return Report::{
      ..cf_empty_report(container=Wtv, file_size=size),
      tags,
      header_size: None,
      data_size: None,
      footer_size: None,
      stream_size: None,
    }
  }
  let entries = wtv_parse_root(root)
  tags.push({ key: "wtv.embedded_files", value: entries.length().to_string(), })
  // 1) 流描述
  let tracks : Array[Track] = []
  let timeline = wtv_find(entries, "timeline")
  match timeline {
    Some(e) => {
      let tl = wtv_read_embedded(r, e, wtv_timeline_cap, size, budget)
      let streams = wtv_parse_timeline(tl)
      tags.push({ key: "wtv.timeline_fat_depth", value: e.depth.to_string(), })
      tags.push({
        key: "wtv.timeline_chunks",
        value: streams.chunks.to_string(),
      })
      tags.push({
        key: "wtv.timeline_reached_data",
        value: if streams.reached_data {
          "true"
        } else {
          "false"
        },
      })
      match streams.video {
        Some(v) => tracks.push(Video(v))
        None => ()
      }
      match streams.audio {
        Some(a) => tracks.push(Audio(a))
        None => ()
      }
    }
    None => ()
  }
  // 2) 属性
  let mut created = None
  match wtv_find(entries, "table.0.entries.legacy_attrib") {
    Some(e) => {
      let ab = wtv_read_embedded(r, e, wtv_attrib_cap, size, budget)
      let (attrib, c) = wtv_parse_attrib(ab)
      for t in attrib {
        tags.push(t)
      }
      created = c
    }
    None => ()
  }
  // 3) 时间索引
  let mut duration = None
  match wtv_find(entries, "table.0.entries.time") {
    Some(e) => {
      let tb = wtv_read_embedded(r, e, wtv_time_index_cap, size, budget)
      let (d, first_ts, count) = wtv_parse_time_index(tb)
      duration = d
      tags.push({ key: "wtv.time_index_entries", value: count.to_string(), })
      if first_ts >= 0L {
        // 首条时间戳（100 ns）：时长口径是「末条 − 首条」，首条本身也记下来
        tags.push({ key: "wtv.time_index_first", value: first_ts.to_string(), })
      }
    }
    None => ()
  }
  // 码率 = 文件 × 8 ÷ 秒（先比后乘）
  let mut bitrate : Int64? = None
  match duration {
    Some(d) =>
      match d.seconds() {
        Some(sec) =>
          if sec.num > 0L && size <= 9223372036854775807L / 8L / sec.num {
            bitrate = Some(size * 8L * sec.den / sec.num)
          }
        None => ()
      }
    None => ()
  }
  let base = cf_empty_report(container=Wtv, file_size=size, tags~)
  Report::{
    ..base,
    duration,
    bitrate,
    tracks,
    created,
    header_size: None,
    data_size: None,
    footer_size: None,
    stream_size: None,
  }
}
