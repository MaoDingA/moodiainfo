///|
// MP4/MOV stts 定点修订（#25）黑盒：重复 stts 按有界原始表内容比较；父边界（stts / stsz 不能越过 stbl 读下一盒，
// 声明超窗口被裁成「恰好完整」的假表要识破，普通与 largesize 两种）；stsz 独立 Int64 计数与有效性（缺失 / 零 / 高位 / 损坏），
// 非空 stts 与明确矛盾 stsz 留空；真正 stsz=0 的分片正例。助手在 trex_bitrate_test.mbt / mp4_stts_test.mbt。

///|
fn st2_stbl(parts : Bytes) -> Bytes {
  box("minf", box("stbl", parts))
}

///|
fn st2_stsd() -> Bytes {
  box("stsd", zeros(4) + be32(1) + box("avc1", zeros(16)))
}

///|
fn st2_stsc() -> Bytes {
  box("stsc", zeros(4) + be32(1) + be32(1) + be32(1) + be32(1))
}

///|
fn st2_stco() -> Bytes {
  box("stco", zeros(4) + be32(1) + be32(1024))
}

///|
/// stsz 原始：ver/flags、sample_size、sample_count，可带逐样本表
fn st2_stsz_raw(
  verflags : Int32,
  uniform : Int32,
  count : Int32,
  extra : Bytes,
) -> Bytes {
  box("stsz", be32(verflags) + be32(uniform) + be32(count) + extra)
}

///|
/// 两条视频轨：轨 1 的 stbl 自定，轨 2 完整合法（stts 10×100 / stsz 10）（父边界用例自建轨，这里保留给需要两轨的用例）
fn st2_track2() -> Bytes {
  trak_stbl(
    2,
    "vide",
    1000,
    1000,
    st2_stbl(
      st2_stsd() +
      st2_stsc() +
      stts_box(0, 0, [(10, 100)]) +
      stsz_box(10) +
      st2_stco(),
    ),
  )
}

///|
/// 盒头：size 字段 1 + 类型 + 64 位 largesize（含 16 字节头）；体 = body；`extra` 让声明比体多出几个字节
fn st2_largesize(typ : Bytes, body : Bytes, extra~ : Int64) -> Bytes {
  let n = body.length().to_int64() + 16L + extra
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
async test "重复 stts 按原始表内容比较：[(8,100),(2,200)] 与 [(8,100),(2,300)] 众数和总数都相同但内容不同 → 矛盾留空；同分布换序（原始字节不同）也判矛盾；完全相同 → 照给；第二表不足 8 字节（正序 / 逆序）→ 坏；冲突后再来合法表不可恢复" {
  let a = stts_box(0, 0, [(8, 100), (2, 200)])
  let b = stts_box(0, 0, [(8, 100), (2, 300)])
  let same_swapped = stts_box(0, 0, [(2, 200), (8, 100)])
  let mk = fn(parts : Bytes) -> Bytes {
    stts_file(
      trak_stbl(
        1,
        "vide",
        1000,
        1000,
        st2_stbl(st2_stsd() + st2_stsc() + parts + st2_stco()),
      ),
    )
  }
  // 内容不同（同众数同总数）→ 矛盾
  assert_eq(stts_vrate(probe_bytes(mk(a + b + stsz_box(10))), 0), None)
  // 同分布换序：原始字节不同 → 按有界原始内容比较判矛盾（语义等价的重排也当作冲突，宁缺毋滥，口径见校验单）
  assert_eq(
    stts_vrate(probe_bytes(mk(a + same_swapped + stsz_box(10))), 0),
    None,
  )
  // 完全相同 → 不矛盾
  assert_eq(
    stts_vrate(probe_bytes(mk(a + a + stsz_box(10))), 0),
    Some({ num: 10, den: 1, }),
  )
  // 第二表不足 8 字节（只有 4 字节 full box 头）→ 坏；逆序（坏表在前）也坏
  let tiny = box("stts", zeros(4))
  assert_eq(stts_vrate(probe_bytes(mk(a + tiny + stsz_box(10))), 0), None)
  assert_eq(stts_vrate(probe_bytes(mk(tiny + a + stsz_box(10))), 0), None)
  // 冲突后再来合法表：不可恢复
  assert_eq(stts_vrate(probe_bytes(mk(a + b + a + stsz_box(10))), 0), None)
}

///|
async test "空表先查长度：count=0 且体恰 8 字节 → 空表（回退）；count=0 但带多余内容（8 字节以外还有条目字节）→ 坏表 → 帧率 None" {
  let empty_ok = stts_box(0, 0, [])
  assert_eq(empty_ok.length(), 16)
  let file = stts_file(
    trak_stbl(
      1,
      "vide",
      1000,
      1000,
      st2_stbl(st2_stsd() + st2_stsc() + empty_ok + stsz_box(0) + st2_stco()),
    ),
  )
  assert_eq(stts_vrate(probe_bytes(file), 0), None)
  let extra = box("stts", zeros(8) + be32(5) + be32(100))
  let file2 = stts_file(
    trak_stbl(
      1,
      "vide",
      1000,
      1000,
      st2_stbl(st2_stsd() + st2_stsc() + extra + stsz_box(0) + st2_stco()),
    ),
  )
  let r = probe_bytes(file2)
  assert_eq(stts_vrate(r, 0), None)
  assert_eq(r.tracks.length(), 1)
}

///|
async test "父边界：stts 在 stbl 内只有头 + 第一条，声明长度延伸到父外（下一盒 / 下一轨的字节）——普通 32 位 size 与 64 位 largesize 两种都按坏表处理（帧率 None），相邻完整轨不受污染" {
  // 坏 stts：体 = full box 头 8 + 1 条 8 = 16 字节，声明 2 条（size 字段写 8 + 16 + 8 = 32）；
  // 父 stbl 的盒长只包到这 24 字节为止（stsz / stco 放在 stbl 之外、与 stbl 同级），声明的第二条落在父外
  let body = zeros(4) + be32(2) + be32(10) + be32(100)
  assert_eq(body.length(), 16)
  let bad_normal = be32(body.length() + 16) + b"stts" + body
  assert_eq(bad_normal.length(), 24)
  let minf1 = box(
    "minf",
    box("stbl", st2_stsd() + st2_stsc() + bad_normal) +
    stsz_box(10) +
    st2_stco(),
  )
  let trak1 = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf1),
  )
  let trak2 = st2_track2()
  let r1 = probe_bytes(ftyp() + box("moov", mvhd(1000, 1000) + trak1 + trak2))
  assert_eq(r1.tracks.length(), 2)
  assert_eq(stts_vrate(r1, 0), None)
  assert_eq(stts_vrate(r1, 1), Some({ num: 10, den: 1, }))
  // largesize：size 字段 1，64 位长度 = 16 + 体 + 8（多声明 8 字节，第二条落在父外）；stbl 同样只包到这 32 字节
  let bad_large = st2_largesize(b"stts", body, extra=8L)
  assert_eq(bad_large.length(), 16 + body.length())
  let minf2 = box(
    "minf",
    box("stbl", st2_stsd() + st2_stsc() + bad_large) + stsz_box(10) + st2_stco(),
  )
  let trak1b = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf2),
  )
  let r2 = probe_bytes(ftyp() + box("moov", mvhd(1000, 1000) + trak1b + trak2))
  assert_eq(r2.tracks.length(), 2)
  assert_eq(stts_vrate(r2, 0), None)
  assert_eq(stts_vrate(r2, 1), Some({ num: 10, den: 1, }))
  // 对照：同样的 stts 声明 2 条、体也给足 2 条、stbl 包到它为止 → 合法（自证夹具走到 stts）
  let ok_body = zeros(4) + be32(2) + be32(10) + be32(100) + be32(5) + be32(200)
  let ok_stts = be32(ok_body.length() + 8) + b"stts" + ok_body
  let minf3 = box(
    "minf",
    box("stbl", st2_stsd() + st2_stsc() + ok_stts) + stsz_box(15) + st2_stco(),
  )
  let trak1c = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf3),
  )
  let r3 = probe_bytes(ftyp() + box("moov", mvhd(1000, 1000) + trak1c + trak2))
  assert_eq(stts_vrate(r3, 0), Some({ num: 10, den: 1, }))
}

///|
async test "声明超窗口被裁成「恰好完整」的假表：moov 声明比文件大、stts 声明比窗口大 8，裁到文件尾后体长恰 = 8 + 8×count（像 2 条完整表）→ 旧版当完整表采信；新版按声明结尾越过实际盒尾判坏、留空，轨仍在" {
  // 合法轨：stts 2 条 (10,100),(10,200) → 盒 32；stbl = stsd + stsc + stts + stsz + stco；
  // 文件在 stts 盒尾截断（stsz / stco 不在），moov 声明 +100 超出文件
  // 按构件长度算 stts 盒头偏移（不手算）：ftyp | moov 头 | mvhd | trak 头 | tkhd | mdia 头 | mdhd | hdlr | minf 头 | stbl 头 | stsd | stsc
  let good_stts = stts_box(0, 0, [(10, 100), (10, 200)])
  let head_part = ftyp() +
    be32(0) +
    b"moov" +
    mvhd(1000, 1000) +
    be32(0) +
    b"trak" +
    tkhd(1) +
    be32(0) +
    b"mdia" +
    mdhd(1000, 1000) +
    hdlr("vide") +
    be32(0) +
    b"minf" +
    be32(0) +
    b"stbl" +
    st2_stsd() +
    st2_stsc()
  let stts_off = head_part.length()
  // 文件：头部分 + stts（size 字段先写 0，下面覆盖）+ stsz + stco + moov 尾；moov 声明 +100 超出文件
  //（首版把 good_stts[4:]（类型 + 体）接在 "stts" 后面成了双 "stts"，ver/flags 读成非 0 → 假表用例空过；自证对照抓出，改为只接体）
  let with_zero = head_part +
    be32(0) +
    b"stts" +
    good_stts[8:].to_owned() +
    stsz_box(20) +
    st2_stco()
  let cut_at = stts_off + good_stts.length()
  let cut = with_zero[:cut_at].to_owned()
  let fix = fn(size_field : Int32) -> Bytes {
    cut[:ftyp().length()].to_owned() +
    be32(cut.length() - ftyp().length() + 100) +
    cut[ftyp().length() + 4:stts_off].to_owned() +
    be32(size_field) +
    cut[stts_off + 4:].to_owned()
  }
  // 声明比窗口大 8（裁到文件尾后体长恰 = 8 + 16，像 2 条完整表，但声明是 3 条的长度）→ 截断的假完整表 → 留空
  let cut2 = fix(good_stts.length() + 8)
  assert_eq(cut2.length(), cut_at)
  let r = probe_bytes(cut2)
  assert_eq(r.tracks.length(), 1)
  assert_eq(stts_vrate(r, 0), None)
  // 自证夹具走到 stts：同一截断文件、stts 的 size 字段写回真实值 → 表完整可信 → 照给（并列取较小 100）
  let cut3 = fix(good_stts.length())
  assert_eq(stts_vrate(probe_bytes(cut3), 0), Some({ num: 10, den: 1, }))
}

///|
async test "stsz 独立计数与有效性：缺失（无 stsz）→ stts 照给；stsz=0 而非空 stts → 明确矛盾留空；stsz 高位（0x80000000）→ 矛盾留空；stsz 版本 1 / 标志 / 变长表不完整 → 损坏（核不了，不当矛盾）；两个 stsz 不同（含明确不符）→ 持续阻断；顺序无关" {
  let good = stts_box(0, 0, [(10, 100)])
  let mk = fn(parts : Bytes) -> Bytes {
    stts_file(
      trak_stbl(
        1,
        "vide",
        1000,
        1000,
        st2_stbl(st2_stsd() + st2_stsc() + parts + st2_stco()),
      ),
    )
  }
  // 缺失：没有 stsz → 照给
  assert_eq(stts_vrate(probe_bytes(mk(good)), 0), Some({ num: 10, den: 1, }))
  // 明确 stsz = 0 而非空 stts → 矛盾（两种顺序）
  assert_eq(stts_vrate(probe_bytes(mk(good + stsz_box(0))), 0), None)
  assert_eq(stts_vrate(probe_bytes(mk(stsz_box(0) + good)), 0), None)
  // 高位：样本数 0x80000000（旧版 to_int 变负当「未写」）
  assert_eq(
    stts_vrate(
      probe_bytes(mk(good + st2_stsz_raw(0, 1000, 0x80000000, b""))),
      0,
    ),
    None,
  )
  // 损坏（核不了）：版本 1、标志 1、变长表不完整（uniform 0、count 10、只给 2 条）→ 不当矛盾，stts 照给
  assert_eq(
    stts_vrate(
      probe_bytes(mk(good + st2_stsz_raw(0x01000000, 1000, 10, b""))),
      0,
    ),
    Some({ num: 10, den: 1, }),
  )
  assert_eq(
    stts_vrate(probe_bytes(mk(good + st2_stsz_raw(1, 1000, 10, b""))), 0),
    Some({ num: 10, den: 1, }),
  )
  let incomplete = st2_stsz_raw(0, 0, 10, be32(100) + be32(100))
  assert_eq(
    stts_vrate(probe_bytes(mk(good + incomplete)), 0),
    Some({ num: 10, den: 1, }),
  )
  // 两个 stsz 不同（10 与 20）：既损坏（核不了）又有一张 20 与 stts 总数 10 明确不符 → 持续阻断（#26 口径，stts2 写成「照给」已改）；
  // 相同的 10 + 10 → 正常核
  assert_eq(
    stts_vrate(probe_bytes(mk(good + stsz_box(10) + stsz_box(20))), 0),
    None,
  )
  assert_eq(
    stts_vrate(probe_bytes(mk(good + stsz_box(10) + stsz_box(10))), 0),
    Some({ num: 10, den: 1, }),
  )
  // 相符的正例：stsz 10 = 表和 10（stsz 在前 / 后）
  assert_eq(
    stts_vrate(probe_bytes(mk(stsz_box(10) + good)), 0),
    Some({ num: 10, den: 1, }),
  )
  // 更正（#26）：这条 stsz 声明 20、实有 20 字节（头 8 + ver/flags 4 + 统一尺寸 1000 + 样本数 10），mk 又在后面接了 stco，
  // 它并没有越出 stbl——是一张完整的统一尺寸表，样本数 10 = stts 总数 10 → 相符照给。真正物理越界的 stsz 在 mp4_stts_parent_test
  let stsz_full = be32(20) + b"stsz" + zeros(4) + be32(1000) + be32(10)
  assert_eq(stsz_full.length(), 20)
  assert_eq(
    stts_vrate(probe_bytes(mk(good + stsz_full)), 0),
    Some({ num: 10, den: 1, }),
  )
}

///|
async test "真正 stsz=0 的分片正例：空 stts + stsz 样本数 0 + mvex/trex 默认 100 + moof trun 无时长 → 帧率来自 trex（10/1）；trun 显式 250 → 4/1；音频轨与 tmcd 不受影响" {
  let empty = stts_box(0, 0, [])
  let trak_v = trak_stbl(
    1,
    "vide",
    1000,
    0,
    st2_stbl(st2_stsd() + st2_stsc() + empty + stsz_box(0) + st2_stco()),
  )
  // 音频轨：stts 1 条 (88200, 1024) / stsz 88200 —— 不动音轨双时长口径
  let trak_a = trak_stbl(
    2,
    "soun",
    44100,
    2048,
    st2_stbl(
      box("stsd", zeros(4) + be32(1) + box("mp4a", zeros(28))) +
      st2_stsc() +
      stts_box(0, 0, [(1, 1024)]) +
      stsz_box(1) +
      st2_stco(),
    ),
  )
  let moov = box(
    "moov",
    mvhd(1000, 0) + trak_v + trak_a + box("mvex", trex(1, 100) + trex(2, 1024)),
  )
  let data = ftyp() +
    moov +
    moof(
      1,
      box(
        "traf",
        tfhd(1, 0x020000, 0) + trun(0x600, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 500),
      ),
    )
  let report = probe_bytes(data)
  assert_eq(report.tracks.length(), 2)
  assert_eq(stts_vrate(report, 0), Some({ num: 10, den: 1, }))
  let data2 = ftyp() +
    moov +
    moof(
      1,
      box(
        "traf",
        tfhd(1, 0x020000, 0) +
        trun_ds(0, [250, 250, 250, 250, 250, 250, 250, 250, 250, 250], 500),
      ),
    )
  assert_eq(stts_vrate(probe_bytes(data2), 0), Some({ num: 4, den: 1, }))
}
