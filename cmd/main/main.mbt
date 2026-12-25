///|
/// 命令行入口。
///
/// 用法：
///   moon run cmd/main --target native -- --json <文件>   只输出 JSON 报告
///   moon run cmd/main --target native -- <文件>...       打印每个文件的容器类型
/// 有文件读不了时，退出码是 1。
fn main {
  let args = @env.args()
  if args.length() >= 3 && args[1] == "--json" {
    match json_report(args[2]) {
      Ok(json) => println(json)
      Err(message) => {
        eprintln(message)
        @env.exit(1)
      }
    }
    return
  }
  if args.length() < 2 {
    println("用法：moodiainfo <文件>...")
    return
  }
  let mut failed = 0
  for path in args[1:] {
    match read_head(path) {
      Ok(head) => {
        let container = @moodiainfo.sniff(head)
        println("\{path}: \{container.label()}")
      }
      Err(message) => {
        eprintln("\{path}: \{message}")
        failed = failed + 1
      }
    }
  }
  if failed > 0 {
    @env.exit(1)
  }
}

///|
/// 探测单个文件，返回 JSON 报告文本（Report::to_json_string() 的唯一输出）。
/// 读取器打开后立即登记关闭（defer）：探测抛错或被取消也会关闭，不漏文件句柄。
async fn json_report(path : String) -> Result[String, String] {
  try {
    let reader = @file.FileReader::open(path)
    defer reader.close()
    let report = @moodiainfo.probe(reader)
    Ok(report.to_json_string())
  } catch {
    error => Err(error.to_string())
  }
}

///|
/// 读文件开头的 `count` 个字节。文件更短时读到文件末尾。
/// 长度先在 64 位上取 min(文件长度, count) 再窄化（`readable_count`）；不先把文件长度
/// 转 Int32——≥ 2 GiB 的文件长度会回绕成负数或小值（2 GiB → 负数、4 GiB → 0），读错长度。
/// 文件打开后立即登记关闭（defer）：读失败也会关闭。
async fn read_head(
  path : String,
  count~ : Int32 = 65536,
) -> Result[Bytes, String] {
  try {
    let file = @fs.open(path, mode=@fs.ReadOnly)
    defer file.close()
    let head = file.read_exactly(
      @moodiainfo.readable_count(length=file.size(), at=0, len=count),
    )
    Ok(head)
  } catch {
    error => Err(error.to_string())
  }
}
