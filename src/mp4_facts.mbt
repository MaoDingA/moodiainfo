// mp4_facts.mbt — ISO BMFF 的容器级布局 / 日期事实与视觉条目的编码档位（1.0）。
//
// 这里只放三类从文件里直接读到的事实，不做任何推断：
//   ① mvhd / tkhd 的 creation_time / modification_time（1904 纪元秒 → Unix 秒；原值 0 视为未写）；
//   ② moov 与首个 mdat 的先后（流式布局）、ftyp 主品牌的规范名（容器 profile）；
//   ③ 视频轨的 profile / level / tier：AVC / HEVC / AV1 从配置盒已解析的原值换规范名，
//      ProRes 从条目标识、DNxHD 从首样本的 VC-3 图像头（压缩 ID）换；ProRes / DNxHD 的扫描方式只从 fiel 盒
//      或 VC-3 图像头的隔行标志取。AVC / HEVC 轨的扫描类型口径不变（仍只借 avcC / hvcC 的 SPS）。

///|
/// 1904-01-01T00:00:00Z 与 1970-01-01T00:00:00Z 相差的秒数（ISO BMFF 的时间原点换算到 Unix）。
let iso_1904_offset : Int64 = 2082844800L

///|
/// mvhd / tkhd 的时间原值（1904 纪元秒）换 Unix 秒：原值 0 是「没写」（ISO BMFF 的缺省值），负数是 8 字节
/// 读溢出（放不进 Int64），都不给；换算后早于 1970 的值按负 Unix 秒原样给（Int64 可表示）。
fn iso_1904_to_unix(raw : Int64) -> Int64? {
  if raw <= 0L {
    None
  } else {
    Some(raw - iso_1904_offset)
  }
}

///|
/// 解析 moov 顶层的 mvhd：creation_time / modification_time 原值（1904 纪元秒；-1 = 没读到 / 体不足）。
/// v0 两个字段各 4 字节在 bs+4 / bs+8；v1 各 8 字节在 bs+4 / bs+12。整个字段落在 mvhd 体内才读，不借邻盒字节。
fn iso_parse_mvhd_dates(
  data : Bytes,
  start : Int32,
  end : Int32,
) -> (Int64, Int64) {
  let mut pos = start
  while pos + 8 <= end {
    match iso_box_range(data, pos) {
      None => break
      Some((bs, be0)) => {
        let typ = iso_fourcc(data, pos + 4)
        let be = if be0 > end { end } else { be0 }
        if typ == "mvhd" {
          let ver = iso_byte(data, bs)
          if ver == 1 {
            let c = if bs + 12 <= be { iso_uint(data, bs + 4, 8) } else { -1L }
            let m = if bs + 20 <= be { iso_uint(data, bs + 12, 8) } else { -1L }
            return (c, m)
          } else {
            let c = if bs + 8 <= be { iso_uint(data, bs + 4, 4) } else { -1L }
            let m = if bs + 12 <= be { iso_uint(data, bs + 8, 4) } else { -1L }
            return (c, m)
          }
        }
        pos = be
      }
    }
  }
  (-1L, -1L)
}

///|
/// 流式布局：moov 与首个 mdat 的起始偏移（文件绝对坐标；-1 = 没见到）都有时，moov 在前 → Some(true)，
/// 在后 → Some(false)；任一没有（空文件 / 截断到只剩 ftyp / 没 mdat 的纯索引）→ None。
fn iso_streamable(moov_start : Int64, mdat_start : Int64) -> Bool? {
  if moov_start < 0L || mdat_start < 0L {
    None
  } else if moov_start < mdat_start {
    Some(true)
  } else {
    Some(false)
  }
}

///|
/// ftyp 主品牌的规范名（容器 profile）：`isom` / `iso2` / `iso4` / `iso5` / `iso6` / `iso8` / `iso9` 都是
/// ISO Base Media File Format 系列 → `Base Media`；`M4A ` / `M4B ` / `M4P ` 是 Apple 的音频品牌 → `M4A`；
/// `M4V ` → `M4V`；`3gp*` → `3GP`；`avif` / `avis` → `AVIF`。没有品牌或认不出 → None（`qt  ` 的 QuickTime
/// 已由容器 label 表达，不重复给）。
fn iso_brand_profile(brands : Array[String]) -> String? {
  if brands.is_empty() {
    return None
  }
  let b = brands[0]
  if b == "isom" ||
    b == "iso2" ||
    b == "iso4" ||
    b == "iso5" ||
    b == "iso6" ||
    b == "iso8" ||
    b == "iso9" {
    Some("Base Media")
  } else if b == "M4A " || b == "M4B " || b == "M4P " {
    Some("M4A")
  } else if b == "M4V " {
    Some("M4V")
  } else if b == "avif" || b == "avis" {
    Some("AVIF")
  } else if b.has_prefix("3gp") {
    Some("3GP")
  } else {
    None
  }
}

///|
/// ProRes 的档位规范名（Apple ProRes 白皮书）：apco 422 Proxy、apcs 422 LT、apcn 422、apch 422 HQ、ap4h 4444、ap4x 4444 XQ。
fn prores_profile_name(fourcc : String) -> String? {
  match fourcc {
    "apco" => Some("422 Proxy")
    "apcs" => Some("422 LT")
    "apcn" => Some("422")
    "apch" => Some("422 HQ")
    "ap4h" => Some("4444")
    "ap4x" => Some("4444 XQ")
    _ => None
  }
}

///|
/// ProRes 的色度采样：4444 系（ap4h / ap4x）是 4:4:4，422 系是 4:2:2（Apple ProRes 白皮书：全部为 4:2:2 或 4:4:4，位深 12）。
fn prores_chroma(fourcc : String) -> ChromaFormat? {
  match fourcc {
    "ap4h" | "ap4x" => Some(Yuv444)
    "apco" | "apcs" | "apcn" | "apch" => Some(Yuv422)
    _ => None
  }
}

///|
/// ProRes 的位深：Apple Pro 白皮书规定全部 ProRes 编解码为 12 位 / 分量。
fn prores_bit_depth(fourcc : String) -> Int32? {
  match fourcc {
    "apco" | "apcs" | "apcn" | "apch" | "ap4h" | "ap4x" => Some(12)
    _ => None
  }
}

///|
/// DNxHD 的 (档位, 级别) 规范名，按 VC-3 压缩 ID（SMPTE ST 2019-1 Annex A 的压缩 ID 表；
/// 1235–1253 是 DNxHD 系列 → `HD`，1270–1274 是 DNxHR 系列 → `RI`）。级别是表里的 HQX / HQ / SQ / LB / 444；
/// 表里没有的压缩 ID → (None, None)。
fn dnxhd_profile_level(cid : Int32) -> (String?, String?) {
  match cid {
    1235 => (Some("HD"), Some("HQX"))
    1236 => (Some("HD"), Some("HQX"))
    1237 => (Some("HD"), Some("SQ"))
    1238 => (Some("HD"), Some("HQ"))
    1239 => (Some("HD"), Some("LB"))
    1240 => (Some("HD"), Some("LB"))
    1241 => (Some("HD"), Some("HQX"))
    1242 => (Some("HD"), Some("SQ"))
    1243 => (Some("HD"), Some("HQ"))
    1250 => (Some("HD"), Some("HQX"))
    1251 => (Some("HD"), Some("HQ"))
    1252 => (Some("HD"), Some("SQ"))
    1253 => (Some("HD"), Some("LB"))
    1270 => (Some("RI"), Some("444"))
    1271 => (Some("RI"), Some("HQX"))
    1272 => (Some("RI"), Some("HQ"))
    1273 => (Some("RI"), Some("SQ"))
    1274 => (Some("RI"), Some("LB"))
    _ => (None, None)
  }
}

///|
/// DNxHD 首样本要读的 VC-3 图像头长度：压缩 ID 在 +0x28（4 字节），色度 / 444 标志在 +0x2C，读到 64 字节为界。
let iso_dnxhd_header_len : Int32 = 64

///|
/// DNxHD 首样本门控（除 mdat 载荷核验外）：视觉条目是 AVdn、首条目确实被首样本使用（stsc 可信且描述索引指向第 1 条、
/// 不混用）、stsz 可信且首样本 ≥ 64 字节、偏移非 0 且无偏移表冲突。真正读取由外层在 mdat 区间收齐后按需做。
fn iso_dnxhd_gates_ok(info : MdiaInfo) -> Bool {
  info.codec_id == "AVdn" &&
  info.handler == "vide" &&
  !info.stsz_bad &&
  !info.stsc_broken &&
  !info.stsc_desc_mixed &&
  info.stsc_desc == 1 &&
  info.first_sample_size >= iso_dnxhd_header_len &&
  !info.off_conflict &&
  info.chunk0 > 0
}

///|
/// DNxHD 首样本可读：门控全满足且 64 字节完整落在某个 mdat 载荷内。
fn iso_dnxhd_readable(t : TrakInfo, mdats : Array[(Int64, Int64)]) -> Bool {
  iso_dnxhd_gates_ok(t.info) &&
  iso_in_mdat_payload(t.info.chunk0, iso_dnxhd_header_len.to_int64(), mdats)
}

///|
/// 解析 DNxHD 首样本的 VC-3 图像头（SMPTE ST 2019-1 §7 图像头）：前缀 `00 00 02 80`、字节 4 是版本（01 标准 /
/// 02 444 / 03 DNxHR），字节 5 的 bit 1 是隔行标志，+0x21 高 3 位是位深指示（1 = 8 / 2 = 10 / 3 = 12 位），
/// +0x28 是压缩 ID，+0x2C 的 bit 6 是 4:4:4。前缀不对 / 不足 64 字节 → 什么都不写。
fn iso_dnxhd_read_header(info : MdiaInfo, sample : Bytes) -> Unit {
  if sample.length() < iso_dnxhd_header_len {
    return
  }
  if sample[0] != b'\x00' ||
    sample[1] != b'\x00' ||
    sample[2] != b'\x02' ||
    sample[3] != b'\x80' ||
    (sample[4] != b'\x01' && sample[4] != b'\x02' && sample[4] != b'\x03') {
    return
  }
  let cid = iso_uint(sample, 0x28, 4)
  if cid < 0 || cid > 2147483647 {
    return
  }
  info.dnxhd_cid = cid.to_int()
  info.dnxhd_depth_code = sample[0x21].to_int() >> 5
  info.dnxhd_interlaced = Some((sample[5].to_int() & 2) != 0)
  info.dnxhd_444 = ((sample[0x2C].to_int() >> 6) & 1) == 1
}

///|
/// DNxHD 的位深：VC-3 图像头的位深指示（1 = 8 / 2 = 10 / 3 = 12）；其它指示值不猜。
fn dnxhd_bit_depth(code : Int32) -> Int32? {
  match code {
    1 => Some(8)
    2 => Some(10)
    3 => Some(12)
    _ => None
  }
}

///|
/// 视频轨的编码档位 (profile, level, tier)：只在条目类型与配置盒匹配、stsd 可信、无冲突时按编码换名；
/// AVC（avc1 / avc3）用 SPS 的 profile_idc / constraint 标志 / level_idc，HEVC（hvc1 / hev1）用
/// general_profile_idc / general_level_idc / general_tier_flag，AV1（av01）用 av1C 固定头的 seq_profile / seq_level_idx_0；
/// ProRes 用条目标识；DNxHD 用首样本图像头的压缩 ID。认不出 → None。
fn iso_video_grade(
  info : MdiaInfo,
  desc_ok : Bool,
) -> (String?, String?, String?) {
  let codec = info.codec_id
  if codec == "avc1" ||
    codec == "avc3" ||
    codec == "hvc1" ||
    codec == "hev1" ||
    codec == "av01" {
    if !desc_ok || !iso_stsd_trusted(info) || info.vc_conflict || !info.vc_seen {
      return (None, None, None)
    }
    if codec == "avc1" || codec == "avc3" {
      if info.vc_profile < 0 || info.vc_level < 0 {
        return (None, None, None)
      }
      let names = (
        avc_profile_name(info.vc_profile, info.vc_constraints),
        avc_level_name(info.vc_level, info.vc_constraints),
        None,
      )
      return names
    }
    if codec == "hvc1" || codec == "hev1" {
      if info.vc_profile < 0 || info.vc_level < 0 {
        return (None, None, None)
      }
      let names = (
        hevc_profile_name(info.vc_profile, info.vc_compat_rext),
        hevc_level_name(info.vc_level),
        if info.vc_tier >= 0 {
          Some(hevc_tier_name(info.vc_tier == 1))
        } else {
          None
        },
      )
      return names
    }
    // av01：seq_profile 0 Main / 1 High / 2 Professional；seq_level_idx → 级别名；seq_tier 只在 level > 7 时有意义
    if info.vc_profile < 0 || info.vc_level < 0 {
      return (None, None, None)
    }
    let names = (
      match info.vc_profile {
        0 => Some("Main")
        1 => Some("High")
        2 => Some("Professional")
        _ => None
      },
      av1_level_name(info.vc_level),
      if info.vc_level > 7 && info.vc_tier >= 0 {
        Some(if info.vc_tier == 1 { "High" } else { "Main" })
      } else {
        None
      },
    )
    return names
  }
  if codec == "AVdn" && info.dnxhd_cid >= 0 {
    let (p, l) = dnxhd_profile_level(info.dnxhd_cid)
    return (p, l, None)
  }
  (prores_profile_name(codec), None, None)
}

///|
/// AV1 的级别规范名（AV1 规范 §5.5.1）：seq_level_idx 0..23 的主级 = idx ÷ 4 + 2，次级 = idx mod 4；
/// 次级只有 0 和 1 有定义（2 / 3 保留），idx ≥ 24 的保留值不猜 → None。
fn av1_level_name(level_idx : Int32) -> String? {
  if level_idx < 0 || level_idx > 23 {
    return None
  }
  let major = level_idx / 4 + 2
  let minor = level_idx % 4
  if minor > 1 {
    None
  } else {
    Some("\{major}.\{minor}")
  }
}

///|
/// 没有配置盒可借的编码（ProRes / DNxHD 等）的扫描方式：DNxHD 用 VC-3 图像头的隔行标志；
/// 其余用视觉条目里 fiel 盒的 field_count（1 逐行 / 2 隔行）。都没有 → None。
/// AVC / HEVC 轨不走这里（它们的扫描类型仍只借 SPS 的 frame_mbs_only_flag，见 iso_make_track）。
fn iso_vc_interlaced_fiel(info : MdiaInfo, desc_ok : Bool) -> Bool? {
  if !desc_ok || !iso_stsd_trusted(info) {
    return None
  }
  if info.codec_id == "AVdn" {
    return info.dnxhd_interlaced
  }
  // 有 SPS 可借的编码不走 fiel（它们的扫描类型只借 SPS 的 frame_mbs_only_flag，见 iso_make_track）
  if info.codec_id == "avc1" ||
    info.codec_id == "avc3" ||
    info.codec_id == "hvc1" ||
    info.codec_id == "hev1" ||
    info.codec_id == "av01" {
    return None
  }
  match info.fiel_fields {
    1 => Some(false)
    2 => Some(true)
    _ => None
  }
}

///|
/// ProRes 的色度与位深只在条目标识是 ProRes 且 stsd 可信时给（ProRes 没有配置盒，色度 / 位深由编码本身决定）。
fn iso_prores_facts(info : MdiaInfo, desc_ok : Bool) -> (ChromaFormat?, Int32?) {
  if !desc_ok || !iso_stsd_trusted(info) {
    return (None, None)
  }
  (prores_chroma(info.codec_id), prores_bit_depth(info.codec_id))
}

///|
/// DNxHD 的色度与位深：VC-3 图像头读了才有（4:4:4 标志 → 4:4:4，否则 4:2:2；位深按指示值）。
fn iso_dnxhd_facts(info : MdiaInfo, desc_ok : Bool) -> (ChromaFormat?, Int32?) {
  if !desc_ok || !iso_stsd_trusted(info) || info.dnxhd_cid < 0 {
    return (None, None)
  }
  (
    if info.dnxhd_444 {
      Some(Yuv444)
    } else {
      Some(Yuv422)
    },
    dnxhd_bit_depth(info.dnxhd_depth_code),
  )
}

///|
/// QuickTime 旧式语言码（Macintosh 语言 ID 表，ISO/IEC 14496-12 之前 QuickTime 文件的 mdhd 用它）：0 = eng、1 = fre …
/// 95–127 保留为空；表长 152，越界 / 空项 → und。
let iso_apple_languages : Array[String] = [
  "eng", "fre", "ger", "ita", "dut", "swe", "spa", "dan", "por", "nor", "heb", "jpn",
  "ara", "fin", "gre", "ice", "mlt", "tur", "hrv", "chi", "urd", "hin", "tha", "kor",
  "lit", "pol", "hun", "est", "lav", "smi", "fao", "per", "rus", "chi", "dut", "gle",
  "alb", "rum", "cze", "slo", "slv", "yid", "srp", "mac", "bul", "ukr", "bel", "uzb",
  "kaz", "aze", "aze", "arm", "geo", "rum", "kir", "tgk", "tuk", "mon", "mon", "pus",
  "kur", "kas", "snd", "tib", "nep", "san", "mar", "ben", "asm", "guj", "pan", "ori",
  "mal", "kan", "tam", "tel", "sin", "bur", "khm", "lao", "vie", "ind", "tgl", "may",
  "may", "amh", "tir", "orm", "som", "swa", "kin", "run", "nya", "mlg", "epo", "",
  "", "", "", "", "", "", "", "", "", "", "", "", "", "", "", "", "", "", "", "",
  "", "", "", "", "", "", "", "", "", "wel", "baq", "cat", "lat", "que", "grn", "aym",
  "tat", "uig", "dzo", "jav", "sun", "glg", "afr", "bre", "iku", "gla", "glv", "gle",
  "ton", "grc", "kal", "aze", "nno",
]

///|
/// QuickTime 旧式语言码 → ISO 639-2/T；越界或表项为空 → und。
fn iso_apple_language(code : Int32) -> String {
  if code < 0 || code >= iso_apple_languages.length() {
    "und"
  } else {
    match iso_apple_languages[code] {
      "" => "und"
      s => s
    }
  }
}
