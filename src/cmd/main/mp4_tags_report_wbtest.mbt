///|
// MP4 全局文本标签的文本报告与 JSON（mp4tags1；cmd/main 只在 native 构建）。两种真布局按 14 件原字节手抄
// （ffmpeg mdir/ilst/©too 与 QuickTime ©swr），助手 stc_* 在 mp4_stts_report_wbtest.mbt / mp4_colr_report_wbtest.mbt。

///|
/// ffmpeg 布局：udta / meta(ver 0) / hdlr(mdir) / ilst / ©too / data(type 1) = "Lavf63.1.102"
fn stc_tags_udta_ffmpeg() -> Bytes {
  let data = stc_box(b"data", stc_b32(1) + stc_zeros(4) + b"Lavf63.1.102")
  let too = stc_b32(8L + data.length().to_int64()) + b"\xA9too" + data
  let ilst = stc_box(b"ilst", too)
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"mdir" + stc_zeros(12) + b"\x00",
  )
  let meta = stc_box(b"meta", stc_zeros(4) + hdlr + ilst)
  stc_box(b"udta", meta)
}

///|
/// QuickTime 传统：udta / ©swr（字节长 12 + 语言 0x55C4 + UTF-8 "Lavf63.1.102"）
fn stc_tags_udta_qt() -> Bytes {
  let item = stc_b32(8L + 4L + 12L) +
    b"\xA9swr" +
    stc_b16(12L) +
    stc_b16(0x55C4L) +
    b"Lavf63.1.102"
  stc_box(b"udta", item)
}

///|
/// 一条视频轨 + moov 末尾自定 udta
fn stc_tags_file(udta : Bytes) -> Bytes {
  let entry = stc_box(b"avc1", stc_vhead(1920L, 1080L))
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(50) + stc_b32(1),
  )
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(0))
  let stbl = stc_box(b"stbl", stsd + stsc + stco)
  let mdia = stc_box(
    b"mdia",
    stc_box(
      b"mdhd",
      stc_zeros(4) +
      stc_zeros(8) +
      stc_b32(1000) +
      stc_b32(1000) +
      stc_b16v(0x55C4) +
      stc_zeros(2),
    ) +
    stc_box(
      b"hdlr",
      stc_zeros(4) + stc_zeros(4) + b"vide" + stc_zeros(12) + b"\x00",
    ) +
    stc_box(b"minf", stbl),
  )
  let tkhd = stc_box(
    b"tkhd",
    stc_b32(3) +
    stc_zeros(8) +
    stc_b32(1) +
    stc_zeros(4) +
    stc_b32(1000) +
    stc_zeros(8) +
    stc_zeros(8) +
    stc_zeros(36) +
    stc_b32(0) +
    stc_b32(0),
  )
  let mvhd = stc_box(
    b"mvhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(1000) +
    stc_b32(1000) +
    stc_b32(0x00010000) +
    stc_b16(0x0100) +
    stc_b16(0) +
    stc_zeros(8) +
    stc_zeros(36) +
    stc_zeros(24) +
    stc_b32(2),
  )
  stc_box(b"ftyp", b"isom" + stc_zeros(12)) +
  stc_box(b"moov", mvhd + stc_box(b"trak", tkhd + mdia) + udta)
}

///|
async test "MP4 标签文本报告与 JSON（mp4tags1）：ffmpeg 布局 → 「标签：©too = Lavf63.1.102」、JSON tags 键值原样；QuickTime 布局 → 「标签：©swr = Lavf63.1.102」；没有 udta → 无「标签：」行、JSON tags 为空数组" {
  let r = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_tags_file(stc_tags_udta_ffmpeg())),
  )
  let t = text_report("t1.mp4", r)
  assert_true(t.contains("标签：\u{00A9}too = Lavf63.1.102"))
  assert_eq(r.tags.length(), 1)
  assert_eq((r.tags[0].key, r.tags[0].value), ("\u{00A9}too", "Lavf63.1.102"))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"key\": \"\u{00A9}too\"") ||
    j.contains("\"key\":\"\u{00A9}too\""),
  )
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_tags_file(stc_tags_udta_qt())),
  )
  let t2 = text_report("t2.mov", r2)
  assert_true(t2.contains("标签：\u{00A9}swr = Lavf63.1.102"))
  assert_eq((r2.tags[0].key, r2.tags[0].value), ("\u{00A9}swr", "Lavf63.1.102"))
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(stc_tags_file(b"")))
  assert_false(text_report("t0.mp4", r0).contains("标签："))
  assert_eq(r0.tags.length(), 0)
  assert_true(
    r0.to_json_string(indent=0).contains("\"tags\": []") ||
    r0.to_json_string(indent=0).contains("\"tags\":[]"),
  )
}
