///|
// mp4_avc_scan1 · cmd/main 包内白盒：同输入把文本报告与 JSON 整件导出，供 B 对照实现副本与本实现逐字比对——
// AAC 场景（mac_file 11 90 / 12 08，mp4_aac_report_wbtest.mbt）两边须逐字同；扫描场景（avc1 + avcC 1920×1080 High 的 SPS
// frame_mbs_only_flag=1 → 「扫描：逐行」/ "interlaced":false；avc3 / fiel / frame_only=0 不借）两边差异只许在目标轨的扫描行 / 键。
// 夹具按 av_sampling_joint_wbtest.mbt 的手排法；avcC 字节照抄 src 黑盒 mp4_scan_test.mbt 打印的 mkt_avcc(mkt_sps) 输出（见 msc_avcc）。

///|
/// avcC 盒（SPS frame_mbs_only_flag=1）：字节照抄 src 黑盒 mp4_scan_test.mbt 打印的 mkt_avcc(mkt_sps) 输出
///（01 42 C00 0A FF E1 / 00 12 + SPS 67 64 C00 0A AC B4 21 34 20 00 00 00 20 00 00 02 90 80 / 01 / 00 05 + PPS 68 EB EC B2 2C）；
/// av_sampling_joint_wbtest 里那份 1080p SPS 经本实现实测 frame_mbs_only_flag 不为 1（不出扫描行），不用
fn msc_avcc() -> Bytes {
  stc_box(
    b"avcC", b"\x01\x42\xC0\x0A\xFF\xE1\x00\x12\x67\x64\xC0\x0A\xAC\xB4\x21\x34\x20\x00\x00\x00\x20\x00\x00\x02\x90\x80\x01\x00\x05\x68\xEB\xEC\xB2\x2C",
  )
}

///|
/// 单视频轨 MP4：条目类型 typ、子盒 children
fn msc_file(typ : Bytes, children : Bytes) -> Bytes {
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
    stc_b32(30000) +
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
    stc_b32(30000) +
    stc_b32(1000) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"vide" + stc_zeros(12) + b"\x00",
  )
  let entry = stc_box(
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
    stc_b16(65535) +
    children,
  )
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + entry)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(241))
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
  let stbl = stc_box(
    b"stbl",
    stsd + stsc + stc_stts([(1, 3000), (240, 1001)]) + stsz + stco,
  )
  let minf = stc_box(
    b"minf",
    stc_box(b"vmhd", stc_zeros(4) + stc_zeros(8)) +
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
async fn msc_emit(name : String, f : Bytes) -> Unit {
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  println("SCN \{name}")
  println("TEXT<<<")
  println(text_report("scan.mp4", r))
  println(">>>TEXT")
  println("JSON<<<")
  println(r.to_json_string(indent=0))
  println(">>>JSON")
}

///|
async test "mp4_avc_scan1 文本 / JSON 整件导出（扫描 S1 avc1+avcC / S2 avc3+avcC / S3 avc1+avcC+fiel；AAC A1 48000/2 / A2 44100/1）供 B 对照" {
  msc_emit("S1_avc1_avcC", msc_file(b"avc1", msc_avcc()))
  msc_emit("S2_avc3_avcC", msc_file(b"avc3", msc_avcc()))
  msc_emit(
    "S3_avc1_avcC_fiel",
    msc_file(b"avc1", msc_avcc() + stc_box(b"fiel", b"\x01\x00")),
  )
  msc_emit("A1_aac_48000_2", mac_file(b"\x11\x90"))
  msc_emit("A2_aac_44100_1", mac_file(b"\x12\x08"))
  assert_true(true)
}

///|
async test "mp4_avc_scan1 CLI 文本：avc1 + avcC（frame-only SPS）→ 视频轨段出「扫描：逐行」、JSON \"interlaced\":false；avc3 不出扫描行、JSON null；avc1 + fiel（field_count 2）出「扫描：隔行」、JSON true；采样计时行等其它行不受影响" {
  let f = msc_file(b"avc1", msc_avcc())
  let r = @moodiainfo.probe(@moodiainfo.memory_reader(f))
  let t = text_report("scan.mp4", r)
  let (s, e) = mac_block(t, "视频轨 #")
  assert_true(s >= 0, msg=t)
  assert_true(mac_has(t, s, e, "扫描：逐行"), msg="应出逐行：\{t}")
  assert_false(mac_has(t, s, e, "扫描：隔行"), msg=t)
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"interlaced\":false"), msg=j)
  // avc3 允许带内变化：不借 avcC，也不猜
  let bad = msc_file(b"avc3", msc_avcc())
  let rb = @moodiainfo.probe(@moodiainfo.memory_reader(bad))
  let tb = text_report("scan.mp4", rb)
  let (sb, eb) = mac_block(tb, "视频轨 #")
  assert_true(sb >= 0, msg=tb)
  assert_false(mac_has(tb, sb, eb, "扫描："), msg=tb)
  assert_true(
    rb.to_json_string(indent=0).contains("\"interlaced\":null"),
    msg=rb.to_json_string(indent=0),
  )
  // 视觉条目里的 fiel 是容器自己的场声明，优先于 SPS：field_count 2 → 隔行
  let with_fiel = msc_file(b"avc1", msc_avcc() + stc_box(b"fiel", b"\x02\x0B"))
  let rf = @moodiainfo.probe(@moodiainfo.memory_reader(with_fiel))
  let tf = text_report("scan.mp4", rf)
  let (sf, ef) = mac_block(tf, "视频轨 #")
  assert_true(mac_has(tf, sf, ef, "扫描：隔行"), msg=tf)
  assert_true(
    rf.to_json_string(indent=0).contains("\"interlaced\":true"),
    msg=rf.to_json_string(indent=0),
  )
}
