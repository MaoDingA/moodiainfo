///|
// MP4 mdta 文本标签的文本报告与 JSON（mp4mdta1；cmd/main 只在 native 构建）。Apple 正例布局：moov/meta 普通盒
// （Size/Type 后直接 hdlr(mdta)，无 ver/flags）/keys(2 条)/ilst/[1]/[2]；助手 stc_* 在 mp4_stts_report_wbtest.mbt / mp4_colr_report_wbtest.mbt。

///|
/// keys 条目：key_size(4) + key_namespace(4) + key_value
fn mdt_key(ns : Bytes, name : Bytes) -> Bytes {
  stc_b32(8L + name.length().to_int64()) + ns + name
}

///|
/// keys 盒（FullBox ver 0 + entry_count + 条目）
fn mdt_keys(entries : Bytes, count : Int32) -> Bytes {
  stc_box(b"keys", stc_b32(0) + stc_b32(count.to_int64()) + entries)
}

///|
/// ilst 条目：盒类型 = 4 字节大端键索引
fn mdt_item(index : Int32, datas : Bytes) -> Bytes {
  stc_b32(8L + datas.length().to_int64()) + stc_b32(index.to_int64()) + datas
}

///|
/// data 盒：type 1（UTF-8）+ locale 0 + 载荷
fn mdt_data(payload : Bytes) -> Bytes {
  stc_box(b"data", stc_b32(1) + stc_zeros(4) + payload)
}

///|
/// hdlr（FullBox ver 0，handler_type mdta）
fn mdt_hdlr() -> Bytes {
  stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"mdta" + stc_zeros(12) + b"\x00",
  )
}

///|
/// Apple 图的 meta：普通盒，hdlr → keys → ilst（1 = com.apple.quicktime.title = "Title A"，2 = com.apple.quicktime.author = "Author B"）
fn mdt_meta_plain() -> Bytes {
  stc_box(
    b"meta",
    mdt_hdlr() +
    mdt_keys(
      mdt_key(b"mdta", b"com.apple.quicktime.title") +
      mdt_key(b"mdta", b"com.apple.quicktime.author"),
      2,
    ) +
    stc_box(
      b"ilst",
      mdt_item(1, mdt_data(b"Title A")) + mdt_item(2, mdt_data(b"Author B")),
    ),
  )
}

///|
async test "MP4 mdta 标签文本报告与 JSON（mp4mdta1）：moov/meta 普通盒 → 「标签：com.apple.quicktime.title = Title A」「标签：com.apple.quicktime.author = Author B」按序各一行、JSON tags 键值原样；没有 meta → 无「标签：」行、JSON tags 为空数组" {
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_tags_file(mdt_meta_plain())),
  )
  let t = text_report("t1.mov", r)
  let a = t.find("标签：com.apple.quicktime.title = Title A")
  let b = t.find("标签：com.apple.quicktime.author = Author B")
  if a is None || b is None {
    fail("缺标签行：\{t}")
  }
  assert_true(a.unwrap() < b.unwrap())
  assert_eq(r.tags.length(), 2)
  assert_eq(
    (r.tags[0].key, r.tags[0].value),
    ("com.apple.quicktime.title", "Title A"),
  )
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"key\": \"com.apple.quicktime.title\"") ||
    j.contains("\"key\":\"com.apple.quicktime.title\""),
  )
  assert_true(j.contains("Author B"))
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(stc_tags_file(b"")))
  assert_false(text_report("t0.mov", r0).contains("标签："))
  assert_eq(r0.tags.length(), 0)
}
