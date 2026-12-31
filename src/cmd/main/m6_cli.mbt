///|
// m6_cli.mbt — 规范检查 / 两文件对比 / 目录批量盘点的命令行入口。
// 只有在 `--` 之前明确出现 --spec / --compare / --batch 之一才进这里；其余一切走旧分发（零变化）。
// 可与 --Output=Text|JSON|CSV|HTML|XML、--Language=zh|en、--Full、--ParseSpeed 组合；--Inform 与三者不组合（回 2）。
// 退出码：--spec 全部通过且至少 1 个文件 → 0，任一未通过 / 读取失败 → 1，参数缺失 / 空目标 / 坏规范 → 2；
//        --compare 事实完全一致 → 0，有差异 / 读取失败 → 1，参数个数错 → 2；
//        --batch 目录不可读 → 1，参数个数错 → 2（盘点只报事实，不判定）。
// 只产出事实，不建议、不评分、不下结论。

///|
/// 规范检查 / 两文件对比 / 目录盘点的入口参数：mode = spec / compare / batch；spec_path 只在 spec 模式；shared 为复用的通用选项
struct M6Opts {
  mode : String
  spec_path : String?
  shared : M5Opts
}

///|
/// 解析：返回 None 表示没有本组选项（调用方走旧分发）
fn m6_parse(args : Array[String]) -> Result[M6Opts?, String] {
  let mut spec_path : String? = None
  let mut has_spec = false
  let mut has_compare = false
  let mut has_batch = false
  let mut has_inform = false
  let shared : Array[String] = []
  let mut i = 0
  let mut stop = false
  while i < args.length() {
    let a = args[i]
    if stop {
      shared.push(a)
      i += 1
      continue
    }
    if a == "--" {
      stop = true
      shared.push(a)
      i += 1
      continue
    }
    if a == "--Inform" || a.has_prefix("--Inform=") {
      has_inform = true
      shared.push(a)
      i += 1
      continue
    }
    if a == "--spec" || a.has_prefix("--spec=") {
      if has_spec {
        return Err("--spec 只给一次")
      }
      has_spec = true
      if a.has_prefix("--spec=") {
        spec_path = Some(a[7:].to_owned())
      } else {
        if i + 1 >= args.length() {
          return Err("--spec 须给规范 JSON 路径")
        }
        i += 1
        spec_path = Some(args[i])
      }
      if spec_path.unwrap().length() == 0 {
        return Err("--spec 须给规范 JSON 路径")
      }
      i += 1
      continue
    }
    if a == "--compare" {
      if has_compare || has_batch {
        return Err("--compare 不与 --batch 组合，且只给一次")
      }
      has_compare = true
      i += 1
      continue
    }
    if a == "--batch" {
      if has_batch || has_compare {
        return Err("--batch 不与 --compare 组合，且只给一次")
      }
      has_batch = true
      i += 1
      continue
    }
    shared.push(a)
    i += 1
  }
  if !has_spec && !has_compare && !has_batch {
    return Ok(None)
  }
  if has_inform {
    return Err("--Inform 不与 --spec / --compare / --batch 组合")
  }
  if has_compare && has_spec {
    return Err("--compare 不与 --spec 组合")
  }
  let o = match m5_parse(shared) {
    Err(e) => return Err(e)
    Ok(o) => o
  }
  if o.inform is Some(_) {
    return Err("--Inform 不与 --spec / --compare / --batch 组合")
  }
  let mode = if has_compare {
    "compare"
  } else if has_spec && has_batch {
    "spec_batch"
  } else if has_spec {
    "spec"
  } else {
    "batch"
  }
  match mode {
    "spec" =>
      if o.rest.is_empty() {
        return Err(
          "--spec 须给至少一个目标文件，或与 --batch 组合给一个目录",
        )
      }
    "spec_batch" =>
      if o.rest.length() != 1 {
        return Err("--spec --batch 须恰好给一个目录")
      }
    "compare" =>
      if o.rest.length() != 2 {
        return Err("--compare 须恰好给两个文件路径")
      }
    "batch" =>
      if o.rest.length() != 1 {
        return Err("--batch 须恰好给一个目录")
      }
    _ => ()
  }
  Ok(Some({ mode, spec_path, shared: o, }))
}

///|
/// 中英标签（本组自有词；其它键透传）
fn m6_label(key : String, lang : String) -> String {
  let en = lang == "en"
  match key {
    "spec" => if en { "Spec check" } else { "规范检查" }
    "compare" => if en { "Compare" } else { "两文件对比" }
    "inventory" => if en { "Inventory" } else { "目录盘点" }
    "file" => if en { "File" } else { "文件" }
    "summary" => if en { "Summary" } else { "汇总" }
    "spec_id" => if en { "Spec id" } else { "规范 id" }
    "spec_version" => if en { "Spec version" } else { "规范版本" }
    "spec_name" => if en { "Spec name" } else { "规范名称" }
    "passed" => if en { "Passed" } else { "通过" }
    "passed_count" => if en { "Passed count" } else { "通过项数" }
    "failed_count" => if en { "Failed count" } else { "未通过项数" }
    "file_count" => if en { "Files checked" } else { "检查文件数" }
    "read_error_count" => if en { "Read errors" } else { "读取失败数" }
    "left_path" => if en { "Left" } else { "左文件" }
    "right_path" => if en { "Right" } else { "右文件" }
    "identical" => if en { "Identical" } else { "完全一致" }
    "equal_count" => if en { "Equal count" } else { "相同项数" }
    "diff_count" => if en { "Diff count" } else { "差异项数" }
    "files_total" => if en { "Files scanned" } else { "扫描文件数" }
    "files_recognized" => if en { "Recognized" } else { "已识别文件数" }
    "files_unknown" =>
      if en {
        "Unknown format"
      } else {
        "未知格式文件数"
      }
    "total_bytes" => if en { "Total bytes" } else { "总字节数" }
    "size" => if en { "Size" } else { "大小" }
    "video_width" => if en { "Video width" } else { "视频宽" }
    "video_height" => if en { "Video height" } else { "视频高" }
    "frame_rate" => if en { "Frame rate" } else { "帧率" }
    "video_codec" => if en { "Video codec" } else { "视频编码" }
    "audio_codec" => if en { "Audio codec" } else { "音频编码" }
    "audio_sample_rate" =>
      if en {
        "Audio sample rate"
      } else {
        "音频采样率"
      }
    "audio_channels" => if en { "Audio channels" } else { "音频声道" }
    "error" => if en { "Error" } else { "读取错误" }
    "none" => if en { "(absent)" } else { "（缺证）" }
    _ => m5_label(key, lang)
  }
}

///|
/// 事实行 → 文本（节变化打印节标题；通用标签中英）
fn m6_text(items : Array[(String, Array[Fact])], lang : String) -> String {
  let out = StringBuilder()
  let mut first = true
  for (title, facts) in items {
    if first {
      first = false
    } else {
      out <+ "\n"
    }
    out <+ "\{single_line(title)}"
    let mut section = ""
    let mut index = -1
    for f in facts {
      if f.section != section {
        section = f.section
        index = -1
        out <+ "\n  \{m6_label(section, lang)}"
      }
      if f.section != "summary" &&
        f.section != "spec" &&
        f.section != "compare" &&
        f.section != "inventory" &&
        f.track_index != index {
        index = f.track_index
        out <+ "\n  \{m6_label(section, lang)} #\{index}"
      }
      let v = if f.missing { m6_label("none", lang) } else { f.value }
      out <+ "\n    \{m6_label(f.field, lang)}: \{single_line(v)}"
    }
  }
  out.to_string()
}

///|
async fn m6_read_text(path : String) -> Result[String, String] {
  Ok(@fs.read_text(path)) catch {
    e => Err("\{single_line(path)}: \{single_line(e.to_string())}")
  }
}

// ---------- 目录递归扫描 ----------

///|
priv struct M6Scan {
  files : Array[String]
  mut count : Int32
}

///|
/// 安全递归扫描：文件名稳定字典序、跳过 `.` 开头与符号链接、深度 ≤ 16、文件数 ≤ 4096
async fn m6_scan_dir(dir : String) -> Result[Array[String], String] {
  let scan = M6Scan::{ files: [], count: 0, }
  let root = dir
  match m6_walk(scan, root, 0) {
    Err(e) => Err(e)
    Ok(_) => {
      scan.files.sort()
      Ok(scan.files)
    }
  }
}

///|
async fn m6_walk(
  scan : M6Scan,
  dir : String,
  depth : Int32,
) -> Result[Unit, String] {
  if depth > 16 {
    return Ok(())
  }
  if scan.count > 4096 {
    return Ok(())
  }
  let names = @fs.readdir(
    dir,
    include_hidden=false,
    include_special=false,
    sort=true,
  ) catch {
    e => return Err("\{single_line(dir)}: \{single_line(e.to_string())}")
  }
  for name in names {
    if name.has_prefix(".") {
      continue
    }
    let full = "\{dir}/\{name}"
    let k = @fs.kind(full, follow_symlink=false) catch { _ => continue }
    if k is SymLink {
      continue
    }
    if k is Directory {
      match m6_walk(scan, full, depth + 1) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
    } else if k is Regular {
      scan.count += 1
      if scan.count <= 4096 {
        scan.files.push(full)
      }
    }
  }
  Ok(())
}

// ---------- 事实表 ----------

///|
fn m6_spec_facts(
  r : @spec.SpecCheckResult,
  spec : @spec.DeliverySpec,
  full~ : Bool,
) -> Array[Fact] {
  let facts : Array[Fact] = []
  facts.push(fact_other("spec", 0, "spec_id", Some(spec.id)))
  facts.push(fact_other("spec", 0, "spec_version", Some(spec.spec_version)))
  facts.push(fact_other("spec", 0, "spec_name", Some(spec.name)))
  facts.push(fact_other("spec", 0, "path", Some(r.path)))
  facts.push(
    fact_other(
      "spec",
      0,
      "passed",
      Some(if r.passed { "true" } else { "false" }),
    ),
  )
  facts.push(
    fact_other("spec", 0, "passed_count", Some(r.passed_count.to_string())),
  )
  facts.push(
    fact_other("spec", 0, "failed_count", Some(r.failed_count.to_string())),
  )
  let mut n = 0
  for ck in r.checks {
    if ck.passed && !full {
      continue
    }
    n += 1
    let actual = match ck.actual {
      Some(a) => a
      None => m6_label("none", "en")
    }
    let text = if ck.passed {
      "passed: expected=\{ck.expected}; actual=\{actual}"
    } else {
      "FAILED: expected=\{ck.expected}; actual=\{actual}"
    }
    facts.push(
      fact_other(
        "check",
        n,
        "\{ck.target}.\{ck.field} [\{ck.rule_id}]",
        Some(text),
      ),
    )
  }
  facts
}

///|
fn m6_compare_facts(d : @spec.DiffReport, full~ : Bool) -> Array[Fact] {
  let facts : Array[Fact] = []
  facts.push(fact_other("compare", 0, "left_path", Some(d.left_path)))
  facts.push(fact_other("compare", 0, "right_path", Some(d.right_path)))
  facts.push(
    fact_other(
      "compare",
      0,
      "identical",
      Some(if d.identical { "true" } else { "false" }),
    ),
  )
  facts.push(
    fact_other("compare", 0, "equal_count", Some(d.equal_count.to_string())),
  )
  facts.push(
    fact_other("compare", 0, "diff_count", Some(d.diff_count.to_string())),
  )
  let mut n = 0
  for e in d.entries {
    if e.identical && !full {
      continue
    }
    n += 1
    let l = match e.left {
      Some(x) => x
      None => m6_label("none", "en")
    }
    let r = match e.right {
      Some(x) => x
      None => m6_label("none", "en")
    }
    let text = if e.identical {
      "identical: \{l}"
    } else {
      "DIFF: left=\{l}; right=\{r}"
    }
    facts.push(fact_other("entry", n, e.path, Some(text)))
  }
  facts
}

///|
/// 盘点汇总（纯计数）
priv struct M6Inventory {
  mut files_total : Int32
  mut files_recognized : Int32
  mut files_unknown : Int32
  mut read_errors : Int32
  mut total_bytes : Int64
  container_counts : Map[String, Int32]
  video_codecs : Map[String, Int32]
  audio_codecs : Map[String, Int32]
  files : Array[(String, @moodiainfo.Report)]
  errors : Array[String]
}

///|
fn m6_inventory_new() -> M6Inventory {
  {
    files_total: 0,
    files_recognized: 0,
    files_unknown: 0,
    read_errors: 0,
    total_bytes: 0L,
    container_counts: Map([]),
    video_codecs: Map([]),
    audio_codecs: Map([]),
    files: [],
    errors: [],
  }
}

///|
fn m6_bump(m : Map[String, Int32], key : String) -> Unit {
  m[key] = m.get(key).unwrap_or(0) + 1
}

///|
fn m6_sorted_keys(m : Map[String, Int32]) -> Array[String] {
  let keys : Array[String] = []
  for k, _ in m.iter2() {
    keys.push(k)
  }
  keys.sort()
  keys
}

///|
fn m6_file_facts(inv : M6Inventory) -> Array[Fact] {
  let facts : Array[Fact] = []
  let summary : Array[(String, String)] = [
    ("files_total", inv.files_total.to_string()),
    ("files_recognized", inv.files_recognized.to_string()),
    ("files_unknown", inv.files_unknown.to_string()),
    ("read_error_count", inv.read_errors.to_string()),
    ("total_bytes", inv.total_bytes.to_string()),
  ]
  for (k, v) in summary {
    facts.push(fact_other("summary", 0, k, Some(v)))
  }
  for k in m6_sorted_keys(inv.container_counts) {
    facts.push(
      fact_other("container", 0, k, Some(inv.container_counts[k].to_string())),
    )
  }
  for k in m6_sorted_keys(inv.video_codecs) {
    facts.push(
      fact_other("video_codec", 0, k, Some(inv.video_codecs[k].to_string())),
    )
  }
  for k in m6_sorted_keys(inv.audio_codecs) {
    facts.push(
      fact_other("audio_codec", 0, k, Some(inv.audio_codecs[k].to_string())),
    )
  }
  for i, p in inv.errors {
    facts.push(fact_other("error", i.to_int(), "error", Some(p)))
  }
  for i, (path, report) in inv.files {
    let idx = (i + 1).to_int()
    let kind = @spec.container_kind(report.container)
    facts.push(fact_other("file", idx, "path", Some(path)))
    facts.push(fact_other("file", idx, "container", Some(kind)))
    facts.push(
      fact_other("file", idx, "size", Some(report.file_size.to_string())),
    )
    facts.push(fact_other("file", idx, "duration", fact_dur(report.duration)))
    let videos = report.tracks.filter(fn(t) { t is @moodiainfo.Video(_) })
    let audios = report.tracks.filter(fn(t) { t is @moodiainfo.Audio(_) })
    if videos.length() > 0 {
      match videos[0] {
        @moodiainfo.Video(v) => {
          facts.push(fact_other("file", idx, "video_codec", v.codec))
          facts.push(
            fact_other("file", idx, "video_width", Some(v.width.to_string())),
          )
          facts.push(
            fact_other("file", idx, "video_height", Some(v.height.to_string())),
          )
          facts.push(
            fact_other("file", idx, "frame_rate", fact_rat(v.frame_rate)),
          )
        }
        _ => ()
      }
    }
    if audios.length() > 0 {
      match audios[0] {
        @moodiainfo.Audio(a) => {
          facts.push(fact_other("file", idx, "audio_codec", a.codec))
          facts.push(
            fact_other(
              "file",
              idx,
              "audio_sample_rate",
              fact_i32(a.sample_rate),
            ),
          )
          facts.push(
            fact_other("file", idx, "audio_channels", fact_i32(a.channels)),
          )
        }
        _ => ()
      }
    }
  }
  facts
}

///|
fn m6_inventory_json(inv : M6Inventory) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m["schema_version"] = @json.Json::string(@moodiainfo.schema_version)
  m["report_kind"] = @json.Json::string("inventory")
  m["files_total"] = @json.Json::number(inv.files_total.to_double())
  m["files_recognized"] = @json.Json::number(inv.files_recognized.to_double())
  m["files_unknown"] = @json.Json::number(inv.files_unknown.to_double())
  m["read_error_count"] = @json.Json::number(inv.read_errors.to_double())
  m["total_bytes"] = @json.Json::number(
    inv.total_bytes.to_double(),
    repr=inv.total_bytes.to_string(),
  )
  let cc : Map[String, @json.Json] = Map([])
  for k in m6_sorted_keys(inv.container_counts) {
    cc[k] = @json.Json::number(inv.container_counts[k].to_double())
  }
  m["container_counts"] = @json.Json::object(cc)
  let vc : Map[String, @json.Json] = Map([])
  for k in m6_sorted_keys(inv.video_codecs) {
    vc[k] = @json.Json::number(inv.video_codecs[k].to_double())
  }
  m["video_codecs"] = @json.Json::object(vc)
  let ac : Map[String, @json.Json] = Map([])
  for k in m6_sorted_keys(inv.audio_codecs) {
    ac[k] = @json.Json::number(inv.audio_codecs[k].to_double())
  }
  m["audio_codecs"] = @json.Json::object(ac)
  m["errors"] = @json.Json::array(
    inv.errors.map(fn(e) { @json.Json::string(e) }),
  )
  m["files"] = @json.Json::array(
    inv.files.map(fn(it) {
      let path = it.0
      let report = it.1
      let f : Map[String, @json.Json] = Map([])
      f["path"] = @json.Json::string(path)
      f["container"] = @json.Json::string(
        @spec.container_kind(report.container),
      )
      f["file_size"] = @json.Json::number(
        report.file_size.to_double(),
        repr=report.file_size.to_string(),
      )
      f["duration"] = match report.duration {
        Some(d) => ToJson::to_json(d)
        None => @json.Json::null()
      }
      let videos = report.tracks.filter(fn(t) { t is @moodiainfo.Video(_) })
      let audios = report.tracks.filter(fn(t) { t is @moodiainfo.Audio(_) })
      f["video"] = if videos.length() > 0 {
        match videos[0] {
          @moodiainfo.Video(v) => {
            let vm : Map[String, @json.Json] = Map([])
            vm["codec"] = m6_opt_json(v.codec)
            vm["codec_id"] = m6_opt_json(v.codec_id)
            vm["width"] = @json.Json::number(v.width.to_double())
            vm["height"] = @json.Json::number(v.height.to_double())
            vm["frame_rate"] = match v.frame_rate {
              Some(r) => @json.Json::string("\{r.num}/\{r.den}")
              None => @json.Json::null()
            }
            vm["bit_depth"] = m6_opt_json_i32(v.bit_depth)
            @json.Json::object(vm)
          }
          _ => @json.Json::null()
        }
      } else {
        @json.Json::null()
      }
      f["audio"] = if audios.length() > 0 {
        match audios[0] {
          @moodiainfo.Audio(a) => {
            let am : Map[String, @json.Json] = Map([])
            am["codec"] = m6_opt_json(a.codec)
            am["codec_id"] = m6_opt_json(a.codec_id)
            am["channels"] = m6_opt_json_i32(a.channels)
            am["sample_rate"] = m6_opt_json_i32(a.sample_rate)
            am["bit_depth"] = m6_opt_json_i32(a.bit_depth)
            @json.Json::object(am)
          }
          _ => @json.Json::null()
        }
      } else {
        @json.Json::null()
      }
      @json.Json::object(f)
    }),
  )
  @json.Json::object(m)
}

///|
fn m6_opt_json(v : String?) -> @json.Json {
  match v {
    Some(s) => @json.Json::string(s)
    None => @json.Json::null()
  }
}

///|
fn m6_opt_json_i32(v : Int32?) -> @json.Json {
  match v {
    Some(n) => @json.Json::number(n.to_double())
    None => @json.Json::null()
  }
}

// ---------- 读取与分发 ----------

///|
/// 逐文件 probe（ParseSpeed 与主探测口一致）；读失败计入 errors（不中断）
async fn m6_read_reports(
  paths : Array[String],
  speed : Double?,
  err : (String) -> Unit,
) -> (Array[(String, @moodiainfo.Report)], Int32) {
  let items : Array[(String, @moodiainfo.Report)] = []
  let mut errors = 0
  for path in paths {
    match read_report_m5(path, speed, json=false) {
      Ok(report) => items.push((path, report))
      Err(message) => {
        err("\{single_line(path)}: \{single_line(message)}")
        errors += 1
      }
    }
  }
  (items, errors)
}

///|
fn m6_output(
  o : M5Opts,
  title : String,
  facts : Array[Fact],
  json : String,
  out : (String) -> Unit,
) -> Unit {
  match m5_effective_output(o) {
    "JSON" => out(json)
    "CSV" => {
      let text = StringBuilder()
      text.write_string(csv_header())
      text <+ "\r\n"
      text.write_string(csv_report(title, facts))
      out(text.to_string())
    }
    "HTML" => out(html_report([(title, facts)], o.language))
    "XML" => out(xml_report([(title, facts)]))
    _ => out(m6_text([(title, facts)], o.language))
  }
}

///|
async fn m6_run(
  o : M6Opts,
  out : (String) -> Unit,
  err : (String) -> Unit,
) -> Int32 {
  let shared = o.shared
  match o.mode {
    "compare" => {
      let (items, errors) = m6_read_reports(
        shared.rest,
        shared.parse_speed,
        err,
      )
      if errors > 0 || items.length() != 2 {
        return 1
      }
      let d = @spec.compare_reports(
        items[0].0,
        items[0].1,
        items[1].0,
        items[1].1,
      )
      m6_output(
        shared,
        "compare",
        m6_compare_facts(d, full=shared.full),
        d.to_json_string(),
        out,
      )
      if d.identical {
        0
      } else {
        1
      }
    }
    "batch" => {
      let files = match m6_scan_dir(shared.rest[0]) {
        Err(e) => {
          err(e)
          return 1
        }
        Ok(f) => f
      }
      let inv = m6_inventory_new()
      inv.files_total = files.length()
      let (items, errors) = m6_read_reports(files, shared.parse_speed, fn(x) {
        inv.errors.push(x)
      })
      inv.read_errors = errors
      for (path, report) in items {
        inv.files.push((path, report))
        inv.total_bytes += report.file_size
        let kind = @spec.container_kind(report.container)
        if report.container is @moodiainfo.Unknown {
          inv.files_unknown += 1
        } else {
          inv.files_recognized += 1
          m6_bump(inv.container_counts, kind)
        }
        for t in report.tracks {
          match t {
            @moodiainfo.Video(v) =>
              match v.codec {
                Some(c) => m6_bump(inv.video_codecs, c)
                None => ()
              }
            @moodiainfo.Audio(a) =>
              match a.codec {
                Some(c) => m6_bump(inv.audio_codecs, c)
                None => ()
              }
            _ => ()
          }
        }
      }
      m6_output(
        shared,
        "inventory",
        m6_file_facts(inv),
        m6_inventory_json(inv).stringify(indent=2),
        out,
      )
      0
    }
    _ => {
      // spec / spec_batch
      let text = match m6_read_text(o.spec_path.unwrap()) {
        Err(e) => {
          err(e)
          return 1
        }
        Ok(t) => t
      }
      let spec = match @spec.parse_spec(text) {
        Err(e) => {
          err(single_line(e))
          return 2
        }
        Ok(s) => s
      }
      let targets = if o.mode == "spec_batch" {
        match m6_scan_dir(shared.rest[0]) {
          Err(e) => {
            err(e)
            return 1
          }
          Ok(f) => f
        }
      } else {
        shared.rest
      }
      if targets.is_empty() {
        err("--spec：目标目录里没有文件")
        return 2
      }
      let (items, errors) = m6_read_reports(targets, shared.parse_speed, err)
      if items.is_empty() {
        return if errors > 0 { 1 } else { 2 }
      }
      let batch = @spec.check_batch(spec, items)
      let facts : Array[Fact] = []
      facts.push(fact_other("summary", 0, "spec_id", Some(spec.id)))
      facts.push(
        fact_other("summary", 0, "spec_version", Some(spec.spec_version)),
      )
      facts.push(
        fact_other(
          "summary",
          0,
          "passed",
          Some(if batch.passed { "true" } else { "false" }),
        ),
      )
      facts.push(
        fact_other(
          "summary",
          0,
          "file_count",
          Some(batch.file_count.to_string()),
        ),
      )
      facts.push(
        fact_other(
          "summary",
          0,
          "passed_count",
          Some(batch.passed_count.to_string()),
        ),
      )
      facts.push(
        fact_other(
          "summary",
          0,
          "failed_count",
          Some(batch.failed_count.to_string()),
        ),
      )
      facts.push(
        fact_other("summary", 0, "read_error_count", Some(errors.to_string())),
      )
      for r in batch.results {
        for f in m6_spec_facts(r, spec, full=shared.full) {
          facts.push(f)
        }
      }
      m6_output(shared, "spec", facts, batch.to_json_string(), out)
      if batch.passed && errors == 0 {
        0
      } else {
        1
      }
    }
  }
}
