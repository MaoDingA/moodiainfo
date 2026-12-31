///|
// MP4/MOV av01 ↔ av1C → 位深 / 色度 / 序列头明确色彩（mp4av1_1）黑盒：只走公开 probe。记录体 = AV1CodecConfigurationRecord（4 字节固定头 +
// configOBUs），与 MKV CodecPrivate 同一字节；真样本 17 字节字面量来自真样本取证记录（av1_8bit / av1_10bit / av1_pc），手算字面量
// 来自 mkv_av1_test.mbt（色彩描述 / sRGB 特例 / reduced 单色）。助手 c1_* 在 mp4_colr_test.mbt、mkt_bytes 在 mkv_timing3_test.mbt、
// vc2_* 在 mp4_vc_test.mbt、vc3_two_track_file 在 mp4_vc_test.mbt。

///|
fn av1m_record(hexp : String) -> Bytes {
  box("av1C", mkt_bytes(hexp))
}

///|
/// av01 条目 + 自定子盒；宽高自定
fn av1m_entry(children : Bytes, w~ : Int32 = 0, h~ : Int32 = 0) -> Bytes {
  c1_entry("av01", c1_head(w, h), children)
}

///|
async test "mp4av1_1 真记录 17 字节经 av01 + av1C：av1_8bit / av1_10bit / av1_pc → 8 / 10 / 8 位、4:2:0、full_range false / false / true，真样本没有色彩描述 → primaries 空；codec = av1；条目宽高 0 不借序列头最大尺寸（保持 0）、条目宽高 1920×1080 照旧；JSON 同核" {
  let r8 = av1m_record("81000c000a0b02000005157ffc02f80040")
  let r10 = av1m_record("81004c000a0b02000005157ffc02f84040")
  let rpc = av1m_record("81000c000a0b02000005157ffc02f80840")
  let a = probe_bytes(c1_file(av1m_entry(r8)))
  let v = vc2_vc(a, 0)
  assert_eq(
    (v.bit_depth, avcb_chroma(v), v.codec),
    (Some(8), "420", Some("av1")),
  )
  assert_eq((v.width, v.height), (0, 0))
  assert_eq(
    v.color,
    Some({
      primaries: None,
      transfer: None,
      matrix: None,
      full_range: Some(false),
    }),
  )
  let ja = a.to_json_string(indent=0)
  assert_true(
    ja.contains("\"codec\": \"av1\"") || ja.contains("\"codec\":\"av1\""),
  )
  assert_true(ja.contains("\"bit_depth\": 8") || ja.contains("\"bit_depth\":8"))
  let b = probe_bytes(c1_file(av1m_entry(r10)))
  let vb = vc2_vc(b, 0)
  assert_eq(
    (vb.bit_depth, avcb_chroma(vb), vc2_vc(b, 0).color),
    (
      Some(10),
      "420",
      Some({
        primaries: None,
        transfer: None,
        matrix: None,
        full_range: Some(false),
      }),
    ),
  )
  let c = probe_bytes(c1_file(av1m_entry(rpc)))
  let vc_ = vc2_vc(c, 0)
  assert_eq(
    (vc_.bit_depth, vc_.color),
    (
      Some(8),
      Some({
        primaries: None,
        transfer: None,
        matrix: None,
        full_range: Some(true),
      }),
    ),
  )
  // 条目宽高非 0：容器值优先，序列头最大尺寸不借
  let d = probe_bytes(c1_file(av1m_entry(r8, w=1920, h=1080)))
  assert_eq((vc2_vc(d, 0).width, vc2_vc(d, 0).height), (1920, 1080))
  // 帧率 / 时长：与无 av1C 的同形文件一致（不猜帧率）
  let plain = probe_bytes(c1_file(av1m_entry(b"", w=1920, h=1080)))
  let withc = probe_bytes(c1_file(av1m_entry(r8, w=1920, h=1080)))
  assert_eq(
    (vc2_vc(withc, 0).frame_rate, vc2_vc(withc, 0).duration),
    (vc2_vc(plain, 0).frame_rate, vc2_vc(plain, 0).duration),
  )
}

///|
async test "mp4av1_1 手算字面量：色彩描述 → primaries / transfer / matrix 1/1/1、range false；sRGB 特例 profile 0 → 整条不采信（位深 / 色度 / 色彩全空）；reduced 单色 → Monochrome 8 位；容器 colr 优先（nclc 9/9/9 覆盖序列头 1/1/1）；坏 colr 不借序列头色彩（位深照给）" {
  let col = av1m_record("81000e000a0e02000005157ffc02f81010101440")
  let srgb = av1m_record("810000000a0d02000005157ffc02f81010d002")
  let mono = av1m_record("81001c000a0618157ffc0440")
  let a = probe_bytes(c1_file(av1m_entry(col)))
  let va = vc2_vc(a, 0)
  assert_eq((va.bit_depth, avcb_chroma(va)), (Some(8), "420"))
  assert_eq(
    va.color,
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: Some(false),
    }),
  )
  let b = probe_bytes(c1_file(av1m_entry(srgb)))
  let vb = vc2_vc(b, 0)
  assert_eq((vb.bit_depth, vb.chroma_subsampling, vb.color), (None, None, None))
  let c = probe_bytes(c1_file(av1m_entry(mono)))
  let vcm = vc2_vc(c, 0)
  assert_eq(
    (vcm.chroma_subsampling, vcm.bit_depth),
    (Some(@moodiainfo.ChromaFormat::Monochrome), Some(8)),
  )
  // 容器 colr 优先
  let d = probe_bytes(c1_file(av1m_entry(col + c1_nclc(9, 9, 9))))
  let vd = vc2_vc(d, 0)
  assert_eq(
    (vd.color, vd.bit_depth),
    (
      Some({
        primaries: Some(9),
        transfer: Some(9),
        matrix: Some(9),
        full_range: None,
      }),
      Some(8),
    ),
  )
  // 坏 colr：颜色不借序列头，位深照给
  let bad_colr = be32(26) + b"colr" + b"nclc" + be16(1) + be16(1) + be16(1)
  let e = probe_bytes(c1_file(av1m_entry(col + bad_colr)))
  let ve = vc2_vc(e, 0)
  assert_eq((ve.color, ve.bit_depth), (None, Some(8)))
}

///|
async test "mp4av1_1 边界：记录体 < 4 字节 / marker·version 非 1 / 保留位非 0 → 位深色度 None；错类型（avc1 下的 av1C、av01 下的 avcC / hvcC）不借；截断在 av1C 盒头内 / 体内不崩；重复冲突双序 → None、两张相同 → 照给；largesize 头照读；父外声明不读；短读 7 字节不崩、I/O 第 3 次抛出" {
  let r8 = av1m_record("81000c000a0b02000005157ffc02f80040")
  let r8b = mkt_bytes("81000c000a0b02000005157ffc02f80040")
  assert_eq(r8.length(), 8 + 17)
  // 记录体 < 4 字节 / 坏 marker / 坏 version / 保留位非 0
  assert_eq(
    vc2_vc(probe_bytes(c1_file(av1m_entry(box("av1C", b"\x81\x00\x0c")))), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(
      probe_bytes(c1_file(av1m_entry(box("av1C", b"\x01\x00\x0c\x00")))),
      0,
    ).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(
      probe_bytes(c1_file(av1m_entry(box("av1C", b"\x82\x00\x0c\x00")))),
      0,
    ).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(
      probe_bytes(c1_file(av1m_entry(box("av1C", b"\x81\x00\x0c\x20")))),
      0,
    ).bit_depth,
    None,
  )
  // 错类型
  assert_eq(
    vc2_vc(probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), r8))), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(probe_bytes(c1_file(av1m_entry(vc2_avcc_box()))), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(probe_bytes(c1_file(av1m_entry(vc_hvcc()))), 0).bit_depth,
    None,
  )
  // 重复冲突双序 / 相同
  let r10 = av1m_record("81004c000a0b02000005157ffc02f84040")
  assert_eq(
    vc2_vc(probe_bytes(c1_file(av1m_entry(r8 + r10))), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(probe_bytes(c1_file(av1m_entry(r10 + r8))), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(probe_bytes(c1_file(av1m_entry(r8 + r8))), 0).bit_depth,
    Some(8),
  )
  // largesize 头照读；声明越过条目尾不读
  let big = c1_big_box(b"av1C", r8b)
  assert_eq(vc2_vc(probe_bytes(c1_file(av1m_entry(big))), 0).bit_depth, Some(8))
  let over = be32(8 + 17 + 64) + b"av1C" + r8b
  assert_eq(vc2_vc(probe_bytes(c1_file(av1m_entry(over))), 0).bit_depth, None)
  // 截断在 av1C 盒头内 / 体内：轨照报、位深 None、不崩
  let data = c1_file(av1m_entry(r8))
  let off = rg_offset(data, b"av1C")
  let cut_hdr = probe_bytes(data[0:off + 4].to_owned())
  assert_eq((cut_hdr.tracks.length(), vc2_vc(cut_hdr, 0).bit_depth), (1, None))
  let cut_body = probe_bytes(data[0:off + 8 + 2].to_owned())
  assert_eq(
    (cut_body.tracks.length(), vc2_vc(cut_body, 0).bit_depth),
    (1, None),
  )
  // 短读 7 字节 → 无轨不崩；I/O 第 3 次读抛出
  assert_eq(@moodiainfo.probe(vr_short(data, 7)).tracks.length(), 0)
  try @moodiainfo.probe(vr_fail(data, 3)) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
async test "mp4av1_1 多轨与分片选择：两轨各带 av1C（8 位 / 10 位）各报各的；空映射 + trex 描述 1 照给、指 2 → None、tfhd 显式 2 → None；stsd 坏（计数 1 实 2）→ 位深色度 None；音轨带 av1C 不借" {
  let r8 = av1m_record("81000c000a0b02000005157ffc02f80040")
  let r10 = av1m_record("81004c000a0b02000005157ffc02f84040")
  // 两轨
  let rest = st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco()
  let sd1 = box("stsd", zeros(4) + be32(1) + av1m_entry(r8))
  let sd2 = box("stsd", zeros(4) + be32(1) + av1m_entry(r10))
  let trak_of = fn(id : Int32, sd : Bytes) -> Bytes {
    box(
      "trak",
      tkhd(id) +
      box(
        "mdia",
        mdhd(1000, 1000) + hdlr("vide") + box("minf", box("stbl", sd + rest)),
      ),
    )
  }
  let two = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + trak_of(1, sd1) + trak_of(2, sd2)),
  )
  assert_eq(
    (vc2_vc(two, 0).bit_depth, vc2_vc(two, 1).bit_depth),
    (Some(8), Some(10)),
  )
  // 分片选择：空映射 + 单描述 + trex 1 → 照给；trex 2 → None；tfhd 显式 2 → None
  let sd = box("stsd", zeros(4) + be32(1) + av1m_entry(r8 + c1_nclc(1, 1, 1)))
  let m0 = moof(
    1,
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  let frag = fn(trexs : Bytes, m : Bytes) -> Bytes {
    let stbl = box(
      "stbl",
      sd +
      box("stsc", zeros(8)) +
      stts_box(0, 0, []) +
      box("stsz", zeros(12)) +
      box("stco", zeros(8)),
    )
    let trak = box(
      "trak",
      tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
    )
    ftyp() +
    box("moov", mvhd(1000, 1000) + trak + box("mvex", trexs)) +
    m +
    box("mdat", zeros(1000))
  }
  assert_eq(
    vc2_vc(probe_bytes(frag(vc2_trex(1, 1, 10), m0)), 0).bit_depth,
    Some(8),
  )
  assert_eq(
    vc2_vc(probe_bytes(frag(vc2_trex(1, 2, 10), m0)), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(
      probe_bytes(
        frag(vc2_trex(1, 1, 10), moof(1, vc2_traf(vc2_tfhd_desc(1, 2)))),
      ),
      0,
    ).bit_depth,
    None,
  )
  // stsd 坏：计数 1 实 2 → 位深色度 None
  let sd_bad = box(
    "stsd",
    zeros(4) + be32(1) + av1m_entry(r8) + av1m_entry(r8, w=1280, h=720),
  )
  let rb = probe_bytes(c2_file_stbl(sd_bad + rest))
  assert_eq(
    (vc2_vc(rb, 0).bit_depth, vc2_vc(rb, 0).chroma_subsampling),
    (None, None),
  )
  // 音轨带 av1C 不借
  let mp4a = box("mp4a", zeros(28) + r8)
  let ra = probe_bytes(c1_file(mp4a, handler="soun"))
  match ra.tracks[0] {
    Audio(_) =>
      assert_false(
        ra.to_json_string(indent=0).contains("\"bit_depth\": 8") &&
        ra.to_json_string(indent=0).contains("\"codec\": \"av1\""),
      )
    _ => fail("应音频轨")
  }
}

///|
async test "mp4av1_1 显式色彩代码原值 vs 未写（对照）：手排 profile 1 序列头描述 2/1/2（unspecified 原值）→ primaries 2 / transfer 1 / matrix 2 原样进报告、full_range false；真记录 r8（无描述）→ 三项 None、仅 full_range；位深色度各照头" {
  // 位序沿 mkv_av1_test av1_2 ② 手排说明（profile 1 非 sRGB：byte9 = rest0 high0 desc1 + primaries 高 5；三件跨字节；
  // 尾 = range(1) sep(1) film(1) trailing1：非 sRGB 比 sRGB 特例多一位 range）：
  // primaries 00000010 / transfer 00000001 / matrix 00000010 → 20 | 40 20 | 42（444 8 位，range 0）
  let p212 = av1m_record("812000000a0d22000005157ffc02f820402042")
  let r8 = av1m_record("81000c000a0b02000005157ffc02f80040")
  let a = probe_bytes(c1_file(av1m_entry(p212)))
  let v = vc2_vc(a, 0)
  assert_eq((v.bit_depth, avcb_chroma(v)), (Some(8), "444"))
  assert_eq(
    v.color,
    Some({
      primaries: Some(2),
      transfer: Some(1),
      matrix: Some(2),
      full_range: Some(false),
    }),
  )
  let b = probe_bytes(c1_file(av1m_entry(r8)))
  let vb = vc2_vc(b, 0)
  assert_eq((vb.bit_depth, avcb_chroma(vb)), (Some(8), "420"))
  assert_eq(
    vb.color,
    Some({
      primaries: None,
      transfer: None,
      matrix: None,
      full_range: Some(false),
    }),
  )
  // JSON 原值：2 不被改写成 null
  assert_true(
    a.to_json_string(indent=0).contains("\"primaries\": 2") ||
    a.to_json_string(indent=0).contains("\"primaries\":2"),
  )
}
