///|
/// 命令行入口。
///
/// 用法：
///   moon run src/cmd/main --target native -- --json <文件>   只输出 JSON 报告
///   moon run src/cmd/main --target native -- <文件>...       逐个打印中文媒体报告
/// 有文件读不了时，退出码是 1。
fn main {
  match @env.args()[1:] {
    [] =>
      println("用法：moodiainfo <文件>... 或 moodiainfo --json <文件>")
    ["--json"] => {
      eprintln("用法：moodiainfo --json <文件>")
      @env.exit(1)
    }
    ["--json", path, ..] =>
      match read_report(path, json=true) {
        Ok(report) => println(report.to_json_string())
        Err(message) => {
          eprintln(message)
          @env.exit(1)
        }
      }
    paths => {
      let mut failed = false
      for path in paths {
        match read_report(path, json=false) {
          Ok(report) => println(text_report(path, report))
          Err(message) => {
            eprintln("\{single_line(path)}: \{single_line(message)}")
            failed = true
          }
        }
      }
      if failed {
        @env.exit(1)
      }
    }
  }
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
