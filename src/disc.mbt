///|
// BDMV（Blu-ray）与 DVD-Video（VIDEO_TS）的入口文件与目录识别。
// 只判断结构与格式：不读视音频内容、不解码、不推时长 / 轨道。字节依据见 MediaInfoLib 源码：
//   · BDMV：File_Bdmv.cpp L55–58（type_indicator INDX/MOBJ/MPLS/CLPI=HDMV）、L541–560（version 高 2 字节 ASCII "01"/"02"/"03"）、
//     L556–572（Types[0x28]=0 预置第 0 对象；@8 起 8×B4 为第 1–8 对象地址；读 B4 length 后 End=offset+length → 对象尾 = p+4+length；
//     间隙允许 Skip_XX）、L591–605（INDX 第 0 = AppInfoBDMV、MOBJ 第 0 = MovieObjects）、L468（目录名 BDMV 大小写不敏感）。
//   · DVD-Video：File_Dvdv.cpp L417–437（首 8 字节 "DVDVIDEO"、随后 4 字节 "-VMG"/"-VTS"，2048 扇区）、L464–492（VMG 首扇区从 @12
//     逐字段：LastSector @12 = 集合末扇区（含 BUP）、IFO_LastSector @28、Version @32、…、Menu @192、TT_SRPT @196、PGCI_UT @200、
//     PTL_MAIT @204、VTS_ATRT @208、TXTDT_MG @212、C_ADT @216、VOBU_ADMAP @220）、File_Dvdv.h L121–122（VMG=0x2D564D47、VTS=0x2D565453）。
//   · DVD-VR：依据不可达，本单不做（20_sources §四）。
// 目录识别：输入由调用方提供候选（相对路径 + 有界头 + 真实长度），纯函数，不遍历本机目录。
// 读满才访问字段：byte_at 越界返回 −1，不得当非零值用；多字节字段先核头窗覆盖再读，宽值用 Int64 防回绕。

///|
/// 单个候选文件：`path` 为目录内相对路径（`/` 分隔，调用方已归一化），`head` 为有界文件头（≤ 4096），`size` 为真实长度。
/// `is_link` 由调用方标记（符号链接 → 整体拒）。
pub(all) struct DiscCandidate {
  path : String
  head : Bytes
  size : Int64
  is_link : Bool
}

///|
/// 盘的种类（目录识别结论）。单文件识别走 `Container::Bdmv` / `Container::DvdVideo`。
#derive(Eq, Debug)
pub(all) enum DiscKind {
  /// 没认出 / 候选不合规
  Unknown
  /// Blu-ray：BDMV/index.bdmv 合法（+ 可选 MOBJ / MPLS / CLPI）
  Bdmv
  /// DVD-Video：VIDEO_TS/VIDEO_TS.IFO 合法（VMG；+ 可选 VTS IFO）
  DvdVideo
}

///|
/// 给人看的盘名
///
/// ```mbt check
/// test {
///   inspect(@moodiainfo.DiscKind::Unknown.label(), content="Unknown")
///   inspect(@moodiainfo.DiscKind::Bdmv.label(), content="Blu-ray")
///   inspect(@moodiainfo.DiscKind::DvdVideo.label(), content="DVD-Video")
/// }
/// ```
pub fn DiscKind::label(self : DiscKind) -> String {
  match self {
    Unknown => "Unknown"
    Bdmv => "Blu-ray"
    DvdVideo => "DVD-Video"
  }
}

///|
/// 目录识别的输入上限：候选数 ≤ 64、总头字节 ≤ 64 KiB、单头 ≤ 4096。
let disc_max_candidates : Int32 = 64

///|
let disc_max_head : Int32 = 4096

///|
let disc_max_total_head : Int32 = 65536

///|
/// 头窗内 BE32（无符号宽值，Int64 防回绕）；调用前须保证 at+4 ≤ n（读满才访问）
fn disc_be32(data : BytesView, at~ : Int32) -> Int64 {
  (byte_at(data, at~).to_int64() << 24) |
  (byte_at(data, at=at + 1).to_int64() << 16) |
  (byte_at(data, at=at + 2).to_int64() << 8) |
  byte_at(data, at=at + 3).to_int64()
}

///|
/// BDMV 入口文件头（单文件）：`type_indicator` 4 + `version_number` 4（高 2 字节 ASCII "01"/"02"/"03"，低 2 跳过）。
/// INDX / MOBJ 须头窗 ≥ 44（第 0 对象的 length 字段 @40..44 可见）且**按结构核**（校核⑤ / 21:1x 再校核）：
///   · 第 0 对象固定在 0x28（INDX = AppInfoBDMV、MOBJ = MovieObjects）：length（BE32 @40）> 0，对象尾 = 44 + length ≤ size；
///   · 偏移表 @8..40 共 8 项 = 第 1–8 对象地址（0 = 无）；非零 p：p ≥ 44 + length₀（间隙允许，不要求紧邻）、p + 4 ≤ n、
///     length @p > 0、p + 4 + length ≤ size；不要求非零项数、不套 AppInfo 的 34 下限到 MOBJ；
///   · 头窗 n 与真实长度 size 分开：对象尾核 size，length 字段只在头窗内读（不要求所有对象落在 512 内）。
/// MPLS / CLPI 只核 8 字节 type + version（结构深究不在本单）。
/// 返回 type_indicator（0 = 不合法）。
fn bdmv_entry_type(data : BytesView, size~ : Int64) -> Int32 {
  let n = data.length()
  if n < 8 {
    return 0
  }
  let t = (byte_at(data, at=0) << 24) |
    (byte_at(data, at=1) << 16) |
    (byte_at(data, at=2) << 8) |
    byte_at(data, at=3)
  let vh = (byte_at(data, at=4) << 8) | byte_at(data, at=5)
  if vh != 0x3031 && vh != 0x3032 && vh != 0x3033 {
    return 0
  }
  match t {
    0x494E4458 | 0x4D4F424A =>
      if n < 44 {
        0
      } else if bdmv_offsets_ok(data, n~, size~, is_indx=t == 0x494E4458) {
        t
      } else {
        0
      }
    0x4D504C53 | 0x48444D56 => t // MPLS / CLPI（CLPI 的 type_indicator 是 ASCII HDMV）
    _ => 0
  }
}

///|
/// INDX / MOBJ 结构核：第 0 对象 @40（length > 0，尾 44+len ≤ size；INDX 的 AppInfoBDMV 须放得下 reserved 2 + user_data 32 → length ≥ 34，
/// MOBJ 的 MovieObjects 不套用）；偏移表 @8 起 8 项（第 1–8 对象地址，0 = 无）非零 p：p ≥ 44+len₀、**p+4 ≤ size**（对象须在文件内；
/// 先用真实 size 排除，再谈窗）、length 字段在头窗内才核（p+4 ≤ n → length > 0 且 p+4+len ≤ size；窗外 → 跳过）。
/// Int64 防回绕；不要求非零项数、不要求紧邻。
fn bdmv_offsets_ok(
  data : BytesView,
  n~ : Int32,
  size~ : Int64,
  is_indx~ : Bool,
) -> Bool {
  let len0 = disc_be32(data, at=40)
  if len0 <= 0L || 44L + len0 > size {
    return false
  }
  // INDX 第 0 对象 = AppInfoBDMV（MediaInfo L591 case 0：reserved 2 + user_data 32 = 34 字节体）
  if is_indx && len0 < 34L {
    return false
  }
  for k in 0..<8 {
    let p = disc_be32(data, at=8 + k * 4)
    if p == 0L {
      continue
    }
    if p < 44L + len0 {
      return false
    }
    // 对象须在文件内：先用真实 size 排除（sniff 输入是前缀时 size = 前缀长；probe 按真实长度再判）
    if p + 4L > size {
      return false
    }
    // 头窗与实际长度分开：length 字段不在窗内（p+4 > n）→ 不可核，跳过（不要求大文件所有对象都在 512 内）
    if p + 4L > n.to_int64() {
      continue
    }
    let len = disc_be32(data, at=p.to_int())
    if len <= 0L || p + 4L + len > size {
      return false
    }
  }
  true
}

///|
/// BDMV 入口文件名与类型是否匹配（大小写不敏感，标准布局）：index.bdmv↔INDX、MovieObject.bdmv↔MOBJ、
/// *.mpls↔MPLS、*.clpi↔CLPI。`leaf` 为小写文件名。
fn bdmv_name_type_ok(leaf : String, t : Int32) -> Bool {
  let is_mpls = leaf.has_suffix(".mpls")
  let is_clpi = leaf.has_suffix(".clpi")
  match t {
    0x494E4458 => leaf == "index.bdmv"
    0x4D4F424A => leaf == "movieobject.bdmv"
    0x4D504C53 => is_mpls
    0x48444D56 => is_clpi
    _ => false
  }
}

///|
/// DVD-Video IFO 头（单文件）：首 12 字节 `DVDVIDEO-VMG` / `DVDVIDEO-VTS`，文件长 ≥ 2048（首扇区）。
/// 按结构核（校核⑤ / 21:1x 再校核，File_Dvdv.cpp L464–492 从 @12 逐字段）：
///   · Version（BE16 @32）≠ 0（VMG / VTS 同位）；
///   · VMG：LastSector（@12）= 集合末扇区（含 BUP），**不用 IFO 文件长限制**；IFO_LastSector（@28）≤ LastSector 且
///     (IFO_LastSector + 1) × 2048 ≤ size（IFO 自身长度覆盖到自身末扇区）；
///     IFO 内部表指针 TT_SRPT @196 / VMGM_PGCI_UT @200 / VMG_PTL_MAIT @204 / VMG_VTS_ATRT @208（读满 212 字节才访问）
///     至少一个非零且 **≤ IFO_LastSector**（在 IFO 内）；Menu @192 指向 VIDEO_TS.VOB（集合内、IFO 外）只核 ≤ LastSector，不算内部证据；
///   · VTS：内部字段本单不读（只核 12 字节魔数 + Version ≠ 0 + 长度 ≥ 2048，作低限）——**明示**。
/// 返回 1 = VMG、2 = VTS、0 = 不合法。`size` 为真实长度。
fn dvd_ifo_type(data : BytesView, size~ : Int64) -> Int32 {
  let n = data.length()
  if n < 34 || size < 2048L {
    return 0
  }
  if !has_bytes(data, at=0, b"DVDVIDEO-") {
    return 0
  }
  let t = (byte_at(data, at=8) << 24) |
    (byte_at(data, at=9) << 16) |
    (byte_at(data, at=10) << 8) |
    byte_at(data, at=11)
  if t != 0x2D564D47 && t != 0x2D565453 {
    return 0
  }
  let version = (byte_at(data, at=32) << 8) | byte_at(data, at=33)
  if version == 0 {
    return 0
  }
  if t == 0x2D565453 {
    return 2
  }
  // VMG：指针区到 @212（VTS_ATRT 末）——头窗不足则缺证不认
  if n < 212 {
    return 0
  }
  let last = disc_be32(data, at=12)
  let ifo_last = disc_be32(data, at=28)
  if ifo_last > last {
    return 0
  }
  if (ifo_last + 1L) * 2048L > size {
    return 0
  }
  let menu = disc_be32(data, at=192)
  let tt = disc_be32(data, at=196)
  let pgci = disc_be32(data, at=200)
  let ptl = disc_be32(data, at=204)
  let atrt = disc_be32(data, at=208)
  // IFO 内部表（TT_SRPT / VMGM_PGCI_UT / VMG_PTL_MAIT / VMG_VTS_ATRT）须至少一个非零——它们是 IFO 内的结构证据；
  // Menu（@192）指向 VIDEO_TS.VOB（File_Dvdv.cpp L483 "start sector of Menu VOB"），在 IFO 外，不能单独作 IFO 内结构证据。
  let any_inner = tt != 0L || pgci != 0L || ptl != 0L || atrt != 0L
  if !any_inner {
    return 0
  }
  // 内部表指针对 IFO_LastSector 核（它们在 IFO 文件内）：0 < ptr ≤ ifo_last
  if (tt != 0L && tt > ifo_last) ||
    (pgci != 0L && pgci > ifo_last) ||
    (ptl != 0L && ptl > ifo_last) ||
    (atrt != 0L && atrt > ifo_last) {
    return 0
  }
  // Menu 对 VMG 集合末扇区核（VOB 在集合内、IFO 外）：menu ≤ last
  if menu > last {
    return 0
  }
  1
}

///|
/// 单文件 sniff 用的 BDMV 入口判定（size = 头窗长：sniff 只看得到窗内；真实长度门槛由 probe / disc_sniff 补）
fn bdmv_entry_ok(data : BytesView) -> Bool {
  bdmv_entry_type(data, size=data.length().to_int64()) != 0
}

///|
/// probe / disc_sniff 用：BDMV 入口判定 + 真实长度
fn bdmv_entry_ok_sized(head : BytesView, size~ : Int64) -> Bool {
  bdmv_entry_type(head, size~) != 0
}

///|
/// 单文件 sniff 用的 IFO 判定（size = 头窗长；真实长度门槛由 probe / disc_sniff 补）
fn dvd_ifo_ok(data : BytesView) -> Bool {
  dvd_ifo_type(data, size=data.length().to_int64()) != 0
}

///|
/// probe / disc_sniff 用：IFO 判定 + 真实长度。头已是首窗，不再读。
fn dvd_ifo_ok_sized(head : BytesView, size~ : Int64) -> Bool {
  dvd_ifo_type(head, size~) != 0
}

///|
/// 候选路径安全：非空、无绝对路径（不以 `/` 开头）、无盘符（`:` 在第 2 字节）、无上跳（段不等于 `..`）、无 `.` 段、
/// 无反斜杠、无空段、无 NUL、不以 `/` 结尾。
fn disc_path_ok(path : String) -> Bool {
  if path.length() == 0 || path.length() > 1024 {
    return false
  }
  if path.has_prefix("/") ||
    path.has_prefix("\\") ||
    path.has_suffix("/") ||
    path.contains_char('\u{0}') ||
    path.contains_char('\\') {
    return false
  }
  if path.length() >= 2 {
    // 盘符：形如 "C:…"（第一段单字符后紧跟冒号）；相对 "C:foo" 与绝对 "C:/foo" 都拒
    let colon = path.find(":")
    if colon is Some(1) {
      return false
    }
  }
  for seg in path.split("/") {
    if seg == ".." || seg == "." || seg.length() == 0 {
      return false
    }
  }
  true
}

///|
/// 路径归一化到小写（调用方已给相对路径；此处只做大小写）
fn disc_path_lower(path : String) -> String {
  path.to_lower()
}

///|
/// 目录识别（纯函数）：候选 = 调用方提供的目录内文件（相对路径 + 头 + 真实长度）。
/// 规则：
///   · 任一候选路径不安全 / is_link / 头 > 4096 / **头长 > 真实长度** / 候选数 > 64 / 总头 > 64 KiB → Unknown（整体拒，不污染无关格式）；
///   · 重复路径（大小写归一后相同）→ 歧义 → Unknown；
///   · BDMV：`bdmv/index.bdmv` 头 INDX 合法（含偏移表结构核 + size）→ Bdmv 候选；`bdmv/` 下其它入口头合法但文件名与类型不符 → 不认；
///   · DVD-Video：`video_ts/video_ts.ifo` 头 VMG 合法（含首扇区结构核 + size）→ DvdVideo 候选；`video_ts/*.ifo` 头合法但非 VTS → 不认；
///   · **两类同时成立 → Unknown**（校核①：双盘入口都有效是歧义，不得优先选蓝光）；两类都不满足 → Unknown。
/// 单条坏候选（如 bdmv/movieobject.bdmv 头错）只影响其所属盘的结论，不影响另一类。
/// 根与子目录：候选路径以**盘根**为基准（`BDMV/index.bdmv`、`VIDEO_TS/VIDEO_TS.IFO`）；调用方从 BDMV 目录内起算时须自行加前缀，
/// 不带 `bdmv/` 的 `index.bdmv` 不认（单文件入口走 `sniff`）。
///
/// ```mbt check
/// test {
///   // 有据 INDX：偏移表 @8 = 78（第 1 对象地址）、第 0 对象 @40 length 34、第 1 对象 @78 length 8（按字节构造，不手数字面串）
///   let indx : Bytes = Bytes::makei(90, fn(i) {
///     if i < 6 {
///       b"INDX01"[i]
///     } else if i == 11 {
///       78
///     } else if i == 43 {
///       34
///     } else if i == 81 {
///       8
///     } else if i == 82 {
///       0x40
///     } else {
///       b'\x00'
///     }
///   })
///   inspect(
///     @moodiainfo.disc_sniff([
///       { path: "BDMV/index.bdmv", head: indx, size: 90L, is_link: false, },
///     ]).label(),
///     content="Blu-ray",
///   )
///   // 魔数占位（只 type + version、无对象）→ 不认
///   inspect(
///     @moodiainfo.disc_sniff([
///       {
///         path: "BDMV/index.bdmv",
///         head: Bytes::makei(40, fn(i) {
///           if i < 6 {
///             b"INDX01"[i]
///           } else {
///             b'\x00'
///           }
///         }),
///         size: 40L,
///         is_link: false,
///       },
///     ]).label(),
///     content="Unknown",
///   )
///   // 双盘入口都有效 → 歧义 Unknown（这里 DVD 侧不合法，故仍 Blu-ray）
///   inspect(
///     @moodiainfo.disc_sniff([
///       { path: "BDMV/index.bdmv", head: indx, size: 90L, is_link: false, },
///       {
///         path: "VIDEO_TS/VIDEO_TS.IFO",
///         head: b"DVDVIDEO-VMG" + Bytes::make(200, b'\x00'),
///         size: 2048L,
///         is_link: false,
///       },
///     ]).label(),
///     content="Blu-ray",
///   )
/// }
/// ```
pub fn disc_sniff(cands : Array[DiscCandidate]) -> DiscKind {
  if cands.length() == 0 || cands.length() > disc_max_candidates {
    return Unknown
  }
  let mut total = 0
  let seen : Array[String] = []
  for c in cands {
    if !disc_path_ok(c.path) || c.is_link {
      return Unknown
    }
    if c.head.length() > disc_max_head || c.size < 0L {
      return Unknown
    }
    if c.head.length().to_int64() > c.size {
      return Unknown
    }
    total = total + c.head.length()
    if total > disc_max_total_head {
      return Unknown
    }
    let low = disc_path_lower(c.path)
    if seen.contains(low) {
      return Unknown
    }
    seen.push(low)
  }
  // BDMV
  let mut bdmv = false
  let mut bdmv_bad = false
  // DVD-Video
  let mut dvd = false
  let mut dvd_bad = false
  for c in cands {
    let low = disc_path_lower(c.path)
    let segs = low.split("/").collect()
    let leaf = segs[segs.length() - 1].to_owned()
    if low == "bdmv/index.bdmv" {
      let t = bdmv_entry_type(c.head, size=c.size)
      if t == 0x494E4458 {
        bdmv = true
      } else {
        bdmv_bad = true
      }
    } else if low.has_prefix("bdmv/") {
      let t = bdmv_entry_type(c.head, size=c.size)
      if t != 0 && !bdmv_name_type_ok(leaf, t) {
        bdmv_bad = true
      }
    }
    if low == "video_ts/video_ts.ifo" {
      let t = dvd_ifo_type(c.head, size=c.size)
      if t == 1 {
        dvd = true
      } else {
        dvd_bad = true
      }
    } else if low.has_prefix("video_ts/") && leaf.has_suffix(".ifo") {
      let t = dvd_ifo_type(c.head, size=c.size)
      if t != 0 && t != 2 {
        dvd_bad = true
      }
    }
  }
  if bdmv && !bdmv_bad && dvd && !dvd_bad {
    // 校核①：双盘入口都有效 = 歧义，不优先任一类
    Unknown
  } else if bdmv && !bdmv_bad {
    Bdmv
  } else if dvd && !dvd_bad {
    DvdVideo
  } else {
    Unknown
  }
}
