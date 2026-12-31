///|
// mp4_avc_scan2 黑盒 · 两 SPS「除 frame_only 外事实相同」的实证（复核：D 的两 SPS 高度和帧率也可能不同，不能单证该标志）。
// 位序照 mkv_timing_test.mbt 的 mkt_sps（High profile、VUI timing），参数化 height map units 与 fixed_frame_rate：
// 解析器按 pic_*_mbs_minus1 取值（宽 = ue 3 → 4 mbs = 64 px）；frame-only hmu 5 → (5+1)×16 = 96，frame-field hmu 2 → 2×(2+1)×16 = 96，
// 两份显示高度相同；fixed=0 两者帧率都 None（解析器只对 frame_mbs_only=1 且 fixed=1 给帧率，D 的两份在这点上就不同）。
// 先各单证一份（公开 probe：两轨除 interlaced 外字段相同；SPS 字节打印供白盒 mp4_scan_sps_wbtest.mbt 硬解），再测同值双份与混合双序。
// 另加 avcC 配置头 profile 与 SPS 一致的样例（头 01 64 C00 0A ↔ SPS 67 64 …；D 的头 01 42 C00 0A 保留原测）。

///|
/// SPS（High profile，位序同 mkt_sps）：width ue 3 → 4 mbs（64 px）；高度 = (hmu+1) × 16（frame-only）/ 2 × (hmu+1) × 16（frame-field）；fixed=0 时无帧率
fn s2_sps(frame_only~ : Bool, hmu~ : Int64, fixed~ : Bool = false) -> Bytes {
  let w = mkt_bits()
  mkt_put(w, 0x67L, 8)
  mkt_put(w, 100L, 8)
  mkt_put(w, 0xC0L, 8)
  mkt_put(w, 10L, 8)
  mkt_ue(w, 0L)
  mkt_ue(w, 1L)
  mkt_ue(w, 0L)
  mkt_ue(w, 0L)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_ue(w, 0L)
  mkt_ue(w, 2L)
  mkt_ue(w, 1L)
  mkt_put(w, 0L, 1)
  mkt_ue(w, 3L)
  mkt_ue(w, hmu)
  mkt_put(w, if frame_only { 1L } else { 0L }, 1)
  if !frame_only {
    mkt_put(w, 0L, 1)
  }
  mkt_put(w, 1L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 1L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 1L, 1)
  mkt_put(w, 1L, 32)
  mkt_put(w, 20L, 32)
  mkt_put(w, if fixed { 1L } else { 0L }, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_put(w, 0L, 1)
  mkt_rbsp(w)
}

///|
fn s2_len16(x : Bytes) -> Bytes {
  Bytes::from_array([(x.length() >> 8).to_byte(), (x.length() & 0xFF).to_byte()])
}

///|
/// avcC 盒（含盒头）：头 01 <profile> C00 0A FF E1 + 1..3 个 SPS + PPS；profile 默认与 SPS 一致（0x64 = 100），0x42 只在原行为记录例里显式用
fn s2_avcc(sps_list : Array[Bytes], profile~ : Int32 = 0x64) -> Bytes {
  let mut body = Bytes::from_array([
    0x01,
    profile.to_byte(),
    0xC0,
    0x0A,
    0xFF,
    (0xE0 | sps_list.length()).to_byte(),
  ])
  for s in sps_list {
    body = body + s2_len16(s) + s
  }
  box("avcC", body + b"\x01\x00\x05\x68\xEB\xEC\xB2\x2C")
}

///|
/// 轨 0 除 interlaced 外的字段串（宽 / 高 / 位深 / 色度 / 帧率 / 时长 / 色彩是否给 / 旋转是否给）；有理数用 tv_ratio（num/den）
fn s2_facts(r : @moodiainfo.Report) -> String raise {
  let v = vc2_vc(r, 0)
  let dur = match v.duration {
    Some(x) => x.units.to_string() + "/" + x.timescale.to_string()
    None => "none"
  }
  let bd = tv_opt(v.bit_depth)
  let cs = tv_chroma(v.chroma_subsampling)
  "w=\{v.width} h=\{v.height} bd=\{bd} cs=\{cs} fr=\{tv_ratio(v.frame_rate)} dur=\{dur} color=\{v.color is Some(_)} rot=\{v.rotation is Some(_)}"
}

///|
test "mp4_avc_scan2 SPS 字节打印：frame-only hmu5 / frame-field hmu2（fixed=0），供白盒硬解" {
  let a = s2_sps(frame_only=true, hmu=5L)
  let b = s2_sps(frame_only=false, hmu=2L)
  println("SPS_FRAME_ONLY \{tm2_hex(a)}")
  println("SPS_FRAME_FIELD \{tm2_hex(b)}")
  assert_true(true)
}

///|
async test "mp4_avc_scan2 单证：frame-only（hmu 5）→ 逐行、64×96；frame-field（hmu 2）→ 扫描空、64×96；两轨除 interlaced 外字段逐一相同（位深 / 色度 / 采样表帧率 10/1 / 时长 / 色彩 / 旋转）；SPS 自身帧率（fixed=0 → 空）在白盒核" {
  let ra = probe_bytes(sc_file(s2_avcc([s2_sps(frame_only=true, hmu=5L)])))
  let rb = probe_bytes(sc_file(s2_avcc([s2_sps(frame_only=false, hmu=2L)])))
  assert_eq(sc_scan(ra), "false")
  assert_eq(sc_scan(rb), "null")
  let fa = s2_facts(ra)
  let fb = s2_facts(rb)
  println("FACTS frame_only: \{fa}")
  println("FACTS frame_field: \{fb}")
  assert_eq(fa, fb)
  assert_true(fa.contains("w=64 h=96"), msg=fa)
  // 轨帧率来自 MP4 采样表（mp4.mbt stts → 10/1），与 SPS 的 fixed=0 无关；两轨同
  assert_true(fa.contains("fr=10/1"), msg=fa)
  let va = vc2_vc(ra, 0)
  let vb = vc2_vc(rb, 0)
  assert_eq(va.bit_depth, vb.bit_depth)
  assert_eq(va.chroma_subsampling, vb.chroma_subsampling)
  assert_eq(va.frame_rate, vb.frame_rate)
}

///|
async test "mp4_avc_scan2 同值与混合双 SPS：两份 frame-only → 逐行；两份 frame-field → 扫描空（整体解析成功但 frame_only=0）；混合（frame-only 在前 / frame-field 在前）→ 扫描空（avc_parse_config 整体 None）；三份（两同一异）→ 空" {
  let fo = s2_sps(frame_only=true, hmu=5L)
  let ff = s2_sps(frame_only=false, hmu=2L)
  let bothFo = probe_bytes(sc_file(s2_avcc([fo, fo])))
  assert_eq(sc_scan(bothFo), "false")
  assert_eq(vc2_vc(bothFo, 0).bit_depth, Some(8))
  let bothFf = probe_bytes(sc_file(s2_avcc([ff, ff])))
  assert_eq(sc_scan(bothFf), "null")
  assert_eq(vc2_vc(bothFf, 0).bit_depth, Some(8))
  let mixed1 = probe_bytes(sc_file(s2_avcc([fo, ff])))
  assert_eq(sc_scan(mixed1), "null")
  assert_eq(vc2_vc(mixed1, 0).bit_depth, None)
  let mixed2 = probe_bytes(sc_file(s2_avcc([ff, fo])))
  assert_eq(sc_scan(mixed2), "null")
  assert_eq(vc2_vc(mixed2, 0).bit_depth, None)
  let three = probe_bytes(sc_file(s2_avcc([fo, fo, ff])))
  assert_eq(sc_scan(three), "null")
  assert_eq(vc2_vc(three, 0).bit_depth, None)
}

///|
async test "mp4_avc_scan2 配置头与 SPS 一致（头 01 64 C00 0A ↔ SPS 67 64 …，本实现所有双 SPS / 单证例都用它）→ 逐行、位深 8；frame-field + 匹配头 → 空；原行为记录：D 的头 01 42 C00 0A（profile 66 ≠ SPS 100）解析器不比头 profile → 同样逐行；头版本 02 → 空" {
  let fo = s2_sps(frame_only=true, hmu=5L)
  let ff = s2_sps(frame_only=false, hmu=2L)
  let okHdr = probe_bytes(sc_file(s2_avcc([fo], profile=0x64)))
  assert_eq(sc_scan(okHdr), "false")
  assert_eq(vc2_vc(okHdr, 0).bit_depth, Some(8))
  let okHdrFf = probe_bytes(sc_file(s2_avcc([ff], profile=0x64)))
  assert_eq(sc_scan(okHdrFf), "null")
  let oldHdr = probe_bytes(sc_file(s2_avcc([fo], profile=0x42)))
  assert_eq(sc_scan(oldHdr), "false")
  let badVer = probe_bytes(
    sc_file(
      box(
        "avcC",
        b"\x02\x64\xC0\x0A\xFF\xE1" +
        s2_len16(fo) +
        fo +
        b"\x01\x00\x05\x68\xEB\xEC\xB2\x2C",
      ),
    ),
  )
  assert_eq(sc_scan(badVer), "null")
}
