///|
/// 命令行入口。参数分发在 `dn_main_dispatch`（私有，测试同入口）；本函数只把退出码交给运行时。
///
/// 用法：
///   moon run src/cmd/main --target native -- --json <文件>   只输出 JSON 报告
///   moon run src/cmd/main --target native -- <文件>...       逐个打印中文媒体报告
///   moon run src/cmd/main --target native -- --disc <目录>   识别 Blu-ray / DVD-Video 盘目录（文本）
///   moon run src/cmd/main --target native -- --json --disc <目录>   同上，JSON
///   moon run src/cmd/main --target native -- --help | -h        打印完整帮助（退出码 0，不读文件；`--` 之后的 --help 仍是路径）
///   moon run src/cmd/main --target native -- --standard=<pbcore|ebucore|fims|niso-mix|revtmd|mpeg7> <文件>   外部标准 XML
///   moon run src/cmd/main --target native -- --lang=<en|zh> <文件>         多语言文本（i18n 子包）
///   moon run src/cmd/main --target native -- --template=<节;模板> <文件>    或 --template-file=<路径>：自定义模板
///   moon run src/cmd/main --target native -- --trace [--trace-format=text|json] [--trace-depth=n] [--trace-max-nodes=n] [--trace-max-bytes=n] <文件>   元素级结构追踪
///   以上四组输出模式互斥，也不与 --Output / --Inform / --Language / --ParseSpeed / --Full / --spec / --compare / --batch / --json / --disc 组合（同时给 → 退出码 2）
/// 有文件读不了、目录扫不了时，退出码是 1；`--disc` 参数不合法退出码是 2（单独 `--json` 无参沿用历史 1）；识别不出（unknown）是正常退出。
fn main {
  let args : Array[String] = []
  for a in @env.args()[1:] {
    args.push(a)
  }
  let code = dn_main_dispatch(args, fn(s) { println(s) }, fn(s) { eprintln(s) })
  if code != 0 {
    @env.exit(code)
  }
}

///|
/// 参数分发（私有；`main` 与测试共用同一入口）。`args` 不含程序名；`out` 收正常输出、`err` 收错误输出（都已是完整单行）。
/// 返回退出码：0 正常（含 unknown）、1 I/O、2 `--disc` 参数不合法、单独 `--json` 无参沿用历史 1。
///
/// 外部标准 XML / 多语言文本 / 自定义模板 / 元素级追踪（`--standard` / `--lang` / `--template` / `--trace` 系列）
/// 只在参数里明确出现时才进入 `r4c_run`（见 r4c_cli.mbt），且与下面所有其它选项互斥；
/// 五大新选项（`--Output` / `--Inform` / `--Language` / `--ParseSpeed` / `--Full`）只在参数里明确出现时才进入 `m5_run`；
/// 旧分支一字不动（`[]`、`["--json"]`、`--json --disc`、`--disc`、`--json 文件 额外` 只读第一件、普通路径含 `--` 开头文件名）。
/// 新选项缺值 / 取值非法 → `err` 单行中文错误，退出码 2；`--` 之后一律当文件路径。
async fn dn_main_dispatch(
  args : Array[String],
  out : (String) -> Unit,
  err : (String) -> Unit,
) -> Int32 {
  // `--help` / `-h`（`--` 之前）：帮助优先于一切参数，不读文件，退出码 0；`--` 之后的仍是路径（见 r2c_help.mbt）
  if cli_wants_help(args) {
    out(cli_help_text())
    return 0
  }
  // 标签块 / 编码码流 / 目录包（三个子包）：只有明确出现 --tags / --codecs / --package 才进这里；互斥在 r8a_parse 里报
  match r8a_parse(args) {
    Err(message) => {
      err(message)
      return 2
    }
    Ok(Some(o)) => return r8a_run(o, out, err)
    Ok(None) => ()
  }
  // 外部标准 / 多语言 / 模板 / 追踪：只有明确出现本组选项才进这里；本组内互斥与跨组互斥都在 r4c_run 里报
  match r4c_parse(args) {
    Err(message) => {
      err(message)
      return 2
    }
    Ok(Some(o)) => return r4c_run(o, args, out, err)
    Ok(None) => ()
  }
  // 规范检查 / 两文件对比 / 目录盘点：只有明确出现 --spec / --compare / --batch 才进这里，其余零变化
  match m6_parse(args) {
    Err(message) => {
      err(message)
      return 2
    }
    Ok(Some(o)) => return m6_run(o, out, err)
    Ok(None) => ()
  }
  match m5_parse(args) {
    Ok(o) => if o.has_new { return m5_run(o, out, err) }
    Err(message) => {
      err(message)
      return 2
    }
  }
  match args {
    [] => {
      out(
        "用法：moodiainfo <文件>... 或 moodiainfo --json <文件> 或 moodiainfo [--json] --disc <目录>",
      )
      0
    }
    ["--json"] => {
      err(
        "用法：moodiainfo --json <文件> 或 moodiainfo --json --disc <目录>",
      )
      1
    }
    ["--json", "--disc"] => {
      err("用法：moodiainfo --json --disc <目录>")
      2
    }
    ["--json", "--disc", ..] => {
      if args.length() != 3 {
        err("--disc 只接一个目录")
        return 2
      }
      match disc_report(args[2], json=true) {
        Ok(text) => {
          out(text)
          0
        }
        Err((message, code)) => {
          err(message)
          code
        }
      }
    }
    ["--disc"] => {
      err("用法：moodiainfo --disc <目录>")
      2
    }
    ["--disc", ..] => {
      if args.length() != 2 {
        err("--disc 只接一个目录")
        return 2
      }
      match disc_report(args[1], json=false) {
        Ok(text) => {
          out(text)
          0
        }
        Err((message, code)) => {
          err(message)
          code
        }
      }
    }
    ["--json", path, ..] =>
      // D 旧行为：`--json 文件 额外…` 只读第一件；`--json` 单独无参已在上面回 1
      match read_report(path, json=true) {
        Ok(report) => {
          out(report.to_json_string())
          0
        }
        Err(message) => {
          err(message)
          1
        }
      }
    paths => {
      // D 旧行为：普通文件位置一律当文件路径（含 `--` 开头的文件名），不走参数拒绝
      let mut failed = false
      for path in paths {
        match read_report(path, json=false) {
          Ok(report) => out(text_report(path, report))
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
  }
}

///|
/// `--disc` 的分发：扫目录 → disc_sniff → 文本 / JSON。只报盘格式与识别事实（入口文件路径、长度、实读头、扫描目录数），
/// 不伪造整盘 file_size / 时长 / 轨道。错误 (消息, 退出码)：I/O 与预算 1、未知盘正常退出。错误文案单行。
/// 边界集中 catch：`dir.next` / `file.size` / `opendir` / `kind` 是 async 隐式可抛（无 raise 标注），dn_scan 内部只 match Result
/// 没包住——逃到这里统一转单行 + 1；defer（目录 / 文件句柄）在抛出路径上照常释放。
async fn disc_report(
  dir : String,
  json~ : Bool,
) -> Result[String, (String, Int32)] {
  let scan = try {
    match dn_scan(dir) {
      Ok(s) => s
      Err(e) => return Err((single_line(e.message()), 1))
    }
  } catch {
    (error : Error) =>
      return Err(
        (single_line("目录读取失败：\{dir}: \{error.to_string()}"), 1),
      )
  }
  let kind = @moodiainfo.disc_sniff(scan.cands)
  if json {
    Ok(disc_json(dir, kind, scan))
  } else {
    Ok(disc_text(dir, kind, scan))
  }
}

///|
/// 对象构造（core json 的 object 要 Map；逐对填入）
fn dn_json_object(pairs : Array[(String, @json.Json)]) -> @json.Json {
  let object : Map[String, @json.Json] = Map([])
  for pair in pairs {
    object[pair.0] = pair.1
  }
  @json.Json::object(object)
}

///|
/// Int64 原样写成 JSON 数字（repr），不经 Double 舍入——同根包 report_json.mbt 的 json_int64 写法
fn dn_json_int64(value : Int64) -> @json.Json {
  @json.Json::number(value.to_double(), repr=value.to_string())
}

///|
/// 盘目录 JSON：schema_version 用根包常量，kind / label 稳定；entries 只列入口文件事实（路径、长度、实读头），无 file_size / duration / tracks。
/// 序列化交 core json（引号 / 换行 / 控制字符 / Unicode 由标准库转义）。
fn disc_json(
  dir : String,
  kind : @moodiainfo.DiscKind,
  scan : DiscScan,
) -> String {
  let entries : Array[@json.Json] = []
  for c in scan.cands {
    entries.push(
      dn_json_object([
        ("path", @json.Json::string(c.path)),
        ("size", dn_json_int64(c.size)),
        ("head_read", @json.Json::number(c.head.length().to_double())),
      ]),
    )
  }
  let disc = dn_json_object([
    ("kind", @json.Json::string(disc_kind_id(kind))),
    ("label", @json.Json::string(kind.label())),
    ("root", @json.Json::string(dir)),
    ("dirs_scanned", @json.Json::number(scan.dirs_seen.to_double())),
    ("entries", @json.Json::array(entries)),
  ])
  let top = dn_json_object([
    ("schema_version", @json.Json::string(@moodiainfo.schema_version)),
    ("disc", disc),
  ])
  top.stringify()
}

///|
/// 稳定 kind 标识（与 DiscKind 一一对应）
fn disc_kind_id(kind : @moodiainfo.DiscKind) -> String {
  match kind {
    Unknown => "unknown"
    Bdmv => "bdmv"
    DvdVideo => "dvd_video"
  }
}

///|
/// 盘目录文本
fn disc_text(
  dir : String,
  kind : @moodiainfo.DiscKind,
  scan : DiscScan,
) -> String {
  let mut out = "目录：\{single_line(dir)}\n盘格式：\{kind.label()}\n扫过目录：\{scan.dirs_seen}\n"
  if scan.cands.is_empty() {
    out = out + "入口文件：无（未见 BDMV / VIDEO_TS 规范入口）\n"
  } else {
    out = out + "入口文件：\n"
    for c in scan.cands {
      out = out + "  \{single_line(c.path)}（\{c.size} 字节）\n"
    }
  }
  out
}

///|
/// 文本和 JSON 共用一次按需探测。
/// 读取器打开后立即登记关闭（defer）：探测抛错或被取消也会关闭，不漏文件句柄。
async fn read_report(
  path : String,
  json~ : Bool,
) -> Result[@moodiainfo.Report, String] {
  try {
    let reader = @file.FileReader::open(path)
    defer reader.close()
    Ok(probe_report(reader, json~))
  } catch {
    error => Err(error.to_string())
  }
}

///|
/// probe 只用前 512 字节识别 EBML，跨界的 DocType 会用 ? 补齐。
/// 仅文本模式对未读全的头沿用旧版 64 KiB 窗口。JSON 保持原报告。
async fn probe_report(
  reader : &@moodiainfo.Reader,
  json~ : Bool,
) -> @moodiainfo.Report {
  let report = @moodiainfo.probe(reader)
  if !json &&
    report.file_size > 512 &&
    report.container is Matroska(doc) &&
    (doc == "" || doc.has_suffix("?")) {
    let len = @moodiainfo.readable_count(
      length=report.file_size,
      at=0,
      len=65536,
    )
    let head = reader.read_exactly(at=0, len~)
    { ..report, container: @moodiainfo.sniff(head), }
  } else {
    report
  }
}
