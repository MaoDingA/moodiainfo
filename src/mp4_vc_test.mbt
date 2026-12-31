///|
// MP4/MOV avcC / hvcC → 位深 / 色度 / 缺失尺寸 / VUI 明确色彩（mp4vc1）黑盒：只走公开 probe；只补条目没写的、容器已写值优先；
// 与条目类型要匹配；重复冲突双序、扩展头、过大、短读、I/O 都核。夹具：hvcC 用黑盒手算 mkbt_hevc_record（64×64 / 8 位 / 4:2:0），
// avcC 用黑盒 mkt_avcc(mkt_sps)（高 profile、8 位、4:2:0，尺寸与 MKV 同一入口的读数交叉核对），不带来编码器参数或 SEI。
// 助手 c1_entry / c1_head / c1_file / c1_big_box / c1_nclc 在 mp4_colr_test.mbt；vr_short / vr_fail 在 probe_bounds_test.mbt。

///|
fn vc_video(r : @moodiainfo.Report) -> @moodiainfo.VideoTrack raise {
  match r.tracks[0] {
    Video(v) => v
    _ => fail("应视频轨")
  }
}

///|
/// hvcC 盒（手算正例 P1：64×64 / 8 位 / 4:2:0）
fn vc_hvcc() -> Bytes {
  box("hvcC", mkbt_hevc_record(mkbt_hevc_sps1()))
}

///|
/// avcC 盒（高 profile 8 位 4:2:0，尺寸由 SPS 定）
fn vc_avcc() -> Bytes {
  box("avcC", mkt_avcc(mkt_sps(num_units=1L, time_scale=20L)))
}

///|
async test "mp4vc1 hvc1 + hvcC：条目宽高 0 → 补 SPS 显示尺寸 64×64、位深 8、色度 4:2:0（JSON 同核）；条目宽高 1920×1080 → 容器值不动、位深色度照补；时长 / 帧率不受影响" {
  let r0 = probe_bytes(c1_file(c1_entry("hvc1", c1_head(0, 0), vc_hvcc())))
  let v0 = vc_video(r0)
  assert_eq((v0.width, v0.height), (64, 64))
  assert_eq(v0.bit_depth, Some(8))
  assert_eq(avcb_chroma(v0), "420")
  assert_eq(v0.codec, Some("hevc"))
  let j0 = r0.to_json_string(indent=0)
  assert_true(j0.contains("\"width\":64"))
  assert_true(j0.contains("\"bit_depth\":8"))
  assert_eq(v0.color, None)
  // 容器已写宽高优先
  let r1 = probe_bytes(
    c1_file(c1_entry("hvc1", c1_head(1920, 1080), vc_hvcc())),
  )
  let v1 = vc_video(r1)
  assert_eq((v1.width, v1.height), (1920, 1080))
  assert_eq(v1.bit_depth, Some(8))
  assert_eq(avcb_chroma(v1), "420")
  // 时长 / 帧率：与无配置盒的同形文件一致
  let r_plain = probe_bytes(c1_file(c1_entry("hvc1", c1_head(1920, 1080), b"")))
  let vp = vc_video(r_plain)
  assert_eq(
    (v1.duration, v1.playback_duration, v1.frame_rate),
    (vp.duration, vp.playback_duration, vp.frame_rate),
  )
}

///|
async test "mp4vc1 avc1 + avcC：位深 8、色度 4:2:0；条目 0×0 时的尺寸与 MKV 同一 CodecPrivate 的读数相同（交叉核对）；无 VUI → 颜色 None；有 colr 盒 → colr 优先" {
  let r = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), vc_avcc())))
  let v = vc_video(r)
  assert_eq(v.bit_depth, Some(8))
  assert_eq(avcb_chroma(v), "420")
  assert_eq(v.codec, Some("h264"))
  // 交叉核对：MKV 轨同一 CodecPrivate 的尺寸
  let mkv = @moodiainfo.probe(
    @moodiainfo.memory_reader(
      mkbt_min_file(
        mkt_video(1L, cp=mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))),
      ),
    ),
  )
  let mv = mkbt_video_of(mkv, 0)
  assert_true(mv.width > 0 && mv.height > 0)
  assert_eq((v.width, v.height), (mv.width, mv.height))
  assert_eq(v.color, None)
  // colr 优先：nclc 9/9/9 与配置盒并存
  let rc = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(0, 0), vc_avcc() + c1_nclc(9, 9, 9))),
  )
  let vc_ = vc_video(rc)
  assert_eq(vc_.bit_depth, Some(8))
  assert_eq(
    vc_.color,
    Some({
      primaries: Some(9),
      transfer: Some(9),
      matrix: Some(9),
      full_range: None,
    }),
  )
}

///|
async test "mp4vc1 类型匹配：hvc1 下的 avcC 不借（位深 None）；avc1 下的 hvcC 不借；avc3 认 avcC；hev1 认 hvcC；avc1 下的 avvC（拼错）不认" {
  let a_h = probe_bytes(c1_file(c1_entry("hvc1", c1_head(0, 0), vc_avcc())))
  assert_eq(vc_video(a_h).bit_depth, None)
  let h_a = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), vc_hvcc())))
  assert_eq(vc_video(h_a).bit_depth, None)
  let a3 = probe_bytes(c1_file(c1_entry("avc3", c1_head(0, 0), vc_avcc())))
  assert_eq(vc_video(a3).bit_depth, Some(8))
  let hev1 = probe_bytes(c1_file(c1_entry("hev1", c1_head(0, 0), vc_hvcc())))
  assert_eq(vc_video(hev1).bit_depth, Some(8))
  let typo = probe_bytes(
    c1_file(
      c1_entry(
        "avc1",
        c1_head(0, 0),
        box("avvC", mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))),
      ),
    ),
  )
  assert_eq(vc_video(typo).bit_depth, None)
}

///|
async test "mp4vc1 合法分片空映射（真 fMP4 形态：stsc 体恰 8 字节 count 0 + 空 stts / stsz / stco + mvex/trex）：位深 8、色度 4:2:0 照给、colr 照给；对照：count 0 却带尾巴字节 / flags 非 0 的 stsc 仍按坏映射 → None；时间码轨空映射 → 起始帧不报" {
  let avcc = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let entry = c1_entry(
    "avc1",
    c1_head(0, 0),
    box("avcC", avcc) + c1_nclc(1, 1, 1),
  )
  let sd = box("stsd", zeros(4) + be32(1) + entry)
  let empty_sc = box("stsc", zeros(8))
  let stbl = box(
    "stbl",
    sd +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)) +
    empty_sc,
  )
  let trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
  )
  let trex = box(
    "trex",
    zeros(4) + be32(1) + be32(1) + be32(0) + be32(0) + be32(0),
  )
  let r = probe_bytes(
    ftyp() + box("moov", mvhd(1000, 1000) + trak + box("mvex", trex)),
  )
  let v = vc_video(r)
  assert_eq(v.bit_depth, Some(8))
  assert_eq(avcb_chroma(v), "420")
  assert_eq(
    v.color,
    Some({
      primaries: Some(1),
      transfer: Some(1),
      matrix: Some(1),
      full_range: None,
    }),
  )
  // 坏映射对照：count 0 带 4 字节尾巴 / flags 非 0
  let mk = fn(sc : Bytes) -> Bytes {
    let stbl = box(
      "stbl",
      sd +
      stts_box(0, 0, []) +
      box("stsz", zeros(12)) +
      box("stco", zeros(8)) +
      sc,
    )
    let trak = box(
      "trak",
      tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
    )
    ftyp() + box("moov", mvhd(1000, 1000) + trak + box("mvex", trex))
  }
  assert_eq(vc_video(probe_bytes(mk(box("stsc", zeros(12))))).bit_depth, None)
  assert_eq(
    vc_video(probe_bytes(mk(box("stsc", be32(1) + be32(0) + zeros(4))))).bit_depth,
    None,
  )
  // 时间码轨：空映射 → 起始帧不报（没有映射）
  let prefix = bb_ftyp + bb_largesize_box(b"free", 0, 16)
  let mdat = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let rt = probe_bytes(
    prefix + mdat + c4_tmcd_moov(st3_stsd_tmcd(), box("stsc", zeros(8))),
  )
  match rt.tracks[0] {
    Timecode(t) => assert_eq(t.start_frame, None)
    _ => fail("应时间码轨")
  }
}

///|
async test "mp4vc1 重复 / 冲突 / 扩展头 / 过大 / 描述选择 / 限读：两张不同 avcC（正逆序）→ 位深色度尺寸都 None；两张相同 → 照给；largesize 头的 avcC 照读；声明越过条目尾的 avcC 不读；stsc 指第 2 条 → None；短读读全照给、I/O 错误原样抛出" {
  let avcc1 = mkt_avcc(mkt_sps(num_units=1L, time_scale=20L))
  let avcc2 = mkt_avcc(mkt_sps(num_units=1001L, time_scale=60000L))
  assert_true(avcc1 != avcc2)
  let b1 = box("avcC", avcc1)
  let b2 = box("avcC", avcc2)
  let rab = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), b1 + b2)))
  let vab = vc_video(rab)
  assert_eq((vab.bit_depth, vab.width, vab.height), (None, 0, 0))
  assert_eq(avcb_chroma(vab), "none")
  let rba = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), b2 + b1)))
  assert_eq((vc_video(rba).bit_depth, vc_video(rba).width), (None, 0))
  let raa = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), b1 + b1)))
  assert_eq(vc_video(raa).bit_depth, Some(8))
  assert_true(vc_video(raa).width > 0)
  // largesize 头（16 字节）的 avcC
  let big = c1_big_box(b"avcC", avcc1)
  assert_eq(big.length(), 16 + avcc1.length())
  let rbig = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), big)))
  assert_eq(vc_video(rbig).bit_depth, Some(8))
  // 声明越过条目尾：size 字段比条目剩余量大 → 不读
  let over = be32(avcc1.length() + 8 + 64) + b"avcC" + avcc1
  let rover = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), over)))
  assert_eq(vc_video(rover).bit_depth, None)
  // 描述选择：stsc 指第 2 条（条目不存在）→ 不借首条目
  let sd = box("stsd", zeros(4) + be32(1) + c1_entry("avc1", c1_head(0, 0), b1))
  let rest = stts_box(0, 0, [(10, 100)]) + stsz_box(10) + st2_stco()
  let rd2 = probe_bytes(c2_file_stbl(sd + stsc_box([(1, 10, 2)]) + rest))
  assert_eq(vc_video(rd2).bit_depth, None)
  // 受限 Reader：读全照给；I/O 错误原样抛出
  let data = c1_file(c1_entry("avc1", c1_head(0, 0), b1))
  let rfull = @moodiainfo.probe(vr_short(data, 0))
  assert_eq(vc_video(rfull).bit_depth, Some(8))
  try @moodiainfo.probe(vr_fail(data, 3)) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
// ---------- mp4vc2（#32 / #33）：配置盒坏盒冲突、stsd 可信、分片描述选择（公开 probe 单变量） ----------

///|
fn vc2_avcc_box() -> Bytes {
  box("avcC", mkt_avcc(mkt_sps(num_units=1L, time_scale=20L)))
}

///|
fn vc2_vc(r : @moodiainfo.Report, i : Int32) -> @moodiainfo.VideoTrack raise {
  match r.tracks[i] {
    Video(v) => v
    _ => fail("应视频轨")
  }
}

///|
/// 两条目的 stsd：首条目 avc1 + 自定子盒（宽高自定），第二条目 avc1（1280x720、无子盒）
fn vc2_sd(
  children : Bytes,
  w~ : Int32 = 0,
  h~ : Int32 = 0,
  n~ : Int32 = 1,
) -> Bytes {
  let e1 = c1_entry("avc1", c1_head(w, h), children)
  let e2 = c1_entry("avc1", c1_head(1280, 720), b"")
  if n == 1 {
    box("stsd", zeros(4) + be32(1) + e1)
  } else {
    box("stsd", zeros(4) + be32(n) + e1 + e2)
  }
}

///|
async test "mp4vc2 配置盒坏盒冲突（公开 probe）：好 avcC 后跟同类可辨坏盒（size<8 / 扩展高位 / size=0 / 越条目尾）→ 位深 / 色度 / 配置尺寸 None，条目宽高（容器明确值）保留；坏先好后、好-坏-好 都 None；两张相同 → 照给；hvc1 下的坏 avcC / 坏 pasp 不算冲突；坏 colr 不抹位深" {
  let one = vc2_avcc_box()
  let bads : Array[Bytes] = [
    be32(4) + b"avcC",
    be32(1) + b"avcC" + b"\x80\x00\x00\x00" + be32(40) + zeros(8),
    b"\x00\x00\x00\x00avcC" + one[8:].to_owned(),
    be32(8 + 64 + one.length()) + b"avcC" + one[8:].to_owned(),
  ]
  for bad in bads {
    let a = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), one + bad)))
    assert_eq((vc2_vc(a, 0).bit_depth, vc2_vc(a, 0).width), (None, 0))
    assert_eq(avcb_chroma(vc2_vc(a, 0)), "none")
    let b = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), bad + one)))
    assert_eq(vc2_vc(b, 0).bit_depth, None)
    let c = probe_bytes(
      c1_file(c1_entry("avc1", c1_head(0, 0), one + bad + one)),
    )
    assert_eq(vc2_vc(c, 0).bit_depth, None)
    // 容器明确宽高保留
    let w = probe_bytes(
      c1_file(c1_entry("avc1", c1_head(1920, 1080), one + bad)),
    )
    assert_eq((vc2_vc(w, 0).width, vc2_vc(w, 0).height), (1920, 1080))
    assert_eq(vc2_vc(w, 0).bit_depth, None)
  }
  // 缺扩展头（真正的条目尾）→ 冲突
  let d = probe_bytes(
    c1_file(
      c1_entry("avc1", c1_head(0, 0), one + (be32(1) + b"avcC" + zeros(4))),
    ),
  )
  assert_eq(vc2_vc(d, 0).bit_depth, None)
  // 两张相同 → 照给
  let same = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), one + one)))
  assert_eq(vc2_vc(same, 0).bit_depth, Some(8))
  // 错类型：hvc1 下的坏 avcC 不算冲突（hvcC 照给）；坏 pasp 只停遍历
  let hv = vc_hvcc()
  let e = probe_bytes(
    c1_file(c1_entry("hvc1", c1_head(0, 0), hv + (be32(4) + b"avcC"))),
  )
  assert_eq(vc2_vc(e, 0).bit_depth, Some(8))
  let f = probe_bytes(
    c1_file(c1_entry("avc1", c1_head(0, 0), one + (be32(4) + b"pasp"))),
  )
  assert_eq(vc2_vc(f, 0).bit_depth, Some(8))
  // 坏 colr 本身不抹去位深
  let bad_colr = be32(26) + b"colr" + b"nclc" + be16(1) + be16(1) + be16(1)
  let g = probe_bytes(c1_file(c1_entry("avc1", c1_head(0, 0), one + bad_colr)))
  assert_eq(vc2_vc(g, 0).color, None)
  assert_eq(vc2_vc(g, 0).bit_depth, Some(8))
  // avc3 认 avcC；avc2 / avc4 缺依据不接
  assert_eq(
    vc2_vc(probe_bytes(c1_file(c1_entry("avc3", c1_head(0, 0), one))), 0).bit_depth,
    Some(8),
  )
  assert_eq(
    vc2_vc(probe_bytes(c1_file(c1_entry("avc2", c1_head(0, 0), one))), 0).bit_depth,
    None,
  )
  assert_eq(
    vc2_vc(probe_bytes(c1_file(c1_entry("avc4", c1_head(0, 0), one))), 0).bit_depth,
    None,
  )
}

///|
fn vc2_bd(r : @moodiainfo.Report) -> Int32? raise {
  vc2_vc(r, 0).bit_depth
}

///|
fn vc2_col(r : @moodiainfo.Report) -> @moodiainfo.ColorInfo? raise {
  vc2_vc(r, 0).color
}

///|
fn vc2_derived_none(r : @moodiainfo.Report) -> Bool raise {
  let v = vc2_vc(r, 0)
  v.color is None &&
  v.bit_depth is None &&
  v.chroma_subsampling is None &&
  v.width == 0 &&
  v.height == 0
}

///|
async test "mp4vc2 stsd 可信（公开 probe）：双 stsd 配置与尺寸都不同（两序）→ 颜色 / 位深 / 色度 / 配置尺寸都 None、首条目宽高保留；好 stsd 后非法版本 / 非法头 / 计数 1 实 2 / 计数 2 实 1 / 尾巴盒 / 父尾截断 → 派生字段全 None；正常轨时长 / 帧率 / 码率不受影响" {
  let one = vc2_avcc_box()
  let sd_a = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(0, 0), one + c1_nclc(1, 1, 1)),
  )
  let sd_b = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(0, 0), vc_hvcc()),
  )
  let rest = st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco()
  for sds in [[sd_a, sd_b], [sd_b, sd_a]] {
    let r = probe_bytes(c2_file_stbl(sds[0] + sds[1] + rest))
    let v = vc2_vc(r, 0)
    assert_eq((v.color, v.bit_depth, v.width, v.height), (None, None, 0, 0))
    assert_eq(avcb_chroma(v), "none")
  }
  // 首条目宽高（容器明确值）保留
  let sd_w = box(
    "stsd",
    zeros(4) + be32(1) + c1_entry("avc1", c1_head(1920, 1080), one),
  )
  let rw = probe_bytes(c2_file_stbl(sd_w + sd_b + rest))
  assert_eq(
    (vc2_vc(rw, 0).width, vc2_vc(rw, 0).height, vc2_vc(rw, 0).bit_depth),
    (1920, 1080, None),
  )
  // 合法后：非法版本 / 非法头 / 计数 1 实 2 / 计数 2 实 1 / 尾巴盒 / 父尾截断
  let good = sd_a
  let bad_ver = box(
    "stsd",
    be32(0x01000000) + be32(1) + c1_entry("avc1", c1_head(0, 0), one),
  )
  let bad_hdr = be32(4) + b"stsd"
  let cnt_1_2 = box(
    "stsd",
    zeros(4) +
    be32(1) +
    c1_entry("avc1", c1_head(0, 0), one) +
    c1_entry("avc1", c1_head(1280, 720), b""),
  )
  let cnt_2_1 = box(
    "stsd",
    zeros(4) + be32(2) + c1_entry("avc1", c1_head(0, 0), one),
  )
  let tail = box(
    "stsd",
    zeros(4) +
    be32(1) +
    c1_entry("avc1", c1_head(0, 0), one) +
    box("free", zeros(4)),
  )
  let over = c2_inflate(good, 4)
  let others = st2_stsc() +
    stts_box(0, 0, [(10, 100)]) +
    stsz_box(10) +
    st2_stco()
  assert_true(
    vc2_derived_none(probe_bytes(c2_file_stbl(good + bad_ver + rest))),
  )
  assert_true(
    vc2_derived_none(probe_bytes(c2_file_stbl(good + bad_hdr + rest))),
  )
  assert_true(vc2_derived_none(probe_bytes(c2_file_stbl(cnt_1_2 + rest))))
  assert_true(vc2_derived_none(probe_bytes(c2_file_stbl(cnt_2_1 + rest))))
  assert_true(vc2_derived_none(probe_bytes(c2_file_stbl(tail + rest))))
  assert_true(vc2_derived_none(probe_bytes(c2_file_stbl(others + over))))
  // 对照：好 stsd 单独 → 全有
  let ok = vc2_vc(probe_bytes(c2_file_stbl(good + rest)), 0)
  assert_eq(
    (ok.color, ok.bit_depth),
    (
      Some({
        primaries: Some(1),
        transfer: Some(1),
        matrix: Some(1),
        full_range: None,
      }),
      Some(8),
    ),
  )
  // 正常轨：时长 / 帧率 / 码率与无配置盒文件一致
  let plain = vc2_vc(
    probe_bytes(
      c2_file_stbl(
        box(
          "stsd",
          zeros(4) + be32(1) + c1_entry("avc1", c1_head(1920, 1080), b""),
        ) +
        rest,
      ),
    ),
    0,
  )
  let withv = vc2_vc(
    probe_bytes(
      c2_file_stbl(
        box(
          "stsd",
          zeros(4) + be32(1) + c1_entry("avc1", c1_head(1920, 1080), one),
        ) +
        rest,
      ),
    ),
    0,
  )
  assert_eq(
    (withv.duration, withv.frame_rate, withv.bitrate),
    (plain.duration, plain.frame_rate, plain.bitrate),
  )
}

///|
fn vc2_trex(tid : Int32, desc : Int32, dur : Int32) -> Bytes {
  box("trex", zeros(4) + be32(tid) + be32(desc) + be32(dur) + be32(0) + be32(0))
}

///|
/// tfhd 带 flags bit1（显式 sample_description_index）；with_field=false 时只写 track_id 就截断（显式位置位却字段截断）
fn vc2_tfhd_desc(tid : Int32, desc : Int32, with_field~ : Bool = true) -> Bytes {
  let mut body = be32(0x2) + be32(tid)
  if with_field {
    body = body + be32(desc)
  }
  box("tfhd", body)
}

///|
/// traf：自定头（声明长度可改）包 tfhd + trun
fn vc2_traf(tfhd : Bytes, declared~ : Int32 = 0) -> Bytes {
  let body = tfhd + trun(0x100, [10], 1000)
  if declared == 0 {
    box("traf", body)
  } else {
    be32(declared) + b"traf" + body
  }
}

///|
/// 分片文件：ftyp + moov(mvhd + trak(stsd + 空 stsc + 空 stts/stsz/stco + mvex(trex 们))) + moof 们 + mdat；moof_before=true 时 moof 放 moov 前
fn vc2_frag_file(
  sd : Bytes,
  trexs : Bytes,
  moofs : Bytes,
  moof_before~ : Bool = false,
) -> Bytes {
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
async test "mp4vc2 分片描述选择（公开 probe 单变量，空映射 + 单描述）：无 trex（未知）→ 照给；trex 描述 0 / 2 / 高位 → None；1 → 照给；同轨重复 (1,2) (2,1) → None、(1,1) → 照给；不同轨各按各的；默认时长高位 + 描述 2 → 描述不丢（None）、时长回退不变；trex 越过 mvex → None；tfhd 显式位置位却字段截断 / 越过 traf → None；tfhd 显式 2 → None、1 → 照给；moof 在 moov 前 / 后、重复 moof 1→2 → None；真 fMP4 正例保留" {
  let one = vc2_avcc_box()
  let sd1 = vc2_sd(one + c1_nclc(1, 1, 1))
  let expect : @moodiainfo.ColorInfo? = Some({
    primaries: Some(1),
    transfer: Some(1),
    matrix: Some(1),
    full_range: None,
  })
  let moof0 = moof(
    1,
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  // 无 trex：未知 → 不表态，单描述照给
  let r_none = probe_bytes(vc2_frag_file(sd1, b"", moof0))
  assert_eq(vc2_bd(r_none), Some(8))
  assert_eq(vc2_col(r_none), expect)
  // trex 描述 0 / 2 / 高位 → None；1 → 照给
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 0, 10), moof0))),
    None,
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 2, 10), moof0))),
    None,
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 0x80000001, 10), moof0))),
    None,
  )
  let r1 = probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), moof0))
  assert_eq((vc2_bd(r1), vc2_col(r1)), (Some(8), expect))
  // 初始化段（无 moof）同样按 trex 核
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 2, 10), b""))),
    None,
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), b""))),
    Some(8),
  )
  // 同轨重复：不同两序 → None；相同 → 照给
  assert_eq(
    vc2_bd(
      probe_bytes(
        vc2_frag_file(sd1, vc2_trex(1, 1, 10) + vc2_trex(1, 2, 10), moof0),
      ),
    ),
    None,
  )
  assert_eq(
    vc2_bd(
      probe_bytes(
        vc2_frag_file(sd1, vc2_trex(1, 2, 10) + vc2_trex(1, 1, 10), moof0),
      ),
    ),
    None,
  )
  assert_eq(
    vc2_bd(
      probe_bytes(
        vc2_frag_file(sd1, vc2_trex(1, 1, 10) + vc2_trex(1, 1, 10), moof0),
      ),
    ),
    Some(8),
  )
  // 默认时长高位 + 描述 2：描述不丢（None）；时长回退与「trex 整条丢」时相同（时长留空）
  let r_hi = probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 2, -1), moof0))
  assert_eq(vc2_bd(r_hi), None)
  assert_eq(
    vc2_vc(r_hi, 0).duration,
    vc2_vc(probe_bytes(vc2_frag_file(sd1, b"", moof0)), 0).duration,
  )
  // trex 越过 mvex（声明比 mvex 尾长 8）→ 已证坏 → None
  let trex_over = c2_inflate(vc2_trex(1, 1, 10), 8)
  let mvex_over = box("mvex", trex_over + zeros(0))
  let stbl = box(
    "stbl",
    sd1 +
    box("stsc", zeros(8)) +
    stts_box(0, 0, []) +
    box("stsz", zeros(12)) +
    box("stco", zeros(8)),
  )
  let trak = box(
    "trak",
    tkhd(1) + box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
  )
  let r_over = probe_bytes(
    ftyp() +
    box("moov", mvhd(1000, 1000) + trak + mvex_over) +
    moof0 +
    box("mdat", zeros(1000)),
  )
  assert_eq(vc2_bd(r_over), None)
  // tfhd 显式位置位却字段截断（tfhd 只到 track_id）→ None；越过 traf（traf 声明只到 tfhd 的 track_id，描述字段在 traf 之外；
  // 该 traf 没有 trun、分片不进 frags，显式指错仍要记）→ None
  let m_cut = moof(
    1,
    box("traf", vc2_tfhd_desc(1, 2, with_field=false) + trun(0x100, [10], 1000)),
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m_cut))),
    None,
  )
  let traf_cut = vc2_traf(vc2_tfhd_desc(1, 2), declared=8 + 16)
  let m_over = moof(
    1,
    traf_cut +
    box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m_over))),
    None,
  )
  // tfhd 显式 2 → None；1 → 照给；moof 在 moov 前 / 后；重复 moof 1→2 → None；无 trex 时 tfhd 2 仍 None
  let m2 = moof(1, vc2_traf(vc2_tfhd_desc(1, 2)))
  let m1 = moof(1, vc2_traf(vc2_tfhd_desc(1, 1)))
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m2))),
    None,
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m1))),
    Some(8),
  )
  assert_eq(
    vc2_bd(
      probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m2, moof_before=true)),
    ),
    None,
  )
  assert_eq(
    vc2_bd(
      probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m1, moof_before=true)),
    ),
    Some(8),
  )
  assert_eq(
    vc2_bd(probe_bytes(vc2_frag_file(sd1, vc2_trex(1, 1, 10), m1 + m2))),
    None,
  )
  assert_eq(vc2_bd(probe_bytes(vc2_frag_file(sd1, b"", m2))), None)
  // 真 fMP4 正例保留（mp4vc1 的空映射用例）
  let rf = probe_bytes(
    ftyp() +
    box(
      "moov",
      mvhd(1000, 1000) +
      box(
        "trak",
        tkhd(1) +
        box(
          "mdia",
          mdhd(1000, 1000) +
          hdlr("vide") +
          box(
            "minf",
            box(
              "stbl",
              vc2_sd(one + c1_nclc(1, 1, 1)) +
              stts_box(0, 0, []) +
              box("stsz", zeros(12)) +
              box("stco", zeros(8)) +
              box("stsc", zeros(8)),
            ),
          ),
        ),
      ) +
      box(
        "mvex",
        box("trex", zeros(4) + be32(1) + be32(1) + be32(0) + be32(0) + be32(0)),
      ),
    ),
  )
  assert_eq((vc2_bd(rf), vc2_col(rf)), (Some(8), expect))
}

///|
async test "mp4vc2 不同轨：轨 1 trex 指 2、轨 2 trex 指 1 → 轨 1 None、轨 2 照给；轨 1 的 tfhd 显式 2 不影响轨 2；时间码轨空映射起始帧不报" {
  let one = vc2_avcc_box()
  let sd = vc2_sd(one + c1_nclc(1, 1, 1))
  let stbl_of = fn(id : Int32) -> Bytes {
    let stbl = box(
      "stbl",
      sd +
      box("stsc", zeros(8)) +
      stts_box(0, 0, []) +
      box("stsz", zeros(12)) +
      box("stco", zeros(8)),
    )
    box(
      "trak",
      tkhd(id) +
      box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
    )
  }
  let moov = box(
    "moov",
    mvhd(1000, 1000) +
    stbl_of(1) +
    stbl_of(2) +
    box("mvex", vc2_trex(1, 2, 10) + vc2_trex(2, 1, 10)),
  )
  let m = moof(1, vc2_traf(vc2_tfhd_desc(1, 2))) +
    moof(
      2,
      box("traf", box("tfhd", be32(0) + be32(2)) + trun(0x100, [10], 1000)),
    )
  let r = probe_bytes(ftyp() + moov + m + box("mdat", zeros(1000)))
  assert_eq(r.tracks.length(), 2)
  assert_eq(vc2_vc(r, 0).bit_depth, None)
  assert_eq(vc2_vc(r, 1).bit_depth, Some(8))
  // 时间码轨：空映射 → 起始帧不报（mp4vc1 用例保留）
  let prefix = bb_ftyp + bb_largesize_box(b"free", 0, 16)
  let mdat = b"\x00\x00\x00\x0Cmdat" + b"\x00\x01\x5F\x90"
  let rt = probe_bytes(
    prefix + mdat + c4_tmcd_moov(st3_stsd_tmcd(), box("stsc", zeros(8))),
  )
  match rt.tracks[0] {
    Timecode(t) => assert_eq(t.start_frame, None)
    _ => fail("应时间码轨")
  }
}

///|
async test "mp4vc2 真实非零短读 / 配置头内截断 / 读量上限 / I/O：每次最多 7 字节 → 无轨不崩；每次最多 moov 长度（非零、小于文件：真实短读）→ moov 读全、位深照给，单次读 ≤ 上限、总读量 ≤ 上限×次数；文件截在 avcC 头内 / 体内 → 位深 None、轨照报不崩；I/O 第 3 次读抛出" {
  let one = vc2_avcc_box()
  let data = c1_file(c1_entry("avc1", c1_head(1920, 1080), one))
  let r7 = @moodiainfo.probe(vr_short(data, 7))
  assert_eq(r7.tracks.length(), 0)
  // moov 长度 = 盒头 size 字段（ftyp 之后）；上限取 moov 长度：moov 一次读全，更长的读（没有）才截
  let fl = ftyp().length()
  let moov_len = c2_be32(data[fl:fl + 4].to_owned())
  assert_true(moov_len > 0 && moov_len < data.length())
  let vrm = vr_short(data, moov_len)
  let rm = @moodiainfo.probe(vrm)
  assert_eq(vc2_vc(rm, 0).bit_depth, Some(8))
  assert_true(vrm.max_len <= moov_len)
  assert_true(vrm.bytes <= moov_len.to_int64() * vrm.reads.to_int64())
  assert_true(vrm.bytes <= 67108864L)
  // 截在 avcC 盒头内（文件尾落在 avcC 起点 + 4）：条目声明越过截断的 moov 窗口 → 条目字段（宽高 / 配置盒）都不读，不崩
  let off = rg_offset(data, b"avcC")
  assert_true(off > 0)
  let cut_hdr = data[0:off + 4].to_owned()
  let rc = @moodiainfo.probe(vr_short(cut_hdr, 0))
  assert_eq(rc.tracks.length(), 1)
  assert_eq(vc2_vc(rc, 0).bit_depth, None)
  assert_eq((vc2_vc(rc, 0).width, vc2_vc(rc, 0).height), (0, 0))
  // 截在 avcC 体内（盒头之后 6 字节）：声明越过文件尾 → 不读
  let cut_body = data[0:off + 14].to_owned()
  let rb = @moodiainfo.probe(vr_short(cut_body, 0))
  assert_eq(rb.tracks.length(), 1)
  assert_eq(vc2_vc(rb, 0).bit_depth, None)
  try @moodiainfo.probe(vr_fail(data, 3)) catch {
    @moodiainfo.ReaderError::Io(source~) =>
      inspect(source, content="virtual read failure")
    _ => fail("应抛 Io")
  } noraise {
    _ => fail("应抛 ReaderError")
  }
}

///|
/// 只读找 needle 在 data 里的起点（找不到 -1）
fn rg_offset(data : Bytes, needle : Bytes) -> Int32 {
  let n = data.length()
  let m = needle.length()
  let mut i = 0
  while i + m <= n {
    let mut j = 0
    let mut same = true
    while j < m {
      if data[i + j] != needle[j] {
        same = false
        break
      }
      j = j + 1
    }
    if same {
      return i
    }
    i = i + 1
  }
  -1
}

///|
// ---------- mp4vc3（#34）：分片父界、trex 自身盒尾、同 traf 多个 tfhd ----------

///|
/// 两条视频轨（同一 stsd：avc1 + avcC + colr）+ 空 stsc + 空 stts/stsz/stco + mvex(trex 们) + moof 们；moof_before=true 时 moof 放 moov 前
fn vc3_two_track_file(
  trexs : Bytes,
  moofs : Bytes,
  moof_before~ : Bool = false,
) -> Bytes {
  let sd = vc2_sd(vc2_avcc_box() + c1_nclc(1, 1, 1))
  let trak_of = fn(id : Int32) -> Bytes {
    let stbl = box(
      "stbl",
      sd +
      box("stsc", zeros(8)) +
      stts_box(0, 0, []) +
      box("stsz", zeros(12)) +
      box("stco", zeros(8)),
    )
    box(
      "trak",
      tkhd(id) +
      box("mdia", mdhd(1000, 1000) + hdlr("vide") + box("minf", stbl)),
    )
  }
  let moov = box(
    "moov",
    mvhd(1000, 1000) + trak_of(1) + trak_of(2) + box("mvex", trexs),
  )
  let mdat = box("mdat", zeros(1000))
  if moof_before {
    ftyp() + moofs + moov + mdat
  } else {
    ftyp() + moov + moofs + mdat
  }
}

///|
/// 单轨分片文件（同 vc2_frag_file，但 moof 自定整个字节）
fn vc3_one_track_file(trexs : Bytes, moofs : Bytes) -> Bytes {
  vc2_frag_file(vc2_sd(vc2_avcc_box() + c1_nclc(1, 1, 1)), trexs, moofs)
}

///|
async test "mp4vc3 分片父界（公开 probe）：traf 声明只到 tfhd 的 track_id，描述字段在父外——父内字节全固定、只换父外的值 1 / 2 / 0、前置 base_data_offset、largesize 头 → 一律 None（显式位置位却装不下 = 已证坏，不读父外）；tfhd 自己声明过短（字段在自己盒外、父内）→ None；tfhd 声明伸到父外但字段在父内 → 照读；trun 伸到父外 → 只解析父内条目、时长按已解析条目" {
  let trex1 = vc2_trex(1, 1, 10)
  // 父内：tfhd 头 8 + verflags 4 + track_id 4 = 16；描述字段（父外）值随 outside 变
  let mk = fn(outside : Int32) -> Bytes {
    let tfhd = be32(20) + b"tfhd" + be32(0x2) + be32(1) + be32(outside)
    let m = moof(1, be32(24) + b"traf" + tfhd + trun(0x100, [10], 1000))
    vc3_one_track_file(trex1, m)
  }
  for outside in [1, 2, 0] {
    let r = probe_bytes(mk(outside))
    assert_eq(vc2_vc(r, 0).bit_depth, None)
    assert_eq(vc2_vc(r, 0).color, None)
  }
  // 前置 base_data_offset（bit0）也在父外：父内只到 track_id，base(8) + desc(4) 都在父外，换父外值结果不变
  let mk_base = fn(outside : Int32) -> Bytes {
    let tfhd = be32(32) +
      b"tfhd" +
      be32(0x3) +
      be32(1) +
      (be32(0) + be32(outside)) +
      be32(outside)
    let m = moof(1, be32(24) + b"traf" + tfhd + trun(0x100, [10], 1000))
    vc3_one_track_file(trex1, m)
  }
  for outside in [1, 2, 0] {
    assert_eq(vc2_vc(probe_bytes(mk_base(outside)), 0).bit_depth, None)
  }
  // largesize 头的 tfhd（16 字节头，声明 24 = 头 + verflags + track_id）：父内只到 track_id，描述字段在父外 → None，父外值不变结果
  let mk_big = fn(outside : Int32) -> Bytes {
    let tfhd = be32(1) +
      b"tfhd" +
      (be32(0) + be32(24)) +
      be32(0x2) +
      be32(1) +
      be32(outside)
    let m = moof(1, be32(8 + 24) + b"traf" + tfhd + trun(0x100, [10], 1000))
    vc3_one_track_file(trex1, m)
  }
  for outside in [1, 2, 0] {
    assert_eq(vc2_vc(probe_bytes(mk_big(outside)), 0).bit_depth, None)
  }
  // tfhd 自己声明只到 track_id（16）：显式位置位了、描述字段不在自己盒内（父内紧跟的是 free 12 字节，再是 trun）→ 不读 → 已证坏 → None
  let short_own = moof(
    1,
    be32(8 + 16 + 12 + 20) +
    b"traf" +
    (be32(16) + b"tfhd" + be32(0x2) + be32(1)) +
    box("free", zeros(4)) +
    trun(0x100, [10], 1000),
  )
  assert_eq(
    vc2_vc(probe_bytes(vc3_one_track_file(trex1, short_own)), 0).bit_depth,
    None,
  )
  // tfhd 声明伸到父外（32）但描述字段在父内（父 28 = 头 + verflags + track_id + 描述）→ 照读（值 1 → 照给；值 2 → None）；
  // 父外那 4 字节（tfhd 多声明的部分）不读
  let mk_over = fn(desc : Int32) -> Bytes {
    moof(
      1,
      be32(28) +
      b"traf" +
      (be32(32) + b"tfhd" + be32(0x2) + be32(1) + be32(desc) + be32(0x7A)) +
      trun(0x100, [10], 1000),
    )
  }
  assert_eq(
    vc2_vc(probe_bytes(vc3_one_track_file(trex1, mk_over(1))), 0).bit_depth,
    Some(8),
  )
  assert_eq(
    vc2_vc(probe_bytes(vc3_one_track_file(trex1, mk_over(2))), 0).bit_depth,
    None,
  )
  // trun 伸到父外：traf 声明 40 = 头 8 + tfhd 20 + 12，trun 只剩 12 字节（盒头 8 + verflags 4），连 count 都装不下 →
  // 这个 trun 不算（没有分片）：时长仍取 mdhd 的 1000/1000、帧率 None（旧口径报「1 条 × 10」是把父内残片当前缀冒充完整时长，#33 纠偏）；位深照给
  let traf_cut = be32(24 + 16) +
    b"traf" +
    vc2_tfhd_desc(1, 1) +
    be32(8 + 4 + 12) +
    b"trun" +
    be32(0x100) +
    be32(3) +
    be32(10) +
    be32(20) +
    be32(30)
  let r_cut = probe_bytes(vc3_one_track_file(trex1, moof(1, traf_cut)))
  let r_one = probe_bytes(
    vc3_one_track_file(
      trex1,
      moof(1, box("traf", vc2_tfhd_desc(1, 1) + trun(0x100, [10], 1000))),
    ),
  )
  let (c1, o1) = (vc2_vc(r_cut, 0), vc2_vc(r_one, 0))
  assert_eq(
    (c1.duration, c1.frame_rate, c1.bit_depth),
    (dur(1000, 1000), None, Some(8)),
  )
  assert_eq(
    (o1.duration, o1.frame_rate),
    (dur(1000, 1000), @moodiainfo.Rational::make(num=100, den=1)),
  )
  // 对照：traf 多包 4 字节（trun 头 + count 装下、条目一条都没有）→ 有分片、声明 3 条已解析 0 → 缺证：时长不补（mdhd）、帧率靠 trex 兜底 100
  let traf_cut2 = be32(24 + 20) +
    b"traf" +
    vc2_tfhd_desc(1, 1) +
    be32(8 + 4 + 12) +
    b"trun" +
    be32(0x100) +
    be32(3) +
    be32(10) +
    be32(20) +
    be32(30)
  let c2 = vc2_vc(probe_bytes(vc3_one_track_file(trex1, moof(1, traf_cut2))), 0)
  assert_eq(
    (c2.duration, c2.frame_rate, c2.bitrate),
    (dur(1000, 1000), @moodiainfo.Rational::make(num=100, den=1), None),
  )
}

///|
async test "mp4vc3 trex 自身盒尾（公开 probe）：短 trex（声明 13：体只有 5 字节，track_ID 装不下）后面紧跟 free 盒，free 的大小字段前 3 字节被借成假 track_ID——哨兵换 0x210（借出 2）/ 0x110（借出 1）/ 0x310（借出 3）结果都同：两轨照给，不污染相邻轨；trex 体不足 16 但 track_ID 读得到 → 该轨 None（已证坏）；时长高位只记时长 0、描述照记" {
  // 短 trex：头 8 + verflags 4 + 00（1 字节）= 声明 13；free 大小 0x210 → 借出的 tid = 00 | 00 00 02 = 2
  let mk = fn(free_size : Int32) -> Bytes {
    let short_trex = be32(13) + b"trex" + zeros(4) + b"\x00"
    let free = be32(free_size) + b"free" + zeros(free_size - 8)
    vc3_two_track_file(
      vc2_trex(1, 1, 10) + vc2_trex(2, 1, 10) + short_trex + free,
      moof(
        1,
        box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
      ),
    )
  }
  for fs in [0x210, 0x110, 0x310] {
    let r = probe_bytes(mk(fs))
    assert_eq(
      (vc2_vc(r, 0).bit_depth, vc2_vc(r, 1).bit_depth),
      (Some(8), Some(8)),
    )
  }
  // 对照：没有短 trex → 同
  let r0 = probe_bytes(
    vc3_two_track_file(
      vc2_trex(1, 1, 10) + vc2_trex(2, 1, 10),
      moof(
        1,
        box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
      ),
    ),
  )
  assert_eq(
    (vc2_vc(r0, 0).bit_depth, vc2_vc(r0, 1).bit_depth),
    (Some(8), Some(8)),
  )
  // trex 体不足 16 但 track_ID 读得到（声明 14：体 6 字节 = verflags + track_ID 2 字节）→ 其实 track_ID 读不到（不足 8 字节体）→ 不认；
  // 声明 16：体 8 字节 = verflags + track_ID → 读得到、描述读不到 → 该轨已证坏 → None
  let trex_short = be32(16) + b"trex" + zeros(4) + be32(1)
  let rt = probe_bytes(vc3_one_track_file_vc3(trex_short))
  assert_eq(vc2_vc(rt, 0).bit_depth, None)
  // 声明 13（体 5 字节）→ track_ID 读不到 → 不认这条 trex（未知 → 单描述照给）
  let trex_unread = be32(13) + b"trex" + zeros(4) + b"\x00"
  let ru = probe_bytes(vc3_one_track_file_vc3(trex_unread))
  assert_eq(vc2_vc(ru, 0).bit_depth, Some(8))
}

///|
/// 单轨分片文件（stsd 两条目也能用：这里 stsd 只有一条）
fn vc3_one_track_file_vc3(trexs : Bytes) -> Bytes {
  vc3_one_track_file(
    trexs,
    moof(
      1,
      box("traf", box("tfhd", be32(0) + be32(1)) + trun(0x100, [10], 1000)),
    ),
  )
}

///|
async test "mp4vc3 同一 traf 多个 tfhd（公开 probe）：各按自己头的 track_id 记显式描述——同轨 2→1 / 1→2 / 2→1→1 / 2→无显式 → None（已证冲突不能恢复）；不同轨两序：(轨1 指 2, 轨2 无显式) → 轨 1 None、轨 2 照给（坏值不挂到后轨）；(轨2 无显式, 轨1 指 2) → 同；moof 在 moov 前 / 后；不同 traf 对照各自归属；时长 / 码率按最后一个 tfhd 的轨与默认值、与单 tfhd 文件一致" {
  let trexs = vc2_trex(1, 1, 10) + vc2_trex(2, 1, 10)
  let tr = trun(0x100, [10], 1000)
  let plain = fn(tf : Bytes) -> Bytes { moof(1, box("traf", tf + tr)) }
  let two = fn(a : Bytes, b : Bytes) -> Bytes {
    moof(1, box("traf", a + b + tr))
  }
  // 真正的三个 tfhd 在同一 traf 里（mp4frag1 纠偏：原写法 two(...) + 第三个头 是把第三个 tfhd 散落在顶层，不算 2→1→1）
  let three = fn(a : Bytes, b : Bytes, c : Bytes) -> Bytes {
    moof(1, box("traf", a + b + c + tr))
  }
  // 同轨：2→1、1→2、2→1→1、2→无显式 → None
  let r21 = probe_bytes(
    vc3_one_track_file(
      vc2_trex(1, 1, 10),
      two(vc2_tfhd_desc(1, 2), vc2_tfhd_desc(1, 1)),
    ),
  )
  assert_eq(vc2_vc(r21, 0).bit_depth, None)
  let r12 = probe_bytes(
    vc3_one_track_file(
      vc2_trex(1, 1, 10),
      two(vc2_tfhd_desc(1, 1), vc2_tfhd_desc(1, 2)),
    ),
  )
  assert_eq(vc2_vc(r12, 0).bit_depth, None)
  // 同一 traf 里 2→1→1（同一 trun 前三个头）：已证坏不能恢复 → None
  let r211 = probe_bytes(
    vc3_one_track_file(
      vc2_trex(1, 1, 10),
      three(vc2_tfhd_desc(1, 2), vc2_tfhd_desc(1, 1), vc2_tfhd_desc(1, 1)),
    ),
  )
  assert_eq(vc2_vc(r211, 0).bit_depth, None)
  // 对照（旧写法保留、改准名称）：两个头在 traf 里 2→1，第三个头散落在顶层 moof 之外——顶层不认 tfhd，结果同 2→1
  let r211_stray = probe_bytes(
    vc3_one_track_file(
      vc2_trex(1, 1, 10),
      two(vc2_tfhd_desc(1, 2), vc2_tfhd_desc(1, 1)) + vc2_tfhd_desc(1, 1),
    ),
  )
  assert_eq(vc2_vc(r211_stray, 0).bit_depth, None)
  let r2n = probe_bytes(
    vc3_one_track_file(
      vc2_trex(1, 1, 10),
      two(vc2_tfhd_desc(1, 2), box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq(vc2_vc(r2n, 0).bit_depth, None)
  // 对照：两个都无显式 / 两个都 1 → 照给
  assert_eq(
    vc2_vc(
      probe_bytes(
        vc3_one_track_file(
          vc2_trex(1, 1, 10),
          two(box("tfhd", be32(0) + be32(1)), box("tfhd", be32(0) + be32(1))),
        ),
      ),
      0,
    ).bit_depth,
    Some(8),
  )
  assert_eq(
    vc2_vc(
      probe_bytes(
        vc3_one_track_file(
          vc2_trex(1, 1, 10),
          two(vc2_tfhd_desc(1, 1), vc2_tfhd_desc(1, 1)),
        ),
      ),
      0,
    ).bit_depth,
    Some(8),
  )
  // 不同轨两序：(轨 1 指 2, 轨 2 无显式) → 轨 1 None、轨 2 照给；反序同
  for
    m in [
      two(vc2_tfhd_desc(1, 2), box("tfhd", be32(0) + be32(2))),
      two(box("tfhd", be32(0) + be32(2)), vc2_tfhd_desc(1, 2)),
    ] {
    let ra = probe_bytes(vc3_two_track_file(trexs, m))
    assert_eq(
      (vc2_vc(ra, 0).bit_depth, vc2_vc(ra, 1).bit_depth),
      (None, Some(8)),
    )
    // moof 在 moov 前
    let rb = probe_bytes(vc3_two_track_file(trexs, m, moof_before=true))
    assert_eq(
      (vc2_vc(rb, 0).bit_depth, vc2_vc(rb, 1).bit_depth),
      (None, Some(8)),
    )
  }
  // 不同轨：(轨 2 无显式, 轨 1 指 2) 的另一种：轨 2 指 2、轨 1 无显式 → 轨 2 None、轨 1 照给
  let rc = probe_bytes(
    vc3_two_track_file(
      trexs,
      two(vc2_tfhd_desc(2, 2), box("tfhd", be32(0) + be32(1))),
    ),
  )
  assert_eq((vc2_vc(rc, 0).bit_depth, vc2_vc(rc, 1).bit_depth), (Some(8), None))
  // 不同 traf 对照：两个 traf 各一个 tfhd → 各归各的轨（轨 1 指 2 → 轨 1 None；轨 2 无显式 → 照给）
  let rd = probe_bytes(
    vc3_two_track_file(
      trexs,
      moof(
        1,
        box("traf", vc2_tfhd_desc(1, 2) + tr) +
        box("traf", box("tfhd", be32(0) + be32(2)) + tr),
      ),
    ),
  )
  assert_eq((vc2_vc(rd, 0).bit_depth, vc2_vc(rd, 1).bit_depth), (None, Some(8)))
  // mp4frag1 起每个 tfhd 段各归各的轨：rc 的 traf 是 tfhd(轨 2, 指 2) + tfhd(轨 1) + trun —— trun 紧跟轨 1 的头，
  // 分片归轨 1（轨 2 的头后面没有 trun → 没分片）；单头文件各做一份对照，源时长 / 播放时长 / 码率 / 帧率逐项对。
  // （旧口径「分片归最后一个 tfhd 的轨」只比了 mdhd 时长，两轨都是 1000/1000，比不出归属）
  let r_single1 = probe_bytes(
    vc3_two_track_file(trexs, plain(box("tfhd", be32(0) + be32(1)))),
  )
  let (a1, a2) = (vc2_vc(rc, 0), vc2_vc(r_single1, 0))
  // 轨 2 在 rc 里没分片 → 对「只有轨 1 的头 + trun」文件里的轨 2（同样没分片）
  let (b1, b2) = (vc2_vc(rc, 1), vc2_vc(r_single1, 1))
  assert_eq(
    (a1.duration, a1.playback_duration, a1.bitrate, a1.frame_rate),
    (a2.duration, a2.playback_duration, a2.bitrate, a2.frame_rate),
  )
  assert_eq(
    (b1.duration, b1.playback_duration, b1.bitrate, b1.frame_rate),
    (b2.duration, b2.playback_duration, b2.bitrate, b2.frame_rate),
  )
  // 轨 1：1 条样本 × 10 tick → 帧率 100；轨 2 没分片 → 帧率空；时长都取 mdhd 的 1000/1000（mdhd 优先于分片）；trun 不带尺寸 → 码率 None
  assert_eq(
    (a1.duration, a1.frame_rate, a1.bitrate),
    (dur(1000, 1000), @moodiainfo.Rational::make(num=100, den=1), None),
  )
  assert_eq(
    (b1.duration, b1.frame_rate, b1.bitrate),
    (dur(1000, 1000), None, None),
  )
}
