///|
// r2c_help.mbt — `--help` / `-h`：在 `--` 之前出现即打印中文帮助到标准输出并退出 0。
// 帮助优先于其它一切参数（不读文件、不报参数错）；`--` 之后的 `--help` / `-h` 仍是文件路径（旧分发语义）。
// 文本只列本程序实际支持的选项与退出码，逐项与 main.mbt / m5_cli.mbt / m6_cli.mbt / r4c_cli.mbt 的解析保持一致。

///|
/// `--` 之前是否出现了 `--help` 或 `-h`（精确匹配，大小写敏感；`-help` / `--HELP` 不算）
fn cli_wants_help(args : Array[String]) -> Bool {
  for a in args {
    if a == "--" {
      return false
    }
    if a == "--help" || a == "-h" {
      return true
    }
  }
  false
}

///|
/// 完整帮助文本（中文；每行一条，无尾随空行）
fn cli_help_text() -> String {
  let lines : Array[String] = []
  lines.push(
    "用法：moodiainfo <文件>... 或 moodiainfo --json <文件> 或 moodiainfo [--json] --disc <目录>",
  )
  lines.push(
    "      moodiainfo --help | -h          打印本帮助（退出码 0，不读文件）",
  )
  lines.push("")
  lines.push("基本用法")
  lines.push(
    "  <文件>...                逐个打印中文媒体报告（文本）",
  )
  lines.push(
    "  --json <文件>            只输出 JSON 报告（多给路径时只读第一件）",
  )
  lines.push(
    "  --disc <目录>            识别 Blu-ray / DVD-Video 盘目录（文本）；加 --json 为 JSON",
  )
  lines.push("")
  lines.push("输出格式与语言（与下方四组输出模式互斥）")
  lines.push(
    "  --Output=Text|JSON|CSV|HTML|XML   输出格式（多文件：JSON 出数组，其余逐份）",
  )
  lines.push("  --Language=zh|en                 文本 / CSV / HTML 的用语")
  lines.push(
    "  --Full                           展开全部事实行（默认只给常用行）",
  )
  lines.push(
    "  --Inform=段名;模板               按模板逐行输出；段名 General|Video|Audio|Subtitle|Data|Timecode|Tags|Chapters，字段写成 %字段%",
  )
  lines.push(
    "  --ParseSpeed=0..1                读取预算（0 只读头窗；1 读全；缺省走旧路径）",
  )
  lines.push("")
  lines.push(
    "规范检查 / 对比 / 盘点（与 --Inform 及下方四组输出模式互斥）",
  )
  lines.push(
    "  --spec=<规范 JSON> <文件>...      按规范逐项核对；全部通过退出码 0，任一未通过 1",
  )
  lines.push(
    "  --spec=<规范 JSON> --batch=<目录>  对目录内全部文件做规范检查",
  )
  lines.push(
    "  --compare=<文件 A> <文件 B>       两文件事实对比（恰好两个路径）；完全一致 0，有差异 1",
  )
  lines.push(
    "  --batch=<目录>                    目录盘点（恰好一个目录；只报事实，不判定）",
  )
  lines.push("  可与 --Output / --Language / --Full / --ParseSpeed 组合")
  lines.push("")
  lines.push(
    "四个子包的输出模式（两两互斥，也不与上面各组及 --json / --disc 组合）",
  )
  lines.push(
    "  --standard=pbcore|ebucore|fims|niso-mix|revtmd|mpeg7 <文件>...   外部标准 XML（别名与大小写不敏感）",
  )
  lines.push(
    "  --lang=en|zh <文件>...                                          多语言文本报告",
  )
  lines.push(
    "  --template=<节;模板> <文件>...      或 --template-file=<路径> <文件>...   自定义模板（语法错退出码 2）",
  )
  lines.push(
    "  --trace [--trace-format=text|json] [--trace-depth=1..64] [--trace-max-nodes=1..1000000] [--trace-max-bytes=1..1099511627776] <文件>...",
  )
  lines.push(
    "                                                                  元素级结构追踪（四个 --trace-* 须与 --trace 同给）",
  )
  lines.push("")
  lines.push(
    "三个子包的输出模式（两两互斥，也不与上面各组及 --json / --disc 组合；退出码：参数错 2、文件读失败或未识别 1）",
  )
  lines.push(
    "  --tags [--tags-format=text|json] <文件>...                        标签块：ID3v1 / ID3v2 / APEv2 / Lyrics3 / FLAC VorbisComment（默认文本）",
  )
  lines.push(
    "  --codecs [--codecs-format=text|json] [--codecs-max-items=1..1000000] <文件>...   编码 / 字幕码流：WavPack / Monkey's Audio / DSD / AMR / PGS / VobSub 索引",
  )
  lines.push(
    "  --package [--package-format=text|json] <目录>                     目录包：Blu-ray / DVD-Video / P2 / XDCAM（递归枚举，深度 / 条目 / 字节有上限；路径任一段为符号链接即拒）",
  )
  lines.push("")
  lines.push("通用规则")
  lines.push(
    "  -- 之后一律当文件路径（含 --help / --json 这类写法）；不带新选项的旧分发没有这一语义",
  )
  lines.push(
    "  选项名与取值大小写不敏感（--output=csv 与 --Output=CSV 等价）；取值可写成 --opt=v 或 --opt v",
  )
  lines.push("  退出码 0：正常（含识别不出 unknown、--help）")
  lines.push(
    "  退出码 1：文件读不了 / 目录扫不了 / --spec 未通过 / --compare 有差异；单独 --json 无参沿用 1",
  )
  lines.push(
    "  退出码 2：参数缺值 / 取值非法 / 互斥选项同时出现 / 模板语法错 / --disc 参数不合法",
  )
  lines.join("\n")
}
