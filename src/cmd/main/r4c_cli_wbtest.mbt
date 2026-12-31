///|
// r4c_cli_wbtest.mbt — 四子包命令行接线的白盒测试（不写磁盘）。
// ①选项解析正反例（纯函数，四目标全跑）；②本组内互斥与跨组互斥（纯函数）；
// ③渲染接线：内存 WAV 夹具经 probe 得到 Report，喂 --standard 六种 / --lang / --template（async）；
// ④追踪：MemoryReader 走 r4c_trace_with_reader，文本 / JSON（async）；⑤端到端 dn_main_dispatch 的错误路径（不读文件）。

///|
/// 端到端输出收集器
struct R4CSink {
  out : Array[String]
  err : Array[String]
}

///|
async fn r4c_dispatch_capture(args : Array[String]) -> (Int32, R4CSink) {
  let s : R4CSink = { out: [], err: [], }
  let code = dn_main_dispatch(args, fn(x) { let _ = s.out.push(x) }, fn(x) {
    let _ = s.err.push(x)
  })
  (code, s)
}

///|
/// 六种标准的规范名与 parse_standard_format 的别名归一
test "r4c_parse: --standard 六种规范名、别名与大小写都归一到规范名" {
  for
    (input, want) in [
      ("pbcore", "pbcore"),
      ("PBCore2.1", "pbcore"),
      ("ebucore", "ebucore"),
      ("EBU-Core", "ebucore"),
      ("fims", "fims"),
      ("FIMS-1.3", "fims"),
      ("niso-mix", "niso-mix"),
      ("niso", "niso-mix"),
      ("MIX", "niso-mix"),
      ("revtmd", "revtmd"),
      ("reVTMD-0.1", "revtmd"),
      ("mpeg7", "mpeg7"),
      ("MPEG-7", "mpeg7"),
    ] {
    match r4c_parse(["--standard=\{input}", "f.mov"]) {
      Ok(Some(o)) => {
        assert_eq(o.standard, Some(want))
        assert_eq(o.rest, ["f.mov"])
        assert_true(o.has_new)
      }
      _ => fail("应解析成功：\{input}")
    }
  }
  // 空格形式
  match r4c_parse(["--standard", "pbcore", "f.mov"]) {
    Ok(Some(o)) => {
      assert_eq(o.standard, Some("pbcore"))
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("--standard pbcore 应解析成功")
  }
  // 选项名大小写
  match r4c_parse(["--STANDARD=mpeg7", "f.mov"]) {
    Ok(Some(o)) => assert_eq(o.standard, Some("mpeg7"))
    _ => fail("--STANDARD=mpeg7 应解析成功")
  }
}

///|
test "r4c_parse: --lang 按 parse_locale 的别名归一到 en / zh" {
  for
    (input, want) in [
      ("en", "en"),
      ("en-US", "en"),
      ("English", "en"),
      ("zh", "zh"),
      ("zh-Hans", "zh"),
      ("ZH-CN", "zh"),
    ] {
    match r4c_parse(["--lang=\{input}", "f.mov"]) {
      Ok(Some(o)) => assert_eq(o.lang, Some(want))
      _ => fail("应解析成功：\{input}")
    }
  }
  match r4c_parse(["--lang", "zh", "f.mov"]) {
    Ok(Some(o)) => {
      assert_eq(o.lang, Some("zh"))
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("--lang zh 应解析成功")
  }
}

///|
test "r4c_parse: --template 编译成功后保留原文与编译结果" {
  match r4c_parse(["--template=General;%Format% %FileSize%", "f.mov"]) {
    Ok(Some(o)) => {
      assert_eq(o.template, Some("General;%Format% %FileSize%"))
      assert_true(o.compiled is Some(_))
      assert_eq(o.template_file, None)
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("合法模板应解析成功")
  }
  // 空格形式
  match r4c_parse(["--template", "General;%Format%", "f.mov"]) {
    Ok(Some(o)) => {
      assert_eq(o.template, Some("General;%Format%"))
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("--template 空格形式应解析成功")
  }
  // 单行模式（没有节前缀的整段当 General）
  match r4c_parse(["--template=%Format%", "f.mov"]) {
    Ok(Some(o)) => assert_true(o.compiled is Some(_))
    _ => fail("单行模板应编译成功")
  }
}

///|
test "r4c_parse: --template-file 只记路径，不在此读文件" {
  match r4c_parse(["--template-file=/tmp/x.tpl", "f.mov"]) {
    Ok(Some(o)) => {
      assert_eq(o.template_file, Some("/tmp/x.tpl"))
      assert_eq(o.compiled, None)
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("--template-file 应解析成功")
  }
  match r4c_parse(["--template-file", "/tmp/x.tpl", "f.mov"]) {
    Ok(Some(o)) => assert_eq(o.template_file, Some("/tmp/x.tpl"))
    _ => fail("--template-file 空格形式应解析成功")
  }
}

///|
test "r4c_parse: --trace 系列取值与上限" {
  match r4c_parse(["--trace", "f.mov"]) {
    Ok(Some(o)) => {
      assert_true(o.trace)
      assert_eq(o.trace_format, "text")
      assert_eq(o.trace_depth, 16)
      assert_eq(o.trace_max_nodes, 4096)
      assert_eq(o.trace_max_bytes, 67108864L)
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("--trace 应解析成功")
  }
  match
    r4c_parse([
      "--trace", "--trace-format=JSON", "--trace-depth=64", "--trace-max-nodes=1000000",
      "--trace-max-bytes=1099511627776", "f.mov",
    ]) {
    Ok(Some(o)) => {
      assert_eq(o.trace_format, "json")
      assert_eq(o.trace_depth, 64)
      assert_eq(o.trace_max_nodes, 1000000)
      assert_eq(o.trace_max_bytes, 1099511627776L)
      let limits = r4c_trace_limits(o)
      assert_eq(limits.max_depth, 64)
      assert_eq(limits.max_nodes, 1000000)
      assert_eq(limits.max_bytes, 1099511627776L)
    }
    _ => fail("trace 全参数应解析成功")
  }
  // 空格形式与大小写
  match r4c_parse(["--TRACE", "--Trace-Format", "Json", "f.mov"]) {
    Ok(Some(o)) => {
      assert_true(o.trace)
      assert_eq(o.trace_format, "json")
      assert_eq(o.rest, ["f.mov"])
    }
    _ => fail("trace 空格形式应解析成功")
  }
}

///|
test "r4c_parse: 没有本组选项 → None；`--` 之后一律当路径；非本组的 --tracex / --languages 不是本组选项" {
  match r4c_parse([]) {
    Ok(None) => ()
    _ => fail("空参数应为 None")
  }
  match r4c_parse(["--json", "f.mov"]) {
    Ok(None) => ()
    _ => fail("--json 不是本组选项")
  }
  match r4c_parse(["--Output=JSON", "f.mov"]) {
    Ok(None) => ()
    _ => fail("--Output 不是本组选项")
  }
  match r4c_parse(["--tracex", "--languages", "--standardx=pbcore", "f.mov"]) {
    Ok(None) => ()
    _ => fail("近似名不是本组选项")
  }
  match r4c_parse(["--lang=en", "--", "--standard=pbcore", "f.mov"]) {
    Ok(Some(o)) => assert_eq(o.rest, ["--standard=pbcore", "f.mov"])
    _ => fail("-- 之后的参数应全部当路径")
  }
}

///|
test "r4c_parse: 缺值 / 非法取值 / 越界 → Err 单行中文" {
  let bad : Array[(Array[String], String)] = [
    (["--standard"], "--standard 缺少取值"),
    (["--lang"], "--lang 缺少取值"),
    (["--template"], "--template 缺少取值"),
    (["--template-file"], "--template-file 缺少取值"),
    (["--trace", "--trace-format"], "--trace-format 缺少取值"),
    (["--trace", "--trace-depth"], "--trace-depth 缺少取值"),
    (["--standard=dublin", "f.mov"], "--standard 取值非法：dublin"),
    (["--lang=fr", "f.mov"], "--lang 取值非法：fr"),
    (["--template=", "f.mov"], "--template 取值为空"),
    (["--template-file=", "f.mov"], "--template-file 取值为空"),
    (
      ["--template=General;%NoSuch%", "f.mov"],
      "--template 模板语法错：未知字段 NoSuch (at offset 8)",
    ),
    (
      ["--template=Codec; x", "f.mov"],
      "--template 模板语法错：未知节名 Codec (at offset 0)",
    ),
    (
      ["--trace", "--trace-format=xml", "f.mov"],
      "--trace-format 取值非法：xml",
    ),
    (["--trace", "--trace-depth=0", "f.mov"], "--trace-depth 取值非法：0"),
    (
      ["--trace", "--trace-depth=65", "f.mov"],
      "--trace-depth 取值非法：65",
    ),
    (
      ["--trace", "--trace-depth=-1", "f.mov"],
      "--trace-depth 取值非法：-1",
    ),
    (
      ["--trace", "--trace-depth=abc", "f.mov"],
      "--trace-depth 取值非法：abc",
    ),
    (
      ["--trace", "--trace-depth=1.5", "f.mov"],
      "--trace-depth 取值非法：1.5",
    ),
    (
      ["--trace", "--trace-depth=99999999999999999999", "f.mov"],
      "--trace-depth 取值非法",
    ),
    (
      ["--trace", "--trace-max-nodes=0", "f.mov"],
      "--trace-max-nodes 取值非法：0",
    ),
    (
      ["--trace", "--trace-max-nodes=1000001", "f.mov"],
      "--trace-max-nodes 取值非法：1000001",
    ),
    (
      ["--trace", "--trace-max-bytes=0", "f.mov"],
      "--trace-max-bytes 取值非法：0",
    ),
    (
      ["--trace", "--trace-max-bytes=1099511627777", "f.mov"],
      "--trace-max-bytes 取值非法：1099511627777",
    ),
    (
      ["--trace-format=json", "f.mov"],
      "--trace-format 须与 --trace 一起给",
    ),
    (["--trace-depth=3", "f.mov"], "--trace-depth 须与 --trace 一起给"),
    (
      ["--trace-max-nodes=3", "f.mov"],
      "--trace-max-nodes 须与 --trace 一起给",
    ),
    (
      ["--trace-max-bytes=3", "f.mov"],
      "--trace-max-bytes 须与 --trace 一起给",
    ),
    (
      ["--lang=en", "--standard=pbcore", "f.mov"],
      "--standard 与 --lang 不能同时给出",
    ),
    (["--lang=en", "--trace", "f.mov"], "--lang 与 --trace 不能同时给出"),
    (
      ["--trace", "--template=General;%Format%", "f.mov"],
      "--template 与 --trace 不能同时给出",
    ),
    (
      ["--lang=en", "--template=General;%Format%", "f.mov"],
      "--lang 与 --template 不能同时给出",
    ),
    (
      ["--standard=pbcore", "--trace", "f.mov"],
      "--standard 与 --trace 不能同时给出",
    ),
    (
      ["--template=General;%Format%", "--template-file=/tmp/x", "f.mov"],
      "--template 不与 --template-file 组合",
    ),
  ]
  for idx, pair in bad {
    let args = pair.0
    let prefix = pair.1
    match r4c_parse(args) {
      Err(message) => {
        assert_true(message.has_prefix(prefix), msg=message)
        assert_false(message.contains("\n"), msg=message)
      }
      Ok(_) => fail("应报错（第 \{idx} 组）")
    }
  }
}

///|
test "r4c_parse_uint: 只认十进制数字；空、负号、小数、字母、19 位以上、溢出都 None" {
  assert_eq(r4c_parse_uint("0"), Some(0L))
  assert_eq(r4c_parse_uint("1"), Some(1L))
  assert_eq(r4c_parse_uint("1099511627776"), Some(1099511627776L))
  assert_eq(r4c_parse_uint("9223372036854775807"), Some(9223372036854775807L))
  assert_eq(r4c_parse_uint(""), None)
  assert_eq(r4c_parse_uint("-1"), None)
  assert_eq(r4c_parse_uint("1.5"), None)
  assert_eq(r4c_parse_uint("abc"), None)
  assert_eq(r4c_parse_uint(" 1"), None)
  assert_eq(r4c_parse_uint("1 "), None)
  assert_eq(r4c_parse_uint("1234567890123456789"), Some(1234567890123456789L))
  assert_eq(r4c_parse_uint("12345678901234567890"), None)
  assert_eq(r4c_parse_uint("9223372036854775808"), None)
  // 前导零允许（靠溢出检查兜底）
  assert_eq(r4c_parse_uint("00000000000000000001"), Some(1L))
  assert_eq(r4c_parse_uint("00000000000000000000000"), Some(0L))
}

///|
test "r4c_conflicts: 与 m5 / m6 / --json / --disc 的任一组合都显式报错" {
  let f = "tests/corpus/samples/timecode_mov_qt.mov"
  let bad : Array[(Array[String], String)] = [
    (["--standard=pbcore", "--Output=JSON", f], "不与 --Output"),
    (["--lang=en", "--Output=Text", f], "不与 --Output"),
    (["--trace", "--Inform=General;%Format%", f], "不与 --Output"),
    (["--trace", "--Language=zh", f], "不与 --Output"),
    (["--trace", "--ParseSpeed=0.5", f], "不与 --Output"),
    (["--trace", "--Full", f], "不与 --Output"),
    (["--trace", "--Output"], "不与 --Output"),
    (["--trace", "--spec", "/tmp/x.json", f], "不与 --spec"),
    (["--trace", "--compare", "a.mov", "b.mov"], "不与 --spec"),
    (["--trace", "--batch", "/tmp"], "不与 --spec"),
    (["--standard=pbcore", "--json", f], "不与 --json"),
    (["--lang=en", f, "--json"], "不与 --json"),
    (["--trace", "--disc", "/tmp"], "不与 --disc"),
    (["--trace", "f.mov", "--disc"], "不与 --disc"),
  ]
  for idx, triple in bad {
    let args = triple.0
    let fragment = triple.1
    match r4c_parse(args) {
      Ok(Some(o)) =>
        match r4c_conflicts(args, o.rest_before_ddash) {
          Err(message) => assert_true(message.contains(fragment), msg=message)
          Ok(_) => fail("应报冲突（第 \{idx} 组）")
        }
      _ => fail("本组选项应先解析成功（第 \{idx} 组）")
    }
  }
  // 只有本组选项 → 不冲突
  match r4c_parse(["--trace", f]) {
    Ok(Some(o)) =>
      assert_eq(r4c_conflicts(["--trace", f], o.rest_before_ddash), Ok(()))
    _ => fail("--trace 应解析成功")
  }
  match r4c_parse(["--lang=en", "--", "--json", f]) {
    Ok(Some(o)) => {
      // `--` 之后的 --json 是路径，不是旧标志
      assert_eq(o.rest, ["--json", f])
      assert_eq(o.rest_before_ddash, [])
      assert_eq(
        r4c_conflicts(["--lang=en", "--", "--json", f], o.rest_before_ddash),
        Ok(()),
      )
    }
    _ => fail("--lang=en -- --json 应解析成功")
  }
}

///|
async test "r4c_render_report: --standard 六种都从同一份 Report 产出带 XML 声明的标准文档" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(m5_wav()))
  let roots = [
    ("pbcore", "<pbcoreDescriptionDocument"),
    ("ebucore", "<ebuCoreMain"),
    ("fims", "<bms:bmContent"),
    ("niso-mix", "<mix:mix"),
    ("revtmd", "<revtmd"),
    ("mpeg7", "<Mpeg7"),
  ]
  for (name, root_tag) in roots {
    match r4c_parse(["--standard=\{name}", "x.wav"]) {
      Ok(Some(o)) => {
        let text = r4c_render_report(o, report)
        assert_true(
          text.has_prefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"),
          msg=name,
        )
        assert_true(text.contains(root_tag), msg=name)
        assert_false(text.contains("NaN"), msg=name)
      }
      _ => fail("--standard=\{name} 应解析成功")
    }
  }
}

///|
async test "r4c_render_report: --lang=en / zh 用 i18n 的本地化文本；--template 用模板展开，缺字段空串" {
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(m5_wav()))
  match r4c_parse(["--lang=en", "x.wav"]) {
    Ok(Some(o)) => {
      let en = r4c_render_report(o, report)
      assert_true(en.has_prefix("General\n"))
      assert_true(en.contains("Format: WAV"))
      assert_true(en.contains("Audio #1"))
    }
    _ => fail("--lang=en 应解析成功")
  }
  match r4c_parse(["--lang=zh", "x.wav"]) {
    Ok(Some(o)) => {
      let zh = r4c_render_report(o, report)
      assert_true(zh.has_prefix("常规\n"))
      assert_true(zh.contains("格式: WAV"))
    }
    _ => fail("--lang=zh 应解析成功")
  }
  // 多节模板用真换行分隔（同一行写 `|Video;…` 属于单行模式、整段归 General）
  match
    r4c_parse([
      "--template=General;%Format%|%FileSize%|%Width%\nVideo;%Codec%", "x.wav",
    ]) {
    Ok(Some(o)) => {
      let t = r4c_render_report(o, report)
      // WAVE 没有视频轨：Video 段不输出；Width 在 General 节取不到 → 空串（末尾不再有分隔符）
      assert_eq(t, "WAV|\{report.file_size}|")
    }
    _ => fail("--template 应解析成功")
  }
  // 单行模式：整段归 General，`Video;%Codec%` 字面保留、%Codec% 取不到 → 空
  match
    r4c_parse([
      "--template=General;%Format%|%FileSize%|%Width%|Video;%Codec%", "x.wav",
    ]) {
    Ok(Some(o)) =>
      assert_eq(r4c_render_report(o, report), "WAV|\{report.file_size}||Video;")
    _ => fail("单行模板应解析成功")
  }
}

///|
async test "r4c_trace_with_reader: MemoryReader 走 trace_reader，文本与 JSON 两种渲染" {
  match r4c_parse(["--trace", "x.wav"]) {
    Ok(Some(o)) => {
      let text = r4c_trace_with_reader(@moodiainfo.memory_reader(m5_wav()), o)
      assert_true(
        text.has_prefix(
          "format=riff total_size=\{m5_wav().length()} bytes_analyzed=\{m5_wav().length()} nodes=",
        ),
      )
      assert_true(text.contains("[00000000] size="))
      assert_true(text.contains(" fmt "))
      assert_false(text.contains("stop_reason"))
    }
    _ => fail("--trace 应解析成功")
  }
  match r4c_parse(["--trace", "--trace-format=json", "x.wav"]) {
    Ok(Some(o)) => {
      let json = r4c_trace_with_reader(@moodiainfo.memory_reader(m5_wav()), o)
      guard @json.parse(json) is Object(obj) else { fail("应为 JSON 对象") }
      assert_eq(obj.get("schema_version"), Some(@json.Json::string("1.0")))
      assert_eq(obj.get("format"), Some(@json.Json::string("riff")))
      assert_eq(obj.get("stop_reason"), Some(@json.null))
    }
    _ => fail("--trace --trace-format=json 应解析成功")
  }
  match
    r4c_parse(["--trace", "--trace-max-bytes=8", "--trace-format=json", "x.wav"]) {
    Ok(Some(o)) => {
      let json = r4c_trace_with_reader(@moodiainfo.memory_reader(m5_wav()), o)
      guard @json.parse(json) is Object(obj) else { fail("应为 JSON 对象") }
      // Int64 原样数字（带 repr）：按文本核对，不经 Double
      assert_true(json.contains("\"bytes_analyzed\": 8,"), msg=json)
      assert_eq(obj.get("truncated"), Some(@json.Json::boolean(true)))
      assert_eq(
        obj.get("stop_reason"),
        Some(@json.Json::string("truncated_input")),
      )
    }
    _ => fail("--trace-max-bytes=8 应解析成功")
  }
}

///|
/// 端到端（不读文件）：错误路径的退出码与输出通道
async test "dn_main_dispatch: 本组选项的错误路径——非法取值 2、冲突 2、缺文件用法 2、模板语法错 2、模板文件不存在 2" {
  let run = r4c_dispatch_capture
  let (c1, s1) = run(["--lang=fr", "x.mov"])
  assert_eq(c1, 2)
  assert_eq(s1.err, ["--lang 取值非法：fr（可选 en|zh）"])
  assert_eq(s1.out, [])
  let (c2, s2) = run(["--trace", "--Output=JSON", "x.mov"])
  assert_eq(c2, 2)
  assert_true(s2.err[0].contains("不与 --Output"))
  let (c3, s3) = run(["--trace"])
  assert_eq(c3, 2)
  assert_eq(s3.err.length(), 1)
  assert_true(s3.err[0].has_prefix("用法：moodiainfo --standard="))
  assert_true(s3.err[0].contains("--trace-max-bytes=1..1099511627776"))
  assert_eq(s3.out, [])
  let (c4, s4) = run(["--template=General;%Bad%", "x.mov"])
  assert_eq(c4, 2)
  assert_true(s4.err[0].has_prefix("--template 模板语法错："))
  let (c5, s5) = run(["--template-file=/tmp/r4c_no_such_template.txt", "x.mov"])
  assert_eq(c5, 2)
  assert_eq(s5.out, [])
  let (c6, s6) = run(["--standard=pbcore"])
  assert_eq(c6, 2)
  assert_true(s6.err[0].has_prefix("用法："))
}

///|
/// 端到端：没有本组选项时旧分发逐字不变（用法行、单独 --json 仍 1、--disc 缺参 2）
async test "dn_main_dispatch: 旧分发零变化" {
  let run = r4c_dispatch_capture
  let (c0, s0) = run([])
  assert_eq(c0, 0)
  assert_eq(s0.out, [
    "用法：moodiainfo <文件>... 或 moodiainfo --json <文件> 或 moodiainfo [--json] --disc <目录>",
  ])
  let (c1, s1) = run(["--json"])
  assert_eq(c1, 1)
  assert_eq(s1.err, [
    "用法：moodiainfo --json <文件> 或 moodiainfo --json --disc <目录>",
  ])
  let (c2, s2) = run(["--disc"])
  assert_eq(c2, 2)
  assert_eq(s2.err, ["用法：moodiainfo --disc <目录>"])
  let (c3, s3) = run(["--json", "--disc"])
  assert_eq(c3, 2)
  assert_eq(s3.err, ["用法：moodiainfo --json --disc <目录>"])
  // 近似名不是本组选项：`--tracex` 当文件路径走旧分发 → 读不了 → 1
  let (c4, s4) = run(["--tracex"])
  assert_eq(c4, 1)
  assert_true(s4.err[0].has_prefix("--tracex: "))
}

///|
test "r4c_usage: 列出四组选项、取值范围与互斥说明，单次换行分段" {
  let u = r4c_usage()
  assert_true(
    u.has_prefix(
      "用法：moodiainfo --standard=<pbcore|ebucore|fims|niso-mix|revtmd|mpeg7> <文件>...",
    ),
  )
  assert_true(u.contains("--lang=<en|zh>"))
  assert_true(u.contains("--template=<节;模板>"))
  assert_true(u.contains("--template-file=<路径>"))
  assert_true(u.contains("--trace-format=text|json"))
  assert_true(u.contains("--trace-depth=1..64"))
  assert_true(u.contains("--trace-max-nodes=1..1000000"))
  assert_true(u.contains("--trace-max-bytes=1..1099511627776"))
  assert_true(u.contains("互斥"))
  assert_eq(u.split("\n").count(), 5)
}

///|
test "r4c_reader_error: 四种读取器错误都转成单行中文" {
  assert_eq(
    r4c_reader_error(@moodiainfo.ReaderError::OutOfRange(at=5L, length=3L)),
    "读取越界：位置 5，长度 3",
  )
  assert_eq(
    r4c_reader_error(@moodiainfo.ReaderError::NegativeLength(len=-1)),
    "读取长度为负：-1",
  )
  assert_eq(
    r4c_reader_error(
      @moodiainfo.ReaderError::UnexpectedEof(at=1L, wanted=10, got=4),
    ),
    "文件提前结束：位置 1，要 10 字节，只读到 4 字节",
  )
  assert_eq(
    r4c_reader_error(@moodiainfo.ReaderError::Io(source="a\nb")),
    "a\\u{a}b",
  )
}
