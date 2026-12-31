///|
// render.mbt — 目录包摘要（识别结果 + 已解析的元数据头）与两种渲染。
//   summarize_package：先把路径列表识别成包，再按命中角色对调用方给的字节做头部解析；
//   没给字节 / 字节为空 / 解析不认的元数据文件记入 skipped，不编造。
//   JSON：顶层键固定序，Int64 经 Double 写成数字（这里都是 u32 范围，无精度损失），字符串转义交给 @json。

///|
#derive(Debug, Eq)
pub(all) struct PackageSummary {
  schema_version : String
  kind : DirKind
  root : String
  confidence : DirConfidence
  markers : Array[DirMarker]
  markers_total : Int32
  rejected_paths : Array[String]
  rejected_total : Int32
  /// 已解析的 BDMV 头：(归一化路径, 头)；只收魔数与版本都对且给了字节的 index / mpls / clpi
  bdmv_headers : Array[(String, BdmvHeader)]
  /// 已解析的 DVD IFO 头：(归一化路径, 头)
  ifo_headers : Array[(String, DvdIfoHeader)]
  /// 第一份 P2 剪辑 XML 的摘要
  clip : ClipSummary?
  /// XDCAM MEDIAPRO.XML 的条目
  materials : Array[MaterialEntry]
  /// 元数据文件没给字节 / 字节为空 / 解析不认：归一化路径
  skipped : Array[String]
}

///|
/// 识别 + 摘要。`paths` 是目录项列表；`files` 是调用方已读到的 (路径, 字节)，路径写法与 `paths` 同样宽松。
/// 只对命中角色为元数据的条目取字节：index / playlist / clip_info（BDMV 头）、vmg_ifo / vts_ifo（IFO 头）、
/// clip_xml（P2，取第一份）、mediapro（XDCAM）；本质文件（m2ts / vob / mxf / movie_object）不读。
pub fn summarize_package(
  paths : Array[String],
  files : Array[(String, Bytes)],
) -> PackageSummary {
  let detect = detect_package(paths)
  // 命中的元数据条目：归一化路径（小写）→ 角色；按 markers 顺序，第一份 clip_xml 之后的不取
  let mut clip_taken = false
  let bdmv_headers : Array[(String, BdmvHeader)] = []
  let ifo_headers : Array[(String, DvdIfoHeader)] = []
  let mut clip : ClipSummary? = None
  let materials : Array[MaterialEntry] = []
  let skipped : Array[String] = []
  for marker in detect.markers {
    let role = marker.role
    let is_meta = role == "index" ||
      role == "playlist" ||
      role == "clip_info" ||
      role == "vmg_ifo" ||
      role == "vts_ifo" ||
      role == "mediapro" ||
      (role == "clip_xml" && detect.kind is P2 && !clip_taken)
    if !is_meta {
      continue
    }
    if skipped.length() >= dir_markers_cap &&
      bdmv_headers.length() >= dir_markers_cap &&
      ifo_headers.length() >= dir_markers_cap {
      continue
    }
    let lower = marker.path.to_lower()
    let bytes = dir_find_bytes(files, lower)
    match bytes {
      None =>
        if skipped.length() < dir_markers_cap {
          skipped.push(marker.path)
        }
      Some(b) => {
        if b.length() == 0 {
          if skipped.length() < dir_markers_cap {
            skipped.push(marker.path)
          }
          continue
        }
        if role == "index" || role == "playlist" || role == "clip_info" {
          match parse_bdmv_header(b) {
            Some(h) => bdmv_headers.push((marker.path, h))
            None =>
              if skipped.length() < dir_markers_cap {
                skipped.push(marker.path)
              }
          }
        } else if role == "vmg_ifo" || role == "vts_ifo" {
          match parse_dvd_ifo_header(b) {
            Some(h) => ifo_headers.push((marker.path, h))
            None =>
              if skipped.length() < dir_markers_cap {
                skipped.push(marker.path)
              }
          }
        } else if role == "clip_xml" {
          clip_taken = true
          match summarize_p2_clip(b) {
            Some(c) => clip = Some(c)
            None =>
              if skipped.length() < dir_markers_cap {
                skipped.push(marker.path)
              }
          }
        } else if role == "mediapro" && materials.length() == 0 {
          match summarize_xdcam_mediapro(b) {
            Some(list) =>
              for m in list {
                materials.push(m)
              }
            None =>
              if skipped.length() < dir_markers_cap {
                skipped.push(marker.path)
              }
          }
        }
      }
    }
  }
  PackageSummary::{
    schema_version: dir_schema_version,
    kind: detect.kind,
    root: detect.root,
    confidence: detect.confidence,
    markers: detect.markers,
    markers_total: detect.markers_total,
    rejected_paths: detect.rejected_paths,
    rejected_total: detect.rejected_total,
    bdmv_headers,
    ifo_headers,
    clip,
    materials,
    skipped,
  }
}

///|
/// 在 files 里按归一化小写路径找字节（同一条路径给多次取第一份）
fn dir_find_bytes(files : Array[(String, Bytes)], lower : String) -> Bytes? {
  for pair in files {
    match normalize_path(pair.0) {
      Some(p) => if p.to_lower() == lower { return Some(pair.1) }
      None => ()
    }
  }
  None
}

///|
fn dir_kind_name(k : DirKind) -> String {
  match k {
    Bdmv => "BDMV"
    DvdVideo => "DVD-Video"
    P2 => "P2"
    Xdcam => "XDCAM"
    Unknown => "Unknown"
  }
}

///|
fn dir_confidence_name(c : DirConfidence) -> String {
  match c {
    Confirmed => "Confirmed"
    Candidate => "Candidate"
  }
}

///|
/// 文本渲染：首行总览，其后按「marker / bdmv / ifo / clip / material / skipped」固定顺序，每行一项；
/// 值里的换行 / 制表换成空格（保持一行一项）
pub fn package_to_text(summary : PackageSummary) -> String {
  let lines : Array[String] = []
  lines.push(
    "kind=" +
    dir_kind_name(summary.kind) +
    " confidence=" +
    dir_confidence_name(summary.confidence) +
    " root=" +
    dir_one_line(summary.root) +
    " markers=" +
    summary.markers_total.to_string() +
    " rejected=" +
    summary.rejected_total.to_string() +
    " schema_version=" +
    summary.schema_version,
  )
  for m in summary.markers {
    lines.push("marker " + m.role + " " + dir_one_line(m.path))
  }
  for pair in summary.bdmv_headers {
    let (path, h) = pair
    lines.push(
      "bdmv " +
      dir_one_line(path) +
      " " +
      h.format +
      " version=" +
      h.version +
      dir_opt_i64(" section_length=", h.section_length) +
      dir_opt_i64(" indexes_length=", h.indexes_length) +
      dir_opt_i32(" play_items=", h.play_item_count) +
      dir_opt_i32(" marks=", h.mark_count),
    )
  }
  for pair in summary.ifo_headers {
    let (path, h) = pair
    lines.push(
      "ifo " +
      dir_one_line(path) +
      " " +
      h.format +
      dir_opt_text(" version=", h.version) +
      dir_opt_i32(" title_sets=", h.title_set_count),
    )
  }
  match summary.clip {
    None => ()
    Some(c) =>
      lines.push(
        "clip" +
        dir_opt_text(" clip_name=", c.clip_name) +
        dir_opt_text(" duration=", c.duration) +
        dir_opt_text(" frame_rate=", c.frame_rate) +
        dir_opt_text(" edit_unit=", c.edit_unit) +
        dir_opt_text(" video=", c.video) +
        dir_opt_text(" audio=", c.audio) +
        (if c.xml_truncated { " xml_truncated=true" } else { "" }) +
        dir_opt_text(" xml_stop=", c.xml_stop_reason),
      )
  }
  for m in summary.materials {
    lines.push(
      "material " +
      m.index.to_string() +
      dir_opt_text(" path=", m.path) +
      dir_opt_text(" type=", m.kind),
    )
  }
  for p in summary.skipped {
    lines.push("skipped " + dir_one_line(p))
  }
  for p in summary.rejected_paths {
    lines.push("rejected " + dir_one_line(p))
  }
  lines.join("\n")
}

///|
fn dir_one_line(s : String) -> String {
  let mut out = ""
  for c in s {
    let v = c.to_int()
    if v == 0x0A || v == 0x0D || v == 0x09 {
      out = out + " "
    } else {
      out = out + c.to_string()
    }
  }
  out
}

///|
fn dir_opt_text(prefix : String, v : String?) -> String {
  match v {
    None => ""
    Some(s) => prefix + dir_one_line(s)
  }
}

///|
fn dir_opt_i64(prefix : String, v : Int64?) -> String {
  match v {
    None => ""
    Some(x) => prefix + x.to_string()
  }
}

///|
fn dir_opt_i32(prefix : String, v : Int32?) -> String {
  match v {
    None => ""
    Some(x) => prefix + x.to_string()
  }
}

///|
/// 按给定键序构造 JSON 对象（Map 保持插入序）
fn dir_json_object(pairs : Array[(String, Json)]) -> Json {
  let object : Map[String, Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn dir_opt_string_json(v : String?) -> Json {
  match v {
    None => @json.Json::null()
    Some(s) => @json.Json::string(s)
  }
}

///|
fn dir_opt_i64_json(v : Int64?) -> Json {
  match v {
    None => @json.Json::null()
    Some(x) => @json.Json::number(x.to_double())
  }
}

///|
fn dir_opt_i32_json(v : Int32?) -> Json {
  match v {
    None => @json.Json::null()
    Some(x) => @json.Json::number(x.to_int64().to_double())
  }
}

///|
/// JSON：顶层键固定序 `schema_version / kind / root / confidence / markers_total / rejected_total / markers / bdmv / ifo / clip / materials / skipped / rejected`
pub fn package_to_json(summary : PackageSummary) -> Json {
  let markers : Array[Json] = []
  for m in summary.markers {
    markers.push(
      dir_json_object([
        ("path", @json.Json::string(m.path)),
        ("role", @json.Json::string(m.role)),
      ]),
    )
  }
  let bdmv : Array[Json] = []
  for pair in summary.bdmv_headers {
    let (path, h) = pair
    bdmv.push(
      dir_json_object([
        ("path", @json.Json::string(path)),
        ("format", @json.Json::string(h.format)),
        ("version", @json.Json::string(h.version)),
        ("section_length", dir_opt_i64_json(h.section_length)),
        ("indexes_length", dir_opt_i64_json(h.indexes_length)),
        ("play_item_count", dir_opt_i32_json(h.play_item_count)),
        ("mark_count", dir_opt_i32_json(h.mark_count)),
      ]),
    )
  }
  let ifo : Array[Json] = []
  for pair in summary.ifo_headers {
    let (path, h) = pair
    ifo.push(
      dir_json_object([
        ("path", @json.Json::string(path)),
        ("format", @json.Json::string(h.format)),
        ("version", dir_opt_string_json(h.version)),
        ("title_set_count", dir_opt_i32_json(h.title_set_count)),
      ]),
    )
  }
  let clip_json = match summary.clip {
    None => @json.Json::null()
    Some(c) =>
      dir_json_object([
        ("clip_name", dir_opt_string_json(c.clip_name)),
        ("duration", dir_opt_string_json(c.duration)),
        ("frame_rate", dir_opt_string_json(c.frame_rate)),
        ("edit_unit", dir_opt_string_json(c.edit_unit)),
        ("video", dir_opt_string_json(c.video)),
        ("audio", dir_opt_string_json(c.audio)),
        ("xml_truncated", @json.Json::boolean(c.xml_truncated)),
        ("xml_stop_reason", dir_opt_string_json(c.xml_stop_reason)),
      ])
  }
  let materials : Array[Json] = []
  for m in summary.materials {
    materials.push(
      dir_json_object([
        ("index", @json.Json::number(m.index.to_int64().to_double())),
        ("path", dir_opt_string_json(m.path)),
        ("type", dir_opt_string_json(m.kind)),
      ]),
    )
  }
  let skipped : Array[Json] = []
  for p in summary.skipped {
    skipped.push(@json.Json::string(p))
  }
  let rejected : Array[Json] = []
  for p in summary.rejected_paths {
    rejected.push(@json.Json::string(p))
  }
  dir_json_object([
    ("schema_version", @json.Json::string(summary.schema_version)),
    ("kind", @json.Json::string(dir_kind_name(summary.kind))),
    ("root", @json.Json::string(summary.root)),
    ("confidence", @json.Json::string(dir_confidence_name(summary.confidence))),
    (
      "markers_total",
      @json.Json::number(summary.markers_total.to_int64().to_double()),
    ),
    (
      "rejected_total",
      @json.Json::number(summary.rejected_total.to_int64().to_double()),
    ),
    ("markers", @json.Json::array(markers)),
    ("bdmv", @json.Json::array(bdmv)),
    ("ifo", @json.Json::array(ifo)),
    ("clip", clip_json),
    ("materials", @json.Json::array(materials)),
    ("skipped", @json.Json::array(skipped)),
    ("rejected", @json.Json::array(rejected)),
  ])
}

///|
/// JSON 文本（`indent` 为 0 紧凑）
pub fn package_to_json_string(
  summary : PackageSummary,
  indent~ : Int32 = 2,
) -> String {
  package_to_json(summary).stringify(indent~)
}
