///|
// r4c_cli.mbt — 四个子包的命令行接线：外部标准 XML（--standard）、多语言文本（--lang）、
// 自定义模板（--template / --template-file）、元素级结构追踪（--trace 系列）。
// 只在参数里明确出现这些选项时才进入这里；旧分发（[]、--json、--disc、普通路径）一字不动。
// 四种输出模式两两互斥，也不与 --Output / --Inform / --Language / --ParseSpeed / --Full /
// --spec / --compare / --batch / --json / --disc 组合：同时出现 → err 单行中文错误，退出码 2。
// 取值非法 / 缺值 / 模板语法错 → 2；文件读不了 → 1。

///|
struct R4COpts {
  mut has_new : Bool
  /// 规范名：pbcore / ebucore / fims / niso-mix / revtmd / mpeg7
  mut standard : String?
  /// en / zh（按子包 parse_locale 的别名归一）
  mut lang : String?
  /// 命令行模板串
  mut template : String?
  /// 模板文件路径
  mut template_file : String?
  mut trace : Bool
  /// text / json
  mut trace_format : String
  mut trace_depth : Int32
  mut trace_max_nodes : Int32
  mut trace_max_bytes : Int64
  /// 去掉本组选项后的剩余参数（`--` 之后的也在这里，一律当路径）
  mut rest : Array[String]
  /// 只含 `--` 之前的剩余参数：跨组互斥只看这些（`--` 之后的 `--json` 是文件名，不是旧标志）
  mut rest_before_ddash : Array[String]
  /// 模板编译结果（命令行串或文件读出后编译；语法错在解析阶段就报）
  mut compiled : @template.Template?
}

///|
fn r4c_opts_default() -> R4COpts {
  {
    has_new: false,
    standard: None,
    lang: None,
    template: None,
    template_file: None,
    trace: false,
    trace_format: "text",
    trace_depth: 16,
    trace_max_nodes: 4096,
    trace_max_bytes: 67108864L,
    rest: [],
    rest_before_ddash: [],
    compiled: None,
  }
}

///|
/// 上限：深度 1..64、节点 1..1000000、字节 1..1 TiB（再大就不是"追踪"该做的事）
let r4c_trace_depth_max : Int32 = 64

///|
let r4c_trace_nodes_max : Int32 = 1000000

///|
let r4c_trace_bytes_max : Int64 = 1099511627776L

///|
/// 模板文件读取上限（字节）
let r4c_template_file_max : Int64 = 1048576L

///|
/// 新选项用法（缺文件 / 选项冲突时输出到 err）
fn r4c_usage() -> String {
  "用法：moodiainfo --standard=<pbcore|ebucore|fims|niso-mix|revtmd|mpeg7> <文件>...\n" +
  "      moodiainfo --lang=<en|zh> <文件>...\n" +
  "      moodiainfo --template=<节;模板> <文件>...   或 --template-file=<路径> <文件>...\n" +
  "      moodiainfo --trace [--trace-format=text|json] [--trace-depth=1..64] [--trace-max-nodes=1..1000000] [--trace-max-bytes=1..1099511627776] <文件>...\n" +
  "      这几种输出模式互斥，也不与 --Output / --Inform / --Language / --ParseSpeed / --Full / --spec / --compare / --batch / --json / --disc 组合；`--` 之后一律当文件路径"
}

///|
/// 十进制正整数（只认数字，最长 19 位，溢出 Int64 → None）
fn r4c_parse_uint(s : String) -> Int64? {
  if s.length() == 0 {
    return None
  }
  let mut v = 0L
  for ch in s {
    if ch < '0' || ch > '9' {
      return None
    }
    let digit = (ch.to_int() - 48).to_int64()
    if v > (9223372036854775807L - digit) / 10L {
      return None
    }
    v = v * 10L + digit
  }
  Some(v)
}

///|
/// 取值：`--opt=v` 形式直接切出；`--opt v` 形式取下一个参数（缺值 → None，调用方报错）
fn r4c_take_value(
  args : Array[String],
  i : Int32,
  name : String,
  inline : String?,
) -> Result[String, String] {
  match inline {
    Some(v) => Ok(v)
    None =>
      if i + 1 >= args.length() {
        Err("\{name} 缺少取值")
      } else {
        Ok(args[i + 1])
      }
  }
}

///|
/// 解析本组选项。没出现任何本组选项 → Ok(None)。任一取值非法 → Err(单行中文错误)。
/// 选项名与取值都大小写不敏感；只认精确名字或 `名字=` 前缀（`--tracex` / `--languages` 不是本组选项）。
fn r4c_parse(args : Array[String]) -> Result[R4COpts?, String] {
  let o = r4c_opts_default()
  let rest : Array[String] = []
  let before : Array[String] = []
  let mut i = 0
  let mut after_ddash = false
  let mut consumed_next = false
  while i < args.length() {
    let a = args[i]
    if consumed_next {
      // 上一个 `--opt v` 已把这一项当取值吃掉
      consumed_next = false
      i += 1
      continue
    }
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
    let al = a.to_lower()
    if al == "--trace" {
      o.has_new = true
      o.trace = true
      i += 1
      continue
    }
    if al == "--standard" || al.has_prefix("--standard=") {
      o.has_new = true
      let inline = if al == "--standard" {
        None
      } else {
        Some(a[11:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--standard", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      match @standards.parse_standard_format(v) {
        Some(fmt) => o.standard = Some(@standards.standard_name(fmt))
        None =>
          return Err(
            "--standard 取值非法：\{single_line(v)}（可选 pbcore|ebucore|fims|niso-mix|revtmd|mpeg7）",
          )
      }
      i += 1
      continue
    }
    if al == "--lang" || al.has_prefix("--lang=") {
      o.has_new = true
      let inline = if al == "--lang" { None } else { Some(a[7:].to_owned()) }
      let v = match r4c_take_value(args, i, "--lang", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      match @i18n.parse_locale(v) {
        Some(locale) => o.lang = Some(@i18n.locale_code(locale))
        None =>
          return Err(
            "--lang 取值非法：\{single_line(v)}（可选 en|zh）",
          )
      }
      i += 1
      continue
    }
    if al == "--template" || al.has_prefix("--template=") {
      o.has_new = true
      let inline = if al == "--template" {
        None
      } else {
        Some(a[11:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--template", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      if v.length() == 0 {
        return Err("--template 取值为空")
      }
      match @template.compile_template(v) {
        Ok(t) => {
          o.template = Some(v)
          o.compiled = Some(t)
        }
        Err(e) =>
          return Err(
            "--template 模板语法错：\{single_line(e.to_string())}",
          )
      }
      i += 1
      continue
    }
    if al == "--template-file" || al.has_prefix("--template-file=") {
      o.has_new = true
      let inline = if al == "--template-file" {
        None
      } else {
        Some(a[16:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--template-file", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      if v.length() == 0 {
        return Err("--template-file 取值为空")
      }
      o.template_file = Some(v)
      i += 1
      continue
    }
    if al == "--trace-format" || al.has_prefix("--trace-format=") {
      o.has_new = true
      let inline = if al == "--trace-format" {
        None
      } else {
        Some(a[15:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--trace-format", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      match v.to_lower() {
        "text" => o.trace_format = "text"
        "json" => o.trace_format = "json"
        _ =>
          return Err(
            "--trace-format 取值非法：\{single_line(v)}（可选 text|json）",
          )
      }
      i += 1
      continue
    }
    if al == "--trace-depth" || al.has_prefix("--trace-depth=") {
      o.has_new = true
      let inline = if al == "--trace-depth" {
        None
      } else {
        Some(a[14:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--trace-depth", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      match r4c_parse_uint(v) {
        Some(n) =>
          if n >= 1L && n <= r4c_trace_depth_max.to_int64() {
            o.trace_depth = n.to_int()
          } else {
            return Err(
              "--trace-depth 取值非法：\{single_line(v)}（须是 1..\{r4c_trace_depth_max} 的整数）",
            )
          }
        None =>
          return Err(
            "--trace-depth 取值非法：\{single_line(v)}（须是 1..\{r4c_trace_depth_max} 的整数）",
          )
      }
      i += 1
      continue
    }
    if al == "--trace-max-nodes" || al.has_prefix("--trace-max-nodes=") {
      o.has_new = true
      let inline = if al == "--trace-max-nodes" {
        None
      } else {
        Some(a[18:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--trace-max-nodes", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      match r4c_parse_uint(v) {
        Some(n) =>
          if n >= 1L && n <= r4c_trace_nodes_max.to_int64() {
            o.trace_max_nodes = n.to_int()
          } else {
            return Err(
              "--trace-max-nodes 取值非法：\{single_line(v)}（须是 1..\{r4c_trace_nodes_max} 的整数）",
            )
          }
        None =>
          return Err(
            "--trace-max-nodes 取值非法：\{single_line(v)}（须是 1..\{r4c_trace_nodes_max} 的整数）",
          )
      }
      i += 1
      continue
    }
    if al == "--trace-max-bytes" || al.has_prefix("--trace-max-bytes=") {
      o.has_new = true
      let inline = if al == "--trace-max-bytes" {
        None
      } else {
        Some(a[18:].to_owned())
      }
      let v = match r4c_take_value(args, i, "--trace-max-bytes", inline) {
        Err(message) => return Err(message)
        Ok(v) => {
          if inline is None {
            consumed_next = true
          }
          v
        }
      }
      match r4c_parse_uint(v) {
        Some(n) =>
          if n >= 1L && n <= r4c_trace_bytes_max {
            o.trace_max_bytes = n
          } else {
            return Err(
              "--trace-max-bytes 取值非法：\{single_line(v)}（须是 1..\{r4c_trace_bytes_max} 的整数）",
            )
          }
        None =>
          return Err(
            "--trace-max-bytes 取值非法：\{single_line(v)}（须是 1..\{r4c_trace_bytes_max} 的整数）",
          )
      }
      i += 1
      continue
    }
    rest.push(a)
    if !after_ddash {
      before.push(a)
    }
    i += 1
  }
  if !o.has_new {
    return Ok(None)
  }
  // 本组内互斥：四种输出模式只能选一种
  let modes : Array[String] = []
  if o.standard is Some(_) {
    modes.push("--standard")
  }
  if o.lang is Some(_) {
    modes.push("--lang")
  }
  if o.template is Some(_) || o.template_file is Some(_) {
    modes.push("--template")
  }
  if o.trace {
    modes.push("--trace")
  }
  if modes.length() > 1 {
    return Err(
      "\{modes.join(" 与 ")} 不能同时给出，只选一种输出模式",
    )
  }
  if o.template is Some(_) && o.template_file is Some(_) {
    return Err("--template 不与 --template-file 组合")
  }
  if !o.trace &&
    o.trace_format != "text" &&
    (
      o.trace_depth != 16 ||
      o.trace_max_nodes != 4096 ||
      o.trace_max_bytes != 67108864L
    ) {
    return Err(
      "--trace-format / --trace-depth / --trace-max-nodes / --trace-max-bytes 须与 --trace 一起给",
    )
  }
  if !o.trace && o.trace_format != "text" {
    return Err("--trace-format 须与 --trace 一起给")
  }
  if !o.trace && o.trace_depth != 16 {
    return Err("--trace-depth 须与 --trace 一起给")
  }
  if !o.trace && o.trace_max_nodes != 4096 {
    return Err("--trace-max-nodes 须与 --trace 一起给")
  }
  if !o.trace && o.trace_max_bytes != 67108864L {
    return Err("--trace-max-bytes 须与 --trace 一起给")
  }
  o.rest = rest
  o.rest_before_ddash = before
  Ok(Some(o))
}

///|
/// 本组之外的互斥：出现任何其它新选项（m5 / m6）或旧标志（--json / --disc）→ Err。
/// `before` 只含 `--` 之前的剩余参数：`--` 之后的 `--json` 是文件名，不算旧标志。
fn r4c_conflicts(
  args : Array[String],
  before : Array[String],
) -> Result[Unit, String] {
  let m6_hit = match m6_parse(args) {
    Err(_) => true
    Ok(Some(_)) => true
    Ok(None) => false
  }
  if m6_hit {
    return Err(
      "--standard / --lang / --template / --trace 不与 --spec / --compare / --batch 组合",
    )
  }
  match m5_parse(args) {
    Err(_) =>
      return Err(
        "--standard / --lang / --template / --trace 不与 --Output / --Inform / --Language / --ParseSpeed / --Full 组合",
      )
    Ok(m) =>
      if m.has_new {
        return Err(
          "--standard / --lang / --template / --trace 不与 --Output / --Inform / --Language / --ParseSpeed / --Full 组合",
        )
      }
  }
  if before.contains("--json") {
    return Err(
      "--standard / --lang / --template / --trace 不与 --json 组合",
    )
  }
  if before.contains("--disc") {
    return Err(
      "--standard / --lang / --template / --trace 不与 --disc 组合",
    )
  }
  Ok(())
}

///|
/// 按本组选项把一份报告渲染成文本（--standard / --lang / --template 三种模式的纯渲染；--trace 走读取器）。
/// 调用前已保证恰好一种模式；模板已编译（命令行串在解析阶段、文件在读取后）。
fn r4c_render_report(o : R4COpts, report : @moodiainfo.Report) -> String {
  if o.standard is Some(name) {
    let fmt = @standards.parse_standard_format(name)
    match fmt {
      Some(f) => @standards.render_standard(report, f)
      None => "" // 解析阶段已按规范名写入，这里到不了；不猜
    }
  } else if o.lang is Some(code) {
    match @i18n.parse_locale(code) {
      Some(locale) => @i18n.render_text_localized(report, locale)
      None => ""
    }
  } else if o.compiled is Some(t) {
    @template.render_template(report, t)
  } else {
    ""
  }
}

///|
/// 本组追踪上限
fn r4c_trace_limits(o : R4COpts) -> @trace.TraceLimits {
  {
    max_depth: o.trace_depth,
    max_nodes: o.trace_max_nodes,
    max_bytes: o.trace_max_bytes,
  }
}

///|
/// 从读取器追踪并渲染（文本 / JSON）；读取器异常原样抛给调用方统一转退出码
async fn r4c_trace_with_reader(
  reader : &@moodiainfo.Reader,
  o : R4COpts,
) -> String raise @moodiainfo.ReaderError {
  let report = @trace.trace_reader(reader, limits=r4c_trace_limits(o))
  if o.trace_format == "json" {
    @trace.trace_to_json_string(report, indent=2)
  } else {
    @trace.trace_to_text(report)
  }
}

///|
/// 根包读取器错误转单行中文（只转述事实，不带堆栈）
fn r4c_reader_error(error : @moodiainfo.ReaderError) -> String {
  match error {
    @moodiainfo.ReaderError::OutOfRange(at~, length~) =>
      single_line("读取越界：位置 \{at}，长度 \{length}")
    @moodiainfo.ReaderError::NegativeLength(len~) =>
      single_line("读取长度为负：\{len}")
    @moodiainfo.ReaderError::UnexpectedEof(at~, wanted~, got~) =>
      single_line(
        "文件提前结束：位置 \{at}，要 \{wanted} 字节，只读到 \{got} 字节",
      )
    @moodiainfo.ReaderError::Io(source~) => single_line(source)
  }
}

///|
/// 模板文件：整个读入（不超过上限），按 UTF-8 解码后编译；任何一步失败都报单行错误（退出码 2）
async fn r4c_load_template_file(
  path : String,
) -> Result[@template.Template, String] {
  try {
    let reader = @file.FileReader::open(path)
    defer reader.close()
    let length = reader.length()
    if length > r4c_template_file_max {
      return Err(
        "--template-file 文件过大：\{single_line(path)}（上限 \{r4c_template_file_max} 字节）",
      )
    }
    let max_len = r4c_template_file_max.to_int()
    let len = @moodiainfo.readable_count(length~, at=0, len=max_len)
    let bytes = reader.read_exactly(at=0, len~)
    let text = @utf8.decode(bytes[:]) catch {
      _ =>
        return Err(
          "--template-file 不是合法 UTF-8 文本：\{single_line(path)}",
        )
    }
    match @template.compile_template(text) {
      Ok(t) => Ok(t)
      Err(e) =>
        Err("--template-file 模板语法错：\{single_line(e.to_string())}")
    }
  } catch {
    (error : @moodiainfo.ReaderError) => Err(r4c_reader_error(error))
  }
}

///|
/// 本组分发（已保证至少一个本组选项存在）。返回退出码。
async fn r4c_run(
  o : R4COpts,
  args : Array[String],
  out : (String) -> Unit,
  err : (String) -> Unit,
) -> Int32 {
  match r4c_conflicts(args, o.rest_before_ddash) {
    Err(message) => {
      err(message)
      return 2
    }
    Ok(_) => ()
  }
  if o.rest.is_empty() {
    err(r4c_usage())
    return 2
  }
  // 模板文件：先读、先编译——语法错优先于媒体文件读取错误
  if o.template_file is Some(path) {
    match r4c_load_template_file(path) {
      Ok(t) => o.compiled = Some(t)
      Err(message) => {
        err(message)
        return 2
      }
    }
  }
  let mut failed = false
  if o.trace {
    for path in o.rest {
      match r4c_trace_file(path, o) {
        Ok(text) => out(text)
        Err(message) => {
          err("\{single_line(path)}: \{single_line(message)}")
          failed = true
        }
      }
    }
  } else {
    for path in o.rest {
      match read_report(path, json=false) {
        Ok(report) => out(r4c_render_report(o, report))
        Err(message) => {
          err("\{single_line(path)}: \{single_line(message)}")
          failed = true
        }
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
/// 打开一个文件做追踪；读取器异常转单行错误（退出码 1）
async fn r4c_trace_file(path : String, o : R4COpts) -> Result[String, String] {
  try {
    let reader = @file.FileReader::open(path)
    defer reader.close()
    Ok(r4c_trace_with_reader(reader, o))
  } catch {
    (error : @moodiainfo.ReaderError) => Err(r4c_reader_error(error))
  }
}
