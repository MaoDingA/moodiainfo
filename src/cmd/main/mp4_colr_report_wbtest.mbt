///|
// MP4 colr → ColorInfo 的文本报告与 JSON（#27 二 colr1）：nclc 三行代码、无「范围」行；nclx 多一行「范围」；ICC / 坏 colr / stsc 指第 2 条 → 无颜色行。
// 助手 stc_box / stc_zeros / stc_b32 / stc_b16 / text_report 在 mp4_stts_report_wbtest.mbt。

///|
fn stc_b16v(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ])
}

///|
/// 视觉条目 78 字节头（宽 @体内 +24、高 +26）
fn stc_vhead(w : Int64, h : Int64) -> Bytes {
  stc_zeros(24) + stc_b16v(w) + stc_b16v(h) + stc_zeros(50)
}

///|
fn stc_colr(
  ctype : Bytes,
  p : Int64,
  t : Int64,
  m : Int64,
  extra~ : Bytes = b"",
) -> Bytes {
  stc_box(b"colr", ctype + stc_b16v(p) + stc_b16v(t) + stc_b16v(m) + extra)
}

///|
/// 一条视频轨（stsd 首条目 = avc1 + 自定子盒；stsc 描述索引 desc）+ mdat
fn stc_colr_file(
  children : Bytes,
  desc~ : Int64 = 1,
  entries~ : Int64 = 1,
) -> Bytes {
  let entry = stc_box(b"avc1", stc_vhead(1920, 1080) + children)
  // 第二条目只在 entries=2 时放：声明 1 条实际 2 条是损坏的 stsd（colr3 起颜色不报）
  let second = if entries == 2 {
    stc_box(b"avc1", stc_vhead(1280, 720))
  } else {
    b""
  }
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(entries) + entry + second)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(50) + stc_b32(desc),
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
      stc_b16(0x55C4) +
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
  stc_box(b"moov", mvhd + stc_box(b"trak", tkhd + mdia))
}

///|
async test "MP4 colr 文本报告与 JSON（colr1）：nclc → 「原色代码：1」「传递特性代码：1」「矩阵系数代码：1」且无「范围」行，JSON color 四键；nclx 0x80 → 加「范围：全范围」；ICC / 坏 colr / stsc 指第 2 条 → 无颜色行、JSON color null" {
  let r1 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_colr_file(stc_colr(b"nclc", 1, 1, 1), entries=1),
    ),
  )
  let t1 = text_report("c1.mp4", r1)
  assert_true(t1.contains("原色代码：1"))
  assert_true(t1.contains("传递特性代码：1"))
  assert_true(t1.contains("矩阵系数代码：1"))
  assert_false(t1.contains("范围："))
  match r1.tracks[0] {
    Video(v) => {
      assert_eq(v.width, 1920)
      assert_eq(v.height, 1080)
      assert_eq(
        v.color,
        Some({
          primaries: Some(1),
          transfer: Some(1),
          matrix: Some(1),
          full_range: None,
        }),
      )
    }
    _ => fail("应视频轨")
  }
  assert_true(
    r1
    .to_json_string(indent=0)
    .contains(
      "\"color\":{\"primaries\":1,\"transfer\":1,\"matrix\":1,\"full_range\":null}",
    ),
  )
  // nclx 全范围
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_colr_file(stc_colr(b"nclx", 9, 16, 9, extra=b"\x80"), entries=1),
    ),
  )
  let t2 = text_report("c2.mp4", r2)
  assert_true(t2.contains("原色代码：9"))
  assert_true(t2.contains("范围：全范围"))
  assert_true(r2.to_json_string(indent=0).contains("\"full_range\":true"))
  // ICC：无颜色行
  let r3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_colr_file(stc_colr(b"prof", 0, 0, 0, extra=stc_zeros(8)), entries=1),
    ),
  )
  assert_false(text_report("c3.mp4", r3).contains("原色代码"))
  assert_true(r3.to_json_string(indent=0).contains("\"color\":null"))
  // 坏 colr（nclc 多 1 字节）
  let r4 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_colr_file(stc_colr(b"nclc", 1, 1, 1, extra=b"\x00"), entries=1),
    ),
  )
  assert_true(r4.to_json_string(indent=0).contains("\"color\":null"))
  // 两条目、stsc 指第 2 条：不借首条目颜色；指第 1 条：用
  let r5 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_colr_file(stc_colr(b"nclc", 1, 1, 1), desc=2, entries=2),
    ),
  )
  assert_true(r5.to_json_string(indent=0).contains("\"color\":null"))
  let r6 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_colr_file(stc_colr(b"nclc", 1, 1, 1), desc=1, entries=2),
    ),
  )
  assert_true(
    r6.to_json_string(indent=0).contains("\"color\":{\"primaries\":1"),
  )
}

///|
/// largesize 头的盒（#29 colr2 CLI：tmcd 条目扩展头）：size 字段 1 + 类型 + 64 位长度（16 + 体）
fn stc_big_box(typ : Bytes, body : Bytes) -> Bytes {
  let n = (16 + body.length()).to_int64()
  stc_b32(1) +
  typ +
  Bytes::from_array([
    ((n >> 56) & 0xFFL).to_int().to_byte(),
    ((n >> 48) & 0xFFL).to_int().to_byte(),
    ((n >> 40) & 0xFFL).to_int().to_byte(),
    ((n >> 32) & 0xFFL).to_int().to_byte(),
    ((n >> 24) & 0xFFL).to_int().to_byte(),
    ((n >> 16) & 0xFFL).to_int().to_byte(),
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ]) +
  body
}

///|
/// tmcd 轨文件（自定 stsd；其余与 mp4_stts_report_wbtest.mbt 的 stc_tmcd_file 同字节：33 字节条目、变长 stsz 1 条 4 字节、
/// stco 指 40、stsc(1,1,1)；ftyp 16 + largesize free 16 + mdat 16（载荷 90000 @40）+ moov）
fn stc_tmcd_file_stsd(stsd : Bytes) -> Bytes {
  let stsz = stc_box(
    b"stsz",
    stc_zeros(4) + stc_b32(0) + stc_b32(1) + stc_b32(4),
  )
  let stco = b"\x00\x00\x00\x14stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x28"
  let stsc = b"\x00\x00\x00\x1Cstsc" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01"
  let stbl = stc_box(b"stbl", stsd + stsz + stco + stsc)
  let mdia = stc_box(
    b"mdia",
    b"\x00\x00\x00\x14hdlr" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"tmcd" +
    stc_box(b"minf", stbl),
  )
  let tkhd = stc_box(b"tkhd", stc_zeros(12) + stc_b32(3) + stc_zeros(16))
  let mvhd = stc_box(b"mvhd", stc_zeros(12) + stc_b32(44100) + stc_b32(88200))
  let free = stc_b32(1) + b"free" + b"\x00\x00\x00\x00\x00\x00\x00\x10"
  let mdat = b"\x00\x00\x00\x10mdat" + b"\x00\x01\x5F\x90" + b"\x00\x00\x30\x39"
  b"\x00\x00\x00\x10ftyp" +
  b"isom" +
  stc_zeros(4) +
  free +
  mdat +
  stc_box(b"moov", mvhd + stc_box(b"trak", tkhd + mdia))
}

///|
async test "MP4 颜色与时间码文本 / JSON（#29 colr2）：好 colr 后跟可辨坏 colr（声明 26 实 18）→ 无「原色代码」行、JSON color null；好 colr 单独 → 照给；tmcd 条目 largesize 头 → 「起始帧号：90000」照在、TimeScale 12800" {
  let good = stc_colr(b"nclc", 1, 1, 1)
  // 声明 26 实 18：体 10 装得下，但声明越过条目尾 → 坏 colr
  let bad = stc_b32(26) +
    b"colr" +
    b"nclc" +
    stc_b16v(1) +
    stc_b16v(1) +
    stc_b16v(1)
  assert_eq(bad.length(), 18)
  let ra = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_colr_file(good + bad, entries=1)),
  )
  assert_false(text_report("c9.mp4", ra).contains("原色代码"))
  assert_true(ra.to_json_string(indent=0).contains("\"color\":null"))
  let rb = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_colr_file(good, entries=1)),
  )
  assert_true(text_report("c10.mp4", rb).contains("原色代码：1"))
  // tmcd 条目 largesize 头（stc_tmcd_file 在 mp4_stts_report_wbtest.mbt）：字段按体内偏移读到
  let tmcd_entry = stc_big_box(
    b"tmcd",
    stc_zeros(12) + stc_b32(1) + stc_b32(12800) + stc_b32(512) + b"\x19",
  )
  assert_eq(tmcd_entry.length(), 41)
  // 对照：同一 moov 换普通 33 字节头 → 90000（证明布局可用；首版把 stsd 传进了 stc_tmcd_file 的偏移表参数，没有 stco → None，断言抓出）
  let tmcd_norm = b"\x00\x00\x00\x21tmcd" +
    stc_zeros(12) +
    stc_b32(1) +
    stc_b32(12800) +
    stc_b32(512) +
    b"\x19"
  assert_eq(tmcd_norm.length(), 33)
  let rn = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_tmcd_file_stsd(
        stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + tmcd_norm),
      ),
    ),
  )
  match rn.tracks[0] {
    Timecode(t) => assert_eq(t.start_frame, Some(90000))
    _ => fail("对照应是时间码轨")
  }
  let rt = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_tmcd_file_stsd(
        stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + tmcd_entry),
      ),
    ),
  )
  match rt.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
      assert_eq(t.start_frame, Some(90000))
    }
    Video(_) => fail("视频轨（handler 不是 tmcd）")
    _ => fail("应时间码轨")
  }
  let tt = text_report("t9.mov", rt)
  assert_true(tt.contains("起始帧号：90000"))
}
