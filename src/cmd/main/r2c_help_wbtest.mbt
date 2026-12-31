///|
// r2c_help_wbtest.mbt — `--help` / `-h` 的白盒测试：帮助优先、退出码 0、不触碰文件；`--` 之后仍当路径；与其它参数共现；文本内容核对。

///|
async fn r2c_help_capture(args : Array[String]) -> (Int32, R4CSink) {
  r4c_dispatch_capture(args)
}

///|
async test "--help / -h: 打印帮助到标准输出、退出码 0、标准错误为空、不读文件" {
  let (c1, s1) = r2c_help_capture(["--help"])
  assert_eq(c1, 0)
  assert_eq(s1.err.length(), 0)
  assert_eq(s1.out.length(), 1)
  assert_true(s1.out[0].has_prefix("用法：moodiainfo"))
  let (c2, s2) = r2c_help_capture(["-h"])
  assert_eq(c2, 0)
  assert_eq(s2.err.length(), 0)
  assert_eq(s2.out.length(), 1)
  assert_eq(s2.out[0], s1.out[0])
}

///|
async test "--help 与其它参数共现：帮助优先，不报参数错、不读文件" {
  let (c1, s1) = r2c_help_capture(["--help", "x.mov"])
  assert_eq(c1, 0)
  assert_eq(s1.err.length(), 0)
  let (c2, s2) = r2c_help_capture(["x.mov", "--help"])
  assert_eq(c2, 0)
  assert_eq(s2.err.length(), 0)
  // 与非法取值共现：帮助仍优先（不报 --lang=fr 的错）
  let (c3, s3) = r4c_dispatch_capture(["--lang=fr", "--help", "x.mov"])
  assert_eq(c3, 0)
  assert_eq(s3.err.length(), 0)
  let (c4, s4) = r4c_dispatch_capture([
    "-h", "--trace", "--Output=JSON", "x.mov",
  ])
  assert_eq(c4, 0)
  assert_eq(s4.err.length(), 0)
  // 与 --disc / --json 共现：也是帮助
  let (c5, s5) = r4c_dispatch_capture(["--json", "--help", "--disc", "/tmp"])
  assert_eq(c5, 0)
  assert_eq(s5.err.length(), 0)
}

///|
async test "-- --help 仍是路径：当文件读不了 → 退出码 1，错误点名路径；`--` 之前的 --help 才算选项" {
  // 旧分发本身没有 `--` 语义："--" 与 "--help" 都当路径 → 两条读不了的错误，退出码 1
  let (c1, s1) = r4c_dispatch_capture(["--", "--help"])
  assert_eq(c1, 1)
  assert_eq(s1.out.length(), 0)
  assert_eq(s1.err.length(), 2)
  let mut saw = false
  for e in s1.err {
    if e.has_prefix("--help: ") {
      saw = true
    }
  }
  assert_true(saw)
  let (c2, s2) = r4c_dispatch_capture(["--lang=en", "--", "--help"])
  assert_eq(c2, 1)
  assert_eq(s2.out.length(), 0)
  guard s2.err.length() == 1 else { fail("应有一条错误") }
  assert_true(s2.err[0].has_prefix("--help: "))
  // `--` 之前的 -h 算选项
  let (c3, s3) = r4c_dispatch_capture(["-h", "--", "--help"])
  assert_eq(c3, 0)
  assert_eq(s3.err.length(), 0)
}

///|
async test "帮助文本：列出全部选项与取值、互斥说明、-- 语义、退出码；零对标工具名" {
  let (code, s) = r4c_dispatch_capture(["--help"])
  assert_eq(code, 0)
  assert_eq(s.out.length(), 1)
  guard s.out.length() == 1 else { fail("--help 应输出一段帮助") }
  let h = s.out[0]
  let opts : Array[String] = [
    "--json", "--disc", "--Output=Text|JSON|CSV|HTML|XML", "--Language=zh|en", "--Full",
    "--Inform=", "--ParseSpeed=", "--spec=", "--compare=", "--batch=", "--standard=pbcore|ebucore|fims|niso-mix|revtmd|mpeg7",
    "--lang=en|zh", "--template=", "--template-file=", "--trace", "--trace-format=text|json",
    "--trace-depth=1..64", "--trace-max-nodes=1..1000000", "--trace-max-bytes=1..1099511627776",
    "--help", "-h",
  ]
  for opt in opts {
    assert_true(h.contains(opt), msg=opt)
  }
  assert_true(h.contains("互斥"))
  assert_true(h.contains("退出码 0"))
  assert_true(h.contains("退出码 1"))
  assert_true(h.contains("退出码 2"))
  assert_true(h.contains("-- 之后"))
  // 对标工具名按片段拼接：本包源码不出现该字面
  assert_false(h.contains("Media" + "Info"))
  assert_false(h.contains("Media" + "Trace"))
  // 既有无参用法行原样出现在帮助首行（零破坏）
  assert_true(
    h.has_prefix(
      "用法：moodiainfo <文件>... 或 moodiainfo --json <文件> 或 moodiainfo [--json] --disc <目录>",
    ),
  )
  // 行数适中（10..60 行）
  let lines = h.split("\n").count()
  assert_true(lines >= 10 && lines <= 60, msg=lines.to_string())
}
