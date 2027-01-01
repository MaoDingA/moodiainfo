///|
// r8a_cli_wbtest.mbt — 三个子包（标签 / 编码 / 目录包）命令行接线的白盒测试（不写磁盘）。
// ①选项解析正反例（纯函数，四目标全跑）；②内存渲染：ID3v1 / AMR / 目录包夹具喂 r8a_tags_render / r8a_codecs_render / r8a_package_render；
// ③端到端 dn_main_dispatch 的错误路径（不读文件）：缺路径、坏取值、互斥、不存在文件 / 目录。

///|
/// 端到端输出收集器（复用 R4CSink）
async fn r8a_dispatch_capture(args : Array[String]) -> (Int32, R4CSink) {
  let s : R4CSink = { out: [], err: [], }
  let code = dn_main_dispatch(args, fn(x) { let _ = s.out.push(x) }, fn(x) {
    let _ = s.err.push(x)
  })
  (code, s)
}

///|
/// 128 字节 ID3v1 夹具
/// v1.1：comment 28 + 0 分隔 + track + genre，共 128 字节
fn r8a_id3v1() -> Bytes {
  b"TAG" +
  Bytes::from_array([0x54, 0x65, 0x73, 0x74]) +
  Bytes::make(26, 0) +
  Bytes::from_array([0x41, 0x72, 0x74]) +
  Bytes::make(27, 0) +
  Bytes::make(30, 0) +
  b"2024" +
  Bytes::make(28, 0) +
  Bytes::from_array([0, 7, 0x11])
}

///|
test "r8a_parse: --tags / --codecs / --package 三模式、取值写法、大小写归一" {
  for
    (input, want_mode, want_fmt, want_rest) in [
      (["--tags", "a.mp3"], "tags", "text", ["a.mp3"]),
      (["--tags-format=json", "--tags", "a.mp3"], "tags", "json", ["a.mp3"]),
      (["--TAGS", "A.MP3", "--tags-format", "JSON"], "tags", "json", ["A.MP3"]),
      (["--codecs", "a.amr"], "codecs", "text", ["a.amr"]),
      (
        ["--codecs-format=json", "--codecs-max-items=8", "--codecs", "a.amr"],
        "codecs",
        "json",
        ["a.amr"],
      ),
      (["--package", "/tmp/pkg"], "package", "text", ["/tmp/pkg"]),
      (
        ["--package-format=json", "--package", "pkg"],
        "package",
        "json",
        ["pkg"],
      ),
    ] {
    let o = r8a_parse(input)
    guard o is Ok(Some(p)) else { fail("应命中（\{input.length()} 项）") }
    assert_eq(p.mode, want_mode)
    assert_eq(p.format, want_fmt)
    // 路径是去掉选项与取值后的非 -- 参数
    assert_eq(p.rest, want_rest)
  }
  // 不在本组：None
  guard r8a_parse(["--trace", "a.mp4"]) is Ok(None) else {
    fail("--trace 不属于本组")
  }
  guard r8a_parse(["a.mp4"]) is Ok(None) else {
    fail("普通路径不属于本组")
  }
  guard r8a_parse([]) is Ok(None) else { fail("空参数不属于本组") }
  guard r8a_parse(["--tagsx", "a.mp3"]) is Ok(None) else {
    fail("--tagsx 不是本组选项")
  }
  // --codecs-max-items 默认沿用 CodecLimits::default().max_items
  guard r8a_parse(["--codecs", "a.amr"]) is Ok(Some(p)) else { fail("") }
  assert_eq(p.max_items, 65536)
  assert_eq(p.max_items, @codecs.CodecLimits::default().max_items)
}

///|
test "r8a_parse: 坏取值 / 互斥 / 缺路径 → Err 单行" {
  for
    (input, needle) in [
      (["--tags-format=binary", "--tags", "a.mp3"], "--tags-format"),
      (["--codecs-format=xml", "--codecs", "a.amr"], "--codecs-format"),
      (["--package-format=yaml", "--package", "p"], "--package-format"),
      (["--codecs-max-items=0", "--codecs", "a.amr"], "--codecs-max-items"),
      (["--codecs-max-items=abc", "--codecs", "a.amr"], "--codecs-max-items"),
      (["--codecs-max-items"], "--codecs-max-items"),
      (["--tags", "a.mp3", "--codecs", "b.amr"], "互斥"),
      (["--tags", "a.mp3", "--package", "p"], "互斥"),
      (["--tags"], "--tags"),
      (["--tags-format=json"], "--tags-format"),
      (["--package"], "--package"),
      (["--tags", "--trace", "a.mp4"], "不与"),
      (["--codecs", "--json", "a.amr"], "不与"),
      (["--package", "--disc", "p"], "不与"),
    ] {
    guard r8a_parse(input) is Err(message) else {
      fail("应报错（第 \{input.length()} 项）")
    }
    assert_true(message.contains(needle))
    assert_false(message.contains("\n"))
  }
  // `--` 之后的 --tags 当路径
  guard r8a_parse(["--", "--tags"]) is Ok(None) else {
    fail("-- 之后的 --tags 是路径")
  }
  // 对称互斥：旧组选项在前、本组标志在后 → Err(2)；`--` 之后不再扫描 → 回落
  guard r8a_parse(["--json", "--tags", "a.mp3"]) is Err(m1) else {
    fail("--json --tags 应互斥")
  }
  assert_true(m1.contains("不与"))
  guard r8a_parse(["--trace", "--codecs", "a.amr"]) is Err(m2) else {
    fail("--trace --codecs 应互斥")
  }
  assert_true(m2.contains("不与"))
  guard r8a_parse(["--json", "--", "--tags"]) is Ok(None) else {
    fail("-- 之后的 --tags 是路径，应回落")
  }
  guard r8a_parse(["--tags", "a.mp3", "--", "--codecs"]) is Ok(Some(p)) else {
    fail("")
  }
  assert_eq(p.rest, ["a.mp3"])
  assert_eq(p.rest_after_ddash, ["--codecs"])
  assert_true(p.has_ddash)
}

///|
test "r8a_tags_render: ID3v1 夹具 text / json；不认识的字节 → None；截断 / 坏魔数如实" {
  let d = r8a_id3v1()
  let text = r8a_tags_render(d, "text", "x.mp3")
  guard text is Some(t) else { fail("应解析") }
  // 带 track 的 v1.1：version 报 11
  // 空字段（album / comment 全零）不收：entries=5
  assert_true(
    t.has_prefix(
      "# file_offset=0\n[id3v1] offset=0 size=128 version=11 entries=5\n",
    ),
  )
  assert_true(t.contains("  TITLE: Test\n"))
  assert_true(t.contains("  GENRE: Rock\n"))
  let json = r8a_tags_render(d, "json", "x.mp3")
  guard json is Some(j) else { fail("") }
  guard @json.parse(j) is Object(_) else { fail("应为 JSON 对象") }
  assert_true(j.contains("\"file\": \"x.mp3\""))
  assert_true(j.contains("\"file_offset\": 0"))
  assert_true(j.contains("\"kind\": \"id3v1\""))
  // 空字节：不认识
  assert_true(r8a_tags_render(Bytes::make(300, 0), "text", "x.mp3") is None)
  // 不足 128 字节：不认识
  assert_true(r8a_tags_render(d[0:100].to_owned(), "text", "x.mp3") is None)
  // 坏魔数
  let bad = d.to_array()
  bad[0] = 0x58
  assert_true(r8a_tags_render(Bytes::from_array(bad), "text", "x.mp3") is None)
  // ID3v2 头 + 0 帧 + 尾 ID3v1：两块都列出，顺序按文件位置（v2 在前）
  let v2hdr = b"ID3\x03\x00\x00\x00\x00\x00\x0a" + Bytes::make(10, 0)
  let two = v2hdr + d
  let rt = r8a_tags_render(two, "text", "x.mp3")
  guard rt is Some(t2) else { fail("") }
  assert_true(
    t2.has_prefix(
      "# file_offset=0\n[id3v2.3] offset=0 size=20 version=3 entries=0\n",
    ),
  )
  assert_true(t2.contains("# file_offset=20\n[id3v1] offset=0 size=128"))
}

///|
test "r8a_codecs_render: AMR 夹具 text / json、max_items 生效；unknown → None" {
  // FT7 帧 32 字节（含头字节）：完整一帧
  let frame = Bytes::from_array([0x3C]) + Bytes::make(31, 0x55)
  let amr = b"#!AMR\n" + frame
  let text = r8a_codecs_render(amr, "text", 65536)
  guard text is Some(t) else { fail("应解析") }
  assert_true(
    t.has_prefix(
      "[amr_nb] total_size=38 bytes_analyzed=38 items=1 skipped=0 schema_version=1.0",
    ),
  )
  assert_true(t.contains("  frames: 1\n"))
  let json = r8a_codecs_render(amr, "json", 65536)
  guard json is Some(j) else { fail("") }
  guard @json.parse(j) is Object(_) else { fail("") }
  assert_true(j.contains("\"kind\": \"amr_nb\""))
  // max_items=1：两帧时第二帧前停下
  let two = b"#!AMR\n" + frame + frame
  let lim = r8a_codecs_render(two, "text", 1)
  guard lim is Some(t2) else { fail("") }
  assert_true(t2.contains("stop_reason=max_items"))
  // unknown
  assert_true(r8a_codecs_render(b"nothing here", "text", 65536) is None)
}

///|
test "r8a_package_render: 纯内存路径 + 字节 → text / json；空列表也如实" {
  let paths = ["BDMV/index.bdmv", "BDMV/CLIPINF/00000.clpi"]
  let files : Array[(String, Bytes)] = [
    (
      "BDMV/index.bdmv",
      b"INDX" +
      Bytes::from_array([0, 1, 0, 0]) +
      Bytes::make(8, 0) +
      b"MOBJ0100" +
      Bytes::make(40, 0) +
      b"MPLS0100" +
      Bytes::make(40, 0),
    ),
  ]
  let text = r8a_package_render(paths, files, "text")
  assert_true(
    text.contains("kind=blu_ray") ||
    text.contains("blu") ||
    text.contains("BDMV"),
  )
  let json = r8a_package_render(paths, files, "json")
  guard @json.parse(json) is Object(_) else { fail("") }
  // 空目录：unknown，不崩
  let empty = r8a_package_render([], [], "text")
  assert_true(empty.length() > 0)
  guard @json.parse(r8a_package_render([], [], "json")) is Object(_) else {
    fail("")
  }
}

///|
async test "r8a dispatch: 错误路径退出码（缺路径 2、坏取值 2、互斥 2、不存在文件 1、不存在目录 2）" {
  let (c1, s1) = r8a_dispatch_capture(["--tags"])
  assert_eq(c1, 2)
  assert_true(s1.err[0].contains("--tags"))
  let (c2, s2) = r8a_dispatch_capture(["--codecs-format=xml", "--codecs", "x"])
  assert_eq(c2, 2)
  assert_true(s2.err[0].contains("--codecs-format"))
  let (c3, s3) = r8a_dispatch_capture(["--tags", "a", "--package", "b"])
  assert_eq(c3, 2)
  assert_true(s3.err[0].contains("互斥"))
  let (c4, s4) = r8a_dispatch_capture(["--tags", "/nonexistent/r8a/none.mp3"])
  assert_eq(c4, 1)
  assert_true(s4.err[0].contains("none.mp3"))
  let (c5, s5) = r8a_dispatch_capture(["--package", "/nonexistent/r8a/dir"])
  assert_eq(c5, 2)
  assert_true(s5.err[0].contains("dir"))
  let (c6, s6) = r8a_dispatch_capture(["--json", "--tags", "a.mp3"])
  assert_eq(c6, 2)
  assert_true(s6.err[0].contains("不与"))
  let (c7, _) = r8a_dispatch_capture(["--trace", "--codecs", "a.amr"])
  assert_eq(c7, 2)
}

///|
async test "r8a: 旧选项零退化（--help 仍 0；--trace 无路径仍 2；--json 缺参仍 1；--disc 缺参仍 2）" {
  let (h, sh) = r8a_dispatch_capture(["--help"])
  assert_eq(h, 0)
  assert_true(sh.out[0].contains("--tags"))
  assert_true(sh.out[0].contains("--codecs"))
  assert_true(sh.out[0].contains("--package"))
  assert_true(sh.out[0].contains("--trace"))
  let (t, _) = r8a_dispatch_capture(["--trace"])
  assert_eq(t, 2)
  let (j, _) = r8a_dispatch_capture(["--json"])
  assert_eq(j, 1)
  let (d, _) = r8a_dispatch_capture(["--disc"])
  assert_eq(d, 2)
}

///|
/// 目录含断链符号链接时：跳过并计数，后续常规文件仍完整枚举（临时件只在本包 `_build/r8a_cli_test_<ts>/`，用完即删）
async test "r8a_scan_package_dir: skipped entries are counted and do not stop the enumeration" {
  // 扫描入口从 cwd 起按 `/` 逐段核：绝对路径的 Windows 形态（反斜杠 / 盘符 / UNC）与 `..` 段一律语法拒，
  // 所以不能把系统临时目录的绝对路径（Windows 上是反斜杠 + 盘符）直接喂进去；临时件放 `_build/` 下、
  // 用 cwd 相对路径，三个平台同一写法（与 m5 / m6 / dn2 同一工位）。断链与别名两个符号链接照常建立、照常被跳过计数。
  let root = "_build/r8a_cli_test_r8a_fix1_" + @async.now().to_string()
  defer @fs.remove(root, recursive=true, allow_missing=true)
  @fs.mkdir("\{root}/BDMV/CLIPINF", recursive=true)
  @fs.write_binary("\{root}/BDMV/index.bdmv", b"INDX0100" + Bytes::make(40, 0))
  @fs.symlink(target="\{root}/BDMV/nothing-here", "\{root}/BDMV/dangling")
  @fs.symlink(target="\{root}/BDMV/index.bdmv", "\{root}/BDMV/alias")
  @fs.write_binary(
    "\{root}/BDMV/CLIPINF/00000.clpi",
    b"HDMV0200" + Bytes::make(40, 0),
  )
  let scanned = r8a_scan_package_dir(root)
  let err_text = match scanned {
    Err(e) => e
    Ok(_) => "-"
  }
  guard scanned is Ok((paths, files, skipped)) else {
    fail("应扫描成功：root=\{root} err=\{err_text}")
  }
  assert_eq(skipped, 2)
  // 两个常规文件都被完整枚举（断链与别名两个符号链接被跳过）；顺序由实现 sort 决定，这里不依赖
  assert_eq(paths.length(), 2)
  assert_true(paths.contains("BDMV/index.bdmv"))
  assert_true(paths.contains("BDMV/CLIPINF/00000.clpi"))
  assert_eq(files.length(), 2)
  let text = r8a_package_render(paths, files, "text", skipped~)
  assert_true(text.contains("\ncli_skipped_entries=2\n"))
  let json = r8a_package_render(paths, files, "json", skipped~)
  assert_true(json.contains("\"cli_skipped_entries\": 2"))
  assert_true(json.contains("\"kind\": \"BDMV\""))
}
