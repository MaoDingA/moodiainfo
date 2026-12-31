///|
// MP4/MOV stts 定点修订二（#26）黑盒：盒头非法（声明小于头 / largesize 高位置位 / 头不足 / 0x7FFFFFFFFFFFFFFF）不能靠遍历 break 放过；
// 祖先边界（stbl 越 minf、minf 越 mdia、mdia 越 trak；普通 / largesize / size=0）——祖先外的字节本可凑成完整表也不能偷读；
// stsz 明确矛盾持续阻断（多一张冲突或坏表不恢复）；两张变长 stsz 同计数首项不同 → 时间码不按顺序取假起始帧；
// 真实越界的 stsz（物理落在 stbl 之外）。助手在 trex_bitrate_test.mbt / mp4_stts_test.mbt / mp4_stts_bounds_test.mbt / probe_bounds_test.mbt。

///|
fn st3_vrate(
  report : @moodiainfo.Report,
  idx : Int32,
) -> @moodiainfo.Rational? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.frame_rate
    _ => fail("应视频轨")
  }
}

///|
fn st3_vbitrate(report : @moodiainfo.Report, idx : Int32) -> Int64? raise {
  match report.tracks[idx.to_int()] {
    Video(v) => v.bitrate
    _ => fail("应视频轨")
  }
}

///|
/// 好轨（轨 2）：stts 10×100 / stsz 10
fn st3_good_trak2() -> Bytes {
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
/// 轨 1：stbl 自定内容（精确盒长）
fn st3_trak1(stbl : Bytes) -> Bytes {
  let minf = box("minf", stbl)
  box("trak", tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf))
}

///|
async test "盒头非法不能靠遍历 break 放过（同一轨，正序 / 逆序）：好 stts 后跟声明小于头（size 4）/ largesize 高位置位 / largesize 0x7FFFFFFFFFFFFFFF / largesize 头被 stbl 尾截断 / 声明 8 只剩头 → 都是坏表留空；相邻好轨不受影响" {
  let good = stts_box(0, 0, [(10, 100)])
  let sz = stsz_box(10)
  let bads = [
    be32(4) + b"stts", // 声明 4 < 头 8
    be32(1) + b"stts" + b"\x80\x00\x00\x00\x00\x00\x00\x20" + zeros(24), // largesize 高位置位
    be32(1) + b"stts" + b"\x7F\xFF\xFF\xFF\xFF\xFF\xFF\xFF" + zeros(24), // largesize 2^63 − 1
    be32(8) + b"stts", // 声明 8：只有头，体 0 字节
  ]
  for bad in bads {
    let stbl = box(
      "stbl",
      st2_stsd() + st2_stsc() + good + bad + sz + st2_stco(),
    )
    let r = probe_bytes(
      ftyp() +
      box("moov", mvhd(1000, 1000) + st3_trak1(stbl) + st3_good_trak2()),
    )
    assert_eq(r.tracks.length(), 2)
    assert_eq(st3_vrate(r, 0), None)
    assert_eq(st3_vrate(r, 1), Some({ num: 10, den: 1, }))
    // 逆序：坏头在前 → 遍历停在它，好表在后也不读；坏标记粘住 → 留空
    let stbl_rev = box(
      "stbl",
      st2_stsd() + st2_stsc() + bad + good + sz + st2_stco(),
    )
    let rr = probe_bytes(
      ftyp() +
      box("moov", mvhd(1000, 1000) + st3_trak1(stbl_rev) + st3_good_trak2()),
    )
    assert_eq(rr.tracks.length(), 2)
    assert_eq(st3_vrate(rr, 0), None)
    assert_eq(st3_vrate(rr, 1), Some({ num: 10, den: 1, }))
  }
  // largesize 头被 stbl 尾截断：stbl 在 largesize 头的第 12 字节结束（头 16 不够）→ 坏
  let cut_hdr = be32(1) + b"stts" + b"\x00\x00\x00\x00\x00\x00"
  let stbl_cut = box("stbl", st2_stsd() + st2_stsc() + good + cut_hdr)
  let rc = probe_bytes(
    ftyp() +
    box("moov", mvhd(1000, 1000) + st3_trak1(stbl_cut) + st3_good_trak2()),
  )
  assert_eq(st3_vrate(rc, 0), None)
  assert_eq(st3_vrate(rc, 1), Some({ num: 10, den: 1, }))
}

///|
async test "合法 size=0 不受影响：顶层 free 盒 size=0（延伸到文件尾）照常、moov 轨道照报；stbl 内 stts size=0 声明到窗口尾但被 stbl 尾裁住（条目恰好在 stbl 尾凑齐）→ 不认（容器内 size=0 不合法、且声明越过实际尾）" {
  let good = stts_box(0, 0, [(10, 100)])
  let trak = trak_stbl(
    1,
    "vide",
    1000,
    1000,
    st2_stbl(st2_stsd() + st2_stsc() + good + stsz_box(10) + st2_stco()),
  )
  // 顶层 size=0 free：头 8 字节，声明到文件尾；moov 在它之前
  let file = ftyp() +
    box("moov", mvhd(1000, 1000) + trak) +
    be32(0) +
    b"free" +
    zeros(16)
  let r = probe_bytes(file)
  assert_eq(r.container.label(), "MP4")
  assert_eq(st3_vrate(r, 0), Some({ num: 10, den: 1, }))
  // stbl 内 stts size=0 放最后：声明到窗口尾，但 stbl 尾就在这 2 条之后 → 越过实际尾 → 坏
  let zero_stts = be32(0) +
    b"stts" +
    zeros(4) +
    be32(2) +
    be32(10) +
    be32(100) +
    be32(5) +
    be32(200)
  let stbl0 = box(
    "stbl",
    st2_stsd() + st2_stsc() + stsz_box(15) + st2_stco() + zero_stts,
  )
  let r0 = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_trak1(stbl0) + st3_good_trak2()),
  )
  assert_eq(st3_vrate(r0, 0), None)
  assert_eq(st3_vrate(r0, 1), Some({ num: 10, den: 1, }))
}

///|
/// 完整 stbl 体（stsd + stsc + stts + stsz + stco），返回 (体, stts 在体内的起点, stts 长)
fn st3_full_stbl_body(stts : Bytes) -> (Bytes, Int32, Int32) {
  let body = st2_stsd() + st2_stsc() + stts + stsz_box(15) + st2_stco()
  (body, st2_stsd().length() + st2_stsc().length(), stts.length())
}

///|
/// 一条轨：trak(trak_len) → mdia(mdia_len) → minf(minf_len) → stbl(stbl_len) → 体；各层声明长度由调用方给，
/// 物理字节连续摆放：祖先外的部分就是后面跟的字节（可能属于下一个盒 / 轨）
fn st3_nested(
  stbl_body : Bytes,
  stbl_len~ : Int32,
  minf_len~ : Int32,
  mdia_len~ : Int32,
  trak_len~ : Int32,
) -> Bytes {
  let stbl = be32(stbl_len) + b"stbl" + stbl_body
  let minf = be32(minf_len) + b"minf" + stbl
  let mdia = be32(mdia_len) + b"mdia" + mdhd(1000, 1000) + hdlr("vide") + minf
  let trak = be32(trak_len) + b"trak" + tkhd(1) + mdia
  trak
}

///|
async test "祖先边界：stbl 越 minf / minf 越 mdia / mdia 越 trak（普通 size）——完整 stts 的后半截落在祖先之外、字节本可凑成完整表，也不能偷读（帧率 None），相邻好轨不受污染，样本索引不借祖先外的字节（码率 None）；祖先长给足时同一字节照给" {
  let stts = stts_box(0, 0, [(10, 100), (5, 200)])
  let (body, stts_at, stts_len) = st3_full_stbl_body(stts)
  assert_eq(stts_len, 32)
  let stbl_len = 8 + body.length()
  // 三层祖先都在 stts 的第一条之后结束（stts 内 16 字节处）
  let cut_in_stts = stts_at + 16
  let stbl_len_cut = 8 + cut_in_stts
  let minf_len_full = 8 + stbl_len
  let mdia_len_full = 8 +
    mdhd(1000, 1000).length() +
    hdlr("vide").length() +
    minf_len_full
  let trak_len_full = 8 + tkhd(1).length() + mdia_len_full
  // 好轨放在前面、坏轨放在后面（坏轨的尾字节会被 moov 遍历当成下一盒头读成垃圾而停，好轨已收齐、不受污染）
  // stbl 越 minf：stbl 声明完整，minf 只包到 stts 第一条
  let trak_a = st3_nested(
    body,
    stbl_len~,
    minf_len=8 + stbl_len_cut,
    mdia_len=8 +
      mdhd(1000, 1000).length() +
      hdlr("vide").length() +
      8 +
      stbl_len_cut,
    trak_len=8 +
      tkhd(1).length() +
      8 +
      mdhd(1000, 1000).length() +
      hdlr("vide").length() +
      8 +
      stbl_len_cut,
  )
  let ra = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_a),
  )
  assert_eq(ra.tracks.length(), 2)
  assert_eq(st3_vrate(ra, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(ra, 1), None)
  assert_eq(st3_vbitrate(ra, 1), None)
  // minf 越 mdia：minf / stbl 声明完整，mdia 只包到 stts 第一条
  let trak_b = st3_nested(
    body,
    stbl_len~,
    minf_len=minf_len_full,
    mdia_len=8 +
      mdhd(1000, 1000).length() +
      hdlr("vide").length() +
      8 +
      stbl_len_cut,
    trak_len=8 +
      tkhd(1).length() +
      8 +
      mdhd(1000, 1000).length() +
      hdlr("vide").length() +
      8 +
      stbl_len_cut,
  )
  let rb = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_b),
  )
  assert_eq(rb.tracks.length(), 2)
  assert_eq(st3_vrate(rb, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(rb, 1), None)
  // mdia 越 trak：trak 只包到 stts 第一条；后半截字节物理上跟在 trak 之后（moov 尾）
  let trak_c = st3_nested(
    body,
    stbl_len~,
    minf_len=minf_len_full,
    mdia_len=mdia_len_full,
    trak_len=8 +
      tkhd(1).length() +
      8 +
      mdhd(1000, 1000).length() +
      hdlr("vide").length() +
      8 +
      stbl_len_cut,
  )
  let rc = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_c),
  )
  assert_eq(rc.tracks.length(), 2)
  assert_eq(st3_vrate(rc, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(rc, 1), None)
  // 对照：三层都给足 → 同一段字节就是合法表 → 照给（并列取较小 100）
  let trak_ok = st3_nested(
    body,
    stbl_len~,
    minf_len=minf_len_full,
    mdia_len=mdia_len_full,
    trak_len=trak_len_full,
  )
  let rok = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_ok),
  )
  assert_eq(rok.tracks.length(), 2)
  assert_eq(st3_vrate(rok, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(rok, 1), Some({ num: 10, den: 1, }))
}

///|
async test "祖先边界（largesize stts）：stbl 声明完整、minf 只包到 largesize stts 的第一条 → 剩余字节在 minf 外，不偷读；给足时照给" {
  let body = zeros(4) + be32(2) + be32(10) + be32(100) + be32(5) + be32(200)
  let large_stts = st2_largesize(b"stts", body, extra=0L)
  assert_eq(large_stts.length(), 16 + body.length())
  let stbl_body = st2_stsd() +
    st2_stsc() +
    large_stts +
    stsz_box(15) +
    st2_stco()
  let stbl_len = 8 + stbl_body.length()
  let cut = st2_stsd().length() + st2_stsc().length() + 16 + 8 + 8 // largesize 头 16 + full box 头 8 + 第一条 8
  let minf_len_full = 8 + stbl_len
  let mdia_len_full = 8 +
    mdhd(1000, 1000).length() +
    hdlr("vide").length() +
    minf_len_full
  let trak_cut = st3_nested(
    stbl_body,
    stbl_len~,
    minf_len=8 + 8 + cut,
    mdia_len=8 + mdhd(1000, 1000).length() + hdlr("vide").length() + 8 + 8 + cut,
    trak_len=8 +
      tkhd(1).length() +
      8 +
      mdhd(1000, 1000).length() +
      hdlr("vide").length() +
      8 +
      8 +
      cut,
  )
  let r = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_cut),
  )
  assert_eq(r.tracks.length(), 2)
  assert_eq(st3_vrate(r, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(r, 1), None)
  let trak_ok = st3_nested(
    stbl_body,
    stbl_len~,
    minf_len=minf_len_full,
    mdia_len=mdia_len_full,
    trak_len=8 + tkhd(1).length() + mdia_len_full,
  )
  let rok = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_ok),
  )
  assert_eq(st3_vrate(rok, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(rok, 1), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(rok, 0), Some({ num: 10, den: 1, }))
}

///|
async test "stsz 明确矛盾持续阻断：stts 总数 10；stsz 20 单张 / 20+10 / 10+20 / 20+坏（版本 1）/ 坏+20 / 20+10+20 → 都留空；10+10 → 照给；10+坏 → 照给（核不了不当矛盾）；20 单张时码率不借表恢复（None）" {
  let good = stts_box(0, 0, [(10, 100)])
  let bad = st2_stsz_raw(0x01000000, 1000, 10, b"")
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
  assert_eq(st3_vrate(probe_bytes(mk(good + stsz_box(20))), 0), None)
  assert_eq(
    st3_vrate(probe_bytes(mk(good + stsz_box(20) + stsz_box(10))), 0),
    None,
  )
  assert_eq(
    st3_vrate(probe_bytes(mk(good + stsz_box(10) + stsz_box(20))), 0),
    None,
  )
  assert_eq(st3_vrate(probe_bytes(mk(good + stsz_box(20) + bad)), 0), None)
  assert_eq(st3_vrate(probe_bytes(mk(good + bad + stsz_box(20))), 0), None)
  assert_eq(
    st3_vrate(
      probe_bytes(mk(good + stsz_box(20) + stsz_box(10) + stsz_box(20))),
      0,
    ),
    None,
  )
  assert_eq(
    st3_vrate(probe_bytes(mk(good + stsz_box(10) + stsz_box(10))), 0),
    Some({ num: 10, den: 1, }),
  )
  assert_eq(
    st3_vrate(probe_bytes(mk(good + stsz_box(10) + bad)), 0),
    Some({ num: 10, den: 1, }),
  )
  let r20 = probe_bytes(mk(good + stsz_box(20)))
  assert_eq(st3_vbitrate(r20, 0), None)
  assert_eq(r20.tracks.length(), 1)
}

///|
/// 真实越界的 stsz：stbl 在 stsz 的第 12 字节（头 + ver/flags + uniform + count）就结束，声明 20（变长表 2 条在 stbl 外）
/// —— 损坏（核不了）→ stts 照给；同一 stsz 完整落在 stbl 内且样本数 20 → 明确矛盾 → 留空
async test "真实越界的 stsz：物理落在 stbl 外 → 损坏不借（帧率照给、码率 None）；完整落在 stbl 内的 20 → 明确矛盾留空" {
  let good = stts_box(0, 0, [(10, 100)])
  // stsz 声明 28（体 20 = 头 12 + 变长表 2 条 8），stbl 只包到前 20 字节（头 + ver/flags + uniform + count）；
  // 表项 8 字节物理上跟在 stbl 外（stco 之前）
  let over_hdr = be32(28) + b"stsz" + zeros(4) + be32(0) + be32(2)
  assert_eq(over_hdr.length(), 20)
  let stbl_over = box("stbl", st2_stsd() + st2_stsc() + good + over_hdr)
  let minf_over = box(
    "minf",
    stbl_over +
    be32(8) +
    be32(100) +
    box("stco", zeros(4) + be32(1) + be32(1024)),
  )
  let trak_over = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + minf_over),
  )
  let r = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + st3_good_trak2() + trak_over),
  )
  assert_eq(r.tracks.length(), 2)
  assert_eq(st3_vrate(r, 0), Some({ num: 10, den: 1, }))
  assert_eq(st3_vrate(r, 1), Some({ num: 10, den: 1, }))
  assert_eq(st3_vbitrate(r, 1), None)
  // 完整的变长 stsz（count 2 ≠ stts 10）→ 明确矛盾
  let full = st2_stsz_raw(0, 0, 2, be32(8) + be32(100))
  let stbl_full = box(
    "stbl",
    st2_stsd() + st2_stsc() + good + full + st2_stco(),
  )
  let trak_full = box(
    "trak",
    tkhd(1) +
    box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl_full)),
  )
  let rf = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + trak_full + st3_good_trak2()),
  )
  assert_eq(st3_vrate(rf, 0), None)
}

///|
fn st3_tkhd_tmcd() -> Bytes {
  b"\x00\x00\x00\x28tkhd" +
  b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03" +
  b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"
}

///|
/// mvhd v0（28 = 头 8 + ver/flags 4 + creation 4 + modification 4 + timescale 44100 + duration 88200 = 0x00015888；与既有夹具同形）
fn st3_mvhd_tc() -> Bytes {
  b"\x00\x00\x00\x1Cmvhd" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\xAC\x44" +
  b"\x00\x01\x58\x88"
}

///|
fn st3_hdlr_tmcd() -> Bytes {
  b"\x00\x00\x00\x14hdlr" + b"\x00\x00\x00\x00" + b"\x00\x00\x00\x00" + b"tmcd"
}

///|
fn st3_stsd_tmcd() -> Bytes {
  b"\x00\x00\x00\x31stsd" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  bb_tmcd_entry
}

///|
fn st3_co64_tmcd(payload_at : Int64) -> Bytes {
  let off = Bytes::from_array([
    ((payload_at >> 56) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 48) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 40) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 32) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 24) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 16) & 0xFFL).to_int().to_byte(),
    ((payload_at >> 8) & 0xFFL).to_int().to_byte(),
    (payload_at & 0xFFL).to_int().to_byte(),
  ])
  b"\x00\x00\x00\x18co64" + b"\x00\x00\x00\x00" + b"\x00\x00\x00\x01" + off
}

///|
fn st3_stsc_tmcd() -> Bytes {
  b"\x00\x00\x00\x1Cstsc" +
  b"\x00\x00\x00\x00" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x01" +
  b"\x00\x00\x00\x01"
}

///|
/// tmcd 轨：hdlr(tmcd) + minf(stbl(stsd + 自定 stsz 们 + co64 + stsc))，co64 指向 payload_at
fn st3_tmcd_moov(stsz_boxes : Bytes, payload_at : Int64) -> Bytes {
  let stbl = box(
    "stbl",
    st3_stsd_tmcd() + stsz_boxes + st3_co64_tmcd(payload_at) + st3_stsc_tmcd(),
  )
  let minf = box("minf", stbl)
  let mdia = box("mdia", st3_hdlr_tmcd() + minf)
  let trak = box("trak", st3_tkhd_tmcd() + mdia)
  box("moov", st3_mvhd_tc() + trak)
}

///|
/// 变长 stsz（uniform 0、count 1、首项 first）
fn st3_var_stsz(first : Int32) -> Bytes {
  st2_stsz_raw(0, 0, 1, be32(first))
}

///|
async test "两张变长 stsz 同计数（1）首项不同（4 与 8）：时间码不按顺序取假起始帧——两种顺序 start_frame 都留空；两张完全相同（首项 4）→ 照给 90000；帧率口径不受影响（tmcd 轨无视频帧率）" {
  // 文件：ftyp(16) @0；free（largesize 头 16 字节、声明 16 = 空盒）@16；mdat @32（8 + 4 字节载荷 = 90000，载荷 @40）；
  // moov @44（与既有 >4GiB 夹具同形：ftyp / largesize free / mdat / moov 顺序；首版用 8 字节 free 时时间码留空，见校验单）
  let payload_at = 40L
  let mdat = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  assert_eq(mdat.length(), 12)
  let prefix = bb_ftyp + bb_largesize_box(b"free", 0, 16)
  assert_eq(prefix.length(), 32)
  // 对照 00：既有夹具的 moov（bb_tmcd_moov_co64，co64 指 32）放到本文件布局里 → 90000（证明布局本身可用）
  let moov_existing = bb_tmcd_moov_co64(b"\x00\x00\x00\x00\x00\x00\x00\x28")
  let r_ctrl = probe_bytes(prefix + mdat + moov_existing)
  inspect(r_ctrl.tracks.length(), content="1")
  inspect(r_ctrl.container.label(), content="MP4")
  // 既有夹具的 tmcd 条目：TimeScale 12800 / FrameDuration 512 / 标志 1；样本数 1（统一尺寸 stsz count 1）；起始帧 90000
  match r_ctrl.tracks[0] {
    Timecode(tc) => {
      assert_eq(tc.start_frame, Some(90000))
      assert_eq(tc.frame_count, Some(1))
      assert_eq(tc.timescale, Some(12800))
      assert_eq(tc.frame_duration, Some(512))
      assert_eq(tc.flags, Some(1))
    }
    _ => fail("应时间码轨")
  }
  assert_eq(tc_start(r_ctrl.tracks), Some(90000))
  // 对照 0：与既有夹具同形的统一尺寸 stsz（4 / 1）→ 起始帧 90000（证明本夹具其它部分与既有同口径）
  let mine = st3_tmcd_moov(st2_stsz_raw(0, 4, 1, b""), payload_at)
  // 构件长度手算：tkhd 40、mvhd 28、hdlr 20、stsd 49、co64 24、stsc 28、tmcd 条目 33 → moov 249，且与既有夹具逐字节同
  assert_eq(st3_tkhd_tmcd().length(), 40)
  assert_eq(st3_mvhd_tc().length(), 28)
  assert_eq(st3_hdlr_tmcd().length(), 20)
  assert_eq(st3_stsd_tmcd().length(), 49)
  assert_eq(st3_co64_tmcd(payload_at).length(), 24)
  assert_eq(st3_stsc_tmcd().length(), 28)
  assert_eq(bb_tmcd_entry.length(), 33)
  assert_eq(mine.length(), 249)
  assert_eq(mine == moov_existing, true)
  let r_u = probe_bytes(prefix + mdat + mine)
  assert_eq(r_u.tracks.length(), 1)
  match r_u.tracks[0] {
    Timecode(tc) => {
      assert_eq(tc.start_frame, Some(90000))
      assert_eq(tc.frame_count, Some(1))
      assert_eq(tc.timescale, Some(12800))
      assert_eq(tc.frame_duration, Some(512))
    }
    _ => fail("应时间码轨")
  }
  // 对照：单张变长 stsz 首项 4 → 起始帧 90000（和既有统一尺寸 4 的夹具同值）
  assert_eq(st3_var_stsz(4).length(), 24)
  let r_v = probe_bytes(
    prefix + mdat + st3_tmcd_moov(st3_var_stsz(4), payload_at),
  )
  match r_v.tracks[0] {
    Timecode(tc) => {
      assert_eq(tc.start_frame, Some(90000))
      assert_eq(tc.frame_count, Some(1))
      assert_eq(tc.timescale, Some(12800))
      assert_eq(tc.frame_duration, Some(512))
    }
    _ => fail("应时间码轨")
  }
  assert_eq(tc_start(r_v.tracks), Some(90000))
  // 两张相同 → 照给
  assert_eq(
    tc_start(
      probe_bytes(
        prefix +
        mdat +
        st3_tmcd_moov(st3_var_stsz(4) + st3_var_stsz(4), payload_at),
      ).tracks,
    ),
    Some(90000),
  )
  // 两张不同（4 / 8）→ 两种顺序都留空
  assert_eq(
    tc_start(
      probe_bytes(
        prefix +
        mdat +
        st3_tmcd_moov(st3_var_stsz(4) + st3_var_stsz(8), payload_at),
      ).tracks,
    ),
    None,
  )
  assert_eq(
    tc_start(
      probe_bytes(
        prefix +
        mdat +
        st3_tmcd_moov(st3_var_stsz(8) + st3_var_stsz(4), payload_at),
      ).tracks,
    ),
    None,
  )
  // 首项 8 单张 → 不是 4 字节帧号，本来就不给（既有口径）
  assert_eq(
    tc_start(
      probe_bytes(prefix + mdat + st3_tmcd_moov(st3_var_stsz(8), payload_at)).tracks,
    ),
    None,
  )
}

///|
/// 把 n 张同样本数的 stsz 拼起来
fn st3_n_stsz(n : Int32, count : Int32) -> Bytes {
  let mut out = b""
  let mut i = 0
  while i < n {
    out = out + stsz_box(count)
    i = i + 1
  }
  out
}

///|
/// #26 补项：矛盾不受条数限制——前 8 张 10、第 9 张 20 / 矛盾在开头 / 中间 / 最后、全同 9 张、坏表后再接合法冲突、
/// 第 9 张高位：都按「任何一张不符就持续阻断」留空；全同 → 照给（常量空间的最小 / 最大值核，没有条数上限）
async test "stsz 矛盾不受条数限制：9 张表里只有第 9 张是 20（或开头 / 中间 / 最后）、全同 9 张 10、坏表 + 8×10 + 20、第 9 张高位 → 留空；9×10 → 照给" {
  let good = stts_box(0, 0, [(10, 100)])
  let bad = st2_stsz_raw(0x01000000, 1000, 10, b"")
  let hi = st2_stsz_raw(0, 1000, 0x80000001, b"")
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
  // 第 9 张才是 20：前 8 张 10 都相符，旧的有界数组只记前 8 张会漏掉 → 必须留空
  assert_eq(
    st3_vrate(probe_bytes(mk(good + st3_n_stsz(8, 10) + stsz_box(20))), 0),
    None,
  )
  // 矛盾在开头 / 中间 / 最后
  assert_eq(
    st3_vrate(probe_bytes(mk(good + stsz_box(20) + st3_n_stsz(8, 10))), 0),
    None,
  )
  assert_eq(
    st3_vrate(
      probe_bytes(
        mk(good + st3_n_stsz(4, 10) + stsz_box(20) + st3_n_stsz(4, 10)),
      ),
      0,
    ),
    None,
  )
  assert_eq(
    st3_vrate(
      probe_bytes(
        mk(good + st3_n_stsz(3, 10) + stsz_box(20) + st3_n_stsz(5, 10)),
      ),
      0,
    ),
    None,
  )
  // 全同 9 张 10 → 照给
  assert_eq(
    st3_vrate(probe_bytes(mk(good + st3_n_stsz(9, 10))), 0),
    Some({ num: 10, den: 1, }),
  )
  // 坏表 + 8 张 10 + 第 9 张 20（坏表不借、矛盾仍阻断）
  assert_eq(
    st3_vrate(probe_bytes(mk(good + bad + st3_n_stsz(8, 10) + stsz_box(20))), 0),
    None,
  )
  // 第 9 张高位
  assert_eq(st3_vrate(probe_bytes(mk(good + st3_n_stsz(8, 10) + hi)), 0), None)
  // 只有坏表 + 8 张 10（无矛盾）→ 照给（损坏不借但不当矛盾）
  assert_eq(
    st3_vrate(probe_bytes(mk(good + bad + st3_n_stsz(8, 10))), 0),
    Some({ num: 10, den: 1, }),
  )
}
