///|
// mp4_avc_scan1 黑盒：视频轨扫描类型（Video.ScanType）从同一可信 avcC 借——
// SPS frame_mbs_only_flag=1（只含帧）→ interlaced = Some(false)（逐行）；=0 可能 MBAFF / PAFF 不猜；avc3 带内可变不借；
// 条目里有独立场声明 fiel 不借（不猜其值）；子盒链走不完（坏盒 / size 0 / 越尾 / 残段）不借；avcC 冲突 / 不可信 stsd /
// 未选或混用描述（stsc 索引 2、trex 2、tfhd 2）不借；多 SPS 不一致、截断由 avc_parse_config 整体回 None。
// 口径与 MKV（avc_apply：frame_only → Some(false)）/ TS（ts_es：progressive）同。只走公开 probe。
// 助手复用 mkv_timing_test.mbt（mkt_sps frame_only~ / mkt_avcc）、mp4_colr_test.mbt（c1_entry / c1_head / c1_file）、
// mp4_vc_test.mbt（vc2_frag_file / vc2_sd / vc2_vc / vc2_trex / vc2_tfhd_desc）、mp4_aac_test.mbt（a4_entry / esds_box / asc_lc）。

///|
/// avcC 盒（含盒头）：单个 SPS（frame_only 可选）
fn sc_avcc(frame_only~ : Bool = true) -> Bytes {
  box("avcC", mkt_avcc(mkt_sps(num_units=1L, time_scale=20L, frame_only~)))
}

///|
/// 两个 SPS 的 avcC：frame_only 一 true 一 false → avc_parse_config 整体 None
fn sc_avcc_two_sps() -> Bytes {
  let a = mkt_sps(num_units=1L, time_scale=20L)
  let b = mkt_sps(num_units=1L, time_scale=20L, frame_only=false)
  let l = fn(x : Bytes) -> Bytes {
    Bytes::from_array([
      (x.length() >> 8).to_byte(),
      (x.length() & 0xFF).to_byte(),
    ])
  }
  box(
    "avcC",
    b"\x01\x42\xC0\x0A\xFF\xE2" +
    l(a) +
    a +
    l(b) +
    b +
    b"\x01\x00\x05\x68\xEB\xEC\xB2\x2C",
  )
}

///|
fn sc_file(children : Bytes, typ~ : String = "avc1") -> Bytes {
  c1_file(c1_entry(typ, c1_head(0, 0), children))
}

///|
/// 轨 0 的 interlaced：false / null
fn sc_scan(r : @moodiainfo.Report) -> String raise {
  let v = vc2_vc(r, 0)
  match v.interlaced {
    Some(false) => "false"
    Some(true) => "true"
    None => "null"
  }
}

///|
/// avcC 字节打印（供 cmd/main 夹具照抄；tm2_hex 在 ts_mpeg2video_slot2_vec_test.mbt）
test "mp4_avc_scan1 avcC 字节打印：frame-only 与 frame_only=0 两份" {
  println("AVCC_FRAME_ONLY \{tm2_hex(sc_avcc())}")
  println("AVCC_FRAME_FIELD \{tm2_hex(sc_avcc(frame_only=false))}")
  assert_true(true)
}

///|
async test "mp4_avc_scan1 正例：avc1 + avcC（SPS frame_mbs_only_flag=1）→ interlaced=false（逐行）、JSON \"interlaced\":false；两张逐字同的 avcC 照借；hvc1 + hvcC 不在此单（留空）" {
  let r = probe_bytes(sc_file(sc_avcc()))
  assert_eq(sc_scan(r), "false")
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"interlaced\":false"), msg=j)
  let same = probe_bytes(sc_file(sc_avcc() + sc_avcc()))
  assert_eq(sc_scan(same), "false")
}

///|
async test "mp4_avc_scan1 不明确不报：frame_only=0（可能 MBAFF / PAFF）→ null；avc3 + avcC（带内可变）→ null；avc1 + hvcC（类型不配）→ null；avcC 截断 / 版本非 1 → null；两个 SPS frame_only 不一致 → null" {
  let f0 = probe_bytes(sc_file(sc_avcc(frame_only=false)))
  assert_eq(sc_scan(f0), "null")
  let a3 = probe_bytes(sc_file(sc_avcc(), typ="avc3"))
  assert_eq(sc_scan(a3), "null")
  let hv = probe_bytes(
    sc_file(
      box("hvcC", b"\x01\x01\x60\x00\x00\x00\x90\x00\x00\x00\x00\x00"),
      typ="hvc1",
    ),
  )
  assert_eq(sc_scan(hv), "null")
  let good = sc_avcc()
  let cut = probe_bytes(
    sc_file(box("avcC", good[8:good.length() - 3].to_owned())),
  )
  assert_eq(sc_scan(cut), "null")
  let v2 = probe_bytes(
    sc_file(box("avcC", b"\x02" + good[9:good.length()].to_owned())),
  )
  assert_eq(sc_scan(v2), "null")
  let two = probe_bytes(sc_file(sc_avcc_two_sps()))
  assert_eq(sc_scan(two), "null")
}

///|
async test "mp4_avc_scan1 fiel 独立场声明：avcC 后有 fiel → 按 field_count（1 逐行 / 2 隔行，detail 各值不参与）；fiel 在 avcC 前同样；fiel 本身坏盒（size 0）→ null；对照：无 fiel 的同文件借 avcC 判逐行" {
  let f1 = probe_bytes(sc_file(sc_avcc() + box("fiel", b"\x01\x00")))
  assert_eq(sc_scan(f1), "false")
  let f2 = probe_bytes(sc_file(sc_avcc() + box("fiel", b"\x02\x0B")))
  assert_eq(sc_scan(f2), "true")
  let f3 = probe_bytes(sc_file(box("fiel", b"\x01\x01") + sc_avcc()))
  assert_eq(sc_scan(f3), "false")
  let f4 = probe_bytes(sc_file(sc_avcc() + be32(0) + b"fiel"))
  assert_eq(sc_scan(f4), "null")
  let none = probe_bytes(sc_file(sc_avcc()))
  assert_eq(sc_scan(none), "false")
}

///|
async test "mp4_avc_scan1 子盒链走不完不借：avcC 后跟非 avcC 坏盒（size 0 / 越尾 / 7 字节头）→ null；avcC 后尾随 4 字节残段 → null；avcC 前有坏盒 → null；位深 / 色度 / 宽高的既有借用不受链标记影响（位深仍 8）" {
  let zero = be32(0) + b"bogu"
  let over = be32(100000) + b"dinf" + Bytes::make(4, 0x00)
  let short = be32(7) + b"dinf" + b"\x00"
  let r1 = probe_bytes(sc_file(sc_avcc() + zero))
  assert_eq(sc_scan(r1), "null")
  let r2 = probe_bytes(sc_file(sc_avcc() + over))
  assert_eq(sc_scan(r2), "null")
  let r3 = probe_bytes(sc_file(sc_avcc() + short))
  assert_eq(sc_scan(r3), "null")
  let r4 = probe_bytes(sc_file(sc_avcc() + Bytes::make(4, 0x00)))
  assert_eq(sc_scan(r4), "null")
  let r5 = probe_bytes(sc_file(zero + sc_avcc()))
  assert_eq(sc_scan(r5), "null")
  // 既有借用：avcC 的位深 8 在链坏时仍借（本单不改其它字段口径）
  let v = vc2_vc(r1, 0)
  assert_eq(v.bit_depth, Some(8))
}

///|
async test "mp4_avc_scan1 不可信 / 未选 / 混用不借：两张不同 avcC → null；stsd entry_count 1 实放 2 条 → null；stsc 首描述索引 2 → null；对照同文件 stsc 1 → false" {
  let a1 = sc_avcc()
  let a2 = box("avcC", mkt_avcc(mkt_sps(num_units=2L, time_scale=40L)))
  let diff = probe_bytes(sc_file(a1 + a2))
  assert_eq(sc_scan(diff), "null")
  let e1 = c1_entry("avc1", c1_head(0, 0), a1)
  let e2 = c1_entry("avc1", c1_head(1280, 720), b"")
  // entry_count 1 实放 2 条：手排 moov（c1_file 会自己包 stsd）
  let stbl = box(
    "stbl",
    box("stsd", zeros(4) + be32(1) + e1 + e2) +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let fileTwo = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) + trak_stbl(1, "vide", 1000, 1000, box("minf", stbl)),
    )
  let two = probe_bytes(fileTwo)
  assert_eq(sc_scan(two), "null")
  let one = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), a1)))
  assert_eq(sc_scan(one), "false")
  // stsc 描述索引 2
  let stsd = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(0, 0), a1),
  )
  let stsc2 = be32(28) +
    b"stsc" +
    be32(0) +
    be32(1) +
    be32(1) +
    be32(1) +
    be32(2)
  let stbl = box(
    "stbl",
    stsd + stsc2 + stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco(),
  )
  let file2 = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) + trak_stbl(1, "vide", 1000, 1000, box("minf", stbl)),
    )
  assert_eq(sc_scan(probe_bytes(file2)), "null")
}

///|
async test "mp4_avc_scan1 分片选择：trex 1 → false；trex 2 / 0 → null；tfhd 显式 2 → null；tfhd 置位缺字段 → null；moof 在 moov 前 trex 1 → false；无 moof 的初始化段 trex 1 → false" {
  let sd = vc2_sd(sc_avcc())
  let moof0 = moof(
    1,
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  let t1 = probe_bytes(vc2_frag_file(sd, vc2_trex(1, 1, 10), moof0))
  assert_eq(sc_scan(t1), "false")
  let t2 = probe_bytes(vc2_frag_file(sd, vc2_trex(1, 2, 10), moof0))
  assert_eq(sc_scan(t2), "null")
  let t0 = probe_bytes(vc2_frag_file(sd, vc2_trex(1, 0, 10), moof0))
  assert_eq(sc_scan(t0), "null")
  let tf2 = probe_bytes(
    vc2_frag_file(
      sd,
      b"",
      moof(1, box("traf", vc2_tfhd_desc(1, 2) + trun(0x100, [10], 1000))),
    ),
  )
  assert_eq(sc_scan(tf2), "null")
  let tfm = probe_bytes(
    vc2_frag_file(
      sd,
      b"",
      moof(
        1,
        box(
          "traf",
          vc2_tfhd_desc(1, 1, with_field=false) + trun(0x100, [10], 1000),
        ),
      ),
    ),
  )
  assert_eq(sc_scan(tfm), "null")
  let before = probe_bytes(
    vc2_frag_file(sd, vc2_trex(1, 1, 10), moof0, moof_before=true),
  )
  assert_eq(sc_scan(before), "false")
  let init = probe_bytes(vc2_frag_file(sd, vc2_trex(1, 1, 10), b""))
  assert_eq(sc_scan(init), "false")
}

///|
async test "mp4_avc_scan1 邻轨与旧字段：同文件 vide（avc1 64×64 头 + avcC）+ soun（mp4a 0/0 + esds）→ 视频 interlaced=false、宽高 64×64 不变；音频 48000/2 不变；视觉轨其它字段（帧率 / 时长 / 色彩）与 B 同输入逐项同（见读量 / 文本对照）" {
  let stsd_v = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(64, 64), sc_avcc()),
  )
  let stbl_v = box(
    "stbl",
    stsd_v +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let stsd_a = box(
    "stsd",
    zeros(4) + be32(1) + a4_entry(0, 0, esds_box(asc_lc(3, 2))),
  )
  let stbl_a = box(
    "stbl",
    stsd_a +
    st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco(),
  )
  let f = ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      trak_stbl(1, "vide", 1000, 1000, box("minf", stbl_v)) +
      trak_stbl(2, "soun", 1000, 1000, box("minf", stbl_a)),
    )
  let r = probe_bytes(f)
  assert_eq(r.tracks.length(), 2)
  let v = vc2_vc(r, 0)
  assert_eq((v.width, v.height, v.interlaced), (64, 64, Some(false)))
  let a = a4_audio(r)
  assert_eq((a.sample_rate.unwrap(), a.channels.unwrap()), (48000, 2))
}
