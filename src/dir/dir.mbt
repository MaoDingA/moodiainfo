///|
// dir.mbt — 目录类格式（BDMV / DVD-Video / Panasonic P2 / Sony XDCAM）的路径归一化与目录结构识别。
// 纯内存同步函数：输入相对路径列表，不做文件系统访问；匹配只看分隔符归一化后的小写路径段，
// 输出里的路径保留原大小写。安全：绝对路径（`/`、`X:`）与含 `..` 的路径不当作目录项匹配，原文记入 rejected（有界）。

///|
pub let dir_schema_version : String = "1.0"

///|
/// 单条路径的最大字符数
let dir_path_cap : Int32 = 4096

///|
/// 单条路径的最大段数
let dir_segments_cap : Int32 = 64

///|
/// 一次识别最多接收的路径条数（超出忽略）
let dir_entries_cap : Int32 = 65536

///|
/// 命中标志文件与被拒路径各最多记录这么多条（其余只计数）
let dir_markers_cap : Int32 = 4096

///|
#derive(Debug, Eq)
pub(all) enum DirKind {
  Bdmv
  DvdVideo
  P2
  Xdcam
  Unknown
}

///|
/// 识别置信度：Confirmed = 该类的必需标志文件齐全；Candidate = 只凑齐了部分标志
#derive(Debug, Eq)
pub(all) enum DirConfidence {
  Confirmed
  Candidate
}

///|
/// 一个命中的标志文件：归一化路径（`/` 分隔、保留原大小写）与角色
#derive(Debug, Eq)
pub(all) struct DirMarker {
  path : String
  role : String
}

///|
/// 目录结构识别结果
#derive(Debug, Eq)
pub(all) struct DirDetect {
  kind : DirKind
  /// 包根（结构所在目录，`/` 结尾；列表根就是包根时为空串）
  root : String
  confidence : DirConfidence
  /// 命中标志文件（最多 dir_markers_cap 条）
  markers : Array[DirMarker]
  markers_total : Int32
  /// 被安全拒绝的路径原文（绝对路径 / `..`，最多 dir_markers_cap 条）
  rejected_paths : Array[String]
  rejected_total : Int32
}

///|
/// 路径归一化：`\` → `/`，丢弃空段与 `.`；绝对路径（以 `/` 开头或 `X:` 盘符）与任一段为 `..` → None。
/// 超长 / 段数超上限 → None。返回值不含首尾 `/`，各段以 `/` 相连。
pub fn normalize_path(raw : String) -> String? {
  if raw.length() == 0 || raw.length() > dir_path_cap {
    return None
  }
  // 盘符：字母 + `:` 开头
  if raw.length() >= 2 {
    let c0 = raw[0].to_int()
    let letter = (c0 >= 0x41 && c0 <= 0x5A) || (c0 >= 0x61 && c0 <= 0x7A)
    if letter && raw[1].to_int() == 0x3A {
      return None
    }
  }
  let segments : Array[String] = []
  let mut start = -1
  for i in 0..<raw.length() {
    let c = raw[i]
    if c == '/' || c == '\\' {
      if start >= 0 {
        if !dir_push_segment(segments, raw[start:i].to_owned()) {
          return None
        }
        start = -1
      } else if i == 0 {
        // 首字符就是分隔符 = 绝对路径
        return None
      }
    } else if start < 0 {
      start = i
    }
  }
  if start < 0 {
    return None
  }
  if !dir_push_segment(segments, raw[start:raw.length()].to_owned()) {
    return None
  }
  if segments.length() == 0 {
    return None
  }
  Some(segments.join("/"))
}

///|
/// 收一段：`.` 丢弃、`..` 拒绝、段数超上限拒绝
fn dir_push_segment(segments : Array[String], seg : String) -> Bool {
  if seg == "." {
    return true
  }
  if seg == ".." || segments.length() >= dir_segments_cap {
    return false
  }
  segments.push(seg)
  true
}

///|
/// 已归一化路径按 `/` 拆段
fn dir_split(p : String) -> Array[String] {
  let out : Array[String] = []
  for seg in p.split("/") {
    out.push(seg.to_owned())
  }
  out
}

///|
/// 小写扩展名判断
fn dir_has_ext(lower : String, ext : String) -> Bool {
  lower.has_suffix(ext)
}

///|
/// 十六进制以外的数字字符 → 0..9，其它 → -1
fn dir_digit(v : Int32) -> Int32 {
  if v >= 0x30 && v <= 0x39 {
    v - 0x30
  } else {
    -1
  }
}

///|
/// DVD 的 VTS 文件名：`vts_xx_y.ifo` / `.vob`（xx 01–99，y 0–9）→ (标题集号, 文件序号)
fn dir_vts_number(lower : String, ext : String) -> (Int32, Int32)? {
  if !dir_has_ext(lower, ext) || lower.length() != 12 {
    return None
  }
  if !lower.has_prefix("vts") ||
    lower[3].to_int() != 0x5F ||
    lower[6].to_int() != 0x5F {
    return None
  }
  let a = dir_digit(lower[4].to_int())
  let b = dir_digit(lower[5].to_int())
  let c = dir_digit(lower[7].to_int())
  if a < 0 || b < 0 || c < 0 {
    return None
  }
  let set : Int32 = a * 10 + b
  if set < 1 || set > 99 {
    return None
  }
  Some((set, c))
}

///|
/// 识别目录类格式。`paths` 是相对路径（任意大小写、`/` 或 `\`）；被拒路径不参与匹配。
/// 四类各自尝试；Confirmed 优先于 Candidate，同置信度按 BDMV → DVD → P2 → XDCAM 的固定序取先到者。
pub fn detect_package(paths : Array[String]) -> DirDetect {
  let entries : Array[String] = []
  let lowers : Array[String] = []
  let rejected : Array[String] = []
  let mut rejected_total = 0
  let mut count = 0
  for raw in paths {
    if count >= dir_entries_cap {
      break
    }
    count += 1
    match normalize_path(raw) {
      None => {
        rejected_total += 1
        if rejected.length() < dir_markers_cap {
          rejected.push(raw)
        }
      }
      Some(p) => {
        entries.push(p)
        lowers.push(p.to_lower())
      }
    }
  }
  let candidates = [
    dir_detect_under(entries, lowers, "bdmv", dir_bdmv_role, [0]),
    dir_detect_under(entries, lowers, "video_ts", dir_dvd_role, [0]),
    dir_detect_under(entries, lowers, "contents", dir_p2_role, [0, 1]),
    dir_detect_xdcam(entries, lowers),
  ]
  let mut best : DirDetect? = None
  for c in candidates {
    if c.kind is Unknown {
      continue
    }
    match best {
      None => best = Some(c)
      Some(b) =>
        if c.confidence is Confirmed && b.confidence is Candidate {
          best = Some(c)
        }
    }
  }
  let base = match best {
    None => dir_none()
    Some(v) => v
  }
  DirDetect::{ ..base, rejected_paths: rejected, rejected_total, }
}

///|

///|
/// 「目录段 `name` 下的直接子项」型结构（BDMV / VIDEO_TS / CONTENTS）：第一条含该目录段（非末段）的路径定包根，
/// 同根下该目录的直接子项（或再下一层子目录里的文件）按角色函数归类；角色函数的第二项是必需组编号（-1 = 非必需），
/// `needs` 里的每个组都至少命中一次 → Confirmed，否则 Candidate。
fn dir_detect_under(
  entries : Array[String],
  lowers : Array[String],
  name : String,
  role_of : (String) -> (String, Int32)?,
  needs : Array[Int32],
) -> DirDetect {
  let mut root_segments = -1
  let mut root_entry = -1
  for i in 0..<lowers.length() {
    let segs = dir_split(lowers[i])
    let last = segs.length() - 1
    for k in 0..<last {
      if segs[k] == name {
        root_segments = k
        root_entry = i
        break
      }
    }
    if root_entry >= 0 {
      break
    }
  }
  if root_entry < 0 {
    return dir_none()
  }
  // 包根用原大小写的同一条路径取前 root_segments 段
  let root = if root_segments == 0 {
    ""
  } else {
    dir_split(entries[root_entry])[0:root_segments].join("/") + "/"
  }
  // 同根比较用小写：根前缀保留原大小写只用于输出
  let root_lower_segs = if root_segments == 0 {
    []
  } else {
    dir_split(root[0:root.length() - 1].to_owned().to_lower())
  }
  let markers : Array[DirMarker] = []
  let mut total = 0
  let required_hits : Array[Int32] = [] // 每个必需组的命中数（与 needs 同序）
  for _g in needs {
    required_hits.push(0)
  }
  for i in 0..<entries.length() {
    let segs = dir_split(lowers[i])
    // 目录的直接子项，或再下一层子目录里的文件（BDMV 的 PLAYLIST/*.mpls 这类）；更深的不收
    let depth = segs.length() - root_segments
    if (depth != 2 && depth != 3) || segs[root_segments] != name {
      continue
    }
    // 同一包根：前 root_segments 段逐段相等（大小写无关）
    let mut same = true
    for k in 0..<root_segments {
      if segs[k] != root_lower_segs[k] {
        same = false
        break
      }
    }
    if !same {
      continue
    }
    match role_of(segs[root_segments + 1:].join("/")) {
      Some((role, group)) => {
        total += 1
        for gi in 0..<needs.length() {
          if needs[gi] == group {
            required_hits[gi] += 1
          }
        }
        if markers.length() < dir_markers_cap {
          markers.push({ path: entries[i], role, })
        }
      }
      None => ()
    }
  }
  if total == 0 {
    return dir_none()
  }
  let mut all_hit = true
  for h in required_hits {
    if h == 0 {
      all_hit = false
    }
  }
  DirDetect::{
    kind: dir_kind_of_dir(name),
    root,
    confidence: if all_hit {
      Confirmed
    } else {
      Candidate
    },
    markers,
    markers_total: total,
    rejected_paths: [],
    rejected_total: 0,
  }
}

///|
fn dir_kind_of_dir(name : String) -> DirKind {
  if name == "bdmv" {
    Bdmv
  } else if name == "video_ts" {
    DvdVideo
  } else if name == "contents" {
    P2
  } else {
    Unknown
  }
}

///|
/// BDMV 目录的直接子项：`index.bdmv`（必需）、`MovieObject.bdmv`、`PLAYLIST/*.mpls`、`CLIPINF/*.clpi`、`STREAM/*.m2ts`
fn dir_bdmv_role(child : String) -> (String, Int32)? {
  if child == "index.bdmv" {
    Some(("index", 0))
  } else if child == "movieobject.bdmv" {
    Some(("movie_object", -1))
  } else if dir_dir_file(child, "playlist", ".mpls") {
    Some(("playlist", -1))
  } else if dir_dir_file(child, "clipinf", ".clpi") {
    Some(("clip_info", -1))
  } else if dir_dir_file(child, "stream", ".m2ts") {
    Some(("stream", -1))
  } else {
    None
  }
}

///|
/// `VTS_XX_0.IFO`（标题集的 IFO，文件序号 0）
fn dir_vts_ifo0(child : String) -> Bool {
  match dir_vts_number(child, ".ifo") {
    Some((_set, file)) => file == 0
    None => false
  }
}

///|
/// VIDEO_TS 目录的直接子项：`VIDEO_TS.IFO`（必需）、`VIDEO_TS.VOB`、`VTS_XX_0.IFO`、`VTS_XX_Y.VOB`
fn dir_dvd_role(child : String) -> (String, Int32)? {
  if child == "video_ts.ifo" {
    Some(("vmg_ifo", 0))
  } else if child == "video_ts.vob" {
    Some(("vmg_vob", -1))
  } else if dir_vts_ifo0(child) {
    Some(("vts_ifo", -1))
  } else if dir_vts_number(child, ".vob") is Some(_) {
    Some(("vob", -1))
  } else {
    None
  }
}

///|
/// CONTENTS 目录的直接子项：`CLIP/*.XML`（必需组 0）、`VIDEO/*.MXF` / `AUDIO/*.MXF`（必需组 1）——两组都要有才 Confirmed
fn dir_p2_role(child : String) -> (String, Int32)? {
  if dir_dir_file(child, "clip", ".xml") {
    Some(("clip_xml", 0))
  } else if dir_dir_file(child, "video", ".mxf") ||
    dir_dir_file(child, "audio", ".mxf") {
    Some(("essence", 1))
  } else {
    None
  }
}

///|
/// `dir/name.ext` 形式（不再有子目录）
fn dir_dir_file(child : String, dir : String, ext : String) -> Bool {
  let prefix = dir + "/"
  child.has_prefix(prefix) &&
  dir_has_ext(child, ext) &&
  !child[prefix.length():child.length()].to_owned().contains("/")
}

///|
/// Sony XDCAM：`MEDIAPRO.XML`（列表根、`XDROOT/` 下、或 `General/Sony/PRO/` 下，必需）、`Clip/*.XML`。
/// 包根 = MEDIAPRO.XML 所在目录（列表根时为空串）。
fn dir_detect_xdcam(
  entries : Array[String],
  lowers : Array[String],
) -> DirDetect {
  let markers : Array[DirMarker] = []
  let mut total = 0
  let mut required_hits = 0
  let mut root = ""
  for i in 0..<entries.length() {
    let segs = dir_split(lowers[i])
    let n = segs.length()
    let orig = dir_split(entries[i])
    let role : String? = if n == 1 && segs[0] == "mediapro.xml" {
      // 列表根
      Some("mediapro")
    } else if n >= 2 && segs[n - 2] == "xdroot" && segs[n - 1] == "mediapro.xml" {
      // XDROOT 是包根目录（可嵌在任意上级下）
      if root == "" {
        root = orig[0:n - 1].join("/") + "/"
      }
      Some("mediapro")
    } else if n >= 4 &&
      segs[n - 4] == "general" &&
      segs[n - 3] == "sony" &&
      segs[n - 2] == "pro" &&
      segs[n - 1] == "mediapro.xml" {
      // General/Sony/PRO 布局：包根 = General 的上一级
      if root == "" {
        root = if n == 4 { "" } else { orig[0:n - 4].join("/") + "/" }
      }
      Some("mediapro")
    } else if n >= 2 &&
      segs[n - 2] == "clip" &&
      dir_has_ext(segs[n - 1], ".xml") {
      Some("clip_xml")
    } else {
      None
    }
    match role {
      Some("mediapro") => {
        total += 1
        required_hits += 1
        if markers.length() < dir_markers_cap {
          markers.push({ path: entries[i], role: "mediapro", })
        }
      }
      Some("clip_xml") => {
        total += 1
        if markers.length() < dir_markers_cap {
          markers.push({ path: entries[i], role: "clip_xml", })
        }
      }
      _ => ()
    }
  }
  if total == 0 {
    return dir_none()
  }
  DirDetect::{
    kind: Xdcam,
    root,
    confidence: if required_hits > 0 {
      Confirmed
    } else {
      Candidate
    },
    markers,
    markers_total: total,
    rejected_paths: [],
    rejected_total: 0,
  }
}

///|
fn dir_none() -> DirDetect {
  DirDetect::{
    kind: Unknown,
    root: "",
    confidence: Candidate,
    markers: [],
    markers_total: 0,
    rejected_paths: [],
    rejected_total: 0,
  }
}
