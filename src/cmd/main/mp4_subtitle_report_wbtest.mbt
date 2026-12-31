///|
// mp4_subtitle1 · cmd/main 包内白盒：字幕轨编码名在 CLI 文本与 JSON 里（codec 从「未知」变 tx3g / quicktext / webvtt），并整件导出供 G 副本对照。
// 夹具按 mac_file（mp4_aac_report_wbtest.mbt）的手排法换 handler / 条目：sbtl + tx3g（16 字节基本头）、text + text、sbtl + wvtt、sbtl + subp（不填）。
// 对 G 副本：同一常量跑出的文本 / JSON 只许差「编码：未知」→「编码：tx3g」这一段与 "codec":null → "codec":"tx3g" 这一键；subp 场景两边同。

///|
/// 单字幕轨 MP4：handler hdlr、条目 typ（16 字节基本头：保留 6 + data_reference_index 2 = 1）
fn msu_file(handler : Bytes, typ : Bytes) -> Bytes {
  let ftyp = stc_box(b"ftyp", b"isom" + stc_zeros(12))
  let matrix = stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x40000000)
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
    matrix +
    stc_zeros(24) +
    stc_b32(2),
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
    matrix +
    stc_b32(0) +
    stc_b32(0),
  )
  let mdhd = stc_box(
    b"mdhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(1000) +
    stc_b32(1000) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + handler + stc_zeros(12) + b"\x00",
  )
  // 字幕条目基本头：盒头 8 + 保留 6 + data_reference_index 2（=1）
  let entry = stc_box(typ, stc_zeros(6) + stc_b16(1))
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(1))
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
  let stbl = stc_box(b"stbl", stsd + stsc + stc_stts([(10, 100)]) + stsz + stco)
  let minf = stc_box(
    b"minf",
    stc_box(
      b"dinf",
      stc_box(b"dref", stc_zeros(4) + stc_b32(1) + stc_box(b"url ", stc_b32(1))),
    ) +
    stbl,
  )
  let trak = stc_box(b"trak", tkhd + stc_box(b"mdia", mdhd + hdlr + minf))
  ftyp + stc_box(b"moov", mvhd + trak)
}

///|
async fn msu_emit(name : String, f : Bytes) -> Unit {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  println("SCN \{name}")
  println("TEXT<<<")
  println(text_report("sub.mp4", r))
  println(">>>TEXT")
  println("JSON<<<")
  println(r.to_json_string(indent=0))
  println(">>>JSON")
}

///|
async test "mp4_subtitle1 文本 / JSON 整件导出（U01 sbtl+tx3g / U02 text+text / U03 sbtl+wvtt / U04 sbtl+subp / A1 AAC 48000/2）供 G 对照" {
  msu_emit("U1_sbtl_tx3g", msu_file(b"sbtl", b"tx3g"))
  msu_emit("U2_text_text", msu_file(b"text", b"text"))
  msu_emit("U3_sbtl_wvtt", msu_file(b"sbtl", b"wvtt"))
  msu_emit("U4_sbtl_subp", msu_file(b"sbtl", b"subp"))
  msu_emit("A1_aac_48000_2", mac_file(b"\x11\x90"))
  assert_true(true)
}

///|
async test "mp4_subtitle1 CLI 文本与 JSON：sbtl + tx3g → 字幕轨段「编码：tx3g  编码标识：「tx3g」」、JSON codec 为 tx3g；text + text → quicktext；sbtl + wvtt → webvtt；sbtl + subp → 「编码：未知」、JSON codec 为 null；文本里不出「字幕正文」之类新行" {
  let cases : Array[(Bytes, Bytes, String, String)] = [
    (b"sbtl", b"tx3g", "tx3g", "tx3g"),
    (b"text", b"text", "quicktext", "text"),
    (b"sbtl", b"wvtt", "webvtt", "wvtt"),
    (b"sbtl", b"subp", "未知", "subp"),
  ]
  for c in cases {
    let (h, typ, want, idname) = c
    let f = msu_file(h, typ)
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
    let t = text_report("sub.mp4", r)
    let (s, e) = mac_block(t, "字幕轨 #")
    assert_true(s >= 0, msg=t)
    assert_true(
      mac_has(t, s, e, "编码：\{want}"),
      msg="应出 编码：\{want}：\{t}",
    )
    assert_true(mac_has(t, s, e, "编码标识：「\{idname}」"), msg=t)
    assert_false(mac_has(t, s, e, "正文"), msg=t)
    let j = r.to_json_string(indent=0)
    let kw = if want == "未知" {
      "\"codec\":null"
    } else {
      "\"codec\":\"\{want}\""
    }
    assert_true(j.contains(kw), msg=j)
  }
}
