///|
// mp4_aac2 黑盒：mp4_aac1 的 esds 接入三处补正——
// ① 拒重复：第二张 esds（不论字节异同）→ 整条不采信；子盒链走不完（坏盒 / size 0 / 越尾）→ 不采信，哪怕坏盒前已有合法 esds、
//    或坏盒后还挂着冲突配置；不再比较副本字节、不留只为比较的位置 / 长度。
// ② 实际音频分片黑盒：复用 mp4_vc_test.mbt 的 vc2_trex / vc2_tfhd_desc / vc2_traf 与 trex_bitrate_test.mbt 的 moof / trun，
//    轨是 soun + mp4a + esds（固定头 0/0），测 trex 1 / 2 / 0、tfhd 显式 1 / 2 / 0 / 置位缺字段、未指定按 trex、同轨多片冲突、
//    moof 在 moov 前、邻轨对照——明确哪条实际进入筛选。
// ③ 超长 esds（体 > 64 KiB，用合法未知描述符填充）不整块拷贝、不采信；接近上限的仍按结构走。
// 固定头非零不覆盖、AAC-LC 范围不变（mp4_aac_test.mbt 原测保留，只按令改 :277 的同字节重复预期与坏盒后预期）。
// 助手复用 mp4_aac_test.mbt（a4_entry / a4_file / esds_box / asc_lc / a4_facts）与 trex_bitrate_test.mbt / mp4_stts_bounds_test.mbt。

///|
/// 音频分片文件：ftyp + moov(mvhd + soun 轨(stsd + 空 stsc + 空 stts/stsz/stco + mvex(trex 们))) + moof 们 + mdat；moof_before 可改顺序
fn a5_frag_file(
  stsd : Bytes,
  trexs : Bytes,
  moofs : Bytes,
  moof_before~ : Bool = false,
) -> Bytes {
  let stbl = box(
    "stbl",
    stsd +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  let trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("soun") + box("minf", stbl)),
  )
  let mvex = box("mvex", trexs)
  let moov = box("moov", mvhd(1000, 1000) + trak + mvex)
  let mdat = box("mdat", zeros(1000))
  if moof_before {
    ftyp() + moofs + moov + mdat
  } else {
    ftyp() + moov + moofs + mdat
  }
}

///|
/// 音频轨的 stsd（mp4a 固定头 0/0 + esds ASC 48000/2）
fn a5_stsd(children~ : Bytes = b"") -> Bytes {
  let es = esds_box(asc_lc(3, 2))
  let inner = if children.length() > 0 { es + children } else { es }
  box("stsd", zeros(4) + be32(1) + a4_entry(0, 0, inner))
}

///|
/// 一个 moof：seq + traf(tfhd + trun)
fn a5_moof(seq : Int32, tfhd : Bytes) -> Bytes {
  moof(seq, box("traf", tfhd + trun(0x100, [10], 1000)))
}

///|
/// 描述符 size 的变长编码（每字节低 7 位、高位续，最短编码；mp4_aac_test.mbt 的 desc 只到 2 字节，60000 要 3 字节）
fn a5_desc_len(n : Int32) -> Bytes {
  let mut nbytes = 1
  let mut tmp = n
  while tmp >= 128 {
    nbytes = nbytes + 1
    tmp = tmp >> 7
  }
  let out : Array[Byte] = []
  let mut i = nbytes - 1
  while i >= 0 {
    let x = (n >> (7 * i)) & 0x7F
    out.push((if i > 0 { 0x80 } else { 0 }) | x.to_byte())
    i = i - 1
  }
  Bytes::from_array(out)
}

///|
fn a5_desc(tag : Int32, body : Bytes) -> Bytes {
  Bytes::from_array([tag.to_byte()]) + a5_desc_len(body.length()) + body
}

///|
/// 带 0x62 未知描述符（n 字节）垫在 ES 里的 esds 盒（DSI 仍是 48000/2）
fn a5_padded_esds(n : Int32) -> Bytes {
  let pad = a5_desc(0x62, Bytes::make(n, 0x00))
  let dc = a5_desc(
    4,
    Bytes::from_array([0x40, 0x15]) +
    b"\x00\x00\x00" +
    b"\x00\x01\x00\x00" +
    b"\x00\x00\x80\x00" +
    a5_desc(5, asc_lc(3, 2)),
  )
  let es = a5_desc(3, b"\x00\x01\x00" + dc + pad)
  box("esds", b"\x00\x00\x00\x00" + es)
}

///|
async test "mp4_aac2 拒重复：两张逐字同的 esds → 留空；两张不同 → 留空；三张同 → 留空；前后顺序（不同在前 / 同在前）都留空；轨仍在、codec_id 仍 mp4a、固定头写了的（2/44100）不受影响仍 44100/2" {
  let e = esds_box(asc_lc(3, 2))
  let e2 = esds_box(asc_lc(4, 2))
  let same = probe_bytes(a4_file(a4_entry(0, 0, e + e)))
  assert_eq(a4_facts(same).2 + "/" + a4_facts(same).3, "none/none")
  let diff = probe_bytes(a4_file(a4_entry(0, 0, e + e2)))
  assert_eq(a4_facts(diff).2 + "/" + a4_facts(diff).3, "none/none")
  let three = probe_bytes(a4_file(a4_entry(0, 0, e + e + e)))
  assert_eq(a4_facts(three).2 + "/" + a4_facts(three).3, "none/none")
  let r1 = probe_bytes(a4_file(a4_entry(0, 0, e2 + e)))
  assert_eq(a4_facts(r1).2 + "/" + a4_facts(r1).3, "none/none")
  let r2 = probe_bytes(a4_file(a4_entry(0, 0, e + e2 + e)))
  assert_eq(a4_facts(r2).2 + "/" + a4_facts(r2).3, "none/none")
  let kept = probe_bytes(a4_file(a4_entry(2, 44100, e + e)))
  let f = a4_facts(kept)
  assert_eq((f.0, f.1, f.2, f.3), ("aac", "mp4a", "44100", "2"))
}

///|
async test "mp4_aac2 子盒链走不完不采信：合法 esds 后跟坏盒（非 esds 类型：size 0 / 越条目尾 / 头 7 字节的 dinf、bogu；A 初版只认 esds 类型的坏盒，非 esds 坏盒照样放过 → 本实现补正）、坏盒后再挂冲突 esds、两个 esds 之间夹坏盒 → 全部留空；坏盒在合法 esds 之前也留空" {
  let e = esds_box(asc_lc(3, 2))
  let e2 = esds_box(asc_lc(4, 2))
  let zero = be32(0) + b"dinf"
  let over = be32(100000) + b"bogu" + Bytes::make(4, 0x00)
  let short = be32(7) + b"dinf" + b"\x00"
  for bad in [zero, over, short] {
    let r = probe_bytes(a4_file(a4_entry(0, 0, e + bad)))
    assert_eq(a4_facts(r).2 + "/" + a4_facts(r).3, "none/none", msg="good+bad")
    let r2 = probe_bytes(a4_file(a4_entry(0, 0, bad + e2)))
    assert_eq(
      a4_facts(r2).2 + "/" + a4_facts(r2).3,
      "none/none",
      msg="bad+conflict",
    )
    let r3 = probe_bytes(a4_file(a4_entry(0, 0, e + bad + e2)))
    assert_eq(
      a4_facts(r3).2 + "/" + a4_facts(r3).3,
      "none/none",
      msg="good+bad+conflict",
    )
    let r4 = probe_bytes(a4_file(a4_entry(0, 0, bad + e)))
    assert_eq(
      a4_facts(r4).2 + "/" + a4_facts(r4).3,
      "none/none",
      msg="bad+good",
    )
  }
  // 对照：无关的合法子盒（dinf）夹在 esds 前后不坏链 → 照补
  let dinf = box("dinf", box("dref", zeros(4) + be32(1) + box("url ", be32(1))))
  let ok = probe_bytes(a4_file(a4_entry(0, 0, dinf + e + dinf)))
  assert_eq(a4_facts(ok).2 + "/" + a4_facts(ok).3, "48000/2")
}

///|
async test "mp4_aac2 超长 esds：体 > 64 KiB（70000 B 合法未知描述符）→ 不采信、留空；接近上限（60000 B）仍按结构走 → 48000/2；描述符 size 3 字节编码照解" {
  let big = probe_bytes(a4_file(a4_entry(0, 0, a5_padded_esds(70000))))
  assert_eq(a4_facts(big).2 + "/" + a4_facts(big).3, "none/none")
  let near = probe_bytes(a4_file(a4_entry(0, 0, a5_padded_esds(60000))))
  assert_eq(a4_facts(near).2 + "/" + a4_facts(near).3, "48000/2")
  let mid = probe_bytes(a4_file(a4_entry(0, 0, a5_padded_esds(200))))
  assert_eq(a4_facts(mid).2 + "/" + a4_facts(mid).3, "48000/2")
}

///|
async test "mp4_aac2 分片音频轨 · trex：无 trex（未知，单描述）→ 补；trex 1 → 补；trex 2 / 0 / 高位 → 不补；tfhd 不带描述字段" {
  let noTrex = probe_bytes(
    a5_frag_file(a5_stsd(), b"", a5_moof(1, box("tfhd", be32(0) + be32(1)))),
  )
  assert_eq(a4_facts(noTrex).2 + "/" + a4_facts(noTrex).3, "48000/2")
  let t1 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 1, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(a4_facts(t1).2 + "/" + a4_facts(t1).3, "48000/2")
  let t2 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 2, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(a4_facts(t2).2 + "/" + a4_facts(t2).3, "none/none")
  let t0 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 0, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(a4_facts(t0).2 + "/" + a4_facts(t0).3, "none/none")
  let th = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 0x80000001, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(a4_facts(th).2 + "/" + a4_facts(th).3, "none/none")
  let init = probe_bytes(a5_frag_file(a5_stsd(), vc2_trex(1, 1, 10), b""))
  assert_eq(a4_facts(init).2 + "/" + a4_facts(init).3, "48000/2")
}

///|
async test "mp4_aac2 分片音频轨 · tfhd：显式 1 → 补；显式 2 / 0 → 不补；置位却缺字段 → 不补；未写描述字段按 trex（trex 1 补、trex 2 不补）；trex 2 但 tfhd 显式 1 → 仍不补（两道合起来）" {
  let tf1 = probe_bytes(
    a5_frag_file(a5_stsd(), b"", a5_moof(1, vc2_tfhd_desc(1, 1))),
  )
  assert_eq(a4_facts(tf1).2 + "/" + a4_facts(tf1).3, "48000/2")
  let tf2 = probe_bytes(
    a5_frag_file(a5_stsd(), b"", a5_moof(1, vc2_tfhd_desc(1, 2))),
  )
  assert_eq(a4_facts(tf2).2 + "/" + a4_facts(tf2).3, "none/none")
  let tf0 = probe_bytes(
    a5_frag_file(a5_stsd(), b"", a5_moof(1, vc2_tfhd_desc(1, 0))),
  )
  assert_eq(a4_facts(tf0).2 + "/" + a4_facts(tf0).3, "none/none")
  let tfMissing = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      b"",
      a5_moof(1, vc2_tfhd_desc(1, 1, with_field=false)),
    ),
  )
  assert_eq(a4_facts(tfMissing).2 + "/" + a4_facts(tfMissing).3, "none/none")
  let byTrex1 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 1, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(a4_facts(byTrex1).2 + "/" + a4_facts(byTrex1).3, "48000/2")
  let byTrex2 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 2, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(a4_facts(byTrex2).2 + "/" + a4_facts(byTrex2).3, "none/none")
  let both = probe_bytes(
    a5_frag_file(a5_stsd(), vc2_trex(1, 2, 10), a5_moof(1, vc2_tfhd_desc(1, 1))),
  )
  assert_eq(a4_facts(both).2 + "/" + a4_facts(both).3, "none/none")
}

///|
async test "mp4_aac2 分片音频轨 · 同轨多片冲突与顺序：trex 1 + 两片都显式 1 → 补；trex 1 + 第二片显式 2 → 不补；trex 1 + 第二片置位缺字段 → 不补；moof 在 moov 前（trex 1 补 / trex 2 不补）" {
  let both1 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 1, 10),
      a5_moof(1, vc2_tfhd_desc(1, 1)) + a5_moof(2, vc2_tfhd_desc(1, 1)),
    ),
  )
  assert_eq(a4_facts(both1).2 + "/" + a4_facts(both1).3, "48000/2")
  let conflict = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 1, 10),
      a5_moof(1, vc2_tfhd_desc(1, 1)) + a5_moof(2, vc2_tfhd_desc(1, 2)),
    ),
  )
  assert_eq(a4_facts(conflict).2 + "/" + a4_facts(conflict).3, "none/none")
  let missing2 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 1, 10),
      a5_moof(1, vc2_tfhd_desc(1, 1)) +
      a5_moof(2, vc2_tfhd_desc(1, 1, with_field=false)),
    ),
  )
  assert_eq(a4_facts(missing2).2 + "/" + a4_facts(missing2).3, "none/none")
  let before = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 1, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
      moof_before=true,
    ),
  )
  assert_eq(a4_facts(before).2 + "/" + a4_facts(before).3, "48000/2")
  let before2 = probe_bytes(
    a5_frag_file(
      a5_stsd(),
      vc2_trex(1, 2, 10),
      a5_moof(1, box("tfhd", be32(0) + be32(1))),
      moof_before=true,
    ),
  )
  assert_eq(a4_facts(before2).2 + "/" + a4_facts(before2).3, "none/none")
}

///|
/// 空分片 stbl（stsc / stts / stsz / stco 全空）+ 给定 stsd
fn a5_empty_stbl(stsd : Bytes) -> Bytes {
  box(
    "stbl",
    stsd +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
}

///|
async test "mp4_aac2 分片 · 邻轨对照：同文件两条分片轨——轨 1 vide（avc1 64×64 头写 0 + avcC 8 位）trex 2 不借 avcC；轨 2 soun（mp4a 0/0 + esds）trex 1 → 音频补 48000/2、视频位深 / 尺寸不借；两条都 trex 1 → 视频借 avcC 位深 8、音频照补；各走各的描述选择" {
  let avc1 = c1_entry("avc1", c1_head(0, 0), vc2_avcc_box())
  let stsd_v = box("stsd", zeros(4) + be32(1) + avc1)
  let trak_v = box(
    "trak",
    tkhd(1) +
    box(
      "mdia",
      mdhd(1000, 1000) + hdlr("vide") + box("minf", a5_empty_stbl(stsd_v)),
    ),
  )
  let trak_a = box(
    "trak",
    tkhd(2) +
    box(
      "mdia",
      mdhd(1000, 1000) + hdlr("soun") + box("minf", a5_empty_stbl(a5_stsd())),
    ),
  )
  let traf_v = box("traf", vc2_tfhd_desc(1, 1) + trun(0x100, [10], 1000))
  let traf_a = box("traf", vc2_tfhd_desc(2, 1) + trun(0x100, [10], 1000))
  let one_moof = moof(1, traf_v + traf_a)
  let file_v2 = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      trak_v +
      trak_a +
      box("mvex", vc2_trex(1, 2, 10) + vc2_trex(2, 1, 10)),
    ) +
    one_moof +
    box("mdat", zeros(1000))
  let r = probe_bytes(file_v2)
  assert_eq(r.tracks.length(), 2)
  let v = vc2_vc(r, 0)
  assert_eq((v.width, v.height, v.bit_depth), (0, 0, None))
  let a = a4_audio(r)
  assert_eq((a.sample_rate.unwrap(), a.channels.unwrap()), (48000, 2))
  let file_v1 = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      trak_v +
      trak_a +
      box("mvex", vc2_trex(1, 1, 10) + vc2_trex(2, 1, 10)),
    ) +
    one_moof +
    box("mdat", zeros(1000))
  let r1 = probe_bytes(file_v1)
  let v1 = vc2_vc(r1, 0)
  assert_eq(v1.bit_depth, Some(8))
  let a1 = a4_audio(r1)
  assert_eq((a1.sample_rate.unwrap(), a1.channels.unwrap()), (48000, 2))
}
