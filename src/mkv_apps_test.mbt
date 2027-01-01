///|
// Matroska Info > MuxingApp（0x4D80）/ WritingApp（0x5741）→ 文件标签（mkvapps1）：黑盒，只用公开 probe + JSON + 公开字段。
// 夹具：自带最小 EBML 编码器；依据 Matroska 元素表（revision f93ab02 @ 2026-06-21）与 RFC 9559 §5.1.2（Info）/ §5.1.2.13–14。
// 口径：只认 Info 直系、完整且非空的元素；第一个非空为准（与 Title 同）；键名用原元素名；按文件位置与 Title / SimpleTag 合并；
// 超过 mkv_max_string（65536 字节）的整条不报（不伪造截断值）；非法 UTF-8 按既有 decode_lossy 换 U+FFFD。

///|
fn a_id(id : Int32) -> Bytes {
  if id < 0x100 {
    Bytes::makei(1, fn(_k) { id.to_byte() })
  } else if id < 0x10000 {
    Bytes::makei(2, fn(k) { ((id >> (8 * (1 - k))) & 0xFF).to_byte() })
  } else if id < 0x1000000 {
    Bytes::makei(3, fn(k) { ((id >> (8 * (2 - k))) & 0xFF).to_byte() })
  } else {
    Bytes::makei(4, fn(k) { ((id >> (8 * (3 - k))) & 0xFF).to_byte() })
  }
}

///|
/// 尺寸 vint：1 字节（< 127）、2 字节（< 16383）、3 字节（< 2097143），避开全 1。
fn a_size(n : Int64) -> Bytes {
  if n < 127L {
    Bytes::makei(1, fn(_k) { (0x80L + n).to_byte() })
  } else if n < 16383L {
    Bytes::makei(2, fn(k) {
      (if k == 0 { 0x40L + ((n >> 8) & 0x3FL) } else { n & 0xFFL }).to_byte()
    })
  } else {
    Bytes::makei(3, fn(k) {
      (if k == 0 {
        0x20L + ((n >> 16) & 0x1FL)
      } else {
        (n >> (8 * (2 - k))) & 0xFFL
      }).to_byte()
    })
  }
}

///|
fn a_el(id : Int32, body : Bytes) -> Bytes {
  a_id(id) + a_size(body.length().to_int64()) + body
}

///|
fn a_u(v : Int64) -> Bytes {
  let mut shift = 56
  let mut width = 8
  while shift > 0 && v >> shift == 0L {
    shift = shift - 8
    width = width - 1
  }
  Bytes::makei(width, fn(k) { ((v >> (8 * (width - 1 - k))) & 0xFFL).to_byte() })
}

///|
/// 整文件：EBML 头 + Segment > 给定的子元素序列（Info / Tags 的先后由调用方决定）。
fn a_file(segment_children : Bytes) -> Bytes {
  a_el(
    0x1A45DFA3,
    a_el(0x4286, a_u(1L)) +
    a_el(0x42F7, a_u(1L)) +
    a_el(0x42F2, a_u(4L)) +
    a_el(0x42F3, a_u(8L)) +
    a_el(0x4282, b"matroska") +
    a_el(0x4287, a_u(4L)) +
    a_el(0x4285, a_u(2L)),
  ) +
  a_el(0x18538067, segment_children)
}

///|
/// Info 元素（0x1549A966），体由调用方给。
fn a_info(body : Bytes) -> Bytes {
  a_el(0x1549A966, body)
}

///|
let a_muxing : Int32 = 0x4D80

///|
let a_writing : Int32 = 0x5741

///|
let a_title : Int32 = 0x7BA9

///|
/// 一条文件级 SimpleTag：Tags > Tag > SimpleTag > TagName + TagString（没有 Targets → 文件级）。
fn a_simple_tag(name : Bytes, value : Bytes) -> Bytes {
  a_el(
    0x1254C367,
    a_el(0x7373, a_el(0x67C8, a_el(0x45A3, name) + a_el(0x4487, value))),
  )
}

///|
async fn a_json(segment_children : Bytes) -> String {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(a_file(segment_children)))
  r.to_json_string(indent=0)
}

///|
async fn a_tags_json(segment_children : Bytes) -> String {
  let json = a_json(segment_children)
  guard json.find("\"tags\":") is Some(start) else { fail("no tags key") }
  let rest = json[start:].to_owned()
  guard rest.find("\"tracks\":") is Some(end) else { fail("no tracks key") }
  rest[:end].to_owned()
}

///|
async test "mkvapps 未写：Info 没有 MuxingApp / WritingApp 也没有 Title → tags 空；容器键不变、schema 1.1（无轨）" {
  let json = a_json(a_info(a_el(0x2AD7B1, a_u(1000000L))))
  assert_eq(json.contains("\"tags\":[]"), true)
  assert_eq(json.contains("\"schema_version\":\"1.2\""), true)
  assert_eq(json.contains("MuxingApp") || json.contains("WritingApp"), false)
}

///|
async test "mkvapps 只有一个：只写 MuxingApp / 只写 WritingApp → 各出一键，键名用原元素名" {
  let only_mux = a_tags_json(a_info(a_el(a_muxing, b"libmatroska-0.4.3")))
  assert_eq(
    only_mux, "\"tags\":[{\"key\":\"MuxingApp\",\"value\":\"libmatroska-0.4.3\"}],",
  )
  let only_wri = a_tags_json(a_info(a_el(a_writing, b"mkvmerge-0.3.3")))
  assert_eq(
    only_wri, "\"tags\":[{\"key\":\"WritingApp\",\"value\":\"mkvmerge-0.3.3\"}],",
  )
}

///|
async test "mkvapps 都写且带 Title：按 Info 内文件位置排序（打乱顺序各试一次），中间夹别的 Info 字段不影响" {
  // [MuxingApp, WritingApp, Title]
  let mwt = a_tags_json(
    a_info(
      a_el(0x2AD7B1, a_u(1000000L)) +
      a_el(a_muxing, b"libmatroska-0.4.3") +
      a_el(0x4461, b"\x40\x5A\x00\x00\x00\x00\x00\x00") +
      a_el(a_writing, b"mkvmerge-0.3.3") +
      a_el(a_title, b"某片"),
    ),
  )
  assert_true(
    mwt ==
    "\"tags\":[{\"key\":\"MuxingApp\",\"value\":\"libmatroska-0.4.3\"},{\"key\":\"WritingApp\",\"value\":\"mkvmerge-0.3.3\"},{\"key\":\"Title\",\"value\":\"某片\"}],",
  )
  // [Title, WritingApp, MuxingApp]
  let twm = a_tags_json(
    a_info(
      a_el(a_title, b"某片") + a_el(a_writing, b"w") + a_el(a_muxing, b"m"),
    ),
  )
  assert_eq(
    twm.contains(
      "{\"key\":\"Title\",\"value\":\"某片\"},{\"key\":\"WritingApp\",\"value\":\"w\"},{\"key\":\"MuxingApp\",\"value\":\"m\"}",
    ),
    true,
  )
}

///|
async test "mkvapps 含其他标签：Tags 在 Info 之后 → Info 字段在前、SimpleTag 在后；Tags 在 Info 之前 → SimpleTag 在前（按文件位置）" {
  let after = a_tags_json(
    a_info(a_el(a_title, b"T") + a_el(a_muxing, b"M")) +
    a_simple_tag(b"BENEATH", b"b1"),
  )
  assert_eq(
    after.contains(
      "{\"key\":\"Title\",\"value\":\"T\"},{\"key\":\"MuxingApp\",\"value\":\"M\"},{\"key\":\"BENEATH\",\"value\":\"b1\"}",
    ),
    true,
  )
  let before = a_tags_json(
    a_simple_tag(b"BENEATH", b"b1") +
    a_info(a_el(a_title, b"T") + a_el(a_writing, b"W")),
  )
  assert_eq(
    before.contains(
      "{\"key\":\"BENEATH\",\"value\":\"b1\"},{\"key\":\"Title\",\"value\":\"T\"},{\"key\":\"WritingApp\",\"value\":\"W\"}",
    ),
    true,
  )
}

///|
async test "mkvapps 错误层级：MuxingApp 放在 Video 里、WritingApp 放在 SimpleTag 里都不认；只认 Info 直系" {
  let video = a_el(0xE0, a_el(0xB0, a_u(16L)) + a_el(a_muxing, b"wrong-level"))
  let track = a_el(
    0xAE,
    a_el(0xD7, a_u(1L)) +
    a_el(0x83, a_u(1L)) +
    a_el(0x86, b"V_MPEGH/ISO/HEVC") +
    video,
  )
  let tracks = a_el(0x1654AE6B, track)
  let json = a_json(
    a_info(a_el(0x2AD7B1, a_u(1000000L))) +
    tracks +
    a_simple_tag(b"WritingApp", b"x"),
  )
  // 更正：SimpleTag 本来就是合法文件级标签（名字叫 WritingApp 也照出，不按名字合并）；
  // 这里核的是 Video 里那个 MuxingApp（wrong-level）没出来——初版写成 tags 为空，是期望错
  assert_eq(json.contains("wrong-level"), false)
  assert_eq(
    json.contains("\"tags\":[{\"key\":\"WritingApp\",\"value\":\"x\"}]"),
    true,
  )
  // 对照：同一元素放进 Info 就认
  let ok = a_tags_json(a_info(a_el(a_muxing, b"right-level")) + tracks)
  assert_eq(
    ok.contains("{\"key\":\"MuxingApp\",\"value\":\"right-level\"}"),
    true,
  )
  // 真正的 0x5741 子元素放进 SimpleTag 里（与合法 TagName / TagString 同存）：那条 SimpleTag 原值正常出，
  // 内嵌的 0x5741 不多出任何标签（上面的 WritingApp 同名自定义标签是正例，保留）
  let nested = a_el(
    0x1254C367,
    a_el(
      0x7373,
      a_el(
        0x67C8,
        a_el(0x45A3, b"NAME") +
        a_el(0x4487, b"ok") +
        a_el(a_writing, b"nested-5741"),
      ),
    ),
  )
  let json2 = a_json(a_info(a_el(0x2AD7B1, a_u(1000000L))) + nested)
  assert_eq(
    json2.contains("\"tags\":[{\"key\":\"NAME\",\"value\":\"ok\"}]"),
    true,
  )
  assert_eq(json2.contains("nested-5741"), false)
}

///|
async test "mkvapps 空值 / 截断 / 超长：空体不收；Info 末尾被截断的 MuxingApp 不收（不伪造半截值）；超过 65536 字节整条不收" {
  let empty = a_tags_json(a_info(a_el(a_muxing, b"") + a_el(a_writing, b"")))
  assert_eq(empty, "\"tags\":[],")
  // 截断：声明 20 字节、只给 5，且到 Info 末尾
  let truncated = a_tags_json(
    a_info(a_el(a_title, b"T") + b"\x4D\x80\x94libma"),
  )
  assert_eq(truncated, "\"tags\":[{\"key\":\"Title\",\"value\":\"T\"}],")
  // 超长：70000 字节的完整元素，整条不收
  let long_body = a_el(a_writing, Bytes::make(70000, b'x')) +
    a_el(a_title, b"after")
  let too_long = a_tags_json(a_info(long_body))
  assert_eq(too_long, "\"tags\":[{\"key\":\"Title\",\"value\":\"after\"}],")
}

///|
async test "mkvapps 重复：相同重复只出一条；冲突（两个不同值）以第一个非空为准（与 Title 同口径）" {
  let same = a_tags_json(a_info(a_el(a_muxing, b"m") + a_el(a_muxing, b"m")))
  assert_eq(same, "\"tags\":[{\"key\":\"MuxingApp\",\"value\":\"m\"}],")
  let conflict = a_tags_json(
    a_info(a_el(a_writing, b"first") + a_el(a_writing, b"second")),
  )
  assert_eq(
    conflict, "\"tags\":[{\"key\":\"WritingApp\",\"value\":\"first\"}],",
  )
  // 先空后非空：空的不算，取第一个非空
  let empty_then = a_tags_json(
    a_info(a_el(a_muxing, b"") + a_el(a_muxing, b"real")),
  )
  assert_eq(
    empty_then, "\"tags\":[{\"key\":\"MuxingApp\",\"value\":\"real\"}],",
  )
}

///|
async test "mkvapps 非法 UTF-8：按既有 decode_lossy 换 U+FFFD，原样成键；未知同名自定义标签（SimpleTag 也叫 MuxingApp）互不合并、都留" {
  let bad = a_tags_json(a_info(a_el(a_muxing, b"lib\xFF\xFEka")))
  assert_eq(
    bad.contains("{\"key\":\"MuxingApp\",\"value\":\"lib\u{FFFD}"),
    true,
  )
  let both = a_tags_json(
    a_info(a_el(a_muxing, b"info-level")) +
    a_simple_tag(b"MuxingApp", b"tag-level"),
  )
  assert_eq(
    both.contains(
      "{\"key\":\"MuxingApp\",\"value\":\"info-level\"},{\"key\":\"MuxingApp\",\"value\":\"tag-level\"}",
    ),
    true,
  )
}

///|
async test "mkvapps 标签总数上限 1024：Info 三项 + 1024 条 SimpleTag → 共 1024，Info 项在前、SimpleTag 截到 1021" {
  let mut tags = b""
  for k = 0; k < 1024; k = k + 1 {
    // TagName 用 ASCII 十进制：K0、K1、…、K1023（直接拼字节；Int::to_char 回 Option，初版打成了 "KSome(1)"）
    let mut name = b"K"
    let digits : Array[Int32] = []
    let mut n = k
    if n == 0 {
      digits.push(0)
    }
    while n > 0 {
      digits.push(n % 10)
      n = n / 10
    }
    for i = digits.length() - 1; i >= 0; i = i - 1 {
      let d = digits[i]
      name = name + Bytes::makei(1, fn(_j) { (48 + d).to_byte() })
    }
    tags = tags + a_simple_tag(name, b"v")
  }
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      a_file(
        a_info(
          a_el(a_title, b"T") + a_el(a_muxing, b"M") + a_el(a_writing, b"W"),
        ) +
        tags,
      ),
    ),
  )
  assert_eq(r.tags.length(), 1024)
  assert_eq(
    (r.tags[0].key, r.tags[1].key, r.tags[2].key),
    ("Title", "MuxingApp", "WritingApp"),
  )
  assert_eq((r.tags[3].key, r.tags[1023].key), ("K0", "K1020"))
}

///|
async test "mkvapps 旧字段不变：带 apps 的文件去掉两个标签后与不带的 JSON 逐字节相同（其它键不动）" {
  let base_info = a_el(0x2AD7B1, a_u(1000000L)) +
    a_el(a_title, b"T") +
    a_el(0x4489, b"\x40\x08\x00\x00\x00\x00\x00\x00")
  // 更正：对照用同长度的「第二个 Title」（第一个非空已占位，后面的 Title 被忽略，元素长度与 app 元素一致），
  // 文件大小相同、只差两个标签；初版拿更短的文件对照，file_size 必然不同（夹具错）
  let filler = a_el(a_title, b"M") + a_el(a_title, b"W")
  assert_eq(
    filler.length(),
    (a_el(a_muxing, b"M") + a_el(a_writing, b"W")).length(),
  )
  let without = a_json(a_info(base_info + filler))
  let with_apps = a_json(
    a_info(base_info + a_el(a_muxing, b"M") + a_el(a_writing, b"W")),
  )
  let stripped = with_apps.replace(
    old=",{\"key\":\"MuxingApp\",\"value\":\"M\"},{\"key\":\"WritingApp\",\"value\":\"W\"}",
    new="",
  )
  assert_eq(stripped, without)
}
