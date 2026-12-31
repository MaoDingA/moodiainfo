///|
/// 纯同步黑盒（只用公开 API）：模板语法、错误定位、转义、上限、`supported_fields`、编译幂等性、`TemplateError` 显示。

///|
fn tpl_ok(text : String) -> @template.Template {
  @template.compile_template(text).unwrap()
}

///|
fn tpl_err_at(text : String) -> (String, Int32) {
  let e = @template.compile_template(text).unwrap_err()
  (e.message, e.offset)
}

///|
test "compile: section prefixes case-insensitive, whitespace after name allowed, blank lines ignored" {
  let t = tpl_ok(
    "General;%Format%\nvideo;%Width%\nVIDEO;%Height%\nAudio;%Channels%\nSubtitle;%ID%\nData;%ID%\nTimecode;%StartTimecode%\nChapter;%Title%",
  )
  assert_eq(
    t,
    tpl_ok(
      "General;%Format%\nvideo;%Width%\nVIDEO;%Height%\nAudio;%Channels%\nSubtitle;%ID%\nData;%ID%\nTimecode;%StartTimecode%\nChapter;%Title%",
    ),
  )
  // 节名后允许空白、行尾允许空白
  assert_true(@template.compile_template("Video ; %Width%  ") is Ok(_))
  // 行首空白后跟节名也算节前缀
  assert_true(@template.compile_template("  General; %Format%") is Ok(_))
  // 空行在多节模式里忽略
  assert_true(@template.compile_template("General;a\n\n   \nVideo;b") is Ok(_))
  // 空模板合法
  assert_true(@template.compile_template("") is Ok(_))
  // CRLF 行尾
  assert_true(@template.compile_template("General;a\r\nVideo;b\r\n") is Ok(_))
}

///|
test "compile errors: unclosed %, unknown field, unknown escape, unknown section, missing prefix, offsets" {
  assert_eq(tpl_err_at("General;%Format"), ("未闭合的 %", 8))
  assert_eq(
    tpl_err_at("General;%NoSuchField%"),
    ("未知字段 NoSuchField", 8),
  )
  assert_eq(tpl_err_at("General;abc %Bogus% def"), ("未知字段 Bogus", 12))
  assert_eq(tpl_err_at("General;a\\q"), ("未知转义 \\q", 9))
  assert_eq(tpl_err_at("General;a\\"), ("转义符 \\ 后没有字符", 9))
  assert_eq(tpl_err_at("Foo;body"), ("未知节名 Foo", 0))
  assert_eq(tpl_err_at("General;a\nBogus;b"), ("未知节名 Bogus", 10))
  assert_eq(
    tpl_err_at("General;a\nno prefix here"),
    ("多节模板中的行缺少节前缀", 10),
  )
  assert_eq(tpl_err_at("General;%Tag:%"), ("标签键为空", 8))
  assert_eq(tpl_err_at("General;%Tag:no percent"), ("未闭合的 %", 8))
  assert_eq(tpl_err_at("General;%format%"), ("未知字段 format", 8))
  assert_eq(tpl_err_at("General;% FileSize %"), ("未知字段  FileSize ", 8))
  // 偏移以 UTF-16 码元计：前面有非 ASCII 字符时仍按码元
  assert_eq(
    tpl_err_at("General;中文%NoSuchField%"),
    ("未知字段 NoSuchField", 10),
  )
  // 错误信息里的转义字符本身可显示
  assert_eq(
    @template.compile_template("General;a\\\u{4E2D}").unwrap_err().to_string(),
    "未知转义 \\中 (at offset 9)",
  )
}

///|
test "compile limits: overly long template, too many sections, too many parts, long names" {
  // 65537 个 ASCII 字符 → 过长
  let long = Bytes::makei(65537, fn(_) { b'a' })
  let (m1, o1) = tpl_err_at(@utf8.decode(long))
  assert_true(m1.has_prefix("模板过长"))
  assert_eq(o1, 65537)
  // 恰好 65536 合法
  let edge = Bytes::makei(65536, fn(_) { b'a' })
  assert_true(@template.compile_template(@utf8.decode(edge)) is Ok(_))
  // 65 行节 → 超限；偏移指向第 65 行行首
  let sb = StringBuilder()
  for i in 0..<65 {
    sb <+ "General;\{i}\n"
  }
  let (m2, o2) = tpl_err_at(sb.to_string())
  assert_true(m2.has_prefix("节过多"))
  // 前 10 行每行 10 字符（General;+一位数+换行），后 54 行每行 11 字符
  assert_eq(o2, 10 * 10 + 54 * 11)
  // 64 行合法
  let sb4 = StringBuilder()
  for _ in 0..<64 {
    sb4 <+ "General;x\n"
  }
  assert_true(@template.compile_template(sb4.to_string()) is Ok(_))
  // 单节 4097 个字段 → 部件过多；4096 合法
  let sb2 = StringBuilder()
  sb2 <+ "General;"
  for _ in 0..<4097 {
    sb2 <+ "%Format%"
  }
  let (m3, o3) = tpl_err_at(sb2.to_string())
  assert_true(m3.has_prefix("单节部件过多"))
  assert_eq(o3, 8)
  let sb5 = StringBuilder()
  sb5 <+ "General;"
  for _ in 0..<4096 {
    sb5 <+ "%Format%"
  }
  assert_true(@template.compile_template(sb5.to_string()) is Ok(_))
  // 占位符名 65 字符 → 过长；64 合法
  let sb3 = StringBuilder()
  for _ in 0..<65 {
    sb3 <+ "x"
  }
  assert_eq(
    tpl_err_at("General;%\{sb3.to_string()}%"),
    ("占位符内容过长", 8),
  )
}

///|
test "supported_fields: sorted, unique, every one compiles, ChannelLayout absent on purpose" {
  let fields = @template.supported_fields()
  assert_true(fields.length() >= 45)
  for i in 1..<fields.length() {
    assert_true(
      fields[i - 1] < fields[i],
      msg="未按字母序：\{fields[i - 1]} \{fields[i]}",
    )
  }
  for f in fields {
    assert_true(
      @template.compile_template("General;%\{f}%") is Ok(_),
      msg="\{f} 应可编译",
    )
  }
  for
    expected in [
      "Format", "Profile", "FileSize", "Duration", "DurationMs", "OverallBitRate",
      "Codec", "Width", "Height", "FrameRate", "BitDepth", "ChromaSubsampling", "ScanType",
      "ColorSpace", "ColorPrimaries", "Transfer", "Matrix", "ColorRange", "AspectRatio",
      "FrameCount", "Channels", "SampleRate", "BitRate", "Language", "Title", "StartTimecode",
      "TimecodeDropFrame",
    ] {
    assert_true(fields.contains(expected), msg="缺 \{expected}")
  }
  // 根包没有声道布局事实：不提供，不猜
  assert_false(fields.contains("ChannelLayout"))
  assert_true(@template.compile_template("Audio;%ChannelLayout%") is Err(_))
  assert_eq(@template.supported_fields(), fields)
}

///|
test "compile is deterministic and TemplateError shows message with offset" {
  let text = "General;%Format%\\t%FileSize%\nVideo;%Width%x%Height% @ %FrameRateRatio%"
  assert_eq(@template.compile_template(text), @template.compile_template(text))
  let e = @template.compile_template("General;%Nope%").unwrap_err()
  assert_eq(e.message, "未知字段 Nope")
  assert_eq(e.offset, 8)
  assert_eq(e.to_string(), "未知字段 Nope (at offset 8)")
  assert_eq(
    @template.compile_template("Zzz;").unwrap_err().to_string(),
    "未知节名 Zzz (at offset 0)",
  )
  // 错误值可比较
  assert_eq(
    @template.compile_template("General;%Nope%"),
    @template.compile_template("General;%Nope%"),
  )
}

///|
test "compile: tag placeholders allow odd keys, plain percent must be doubled, backslash escapes" {
  assert_true(@template.compile_template("General;%Tag:my odd key%") is Ok(_))
  assert_true(@template.compile_template("General;%Tag:\u{00A9}nam%") is Ok(_))
  // %Format% 闭合后剩单个 % → 未闭合；%% 才是转义
  assert_eq(tpl_err_at("General;%Format%%"), ("未闭合的 %", 16))
  assert_true(@template.compile_template("General;%Format%%%") is Ok(_))
  assert_true(@template.compile_template("100%%\\n\\\\path\\r\\tend") is Ok(_))
}
