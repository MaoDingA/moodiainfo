///|
// m5_cli.mbt — 五大 CLI 选项（--Output / --Inform / --Language / --ParseSpeed / --Full）的解析与执行；
// 以及 Text（英 / --Full 展开）与 --Inform 的排版。只在参数里明确出现这五个选项时才进入这里，
// 否则 main.mbt 的旧分发一字不动（含 `--json 文件 额外` 只读第一件、`--` 开头文件名不当参数拒）。
// 取值非法：向 err 输出单行中文错误，退出码 2；I/O 失败 1。

///|
struct M5Opts {
  /// `Text` / `JSON` / `CSV` / `HTML` / `XML`（已规范成大写）
  mut output : String
  /// `zh` / `en`
  mut language : String
  mut full : Bool
  mut inform : String?
  /// 0..1；None = 没给（走旧读取路径）
  mut parse_speed : Double?
  /// 去掉新选项与 `--json` 后的剩余参数（`--` 之后的都当路径）
  mut rest : Array[String]
  /// 旧 `--json` 出现（等价 Output=JSON，但普通文件保持「只读第一件」）
  mut legacy_json : Bool
  mut has_new : Bool
}

///|
fn m5_opts_default() -> M5Opts {
  {
    output: "Text",
    language: "zh",
    full: false,
    inform: None,
    parse_speed: None,
    rest: [],
    legacy_json: false,
    has_new: false,
  }
}

///|
fn m5_lower(s : String) -> String {
  s.to_lower()
}

///|
/// 十进制 0..1（`0`、`0.5`、`1`、`1.0`）：只认数字与一个小数点，逐位手算（不经字符串浮点解析）；其它一律 None
fn m5_parse_speed(s : String) -> Double? {
  if s.length() == 0 || s.length() > 12 {
    return None
  }
  let parts = s.split(".").collect()
  if parts.length() > 2 {
    return None
  }
  let int_part = parts[0]
  let frac_part = if parts.length() == 2 { parts[1] } else { "" }
  if int_part.length() == 0 && frac_part.length() == 0 {
    return None
  }
  let mut int_val = 0.0
  for ch in int_part {
    if ch < '0' || ch > '9' {
      return None
    }
    int_val = int_val * 10.0 + (ch.to_int() - 48).to_double()
  }
  if int_val > 1.0 {
    return None
  }
  let mut frac_val = 0.0
  let mut scale = 0.1
  for ch in frac_part {
    if ch < '0' || ch > '9' {
      return None
    }
    frac_val = frac_val + (ch.to_int() - 48).to_double() * scale
    scale = scale / 10.0
  }
  let v = int_val + frac_val
  if v > 1.0 {
    None
  } else {
    Some(v)
  }
}

///|
/// 解析五个新选项。返回 Ok(opts)；任一新选项缺值 / 取值非法 → Err(单行中文错误)。
/// 没有出现任何新选项时 has_new=false，调用方走旧分发。
/// 选项名与取值都大小写不敏感（`--output=csv`、`--OUTPUT=CSV` 都认）；只认这五个名字的精确前缀，
/// `--Outputx` / `--Fullname` / `--Languages` 之类不是新选项、当文件路径（旧分发不误杀）。
fn m5_parse(args : Array[String]) -> Result[M5Opts, String] {
  let o = m5_opts_default()
  let rest : Array[String] = []
  let mut i = 0
  let mut after_ddash = false
  while i < args.length() {
    let a = args[i]
    if after_ddash {
      rest.push(a)
      i += 1
      continue
    }
    if a == "--" {
      after_ddash = true
      i += 1
      continue
    }
    let al = m5_lower(a)
    // --Output=… / --Output …（取值写在等号后，或下一个参数；缺值 → Err）
    if al == "--output" || al.has_prefix("--output=") {
      o.has_new = true
      let v = if al == "--output" {
        if i + 1 >= args.length() {
          return Err("--Output 缺少取值（可选 Text|JSON|CSV|HTML|XML）")
        }
        i += 1
        args[i]
      } else {
        a[9:].to_owned()
      }
      match m5_lower(v) {
        "text" => o.output = "Text"
        "json" => o.output = "JSON"
        "csv" => o.output = "CSV"
        "html" => o.output = "HTML"
        "xml" => o.output = "XML"
        _ =>
          return Err(
            "--Output 取值非法：\{single_line(v)}（可选 Text|JSON|CSV|HTML|XML）",
          )
      }
      i += 1
      continue
    }
    if al == "--language" || al.has_prefix("--language=") {
      o.has_new = true
      let v = if al == "--language" {
        if i + 1 >= args.length() {
          return Err("--Language 缺少取值（可选 zh|en）")
        }
        i += 1
        args[i]
      } else {
        a[11:].to_owned()
      }
      match m5_lower(v) {
        "zh" => o.language = "zh"
        "en" => o.language = "en"
        _ =>
          return Err(
            "--Language 取值非法：\{single_line(v)}（可选 zh|en）",
          )
      }
      i += 1
      continue
    }
    if al == "--full" {
      o.has_new = true
      o.full = true
      i += 1
      continue
    }
    if al.has_prefix("--full=") {
      o.has_new = true
      let v = m5_lower(a[7:].to_owned())
      match v {
        "true" | "1" => o.full = true
        "false" | "0" => o.full = false
        _ =>
          return Err(
            "--Full 取值非法：\{single_line(v)}（可选 true|false）",
          )
      }
      i += 1
      continue
    }
    if al == "--inform" || al.has_prefix("--inform=") {
      o.has_new = true
      let v = if al == "--inform" {
        if i + 1 >= args.length() {
          return Err(
            "--Inform 缺少取值（段名;字段模板，如 General;%container%,%file_size%）",
          )
        }
        i += 1
        args[i]
      } else {
        a[9:].to_owned()
      }
      if v.length() == 0 {
        return Err("--Inform 取值为空")
      }
      match m5_inform_groups(v) {
        Ok(_) => o.inform = Some(v)
        Err(e) => return Err(e)
      }
      i += 1
      continue
    }
    if al == "--parsespeed" || al.has_prefix("--parsespeed=") {
      o.has_new = true
      let v = if al == "--parsespeed" {
        if i + 1 >= args.length() {
          return Err(
            "--ParseSpeed 缺少取值（0..1 的十进制，如 0、0.5、1）",
          )
        }
        i += 1
        args[i]
      } else {
        a[13:].to_owned()
      }
      match m5_parse_speed(v) {
        Some(d) => o.parse_speed = Some(d)
        None =>
          return Err(
            "--ParseSpeed 取值非法：\{single_line(v)}（须是 0..1 的十进制，如 0、0.5、1）",
          )
      }
      i += 1
      continue
    }
    // 旧 `--json`：只在首位出现时当输出格式；其它位置不当参数
    if a == "--json" && rest.is_empty() {
      o.legacy_json = true
      i += 1
      continue
    }
    rest.push(a)
    i += 1
  }
  o.rest = rest
  Ok(o)
}

///|
/// --Inform 的段名;模板 对（`段名;模板;段名;模板…`）。段名集合与自家字段同口径；空 / 未知段名 → Err
fn m5_inform_groups(spec : String) -> Result[Array[(String, String)], String] {
  let parts = spec.split(";").collect()
  if parts.length() % 2 != 0 {
    return Err(
      "--Inform 须是「段名;模板」成对出现：\{single_line(spec)}",
    )
  }
  let groups : Array[(String, String)] = []
  let mut j = 0
  while j < parts.length() {
    let section = parts[j].to_owned()
    let template = parts[j + 1].to_owned()
    if section.length() == 0 {
      return Err("--Inform 段名为空")
    }
    match m5_lower(section) {
      "general"
      | "video"
      | "audio"
      | "subtitle"
      | "data"
      | "timecode"
      | "tags"
      | "chapters" => ()
      _ =>
        return Err(
          "--Inform 段名未知：\{single_line(section)}（可选 General|Video|Audio|Subtitle|Data|Timecode|Tags|Chapters）",
        )
    }
    groups.push((m5_lower(section), template))
    j += 2
  }
  Ok(groups)
}

// ---------- 读取：按 ParseSpeed 包一层 ----------

///|
/// 预算读取器：累计读取字节超过预算后 `read` 返回空（与探测预算耗尽语义一致），其它按底层读取器
struct SpeedBudgetReader {
  inner : &@moodiainfo.Reader
  mut remaining : Int64
}

///|
impl @moodiainfo.Reader for SpeedBudgetReader with fn length(
  self : SpeedBudgetReader,
) -> Int64 {
  self.inner.length()
}

///|
impl @moodiainfo.Reader for SpeedBudgetReader with fn read(
  self : SpeedBudgetReader,
  at~ : Int64,
  len~ : Int32,
) -> Bytes raise @moodiainfo.ReaderError {
  if self.remaining <= 0 {
    return b""
  }
  let n = @moodiainfo.readable_count(length=self.remaining, at=0, len~)
  let data = self.inner.read(at~, len=n)
  self.remaining = self.remaining - data.length().to_int64()
  data
}

///|
pub extend SpeedBudgetReader with @moodiainfo.Reader::{length, read}

///|
/// 预算字节数：max(65536, floor(67108864 × speed))
fn m5_budget(speed : Double) -> Int64 {
  let scaled = (67108864.0 * speed).floor()
  if scaled < 65536.0 {
    65536L
  } else {
    scaled.to_int64()
  }
}

///|
/// 按选项读一份报告。speed None → 旧路径（JSON 保持原报告，文本做 64 KiB DocType 补读）；
/// 0 → 只读头窗调 sniff；0<speed<1 → 预算读取器；1 → 全预算 + 64 KiB DocType 补读（所有格式）
async fn read_report_m5(
  path : String,
  speed : Double?,
  json~ : Bool,
) -> Result[@moodiainfo.Report, String] {
  try {
    let reader = @file.FileReader::open(path)
    defer reader.close()
    match speed {
      None => Ok(probe_report(reader, json~))
      Some(s) =>
        if s <= 0.0 {
          let len = @moodiainfo.readable_count(
            length=reader.length(),
            at=0,
            len=65536,
          )
          let head = reader.read_exactly(at=0, len~)
          Ok({
            container: @moodiainfo.sniff(head),
            file_size: reader.length(),
            duration: None,
            bitrate: None,
            tags: [],
            tracks: [],
            chapters: [],
            profile: None,
            is_streamable: None,
            created: None,
            modified: None,
            header_size: None,
            data_size: None,
            footer_size: None,
            stream_size: None,
            container_version: None,
            bitrate_mode: None,
          })
        } else if s < 1.0 {
          let base : &@moodiainfo.Reader = reader
          let br = SpeedBudgetReader::{ inner: base, remaining: m5_budget(s), }
          Ok(@moodiainfo.probe(br))
        } else {
          Ok(probe_report(reader, json=false))
        }
    }
  } catch {
    error => Err(error.to_string())
  }
}

// ---------- Text（英 / --Full 展开）与 --Inform ----------

///|
/// 自家文本：中文且不开 --Full 时直接用原 text_report（零变化）；其它情形按事实行逐行排版
fn m5_text_report(
  path : String,
  report : @moodiainfo.Report,
  lang : String,
) -> String {
  let facts = report_facts(path, report, full=true)
  let out = StringBuilder()
  let mut section = ""
  let mut index = -1
  for f in facts {
    if f.section != section {
      section = f.section
      out <+ "\n\{m5_label(section, lang)}"
      index = -1
    }
    if f.section != "general" && f.track_index != index {
      index = f.track_index
      if f.section == "track" {
        out <+
          "\n  \{m5_label("track", lang)} #\{index} \{m5_label(f.track_kind, lang)} (id \{f.track_id})"
      } else {
        out <+ "\n  \{m5_label(f.section, lang)} #\{index}"
      }
    }
    let v = if f.missing { m5_label("none", lang) } else { f.value }
    out <+ "\n  \{m5_label(f.field, lang)}: \{single_line(v)}"
  }
  out.to_string()
}

///|
/// --Inform：每个文件、每个段、每条轨 / 标签 / 章节 一行；`%字段%` 用自家字段名取事实值，缺证给空串，未知字段名原样保留
fn m5_inform(
  path : String,
  report : @moodiainfo.Report,
  spec : String,
) -> String {
  let groups = match m5_inform_groups(spec) {
    Ok(g) => g
    Err(_) => []
  }
  let facts = report_facts(path, report, full=true)
  let out : Array[String] = []
  for (section, template) in groups {
    match section {
      "general" => out.push(inform_line(template, facts, "general", 0))
      "tags" =>
        for i, _ in report.tags {
          out.push(inform_line(template, facts, "tag", (i + 1).to_int()))
        }
      "chapters" =>
        for i, _ in report.chapters {
          out.push(inform_line(template, facts, "chapter", (i + 1).to_int()))
        }
      "video" | "audio" | "subtitle" | "data" | "timecode" =>
        for f in facts {
          if f.section == "track" &&
            f.track_kind == section &&
            f.field == "kind" {
            out.push(inform_line(template, facts, "track", f.track_index))
          }
        }
      _ => ()
    }
  }
  out.join("\n")
}

///|
fn inform_line(
  template : String,
  facts : Array[Fact],
  section : String,
  index : Int32,
) -> String {
  // 按 % 切开：奇数段是字段名，偶数段是字面文本（`%%` 的空名取不到事实 → 空）
  let segs = template.split("%").collect()
  let out = StringBuilder()
  for k, seg in segs {
    if k % 2 == 1 {
      let name = seg.to_owned()
      let mut v = ""
      for f in facts {
        if f.section == section && f.track_index == index && f.field == name {
          v = f.value
        }
      }
      out.write_string(v)
    } else {
      out.write_string(seg.to_owned())
    }
  }
  out.to_string()
}

// ---------- 执行 ----------

///|
/// 读取一列文件；任一读不了 → err 一行，最终 rc 1（其它文件照常输出）
async fn m5_read_all(
  paths : Array[String],
  speed : Double?,
  err : (String) -> Unit,
) -> (Array[(String, @moodiainfo.Report)], Bool) {
  let items : Array[(String, @moodiainfo.Report)] = []
  let mut failed = false
  for path in paths {
    match read_report_m5(path, speed, json=false) {
      Ok(report) => items.push((path, report))
      Err(message) => {
        err("\{single_line(path)}: \{single_line(message)}")
        failed = true
      }
    }
  }
  (items, failed)
}

///|
/// 实际输出格式：旧 `--json` 与新选项同时出现时按 JSON 出（多文件出数组、盘目录出 disc_json）；
/// 显式 `--Output=...` 优先；只有 `--json` 单独出现时不进这里（旧分发只读首件，零变化）
fn m5_effective_output(o : M5Opts) -> String {
  if o.legacy_json && o.output == "Text" {
    "JSON"
  } else {
    o.output
  }
}

///|
/// 新选项分发（已保证至少一个新选项存在）。返回退出码。
async fn m5_run(
  o : M5Opts,
  out : (String) -> Unit,
  err : (String) -> Unit,
) -> Int32 {
  // 盘目录：[--disc 目录]（可与 Output / Language / Full 组合）
  if (o.rest.length() == 2 && o.rest[0] == "--disc") ||
    (o.rest.length() == 1 && o.rest[0] == "--disc") {
    if o.rest.length() != 2 {
      err("--disc 只接一个目录")
      return 2
    }
    if o.inform is Some(_) {
      err("--Inform 不与 --disc 组合")
      return 2
    }
    return m5_disc(o, o.rest[1], out, err)
  }
  if o.rest.contains("--disc") {
    err("--disc 只接一个目录，且须是唯一的路径参数")
    return 2
  }
  if o.rest.is_empty() {
    err(
      "用法：moodiainfo [--Output=Text|JSON|CSV|HTML|XML] [--Language=zh|en] [--Full] [--Inform=段名;模板] [--ParseSpeed=0..1] <文件>...",
    )
    return 2
  }
  let (items, failed) = m5_read_all(o.rest, o.parse_speed, err)
  // --Inform
  if o.inform is Some(spec) {
    let lines : Array[String] = []
    for (path, report) in items {
      lines.push(m5_inform(path, report, spec))
    }
    out(lines.join("\n"))
    return if failed { 1 } else { 0 }
  }
  match m5_effective_output(o) {
    "JSON" =>
      if items.length() == 1 {
        out(items[0].1.to_json_string())
      } else {
        let arr = items.map(fn(it) { ToJson::to_json(it.1) })
        out(@json.Json::array(arr).stringify())
      }
    "CSV" => {
      let text = StringBuilder()
      text.write_string(csv_header())
      text <+ "\r\n"
      for (path, report) in items {
        text.write_string(
          csv_report(path, report_facts(path, report, full=o.full)),
        )
      }
      out(text.to_string())
    }
    "HTML" => {
      let sections = items.map(fn(it) {
        (it.0, report_facts(it.0, it.1, full=o.full))
      })
      out(html_report(sections, o.language))
    }
    "XML" => {
      let sections = items.map(fn(it) {
        (it.0, report_facts(it.0, it.1, full=o.full))
      })
      out(xml_report(sections))
    }
    _ =>
      // Text：中文且不开 --Full 且 ParseSpeed 没动 → 原 text_report（零变化）；否则自家文本
      for (path, report) in items {
        if o.language == "zh" &&
          !o.full &&
          o.parse_speed is None &&
          !o.legacy_json {
          out(text_report(path, report))
        } else {
          out(m5_text_report(path, report, o.language))
        }
      }
  }
  if failed {
    1
  } else {
    0
  }
}

///|
/// 盘目录在各输出格式下的事实：只报盘格式与入口文件事实
async fn m5_disc(
  o : M5Opts,
  dir : String,
  out : (String) -> Unit,
  err : (String) -> Unit,
) -> Int32 {
  let scan = try {
    match dn_scan(dir) {
      Ok(s) => s
      Err(e) => {
        err(single_line(e.message()))
        return 1
      }
    }
  } catch {
    (error : Error) => {
      err(single_line("目录读取失败：\{dir}: \{error.to_string()}"))
      return 1
    }
  }
  let kind = @moodiainfo.disc_sniff(scan.cands)
  match m5_effective_output(o) {
    "JSON" => out(disc_json(dir, kind, scan))
    "Text" if !o.full && o.language == "zh" => out(disc_text(dir, kind, scan))
    _ => out(disc_facts_text(o, dir, kind, scan))
  }
  0
}

///|
/// 盘目录的 CSV / HTML / XML / 自家文本：kind / label / root / dirs_scanned + 每个入口文件 path / size / head_read
fn disc_facts_text(
  o : M5Opts,
  dir : String,
  kind : @moodiainfo.DiscKind,
  scan : DiscScan,
) -> String {
  let facts : Array[Fact] = []
  facts.push(fact_general("disc.kind", disc_kind_id(kind)))
  facts.push(fact_general("disc.label", kind.label()))
  facts.push(fact_general("disc.root", dir))
  facts.push(fact_general("disc.dirs_scanned", scan.dirs_seen.to_string()))
  for i, c in scan.cands {
    let index = (i + 1).to_int()
    facts.push(fact_other("entry", index, "path", Some(c.path)))
    facts.push(fact_other("entry", index, "size", Some(c.size.to_string())))
    facts.push(
      fact_other("entry", index, "head_read", Some(c.head.length().to_string())),
    )
  }
  match o.output {
    "CSV" => csv_header() + "\r\n" + csv_report(dir, facts)
    "HTML" => html_report([(dir, facts)], o.language)
    "XML" => xml_report([(dir, facts)])
    _ =>
      "\{m5_label("disc", o.language)}: \{single_line(dir)}\n\{m5_label("disc.label", o.language)}: \{kind.label()}\{disc_facts_plain(facts, o.language)}"
  }
}

///|
fn disc_facts_plain(facts : Array[Fact], lang : String) -> String {
  let out = StringBuilder()
  for f in facts {
    out <+ "\n  \{m5_label(f.field, lang)}: \{single_line(f.value)}"
  }
  out.to_string()
}
