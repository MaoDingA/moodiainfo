///|
// MP4/MOV 样本索引与码率（#27 stts4）黑盒：合法 stsc / stco / 在界 mdat 的对照轨码率非空；每次只变一项——
// stsz 冲突两顺序、坏再好 / 好再坏、两张变长表同计数同首项后项不同、截断但剩余刚好装下已声明条目、非法 flags、
// 重复 stco / co64 / stsc 冲突——码率留空，不按最后一张报；邻轨、时长、时间码不受影响。
// 助手 box / be32 / zeros / mvhd / tkhd / mdhd / hdlr / ftyp / probe_bytes / stbl_full / stsc_box / stco_box / trak_stbl 在 trex_bitrate_test.mbt，
// st2_stsz_raw 在 mp4_stts_bounds_test.mbt。本组 stbl 没有 stts，帧率一律 None（不动）。

///|
/// 轨：vide、时间基 1000、时长 2000，stbl = stsd + parts(载荷起点)；mdat 载荷 50000 字节。
/// parts 以载荷起点为参数（stco 要指向它）：先按 0 算一遍定长度，再按真实起点重建（与既有 build 同法）。
fn st4_build(parts : (Int32) -> Bytes, extra_trak~ : Bytes = b"") -> Bytes {
  let stsd = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
  let assemble = fn(payload_at : Int32) -> Bytes {
    let stbl = box("stbl", stsd + parts(payload_at))
    box(
      "moov",
      mvhd(1000, 2000) +
      box(
        "trak",
        tkhd(1) +
        box("mdia", mdhd(1000, 2000) + hdlr("vide") + box("minf", stbl)),
      ) +
      extra_trak,
    )
  }
  let probe = assemble(0)
  let payload_at = ftyp().length() + probe.length() + 8
  ftyp() + assemble(payload_at) + box("mdat", zeros(50000))
}

///|
/// 变长 stsz：count 条，第 first_bad_at 条 999、其余 1000（默认全 1000）
fn st4_var_stsz(count : Int32, first_bad_at~ : Int32 = 0x7FFFFFFF) -> Bytes {
  let mut body = zeros(4) + be32(0) + be32(count)
  let mut i = 0
  while i < count {
    body = body + (if i + 1 == first_bad_at { be32(999) } else { be32(1000) })
    i = i + 1
  }
  box("stsz", body)
}

///|
/// stsz 原始（自定声明长度、体）
fn st4_stsz_raw(declared~ : Int32, body : Bytes) -> Bytes {
  be32(declared) + b"stsz" + body
}

///|
fn st4_vrate(
  report : @moodiainfo.Report,
  idx : Int32,
) -> @moodiainfo.Rational? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.frame_rate
    _ => fail("应视频轨")
  }
}

///|
fn st4_vbitrate(report : @moodiainfo.Report, idx : Int32) -> Int64? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.bitrate
    _ => fail("应视频轨")
  }
}

///|
fn st4_vduration(
  report : @moodiainfo.Report,
  idx : Int32,
) -> @moodiainfo.Duration? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.duration
    _ => fail("应视频轨")
  }
}

///|
/// 合法基准：stsc [(1,50,1)]、stco 1 块 → 载荷、stsz 50×1000；码率 = 50000 × 8 × 1000 / 2000 = 200000
async test "索引码率对照：合法 stsc / stco / 在界 mdat 的单表轨码率 = 200000（非空），帧率 / 时长不动；三张表各重复一份完全相同 → 仍 200000；等价但字节不同的第二张（均匀 1000 vs 变长全 1000）→ 不可证相同 → 留空" {
  let stsc = stsc_box([(1, 50, 1)])
  let good = stsz_box(50)
  let base = probe_bytes(st4_build(at => stsc + good + stco_box([at])))
  assert_eq(st4_vbitrate(base, 0), Some(200000L))
  assert_eq(st4_vrate(base, 0), None)
  assert_eq(st4_vduration(base, 0), Some({ units: 2000, timescale: 1000, }))
  let dup = probe_bytes(
    st4_build(at => stsc + good + good + stsc + stco_box([at]) + stco_box([at])),
  )
  assert_eq(st4_vbitrate(dup, 0), Some(200000L))
  let eq = probe_bytes(
    st4_build(at => stsc + good + st4_var_stsz(50) + stco_box([at])),
  )
  assert_eq(st4_vbitrate(eq, 0), None)
  // 单张变长全 1000 → 200000（变长路径本身可报）
  let var_only = probe_bytes(
    st4_build(at => stsc + st4_var_stsz(50) + stco_box([at])),
  )
  assert_eq(st4_vbitrate(var_only, 0), Some(200000L))
}

///|
async test "stsz 冲突两顺序 / 坏再好 / 好再坏 / 两张变长表同计数同首项后项不同 / 单张版本 1 或 flags 1：码率留空，不按最后一张报；时长不动" {
  let stsc = stsc_box([(1, 50, 1)])
  let good = stsz_box(50)
  let other = st2_stsz_raw(0, 2000, 50, b"")
  let bad = st2_stsz_raw(0x01000000, 1000, 50, b"")
  let flags1 = st2_stsz_raw(1, 1000, 50, b"")
  let var_good = st4_var_stsz(50)
  let var_bad = st4_var_stsz(50, first_bad_at=3)
  // 冲突：good + other / other + good
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + good + other + stco_box([at]))),
      0,
    ),
    None,
  )
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + other + good + stco_box([at]))),
      0,
    ),
    None,
  )
  // 坏再好 / 好再坏
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + bad + good + stco_box([at]))),
      0,
    ),
    None,
  )
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + good + bad + stco_box([at]))),
      0,
    ),
    None,
  )
  // 两张变长表同计数同首项、第 3 项不同：两顺序都留空
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + var_good + var_bad + stco_box([at]))),
      0,
    ),
    None,
  )
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + var_bad + var_good + stco_box([at]))),
      0,
    ),
    None,
  )
  // 单张坏（版本 1）或 flags 1：主解析判坏 → 码率留空；时长不动
  let rb = probe_bytes(st4_build(at => stsc + bad + stco_box([at])))
  assert_eq(st4_vbitrate(rb, 0), None)
  assert_eq(st4_vduration(rb, 0), Some({ units: 2000, timescale: 1000, }))
  let rf = probe_bytes(st4_build(at => stsc + flags1 + stco_box([at])))
  assert_eq(st4_vbitrate(rf, 0), None)
  assert_eq(st4_vduration(rf, 0), Some({ units: 2000, timescale: 1000, }))
}

///|
async test "截断但剩余刚好装下已声明条目：stsz 在 stbl 最后、声明比 stbl 尾长 8 字节、剩余字节恰 = 4 条变长表 → 索引与主解析同判坏，码率留空；声明恰等于实际 → 16000" {
  let stsc = stsc_box([(1, 4, 1)])
  let var4 = st4_var_stsz(4)
  assert_eq(var4.length(), 8 + 12 + 16)
  // 对照：声明恰等于实际（36）→ 4 × 1000 × 8 × 1000 / 2000 = 16000
  let ok = probe_bytes(st4_build(at => stsc + stco_box([at]) + var4))
  assert_eq(st4_vbitrate(ok, 0), Some(16000L))
  // 声明 44（多 8）：字节到 stbl 尾刚好装下 4 条——旧索引只看条数装不装得下会认；新口径按声明越过实际尾判坏
  let over = st4_stsz_raw(declared=44, var4[8:].to_owned())
  assert_eq(over.length(), var4.length())
  let bad = probe_bytes(st4_build(at => stsc + stco_box([at]) + over))
  assert_eq(st4_vbitrate(bad, 0), None)
  assert_eq(st4_vduration(bad, 0), Some({ units: 2000, timescale: 1000, }))
}

///|
async test "重复 stco / co64 或 stsc 冲突：不同 → 码率留空（两顺序）；相同 → 照给；stco 与 co64 并存（字节必不同）→ 留空；邻轨不受影响" {
  let stsc = stsc_box([(1, 50, 1)])
  let good = stsz_box(50)
  let stsc_other = stsc_box([(1, 25, 1), (2, 25, 1)])
  // stco 不同：两顺序
  assert_eq(
    st4_vbitrate(
      probe_bytes(
        st4_build(at => stsc + good + stco_box([at]) + stco_box([at + 8])),
      ),
      0,
    ),
    None,
  )
  assert_eq(
    st4_vbitrate(
      probe_bytes(
        st4_build(at => stsc + good + stco_box([at + 8]) + stco_box([at])),
      ),
      0,
    ),
    None,
  )
  // stco + co64 并存 → 留空
  let both = probe_bytes(
    st4_build(at => {
      stsc +
      good +
      stco_box([at]) +
      box("co64", zeros(4) + be32(1) + b"\x00\x00\x00\x00" + be32(at))
    }),
  )
  assert_eq(st4_vbitrate(both, 0), None)
  // stsc 冲突：两顺序（第二张把 50 拆成 25+25：条目不同）
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc + good + stsc_other + stco_box([at]))),
      0,
    ),
    None,
  )
  assert_eq(
    st4_vbitrate(
      probe_bytes(st4_build(at => stsc_other + stsc + good + stco_box([at]))),
      0,
    ),
    None,
  )
  // 邻轨：轨 1 坏（stsz 冲突）、轨 2 好（stbl_full：minf/stbl/stsd/stsc/stsz/stco，不含 stts）→ 轨 2 码率照给 200000、轨 1 留空；两轨时长都在。
  // 轨 2 的 stco 按文件实际载荷起点算（stts4 版写成硬编码 400、只断言时长，没证第二轨码率——#28 指出；stts5 首版又把
  // 起点 写成 文件长 − 50008 算到了 mdat 盒头——#29 指出）：载荷起点 = 文件长 − 50000（mdat 盒头 8 + 载荷 50000 在文件尾）。
  // 文件自核：载荷前 8 字节是 "mdat" 盒头、载荷末端恰到文件尾；正常与交换轨序同核。
  // 对照：轨 1 也好 → 两条都 200000（证明两轨布局与轨 2 的载荷起点都对）
  let both_file = st5_two_track(at => stsc + good + stco_box([at]))
  let at = both_file.length() - 50000
  // mdat 盒头 8 字节 = size 50008 + "mdat"，载荷从 at 起、末端 = 文件长
  let mdat_head = be32(50008) + b"mdat"
  assert_eq(both_file[at - 8:at].to_owned(), mdat_head)
  assert_eq(at + 50000, both_file.length())
  let both_good = probe_bytes(both_file)
  assert_eq(both_good.tracks.length(), 2)
  assert_eq(
    st4_vduration(both_good, 0),
    Some({ units: 2000, timescale: 1000, }),
  )
  assert_eq(
    st4_vduration(both_good, 1),
    Some({ units: 2000, timescale: 1000, }),
  )
  assert_eq(st4_vbitrate(both_good, 0), Some(200000L))
  assert_eq(st4_vbitrate(both_good, 1), Some(200000L))
  // 单轨、表序与轨 2 相同（stco 在 stsz 前）→ 200000
  assert_eq(st5_br(at => stsc + stco_box([at]) + good), Some(200000L))
  // 轨序对调：轨 2（stbl_full）在前、轨 1 在后，载荷起点同样 = 文件长 − 50000 → 两条都 200000
  let swapped = fn(at : Int32) -> Bytes {
    let trak2 = trak_stbl(
      2,
      "vide",
      1000,
      2000,
      stbl_full(stsc_box([(1, 50, 1)]), stco_box([at]), 50, 1000),
    )
    let stsd1 = box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
    let stbl1 = box("stbl", stsd1 + stsc + good + stco_box([at]))
    let trak1 = box(
      "trak",
      tkhd(1) +
      box("mdia", mdhd(1000, 2000) + hdlr("vide") + box("minf", stbl1)),
    )
    ftyp() +
    box("moov", mvhd(1000, 2000) + trak2 + trak1) +
    box("mdat", zeros(50000))
  }
  let probe_sw = swapped(0)
  let at_sw = probe_sw.length() - 50000
  assert_eq(probe_sw[at_sw - 8:at_sw].to_owned(), mdat_head)
  let rsw = probe_bytes(swapped(at_sw))
  assert_eq(st4_vbitrate(rsw, 0), Some(200000L))
  assert_eq(st4_vbitrate(rsw, 1), Some(200000L))
  let two = probe_bytes(
    st5_two_track(at => {
      stsc + good + st2_stsz_raw(0, 2000, 50, b"") + stco_box([at])
    }),
  )
  assert_eq(two.tracks.length(), 2)
  assert_eq(st4_vbitrate(two, 0), None)
  assert_eq(st4_vbitrate(two, 1), Some(200000L))
  assert_eq(st4_vduration(two, 0), Some({ units: 2000, timescale: 1000, }))
  assert_eq(st4_vduration(two, 1), Some({ units: 2000, timescale: 1000, }))
}

///|
/// 两轨文件：轨 1 由 t1(parts) 给（以载荷起点为参数），轨 2 固定 stbl_full 好表、stco 指同一载荷起点；
/// 先按 0 建一遍量出文件长度，载荷起点 = 文件长 − 50000（mdat 盒头 8 + 载荷 50000 在文件尾），再按真实起点重建
fn st5_two_track(t1 : (Int32) -> Bytes) -> Bytes {
  let build = fn(at2 : Int32) -> Bytes {
    st4_build(
      t1,
      extra_trak=trak_stbl(
        2,
        "vide",
        1000,
        2000,
        stbl_full(stsc_box([(1, 50, 1)]), stco_box([at2]), 50, 1000),
      ),
    )
  }
  let probe = build(0)
  build(probe.length() - 50000)
}

///|
/// stsc 原始（自定声明长度、体；体含 ver/flags）
fn st5_stsc_raw(declared~ : Int32, body : Bytes) -> Bytes {
  be32(declared) + b"stsc" + body
}

///|
/// stco 原始（自定声明长度、体；体含 ver/flags）
fn st5_stco_raw(declared~ : Int32, body : Bytes) -> Bytes {
  be32(declared) + b"stco" + body
}

///|
/// 按载荷起点建文件 → 轨 0 码率
async fn st5_br(parts : (Int32) -> Bytes) -> Int64? {
  st4_vbitrate(probe_bytes(st4_build(parts)), 0)
}

///|
async test "#28 stts5 索引：坏表不随顺序恢复——stsc 坏（ver 1）先 / 后、stco 坏（count 0）先 / 后、stsz 体不足 12 / stsc 体不足 8 / stco 体不足 8（空或短体）、越界裁后与合法表同体、同体异类型（stco 与 co64 字节相同）、stsc 描述索引 0 → 码率留空；重复三次完全相同 → 照给；相同两次再一张坏 → 留空" {
  let stsc = stsc_box([(1, 50, 1)])
  let good = stsz_box(50)
  // stsc 坏先 / 坏后（ver 1 → 整张 stsc 不认，不能被另一张合法的救回）
  let stsc_bad = st5_stsc_raw(
    declared=28,
    be32(0x01000000) + be32(1) + be32(1) + be32(50) + be32(1),
  )
  assert_eq(st5_br(at => stsc_bad + stsc + good + stco_box([at])), None)
  assert_eq(st5_br(at => stsc + stsc_bad + good + stco_box([at])), None)
  // stco 坏（count 0）先 / 后
  let co_bad = st5_stco_raw(declared=16, zeros(4) + be32(0))
  assert_eq(st5_br(at => stsc + good + co_bad + stco_box([at])), None)
  assert_eq(st5_br(at => stsc + good + stco_box([at]) + co_bad), None)
  // 体不足：stsz 声明 16（体 8 < 12）、stsc 声明 12（体 4 < 8）、stco 声明 12 → 各留空（后面跟合法表也不救）
  assert_eq(
    st5_br(at => {
      stsc + st4_stsz_raw(declared=16, zeros(8)) + good + stco_box([at])
    }),
    None,
  )
  assert_eq(
    st5_br(at => {
      st5_stsc_raw(declared=12, zeros(4)) + stsc + good + stco_box([at])
    }),
    None,
  )
  assert_eq(
    st5_br(at => {
      stsc + good + st5_stco_raw(declared=12, zeros(4)) + stco_box([at])
    }),
    None,
  )
  // 越界裁后同体：第二张 stsz 声明比 stbl 尾长 8，裁到 stbl 尾的字节与第一张完全相同 → 不可证相同 → 留空
  let var4 = st4_var_stsz(4)
  let stsc4 = stsc_box([(1, 4, 1)])
  let over = st4_stsz_raw(
    declared=var4.length().to_int() + 8,
    var4[8:].to_owned(),
  )
  let r_over = probe_bytes(
    st4_build(at => stsc4 + var4 + stco_box([at]) + over),
  )
  assert_eq(st4_vbitrate(r_over, 0), None)
  // 同体异类型：stco（count 1 + 4 字节偏移 + 4 字节尾巴）与 co64（count 1 + 8 字节偏移）体字节相同 → 不是同一张表 → 留空
  let mk_bodies = fn(at : Int32) -> (Bytes, Bytes) {
    let body = be32(1) + be32(at) + be32(0)
    let co = be32(8 + body.length()) + b"stco" + body
    let co64 = be32(8 + body.length()) + b"co64" + body
    (co, co64)
  }
  let pair = mk_bodies(0)
  assert_eq(pair.0.length(), 20)
  let r_mix = probe_bytes(
    st4_build(at => {
      let p = mk_bodies(at)
      stsc + good + p.0 + p.1
    }),
  )
  assert_eq(st4_vbitrate(r_mix, 0), None)
  // stsc 描述索引 0 → 留空
  let stsc0 = stsc_box([(1, 50, 0)])
  assert_eq(st5_br(at => stsc0 + good + stco_box([at])), None)
  // 重复三次完全相同 → 照给；相同两次再一张坏 → 留空
  let triple = probe_bytes(
    st4_build(at => {
      stsc +
      stsc +
      stsc +
      good +
      good +
      good +
      stco_box([at]) +
      stco_box([at]) +
      stco_box([at])
    }),
  )
  assert_eq(st4_vbitrate(triple, 0), Some(200000L))
  assert_eq(st5_br(at => stsc + stsc + stsc_bad + good + stco_box([at])), None)
}

///|
/// tmcd 轨的 moov：stsd(tmcd) + stsz + 给定偏移表们 + stsc（与 st3_tmcd_moov 同形，偏移表可多张）
fn st5_tmcd_moov(stsz_boxes : Bytes, offset_boxes : Bytes) -> Bytes {
  let stbl = box(
    "stbl",
    st3_stsd_tmcd() + stsz_boxes + offset_boxes + st3_stsc_tmcd(),
  )
  let minf = box("minf", stbl)
  let mdia = box("mdia", st3_hdlr_tmcd() + minf)
  let trak = box("trak", st3_tkhd_tmcd() + mdia)
  box("moov", st3_mvhd_tc() + trak)
}

///|
/// stco（4 字节条目，20 字节：头 8 + ver/flags 4 + count 4 + 条目 4）指向 payload_at
fn st5_stco64at(payload_at : Int64) -> Bytes {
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
async test "#28 stts5 时间码：两张合法 stco 分别指向 mdat 内两个不同的 4 字节（90000 @40 / 12345 @44）→ 正逆序起始帧都留空，不择一报假帧；两张完全相同 → 90000；单张 stco → 对应值；stco 空表 + co64 回退（既有口径）→ 照给；时间码其它字段不动" {
  // 文件：ftyp(16) @0；largesize free @16（16 字节）；mdat @32（8 + 8 字节载荷：90000 @40、12345 @44）；moov @48
  let mdat = b"\x00\x00\x00\x10mdat" + b"\x00\x01\x5F\x90" + b"\x00\x00\x30\x39"
  assert_eq(mdat.length(), 16)
  let prefix = bb_ftyp + bb_largesize_box(b"free", 0, 16)
  assert_eq(prefix.length(), 32)
  let sz = st3_var_stsz(4)
  // 对照：同一布局用既有 co64 夹具指 40 → 90000；指 44 → 12345（证明布局与两处载荷都可用）
  let r0 = probe_bytes(prefix + mdat + st5_tmcd_moov(sz, st3_co64_tmcd(40L)))
  assert_eq(tc_start(r0.tracks), Some(90000))
  let r0b = probe_bytes(prefix + mdat + st5_tmcd_moov(sz, st3_co64_tmcd(44L)))
  assert_eq(tc_start(r0b.tracks), Some(12345))
  // 单张 stco → 90000 / 12345（证明两张各自都是合法可读的）
  let r1 = probe_bytes(prefix + mdat + st5_tmcd_moov(sz, st5_stco64at(40L)))
  assert_eq(tc_start(r1.tracks), Some(90000))
  let r2 = probe_bytes(prefix + mdat + st5_tmcd_moov(sz, st5_stco64at(44L)))
  assert_eq(tc_start(r2.tracks), Some(12345))
  // 两张不同：正逆序都留空
  let ra = probe_bytes(
    prefix + mdat + st5_tmcd_moov(sz, st5_stco64at(40L) + st5_stco64at(44L)),
  )
  assert_eq(tc_start(ra.tracks), None)
  let rb = probe_bytes(
    prefix + mdat + st5_tmcd_moov(sz, st5_stco64at(44L) + st5_stco64at(40L)),
  )
  assert_eq(tc_start(rb.tracks), None)
  // 两张完全相同 → 90000
  let rc = probe_bytes(
    prefix + mdat + st5_tmcd_moov(sz, st5_stco64at(40L) + st5_stco64at(40L)),
  )
  assert_eq(tc_start(rc.tracks), Some(90000))
  // stco 空表（count 0，坏：盒长 16 = 头 8 + ver/flags 4 + count 4；首版多写 4 字节、盒长仍写 16，多出的字节成了假盒）+ co64 指 44 → 回退照给 12345
  let co_empty = b"\x00\x00\x00\x10stco" +
    b"\x00\x00\x00\x00" +
    b"\x00\x00\x00\x00"
  assert_eq(co_empty.length(), 16)
  let rd = probe_bytes(
    prefix + mdat + st5_tmcd_moov(sz, co_empty + st3_co64_tmcd(44L)),
  )
  assert_eq(tc_start(rd.tracks), Some(12345))
  // 时间码轨的 TimeScale / 帧时长不受偏移表冲突影响
  match ra.tracks[0] {
    Timecode(t) => {
      assert_eq(t.timescale, Some(12800))
      assert_eq(t.frame_duration, Some(512))
    }
    _ => fail("应时间码轨")
  }
}
