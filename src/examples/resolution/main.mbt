///|
/// 读一个本地视频文件，逐条打印视频轨的编码尺寸（宽 × 高，单位像素）。
fn main {
  match @env.args()[1:] {
    [path] =>
      print_resolution(path) catch {
        _ => {
          eprintln("无法读取视频文件。")
          @env.exit(1)
        }
      }
    _ =>
      println(
        "用法：moon run src/examples/resolution --target native -- <视频文件>",
      )
  }
}

///|
/// 打开文件探测一次，每条读到了有效尺寸（宽、高都是正数）的视频轨各打一行。
async fn print_resolution(path : String) -> Unit {
  let reader = @file.FileReader::open(path)
  defer reader.close()
  let report = @moodiainfo.probe(reader)
  let mut found = false
  for track in report.tracks {
    if track is Video(v) && v.width > 0 && v.height > 0 {
      println("视频轨 #\{v.id}：\{v.width} × \{v.height} 像素")
      found = true
    }
  }
  if !found {
    println("未读到视频分辨率。")
  }
}
