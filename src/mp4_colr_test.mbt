///|
// MP4/MOV VisualSampleEntry colr → ColorInfo（#27 二 colr1）黑盒：只认 stsd 首个视觉条目、78 字节头之后的子盒区里的
// colr（nclc 18 字节 / nclx 19 字节），H.273 整数原值保留、范围区分有限 / 全 / 未写；ICC / 未知类型跳过；损坏 / 截断 /
// 重复冲突 / 无效条目 / 非视频轨 / 多条目都不串读；宽高只从首条目自己的盒长内读。
// 助手 box / be16 / be32 / zeros / ftyp / mvhd / tkhd / mdhd / hdlr / trak_stbl / probe_bytes 在 trex_bitrate_test.mbt，st2_stbl 在 mp4_stts_bounds_test.mbt。

///|
/// 视觉条目 78 字节头：width@+32 / height@+34（即体内 +24/+26），其余 0
fn c1_head(width : Int32, height : Int32) -> Bytes {
  zeros(24) + be16(width) + be16(height) + zeros(50)
}

///|
fn c1_nclc(p : Int32, t : Int32, m : Int32) -> Bytes {
  box("colr", b"nclc" + be16(p) + be16(t) + be16(m))
}

///|
/// nclx：三整数 + 1 字节（bit7 full_range_flag，低 7 位保留）
fn c1_nclx(p : Int32, t : Int32, m : Int32, fr : Int32) -> Bytes {
  box(
    "colr",
    b"nclx" + be16(p) + be16(t) + be16(m) + Bytes::from_array([fr.to_byte()]),
  )
}

///|
/// 视觉条目（给定类型、头、子盒）
fn c1_entry(typ : String, head : Bytes, children : Bytes) -> Bytes {
  box(typ, head + children)
}

///|
fn c1_file(stsd_entries : Bytes, handler~ : String = "vide") -> Bytes {
  let stsd = box("stsd", zeros(4) + be32(1) + stsd_entries)
  let stbl = box(
    "stbl",
    stsd + st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(1000, 1000) + trak_stbl(1, handler, 1000, 1000, box("minf", stbl)),
  )
}

///|
fn c1_color(report : @moodiainfo.Report) -> @moodiainfo.ColorInfo? raise {
  match report.tracks[0] {
    Video(v) => v.color
    _ => fail("应视频轨")
  }
}

///|
fn c1_wh(report : @moodiainfo.Report) -> (Int32, Int32) raise {
  match report.tracks[0] {
    Video(v) => (v.width, v.height)
    _ => fail("应视频轨")
  }
}

///|
async test "colr nclc / nclx：H.273 整数原值保留、范围区分未写 / 有限 / 全范围；JSON 同核；其它字段（宽高 / 帧率 / 时长）不受影响" {
  assert_eq(c1_nclc(1, 1, 1).length(), 18)
  assert_eq(c1_nclx(9, 16, 9, 0x80).length(), 19)
  // nclc：BT.709 三整数 1/1/1，范围未写
  let r1 = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(1920, 1080), c1_nclc(1, 1, 1))),
  )
  assert_eq(
    c1_color(r1),
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: None,
    }),
  )
  assert_eq(c1_wh(r1), (1920, 1080))
  assert_eq(stts_vrate(r1, 0), Some({ num: 10, den: 1, }))
  let j1 = r1.to_json_string(indent=0)
  assert_true(
    j1.contains(
      "\"color\":{\"primaries\":1,\"transfer\":1,\"matrix\":1,\"full_range\":null}",
    ),
  )
  // nclx 0x80：BT.2020 9/16/9 + 全范围；0x00：有限范围
  let r2 = probe_bytes(
    c1_file(c1_entry("hvc1", c1_head(3840, 2160), c1_nclx(9, 16, 9, 0x80))),
  )
  assert_eq(
    c1_color(r2),
    Some({
      primaries: Some(9),
      transfer: Some(16),
      matrix: Some(9),
      full_range: Some(true),
    }),
  )
  assert_eq(c1_wh(r2), (3840, 2160))
  let r3 = probe_bytes(
    c1_file(c1_entry("hvc1", c1_head(1280, 720), c1_nclx(1, 1, 1, 0x00))),
  )
  assert_eq(
    c1_color(r3),
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: Some(false),
    }),
  )
  // 保留位非 0 但 bit7 = 0 → 仍按有限（保留位不核不采信）
  let r4 = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(640, 480), c1_nclx(1, 1, 1, 0x7F))),
  )
  assert_eq(c1_color(r4).unwrap().full_range, Some(false))
  // 0 = 未知的原值照给（不猜名字）
  let r5 = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(640, 480), c1_nclc(0, 0, 0))),
  )
  assert_eq(
    c1_color(r5),
    Some({
      primaries: Some(0),
      transfer: Some(0),
      matrix: Some(0),
      full_range: None,
    }),
  )
}

///|
async test "colr 位置：条目有扩展尺寸（esize 含 colr）、colr 在 pasp 之后、largesize 条目（size 字段 1 + 64 位）→ 都读到；子盒入口 = 条目 + 86" {
  let pasp = box("pasp", be32(1) + be32(1))
  let r1 = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(1920, 1080), pasp + c1_nclc(1, 1, 1))),
  )
  assert_eq(c1_color(r1).unwrap().primaries, Some(1))
  // largesize 条目：size 字段 1 + "avc1" + 64 位长度（16 + 78 + 18 = 112）
  let body = c1_head(1920, 1080) + c1_nclc(2, 2, 2)
  let big = be32(1) + b"avc1" + b"\x00\x00\x00\x00\x00\x00\x00\x70" + body
  assert_eq(big.length(), 112)
  let r2 = probe_bytes(c1_file(big))
  assert_eq(
    c1_color(r2),
    Some({
      primaries: Some(2),
      transfer: Some(2),
      matrix: Some(2),
      full_range: None,
    }),
  )
  assert_eq(c1_wh(r2), (1920, 1080))
}

///|
async test "colr 损坏 / 截断：nclc 长度 19、nclx 长度 18、colr 声明越过条目尾、colr 越过 stsd 尾、条目尺寸非法（0 / 小于头）、条目只有 78 头 → 颜色 None，轨仍在" {
  let mk = fn(children : Bytes) -> Bytes {
    c1_file(c1_entry("avc1", c1_head(1920, 1080), children))
  }
  // nclc 长度 19 / nclx 长度 18 → 损坏
  assert_eq(
    c1_color(
      probe_bytes(
        mk(box("colr", b"nclc" + be16(1) + be16(1) + be16(1) + b"\x00")),
      ),
    ),
    None,
  )
  assert_eq(
    c1_color(
      probe_bytes(mk(box("colr", b"nclx" + be16(1) + be16(1) + be16(1)))),
    ),
    None,
  )
  // colr 声明 26 字节但条目只给 18：子盒尺寸越过条目尾 → 走停
  let cut = be32(26) + b"colr" + b"nclc" + be16(1) + be16(1) + be16(1)
  assert_eq(cut.length(), 18)
  assert_eq(c1_color(probe_bytes(mk(cut))), None)
  // 条目声明越过 stsd 尾：stsd 只包到条目的 86 + 18，而条目声明 +100 → 整个条目不认（宽高也不读）
  let over_entry = be32(86 + 18 + 100) +
    b"avc1" +
    c1_head(1920, 1080) +
    c1_nclc(1, 1, 1)
  let stsd_over = box("stsd", zeros(4) + be32(1) + over_entry)
  let minf_over = box(
    "minf",
    box(
      "stbl",
      stsd_over +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
  let r_over = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf_over),
      ),
    ),
  )
  assert_eq(r_over.tracks.length(), 1)
  assert_eq(c1_color(r_over), None)
  assert_eq(c1_wh(r_over), (0, 0))
  // 条目尺寸 0 / 小于头 → 不读任何字段
  let zero = be32(0) + b"avc1" + c1_head(1920, 1080) + c1_nclc(1, 1, 1)
  let stsd_zero = box("stsd", zeros(4) + be32(1) + zero)
  let minf_zero = box(
    "minf",
    box(
      "stbl",
      stsd_zero +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
  let r_zero = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf_zero),
      ),
    ),
  )
  assert_eq(c1_color(r_zero), None)
  assert_eq(c1_wh(r_zero), (0, 0))
  let tiny = be32(4) + b"avc1" + c1_head(1920, 1080) + c1_nclc(1, 1, 1)
  let stsd_tiny = box("stsd", zeros(4) + be32(1) + tiny)
  let minf_tiny = box(
    "minf",
    box(
      "stbl",
      stsd_tiny +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
  let r_tiny = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf_tiny),
      ),
    ),
  )
  assert_eq(c1_color(r_tiny), None)
  // 条目只有 78 头（86）：没有子盒区
  assert_eq(c1_color(probe_bytes(mk(b""))), None)
}

///|
async test "colr 重复：两个完全相同 → 用；不同（nclc 1/1/1 与 nclx 1/1/1 全范围、或 nclc 9/9/9）→ 颜色 None（两顺序）；ICC prof / 未知类型 → None 且不影响之后的 colr" {
  let a = c1_nclc(1, 1, 1)
  let mk = fn(children : Bytes) -> Bytes {
    c1_file(c1_entry("avc1", c1_head(1920, 1080), children))
  }
  assert_eq(c1_color(probe_bytes(mk(a + a))).unwrap().primaries, Some(1))
  let b = c1_nclx(1, 1, 1, 0x80)
  let c = c1_nclc(9, 9, 9)
  assert_eq(c1_color(probe_bytes(mk(a + b))), None)
  assert_eq(c1_color(probe_bytes(mk(b + a))), None)
  assert_eq(c1_color(probe_bytes(mk(a + c))), None)
  assert_eq(c1_color(probe_bytes(mk(c + a))), None)
  // ICC（prof）与未知类型：跳过；后面的 nclc 照用
  let icc = box("colr", b"prof" + zeros(8))
  let unknown = box("colr", b"abcd" + zeros(4))
  assert_eq(c1_color(probe_bytes(mk(icc))), None)
  assert_eq(c1_color(probe_bytes(mk(unknown))), None)
  assert_eq(
    c1_color(probe_bytes(mk(icc + unknown + a))).unwrap().matrix,
    Some(1),
  )
}

///|
/// 自定 stsd（可 largesize 头 / 坏 ver/flags / 坏计数）的文件
fn c1_file_stsd(stsd : Bytes, handler~ : String = "vide") -> Bytes {
  let stbl = box(
    "stbl",
    stsd + st2_stsc() + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  ftyp() +
  box(
    "moov",
    mvhd(1000, 1000) +
    box(
      "trak",
      tkhd(1) +
      box("mdia", mdhd(1000, 1000) + hdlr(handler) + box("minf", stbl)),
    ),
  )
}

///|
/// largesize 头的盒：size 字段 1 + 类型 + 64 位长度（16 + 体）
fn c1_big_box(typ : Bytes, body : Bytes) -> Bytes {
  let n = (16 + body.length()).to_int64()
  be32(1) +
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
async test "#28 补核：父（stsd）/ 子（条目 / colr）各自普通 / largesize 与都 largesize → 颜色与宽高都读到；colr 在条目尾、colr 后接不同哨兵盒（pasp）、保留位 0xFF（仍全范围）→ 不串读" {
  let nclc = c1_nclc(1, 1, 1)
  let entry = c1_entry("avc1", c1_head(1920, 1080), nclc)
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  // 父 largesize、子普通
  let stsd_big = c1_big_box(b"stsd", zeros(4) + be32(1) + entry)
  let r1 = probe_bytes(c1_file_stsd(stsd_big))
  assert_eq(c1_color(r1), expect)
  assert_eq(c1_wh(r1), (1920, 1080))
  // 父普通、子 largesize（条目）
  let entry_big = c1_big_box(b"avc1", c1_head(1920, 1080) + nclc)
  let r2 = probe_bytes(
    c1_file_stsd(box("stsd", zeros(4) + be32(1) + entry_big)),
  )
  assert_eq(c1_color(r2), expect)
  assert_eq(c1_wh(r2), (1920, 1080))
  // 都 largesize（stsd + 条目 + colr 自己也 largesize：16 + 10）
  let colr_big = c1_big_box(b"colr", b"nclc" + be16(1) + be16(1) + be16(1))
  let entry_big2 = c1_big_box(b"avc1", c1_head(1920, 1080) + colr_big)
  let r3 = probe_bytes(
    c1_file_stsd(c1_big_box(b"stsd", zeros(4) + be32(1) + entry_big2)),
  )
  assert_eq(c1_color(r3), expect)
  assert_eq(c1_wh(r3), (1920, 1080))
  // 条目里 largesize colr 后再接 pasp 哨兵（普通头）：走到哨兵停、不把它当 colr
  let pasp = box("pasp", be32(1) + be32(1))
  let entry4 = c1_entry("avc1", c1_head(1920, 1080), colr_big + pasp)
  let r4 = probe_bytes(c1_file_stsd(box("stsd", zeros(4) + be32(1) + entry4)))
  assert_eq(c1_color(r4), expect)
  // 保留位 0xFF：bit7 = 1 → 全范围
  let r5 = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(1920, 1080), c1_nclx(1, 1, 1, 0xFF))),
  )
  assert_eq(c1_color(r5).unwrap().full_range, Some(true))
}

///|
async test "#28 补核：已知 colr 后跟非法 colr（nclc 长度 19）→ 颜色 None；stsd ver/flags 非 0、entry_count 0 → 不读（宽高 0、无颜色）；stsc 指向第 2 条描述 → 不借首条目颜色，指向第 1 条 → 用；只有一条目时 stsc 指 1 也用" {
  let a = c1_nclc(1, 1, 1)
  let bad = box("colr", b"nclc" + be16(1) + be16(1) + be16(1) + b"\x00")
  let mk = fn(children : Bytes) -> Bytes {
    c1_file(c1_entry("avc1", c1_head(1920, 1080), children))
  }
  assert_eq(c1_color(probe_bytes(mk(a + bad))), None)
  assert_eq(c1_color(probe_bytes(mk(bad + a))), None)
  // stsd ver/flags = 1 → 整张不认
  let stsd_vf = box(
    "stsd",
    be32(1) + be32(1) + c1_entry("avc1", c1_head(1920, 1080), a),
  )
  let rv = probe_bytes(c1_file_stsd(stsd_vf))
  assert_eq(rv.tracks.length(), 1)
  assert_eq(c1_color(rv), None)
  assert_eq(c1_wh(rv), (0, 0))
  // entry_count 0 → 不读
  let stsd_0 = box(
    "stsd",
    zeros(4) + be32(0) + c1_entry("avc1", c1_head(1920, 1080), a),
  )
  let r0 = probe_bytes(c1_file_stsd(stsd_0))
  assert_eq(c1_color(r0), None)
  assert_eq(c1_wh(r0), (0, 0))
  // 两条目：首条目有 colr、第二条目无；stsc 指向第 2 条 → 颜色 None、宽高仍是首条目的；指向第 1 条 → 用
  let two = box(
    "stsd",
    zeros(4) +
    be32(2) +
    c1_entry("avc1", c1_head(1920, 1080), a) +
    c1_entry("avc1", c1_head(1280, 720), b""),
  )
  let stbl_desc2 = box(
    "stbl",
    two +
    stsc_box([(1, 10, 2)]) +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let rd2 = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) +
        box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_desc2)),
      ),
    ),
  )
  assert_eq(c1_color(rd2), None)
  assert_eq(c1_wh(rd2), (1920, 1080))
  let stbl_desc1 = box(
    "stbl",
    two +
    stsc_box([(1, 10, 1)]) +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let rd1 = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) +
        box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_desc1)),
      ),
    ),
  )
  assert_eq(
    c1_color(rd1),
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: None,
    }),
  )
  // 只有一条目：stsc 指 1 → 用（st2_stsc 的描述索引就是 1）
  assert_eq(c1_color(probe_bytes(mk(a))).unwrap().primaries, Some(1))
}

///|
async test "colr 不串读：非视频轨（soun / mp4a 带 colr）→ None；多条目：首条目无 colr、第二条目有 → None；首条目有 → 用；首条目短（24 字节）后接完整视觉条目（宽 1920）→ 宽高不读（0，0）、颜色 None" {
  let mp4a = box("mp4a", zeros(28) + c1_nclc(1, 1, 1))
  let r_a = probe_bytes(c1_file(mp4a, handler="soun"))
  assert_eq(r_a.tracks.length(), 1)
  match r_a.tracks[0] {
    Audio(_) => assert_true(true)
    _ => fail("应音频轨")
  }
  assert_false(r_a.to_json_string(indent=0).contains("\"color\""))
  // 多条目：count 2
  let stsd2 = box(
    "stsd",
    zeros(4) +
    be32(2) +
    c1_entry("avc1", c1_head(1920, 1080), b"") +
    c1_entry("avc1", c1_head(1280, 720), c1_nclc(9, 16, 9)),
  )
  let minf2 = box(
    "minf",
    box(
      "stbl",
      stsd2 +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
  let r2 = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf2),
      ),
    ),
  )
  assert_eq(c1_color(r2), None)
  assert_eq(c1_wh(r2), (1920, 1080))
  let stsd3 = box(
    "stsd",
    zeros(4) +
    be32(2) +
    c1_entry("avc1", c1_head(1920, 1080), c1_nclc(1, 1, 1)) +
    c1_entry("avc1", c1_head(1280, 720), c1_nclc(9, 16, 9)),
  )
  let minf3 = box(
    "minf",
    box(
      "stbl",
      stsd3 +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
  let r3 = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf3),
      ),
    ),
  )
  assert_eq(
    c1_color(r3),
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: None,
    }),
  )
  // 首条目 24 字节（旧实现会把第二条目的字节当宽高）
  let short_first = box("avc1", zeros(16))
  let stsd4 = box(
    "stsd",
    zeros(4) +
    be32(2) +
    short_first +
    c1_entry("avc1", c1_head(1920, 1080), c1_nclc(9, 16, 9)),
  )
  let minf4 = box(
    "minf",
    box(
      "stbl",
      stsd4 +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
  let r4 = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf4),
      ),
    ),
  )
  assert_eq(c1_wh(r4), (0, 0))
  assert_eq(c1_color(r4), None)
  // 非视觉类型条目带 colr（如 text）→ 不找
  assert_eq(
    c1_color(
      probe_bytes(c1_file(box("text", c1_head(1, 1) + c1_nclc(1, 1, 1)))),
    ),
    None,
  )
}

///|
// ---------- #29 colr2 补核 ----------

///|
/// 自定 stbl 子盒顺序的文件（stsd 可放末尾、可省 stsc、可多条目；可带第二条轨）
fn c2_file_stbl(children : Bytes, extra_trak~ : Bytes = b"") -> Bytes {
  let stbl = box("stbl", children)
  let trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
  )
  ftyp() + box("moov", mvhd(1000, 1000) + trak + extra_trak)
}

///|
fn c2_be32(b : Bytes) -> Int32 {
  (b[0].to_int() << 24) +
  (b[1].to_int() << 16) +
  (b[2].to_int() << 8) +
  b[3].to_int()
}

///|
/// 把盒的 size 字段改成原值 + delta（声明越过实际字节）
fn c2_inflate(b : Bytes, delta : Int32) -> Bytes {
  let sz = c2_be32(b[0:4].to_owned()) + delta
  Bytes::from_array([
    ((sz >> 24) & 0xFF).to_byte(),
    ((sz >> 16) & 0xFF).to_byte(),
    ((sz >> 8) & 0xFF).to_byte(),
    (sz & 0xFF).to_byte(),
  ]) +
  b[4:].to_owned()
}

///|
/// 好的 avc1 条目（1920x1080 + nclc 1/1/1）
fn c2_good_entry() -> Bytes {
  c1_entry("avc1", c1_head(1920, 1080), c1_nclc(1, 1, 1))
}

///|
async test "#29 colr2：已知好 colr 后追加可辨的坏 colr——声明 26 实 18（越条目尾）、size 字段 4（小于盒头）、size 字段 1 但扩展头缺、体不足 4（10 字节 colr）、空体 colr（8 字节，后面紧跟 pasp 不借它的字节）——正逆序都 None；对照：好 colr 后跟合法 ICC / 未知类型 / pasp → 照给" {
  let a = c1_nclc(1, 1, 1)
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let mk = fn(children : Bytes) -> Bytes {
    c1_file(c1_entry("avc1", c1_head(1920, 1080), children))
  }
  // 声明 26、实 18（体 10 装得下但声明越过条目尾）
  let over = be32(26) + b"colr" + b"nclc" + be16(1) + be16(1) + be16(1)
  assert_eq(over.length(), 18)
  assert_eq(c1_color(probe_bytes(mk(a + over))), None)
  assert_eq(c1_color(probe_bytes(mk(over + a))), None)
  // size 字段 4：小于盒头
  let tiny = be32(4) + b"colr"
  assert_eq(c1_color(probe_bytes(mk(a + tiny))), None)
  assert_eq(c1_color(probe_bytes(mk(tiny + a))), None)
  // size 字段 1 但 64 位扩展头没给全（只 12 字节在条目里）
  let noext = be32(1) + b"colr" + zeros(4)
  assert_eq(c1_color(probe_bytes(mk(a + noext))), None)
  assert_eq(c1_color(probe_bytes(mk(noext + a))), None)
  // 体不足 4：10 字节 colr（体 2）
  let short_body = be32(10) + b"colr" + zeros(2)
  assert_eq(c1_color(probe_bytes(mk(a + short_body))), None)
  // 空体 colr（8 字节）后紧跟 pasp：类型字节不借 pasp 的，按损坏
  let empty = be32(8) + b"colr"
  let pasp = box("pasp", be32(1) + be32(1))
  assert_eq(c1_color(probe_bytes(mk(a + empty + pasp))), None)
  assert_eq(c1_color(probe_bytes(mk(empty + a))), None)
  // 对照：合法 ICC / 未知类型 / pasp 跟在好 colr 后 → 照给
  let icc = box("colr", b"prof" + zeros(8))
  let unknown = box("colr", b"cicp" + be32(1))
  assert_eq(c1_color(probe_bytes(mk(a + icc))), expect)
  assert_eq(c1_color(probe_bytes(mk(a + unknown))), expect)
  assert_eq(c1_color(probe_bytes(mk(a + pasp))), expect)
  // 对照：只改一处——好 colr 单独 → 照给（锁住上面的 None 不是夹具把整条目弄坏了）
  assert_eq(c1_color(probe_bytes(mk(a))), expect)
}

///|
async test "#29 colr2：stsd 计数 2 实仅一条 → 颜色 None、宽高照读（不连带清空正常事实）；计数高位（0x80000000）→ 整张不读；父尾截断（stsd 声明越过 stbl 尾 4 字节、首条目刚好完整）→ None；父盒刚好 → Some；重复 stsd 相同 → Some、互相矛盾（正逆序）→ None" {
  let entry = c2_good_entry()
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let stsd = fn(n : Int32, body : Bytes) -> Bytes {
    box("stsd", zeros(4) + be32(n) + body)
  }
  // 计数 2 实仅一条
  let r2 = probe_bytes(c1_file_stsd(stsd(2, entry)))
  assert_eq(c1_color(r2), None)
  assert_eq(c1_wh(r2), (1920, 1080))
  // 计数 1 实仅一条（对照）→ Some
  assert_eq(c1_color(probe_bytes(c1_file_stsd(stsd(1, entry)))), expect)
  // 计数高位
  let rh = probe_bytes(c1_file_stsd(stsd(0x80000000, entry)))
  assert_eq(c1_color(rh), None)
  assert_eq(c1_wh(rh), (0, 0))
  // 父尾截断：stsd 放 stbl 末尾、声明 +4、首条目刚好完整
  let stsd_over = c2_inflate(stsd(1, entry), 4)
  let others = st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco()
  let ro = probe_bytes(c2_file_stbl(others + stsd_over))
  assert_eq(c1_color(ro), None)
  assert_eq(c1_wh(ro), (1920, 1080))
  // 父盒刚好（对照，stsd 在末尾不越界）→ Some
  assert_eq(
    c1_color(probe_bytes(c2_file_stbl(others + stsd(1, entry)))),
    expect,
  )
  // 重复 stsd 相同 → Some；矛盾（第二条目 1280x720 + nclc 9/9/9）正逆序 → None
  let entry_b = c1_entry("avc1", c1_head(1280, 720), c1_nclc(9, 9, 9))
  let sd_a = stsd(1, entry)
  let sd_b = stsd(1, entry_b)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd_a + sd_a + others))), expect)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd_a + sd_b + others))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd_b + sd_a + others))), None)
  // 只改一处对照：单个 sd_a 放前面 → Some
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd_a + others))), expect)
}

///|
async test "#29 colr2：描述选择——单描述但 stsc 显式指 2 → None；映射从 1 切到 2 → None；坏映射（first_chunk 2）+ 单条目 → None（#30 改口：坏映射不借首值）；坏映射 + 两条目 → None；两张 stsc 首描述冲突（正逆序）→ None；对照：无 stsc 的单描述 → Some；两条目、stsc 全指 1 → Some；其它轨不受影响" {
  let entry = c2_good_entry()
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let sd1 = box("stsd", zeros(4) + be32(1) + entry)
  let entry2 = c1_entry("avc1", c1_head(1280, 720), b"")
  let sd2 = box("stsd", zeros(4) + be32(2) + entry + entry2)
  let rest = stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco()
  // 单描述、stsc 指向 2（条目不存在）
  assert_eq(
    c1_color(probe_bytes(c2_file_stbl(sd1 + stsc_box([(1, 10, 2)]) + rest))),
    None,
  )
  // 单描述、stsc 指向 1（对照）
  assert_eq(
    c1_color(probe_bytes(c2_file_stbl(sd1 + stsc_box([(1, 10, 1)]) + rest))),
    expect,
  )
  // 两条目、映射 1 → 2
  assert_eq(
    c1_color(
      probe_bytes(c2_file_stbl(sd2 + stsc_box([(1, 5, 1), (2, 5, 2)]) + rest)),
    ),
    None,
  )
  // 两条目、映射全指 1（对照）
  assert_eq(
    c1_color(
      probe_bytes(c2_file_stbl(sd2 + stsc_box([(1, 5, 1), (2, 5, 1)]) + rest)),
    ),
    expect,
  )
  // 坏映射（first_chunk 2）：单条目 → None（#30 改口：坏映射不借首值）；两条目 → None
  let broken = stsc_box([(2, 10, 1)])
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd1 + broken + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd2 + broken + rest))), None)
  // 两张 stsc 首描述冲突（正逆序）
  let m1 = stsc_box([(1, 10, 1)])
  let m2 = stsc_box([(1, 10, 2)])
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd2 + m1 + m2 + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd2 + m2 + m1 + rest))), None)
  // 相同两张 stsc（对照）
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd2 + m1 + m1 + rest))), expect)
  // 无 stsc 的单描述（对照）
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd1 + rest))), expect)
  // 无 stsc 的两条目 → None（映射不明）
  assert_eq(c1_color(probe_bytes(c2_file_stbl(sd2 + rest))), None)
  // 其它轨不受影响：轨 1 坏（stsc 指 2）、轨 2 好 → 轨 2 照给
  let stbl_bad = box("stbl", sd1 + stsc_box([(1, 10, 2)]) + rest)
  let trak_bad = box(
    "trak",
    tkhd(1) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_bad)),
  )
  let stbl_ok = box("stbl", sd1 + stsc_box([(1, 10, 1)]) + rest)
  let trak_ok = box(
    "trak",
    tkhd(2) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_ok)),
  )
  let two = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + trak_bad + trak_ok),
  )
  assert_eq(two.tracks.length(), 2)
  match two.tracks[1] {
    Video(v) => assert_eq(v.color, expect)
    _ => fail("应视频轨")
  }
}

///|
/// tmcd 轨 moov（与 st5_tmcd_moov 同形，stsd 自定）
fn c2_tmcd_moov(stsd : Bytes) -> Bytes {
  let stsz = st2_stsz_raw(0, 0, 1, be32(4))
  let stco = b"\x00\x00\x00\x14stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x28"
  let stbl = box("stbl", stsd + stsz + stco + st3_stsc_tmcd())
  let minf = box("minf", stbl)
  let mdia = box("mdia", st3_hdlr_tmcd() + minf)
  let trak = box("trak", st3_tkhd_tmcd() + mdia)
  box("moov", st3_mvhd_tc() + trak)
}

///|
/// tmcd 条目体（25 字节：保留 12 + 标志 4 @+12 + TimeScale 4 @+16 + FrameDuration 4 @+20 + 帧数 1）
fn c2_tmcd_body() -> Bytes {
  zeros(12) + be32(1) + be32(12800) + be32(512) + b"\x19"
}

///|
async test "#29 colr2：tmcd 条目头——普通头字段在体内 +12/+16/+20 照读（12800 / 512 / 起始帧 90000）；largesize 头（16 字节）同样读到；体不足 24 字节（声明 28）→ TimeScale / 帧时长 / 起始帧留空、不读下一条目；扩展头高位 ≥ 2^31 → 条目不认" {
  let prefix = bb_ftyp + bb_largesize_box(b"free", 0, 16)
  let mdat = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let entry_n = b"\x00\x00\x00\x21tmcd" + c2_tmcd_body()
  assert_eq(entry_n.length(), 33)
  // 对照：普通头条目与黑盒夹具 st3_stsd_tmcd 同长（保留区 4..8 的 data_reference_index 字节不同，字段不在此）
  let sd_n = box("stsd", zeros(4) + be32(1) + entry_n)
  assert_eq(sd_n.length(), st3_stsd_tmcd().length())
  // 普通 8 字节头
  let rn = probe_bytes(prefix + mdat + c2_tmcd_moov(st3_stsd_tmcd()))
  match rn.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
      assert_eq(t.start_frame, Some(90000))
    }
    _ => fail("应时间码轨")
  }
  // largesize 头（16 字节）：字段在体 +12/+16/+20
  let entry_big = c1_big_box(b"tmcd", c2_tmcd_body())
  assert_eq(entry_big.length(), 41)
  let sd_big = box("stsd", zeros(4) + be32(1) + entry_big)
  let rb = probe_bytes(prefix + mdat + c2_tmcd_moov(sd_big))
  match rb.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
      assert_eq(t.start_frame, Some(90000))
    }
    _ => fail("应时间码轨")
  }
  // 体不足 24：声明 8 + 20（标志 + TimeScale），FrameDuration 在声明外，后面紧跟一条目（它的头 4 字节会被当成 FrameDuration）→ 不读
  let entry_short = b"\x00\x00\x00\x1Ctmcd" + zeros(12) + be32(1) + be32(12800)
  assert_eq(entry_short.length(), 28)
  let second = b"\x00\x00\x00\x08free"
  let sd_short = box("stsd", zeros(4) + be32(2) + entry_short + second)
  let rs = probe_bytes(prefix + mdat + c2_tmcd_moov(sd_short))
  match rs.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, None)
      assert_eq(t.frame_duration, None)
      assert_eq(t.start_frame, None)
    }
    _ => fail("应时间码轨")
  }
  // 扩展头高位 ≥ 2^31：条目不认
  let entry_hi = be32(1) +
    b"tmcd" +
    b"\x80\x00\x00\x00" +
    be32(41) +
    c2_tmcd_body()
  let sd_hi = box("stsd", zeros(4) + be32(1) + entry_hi)
  let rhi = probe_bytes(prefix + mdat + c2_tmcd_moov(sd_hi))
  match rhi.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, None)
      assert_eq(t.start_frame, None)
    }
    _ => fail("应时间码轨")
  }
}

///|
async test "#29 colr2：公开 probe 限读 / 短读 / I/O 错误——读全 → 颜色照给、读量有界；短读（moov 只看到一部分）→ 不崩、轨可能为空、颜色 None；短读到大部分 → 颜色若给必是原值（不伪造）；I/O 错误原样抛出" {
  let data = c1_file(c2_good_entry())
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  // 读全
  let vr0 = vr_short(data, 0)
  let r0 = @moodiainfo.probe(vr0)
  assert_eq(r0.file_size, data.length().to_int64())
  assert_eq(r0.container.label(), "MP4")
  assert_eq(r0.tracks.length(), 1)
  match r0.tracks[0] {
    Video(v) => assert_eq(v.color, expect)
    Audio(_) => fail("读全却是音频轨")
    Timecode(_) => fail("读全却是时间码轨")
    _ => fail("读全却是其它轨")
  }
  assert_true(vr0.bytes <= 67108864L)
  // 短读：每次最多 20 字节 → moov 体只看到前 20 字节，无轨（不崩）
  let vr1 = vr_short(data, 20)
  let r1 = @moodiainfo.probe(vr1)
  assert_eq(r1.file_size, data.length().to_int64())
  assert_eq(r1.tracks.length(), 0)
  // 短读：每次最多 200 字节 → 颜色若给必是原值（不伪造）；轨没凑齐就是 0 条
  let vr2 = vr_short(data, 200)
  let r2 = @moodiainfo.probe(vr2)
  assert_true(r2.tracks.length() <= 1)
  if r2.tracks.length() == 1 {
    match r2.tracks[0] {
      Video(v) =>
        match v.color {
          None => ()
          Some(c) => {
            assert_eq(c.primaries, Some(1))
            assert_eq(c.transfer, Some(1))
            assert_eq(c.matrix, Some(1))
          }
        }
      _ => ()
    }
  }
  // I/O 错误原样抛出
  let vr3 = vr_fail(data, 3)
  try @moodiainfo.probe(vr3) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
// ---------- #30 colr2 补核：stsc 映射与 stsd 坏表（真实两块 stco、10 样本、两条不同颜色描述） ----------

///|
/// 两条目的 stsd：首条目 nclc 1/1/1、第二条目 nclc 9/9/9（两条不同颜色描述）
fn c3_sd_two() -> Bytes {
  let e1 = c1_entry("avc1", c1_head(1920, 1080), c1_nclc(1, 1, 1))
  let e2 = c1_entry("avc1", c1_head(1280, 720), c1_nclc(9, 9, 9))
  box("stsd", zeros(4) + be32(2) + e1 + e2)
}

///|
/// 10 样本、两块（各 5）的 stbl 尾：stts(10×100) + stsz(10×1000) + 两块 stco（载荷在 mdat：@payload、@payload+5000）
fn c3_rest(payload_at : Int32) -> Bytes {
  stts_box(0, 0, [(10, 100)]) +
  stsz_box(10) +
  stco_box([payload_at, payload_at + 5000])
}

///|
/// 文件：ftyp + moov(stbl = stsd + stsc 们 + rest) + mdat(10 × 1000)；载荷起点 = 文件长 − 10008 + 8（先按 0 量长再重建）
fn c3_file(stsd : Bytes, stscs : Bytes) -> Bytes {
  let build = fn(payload_at : Int32) -> Bytes {
    let stbl = box("stbl", stsd + stscs + c3_rest(payload_at))
    let trak = box(
      "trak",
      tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
    )
    ftyp() + box("moov", mvhd(1000, 1000) + trak) + box("mdat", zeros(10000))
  }
  let probe = build(0)
  build(probe.length() - 10000)
}

///|
/// stsc 原始（自定 ver/flags；条目从 first_chunk 起各 12 字节；盒长 = 16 + 条目）
fn c3_stsc_raw(verflags : Int32, entries : Bytes) -> Bytes {
  be32(16 + entries.length()) +
  b"stsc" +
  be32(verflags) +
  be32(entries.length() / 12) +
  entries
}

///|
async test "#30 colr2：stsc 重复 / 坏映射——真实两块 stco、10 样本、两条不同颜色描述：A=[(1,5,1),(2,5,1)]、B=[(1,5,1),(2,5,2)]，公开入口 AB / BA / ABA / AA 只有 AA 给首项颜色；单映射首描述高位、后项无效（per 0 / 描述 0 / 块号不递增）、非零 flags、裁短（声明越过 stbl 尾）、首块不是 1、重复且后张非法、坏先好后——都 None；缺失（无 stsc）单描述 → Some、缺失两条目 → None；坏映射单描述 → None（不借首值）；码率与映射颜色分开（B 颜色 None 但码率照给 80000）" {
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let a = stsc_box([(1, 5, 1), (2, 5, 1)])
  let b = stsc_box([(1, 5, 1), (2, 5, 2)])
  let sd = c3_sd_two()
  // AB / BA / ABA → None；AA → 首项颜色 + 码率 80000
  assert_eq(c1_color(probe_bytes(c3_file(sd, a + b))), None)
  assert_eq(c1_color(probe_bytes(c3_file(sd, b + a))), None)
  assert_eq(c1_color(probe_bytes(c3_file(sd, a + b + a))), None)
  let raa = probe_bytes(c3_file(sd, a + a))
  assert_eq(c1_color(raa), expect)
  match raa.tracks[0] {
    Video(v) => assert_eq(v.bitrate, Some(80000L))
    _ => fail("应视频轨")
  }
  // B：颜色 None、码率照给（映射不混用颜色，码率索引不看描述索引）
  let rb = probe_bytes(c3_file(sd, b))
  assert_eq(c1_color(rb), None)
  match rb.tracks[0] {
    Video(v) => assert_eq(v.bitrate, Some(80000L))
    _ => fail("应视频轨")
  }
  // 单映射首描述高位（0x80000001）
  let hi_raw = c3_stsc_raw(0, be32(1) + be32(10) + b"\x80\x00\x00\x01")
  assert_eq(c1_color(probe_bytes(c3_file(sd, hi_raw))), None)
  // 后项无效：per 0 / 描述 0 / 块号不递增
  assert_eq(
    c1_color(probe_bytes(c3_file(sd, stsc_box([(1, 5, 1), (2, 0, 1)])))),
    None,
  )
  assert_eq(
    c1_color(probe_bytes(c3_file(sd, stsc_box([(1, 5, 1), (2, 5, 0)])))),
    None,
  )
  assert_eq(
    c1_color(probe_bytes(c3_file(sd, stsc_box([(1, 5, 1), (1, 5, 1)])))),
    None,
  )
  // 非零 flags
  let fl = c3_stsc_raw(
    0x00000001,
    be32(1) + be32(5) + be32(1) + be32(2) + be32(5) + be32(1),
  )
  assert_eq(c1_color(probe_bytes(c3_file(sd, fl))), None)
  // 裁短：声明比 stbl 尾长 8（放 stbl 末尾）
  let rest = c3_rest(0)
  let stsc_cut = c2_inflate(a, 8)
  let stbl_cut = box("stbl", sd + rest + stsc_cut)
  let trak_cut = box(
    "trak",
    tkhd(1) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_cut)),
  )
  assert_eq(
    c1_color(probe_bytes(ftyp() + box("moov", mvhd(1000, 1000) + trak_cut))),
    None,
  )
  // 首块不是 1
  assert_eq(c1_color(probe_bytes(c3_file(sd, stsc_box([(2, 10, 1)])))), None)
  // 重复且后张非法（count 0）；坏先好后
  let bad = be32(16) + b"stsc" + zeros(4) + be32(0)
  assert_eq(c1_color(probe_bytes(c3_file(sd, a + bad))), None)
  assert_eq(c1_color(probe_bytes(c3_file(sd, bad + a))), None)
  // 缺失（无 stsc）：单描述 → Some；两条目 → None
  let sd1 = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(1920, 1080), c1_nclc(1, 1, 1)),
  )
  assert_eq(c1_color(probe_bytes(c3_file(sd1, b""))), expect)
  assert_eq(c1_color(probe_bytes(c3_file(sd, b""))), None)
  // 坏映射单描述 → None（不借首值）
  assert_eq(c1_color(probe_bytes(c3_file(sd1, stsc_box([(2, 10, 1)])))), None)
  // 空 stsc（count 0、体恰 8）是真 fMP4 的合法形态，mp4vc1 起按「缺失」处理（单描述照借首条目）；
  // count 0 却带尾巴字节的仍是坏映射 → None
  assert_eq(c1_color(probe_bytes(c3_file(sd1, bad))), expect)
  assert_eq(
    c1_color(
      probe_bytes(
        c3_file(sd1, be32(17) + b"stsc" + zeros(4) + be32(0) + b"\x00"),
      ),
    ),
    None,
  )
}

///|
async test "#30 colr2：stsd 先好后坏——坏版本（ver 1）、数量 0、短体（声明 12）、反序（坏先好后）→ 颜色 None，不跳过坏表保留颜色；先好后同（对照）→ Some；坏表不清空宽高（好表在先）" {
  let entry = c2_good_entry()
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let good = box("stsd", zeros(4) + be32(1) + entry)
  let rest = st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco()
  let bad_ver = box("stsd", be32(0x01000000) + be32(1) + entry)
  let bad_cnt = box("stsd", zeros(4) + be32(0) + entry)
  let bad_short = be32(12) + b"stsd" + zeros(4)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(good + bad_ver + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(good + bad_cnt + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(good + bad_short + rest))), None)
  let rg = probe_bytes(c2_file_stbl(bad_ver + good + rest))
  assert_eq(c1_color(rg), None)
  assert_eq(c1_wh(rg), (1920, 1080))
  assert_eq(c1_color(probe_bytes(c2_file_stbl(good + good + rest))), expect)
}

///|
// ---------- #31 colr3：stsc 两张有界比较、走查非法头、stsd 条目尾、tmcd 映射 ----------

///|
/// 与 c3_file 同形，但 stsc 们之后可以紧跟一个哨兵盒（字节随 tail 变，核结果不依赖后面的字节）
fn c4_file(stsd : Bytes, stscs : Bytes, tail~ : Bytes = b"") -> Bytes {
  let build = fn(payload_at : Int32) -> Bytes {
    let stbl = box("stbl", stsd + stscs + tail + c3_rest(payload_at))
    let trak = box(
      "trak",
      tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
    )
    ftyp() + box("moov", mvhd(1000, 1000) + trak) + box("mdat", zeros(10000))
  }
  let probe = build(0)
  build(probe.length() - 10000)
}

///|
async test "#31 colr3：stsc 两张比较先用有界比较证同一张——A=[(1,5,1)]、B=[(1,5,1),(2,5,1)]（两块 stco、10 样本、两条不同颜色描述）：AAA / BBB → 首项颜色（BBB 码率 80000、AAA 样本合计 5≠10 码率 None）；AB / BA / ABA / ABB / BAB → None 且码率 None；stsc 之后紧跟的哨兵盒（free 12 字节 vs pasp 16 字节）不改变任何结果" {
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let a = stsc_box([(1, 5, 1)])
  let b = stsc_box([(1, 5, 1), (2, 5, 1)])
  let sd = c3_sd_two()
  let tail_free = box("free", zeros(4))
  let tail_pasp = box("pasp", be32(1) + be32(1))
  assert_eq(tail_free.length(), 12)
  assert_eq(tail_pasp.length(), 16)
  // A 的最后一条映射延伸到末块（规范口径）→ AAA 也是 10 样本、码率 80000
  let cases : Array[(Bytes, @moodiainfo.ColorInfo?, Int64?)] = [
    (a + a + a, expect, Some(80000L)),
    (b + b + b, expect, Some(80000L)),
    (a + b, None, None),
    (b + a, None, None),
    (a + b + a, None, None),
    (a + b + b, None, None),
    (b + a + b, None, None),
  ]
  for tail in [tail_free, tail_pasp] {
    for c in cases {
      let r = probe_bytes(c4_file(sd, c.0, tail~))
      assert_eq(c1_color(r), c.1)
      match r.tracks[0] {
        Video(v) => assert_eq(v.bitrate, c.2)
        _ => fail("应视频轨")
      }
    }
  }
}

///|
async test "#31 colr3：stbl 走查遇非法头——好 stsd 后跟可辨的非法头 stsd（声明 4 小于头 / 扩展头缺 / 高位置位）→ None；好 stsc 后跟同类非法头的 stsc → None（不当缺失）；对照：好 stsd 后跟非法头的 free → Some" {
  let entry = c2_good_entry()
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let good_sd = box("stsd", zeros(4) + be32(1) + entry)
  let rest = stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco()
  let good_sc = stsc_box([(1, 10, 1)])
  let tiny = fn(t : Bytes) -> Bytes { be32(4) + t }
  let noext = fn(t : Bytes) -> Bytes { be32(1) + t + zeros(4) }
  let hi = fn(t : Bytes) -> Bytes {
    be32(1) + t + b"\x80\x00\x00\x00" + be32(40)
  }
  for mk in [tiny, noext, hi] {
    let bad_sd = mk(b"stsd")
    assert_eq(
      c1_color(probe_bytes(c2_file_stbl(good_sd + bad_sd + good_sc + rest))),
      None,
    )
    assert_eq(
      c1_color(probe_bytes(c2_file_stbl(bad_sd + good_sd + good_sc + rest))),
      None,
    )
    let bad_sc = mk(b"stsc")
    assert_eq(
      c1_color(probe_bytes(c2_file_stbl(good_sd + good_sc + bad_sc + rest))),
      None,
    )
    assert_eq(
      c1_color(probe_bytes(c2_file_stbl(good_sd + bad_sc + good_sc + rest))),
      None,
    )
    // 对照：同样的非法头但类型是 free → 不是 stsd / stsc，颜色照给
    assert_eq(
      c1_color(
        probe_bytes(c2_file_stbl(good_sd + mk(b"free") + good_sc + rest)),
      ),
      expect,
    )
  }
}

///|
async test "#31 colr3：stsd 声明 1 条实际 2 条、条目后挂尾巴盒 / 尾巴字节 → None（先后两序都 None）；好 stsd 恰好 → Some；相邻轨不受影响（轨 1 坏、轨 2 好 → 轨 2 照给）" {
  let entry = c2_good_entry()
  let entry2 = c1_entry("avc1", c1_head(1280, 720), b"")
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let rest = st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco()
  let two = box("stsd", zeros(4) + be32(1) + entry + entry2)
  let tailbox = box("stsd", zeros(4) + be32(1) + entry + box("free", zeros(4)))
  let tailbytes = box("stsd", zeros(4) + be32(1) + entry + zeros(3))
  let good = box("stsd", zeros(4) + be32(1) + entry)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(two + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(tailbox + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(tailbytes + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(good + two + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(two + good + rest))), None)
  assert_eq(c1_color(probe_bytes(c2_file_stbl(good + rest))), expect)
  // 相邻轨
  let stbl_bad = box("stbl", two + rest)
  let trak_bad = box(
    "trak",
    tkhd(1) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_bad)),
  )
  let stbl_ok = box("stbl", good + rest)
  let trak_ok = box(
    "trak",
    tkhd(2) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_ok)),
  )
  let two_r = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + trak_bad + trak_ok),
  )
  assert_eq(two_r.tracks.length(), 2)
  match two_r.tracks[1] {
    Video(v) => assert_eq(v.color, expect)
    _ => fail("应视频轨")
  }
}

///|
/// tmcd 轨 moov（stsd 与 stsc 们自定；stsz 变长 1 条 4 字节、stco 指 40）
fn c4_tmcd_moov(stsd : Bytes, stscs : Bytes) -> Bytes {
  let stsz = st2_stsz_raw(0, 0, 1, be32(4))
  let stco = b"\x00\x00\x00\x14stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x28"
  let stbl = box("stbl", stsd + stsz + stco + stscs)
  let minf = box("minf", stbl)
  let mdia = box("mdia", st3_hdlr_tmcd() + minf)
  let trak = box("trak", st3_tkhd_tmcd() + mdia)
  box("moov", st3_mvhd_tc() + trak)
}

///|
async test "#31 colr3：tmcd 映射矛盾（stsc 两张不同）→ 起始帧 None；三张相同 → 90000；合法分片空映射（stbl 只有 stsd + 空 stts，moov 带 mvex/trex）单描述 → 颜色 Some；缺失单描述 → Some；音轨带 colr → None；码率回归" {
  let prefix = bb_ftyp + bb_largesize_box(b"free", 0, 16)
  let mdat = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let m1 = st3_stsc_tmcd()
  // 同样指向第 1 条描述、但多一条映射（第 2 块起）→ 两张不同 → 映射矛盾
  let m2 = stsc_box([(1, 1, 1), (2, 1, 1)])
  assert_eq(m1.length(), 28)
  assert_eq(m2.length(), 40)
  let ra = probe_bytes(prefix + mdat + c4_tmcd_moov(st3_stsd_tmcd(), m1 + m2))
  assert_eq(tc_start(ra.tracks), None)
  let ra2 = probe_bytes(prefix + mdat + c4_tmcd_moov(st3_stsd_tmcd(), m2 + m1))
  assert_eq(tc_start(ra2.tracks), None)
  // 对照：两张字节相同的表（m1 与 stsc_box([(1,1,1)]) 同为 28 字节同内容）→ 90000
  let m1b = stsc_box([(1, 1, 1)])
  assert_eq(m1b, m1)
  let rb = probe_bytes(
    prefix + mdat + c4_tmcd_moov(st3_stsd_tmcd(), m1 + m1b + m1),
  )
  assert_eq(tc_start(rb.tracks), Some(90000))
  // 合法分片空映射：单描述、无 stsc、空 stts、mvex/trex
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let sd1 = box("stsd", zeros(4) + be32(1) + c2_good_entry())
  let stbl_frag = box("stbl", sd1 + stts_box(0, 0, []))
  let trak_frag = box(
    "trak",
    tkhd(1) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_frag)),
  )
  let trex = box(
    "trex",
    zeros(4) + be32(1) + be32(1) + be32(0) + be32(0) + be32(0),
  )
  let rf = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + trak_frag + box("mvex", trex)),
  )
  assert_eq(rf.tracks.length(), 1)
  match rf.tracks[0] {
    Video(v) => assert_eq(v.color, expect)
    Audio(_) => fail("分片轨应是视频轨，却是音频")
    Timecode(_) => fail("分片轨应是视频轨，却是时间码")
    _ => fail("分片轨应是视频轨，却是其它")
  }
  // 缺失单描述（无 stsc）
  assert_eq(c1_color(probe_bytes(c3_file(sd1, b""))), expect)
  // 音轨带 colr → 音频轨没有颜色字段（JSON 无 color 键）
  let mp4a = box("mp4a", zeros(28) + c1_nclc(1, 1, 1))
  let r_audio = probe_bytes(c1_file(mp4a, handler="soun"))
  match r_audio.tracks[0] {
    Audio(_) =>
      assert_false(r_audio.to_json_string(indent=0).contains("\"color\":{"))
    _ => fail("应音频轨")
  }
  // 码率回归：B+B 颜色 Some + 码率 80000
  let sd = c3_sd_two()
  let rbb = probe_bytes(
    c3_file(
      sd,
      stsc_box([(1, 5, 1), (2, 5, 1)]) + stsc_box([(1, 5, 1), (2, 5, 1)]),
    ),
  )
  assert_eq(c1_color(rbb), expect)
  match rbb.tracks[0] {
    Video(v) => assert_eq(v.bitrate, Some(80000L))
    _ => fail("应视频轨")
  }
}
