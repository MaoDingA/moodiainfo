///|
// dir_wbtest.mbt — 内部辅助函数的白盒测试（边界值与反例）。

///|
test "dw1 VTS 文件名：vts_XX_Y.ifo / .vob 的标题集 01–99 与文件序号 0–9；非数字 / 标题集 00 / 长度不符 / 扩展名不符 → None" {
  assert_eq(dir_vts_number("vts_01_0.ifo", ".ifo"), Some((1, 0)))
  assert_eq(dir_vts_number("vts_99_9.vob", ".vob"), Some((99, 9)))
  assert_eq(dir_vts_number("vts_12_3.ifo", ".vob"), None)
  assert_eq(dir_vts_number("vts_00_0.ifo", ".ifo"), None)
  assert_eq(dir_vts_number("vts_a1_0.ifo", ".ifo"), None)
  assert_eq(dir_vts_number("vts_01_a.ifo", ".ifo"), None)
  assert_eq(dir_vts_number("vts_01_0.ifox", ".ifo"), None)
  assert_eq(dir_vts_number("vts_01_0.if", ".ifo"), None)
  assert_eq(dir_vts_number("vts010.ifo", ".ifo"), None)
  assert_true(dir_vts_ifo0("vts_01_0.ifo"))
  assert_false(dir_vts_ifo0("vts_01_1.ifo"))
  assert_false(dir_vts_ifo0("vts_01_1.vob"))
}

///|
test "dw2 目录文件判定：dir/name.ext 且不再有子目录；大小写无关由调用方保证" {
  assert_true(dir_dir_file("playlist/00001.mpls", "playlist", ".mpls"))
  assert_true(dir_dir_file("stream/x.m2ts", "stream", ".m2ts"))
  assert_false(dir_dir_file("playlist/sub/x.mpls", "playlist", ".mpls"))
  assert_false(dir_dir_file("playlist/x.mp", "playlist", ".mpls"))
  assert_false(dir_dir_file("clipx/a.mpls", "clip", ".mpls"))
  assert_false(dir_dir_file("clip/", "clip", ".mxf"))
}

///|
test "dw3 XML 实体：五个预定义 / 十进制 / 十六进制 / 越界与代理项与 0 原样 / 未知实体原样 / 裸 & 原样 / 过长引用按裸 &" {
  assert_eq(xml_entity("&amp;x", 0), ("&", 5))
  assert_eq(xml_entity("&lt;&gt;&quot;&apos;", 0), ("<", 4))
  assert_eq(xml_entity("&#65;", 0), ("A", 5))
  assert_eq(xml_entity("&#x42;", 0), ("B", 6))
  assert_eq(xml_entity("&#x1F600;", 0), ("\u{1F600}", 9))
  assert_eq(xml_entity("&#x110000;", 0), ("&#x110000;", 10))
  assert_eq(xml_entity("&#xD800;", 0), ("&#xD800;", 8))
  assert_eq(xml_entity("&#0;", 0), ("&#0;", 4))
  assert_eq(xml_entity("&#zz;", 0), ("&#zz;", 5))
  assert_eq(xml_entity("&unknown;", 0), ("&unknown;", 9))
  assert_eq(xml_entity("&nbsp;", 0), ("&nbsp;", 6))
  assert_eq(xml_entity("&x", 0), ("&", 1))
  assert_eq(xml_entity("&abcdefghijkl;", 0), ("&", 1))
  assert_eq(xml_entity("&#;", 0), ("&#;", 3))
}

///|
test "dw4 名字读取：去命名空间前缀、非 ASCII 停、属性名保留前缀；查找 / 前缀判定越界安全" {
  assert_eq(xml_read_name("p2:Clip id='1'", 0), ("Clip", 7))
  assert_eq(xml_read_name("Clip", 0), ("Clip", 4))
  assert_eq(xml_read_name("1abc", 0), ("", 0))
  assert_eq(xml_read_name("a.b-c_d:e", 0), ("e", 9))
  assert_eq(xml_read_name_raw("xmlns:p2=\"x\"", 0), ("xmlns:p2", 8))
  assert_true(xml_has_at("hello", 0, "he"))
  assert_false(xml_has_at("hello", 4, "lo!"))
  assert_false(xml_has_at("hello", 5, "x"))
  assert_false(xml_has_at("hello", -1, "h"))
  assert_eq(xml_find("ababab", "ab", 2), 2)
  assert_eq(xml_find("ababab", "ba", 2), 3)
  assert_eq(xml_find("ab", "z", 0), -1)
}

///|
test "dw5 保序 JSON 对象与默认上限" {
  let j = dir_json_object([
    ("z", @json.Json::number(1.0)),
    ("a", @json.Json::null()),
  ])
  assert_eq(j.stringify(indent=0), "{\"z\":1,\"a\":null}")
  let l = XmlLimits::default()
  assert_eq((l.max_bytes, l.max_depth, l.max_nodes), (1048576, 64, 10000))
  assert_eq(dir_schema_version, "1.0")
}

///|
test "dw6 UTF-16 码元拼接：合法字符照收、孤立代理项按 U+FFFD；文本上限截断" {
  assert_eq(xml_push_unit("a", "A"[0]), "aA")
  assert_eq(xml_push_unit("", (0xD800).to_uint16()), "\u{FFFD}")
  let e : XmlBuild = { name: "x", attrs: [], text: "", depth: 0, }
  let mut ok = true
  for _i in 0..<70000 {
    if !xml_append_text(e, "ab") {
      ok = false
    }
  }
  assert_eq(ok, false)
  assert_eq(e.text.length(), xml_text_cap)
}
