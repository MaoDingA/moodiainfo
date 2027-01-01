///|
// m5_cli_wbtest.mbt — 自家输出格式（CSV / HTML / XML）与五大 CLI 选项的测试（cmd/main 只在 native 构建）。
// 全部走私有入口 `dn_main_dispatch`（与 main 同一分发）与纯函数；临时件只在 _build 下的测试目录，defer 精确清理。

///|
/// 最小 WAV：RIFF + WAVE + fmt(PCM 48 kHz / 2 声道 / 16 位) + data(400 帧) = 1644 字节。
/// RIFF 的 chunk size 字段是体长（不含 8 字节头）：fmt 16、data 1600、RIFF 1636
fn m5_wav() -> Bytes {
  // RIFF chunk = id(4) + size(4, 小端, 体长) + 体
  let fmt = b"fmt " +
    b"\x10\x00\x00\x00" +
    b"\x01\x00" +
    b"\x02\x00" +
    b"\x80\xBB\x00\x00" +
    b"\x00\xEE\x02\x00" +
    b"\x04\x00" +
    b"\x10\x00"
  let data = b"data" + b"\x40\x06\x00\x00" + Bytes::make(1600, b'\x00')
  let body = b"WAVE" + fmt + data
  b"RIFF" + b"\x64\x06\x00\x00" + body
}

///|
/// 临时目录：自己的前缀 + 毫秒时间戳（与其它 wbtest 的目录互不相撞；上一次异常退出留下的旧目录也不撞）
async fn m5_setup(t : D2Temp, tag : String) -> String {
  let root = "_build/m5_cli_test_" + tag + "_" + @async.now().to_string()
  d2_mkdir(t, root)
  // 落盘夹具名：逗号触发 CSV 整格加引号、& 触发 HTML/XML 实体转义；双引号在 Windows 文件名里非法，
  // 含双引号与尖括号的路径只由 m5-1b 用虚拟字符串覆盖
  let path = root + "/a,b&c.wav"
  d2_write(t, path, m5_wav())
  path
}

// ---------- 纯函数：转义 ----------

///|
/// 可能缺的键：缺了给占位串（让断言以值差失败，而不是 unwrap）
fn m5_opt_string(j : @json.Json?) -> String {
  match j {
    Some(v) => v.stringify()
    None => "<missing>"
  }
}

///|
test "m5-1）CSV：RFC 4180 转义（逗号 / 引号双写 / 换行）；Int64 原样；表头稳定" {
  assert_eq(csv_cell("plain"), "plain")
  assert_eq(csv_cell("a,b"), "\"a,b\"")
  assert_eq(csv_cell("say \"hi\""), "\"say \"\"hi\"\"\"")
  assert_eq(csv_cell("line1\nline2"), "\"line1\nline2\"")
  assert_eq(csv_cell("cr\r"), "\"cr\r\"")
  assert_eq(
    csv_header(),
    "schema_version,path,section,track_index,track_id,track_kind,field,value",
  )
  let f : Fact = {
    section: "general",
    track_index: 0,
    track_id: 0,
    track_kind: "",
    field: "file_size",
    value: "9007199254740993",
    missing: false,
  }
  let line = csv_fact_line("x,y/z.wav", f)
  assert_eq(
    line,
    "\{@moodiainfo.schema_version},\"x,y/z.wav\",general,0,0,,file_size,9007199254740993",
  )
  // 缺证行（--Full）：值为空
  let missing : Fact = { ..f, value: "", missing: true, }
  assert_true(csv_fact_line("p", missing).has_suffix(",file_size,"))
  // 多行以 \r\n 结尾
  let text = csv_report("p", [f, { ..f, field: "bitrate", value: "128000", }])
  assert_eq(text.split("\r\n").count(), 3)
}

///|
test "m5-1b）纯内存：含双引号与尖括号的虚拟路径经 CSV / HTML / XML 报告函数 → CSV 引号双写、HTML/XML &quot; 与 &lt; &gt; 实体转义（不走磁盘，跨平台同形）" {
  // 盘上文件名在 Windows 不允许双引号，这类路径只能在这里用虚拟字符串覆盖
  let path = "dir/a,b\"c<d>&e'.wav"
  let f : Fact = {
    section: "general",
    track_index: 0,
    track_id: 0,
    track_kind: "",
    field: "file_size",
    value: "1",
    missing: false,
  }
  // CSV：含逗号与双引号 → 整格加引号、双引号双写；& < > ' 原样（csv_report 只出事实行，表头由分发器加）
  let csv = csv_report(path, [f])
  assert_eq(
    csv,
    "\{@moodiainfo.schema_version},\"dir/a,b\"\"c<d>&e'.wav\",general,0,0,,file_size,1\r\n",
  )
  // HTML：路径进 <h2>，& < > " ' 全部实体化
  let html = html_report([(path, [f])], "zh")
  assert_true(
    html.contains("dir/a,b&quot;c&lt;d&gt;&amp;e&#39;.wav</h2>"),
    msg=html,
  )
  // XML：路径进 path 属性，& < > " ' 全部实体化（' 为 &apos;）
  let xml = xml_report([(path, [f])])
  assert_true(
    xml.contains("<media path=\"dir/a,b&quot;c&lt;d&gt;&amp;e&apos;.wav\">"),
    msg=xml,
  )
}

///|
test "m5-2）HTML：转义 & < > \" '；data-schema-version；DOCTYPE 与零外链零脚本" {
  assert_eq(html_escape("&<>\"'"), "&amp;&lt;&gt;&quot;&#39;")
  let facts : Array[Fact] = [
    {
      section: "general",
      track_index: 0,
      track_id: 0,
      track_kind: "",
      field: "path",
      value: "a<b&\"c\">'d.wav",
      missing: false,
    },
    {
      section: "track",
      track_index: 1,
      track_id: 2,
      track_kind: "audio",
      field: "codec",
      value: "pcm_s16le",
      missing: false,
    },
    {
      section: "track",
      track_index: 1,
      track_id: 2,
      track_kind: "audio",
      field: "title",
      value: "",
      missing: true,
    },
    {
      section: "tag",
      track_index: 1,
      track_id: 0,
      track_kind: "",
      field: "key",
      value: "INAM",
      missing: false,
    },
    {
      section: "chapter",
      track_index: 1,
      track_id: 0,
      track_kind: "",
      field: "title",
      value: "一",
      missing: false,
    },
  ]
  let html = html_report([("a<b&\"c\">'d.wav", facts)], "zh")
  assert_true(
    html.has_prefix("<!DOCTYPE html>\n<html lang=\"zh-CN\">"),
    msg=html,
  )
  assert_true(html.contains("<meta charset=\"utf-8\">"))
  assert_true(
    html.contains(
      "<body data-schema-version=\"\{@moodiainfo.schema_version}\">",
    ),
  )
  assert_true(html.contains("a&lt;b&amp;&quot;c&quot;&gt;&#39;d.wav"))
  assert_false(
    html.contains("a<b&\"c\">'d.wav"),
    msg="原始字符不得出现",
  )
  assert_false(html.contains("<script"), msg="零脚本")
  assert_false(
    html.contains("http://") && !html.contains("https://json-schema.org"),
    msg="零外链",
  )
  assert_true(html.contains("<h2>轨道</h2>"))
  assert_true(html.contains("pcm_s16le"))
  assert_true(html.contains("class=\"missing\""), msg="--Full 缺证标灰")
  assert_true(
    html.contains("<h2>常规信息</h2>") &&
    html.contains("<h2>标签</h2>") &&
    html.contains("<h2>章节</h2>"),
  )
  let en = html_report([("p", facts)], "en")
  assert_true(en.has_prefix("<!DOCTYPE html>\n<html lang=\"en\">"))
  assert_true(en.contains("<h2>Track</h2>") && en.contains("<h2>General</h2>"))
  // 多文件：两个 section.media
  assert_eq(html.report_count("<section class=\"media\">"), 1)
  assert_eq(
    html_report([("p", facts), ("q", facts)], "zh").report_count(
      "<section class=\"media\">",
    ),
    2,
  )
}

///|
fn String::report_count(self : String, needle : String) -> Int32 {
  let mut n = 0
  let mut i = 0
  while i + needle.length() <= self.length() {
    if self[i:i + needle.length()].to_owned() == needle {
      n += 1
    }
    i += 1
  }
  n
}

///|
test "m5-3）XML：转义 + 过滤 XML 1.0 非法控制字符（保留 \\t \\n \\r）；良构结构" {
  assert_eq(xml_escape("&<>\"'"), "&amp;&lt;&gt;&quot;&apos;")
  assert_eq(xml_escape("a\u{1}b\u{1F}c\td\ne\rf"), "abc\td\ne\rf")
  assert_eq(xml_escape("\u{7F}"), "\u{7F}", msg="DEL 在 XML 1.0 里允许")
  let facts : Array[Fact] = [
    {
      section: "general",
      track_index: 0,
      track_id: 0,
      track_kind: "",
      field: "path",
      value: "a&b\u{2}.wav",
      missing: false,
    },
    {
      section: "track",
      track_index: 1,
      track_id: 2,
      track_kind: "audio",
      field: "bitrate",
      value: "1536000",
      missing: false,
    },
    {
      section: "track",
      track_index: 1,
      track_id: 2,
      track_kind: "audio",
      field: "codec",
      value: "",
      missing: true,
    },
    {
      section: "tag",
      track_index: 1,
      track_id: 0,
      track_kind: "",
      field: "key",
      value: "TIT2",
      missing: false,
    },
    {
      section: "tag",
      track_index: 1,
      track_id: 0,
      track_kind: "",
      field: "value",
      value: "<标题>",
      missing: false,
    },
    {
      section: "chapter",
      track_index: 1,
      track_id: 0,
      track_kind: "",
      field: "start",
      value: "0/1000",
      missing: false,
    },
  ]
  let xml = xml_report([("a&b\u{2}.wav", facts)])
  assert_true(
    xml.has_prefix(
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<moodiainfo schema_version=\"\{@moodiainfo.schema_version}\">\n",
    ),
  )
  assert_true(xml.contains("<media path=\"a&amp;b.wav\">"))
  assert_true(xml.contains("<general>") && xml.contains("</general>"))
  assert_true(xml.contains("<field name=\"bitrate\" value=\"1536000\"/>"))
  assert_true(xml.contains("<field name=\"codec\" missing=\"true\"/>"))
  assert_true(
    xml.contains("<tracks>") &&
    xml.contains("<track index=\"1\" id=\"2\" kind=\"audio\">") &&
    xml.contains("</track>") &&
    xml.contains("</tracks>"),
  )
  assert_true(
    xml.contains("<tags>") &&
    xml.contains("<tag index=\"1\">") &&
    xml.contains("<field name=\"value\" value=\"&lt;标题&gt;\"/>") &&
    xml.contains("</tags>"),
  )
  assert_true(
    xml.contains("<chapters>") &&
    xml.contains("<field name=\"start\" value=\"0/1000\"/>") &&
    xml.contains("</chapters>"),
  )
  assert_true(xml.has_suffix("</media>\n</moodiainfo>\n"))
  // 每个开标签都有对应闭标签（粗核：计数相等）
  assert_eq(xml.report_count("<media "), xml.report_count("</media>"))
  assert_eq(xml.report_count("<track "), xml.report_count("</track>"))
  assert_eq(xml.report_count("<tag "), xml.report_count("</tag>"))
  assert_eq(xml.report_count("<chapter "), xml.report_count("</chapter>"))
  assert_eq(xml.report_count("<field "), xml.report_count("/>"))
}

// ---------- 纯函数：选项解析 ----------

///|
test "m5-4）ParseSpeed：0 / 0.5 / 1 / 1.0 合法；越界 / 非数字 / 多个小数点 / 空 → None" {
  assert_eq(m5_parse_speed("0"), Some(0.0))
  assert_eq(m5_parse_speed("0.5"), Some(0.5))
  assert_eq(m5_parse_speed("1"), Some(1.0))
  assert_eq(m5_parse_speed("1.0"), Some(1.0))
  assert_eq(m5_parse_speed(".5"), Some(0.5))
  assert_eq(m5_parse_speed("0.25"), Some(0.25))
  for
    bad in [
      "1.5", "-1", "abc", "", "0.5.5", "1e3", " 0.5", "0.5 ", "2", "999999999999999",
    ] {
    assert_eq(m5_parse_speed(bad), None, msg="\{bad}")
  }
  // 预算：max(65536, floor(67108864 × speed))
  assert_eq(m5_budget(0.0), 65536L)
  assert_eq(m5_budget(0.0005), 65536L, msg="33554 < 65536 → 下限")
  assert_eq(m5_budget(0.001), 67108L, msg="floor(67108.864) = 67108 ≥ 65536")
  assert_eq(m5_budget(0.5), 33554432L)
  assert_eq(m5_budget(1.0), 67108864L)
}

///|
test "m5-5）选项解析正例：--Output（大小写不敏感 / 空格形式）、--Language、--Full、--Inform、--ParseSpeed、--" {
  let o1 = m5_parse(["--Output=JSON", "a.mp4"]).unwrap()
  assert_true(o1.has_new)
  assert_eq(o1.output, "JSON")
  assert_eq(o1.rest, ["a.mp4"])
  let o2 = m5_parse(["--output=csv", "--Language=EN", "--Full", "a.mp4"]).unwrap()
  assert_eq(o2.output, "CSV")
  assert_eq(o2.language, "en")
  assert_true(o2.full)
  let o3 = m5_parse(["--Output", "HTML", "a.mp4"]).unwrap()
  assert_eq(o3.output, "HTML")
  let o4 = m5_parse(["--Inform=General;%container%,%file_size%", "a.mp4"]).unwrap()
  assert_eq(o4.inform, Some("General;%container%,%file_size%"))
  let o5 = m5_parse(["--ParseSpeed=0.5", "a.mp4", "b.mp4"]).unwrap()
  assert_eq(o5.parse_speed, Some(0.5))
  assert_eq(o5.rest, ["a.mp4", "b.mp4"])
  // `--` 之后一律当路径：以 -- 开头的文件名不当选项
  let o6 = m5_parse(["--Full", "--", "--Output=JSON"]).unwrap()
  assert_eq(o6.rest, ["--Output=JSON"])
  assert_eq(o6.output, "Text")
  // 旧 --json 在首位等价 Output=JSON（普通文件保持只读第一件）
  let o7 = m5_parse(["--json", "--Full", "a.mp4", "b.mp4"]).unwrap()
  assert_true(o7.legacy_json)
  assert_eq(o7.rest, ["a.mp4", "b.mp4"])
  // 前缀只认这五个：--Outputx / --Fullname / --Parsing 不是新选项，当路径
  let o8 = m5_parse([
    "--Outputx=1", "--Fullname", "--Parsing=1", "--Languages=en",
  ]).unwrap()
  assert_false(o8.has_new)
  assert_eq(o8.rest, [
    "--Outputx=1", "--Fullname", "--Parsing=1", "--Languages=en",
  ])
  // 没有新选项：has_new=false，旧分发一字不动
  let o9 = m5_parse(["--json", "a.mp4"]).unwrap()
  assert_false(o9.has_new)
  assert_true(o9.legacy_json)
  assert_eq(o9.rest, ["a.mp4"])
  assert_false(m5_parse([]).unwrap().has_new)
  assert_false(m5_parse(["--disc", "/x"]).unwrap().has_new)
  assert_false(m5_parse(["--json", "--disc", "/x"]).unwrap().has_new)
  assert_false(m5_parse(["/x/--dashname"]).unwrap().has_new)
}

///|
test "m5-6）选项解析反例：缺值 / 取值非法 → Err 单行；段名未知 / 空 → Err" {
  let cases = [
    ["--Output"],
    ["--Output="],
    ["--Output=YAML"],
    ["--Language"],
    ["--Language=fr"],
    ["--Inform"],
    ["--Inform="],
    ["--Inform=Bogus;%container%"],
    ["--Inform=General"],
    ["--Inform=;%container%"],
    ["--ParseSpeed"],
    ["--ParseSpeed=2"],
    ["--ParseSpeed=abc"],
    ["--Full=maybe"],
  ]
  for args in cases {
    match m5_parse(args) {
      Err(message) => {
        assert_false(message.contains("\n"), msg="错误须单行：\{message}")
        assert_false(message.is_empty())
      }
      Ok(_) => fail("应报错：\{args.join(" ")}")
    }
  }
  // --Inform 多段成对
  assert_eq(
    m5_inform_groups(
      "General;%container%;Video;%codec%,%width%x%height%;Tags;%key%=%value%",
    )
    .unwrap()
    .length(),
    3,
  )
  assert_eq(m5_inform_groups("audio;%sample_rate%").unwrap()[0].0, "audio")
}

// ---------- 端到端：dn_main_dispatch ----------

///|
async test "m5-7）四格式端到端：CSV / JSON / HTML / XML rc 0 且内容对；--Full 展开更多行；--ParseSpeed=0 只认容器" {
  let t = d2_reg()
  let path = m5_setup(t, "m5formats")
  defer d2_clean(t)
  let s = d2_sinks()
  // CSV：表头 + 常规 + 轨道行；路径含逗号被 RFC 4180 整格加引号（& 原样）
  assert_eq(d2_run(s, ["--Output=CSV", path]), 0)
  let csv = s.out[s.out.length() - 1]
  assert_true(csv.has_prefix(csv_header() + "\r\n"), msg=csv)
  // 路径含逗号：整格双引号包裹（格以完整路径开头，这里只核尾段）；& 不转义
  assert_true(
    csv.contains("a,b&c.wav\",general,0,0,,container_kind,riff\r\n"),
    msg=csv,
  )
  assert_true(csv.contains(",general,0,0,,file_size,1644\r\n"), msg=csv)
  assert_true(csv.contains(",track,1,1,audio,sample_rate,48000\r\n"), msg=csv)
  assert_true(csv.contains(",track,1,1,audio,channels,2\r\n"), msg=csv)
  assert_false(
    csv.contains(",track,1,1,audio,title,"),
    msg="不开 --Full 不列缺证",
  )
  // --Full：缺证行出现（值为空）
  assert_eq(d2_run(s, ["--Output=CSV", "--Full", path]), 0)
  let csv_full = s.out[s.out.length() - 1]
  assert_true(csv_full.contains(",track,1,1,audio,title,\r\n"), msg=csv_full)
  assert_true(csv_full.report_count("\r\n") > csv.report_count("\r\n"))
  // JSON：单个 Report，schema_version 1.3，与库 to_json 同形
  assert_eq(d2_run(s, ["--Output=JSON", path]), 0)
  let json = s.out[s.out.length() - 1]
  guard @json.parse(json) is @json.Json::Object(fields) else {
    fail("应解析为对象")
  }
  assert_eq(m5_opt_string(fields.get("schema_version")), "\"1.3\"")
  assert_eq(fields.get("file_size").unwrap().stringify(), "1644")
  // 多文件 JSON 数组
  assert_eq(d2_run(s, ["--Output=JSON", path, path]), 0)
  let arr = s.out[s.out.length() - 1]
  assert_true(arr.has_prefix("[") && arr.has_suffix("]"), msg=arr)
  // HTML / XML rc 0
  assert_eq(d2_run(s, ["--Output=HTML", path]), 0)
  let html = s.out[s.out.length() - 1]
  assert_true(
    html.contains("<section class=\"media\">") && html.contains("pcm_s16le"),
    msg=html,
  )
  // 路径里的 & 进 <h2> 实体化为 &amp;
  assert_true(html.contains("a,b&amp;c.wav</h2>"), msg=html)
  assert_eq(d2_run(s, ["--Output=XML", "--Language=en", path]), 0)
  let xml = s.out[s.out.length() - 1]
  assert_true(
    xml.has_prefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"),
    msg=xml,
  )
  assert_true(xml.contains("<tracks>"), msg=xml)
  // 路径里的 & 进 path 属性实体化为 &amp;
  assert_true(
    xml.contains("<media path=\"") && xml.contains("a,b&amp;c.wav\">"),
    msg=xml,
  )
  // 英文文本：段落与字段标题切换
  assert_eq(d2_run(s, ["--Language=en", path]), 0)
  let en_text = s.out[s.out.length() - 1]
  assert_true(
    en_text.contains("\nGeneral") &&
    en_text.contains("Path: ") &&
    en_text.contains("Sample rate (Hz): 48000"),
    msg=en_text,
  )
  // 中文 + --Full 的自家文本：缺证行显式列出
  assert_eq(d2_run(s, ["--Full", path]), 0)
  let zh_full = s.out[s.out.length() - 1]
  assert_true(
    zh_full.contains("标题: （缺）") &&
    zh_full.contains("采样率（Hz）: 48000"),
    msg=zh_full,
  )
  // --ParseSpeed=0：只认容器与文件大小，零轨道
  assert_eq(d2_run(s, ["--Output=JSON", "--ParseSpeed=0", path]), 0)
  let head_only = s.out[s.out.length() - 1]
  assert_true(
    head_only.contains("\"kind\": \"riff\"") &&
    head_only.contains("\"tracks\": []"),
    msg=head_only,
  )
  // --ParseSpeed=0.5（预算 32 MiB，对小文件等于全读）：与 JSON 全量同形
  assert_eq(d2_run(s, ["--Output=JSON", "--ParseSpeed=0.5", path]), 0)
  assert_eq(s.out[s.out.length() - 1], json)
  // --ParseSpeed=1 显式：同样全读
  assert_eq(d2_run(s, ["--Output=JSON", "--ParseSpeed=1", path]), 0)
  assert_eq(s.out[s.out.length() - 1], json)
  // 非法取值 → 2，err 单行
  assert_eq(d2_run(s, ["--Output=YAML", path]), 2)
  assert_eq(
    s.err[s.err.length() - 1],
    "--Output 取值非法：YAML（可选 Text|JSON|CSV|HTML|XML）",
  )
  assert_eq(d2_run(s, ["--Language=fr", path]), 2)
  assert_eq(d2_run(s, ["--ParseSpeed=2", path]), 2)
  assert_eq(d2_run(s, ["--Inform=Bogus;x", path]), 2)
  assert_eq(
    d2_run(s, ["--Output=JSON"]),
    2,
    msg="有新选项但无路径 → 用法 2",
  )
  assert_true(s.err[s.err.length() - 1].has_prefix("用法："))
  assert_eq(d2_run(s, ["--Full=maybe", path]), 2)
  assert_eq(
    s.err[s.err.length() - 1],
    "--Full 取值非法：maybe（可选 true|false）",
  )
  // 不存在 → 1
  assert_eq(d2_run(s, ["--Output=CSV", path + ".nope"]), 1)
  // 无路径但有新选项 → 2 用法
  assert_eq(d2_run(s, ["--Output=CSV"]), 2)
  assert_true(s.err[s.err.length() - 1].has_prefix("用法："))
}

///|
async test "m5-8）--Inform：按段过滤 + 自家字段模板；缺证字段为空；非自家字段名取空；无该类轨时段零行" {
  let t = d2_reg()
  let path = m5_setup(t, "m5inform")
  defer d2_clean(t)
  let s = d2_sinks()
  assert_eq(
    d2_run(s, ["--Inform=General;%container_kind%,%file_size%", path]),
    0,
  )
  assert_eq(s.out[s.out.length() - 1], "riff,1644")
  assert_eq(
    d2_run(s, [
      "--Inform=Audio;%codec%,%sample_rate% Hz %channels%ch,%title%", path,
    ]),
    0,
  )
  assert_eq(s.out[s.out.length() - 1], "pcm_s16le,48000 Hz 2ch,")
  // 多段 / 未知字段名取不到事实 → 空 / 没有视频轨时 Video 段零行
  assert_eq(
    d2_run(s, ["--Inform=General;%container%|%nope%;Video;%width%", path]),
    0,
  )
  let two = s.out[s.out.length() - 1]
  assert_eq(
    two,
    "WAV|",
    msg="%container% 取容器 label（WAV）；%nope% 非自家字段 → 空；无视频轨 → Video 段零行",
  )
  // 文件名含逗号与 & 也能当路径
  assert_eq(d2_run(s, ["--Inform=General;%path%", path]), 0)
  assert_true(s.out[s.out.length() - 1].has_suffix("a,b&c.wav"))
}

///|
async test "m5-9）旧分发零变化：无新选项时 [] / [--json] / [--json --disc] / [--disc] / [--json 文件 额外] / 普通路径 全部沿用" {
  let t = d2_reg()
  let path = m5_setup(t, "m5legacy")
  defer d2_clean(t)
  let s = d2_sinks()
  assert_eq(d2_run(s, []), 0)
  assert_true(s.out[s.out.length() - 1].has_prefix("用法："))
  assert_eq(d2_run(s, ["--json"]), 1)
  assert_eq(d2_run(s, ["--json", "--disc"]), 2)
  assert_eq(d2_run(s, ["--disc"]), 2)
  assert_eq(
    d2_run(s, ["--json", path, path + ".nope"]),
    0,
    msg="--json 文件 额外 只读第一件",
  )
  assert_true(s.out[s.out.length() - 1].contains("\"schema_version\""))
  assert_eq(d2_run(s, [path]), 0)
  assert_true(
    s.out[s.out.length() - 1].contains("容器：WAV"),
    msg="原 text_report 不变",
  )
  assert_eq(d2_run(s, [path, path]), 0)
  assert_eq(d2_run(s, [path + ".nope"]), 1)
  assert_true(s.err[s.err.length() - 1].contains("nope"))
  // --Output=Text（中文、不开 Full）与原 text_report 输出逐字相同
  let s2 = d2_sinks()
  assert_eq(d2_run(s2, [path]), 0)
  let legacy_text = s2.out[0]
  assert_eq(d2_run(s2, ["--Output=Text", path]), 0)
  assert_eq(s2.out[1], legacy_text)
}

///|
test "m5-10）XML 字符合法性：U+FFFE / U+FFFF（非字符）与 0x00..0x1F 中除 \\\\t \\\\n \\\\r 外都过滤；U+FFFD 与 U+10000 以上保留" {
  assert_false(xml_char_ok('\u{FFFE}'))
  assert_false(xml_char_ok('\u{FFFF}'))
  assert_true(xml_char_ok('\u{FFFD}'), msg="替换字符在 XML 1.0 里合法")
  assert_true(xml_char_ok('\u{10000}'))
  assert_eq(xml_escape("a\u{FFFE}b\u{FFFF}c\u{FFFD}d"), "abc\u{FFFD}d")
  assert_eq(xml_escape("\u{0}\u{8}\u{B}\u{C}\u{E}\u{1F}"), "")
}

///|
async test "m5-11）旧 --json 与新选项组合：--json --Full / --json --Language=en 单文件 → 单个 JSON；两文件 → JSON 数组；--json --disc 目录 --Full → JSON；显式 --Output 优先" {
  let t = d2_reg()
  let path = m5_setup(t, "m5jsonmix")
  defer d2_clean(t)
  let s = d2_sinks()
  // --json --Full：按 JSON 出（不再落成自家文本）
  assert_eq(d2_run(s, ["--json", "--Full", path]), 0)
  let j1 = s.out[s.out.length() - 1]
  guard @json.parse(j1) is @json.Json::Object(f1) else {
    fail("应解析为对象")
  }
  assert_eq(m5_opt_string(f1.get("schema_version")), "\"1.3\"")
  assert_eq(f1.get("file_size").unwrap().stringify(), "1644")
  assert_false(j1.contains("容器："), msg="不是文本报告")
  // --json --Language=en 同上
  assert_eq(d2_run(s, ["--json", "--Language=en", path]), 0)
  guard @json.parse(s.out[s.out.length() - 1]) is @json.Json::Object(_) else {
    fail("--json --Language=en 应出 JSON 对象")
  }
  // 两文件 → JSON 数组（与 --Output=JSON 同口径；只有单独 --json 才沿用旧分发只读首件）
  assert_eq(d2_run(s, ["--json", "--Full", path, path]), 0)
  let arr = s.out[s.out.length() - 1]
  assert_true(arr.has_prefix("[") && arr.has_suffix("]"), msg=arr)
  // --json --disc 目录 --Full → JSON
  let dir = "_build/m5_cli_test_m5jsonmix_disc_" + @async.now().to_string()
  d2_mkdir(t, dir)
  assert_eq(d2_run(s, ["--json", "--disc", dir, "--Full"]), 0)
  let dj = s.out[s.out.length() - 1]
  assert_true(dj.has_prefix("{") && dj.contains("\"disc\""), msg=dj)
  // 显式 --Output=CSV 优先于 --json 的 JSON 映射
  assert_eq(d2_run(s, ["--json", "--Output=CSV", path]), 0)
  assert_true(
    s.out[s.out.length() - 1].has_prefix(csv_header() + "\r\n"),
    msg="显式 --Output 优先",
  )
}

///|
test "m5-12）fact_f64：NaN / +Inf / -Inf 与 None 一样按缺证（None → missing），有限值原样（0.5 → \"0.5\"）" {
  // IEEE 754 位模式：quiet NaN 0x7FF8000000000000、+Inf 0x7FF0000000000000、−Inf 0xFFF0000000000000
  let nan = 0x7FF8000000000000L.reinterpret_as_double()
  let pinf = 0x7FF0000000000000L.reinterpret_as_double()
  let ninf = 0xFFF0000000000000L.reinterpret_as_double()
  assert_eq(fact_f64(None), None)
  assert_eq(fact_f64(Some(nan)), None)
  assert_eq(fact_f64(Some(pinf)), None)
  assert_eq(fact_f64(Some(ninf)), None)
  assert_eq(fact_f64(Some(0.5)), Some("0.5"))
  assert_eq(fact_f64(Some(1000.0)), Some("1000"))
  // 经 fact_track 落成缺证行：value 空、missing = true（不是已存在的空串）
  let f = fact_track(
    1,
    1,
    "video",
    "static_hdr.mastering.red_x",
    fact_f64(Some(nan)),
  )
  assert_eq((f.value, f.missing), ("", true))
}
