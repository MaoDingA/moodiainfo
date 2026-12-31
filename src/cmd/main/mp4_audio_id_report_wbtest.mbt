///|
// mp4_audio_id1 · cmd/main 包内白盒：mp4a 条目 + esds 里明确非 AAC 对象声明（oti 0x6B / 0x69 / 0xA5）→ 音频轨段「编码：未知  编码标识：「mp4a」」、JSON "codec":null；
// 固定头写了 44100/2 → 「采样率：44100 Hz」「声道数：2」照出；0xAB（不在本地可核三值）→ 仍「编码：aac」（证据不足保旧）；A1 AAC 场景不变。
// 整件导出供 V 副本对照：同输入只许目标场景差「编码：aac」→「编码：未知」与 "codec" 键。夹具按 mac_file（mp4_aac_report_wbtest.mbt）手排法。

///|
/// esds 盒（含盒头）：version 0 + ES(3)[ES_ID + flags 0] + DecoderConfig(4)[oti / streamType 0x15] + 可选 DSI(5)；
/// 描述符长度都用单字节（体 < 128）
fn mai_esds(oti : Int32, dsi : Bytes, with_dsi~ : Bool = true) -> Bytes {
  let dsi_desc = if with_dsi {
    Bytes::from_array([5, dsi.length().to_byte()]) + dsi
  } else {
    b""
  }
  let dc_body = Bytes::from_array([oti.to_byte(), 0x15, 0x00, 0x00, 0x00]) +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    dsi_desc
  let dc = Bytes::from_array([4, dc_body.length().to_byte()]) + dc_body
  let es_body = b"\x00\x01\x00" + dc
  let es = Bytes::from_array([3, es_body.length().to_byte()]) + es_body
  stc_box(b"esds", b"\x00\x00\x00\x00" + es)
}

///|
/// 单音轨 M4A：mp4a 条目（声道 ch / 采样率 rate 固定头）+ esds
fn mai_file(
  oti : Int32,
  dsi : Bytes,
  ch~ : Int32 = 0,
  rate~ : Int32 = 0,
  with_dsi~ : Bool = true,
) -> Bytes {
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
    stc_b32(44100) +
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
    stc_b32(44100) +
    stc_b32(2048) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"soun" + stc_zeros(12) + b"\x00",
  )
  let mp4a = stc_box(
    b"mp4a",
    stc_zeros(6) +
    stc_b16(1) +
    stc_zeros(8) +
    stc_b16(ch.to_int64()) +
    stc_b16(16) +
    stc_zeros(4) +
    stc_b32(rate.to_int64() << 16) +
    mai_esds(oti, dsi, with_dsi~),
  )
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + mp4a)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(1))
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
  let stbl = stc_box(b"stbl", stsd + stsc + stc_stts([(1, 1024)]) + stsz + stco)
  let minf = stc_box(
    b"minf",
    stc_box(b"smhd", stc_zeros(4) + stc_zeros(4)) +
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
async fn mai_emit(name : String, f : Bytes) -> Unit {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  println("SCN \{name}")
  println("TEXT<<<")
  println(text_report("aid.m4a", r))
  println(">>>TEXT")
  println("JSON<<<")
  println(r.to_json_string(indent=0))
  println(">>>JSON")
}

///|
async test "mp4_audio_id1 文本 / JSON 整件导出（N1 0x6B+DSI / N2 0x69 无 DSI / N3 0xA5+DSI 固定头 44100·2 / N4 0xAB+DSI / A1 AAC）供 V 对照" {
  mai_emit("N1_mp4a_6B_dsi", mai_file(0x6B, b"\x11\x90"))
  mai_emit("N2_mp4a_69_nodsi", mai_file(0x69, b"", with_dsi=false))
  mai_emit(
    "N3_mp4a_A5_dsi_44100_2",
    mai_file(0xA5, b"\x12\x08", ch=2, rate=44100),
  )
  mai_emit("N4_mp4a_AB_dsi", mai_file(0xAB, b"\x11\x90"))
  mai_emit("A1_aac_48000_2", mac_file(b"\x11\x90"))
  assert_true(true)
}

///|
async test "mp4_audio_id1 CLI 文本与 JSON：0x6B → 「编码：未知  编码标识：「mp4a」」、JSON codec null；0x69 无 DSI → 未知；0xA5 固定头 44100/2 → 未知且「采样率：44100 Hz」「声道数：2」照出、无「位深」行；0xAB → 仍「编码：aac」；不出「mp3」「ac3」字样" {
  let cases : Array[(Int32, Bytes, Bool, Int32, Int32, String)] = [
    (0x6B, b"\x11\x90", true, 0, 0, "未知"),
    (0x69, b"", false, 0, 0, "未知"),
    (0xA5, b"\x12\x08", true, 2, 44100, "未知"),
    (0xAB, b"\x11\x90", true, 0, 0, "aac"),
  ]
  for c in cases {
    let (oti, dsi, wd, ch, rate, want) = c
    let f = mai_file(oti, dsi, ch~, rate~, with_dsi=wd)
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
    let t = text_report("aid.m4a", r)
    let (s, e) = mac_block(t, "音频轨 #")
    assert_true(s >= 0, msg=t)
    assert_true(
      mac_has(t, s, e, "编码：\{want}"),
      msg="应出 编码：\{want}：\{t}",
    )
    assert_true(mac_has(t, s, e, "编码标识：「mp4a」"), msg=t)
    assert_false(mac_has(t, s, e, "mp3") || mac_has(t, s, e, "ac3"), msg=t)
    if rate > 0 {
      assert_true(
        mac_has(t, s, e, "采样率：44100 Hz") &&
        mac_has(t, s, e, "声道数：2"),
        msg=t,
      )
    } else {
      assert_false(
        mac_has(t, s, e, "采样率") || mac_has(t, s, e, "声道数"),
        msg=t,
      )
    }
    assert_false(mac_has(t, s, e, "位深"), msg=t)
    let j = r.to_json_string(indent=0)
    let kw = if want == "未知" {
      "\"codec\":null"
    } else {
      "\"codec\":\"aac\""
    }
    assert_true(j.contains(kw) && j.contains("\"codec_id\":\"mp4a\""), msg=j)
  }
}
