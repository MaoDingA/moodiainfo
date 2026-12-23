///|
/// 命令行入口：对每个参数文件读开头的 64 KiB，打印识别出的容器类型。
///
/// 用法：moon run cmd/main --target native -- <文件>...
/// 有文件读不了时，退出码是 1。
async fn main {
  let args = @env.args()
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
/// 读文件开头的 `count` 个字节。文件更短时读到文件末尾。
async fn read_head(
  path : String,
  count~ : Int32 = 65536,
) -> Result[Bytes, String] {
  try {
    let file = @fs.open(path, mode=@fs.ReadOnly)
    let size = file.size().to_int()
    let head = file.read_exactly(if size < count { size } else { count })
    file.close()
    Ok(head)
  } catch {
    error => Err(error.to_string())
  }
}
