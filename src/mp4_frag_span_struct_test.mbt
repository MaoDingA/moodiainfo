///|
// mp4_frag_span_struct_test.mbt — 分片呈现跨度的结构反例（续测）：先在原件副本（D3 底座）上跑红、再修产品。
// 复用 mp4_frag_span_test.mbt 的 fs_* 手排件（同包黑盒助手）。复核点名的三处疑点：
//  · moof 外层遇坏盒直接 break、末尾不足 8 字节静默 → 没进跨度坏标志
//  · traf 末尾不足 8 字节静默 → 没进坏标志
//  · seg_trun_bad（好 trun 后接坏 trun）只进旧轨坏表 → 没进跨度坏标志
// 另加：坏子盒声明超父（traf 内 / moof 内）、坏 mfhd 版本 / 长度、tfdt 空体、未知 trex、初始采样不一致（stts 声明条数多于实有 → stts_bad）。
// 全部期望：留空（none）。任何一件在原件副本上给出 25898/12800 之类即误报，记首败后修。

///|
/// trun 带显式时长 + data_offset + 尺寸（0x301），off 可指定
fn fs_struct_trun(off : Int32, durs : Array[Int32]) -> Bytes {
  fs_trun_ds(off, durs)
}

///|
/// 结构反例里载荷只需落在 mdat 内：moof 总长（mfhd 16 + traf ≤ ~200）+ 8 + 16 ≤ 240，off 取 424 落在 200000 的 mdat 体内
fn fs_struct_off() -> Int32 {
  424
}

///|
async test "mp4_frag_span 结构反例 · moof 层：好 traf 后跟半截子盒头 1 字节 / 7 字节；子盒声明越过 moof 尾；moof 子盒头坏（size<8）→ 全部留空" {
  let moov = fs_moov(
    fs_trak(1, "vide", 12800, c1_entry("avc1", c1_head(320, 240), b"")),
    vc2_trex(1, 1, 0),
  )
  let good = fs_traf(
    fs_tfhd(1),
    fs_tfdt(0),
    fs_struct_trun(fs_struct_off(), [13098]),
  )
  // moof 声明体长把尾余字节包进去：mfhd + traf + 尾余 N 字节
  let half1 = box("moof", box("mfhd", zeros(8)) + good + zeros(1))
  let half7 = box("moof", box("mfhd", zeros(8)) + good + zeros(7))
  // 子盒声明越过 moof 尾：一个 16 字节的 'free' 盒只给 8 字节头（声明 16，父到头）
  let over_child = box(
    "moof",
    box("mfhd", zeros(8)) + good + be32(16) + b"free",
  )
  // moof 子盒头坏：size = 4（< 8）
  let bad_hdr = box("moof", box("mfhd", zeros(8)) + good + be32(4) + b"free")
  for
    (name, m) in [
      ("tail-1", half1),
      ("tail-7", half7),
      ("child-over-moof", over_child),
      ("bad-child-header", bad_hdr),
    ] {
    let f = ftyp() + moov + m + box("mdat", zeros(200000))
    println("FD4S moof \{name} → \{fs_dur(probe_bytes(f))}")
  }
  assert_eq(
    fs_dur(probe_bytes(ftyp() + moov + half1 + box("mdat", zeros(200000)))),
    "none",
    msg="moof-tail-1",
  )
  assert_eq(
    fs_dur(probe_bytes(ftyp() + moov + half7 + box("mdat", zeros(200000)))),
    "none",
    msg="moof-tail-7",
  )
  assert_eq(
    fs_dur(probe_bytes(ftyp() + moov + over_child + box("mdat", zeros(200000)))),
    "none",
    msg="child-over-moof",
  )
  assert_eq(
    fs_dur(probe_bytes(ftyp() + moov + bad_hdr + box("mdat", zeros(200000)))),
    "none",
    msg="bad-child-header",
  )
  // 对照：干净 moof 照给
  let clean = ftyp() + moov + moof(1, good) + box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(clean)), "13098/12800", msg="clean-positive")
}

///|
async test "mp4_frag_span 结构反例 · traf 层：好 trun 后尾余 1 / 7 字节；子盒声明越过 traf 尾；好 trun 后接坏 trun（体不足 8）；tfhd 后尾余 → 全部留空" {
  let moov = fs_moov(
    fs_trak(1, "vide", 12800, c1_entry("avc1", c1_head(320, 240), b"")),
    vc2_trex(1, 1, 0),
  )
  let good_trun = fs_struct_trun(fs_struct_off(), [13098])
  let cases : Array[(String, Bytes)] = [
    ("traf-tail-1", box("traf", fs_tfhd(1) + fs_tfdt(0) + good_trun + zeros(1))),
    ("traf-tail-7", box("traf", fs_tfhd(1) + fs_tfdt(0) + good_trun + zeros(7))),
    (
      "child-over-traf",
      box("traf", fs_tfhd(1) + fs_tfdt(0) + good_trun + be32(16) + b"free"),
    ),
    (
      "good-then-bad-trun",
      box(
        "traf",
        fs_tfhd(1) + fs_tfdt(0) + good_trun + box("trun", be32(0x100)),
      ),
    ),
    (
      "tfhd-only-tail",
      box("traf", fs_tfhd(1) + fs_tfdt(0) + good_trun + be32(12)),
    ),
  ]
  for (name, traf) in cases {
    let f = ftyp() + moov + moof(1, traf) + box("mdat", zeros(200000))
    let d = fs_dur(probe_bytes(f))
    println("FD4S traf \{name} → \{d}")
  }
  // 逐件断言（分开写，首败后其余仍能看到上面的实测行）
  assert_eq(
    fs_dur(
      probe_bytes(
        ftyp() + moov + moof(1, cases[0].1) + box("mdat", zeros(200000)),
      ),
    ),
    "none",
    msg="traf-tail-1",
  )
  assert_eq(
    fs_dur(
      probe_bytes(
        ftyp() + moov + moof(1, cases[1].1) + box("mdat", zeros(200000)),
      ),
    ),
    "none",
    msg="traf-tail-7",
  )
  assert_eq(
    fs_dur(
      probe_bytes(
        ftyp() + moov + moof(1, cases[2].1) + box("mdat", zeros(200000)),
      ),
    ),
    "none",
    msg="child-over-traf",
  )
  assert_eq(
    fs_dur(
      probe_bytes(
        ftyp() + moov + moof(1, cases[3].1) + box("mdat", zeros(200000)),
      ),
    ),
    "none",
    msg="good-then-bad-trun",
  )
  assert_eq(
    fs_dur(
      probe_bytes(
        ftyp() + moov + moof(1, cases[4].1) + box("mdat", zeros(200000)),
      ),
    ),
    "none",
    msg="tfhd-only-tail",
  )
}

///|
async test "mp4_frag_span 结构反例 · mfhd / tfdt / trex / 初始采样：mfhd 版本 1、mfhd 体 4 字节、tfdt 空体、tfdt 体 4 字节、未知 trex（轨表没有 9）、stts 声明 2 条只给 1 条 → 全部留空" {
  let v_entry = c1_entry("avc1", c1_head(320, 240), b"")
  let one = fs_moov(fs_trak(1, "vide", 12800, v_entry), vc2_trex(1, 1, 0))
  let good = fs_traf(
    fs_tfhd(1),
    fs_tfdt(0),
    fs_struct_trun(fs_struct_off(), [13098]),
  )
  let cases : Array[(String, Bytes)] = [
    ("mfhd-short", box("moof", box("mfhd", be32(0)) + good)),
    (
      "tfdt-empty",
      moof(
        1,
        fs_traf(
          fs_tfhd(1),
          box("tfdt", b""),
          fs_struct_trun(fs_struct_off(), [13098]),
        ),
      ),
    ),
    (
      "tfdt-short",
      moof(
        1,
        fs_traf(
          fs_tfhd(1),
          box("tfdt", zeros(4)),
          fs_struct_trun(fs_struct_off(), [13098]),
        ),
      ),
    ),
  ]
  // mfhd 版本 1：手排 moof（mfhd 体 = 01 00 00 00 + seq）
  let moof_v1 = box(
    "moof",
    box("mfhd", Bytes::from_array([1, 0, 0, 0]) + be32(1)) + good,
  )
  let d_v1 = fs_dur(
    probe_bytes(ftyp() + one + moof_v1 + box("mdat", zeros(200000))),
  )
  assert_eq(d_v1, "none", msg="mfhd-version-1")
  for (name, m) in cases {
    let d = fs_dur(probe_bytes(ftyp() + one + m + box("mdat", zeros(200000))))
    assert_eq(d, "none", msg=name)
  }
  // 未知 trex：轨表只有 1，mvex 里多一条轨 9 的 trex
  let notrex = fs_moov(
    fs_trak(1, "vide", 12800, v_entry),
    vc2_trex(1, 1, 0) + vc2_trex(9, 1, 0),
  )
  let f_unk = ftyp() + notrex + moof(1, good) + box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(f_unk)), "none", msg="unknown-trex")
  // 初始采样不一致：stts 声明 2 条、实给 1 条 → stts_bad
  let bad_stbl = box(
    "stbl",
    box("stsd", zeros(4) + be32(1) + v_entry) +
    st2_stsc() +
    box("stts", zeros(4) + be32(2) + be32(1024) + be32(1)) +
    box("stsz", zeros(12)) +
    st2_stco(),
  )
  let bad_trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(12800, 0) + hdlr("vide") + box("minf", bad_stbl)),
  )
  let f_bad = ftyp() +
    fs_moov(bad_trak, vc2_trex(1, 1, 0)) +
    moof(1, good) +
    box("mdat", zeros(200000))
  assert_eq(fs_dur(probe_bytes(f_bad)), "none", msg="stts-inconsistent")
}
