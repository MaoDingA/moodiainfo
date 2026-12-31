///|
/// 白盒：编译后的部件结构、格式化函数的精确值与边界（纯同步）。

///|
fn tf_r(n : Int64, d : Int64) -> @moodiainfo.Rational {
  @moodiainfo.Rational::make(num=n, den=d).unwrap()
}

///|
test "parts: literal / field / tag sequence, escapes collapse into literals, line breaks kept" {
  let t = compile_template("%Format% / %FileSize% bytes\nline\\ttwo").unwrap()
  assert_eq(t.sections.length(), 1)
  assert_true(t.sections[0].kind is TplGeneral)
  assert_eq(t.sections[0].parts, [
    TplField("Format"),
    TplLit(" / "),
    TplField("FileSize"),
    TplLit(" bytes\nline\ttwo"),
  ])
  let tags = compile_template(
    "General;%Tag:\u{00A9}nam%|%Tag:com.apple.quicktime.make%",
  ).unwrap()
  assert_eq(tags.sections[0].parts, [
    TplTag("\u{00A9}nam"),
    TplLit("|"),
    TplTag("com.apple.quicktime.make"),
  ])
  let esc = compile_template("General;100%%\\n\\\\path\\r\\tend").unwrap()
  assert_eq(esc.sections[0].parts, [TplLit("100%\n\\path\r\tend")])
  // 相邻字面合并成一个部件
  let merged = compile_template("General;abc%%def").unwrap()
  assert_eq(merged.sections[0].parts, [TplLit("abc%def")])
  // 空模板
  assert_eq(compile_template("").unwrap().sections[0].parts, [])
  // 多节：重复节各自成段、保持行序
  let multi = compile_template(
    "Video;%Width%\nAudio;%Channels%\nvideo;%Height%",
  ).unwrap()
  assert_eq(multi.sections.length(), 3)
  assert_true(multi.sections[0].kind is TplVideo)
  assert_true(multi.sections[1].kind is TplAudio)
  assert_true(multi.sections[2].kind is TplVideo)
}

///|
test "limits are the documented constants" {
  assert_eq(tpl_max_length, 65536)
  assert_eq(tpl_max_sections, 64)
  assert_eq(tpl_max_parts, 4096)
  assert_eq(tpl_max_name, 64)
}

///|
test "tf_rat_decimal / tf_rat_ratio / tf_rat_ms / tf_clock: exact values, rounding, overflow-safe" {
  assert_eq(tf_rat_decimal(tf_r(25, 1)), Some("25"))
  assert_eq(tf_rat_decimal(tf_r(1, 2)), Some("0.5"))
  assert_eq(tf_rat_decimal(tf_r(30000, 1001)), Some("29.97003"))
  assert_eq(tf_rat_decimal(tf_r(1, 3)), Some("0.333333"))
  assert_eq(tf_rat_decimal(tf_r(2, 3)), Some("0.666667"))
  assert_eq(tf_rat_decimal(tf_r(0, 7)), Some("0"))
  assert_eq(tf_rat_decimal(tf_r(-1, 4)), Some("-0.25"))
  assert_eq(tf_rat_decimal(tf_r(9999999999L, 10000000000L)), Some("1"))
  assert_eq(tf_rat_ratio(tf_r(30000, 1001)), "30000/1001")
  assert_eq(tf_rat_ratio(tf_r(5, 1)), "5")
  assert_eq(tf_rat_ms(tf_r(2402, 1000)), Some(2402L))
  assert_eq(tf_rat_ms(tf_r(2, 3)), Some(667L))
  assert_eq(tf_rat_ms(tf_r(9223372036854775807L, 1)), None)
  assert_eq(tf_clock(tf_r(2402, 1000)), Some("00:00:02.402"))
  assert_eq(tf_clock(tf_r(800, 48000)), Some("00:00:00.017"))
  assert_eq(tf_clock(tf_r(-1, 2)), None)
  // 毫秒换算溢出 Int64（num × 1000）→ 取不到值，不显示成 00:00:00.000
  assert_eq(tf_clock(tf_r(9223372036854775807L, 1)), None)
}

///|
test "tf_aspect / tf_has_size / tf_iso8601: zero or negative means no value; dates exact" {
  assert_eq(tf_aspect(1920, 1080), Some("16:9"))
  assert_eq(tf_aspect(1440, 1080), Some("4:3"))
  assert_eq(tf_aspect(0, 1080), None)
  assert_eq(tf_aspect(1920, 0), None)
  assert_eq(tf_aspect(-1, 1080), None)
  assert_eq(tf_iso8601(0L), "1970-01-01T00:00:00Z")
  assert_eq(tf_iso8601(1600000000L), "2020-09-13T12:26:40Z")
  assert_eq(tf_iso8601(1709164800L), "2024-02-29T00:00:00Z")
}
