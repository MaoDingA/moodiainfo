///|
// r8a_cli.mbt — 三个子包的命令行接线：标签块（`--tags`）、编码 / 字幕码流（`--codecs`）、目录包（`--package`）。
// 只在本组选项明确出现时进入（parse → run），否则回落旧分发；`--` 之后的参数一律当路径；选项名与取值大小写不敏感。
// 输入：整文件读入内存（上限 64 MiB）后交给子包的同步纯函数；目录包递归枚举（深度 / 条目 / 字节都有上限）。
// 退出码：参数错 / 互斥 / 目录不存在 2；文件打不开 / 读失败 / 未识别格式 1；成功 0。

///|
/// 目录包扫描的剩余字节预算
priv struct R8aBudget {
  mut left : Int64
}

///|
/// 目录包扫描的累计条目计数与跳过数（符号链接 / 非常规文件 / 取不到类型）
priv struct R8aCounter {
  mut count : Int32
  mut skipped : Int32
}

///|
/// 子包文件读入上限（与 CodecLimits::default().max_bytes 同值）
let r8a_file_max : Int64 = 67108864L

///|
/// 目录包：递归深度 / 条目总数 / 单文件取字节上限 / 总取字节上限
let r8a_pkg_max_depth : Int32 = 4

///|
let r8a_pkg_max_entries : Int32 = 1024

///|
let r8a_pkg_file_max : Int64 = 4194304L

///|
let r8a_pkg_total_max : Int64 = 33554432L

///|
let r8a_items_max : Int32 = 1000000

///|
struct R8AOpts {
  /// `tags` / `codecs` / `package`
  mut mode : String
  mut format : String
  mut max_items : Int32
  /// `--` 之前的路径
  rest : Array[String]
  /// `--` 之后的路径
  rest_after_ddash : Array[String]
  /// `--` 是否出现
  mut has_ddash : Bool
}

///|
fn r8a_opts_default() -> R8AOpts {
  {
    mode: "",
    format: "text",
    max_items: @codecs.CodecLimits::default().max_items,
    rest: [],
    rest_after_ddash: [],
    has_ddash: false,
  }
}

///|
fn r8a_usage() -> String {
  let lines = StringBuilder()
  lines.write_string(
    "用法：moodiainfo --tags [--tags-format=text|json] <文件>...        标签块（ID3v1 / ID3v2 / APEv2 / Lyrics3 / FLAC VorbisComment）\n",
  )
  lines.write_string(
    "      moodiainfo --codecs [--codecs-format=text|json] [--codecs-max-items=1..1000000] <文件>...   编码 / 字幕码流（WavPack / Monkey's Audio / DSD / AMR / PGS / VobSub 索引）\n",
  )
  lines.write_string(
    "      moodiainfo --package [--package-format=text|json] <目录>          目录包（Blu-ray / DVD-Video / P2 / XDCAM）\n",
  )
  lines.write_string(
    "三种模式两两互斥，也不与 --json / --disc / --standard / --trace 等其它组组合",
  )
  lines.to_string()
}

///|
/// 取值：`--opt=v` 或 `--opt v`；大小写不敏感；缺值 → None
fn r8a_take_value(
  args : Array[String],
  index : Int32,
  inline : String?,
) -> Result[String, String] {
  match inline {
    Some(v) => Ok(v)
    None =>
      if index + 1 < args.length() {
        Ok(args[index + 1])
      } else {
        Err("选项缺取值：\{args[index]}")
      }
  }
}

///|
fn r8a_split_opt(arg : String) -> (String, String?) {
  let eq = r8a_find_char(arg, '=')
  match eq {
    Some(i) => (arg[0:i].to_owned(), Some(arg[i + 1:].to_owned()))
    None => (arg, None)
  }
}

///|
fn r8a_find_char(s : String, c : Char) -> Int32? {
  let mut i = 0
  let n = s.length()
  while i < n {
    if s[i].to_int() == c.to_int() {
      return Some(i)
    }
    i += 1
  }
  None
}

///|
/// 本组的格式选项归一：text / json；其它 → Err
fn r8a_format(opt : String, v : String) -> Result[String, String] {
  let low = v.to_lower()
  if low == "text" || low == "json" {
    Ok(low)
  } else {
    Err("\{opt} 取值非法：\{single_line(v)}（须是 text 或 json）")
  }
}

///|
/// 本组七个选项名（小写）
fn r8a_is_group_flag(low : String) -> Bool {
  low == "--tags" ||
  low == "--codecs" ||
  low == "--package" ||
  low == "--tags-format" ||
  low == "--codecs-format" ||
  low == "--package-format" ||
  low == "--codecs-max-items"
}

///|
/// 从 `from` 起向后找本组标志（`--` 之前的才算选项）；找到返回其小写名
fn r8a_group_flag_ahead(args : Array[String], from : Int32) -> String? {
  let mut j = from
  let n = args.length()
  while j < n {
    let a = args[j]
    if a == "--" {
      return None
    }
    if a.has_prefix("--") {
      let low = r8a_split_opt(a).0.to_lower()
      if r8a_is_group_flag(low) {
        return Some(low)
      }
    }
    j += 1
  }
  None
}

///|
fn r8a_group_name(flag : String) -> String {
  if flag.has_prefix("--tags") {
    "--tags"
  } else if flag.has_prefix("--codecs") {
    "--codecs"
  } else {
    "--package"
  }
}

///|
/// 其它组的选项名（用于互斥提示）
fn r8a_foreign_group(arg : String) -> String? {
  let name = r8a_split_opt(arg).0
  let low = name.to_lower()
  if low == "--json" ||
    low == "--disc" ||
    low == "--output" ||
    low == "--language" ||
    low == "--full" ||
    low == "--inform" ||
    low == "--parsespeed" {
    Some("--json / --disc 等旧分发")
  } else if low.has_prefix("--standard") ||
    low.has_prefix("--lang") ||
    low.has_prefix("--template") ||
    low.has_prefix("--trace") {
    Some("--standard / --lang / --template / --trace 组")
  } else if low == "--spec" || low == "--compare" || low == "--batch" {
    Some("--spec / --compare / --batch 组")
  } else {
    None
  }
}

///|
/// 解析：只有 `--tags` / `--codecs` / `--package` 出现才进本组；其余返回 None 回落旧分发
fn r8a_parse(args : Array[String]) -> Result[R8AOpts?, String] {
  let o = r8a_opts_default()
  let mut seen_mode = false
  let mut seen_tags_fmt = false
  let mut seen_codecs_fmt = false
  let mut seen_pkg_fmt = false
  let mut seen_items = false
  let mut i = 0
  let n = args.length()
  let mut consumed_next = false
  while i < n {
    let arg = args[i]
    if consumed_next {
      consumed_next = false
      i += 1
      continue
    }
    if o.has_ddash {
      let _ = o.rest_after_ddash.push(arg)
      i += 1
      continue
    }
    if arg == "--" {
      o.has_ddash = true
      i += 1
      continue
    }
    if !arg.has_prefix("--") {
      let _ = o.rest.push(arg)
      i += 1
      continue
    }
    let (name, inline) = r8a_split_opt(arg)
    let low = name.to_lower()
    if low == "--tags" || low == "--codecs" || low == "--package" {
      let mode = if low == "--tags" {
        "tags"
      } else if low == "--codecs" {
        "codecs"
      } else {
        "package"
      }
      if seen_mode && o.mode != mode {
        return Err(
          "--tags / --codecs / --package 互斥：不能同时给 --\{o.mode} 与 --\{mode}",
        )
      }
      o.mode = mode
      seen_mode = true
      i += 1
      continue
    }
    if low == "--tags-format" ||
      low == "--codecs-format" ||
      low == "--package-format" {
      let v = match r8a_take_value(args, i, inline) {
        Ok(x) => x
        Err(m) => return Err(m)
      }
      let fmt = match r8a_format(low, v) {
        Ok(x) => x
        Err(m) => return Err(m)
      }
      match low {
        "--tags-format" => seen_tags_fmt = true
        "--codecs-format" => seen_codecs_fmt = true
        _ => seen_pkg_fmt = true
      }
      o.format = fmt
      if inline is None {
        consumed_next = true
      }
      i += 1
      continue
    }
    if low == "--codecs-max-items" {
      let v = match r8a_take_value(args, i, inline) {
        Ok(x) => x
        Err(m) => return Err(m)
      }
      match r8a_parse_count(v) {
        Some(c) => o.max_items = c
        None =>
          return Err(
            "--codecs-max-items 取值非法：\{single_line(v)}（须是 1..\{r8a_items_max} 的整数）",
          )
      }
      seen_items = true
      if inline is None {
        consumed_next = true
      }
      i += 1
      continue
    }
    // 未出现本组模式：向后扫一遍（遇 `--` 停，之后是路径）——后面也没有本组标志才回落，保证旧命令零变化；
    // 后面出现了本组标志 → 对称互斥（与"本组在前、旧组在后"同样退 2）
    if !seen_mode {
      match r8a_group_flag_ahead(args, i + 1) {
        Some(flag) =>
          return Err(
            "\{single_line(arg)} 不与 \{r8a_group_name(flag)} 组合（本组与旧分发 / 其它组互斥）",
          )
        None => ()
      }
      return Ok(None)
    }
    // 已命中本组：其它组的选项报互斥，未知选项报非法
    match r8a_foreign_group(arg) {
      Some(group) => return Err("--\{o.mode} 不与 \{group} 组合")
      None =>
        return Err(
          "未知选项：\{single_line(arg)}（本组只有 --tags / --codecs / --package 及其取值）",
        )
    }
  }
  if !seen_mode {
    if seen_tags_fmt || seen_codecs_fmt || seen_pkg_fmt || seen_items {
      let which = if seen_tags_fmt {
        "--tags-format"
      } else if seen_codecs_fmt {
        "--codecs-format"
      } else if seen_pkg_fmt {
        "--package-format"
      } else {
        "--codecs-max-items"
      }
      return Err("\{which} 单独出现：须与对应模式一起给")
    }
    return Ok(None)
  }
  // 取值选项与模式对应：--tags-format 只配 --tags，以此类推
  if seen_tags_fmt && o.mode != "tags" {
    return Err("--tags-format 只与 --tags 组合")
  }
  if seen_codecs_fmt && o.mode != "codecs" {
    return Err("--codecs-format 只与 --codecs 组合")
  }
  if seen_pkg_fmt && o.mode != "package" {
    return Err("--package-format 只与 --package 组合")
  }
  if seen_items && o.mode != "codecs" {
    return Err("--codecs-max-items 只与 --codecs 组合")
  }
  if o.rest.is_empty() {
    return Err("--\{o.mode} 缺路径（用 --help 看用法）")
  }
  Ok(Some(o))
}

///|
fn r8a_parse_count(v : String) -> Int32? {
  if v.length() == 0 || v.length() > 9 {
    return None
  }
  let mut acc = 0L
  for c in v {
    let d = c.to_int()
    if d < 0x30 || d > 0x39 {
      return None
    }
    acc = acc * 10L + (d - 0x30).to_int64()
  }
  if acc < 1L || acc > r8a_items_max.to_int64() {
    None
  } else {
    Some(acc.to_int())
  }
}

///|
/// 整文件读入（不超过上限）；任何失败都报单行错误
async fn r8a_load_file(path : String) -> Result[Bytes, String] {
  try {
    let reader = @file.FileReader::open(path)
    defer reader.close()
    let length = reader.length()
    if length > r8a_file_max {
      return Err(
        "文件过大：\{single_line(path)}（上限 \{r8a_file_max} 字节）",
      )
    }
    let max_len = r8a_file_max.to_int()
    let len = @moodiainfo.readable_count(length~, at=0, len=max_len)
    Ok(reader.read_exactly(at=0, len~))
  } catch {
    (error : @moodiainfo.ReaderError) => Err(r4c_reader_error(error))
  }
}

///|
/// ID3v2 syncsafe 大小（4 字节，任一 > 0x7F → None）
fn r8a_syncsafe(d : Bytes, at~ : Int32) -> Int64? {
  let mut v = 0L
  for i in 0..<4 {
    let b = d[at + i].to_int64()
    if b > 0x7FL {
      return None
    }
    v = v * 128L + b
  }
  Some(v)
}

///|
/// 标签块分派（按文件位置：ID3v2 在头、FLAC VorbisComment 在头链、APEv2 / Lyrics3 / ID3v1 在尾）。
/// 每块附带它在文件里的绝对偏移——子包块内的 `offset` 是相对传入切片的，接入层负责换算成文件位置。
fn r8a_tags_blocks(data : Bytes) -> Array[(Int64, @tags.TagBlock)] {
  let n = data.length().to_int64()
  let out : Array[(Int64, @tags.TagBlock)] = []
  // ID3v2
  if n >= 10L && data[0] == 0x49 && data[1] == 0x44 && data[2] == 0x33 {
    match r8a_syncsafe(data, at=6) {
      Some(size) =>
        if 10L + size <= n {
          match @tags.parse_id3v2(data[0:(10L + size).to_int()].to_owned()) {
            Some(b) => out.push((0L, b))
            None => ()
          }
        }
      None => ()
    }
  }
  // FLAC VORBIS_COMMENT（metadata block type 4）：块内 offset 相对块体，文件位置 = p + 4
  if n >= 4L &&
    data[0] == 0x66 &&
    data[1] == 0x4C &&
    data[2] == 0x61 &&
    data[3] == 0x43 {
    let mut p = 4L
    let mut last = false
    while p + 4L <= n && !last {
      let h = data[p.to_int()].to_int64()
      last = (h & 0x80L) != 0L
      let btype = h & 0x7FL
      let blen = (data[(p + 1L).to_int()].to_int64() << 16) |
        (data[(p + 2L).to_int()].to_int64() << 8) |
        data[(p + 3L).to_int()].to_int64()
      if p + 4L + blen > n {
        break
      }
      if btype == 4L {
        match
          @tags.parse_vorbis_comment(
            data[(p + 4L).to_int():(p + 4L + blen).to_int()].to_owned(),
          ) {
          Some(b) => out.push((p + 4L, b))
          None => ()
        }
      }
      p = p + 4L + blen
    }
  }
  // APEv2：页脚在末 32 字节
  if n >= 32L {
    let f = (n - 32L).to_int()
    if data[f] == 0x41 &&
      data[f + 1] == 0x50 &&
      data[f + 2] == 0x45 &&
      data[f + 3] == 0x54 &&
      data[f + 4] == 0x41 &&
      data[f + 5] == 0x47 &&
      data[f + 6] == 0x45 &&
      data[f + 7] == 0x58 {
      let tag_size = data[f + 8].to_int64() |
        (data[f + 9].to_int64() << 8) |
        (data[f + 10].to_int64() << 16) |
        (data[f + 11].to_int64() << 24)
      let flags = data[f + 20].to_int64() |
        (data[f + 21].to_int64() << 8) |
        (data[f + 22].to_int64() << 16) |
        (data[f + 23].to_int64() << 24)
      let has_header = (flags & (1L << 31)) != 0L
      let start = n - tag_size - (if has_header { 32L } else { 0L })
      if tag_size >= 32L && start >= 0L && start < n {
        match @tags.parse_apev2(data[start.to_int():n.to_int()].to_owned()) {
          Some(b) => out.push((start, b))
          None => ()
        }
      }
    }
  }
  // Lyrics3：传文件尾（最多 128 KiB，可含 ID3v1）；块内 offset 相对切片
  if n >= 16L {
    let from = if n > 131072L { n - 131072L } else { 0L }
    match @tags.parse_lyrics3(data[from.to_int():n.to_int()].to_owned()) {
      Some(b) => out.push((from + b.offset, b))
      None => ()
    }
  }
  // ID3v1
  if n >= 128L {
    match @tags.parse_id3v1(data[(n - 128L).to_int():n.to_int()].to_owned()) {
      Some(b) => out.push((n - 128L, b))
      None => ()
    }
  }
  out
}

///|
fn r8a_tags_render(data : Bytes, format : String, path : String) -> String? {
  let blocks = r8a_tags_blocks(data)
  if blocks.is_empty() {
    return None
  }
  if format == "json" {
    // 外层记文件与每块的文件偏移；块本体原样来自子包（块内 offset 相对其传入片段）
    let arr : Array[@json.Json] = []
    for (file_offset, b) in blocks {
      let obj : Map[String, @json.Json] = Map([])
      obj["file_offset"] = @json.Json::number(
        file_offset.to_double(),
        repr=file_offset.to_string(),
      )
      obj["block"] = @tags.tags_to_json([b])
      arr.push(@json.Json::object(obj))
    }
    let top : Map[String, @json.Json] = Map([])
    top["schema_version"] = @json.Json::string(@tags.tags_schema_version)
    top["file"] = @json.Json::string(path)
    top["blocks"] = @json.Json::array(arr)
    Some(@json.Json::object(top).stringify(indent=2))
  } else {
    let sb = StringBuilder()
    for (file_offset, b) in blocks {
      sb.write_string("# file_offset=\{file_offset}\n")
      sb.write_string(@tags.tags_to_text([b]))
    }
    Some(sb.to_string())
  }
}

///|
fn r8a_codecs_render(
  data : Bytes,
  format : String,
  max_items : Int32,
) -> String? {
  if @codecs.detect_codec(data[:]) == "unknown" {
    return None
  }
  let report = @codecs.parse_codec(data, limits={
    max_items,
    max_bytes: r8a_file_max,
    max_line: 4096,
  })
  if format == "json" {
    Some(@codecs.codec_to_json_string(report))
  } else {
    Some(@codecs.codec_to_text(report))
  }
}

///|
fn r8a_package_render(
  paths : Array[String],
  files : Array[(String, Bytes)],
  format : String,
  skipped~ : Int32 = 0,
) -> String {
  let summary = @dir.summarize_package(paths, files)
  if format == "json" {
    // 子包的 package JSON 原样放在 "package" 下；接入层只补自己的事实（跳过的目录条目数）
    let top : Map[String, @json.Json] = Map([])
    top["schema_version"] = @json.Json::string(@dir.dir_schema_version)
    top["cli_skipped_entries"] = @json.Json::number(
      skipped.to_int64().to_double(),
      repr=skipped.to_string(),
    )
    top["package"] = @dir.package_to_json(summary)
    @json.Json::object(top).stringify(indent=2)
  } else {
    // 子包文本末尾不带换行：先补齐再追加，避免粘在最后一行
    let base = @dir.package_to_text(summary)
    let text = if base.has_suffix("\n") { base } else { base + "\n" }
    text + "cli_skipped_entries=\{skipped}\n"
  }
}

///|
/// 目录包：递归枚举（深度 / 条目 / 字节有上限），路径用 `/` 连接、不含首尾 `/`；≤ 上限的文件取字节
async fn r8a_scan_package_dir(
  root : String,
) -> Result[(Array[String], Array[(String, Bytes)], Int32), String] {
  let real = match dn_resolve_dir(root) {
    Ok(r) => r
    Err(e) => return Err(e.message())
  }
  let paths : Array[String] = []
  let files : Array[(String, Bytes)] = []
  let budget : R8aBudget = { left: r8a_pkg_total_max, }
  let counter : R8aCounter = { count: 0, skipped: 0, }
  match r8a_scan_dir(real, "", 0, paths, files, budget, counter) {
    Ok(_) => ()
    Err(m) => return Err(m)
  }
  paths.sort()
  Ok((paths, files, counter.skipped))
}

///|
/// 一次递归：符号链接 / 非常规文件 / 非目录一律跳过并计数；超限 → Err
async fn r8a_scan_dir(
  dir_path : String,
  rel : String,
  depth : Int32,
  paths : Array[String],
  files : Array[(String, Bytes)],
  budget : R8aBudget,
  counter : R8aCounter,
) -> Result[Unit, String] {
  if depth > r8a_pkg_max_depth {
    return Ok(())
  }
  let dir = @fs.opendir(dir_path) catch {
    error =>
      return Err(
        "打不开目录：\{single_line(dir_path)}（\{dn_err_text(error)}）",
      )
  }
  defer dir.close()
  let mut i = 0
  while i < r8a_pkg_max_entries {
    match dir.next() {
      None => break
      Some(entry) => {
        counter.count += 1
        if counter.count > r8a_pkg_max_entries {
          return Err("目录条目超过上限 \{r8a_pkg_max_entries}")
        }
        let full = "\{dir_path}/\{entry.name}"
        let child_rel = if rel.is_empty() {
          entry.name
        } else {
          "\{rel}/\{entry.name}"
        }
        // 取不到类型按 Unknown 处理：只跳过当前条目并计数，不中断整层枚举
        let k = @fs.kind(full, follow_symlink=false) catch { _ => @fs.Unknown }
        if k is @fs.Directory {
          match
            r8a_scan_dir(
              full,
              child_rel,
              depth + 1,
              paths,
              files,
              budget,
              counter,
            ) {
            Ok(_) => ()
            Err(m) => return Err(m)
          }
        } else if k is @fs.Regular {
          let _ = paths.push(child_rel)
          match r8a_read_small(full, entry.name, dir, budget) {
            Ok(Some(bytes)) => files.push((child_rel, bytes))
            Ok(None) => ()
            Err(m) => return Err(m)
          }
        } else {
          // 符号链接 / 管道 / 设备 / 取不到类型：只跳过当前条目并计数
          counter.skipped += 1
        }
      }
    }
    i += 1
  }
  Ok(())
}

///|
/// 读一个 ≤ 上限的常规文件；超过上限或预算不够 → 不取字节（路径仍列出）
async fn r8a_read_small(
  full : String,
  name : String,
  dir : @fs.Directory,
  budget : R8aBudget,
) -> Result[Bytes?, String] {
  let file = dir.open(name, mode=@fs.ReadOnly) catch {
    error =>
      return Err(
        "打不开文件：\{single_line(full)}（\{dn_err_text(error)}）",
      )
  }
  defer file.close()
  let size = file.size()
  if size > r8a_pkg_file_max || size > budget.left {
    return Ok(None)
  }
  if size == 0L {
    return Ok(Some(b""))
  }
  let want = size.to_int()
  let buf : FixedArray[Byte] = FixedArray::make(want, b'\x00')
  match dn_read_full(buf, view => file.read_into(view)) {
    Ok(got) => {
      budget.left = budget.left - got.to_int64()
      Ok(Some(buf.unsafe_reinterpret_as_bytes()[:got].to_owned()))
    }
    Err(m) => Err("读取失败：\{single_line(full)}（\{m}）")
  }
}

///|
async fn r8a_run(
  o : R8AOpts,
  out : (String) -> Unit,
  err : (String) -> Unit,
) -> Int32 {
  let all = o.rest + o.rest_after_ddash
  let mut failed = false
  if o.mode == "package" {
    // 目录包：只认一个目录；多了 → 用法错（退出码 2）
    if all.length() != 1 {
      err(r8a_usage())
      return 2
    }
    match r8a_scan_package_dir(all[0]) {
      Ok((paths, files, skipped)) =>
        out(r8a_package_render(paths, files, o.format, skipped~))
      Err(message) => {
        err("\{single_line(all[0])}: \{single_line(message)}")
        return 2
      }
    }
    return 0
  }
  for path in all {
    match r8a_load_file(path) {
      Ok(bytes) => {
        let rendered = if o.mode == "tags" {
          r8a_tags_render(bytes, o.format, path)
        } else {
          r8a_codecs_render(bytes, o.format, o.max_items)
        }
        match rendered {
          Some(text) => out(text)
          None => {
            if o.mode == "tags" {
              err(
                "\{single_line(path)}: 未识别的标签块（ID3v1 / ID3v2 / APEv2 / Lyrics3 / FLAC VorbisComment 都没有）",
              )
            } else {
              err(
                "\{single_line(path)}: 未识别的编码格式（WavPack / Monkey's Audio / DSD / AMR / PGS / VobSub 索引之外）",
              )
            }
            failed = true
          }
        }
      }
      Err(message) => {
        err("\{single_line(path)}: \{single_line(message)}")
        failed = true
      }
    }
  }
  if failed {
    1
  } else {
    0
  }
}
