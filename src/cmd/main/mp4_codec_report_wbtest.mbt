///|
// mp4_codec1 · cmd/main 包内白盒：视频 / 音频轨编码名在 CLI 文本与 JSON 里（apco → prores、vp09 → vp9、alac → alac、alaw → pcm_alaw、in24 → pcm_s24le；
// APCH 大写 / abcd 未知仍「未知」），并整件导出供 S 副本对照（同输入只许差「编码：…」与 "codec" 键；A1 AAC / U01 字幕场景两边须逐字同）。
// 夹具按 msc_file（mp4_scan_report_wbtest.mbt）的手排法：视觉条目 78 字节头（1920×1080）/ 音频条目 28 字节头（声道 2、采样大小、采样率 48000）。

///|
/// 单轨 MP4：handler vide + 视觉条目 typ（78 字节头）或 handler soun + 音频条目 typ（28 字节头，采样大小 size）
fn mcu_file(video : Bool, typ : Bytes, size~ : Int32 = 16) -> Bytes {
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
    stc_b32(48000) +
    stc_b32(2048) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) +
    stc_zeros(4) +
    (if video { b"vide" } else { b"soun" }) +
    stc_zeros(12) +
    b"\x00",
  )
  let entry = if video {
    stc_box(
      typ,
      stc_zeros(24) +
      stc_b16(1920) +
      stc_b16(1080) +
      stc_b32(0x00480000) +
      stc_b32(0x00480000) +
      stc_zeros(4) +
      stc_b16(1) +
      stc_zeros(32) +
      stc_b16(24) +
      stc_b16(65535),
    )
  } else {
    stc_box(
      typ,
      stc_zeros(6) +
      stc_b16(1) +
      stc_zeros(8) +
      stc_b16(2) +
      stc_b16(size.to_int64()) +
      stc_zeros(4) +
      stc_b32(3145728000L),
    )
  }
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(241))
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
async fn mcu_emit(name : String, f : Bytes) -> Unit {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  println("SCN \{name}")
  println("TEXT<<<")
  println(text_report("codec.mp4", r))
  println(">>>TEXT")
  println("JSON<<<")
  println(r.to_json_string(indent=0))
  println(">>>JSON")
}

///|
async test "mp4_codec1 文本 / JSON 整件导出（C01 vide apco / C02 vide vp09 / C03 soun alac / C04 soun alaw / C05 soun in24 / C06 vide APCH / A1 AAC / U01 sbtl tx3g）供 S 对照" {
  mcu_emit("C1_vide_apco", mcu_file(true, b"apco"))
  mcu_emit("C2_vide_vp09", mcu_file(true, b"vp09"))
  mcu_emit("C3_soun_alac", mcu_file(false, b"alac"))
  mcu_emit("C4_soun_alaw", mcu_file(false, b"alaw", size=8))
  mcu_emit("C5_soun_in24", mcu_file(false, b"in24", size=24))
  mcu_emit("C6_vide_APCH", mcu_file(true, b"APCH"))
  mcu_emit("A1_aac_48000_2", mac_file(b"\x11\x90"))
  mcu_emit("U1_sbtl_tx3g", msu_file(b"sbtl", b"tx3g"))
  assert_true(true)
}

///|
/// mp4_codec1 · in24 / in32 / fl32 / fl64 按条目标识的规范定义命名（QuickTime File Format「Sound Sample Descriptions」：
/// in24 = 24 位小端整数、in32 = 32 位小端整数、fl32 = 32 位 IEEE float、fl64 = 64 位 IEEE float；位深按标识，samplesize 不可信）
async test "mp4_codec1 CLI 文本与 JSON：vide apco → 「编码：prores  编码标识：「apco」」；vide vp09 → vp9；soun alac → alac；soun alaw → pcm_alaw + 位深 8；soun in24 → pcm_s24le + 位深 24（samplesize 写 16 也按标识）；soun in32 / fl32 / fl64 → pcm_s32le / pcm_f32le / pcm_f64le + 32 / 32 / 64；APCH → 未知；分辨率 / 声道 / 采样率行不变" {
  let cases : Array[(Bool, Bytes, Int32, String, String, String)] = [
    (true, b"apco", 16, "prores", "apco", "16"),
    (true, b"vp09", 16, "vp9", "vp09", "16"),
    // alac 不在 PCM 名单：位深不从 samplesize 取 → 文本无「位深」行（depth 给 "-" 表示不核）
    (false, b"alac", 16, "alac", "alac", "-"),
    (false, b"alaw", 8, "pcm_alaw", "alaw", "8"),
    (false, b"in24", 24, "pcm_s24le", "in24", "24"),
    (false, b"in24", 16, "pcm_s24le", "in24", "24"),
    (false, b"in32", 16, "pcm_s32le", "in32", "32"),
    (false, b"fl32", 32, "pcm_f32le", "fl32", "32"),
    (false, b"fl64", 64, "pcm_f64le", "fl64", "64"),
    (true, b"APCH", 16, "未知", "APCH", "16"),
  ]
  for c in cases {
    let (video, typ, size, want, idname, depth) = c
    let f = mcu_file(video, typ, size~)
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
    let t = text_report("codec.mp4", r)
    let (s, e) = mac_block(t, if video { "视频轨 #" } else { "音频轨 #" })
    assert_true(s >= 0, msg=t)
    assert_true(
      mac_has(t, s, e, "编码：\{want}"),
      msg="应出 编码：\{want}：\{t}",
    )
    assert_true(mac_has(t, s, e, "编码标识：「\{idname}」"), msg=t)
    if video {
      assert_true(mac_has(t, s, e, "分辨率：1920 × 1080 像素"), msg=t)
    } else {
      assert_true(
        mac_has(t, s, e, "采样率：48000 Hz") &&
        mac_has(t, s, e, "声道数：2"),
        msg=t,
      )
      if depth != "-" {
        assert_true(
          mac_has(t, s, e, "位深：\{depth}"),
          msg="位深 \{depth}：\{t}",
        )
      }
    }
    let j = r.to_json_string(indent=0)
    let kw = if want == "未知" {
      "\"codec\":null"
    } else {
      "\"codec\":\"\{want}\""
    }
    assert_true(j.contains(kw), msg=j)
  }
}
