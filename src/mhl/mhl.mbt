///|
/// 一条清单条目：文件路径、清单写的大小、算法名、期望哈希（小写、去首尾空白）。
#derive(Debug, Eq)
pub(all) struct MhlHashEntry {
  /// 清单里的路径原样（去首尾空白；校验时另做 `./` 与反斜杠归一）。
  file_path : String
  /// 清单写的字节数；没写 → `None`。
  expected_size : Int64?
  /// 归一后的算法名：`"crc32"` / `"md5"` / `"sha1"` / `"sha256"` / `""xxh64"`；清单里认不出的节点名保留小写原名（如 `"xxh128"` / `"c4"` / `"sha512"`）。
  algorithm : String
  /// 期望哈希，小写、去首尾空白；`xxhash64be` 原样、`xxhash64`（v1.1 的小端写法）已反转成标准大端写法。
  expected_hex : String
}

///|
/// 一份 MHL 清单：版本、生成工具、生成日期、条目，以及 v2.0 可能带的目录 / 忽略规则 / 链式引用（事实，不据此做任何判断）。
#derive(Debug, Eq)
pub(all) struct MhlManifest {
  /// 清单 `version` 属性原值（`"1.1"` / `"2.0"` …）。
  version : String
  /// `<creatorinfo><name>`（或 `<creatorInfo><name>`）的文本。
  creator_tool : String?
  /// `createStartDate` 属性或 `<creationdate>` / `<date>` 文本，原样。
  creation_date : String?
  /// v2.0 的 `<directory>`（清单所在目录）；没有 → `None`。
  base_directory : String?
  /// v2.0 的 `<ignore>` 规则文本，按出现顺序。
  ignore_patterns : Array[String]
  /// v2.0 的 `<chain>` 引用（每个 `<mhl>` 的路径），按出现顺序。
  chain_refs : Array[String]
  /// 每个文件每个算法一条。
  entries : Array[MhlHashEntry]
}

///|
/// 一条核对结果：纯机械比对事实。
#derive(Debug, Eq)
pub(all) struct MhlFileCheck {
  file_path : String
  /// 清单条目的算法；`extra_file` 为空串。
  algorithm : String
  expected_size : Int64?
  /// 实际字节长度；文件缺失 → `None`。
  actual_size : Int64?
  /// 清单写了大小时，实际是否相等；清单没写或文件缺失 → `None`。
  size_match : Bool?
  expected_hex : String
  /// 实际算出的哈希；没算（缺失 / 大小不符 / 算法不支持）→ `None`。
  actual_hex : String?
  /// `"matched"` / `"size_mismatch"` / `"hash_mismatch"` / `"missing_file"` / `"unsupported_algorithm"` / `"extra_file"`。
  status : String
}

///|
/// 整份清单的核对汇总：各状态计数与逐条结果。
#derive(Debug, Eq)
pub(all) struct MhlVerifyReport {
  manifest_version : String
  /// 清单条目数（不含额外文件）。
  total_entries : Int32
  matched_count : Int32
  /// `size_mismatch` + `hash_mismatch` 的条数。
  mismatch_count : Int32
  missing_count : Int32
  unsupported_count : Int32
  /// 文件表里有、清单里没有的文件数。
  extra_count : Int32
  /// 当且仅当 `total_entries > 0 && matched_count == total_entries`（只看清单条目，不看额外文件）。
  all_verified : Bool
  /// 先清单条目（按清单顺序），后额外文件（按文件表顺序）。
  checks : Array[MhlFileCheck]
}

///|
/// 本包能算的算法 → 对应哈希函数；其它 → `None`。
fn mhl_supported_algorithm(name : String) -> ((Bytes) -> String)? {
  match name {
    "crc32" => Some(crc32_hex)
    "md5" => Some(md5_hex)
    "sha1" => Some(sha1_hex)
    "sha256" => Some(sha256_hex)
    "xxh64" => Some(fn(data) { xxh64_hex(data) })
    _ => None
  }
}

///|
/// 路径归一（只做写法归一，不改大小写、不解析 `..`）：`\` → `/`，去掉重复的前导 `./`，去首尾空白。
fn mhl_normalize_path(path : String) -> String {
  let unified = path.trim().replace_all(old="\\", new="/").to_owned()
  let mut p = unified
  let mut changed = true
  while changed {
    changed = false
    if p.has_prefix("./") {
      p = p[2:].to_owned()
      changed = true
    }
  }
  p
}

///|
/// 解析 MHL 清单：Classic MHL v1.1（`<hashlist version="1.1">`）与 ASC MHL v2.0（`urn:ASC:MHL:v2.0`）。
///
/// 根元素本地名须是 `hashlist`（或 v2.0 的 `mhl`），否则 `Err`；`version` 属性缺失 → `Err`。
/// v1.1：根下 `<creatorinfo>`（`name` / `creationdate`）与 `<hash>`（`<file>`、`<size>`、哈希子节点）；
/// v2.0：`<hashes>` 下 `<hash>`（`<path size="…">` 或 `<hash size="…">` 文本为路径），`<directory>` / `<ignore>` / `<chain>`
/// 原样记入清单。哈希节点名即算法名（小写）：`xxhash64be` → `xxh64` 原样，`xxhash64` → `xxh64` 并把小端写法反转成标准大端，
/// 其它（`md5` / `sha1` / `sha256` / `crc32` / `xxh64` / `c4` / `xxh128` …）保留原名。缺路径或缺哈希的条目跳过；空清单合法。
pub fn parse_mhl(xml_text : String) -> Result[MhlManifest, String] {
  let root = match mhl_x_parse(xml_text) {
    Some(r) => r
    None => return Err("MHL：XML 结构无法解析")
  }
  if !(root.name is ("hashlist" | "mhl")) {
    return Err(
      "MHL：根元素不是 <hashlist> / <mhl>，而是 <\{root.name}>",
    )
  }
  let version = match root.attr("version") {
    Some(v) => v
    None => return Err("MHL：根元素缺少 version 属性")
  }
  let mut creator_tool : String? = None
  let mut creation_date : String? = None
  let mut base_directory : String? = None
  let ignore_patterns : Array[String] = []
  let chain_refs : Array[String] = []
  let entries : Array[MhlHashEntry] = []
  // 生成日期：根属性 createStartDate / creationDate
  creation_date = match root.attr("createstartdate") {
    Some(v) => Some(v)
    None => root.attr("creationdate")
  }
  for child in root.children {
    if child.name is ("creatorinfo" | "creator" | "generator") {
      creator_tool = child.child_text("name")
      if creation_date is None {
        creation_date = match child.child_text("creationdate") {
          Some(v) => Some(v)
          None =>
            match child.child_text("date") {
              Some(v) => Some(v)
              None => child.child_text("builddate")
            }
        }
      }
    } else if child.name is "directory" {
      base_directory = Some(child.text)
      if child.text is "" {
        base_directory = child.attr("path")
      }
    } else if child.name is "ignore" {
      for rule in child.children {
        if !(rule.text is "") {
          ignore_patterns.push(rule.text)
        }
      }
      if !(child.text is "") {
        ignore_patterns.push(child.text)
      }
    } else if child.name is "chain" {
      for link in child.children {
        let link_path = match link.child_text("path") {
          Some(v) => Some(v)
          None => link.attr("path")
        }
        match link_path {
          Some(p) => chain_refs.push(p)
          None => ()
        }
      }
    }
  }
  // 条目：递归收集所有 <hash>
  mhl_collect_entries(root, entries)
  Ok({
    version,
    creator_tool,
    creation_date,
    base_directory,
    ignore_patterns,
    chain_refs,
    entries,
  })
}

///|
/// 深度优先收集 `<hash>`：路径 = `<path>` / `<file>` 文本或 `<hash>` 自身文本；大小 = `size` 属性或 `<size>` 文本；
/// 其余子元素按节点名当哈希。
fn mhl_collect_entries(elem : XmlElement, out : Array[MhlHashEntry]) -> Unit {
  if elem.name is "hash" {
    mhl_parse_hash_element(elem, out)
  }
  for child in elem.children {
    mhl_collect_entries(child, out)
  }
}

///|
fn mhl_parse_hash_element(hash : XmlElement, out : Array[MhlHashEntry]) -> Unit {
  let path_elem = match hash.child("path") {
    Some(p) => Some(p)
    None => hash.child("file")
  }
  let path_raw = match path_elem {
    Some(p) => if p.text is "" { hash.text } else { p.text }
    None => hash.text
  }
  let path = path_raw.trim().to_owned()
  if path is "" {
    return
  }
  let mut size : Int64? = None
  match path_elem {
    Some(p) => size = p.attr("size").bind(mhl_parse_int64)
    None => ()
  }
  if size is None {
    size = hash.attr("size").bind(mhl_parse_int64)
  }
  if size is None {
    size = hash.child_text("size").bind(mhl_parse_int64)
  }
  for child in hash.children {
    if child.name
      is ("path" | "file" | "size" | "lastmodificationdate" | "hashsize") {
      continue
    }
    let value = child.text.to_lower().trim().to_owned()
    if value is "" {
      continue
    }
    let (algorithm, hex_value) = mhl_normalize_algorithm(child.name, value)
    out.push({
      file_path: path,
      expected_size: size,
      algorithm,
      expected_hex: hex_value,
    })
  }
}

///|
/// 节点名 → (算法名, 哈希)：`xxhash64be` → `xxh64` 原样；`xxhash64` → `xxh64` 并反转字节序写法；其它保留小写节点名。
fn mhl_normalize_algorithm(name : String, value : String) -> (String, String) {
  match name {
    "xxhash64be" => ("xxh64", value)
    "xxhash64" => ("xxh64", mhl_swap_hex_endian(value))
    _ => (name, value)
  }
}

///|
/// 十六进制串按字节对反转（`0123456789abcdef` → `efcdab8967452301`）；长度不是 16 或含非十六进制字符 → 原样返回。
fn mhl_swap_hex_endian(value : String) -> String {
  if value.length() != 16 {
    return value
  }
  for ch in value {
    if !(ch is ('0'..<='9') || ch is ('a'..<='f')) {
      return value
    }
  }
  let out = StringBuilder()
  let bytes = [
    value[14:16].to_owned(),
    value[12:14].to_owned(),
    value[10:12].to_owned(),
    value[8:10].to_owned(),
    value[6:8].to_owned(),
    value[4:6].to_owned(),
    value[2:4].to_owned(),
    value[0:2].to_owned(),
  ]
  for pair in bytes {
    out.write_string(pair)
  }
  out.to_string()
}

///|
/// 纯内存核对：`files` 是（路径, 字节）表。清单条目按归一路径找第一个同名文件：
/// 找不到 → `missing_file`；算法不支持 → `unsupported_algorithm`；清单写了大小且不等 → `size_mismatch`（不再算哈希）；
/// 哈希不等 → `hash_mismatch`；否则 `matched`。文件表里没被任何条目引用的文件各出一条 `extra_file`。
pub fn verify_mhl_memory(
  manifest : MhlManifest,
  files : Array[(String, Bytes)],
) -> MhlVerifyReport {
  let checks : Array[MhlFileCheck] = []
  let mut matched = 0
  let mut mismatch = 0
  let mut missing = 0
  let mut unsupported = 0
  let used : Array[Int32] = []
  // (原始路径, 归一路径, 字节)：匹配用归一路径，报告里写原始路径
  let normalized_files : Array[(String, String, Bytes)] = []
  for pair in files {
    normalized_files.push((pair.0, mhl_normalize_path(pair.0), pair.1))
  }
  for entry in manifest.entries {
    let wanted = mhl_normalize_path(entry.file_path)
    let mut found : Int32? = None
    for i, pair in normalized_files {
      if found is None && pair.1 == wanted {
        found = Some(i)
      }
    }
    match found {
      None => {
        missing += 1
        checks.push({
          file_path: entry.file_path,
          algorithm: entry.algorithm,
          expected_size: entry.expected_size,
          actual_size: None,
          size_match: None,
          expected_hex: entry.expected_hex,
          actual_hex: None,
          status: "missing_file",
        })
      }
      Some(index) => {
        if !used.exists(fn(u) { u == index }) {
          used.push(index)
        }
        let data = normalized_files[index].2
        let actual_size = data.length().to_int64()
        let size_match = match entry.expected_size {
          Some(expected) => Some(expected == actual_size)
          None => None
        }
        if size_match is Some(false) {
          mismatch += 1
          checks.push({
            file_path: entry.file_path,
            algorithm: entry.algorithm,
            expected_size: entry.expected_size,
            actual_size: Some(actual_size),
            size_match,
            expected_hex: entry.expected_hex,
            actual_hex: None,
            status: "size_mismatch",
          })
        } else {
          match mhl_supported_algorithm(entry.algorithm) {
            None => {
              unsupported += 1
              checks.push({
                file_path: entry.file_path,
                algorithm: entry.algorithm,
                expected_size: entry.expected_size,
                actual_size: Some(actual_size),
                size_match,
                expected_hex: entry.expected_hex,
                actual_hex: None,
                status: "unsupported_algorithm",
              })
            }
            Some(hash_fn) => {
              let actual_hex = hash_fn(data)
              if actual_hex == entry.expected_hex {
                matched += 1
                checks.push({
                  file_path: entry.file_path,
                  algorithm: entry.algorithm,
                  expected_size: entry.expected_size,
                  actual_size: Some(actual_size),
                  size_match,
                  expected_hex: entry.expected_hex,
                  actual_hex: Some(actual_hex),
                  status: "matched",
                })
              } else {
                mismatch += 1
                checks.push({
                  file_path: entry.file_path,
                  algorithm: entry.algorithm,
                  expected_size: entry.expected_size,
                  actual_size: Some(actual_size),
                  size_match,
                  expected_hex: entry.expected_hex,
                  actual_hex: Some(actual_hex),
                  status: "hash_mismatch",
                })
              }
            }
          }
        }
      }
    }
  }
  let mut extra = 0
  for i, pair in normalized_files {
    if !used.exists(fn(u) { u == i }) {
      extra += 1
      checks.push({
        file_path: pair.0,
        algorithm: "",
        expected_size: None,
        actual_size: Some(pair.2.length().to_int64()),
        size_match: None,
        expected_hex: "",
        actual_hex: None,
        status: "extra_file",
      })
    }
  }
  let total = manifest.entries.length()
  {
    manifest_version: manifest.version,
    total_entries: total,
    matched_count: matched,
    mismatch_count: mismatch,
    missing_count: missing,
    unsupported_count: unsupported,
    extra_count: extra,
    all_verified: total > 0 && matched == total,
    checks,
  }
}

///|
/// 清单的 JSON：顶层字段按声明顺序，条目数组每项 `file_path` / `expected_size` / `algorithm` / `expected_hex`。
pub impl @json.ToJson for MhlManifest with fn to_json(self) {
  mhl_json_object([
    ("version", @json.Json::string(self.version)),
    ("creator_tool", mhl_json_opt(self.creator_tool)),
    ("creation_date", mhl_json_opt(self.creation_date)),
    ("base_directory", mhl_json_opt(self.base_directory)),
    ("ignore_patterns", mhl_json_str_array(self.ignore_patterns)),
    ("chain_refs", mhl_json_str_array(self.chain_refs)),
    ("entries", @json.Json::array(self.entries.map(ToJson::to_json))),
  ])
}

///|
pub extend MhlManifest with @json.ToJson::{to_json}

///|
/// 核对报告的 JSON。
pub impl @json.ToJson for MhlVerifyReport with fn to_json(self) {
  mhl_json_object([
    ("manifest_version", @json.Json::string(self.manifest_version)),
    ("total_entries", mhl_json_i32(self.total_entries)),
    ("matched_count", mhl_json_i32(self.matched_count)),
    ("mismatch_count", mhl_json_i32(self.mismatch_count)),
    ("missing_count", mhl_json_i32(self.missing_count)),
    ("unsupported_count", mhl_json_i32(self.unsupported_count)),
    ("extra_count", mhl_json_i32(self.extra_count)),
    ("all_verified", @json.Json::boolean(self.all_verified)),
    ("checks", @json.Json::array(self.checks.map(ToJson::to_json))),
  ])
}

///|
pub extend MhlVerifyReport with @json.ToJson::{to_json}

///|
/// JSON 文本；`indent` 是缩进空格数，缺省 2。
pub fn MhlVerifyReport::to_json_string(
  self : MhlVerifyReport,
  indent~ : Int32 = 2,
) -> String {
  ToJson::to_json(self).stringify(indent~)
}

///|
/// 条目的 JSON；`expected_size` 为 `null` 或 Int64 数字。
pub impl @json.ToJson for MhlHashEntry with fn to_json(self) {
  mhl_json_object([
    ("file_path", @json.Json::string(self.file_path)),
    ("expected_size", mhl_json_opt_i64(self.expected_size)),
    ("algorithm", @json.Json::string(self.algorithm)),
    ("expected_hex", @json.Json::string(self.expected_hex)),
  ])
}

///|
pub extend MhlHashEntry with @json.ToJson::{to_json}

///|
/// 单条核对结果的 JSON。
pub impl @json.ToJson for MhlFileCheck with fn to_json(self) {
  mhl_json_object([
    ("file_path", @json.Json::string(self.file_path)),
    ("algorithm", @json.Json::string(self.algorithm)),
    ("expected_size", mhl_json_opt_i64(self.expected_size)),
    ("actual_size", mhl_json_opt_i64(self.actual_size)),
    ("size_match", mhl_json_opt_bool(self.size_match)),
    ("expected_hex", @json.Json::string(self.expected_hex)),
    ("actual_hex", mhl_json_opt(self.actual_hex)),
    ("status", @json.Json::string(self.status)),
  ])
}

///|
pub extend MhlFileCheck with @json.ToJson::{to_json}

///|
fn mhl_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
fn mhl_json_opt(value : String?) -> @json.Json {
  match value {
    Some(text) => @json.Json::string(text)
    None => @json.null
  }
}

///|
fn mhl_json_str_array(values : Array[String]) -> @json.Json {
  @json.Json::array(values.map(@json.Json::string))
}

///|
fn mhl_json_i32(value : Int32) -> @json.Json {
  @json.Json::number(value.to_int64().to_double())
}

///|
/// Int64 原样写成 JSON 数字（不经 Double 丢精度）。
fn mhl_json_i64(value : Int64) -> @json.Json {
  @json.Json::number(value.to_double(), repr=value.to_string())
}

///|
fn mhl_json_opt_i64(value : Int64?) -> @json.Json {
  match value {
    Some(n) => mhl_json_i64(n)
    None => @json.null
  }
}

///|
fn mhl_json_opt_bool(value : Bool?) -> @json.Json {
  match value {
    Some(b) => @json.Json::boolean(b)
    None => @json.null
  }
}
