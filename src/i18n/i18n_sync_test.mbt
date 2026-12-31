///|
/// 纯同步黑盒：`parse_locale` / `locale_code` / `section_label` / `field_label` / `supported_field_keys`。

///|
test "parse_locale: case-insensitive, separators, common variants, unknown none" {
  for name in ["en", "EN", " en ", "en-US", "en_US", "en-gb", "English"] {
    assert_eq(@i18n.parse_locale(name), Some(@i18n.En), msg="en 变体 \{name}")
  }
  for
    name in [
      "zh", "ZH", " zh-CN ", "zh_CN", "zh-Hans", "zh_Hans_CN", "zh-hans-cn", "Chinese",
    ] {
    assert_eq(@i18n.parse_locale(name), Some(@i18n.Zh), msg="zh 变体 \{name}")
  }
  for
    name in [
      "", "fr", "de-DE", "ja", "zh-TW", "zh-Hant", "zh_hant", "enus", "en-",
    ] {
    assert_eq(@i18n.parse_locale(name), None, msg="应拒绝 \{name}")
  }
  assert_eq(@i18n.locale_code(@i18n.En), "en")
  assert_eq(@i18n.locale_code(@i18n.Zh), "zh")
  for code in ["en", "zh"] {
    assert_eq(@i18n.locale_code(@i18n.parse_locale(code).unwrap()), code)
  }
}

///|
test "section_label: every section has a distinct label in both languages" {
  let sections = [
    @i18n.General,
    @i18n.Video,
    @i18n.Audio,
    @i18n.Subtitle,
    @i18n.Data,
    @i18n.Timecode,
    @i18n.Chapter,
  ]
  let en = sections.map(fn(s) { @i18n.section_label(@i18n.En, s) })
  let zh = sections.map(fn(s) { @i18n.section_label(@i18n.Zh, s) })
  assert_eq(en, [
    "General", "Video", "Audio", "Subtitle", "Data", "Timecode", "Chapter",
  ])
  assert_eq(zh, [
    "常规", "视频", "音频", "字幕", "数据", "时间码", "章节",
  ])
  // 两种语言各自无重复
  for i in 0..<en.length() {
    for j in 0..<en.length() {
      if i != j {
        assert_true(en[i] != en[j])
        assert_true(zh[i] != zh[j])
      }
    }
  }
}

///|
test "field_label: every supported key has both labels, labels are distinct, unknown none" {
  let keys = @i18n.supported_field_keys()
  assert_true(keys.length() >= 50)
  let seen_en : Array[String] = []
  let seen_zh : Array[String] = []
  for key in keys {
    let en = @i18n.field_label(@i18n.En, key)
    let zh = @i18n.field_label(@i18n.Zh, key)
    assert_true(en is Some(_), msg="英文缺标签 \{key}")
    assert_true(zh is Some(_), msg="中文缺标签 \{key}")
    assert_false(en.unwrap() is "")
    assert_false(zh.unwrap() is "")
    assert_false(seen_en.contains(en.unwrap()), msg="英文标签重复 \{key}")
    assert_false(seen_zh.contains(zh.unwrap()), msg="中文标签重复 \{key}")
    seen_en.push(en.unwrap())
    seen_zh.push(zh.unwrap())
  }
  for key in ["", "nosuchkey", "Width ", "width", "FRAME_RATE"] {
    assert_eq(@i18n.field_label(@i18n.En, key), None)
    assert_eq(@i18n.field_label(@i18n.Zh, key), None)
  }
  // 键清单本身无重复
  let sorted : Array[String] = []
  for k in keys {
    sorted.push(k)
  }
  sorted.sort()
  for i in 1..<sorted.length() {
    assert_true(sorted[i - 1] != sorted[i])
  }
}

///|
test "field_label: terminology is consistent (specific expectations)" {
  assert_eq(@i18n.field_label(@i18n.En, "Format"), Some("Format"))
  assert_eq(@i18n.field_label(@i18n.Zh, "Format"), Some("格式"))
  assert_eq(@i18n.field_label(@i18n.En, "FrameRate"), Some("Frame rate"))
  assert_eq(@i18n.field_label(@i18n.Zh, "FrameRate"), Some("帧率"))
  assert_eq(
    @i18n.field_label(@i18n.En, "ChromaSubsampling"),
    Some("Chroma subsampling"),
  )
  assert_eq(
    @i18n.field_label(@i18n.Zh, "ChromaSubsampling"),
    Some("色度采样"),
  )
  assert_eq(
    @i18n.field_label(@i18n.En, "StartTimecode"),
    Some("Start timecode"),
  )
  assert_eq(
    @i18n.field_label(@i18n.Zh, "StartTimecode"),
    Some("起始时间码"),
  )
  assert_eq(@i18n.field_label(@i18n.En, "Channels"), Some("Channel(s)"))
  assert_eq(@i18n.field_label(@i18n.Zh, "Channels"), Some("声道数"))
}
