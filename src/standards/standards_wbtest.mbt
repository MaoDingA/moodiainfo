///|
/// XML 写入器与格式化函数的白盒测试（纯同步）：转义、控制字符剔除、非法名字拒绝、属性转义、
/// 有理数十进制、ISO 8601 时长与日期、时间码、宽高比。

///|
test "xml writer: escapes text and attribute values, strips illegal XML 1.0 characters" {
  assert_eq(xml_escape_text("a & b < c > d"), "a &amp; b &lt; c &gt; d")
  // 文本节点不转义引号（合法且保持可读）
  assert_eq(xml_escape_text("\"q\" 'a'"), "\"q\" 'a'")
  assert_eq(
    xml_escape_attr("a & b < c > d \"q\" 'a'"),
    "a &amp; b &lt; c &gt; d &quot;q&quot; &apos;a&apos;",
  )
  // 控制字符（除 \t \n \r）、孤立代理、U+FFFE / U+FFFF 一律剔除；
  // 0x7F–0x9F 按 XML 1.0 `Char` 生产式是合法字符（XML 1.1 才禁止），保留
  assert_eq(xml_escape_text("x\u{0001}\u{001F}y"), "xy")
  assert_eq(xml_escape_text("x\u{007F}\u{0085}y"), "x\u{007F}\u{0085}y")
  assert_eq(xml_escape_text("tab\there\nnew\rcr"), "tab\there\nnew\rcr")
  assert_eq(xml_escape_text("end\u{FFFE}\u{FFFF}!"), "end!")
  assert_eq(
    xml_escape_text("中文 café \u{1F600} ok"),
    "中文 café \u{1F600} ok",
  )
  assert_eq(xml_escape_attr("v\u{0000}"), "v")
  // 全部合法时返回原串（不复制）
  assert_eq(xml_escape_text("plain"), "plain")
}

///|
test "xml writer: declaration, indentation, attribute order and illegal element names" {
  assert_eq(xml_declaration(), "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
  let w = XmlWriter::new()
  w.out.write_string(xml_declaration())
  w.open("root", attrs=[("xmlns", "urn:x"), ("version", "1")])
  w.leaf("child", "v & v", attrs=[("a", "1"), ("b", "2")])
  w.empty("void")
  w.leaf("bad name", "never")
  w.leaf("also<bad>", "never")
  w.leaf_opt("opt", None)
  w.leaf_opt("opt", Some(""))
  w.leaf_opt("opt", Some("set"))
  w.open("nested")
  w.close("nested")
  w.close("root")
  let xml = w.finish()
  assert_eq(
    xml,
    (
      #|<?xml version="1.0" encoding="UTF-8"?>
      #|<root xmlns="urn:x" version="1">
      #|  <child a="1" b="2">v &amp; v</child>
      #|  <void/>
      #|  <opt>set</opt>
      #|  <nested>
      #|  </nested>
      #|</root>
      #|
    ),
  )
  // 属性名非法时该属性不写，其它照写
  let w2 = XmlWriter::new()
  w2.leaf("c", "t", attrs=[
    ("ok", "1"),
    ("bad attr", "2"),
    ("also:too:many", "3"),
  ])
  assert_eq(w2.finish(), "<c ok=\"1\">t</c>\n")
  // 名字允许一个命名空间前缀
  assert_eq(xml_is_name("mix:mix"), true)
  assert_eq(xml_is_name("bms:bmContent"), true)
  assert_eq(xml_is_name(":x"), false)
  assert_eq(xml_is_name("x:"), false)
  assert_eq(xml_is_name("a:b:c"), false)
  assert_eq(xml_is_name(""), false)
}

///|
test "rational decimal: exact for 2/5 denominators, rounded otherwise, no trailing zeros" {
  let r = fn(n : Int64, d : Int64) -> @moodiainfo.Rational {
    @moodiainfo.Rational::make(num=n, den=d).unwrap()
  }
  assert_eq(std_rat_decimal(r(25, 1)), "25")
  assert_eq(std_rat_decimal(r(1, 2)), "0.5")
  assert_eq(std_rat_decimal(r(24, 10)), "2.4")
  assert_eq(std_rat_decimal(r(2402, 1000)), "2.402")
  assert_eq(std_rat_decimal(r(30000, 1001)), "29.97003")
  assert_eq(std_rat_decimal(r(1, 3)), "0.333333")
  assert_eq(std_rat_decimal(r(2, 3)), "0.666667")
  assert_eq(std_rat_decimal(r(800, 48000)), "0.016667")
  assert_eq(std_rat_decimal(r(-1, 4)), "-0.25")
  assert_eq(std_rat_decimal(r(0, 7)), "0")
  assert_eq(std_rat_text(r(30000, 1001)), "30000/1001")
  assert_eq(std_rat_text(r(2402, 1000)), "1201/500")
  assert_eq(std_rat_text(r(5, 1)), "5")
}

///|
test "xs duration and clock: exact seconds, carry on rounding, zero and negative" {
  let r = fn(n : Int64, d : Int64) -> @moodiainfo.Rational {
    @moodiainfo.Rational::make(num=n, den=d).unwrap()
  }
  assert_eq(std_xs_duration(r(0, 1)), Some("PT0S"))
  assert_eq(std_xs_duration(r(10, 1)), Some("PT10S"))
  assert_eq(std_xs_duration(r(2402, 1000)), Some("PT2.402S"))
  assert_eq(std_xs_duration(r(3661, 1)), Some("PT1H1M1S"))
  assert_eq(std_xs_duration(r(90061, 1)), Some("P1DT1H1M1S"))
  assert_eq(std_xs_duration(r(86400 + 1, 1)), Some("P1DT1S"))
  assert_eq(std_xs_duration(r(1, 3)), Some("PT0.333333333S"))
  // 0.9999999999 → 进位到 PT1S
  assert_eq(std_xs_duration(r(9999999999L, 10000000000L)), Some("PT1S"))
  assert_eq(std_xs_duration(r(-1, 2)), None)
  assert_eq(std_clock(r(2402, 1000)), Some("00:00:02.402"))
  assert_eq(std_clock(r(800, 48000)), Some("00:00:00.017"))
  assert_eq(std_clock(r(3661, 1)), Some("01:01:01.000"))
  assert_eq(std_clock(r(0, 1)), Some("00:00:00.000"))
  assert_eq(std_clock(r(-1, 1)), None)
}

///|
test "iso 8601 from unix seconds: known instants and leap-day handling" {
  assert_eq(std_iso8601(0L), "1970-01-01T00:00:00Z")
  assert_eq(std_iso8601(1600000000L), "2020-09-13T12:26:40Z")
  assert_eq(std_iso8601(951782400L), "2000-02-29T00:00:00Z")
  assert_eq(std_iso8601(1709164800L), "2024-02-29T00:00:00Z")
  assert_eq(std_iso8601(4102444800L), "2100-01-01T00:00:00Z")
  assert_eq(std_civil_from_days(0L), (1970, 1, 1))
  assert_eq(std_civil_from_days(-1L), (1969, 12, 31))
  assert_eq(std_civil_from_days(36525L), (2070, 1, 1))
}

///|
test "aspect ratio and helpers" {
  assert_eq(std_aspect_ratio(1920, 1080), Some("16:9"))
  assert_eq(std_aspect_ratio(1440, 1080), Some("4:3"))
  assert_eq(std_aspect_ratio(1920, 1200), Some("8:5"))
  assert_eq(std_aspect_ratio(0, 1080), None)
  assert_eq(std_aspect_ratio(1080, 0), None)
  assert_eq(std_gcd(12, 18), 6)
  assert_eq(std_gcd(-4, 6), 2)
  assert_eq(std_opt_i32(None), None)
  assert_eq(std_opt_i32(Some(7)), Some("7"))
  assert_eq(std_opt_i64(Some(9007199254740993L)), Some("9007199254740993"))
}

///|
/// 注释节点：任意多个连续连字符都被拆开，输出体内不含 `--`；结尾的 `-` 补空格；非法码点剔除。
/// 取 `comment(text)` 输出里 `<!--` 与 `-->` 之间的体
fn sbw_comment_body(text : String) -> String {
  let w = XmlWriter::new()
  w.comment(text)
  let out = w.finish()
  let start = out.find("<!--").unwrap_or(-1)
  let end = out.find("-->").unwrap_or(-1)
  if start < 0 || end <= start {
    return "<broken>"
  }
  out[start + 4:end].to_owned()
}

///|
test "XmlWriter::comment: runs of hyphens never leave '--' inside the body; trailing '-' padded" {
  for
    text in ["a---b-", "a----b", "a-----b", "a--b", "-", "--", "---", "a-b", ""] {
    let b = sbw_comment_body(text)
    assert_not_eq(b, "<broken>", msg=text)
    assert_false(b.contains("--"), msg="\{text} -> \{b}")
    assert_false(b.has_suffix("-"), msg="\{text} -> \{b}")
  }
  // 三连字符：单遍替换会留下 `--`（`a- --b-`），循环后每个连字符都被空格隔开；尾 `-` 后补空格
  assert_eq(sbw_comment_body("a---b-"), "a- - -b- ")
  // 四连字符
  assert_eq(sbw_comment_body("a----b"), "a- - - -b")
  // 五连字符
  assert_eq(sbw_comment_body("a-----b"), "a- - - - -b")
  // 只有两 / 三个连字符
  assert_eq(sbw_comment_body("a--b"), "a- -b")
  assert_eq(sbw_comment_body("--"), "- - ")
  assert_eq(sbw_comment_body("---"), "- - - ")
  // 单个 `-` 只补空格
  assert_eq(sbw_comment_body("-"), "- ")
  assert_eq(sbw_comment_body("a-b"), "a-b")
  // 空文本：`<!---->`（体内为空是合法注释）
  assert_eq(sbw_comment_body(""), "")
  // 控制字符剔除
  assert_eq(sbw_comment_body("a\u{1}b--c"), "ab- -c")
}
