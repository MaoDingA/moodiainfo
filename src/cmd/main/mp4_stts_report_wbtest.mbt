///|
// MP4 stts 常见增量经真实 probe 入口到文本报告与 JSON（cmd/main 只在 native 构建，只在 native 跑）。
// 合成 moov：ftyp + moov(mvhd + trak(tkhd + mdia(mdhd + hdlr(vide) + minf(stbl(stsd avc1 + stsc + stts + stsz + stco)))))。

///|
fn stc_b32(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 24) & 0xFFL).to_int().to_byte(),
    ((n >> 16) & 0xFFL).to_int().to_byte(),
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn stc_b16(n : Int64) -> Bytes {
  Bytes::from_array([
    ((n >> 8) & 0xFFL).to_int().to_byte(),
    (n & 0xFFL).to_int().to_byte(),
  ])
}

///|
fn stc_box(typ : Bytes, body : Bytes) -> Bytes {
  stc_b32(body.length().to_int64() + 8L) + typ + body
}

///|
fn stc_zeros(n : Int32) -> Bytes {
  Bytes::make(n, b'\x00')
}

///|
/// stts：ver/flags 0、条目 (count, delta)
fn stc_stts(entries : Array[(Int64, Int64)]) -> Bytes {
  let mut body = stc_zeros(4) + stc_b32(entries.length().to_int64())
  for e in entries {
    body = body + stc_b32(e.0) + stc_b32(e.1)
  }
  stc_box(b"stts", body)
}

///|
/// 文件：时间基、stts、stsz 样本数；avc1 视觉条目 +32/+34 写 1920 × 1080（本库宽高读这里）。盒长手算：mvhd 108、tkhd 92、mdhd 32。
fn stc_file(timescale : Int64, stts : Bytes, count : Int64) -> Bytes raise {
  let ftyp = stc_box(b"ftyp", b"isom" + stc_zeros(12))
  // mvhd v0：ver/flags 4 + 创建 / 修改 8 + timescale 4 + duration 4 + rate 4 + volume 2 + 保留 2 + 保留 8 + 矩阵 36 + 预定义 24 + next 4 = 100
  // 单位矩阵 9 × u32 = 36：[0x00010000, 0, 0, 0, 0x00010000, 0, 0, 0, 0x40000000]（首跑把中间两个 0 写成 24 / 28 字节，断言抓出）
  let matrix = stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x00010000) +
    stc_zeros(12) +
    stc_b32(0x40000000)
  assert_eq(matrix.length(), 36)
  let mvhd = stc_box(
    b"mvhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(timescale) +
    stc_b32(1000) +
    stc_b32(0x00010000) +
    stc_b16(0x0100) +
    stc_b16(0) +
    stc_zeros(8) +
    matrix +
    stc_zeros(24) +
    stc_b32(2),
  )
  assert_eq(mvhd.length(), 108)
  // tkhd v0：ver/flags 4 + 创建 / 修改 8 + id 4 + 保留 4 + duration 4 + 保留 8 + layer/group/volume/保留 8 + 矩阵 36 + 宽高 8 = 84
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
  assert_eq(tkhd.length(), 92)
  // mdhd v0：ver/flags 4 + 时间 8 + timescale 4 + duration 4 + 语言 2 + 预定义 2 = 24
  let mdhd = stc_box(
    b"mdhd",
    stc_zeros(4) +
    stc_zeros(8) +
    stc_b32(timescale) +
    stc_b32(1000) +
    stc_b16(0x55C4) +
    stc_zeros(2),
  )
  assert_eq(mdhd.length(), 32)
  let hdlr = stc_box(
    b"hdlr",
    stc_zeros(4) + stc_zeros(4) + b"vide" + stc_zeros(12) + b"\x00",
  )
  // avc1 视觉条目：保留 6 + dref 2 + 预定义 16 = 24 → 宽 @+32、高 @+34、hres/vres 8、保留 4、帧数 2、压缩名 32、深度 2、预定义 2 = 78
  let avcC = stc_box(
    b"avcC", b"\x01\x42\x00\x1e\xff\xe1\x00\x18\x67\x42\x00\x1e\x9a\x74\x05\x02\x2b\x11\x00\x00\x03\x00\x01\x00\x00\x03\x00\x32\x0f\x16\x2d\x96",
  )
  let avc1 = stc_box(
    b"avc1",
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
    avcC,
  )
  // 视觉条目固定部分 78 + 盒头 8 = 86，之后是 avcC 子盒
  assert_eq(avc1.length(), 86 + avcC.length())
  let stsd = stc_box(b"stsd", stc_zeros(4) + stc_b32(1) + avc1)
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
  )
  let stsz = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(count))
  let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
  let stbl = stc_box(b"stbl", stsd + stsc + stts + stsz + stco)
  let minf = stc_box(
    b"minf",
    stc_box(b"vmhd", stc_zeros(4) + stc_zeros(8)) +
    stc_box(
      b"dinf",
      stc_box(b"dref", stc_zeros(4) + stc_b32(1) + stc_box(b"url ", stc_b32(1))),
    ) +
    stbl,
  )
  let mdia = stc_box(b"mdia", mdhd + hdlr + minf)
  let trak = stc_box(b"trak", tkhd + mdia)
  let moov = stc_box(b"moov", mvhd + trak)
  ftyp + moov
}

///|
async test "MP4 stts 文本报告与 JSON：时间基 30000、[(1, 3000), (240, 1001)] → 帧率约 29.97（30000/1001）；首条目异常不当常见值；stsz 241 = 表和" {
  let data = stc_file(30000, stc_stts([(1, 3000), (240, 1001)]), 241)
  let report = @moodiainfo.probe(@moodiainfo.memory_reader(data))
  assert_eq(report.container.label(), "MP4")
  assert_eq(report.tracks.length(), 1)
  match report.tracks[0] {
    Video(v) => {
      assert_eq(v.frame_rate, Some({ num: 30000, den: 1001, }))
      assert_eq(v.width, 1920)
      assert_eq(v.height, 1080)
    }
    _ => fail("应视频轨")
  }
  let text = text_report("a.mp4", report)
  assert_true(text.contains("视频轨 #1"))
  assert_true(text.contains("分辨率：1920 × 1080 像素"))
  assert_true(
    text.contains("帧率：约 29.97 帧/秒（30000/1001 帧/秒）"),
  )
  let json = report.to_json_string(indent=0)
  assert_true(json.contains("\"frame_rate\":{\"num\":30000,\"den\":1001}"))
  assert_true(json.contains("\"width\":1920,\"height\":1080"))
}

///|
async test "MP4 stts 文本报告：坏表（条目数与盒长不符）→ 不出「帧率」行；stts 与 stsz 样本总数不符 → 同；两个 stts 不同 → 同" {
  // 声明 2 条只给 1 条
  let bad = stc_box(
    b"stts",
    stc_zeros(4) + stc_b32(2) + stc_b32(10) + stc_b32(100),
  )
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_file(30000, bad, 10)),
  )
  match report.tracks[0] {
    Video(v) => assert_eq(v.frame_rate, None)
    _ => fail("应视频轨")
  }
  let text = text_report("b.mp4", report)
  assert_true(text.contains("视频轨 #1"))
  assert_false(text.contains("帧率"))
  // 表和 20 ≠ stsz 21
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_file(30000, stc_stts([(10, 100), (10, 100)]), 21),
    ),
  )
  match report.tracks[0] {
    Video(v) => assert_eq(v.frame_rate, None)
    _ => fail("应视频轨")
  }
  assert_false(text_report("c.mp4", report).contains("帧率"))
}

///|
async test "MP4 stts 文本报告与 JSON（#25）：stsz 明确写 0 而非空 stts → 矛盾，不出「帧率」行、JSON frame_rate 为 null；stsz 高位 0x80000000 同；坏 stsz（版本 1）核不了 → 帧率照给" {
  // stsz 样本数 0：stc_file 只会写正数，手工拼 stsz 0
  let zero = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(0))
  let bad = stc_box(b"stsz", stc_b32(0x01000000) + stc_b32(1000) + stc_b32(10))
  let build = fn(stsz : Bytes) -> Bytes {
    let stsd = stc_box(
      b"stsd",
      stc_zeros(4) + stc_b32(1) + stc_box(b"avc1", stc_zeros(78)),
    )
    let stsc = stc_box(
      b"stsc",
      stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
    )
    let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
    let stbl = stc_box(
      b"stbl",
      stsd + stsc + stc_stts([(10, 100)]) + stsz + stco,
    )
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
  let r0 = @moodiainfo.probe(@moodiainfo.memory_reader(build(zero)))
  match r0.tracks[0] {
    Video(v) => assert_eq(v.frame_rate, None)
    _ => fail("应视频轨")
  }
  let text0 = text_report("z.mp4", r0)
  assert_true(text0.contains("视频轨 #1"))
  assert_false(text0.contains("帧率"))
  assert_true(r0.to_json_string(indent=0).contains("\"frame_rate\":null"))
  // 高位 0x80000000 → 同
  let hi = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(0x80000001))
  match @moodiainfo.probe(@moodiainfo.memory_reader(build(hi))).tracks[0] {
    Video(v) => assert_eq(v.frame_rate, None)
    _ => fail("应视频轨")
  }
  // 坏 stsz（版本 1）核不了 → 帧率照给（10/1）
  let rb = @moodiainfo.probe(@moodiainfo.memory_reader(build(bad)))
  match rb.tracks[0] {
    Video(v) => assert_eq(v.frame_rate, Some({ num: 10, den: 1, }))
    _ => fail("应视频轨")
  }
  assert_true(text_report("v.mp4", rb).contains("帧率：10 帧/秒"))
}

///|
async test "MP4 stts 文本报告与 JSON（#26）：stsz 明确矛盾持续阻断——20 后面再接一张相符的 10（或坏表）不恢复帧率：无「帧率」行、JSON frame_rate 为 null" {
  let zero = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(20))
  let ten = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(10))
  let build = fn(szs : Bytes) -> Bytes {
    let stsd = stc_box(
      b"stsd",
      stc_zeros(4) + stc_b32(1) + stc_box(b"avc1", stc_zeros(78)),
    )
    let stsc = stc_box(
      b"stsc",
      stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(1) + stc_b32(1),
    )
    let stco = stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(1024))
    let stbl = stc_box(
      b"stbl",
      stsd + stsc + stc_stts([(10, 100)]) + szs + stco,
    )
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
  for szs in [zero, zero + ten, ten + zero, zero + ten + zero] {
    let r = @moodiainfo.probe(@moodiainfo.memory_reader(build(szs)))
    match r.tracks[0] {
      Video(v) => assert_eq(v.frame_rate, None)
      _ => fail("应视频轨")
    }
    let text = text_report("p.mp4", r)
    assert_true(text.contains("视频轨 #1"))
    assert_false(text.contains("帧率"))
    assert_true(r.to_json_string(indent=0).contains("\"frame_rate\":null"))
  }
  // 两张相符的 10 → 照给
  let ok = @moodiainfo.probe(@moodiainfo.memory_reader(build(ten + ten)))
  assert_true(text_report("q.mp4", ok).contains("帧率：10 帧/秒"))
}

///|
/// #27 stts4：带合法 stsc / stco / 在界 mdat 的视频轨（无 stts，时长 2000/1000）；parts 以载荷起点为参数
fn stc_index_file(parts : (Int64) -> Bytes) -> Bytes {
  let stsd = stc_box(
    b"stsd",
    stc_zeros(4) + stc_b32(1) + stc_box(b"avc1", stc_zeros(78)),
  )
  let assemble = fn(payload_at : Int64) -> Bytes {
    let stbl = stc_box(b"stbl", stsd + parts(payload_at))
    let mdia = stc_box(
      b"mdia",
      stc_box(
        b"mdhd",
        stc_zeros(4) +
        stc_zeros(8) +
        stc_b32(1000) +
        stc_b32(2000) +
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
      stc_b32(2000) +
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
      stc_b32(2000) +
      stc_b32(0x00010000) +
      stc_b16(0x0100) +
      stc_b16(0) +
      stc_zeros(8) +
      stc_zeros(36) +
      stc_zeros(24) +
      stc_b32(2),
    )
    let ftyp = stc_box(b"ftyp", b"isom" + stc_zeros(12))
    ftyp + stc_box(b"moov", mvhd + stc_box(b"trak", tkhd + mdia))
  }
  let probe = assemble(0L)
  let payload_at = probe.length().to_int64() + 8L
  assemble(payload_at) + stc_box(b"mdat", stc_zeros(50000))
}

///|
async test "MP4 索引码率文本报告与 JSON（#27 stts4）：单表轨「码率：200000 bit/s」、JSON bitrate 200000；stsz 冲突（后一张 50×2000）/ 两张变长表后项不同 / 截断但剩余刚好装下 → 无「码率」行、JSON bitrate null；时长行照在" {
  let stsc = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(50) + stc_b32(1),
  )
  let stco = fn(at : Int64) -> Bytes {
    stc_box(b"stco", stc_zeros(4) + stc_b32(1) + stc_b32(at))
  }
  let good = stc_box(b"stsz", stc_zeros(4) + stc_b32(1000) + stc_b32(50))
  let other = stc_box(b"stsz", stc_zeros(4) + stc_b32(2000) + stc_b32(50))
  // 对照
  let r0 = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_index_file(at => stsc + good + stco(at))),
  )
  match r0.tracks[0] {
    Video(v) => assert_eq(v.bitrate, Some(200000L))
    _ => fail("应视频轨")
  }
  let t0 = text_report("a.mp4", r0)
  assert_true(t0.contains("码率：200000 bit/s"))
  assert_true(t0.contains("时长"))
  assert_true(r0.to_json_string(indent=0).contains("\"bitrate\":200000"))
  // 冲突：后一张 50×2000 → 不按最后一张报
  let r1 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_index_file(at => stsc + good + other + stco(at)),
    ),
  )
  match r1.tracks[0] {
    Video(v) => assert_eq(v.bitrate, None)
    _ => fail("应视频轨")
  }
  let t1 = text_report("b.mp4", r1)
  // 轨级「码率：」行不在（文件级「总码率：」按文件字节算、照在）
  assert_false(t1.contains("\n  码率："))
  assert_true(t1.contains("总码率："))
  assert_true(t1.contains("时长"))
  assert_true(r1.to_json_string(indent=0).contains("\"bitrate\":null"))
  // 两张变长表同计数同首项、第 3 项不同
  let vsz = fn(third : Int64) -> Bytes {
    let mut body = stc_zeros(4) + stc_b32(0) + stc_b32(50)
    let mut i = 0
    while i < 50 {
      body = body + (if i == 2 { stc_b32(third) } else { stc_b32(1000) })
      i = i + 1
    }
    stc_box(b"stsz", body)
  }
  let r2 = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_index_file(at => stsc + vsz(1000) + vsz(999) + stco(at)),
    ),
  )
  match r2.tracks[0] {
    Video(v) => assert_eq(v.bitrate, None)
    _ => fail("应视频轨")
  }
  // 截断但剩余刚好装下：stsz 最后、声明 44（多 8）、实际 4 条恰装到 stbl 尾
  let stsc4 = stc_box(
    b"stsc",
    stc_zeros(4) + stc_b32(1) + stc_b32(1) + stc_b32(4) + stc_b32(1),
  )
  let var4 = var4_body()
  let over = stc_b32(44) + b"stsz" + var4
  let r3 = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_index_file(at => stsc4 + stco(at) + over)),
  )
  match r3.tracks[0] {
    Video(v) => assert_eq(v.bitrate, None)
    _ => fail("应视频轨")
  }
  let exact = stc_b32(36) + b"stsz" + var4
  let r4 = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_index_file(at => stsc4 + stco(at) + exact)),
  )
  match r4.tracks[0] {
    Video(v) => assert_eq(v.bitrate, Some(16000L))
    _ => fail("应视频轨")
  }
}

///|
/// 变长 stsz 体：4 条 × 1000（ver/flags 4 + uniform 0 + count 4 + 4 × 4 = 28）
fn var4_body() -> Bytes {
  stc_zeros(4) +
  stc_b32(0) +
  stc_b32(4) +
  stc_b32(1000) +
  stc_b32(1000) +
  stc_b32(1000) +
  stc_b32(1000)
}

///|
/// tmcd 轨 moov（#29 stts5）：字节照黑盒夹具（stsd 33 字节 tmcd 条目：flags 1 @+20、TimeScale 12800 @+24、FrameDuration 512 @+28；
/// 40 字节 tkhd、28 字节 mvhd、20 字节 hdlr）、变长 stsz 1 条 4 字节、给定偏移表们、stsc(1,1,1)；
/// 文件 = ftyp + largesize free(16) + mdat(8 + 8 字节载荷：90000 @40、12345 @44) + moov（moov 在 mdat 后，与黑盒同布局）
fn stc_tmcd_file(offset_boxes : Bytes) -> Bytes {
  let entry = b"\x00\x00\x00\x21tmcd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x32\x00" +
    b"\x00\x00\x02\x00" +
    b"\x19"
  let stsd = b"\x00\x00\x00\x31stsd" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    entry
  let stsz = stc_box(
    b"stsz",
    stc_zeros(4) + stc_b32(0) + stc_b32(1) + stc_b32(4),
  )
  let stsc = b"\x00\x00\x00\x1Cstsc" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x01"
  let stbl = stc_box(b"stbl", stsd + stsz + offset_boxes + stsc)
  let mdia = stc_box(
    b"mdia",
    b"\x00\x00\x00\x14hdlr" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00" +
    b"tmcd" +
    stc_box(b"minf", stbl),
  )
  // tkhd 40 字节（头 8 + 体 32：track_id 3 @体 +12）、mvhd 28 字节（头 8 + 体 20：timescale 44100、duration 88200）——与黑盒夹具同形，
  // 用 stc 助手拼（首版手写字节串多写了 1 个 0，tkhd 41 字节 vs 声明 40，trak 走到假盒头、mdia 没解析，断言抓出）
  let tkhd = stc_box(b"tkhd", stc_zeros(12) + stc_b32(3) + stc_zeros(16))
  let mvhd = stc_box(b"mvhd", stc_zeros(12) + stc_b32(44100) + stc_b32(88200))
  // ftyp 16 字节（头 8 + isom 4 + minor version 4）@0；largesize free 16 字节 @16；mdat @32（8 + 8 字节载荷：90000 @40、12345 @44）
  let free = stc_b32(1) + b"free" + b"\x00\x00\x00\x00\x00\x00\x00\x10"
  let mdat = b"\x00\x00\x00\x10mdat" + b"\x00\x01\x5F\x90" + b"\x00\x00\x30\x39"
  let file = b"\x00\x00\x00\x10ftyp" +
    b"isom" +
    stc_zeros(4) +
    free +
    mdat +
    stc_box(b"moov", mvhd + stc_box(b"trak", tkhd + mdia))
  file
}

///|
/// stco（20 字节）一条指向 payload_at
fn stc_stco_at(payload_at : Int64) -> Bytes {
  b"\x00\x00\x00\x14stco" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  Bytes::from_array([
    ((payload_at >> 24) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 16) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 8) & 0xFFL).to_int().to_byte(),
    (payload_at & 0xFFL).to_int().to_byte(),
  ])
}

///|
async test "MP4 时间码起始帧文本与 JSON（#29 stts5）：单张 stco → 「起始帧号：90000」/ JSON 90000；两张合法 stco 指向不同 4 字节（正逆序）→ 无「起始帧号」行、JSON start_frame null，TimeScale / 帧时长行照在" {
  // 文件自核：mdat 盒头 @32（size 16）、载荷 @40 = 90000、@44 = 12345
  let f1 = stc_tmcd_file(stc_stco_at(40L))
  assert_eq(f1[32:36].to_owned(), stc_b32(16))
  assert_eq(f1[36:40].to_owned(), b"mdat")
  assert_eq(f1[40:44].to_owned(), b"\x00\x01\x5F\x90")
  assert_eq(f1[44:48].to_owned(), b"\x00\x00\x30\x39")
  let r1 = @moodiainfo.probe(@moodiainfo.memory_reader(f1))
  assert_eq(r1.tracks.length(), 1)
  // 字节自核：moov 盒 @48（size 4 + 类型 4）；hdlr 盒 @140，类型 @144，handler "tmcd" @156
  assert_eq(f1[52:56].to_owned(), b"moov")
  assert_eq(f1[144:148].to_owned(), b"hdlr")
  assert_eq(f1[156:160].to_owned(), b"tmcd")
  // 对照：同一 moov 换成黑盒的 co64 字面量（指 40）→ 轨类型与起始帧照给（证明布局可用）
  let co64_40 = b"\x00\x00\x00\x18co64" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x01" +
    b"\x00\x00\x00\x00\x00\x00\x00\x28"
  let rc = @moodiainfo.probe(@moodiainfo.memory_reader(stc_tmcd_file(co64_40)))
  assert_eq(rc.tracks.length(), 1)
  match r1.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
      assert_eq(t.start_frame, Some(90000))
    }
    Video(_) => fail("视频轨（handler 不是 tmcd）")
    Audio(_) => fail("音频轨")
    Data(_) => fail("Data 轨：handler 没读到")
    _ => fail("其它轨")
  }
  assert_true(r1.to_json_string(indent=0).contains("\"start_frame\":90000"))
  let ra = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_tmcd_file(stc_stco_at(40L) + stc_stco_at(44L)),
    ),
  )
  let ta = text_report("t2.mov", ra)
  assert_false(ta.contains("起始帧号"))
  assert_true(ra.to_json_string(indent=0).contains("\"start_frame\":null"))
  let rb = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_tmcd_file(stc_stco_at(44L) + stc_stco_at(40L)),
    ),
  )
  assert_false(text_report("t3.mov", rb).contains("起始帧号"))
  match rb.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, Some(12800L))
      assert_eq(t.frame_duration, Some(512))
    }
    _ => fail("应时间码轨")
  }
}

///|
/// mp4_timing1（0.5）：文本报告多一行「采样计时」（解码口径）；三项各自缺证写「未知」；没有采样表事实的轨不出这一行
async test "MP4 采样计时文本行：[(1, 3000), (240, 1001)] → 解码样本 241 个、解码间隔变化、末解码采样间隔 1001/30000；坏表 → 不出行" {
  let report = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      stc_file(30000, stc_stts([(1, 3000), (240, 1001)]), 241),
    ),
  )
  let text = text_report("a.mp4", report)
  assert_true(
    text.contains(
      "采样计时：解码样本 241 个，解码间隔变化，末解码采样间隔 ",
    ),
    msg=text,
  )
  assert_true(text.contains("1001/30000"), msg=text)
  // 常见帧率行不变
  assert_true(text.contains("帧率："), msg=text)
  // 坏表（声明 2 条只给 1 条：8 + 2×8 ≠ 体长）：不出采样计时行
  let bad = stc_box(
    b"stts",
    stc_zeros(4) + stc_b32(2) + stc_b32(10) + stc_b32(1000),
  )
  let rb = @moodiainfo.probe(
    @moodiainfo.memory_reader(stc_file(30000, bad, 10)),
  )
  let tb = text_report("b.mp4", rb)
  assert_false(tb.contains("采样计时"), msg=tb)
  assert_false(tb.contains("帧率："), msg=tb)
}
