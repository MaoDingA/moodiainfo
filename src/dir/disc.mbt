///|
// disc.mbt — 光盘元数据文件的确定性头部解析（只读字节、同步纯函数）。
//   BDMV：index.bdmv（`INDX` + 版本）、*.mpls（`MPLS` + 版本）、*.clpi（`HDMV` + 版本）；
//   头 8 字节 = 4 字节类型指示 + 4 位 ASCII 版本（`0100` / `0200` / `0300`）。其后只读规范定死的字段：
//     INDX：AppInfoBDMV 的 length（u32 @8）恰为 32 时 Indexes 的 length（u32 @16）才可定位，否则留空；
//     MPLS：PlayList 的 length（u32 @8）与 PlayItem 数（u16 @14）；PlayListMark 段起点 = 8 + PlayList length，
//           其 length（u32）/ 保留（u16）/ 标记数（u16）只在整段都在文件里时读；
//     CLPI：ClipInfo 的 length（u32 @8）。
//   DVD-Video：VIDEO_TS.IFO / VTS_XX_0.IFO：魔数 `DVDVIDEO-VMG` / `DVDVIDEO-VTS`（12 字节）、版本（BCD u8 ×2 @0x20）、
//     VMG 的标题集数（u16 BE @0x3E；只在长度 ≥ 0x40 时读）。
//   坏魔数 / 版本非 4 位 ASCII 数字 / 截断 → None；字段越界 → 该字段 None。

///|
#derive(Debug, Eq)
pub(all) struct BdmvHeader {
  /// `INDX` / `MPLS` / `CLPI`
  format : String
  /// `0100` / `0200` / `0300`
  version : String
  /// INDX：AppInfoBDMV length；MPLS：PlayList length；CLPI：ClipInfo length（都在 @8）
  section_length : Int64?
  /// INDX 专用：Indexes length（只在 AppInfoBDMV length 恰为 32 时可定位）
  indexes_length : Int64?
  /// MPLS 专用：PlayItem 数（u16 @14）
  play_item_count : Int32?
  /// MPLS 专用：PlayListMark 数（段起点受检）
  mark_count : Int32?
}

///|
/// 解析 BDMV 元数据文件头（index.bdmv / *.mpls / *.clpi 共用；按魔数分派）
pub fn parse_bdmv_header(bytes : Bytes) -> BdmvHeader? {
  if bytes.length() < 12 {
    return None
  }
  let format = match disc_fourcc(bytes, 0) {
    "INDX" => "INDX"
    "MPLS" => "MPLS"
    "HDMV" => "CLPI"
    _ => return None
  }
  let version = disc_version(bytes, 4)
  if version.length() != 4 {
    return None
  }
  let section_length = disc_u32(bytes, 8)
  match format {
    "INDX" =>
      Some(BdmvHeader::{
        format,
        version,
        section_length,
        // AppInfoBDMV 规范定长 32 位 length 字段值 32 → 体 4 字节 → Indexes() 在 @16
        indexes_length: if section_length == Some(32L) {
          disc_u32(bytes, 16)
        } else {
          None
        },
        play_item_count: None,
        mark_count: None,
      })
    "MPLS" =>
      Some(BdmvHeader::{
        format,
        version,
        section_length,
        indexes_length: None,
        play_item_count: disc_u16(bytes, 14),
        mark_count: disc_mpls_marks(bytes, section_length),
      })
    _ =>
      Some(BdmvHeader::{
        format,
        version,
        section_length,
        indexes_length: None,
        play_item_count: None,
        mark_count: None,
      })
  }
}

///|
/// PlayListMark 段：起点 = 8 + PlayList length；length u32、保留 u16、标记数 u16 → 整段 8 字节都在文件里才读标记数
fn disc_mpls_marks(bytes : Bytes, playlist_length : Int64?) -> Int32? {
  let pl = match playlist_length {
    None => return None
    Some(v) => v
  }
  // PlayList 段至少 10 字节（保留 2 + PlayItem 数 2 + SubPath 条目 6）
  if pl < 10L {
    return None
  }
  let start = 8L + pl
  if start > bytes.length().to_int64() || start + 8L > bytes.length().to_int64() {
    return None
  }
  disc_u16(bytes, (start + 6L).to_int())
}

///|
/// n 字节可打印 ASCII → String（任一字节越界 → 空串；按严格 UTF-8 解码，非 ASCII 字节在此已被拒）
fn disc_ascii(bytes : Bytes, at : Int32, n : Int32) -> String {
  if at < 0 || at + n > bytes.length() {
    return ""
  }
  let stop = at + n
  for i in at..<stop {
    let b = bytes[i].to_int()
    if b < 0x20 || b > 0x7E {
      return ""
    }
  }
  @utf8.decode(bytes[at:stop], ignore_bom=false) catch {
    _ => ""
  }
}

///|
/// 4 字节 ASCII 类型指示
fn disc_fourcc(bytes : Bytes, at : Int32) -> String {
  disc_ascii(bytes, at, 4)
}

///|
/// 4 位 ASCII 十进制版本；任一位非数字 → 空串
fn disc_version(bytes : Bytes, at : Int32) -> String {
  if at < 0 || at + 4 > bytes.length() {
    return ""
  }
  let stop = at + 4
  for i in at..<stop {
    let b = bytes[i].to_int()
    if b < 0x30 || b > 0x39 {
      return ""
    }
  }
  @utf8.decode(bytes[at:stop], ignore_bom=false) catch {
    _ => ""
  }
}

///|
/// 大端 u32 → Int64（越界 → None）
fn disc_u32(bytes : Bytes, at : Int32) -> Int64? {
  if at < 0 || at + 4 > bytes.length() {
    return None
  }
  Some(
    (bytes[at].to_int64() << 24) |
    (bytes[at + 1].to_int64() << 16) |
    (bytes[at + 2].to_int64() << 8) |
    bytes[at + 3].to_int64(),
  )
}

///|
/// 大端 u16 → Int32（越界 → None）
fn disc_u16(bytes : Bytes, at : Int32) -> Int32? {
  if at < 0 || at + 2 > bytes.length() {
    return None
  }
  Some((bytes[at].to_int() << 8) | bytes[at + 1].to_int())
}

///|
#derive(Debug, Eq)
pub(all) struct DvdIfoHeader {
  /// `VMG`（VIDEO_TS.IFO）/ `VTS`（VTS_XX_0.IFO）
  format : String
  /// 版本号，BCD 两字节写成 `主.次`（如 `1.0`、`1.1`）
  version : String?
  /// VMG 专用：标题集数（u16 @0x3E；VTS 没有这个字段）
  title_set_count : Int32?
}

///|
/// 解析 DVD-Video 的 IFO 头（VIDEO_TS.IFO / VTS_XX_0.IFO）：魔数 12 字节、版本 @0x20、VMG 标题集数 @0x3E（长度 ≥ 0x40）
pub fn parse_dvd_ifo_header(bytes : Bytes) -> DvdIfoHeader? {
  if bytes.length() < 12 {
    return None
  }
  let magic = disc_ascii(bytes, 0, 12)
  let format = if magic == "DVDVIDEO-VMG" {
    "VMG"
  } else if magic == "DVDVIDEO-VTS" {
    "VTS"
  } else {
    return None
  }
  Some(DvdIfoHeader::{
    format,
    version: disc_bcd_version(bytes, 0x20),
    title_set_count: if format == "VMG" {
      disc_u16(bytes, 0x3E)
    } else {
      None
    },
  })
}

///|
/// BCD 版本：两个字节各两位 BCD → `主.次`；任一 nibble > 9 → None
fn disc_bcd_version(bytes : Bytes, at : Int32) -> String? {
  if at < 0 || at + 2 > bytes.length() {
    return None
  }
  let hi = bytes[at].to_int()
  let lo = bytes[at + 1].to_int()
  let h1 = hi >> 4
  let h2 = hi & 0x0F
  let l1 = lo >> 4
  let l2 = lo & 0x0F
  if h1 > 9 || h2 > 9 || l1 > 9 || l2 > 9 {
    return None
  }
  Some((h1 * 10 + h2).to_string() + "." + (l1 * 10 + l2).to_string())
}
