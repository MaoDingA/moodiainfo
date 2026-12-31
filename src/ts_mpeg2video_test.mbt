///|
// TS/M2TS 的 MPEG-2 视频（stream_type 0x02，h222 :3888「Rec. ITU-T H.262 | ISO/IEC 13818-2 Video or ISO/IEC 11172-2 constrained parameter
// video stream」）画面尺寸黑盒：只走公开 probe。
// 口径：PMT 归属明确、stream_type 恰 0x02、合法视频 PES（stream_id 0xE0–0xEF :2972–2973，有界 / 无界皆可）→ 负载起点处按结构解析
// sequence_header（00 00 01 B3，12 B + 可选量化矩阵，复用 ps_video.mbt 的 ps_video_parse 与 mpeg_es.mbt 的 mpeg12_seq_header_ok：
// marker / aspect 1–14 / frame_rate_code 1–8 / bit_rate 非 0）紧随 sequence_extension（00 00 01 B5，identifier 0001、marker）→ 14 位宽高
//（12 位 | 扩展 2 位）。0x02 也可能是受限 MPEG-1（无序列扩展）→ 只凭类型码或 B3 不给；0x01 / 0x10 / 歧义 / 加扰 / 假码 / 截断 /
// 矩阵内伪起始码 / 扩展错误缺证留空。只报宽高，不猜帧率 / 码率 / 扫描 / HDR / 色度。槽位：新类型只用剩余槽、从不挤人，旧六类
//（含 MPEG 音频）满槽时可让它出局。向量复用 ps_video_test.mbt（psv_seq_bits / psv_seq_ext / psv_matrix，按 13818-2 语法逐位写）。

///|
/// MPEG-2 视频 PES（stream_id 0xE0、带 PTS）：有界（len −1）或无界（len 0）
fn tmg_pes(payload : Bytes, unbounded~ : Bool = false) -> Bytes {
  tse_pes(0xE0, payload~, len=if unbounded { 0 } else { -1 }, pts=Some(90000L))
}

///|
/// 序列头 + 扩展（可选矩阵）+ GOP 头 + 图像头 + 片（填充到 tail 字节）
fn tmg_es(
  w : Int32,
  h : Int32,
  intra~ : Bytes = b"",
  non~ : Bytes = b"",
  h_ext~ : Int32 = 0,
  v_ext~ : Int32 = 0,
  ident~ : Int32 = 1,
  ext_marker~ : Int32 = 1,
  tail~ : Int32 = 0,
) -> Bytes {
  let mut p = psv_seq_bits(w, h, intra~, non~) +
    psv_seq_ext(h_ext~, v_ext~, ident~, marker=ext_marker) +
    pst_hex("000001B800000800") +
    pst_hex("00000100000100")
  if tail > 0 {
    p = p + Bytes::make(tail, 0x00)
  }
  p
}

///|
/// 文件：空包 → PAT → PMT（st → PID 0x101，默认 0x02；可选邻轨）→ 视频 PES 切包；m2ts 可选
fn tmg_file(
  pmt : Bytes,
  pes : Bytes,
  m2ts~ : Bool = false,
  pid~ : Int32 = 0x101,
) -> Bytes {
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  let mut out = tse_cat(head)
  for p in tse_split(pid, pes, cc0=3) {
    out = out + p
  }
  if m2ts {
    tst_m2ts(out)
  } else {
    out
  }
}

///|
/// PMT：st（默认 0x02）→ 0x101；可选 AAC 0x110 / MPEG 音频 0x111 / AVC 0x101 之外
fn tmg_pmt(
  st~ : Int32 = 0x02,
  extra~ : Array[(Int32, Int32, Bytes)] = [],
) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = [(st, 0x101, b"")]
  for e in extra {
    streams.push(e)
  }
  tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
}

///|
/// 轨 0x101 的 (codec, w, h, 色度, 位深, 逐行, 帧率)
fn tmg_facts(
  r : @moodiainfo.Report,
) -> (String, Int32, Int32, String, String, String, String) raise {
  let v = tse_video(r, 0x101)
  let c = match v.codec {
    Some(x) => x
    None => "none"
  }
  let ch = match v.chroma_subsampling {
    Some(_) => "some"
    None => "none"
  }
  let bd = match v.bit_depth {
    Some(x) => x.to_string()
    None => "none"
  }
  let il = match v.interlaced {
    Some(b) => b.to_string()
    None => "none"
  }
  let fr = match v.frame_rate {
    Some(x) => x.num.to_string() + "/" + x.den.to_string()
    None => "none"
  }
  (c, v.width, v.height, ch, bd, il, fr)
}

///|
async test "ts_mpeg2video1 正例 188：PMT 0x02 → PID 0x101，有界 PES 序列头 720×576 + 序列扩展 → mpeg2video / 720×576；色度 / 位深 / 逐行 / 帧率 / 时长 / 码率不推；无界 PES 同；M2TS 192 同" {
  let pes = tmg_pes(tmg_es(720, 576, tail=200))
  let r = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), pes)))
  assert_eq(
    tmg_facts(r),
    ("mpeg2video", 720, 576, "none", "none", "none", "none"),
  )
  let v = tse_video(r, 0x101)
  assert_eq((v.duration, v.bitrate), (None, None))
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"width\":720") || j.contains("\"width\": 720"),
    msg=j,
  )
  assert_true(
    j.contains("\"height\":576") || j.contains("\"height\": 576"),
    msg=j,
  )
  let u = @moodiainfo.probe(
    tse_reader(
      tmg_file(tmg_pmt(), tmg_pes(tmg_es(720, 576, tail=200), unbounded=true)),
    ),
  )
  assert_eq(
    tmg_facts(u),
    ("mpeg2video", 720, 576, "none", "none", "none", "none"),
  )
  let m = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), pes, m2ts=true)))
  assert_eq(
    tmg_facts(m),
    ("mpeg2video", 720, 576, "none", "none", "none", "none"),
  )
}

///|
async test "ts_mpeg2video1 四种量化矩阵布局与尺寸高位：无矩阵（扩展在 12）/ 只 intra（76）/ 只 non-intra（76）/ 两矩阵（140）→ 都解；矩阵内伪起始码（00 00 01 B5 / B3）不干扰；h_ext 2 / v_ext 1 → 320 | 0x2000 = 8512、240 | 0x1000 = 4336" {
  let none = b""
  let m1 = psv_matrix(0x33)
  let m2 = psv_matrix(0x55)
  let cases : Array[(String, Bytes, Int32)] = [
    ("none", tmg_es(320, 240, intra=none, non=none), 12),
    ("only_intra", tmg_es(320, 240, intra=m1, non=none), 76),
    ("only_non", tmg_es(320, 240, intra=none, non=m2), 76),
    ("both", tmg_es(320, 240, intra=m1, non=m2), 140),
  ]
  for c in cases {
    let (name, es, _) = c
    let r = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), tmg_pes(es))))
    let f = tmg_facts(r)
    assert_eq((f.0, f.1, f.2), ("mpeg2video", 320, 240), msg=name)
  }
  let big = tmg_es(320, 240, intra=none, non=none, h_ext=2, v_ext=1)
  let rb = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), tmg_pes(big))))
  let fb = tmg_facts(rb)
  assert_eq((fb.1, fb.2), (320 | 0x2000, 240 | 0x1000))
  assert_eq((fb.1, fb.2), (8512, 4336))
}

///|
async test "ts_mpeg2video1 同字节跨头 / 跨扩展 / 跨矩阵：同一份序列头 + 扩展的 PES（720×576）在序列头中（PES 14+6 = 20）/ 头与扩展之间（14+12 = 26）/ 扩展中（14+16 = 30）处切一刀；只 intra 矩阵版在矩阵中（14+40 = 54）处切一刀（AF 分包、重组逐字同、CC 逐包 +1）→ 结论同" {
  let plain = tmg_es(720, 576, tail=0)
  let pes = tmg_pes(plain)
  for c in [20, 26, 30] {
    let (pkts, sizes) = tz_split_at(pes, [c], cc0=3, pid=0x101)
    tz_check_split(pes, pkts, sizes)
    let head : Array[Bytes] = [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(0x0100, 0, tmg_pmt()),
    ]
    let r = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
    let f = tmg_facts(r)
    assert_eq((f.0, f.1, f.2), ("mpeg2video", 720, 576), msg="c=\{c}")
  }
  let intra = tmg_es(720, 576, intra=psv_matrix(0x33))
  let pes2 = tmg_pes(intra)
  let (pk2, sz2) = tz_split_at(pes2, [54], cc0=3, pid=0x101)
  tz_check_split(pes2, pk2, sz2)
  let head2 : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tmg_pmt()),
  ]
  let r2 = @moodiainfo.probe(tse_reader(tse_cat(head2) + tse_cat(pk2)))
  let f2 = tmg_facts(r2)
  assert_eq((f2.0, f2.1, f2.2), ("mpeg2video", 720, 576))
}

///|
async test "ts_mpeg2video1 反例·只凭类型码 / B3 不给：0x02 但无序列扩展（序列头后直接 GOP = 受限 MPEG-1 形）→ 空；0x01 配同负载 → 空（只认 0x02）；0x10 → 空；扩展 identifier ≠ 1 → 空；扩展 marker 0 → 空；序列头 marker 0 → 空；尺寸 0 → 空" {
  let mpeg1_like = psv_seq_bits(320, 240, intra=b"", non=b"") +
    pst_hex("000001B800000800") +
    pst_hex("00000100000100")
  let a = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(), tmg_pes(mpeg1_like))),
  )
  assert_eq(tmg_facts(a).1, 0)
  assert_eq(tmg_facts(a).0, "mpeg2video")
  let good = tmg_es(320, 240)
  let b = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(st=0x01), tmg_pes(good))),
  )
  assert_eq(tmg_facts(b), ("mpeg1video", 0, 0, "none", "none", "none", "none"))
  let c = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(st=0x10), tmg_pes(good))),
  )
  assert_eq((tmg_facts(c).1, tmg_facts(c).2), (0, 0))
  let d = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(), tmg_pes(tmg_es(320, 240, ident=0)))),
  )
  assert_eq(tmg_facts(d).1, 0)
  let e = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(), tmg_pes(tmg_es(320, 240, ident=2)))),
  )
  assert_eq(tmg_facts(e).1, 0)
  let f = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(), tmg_pes(tmg_es(320, 240, ext_marker=0)))),
  )
  assert_eq(tmg_facts(f).1, 0)
  let g = @moodiainfo.probe(
    tse_reader(
      tmg_file(
        tmg_pmt(),
        tmg_pes(
          psv_seq_hdr(320, 240, marker=0) +
          psv_seq_ext() +
          pst_hex("000001B800000800"),
        ),
      ),
    ),
  )
  assert_eq(tmg_facts(g).1, 0)
  let z = @moodiainfo.probe(
    tse_reader(tmg_file(tmg_pmt(), tmg_pes(tmg_es(0, 240)))),
  )
  assert_eq(tmg_facts(z).1, 0)
}

///|
async test "ts_mpeg2video1 反例·假码 / 截断 / 负载起点 / 传输层 / 映射：负载不以 B3 起（先是 GOP 头再序列头）→ 空；序列头截断（PES 只到第 8 字节）→ 空；扩展截断（有界 PES 只到扩展第 5 字节）→ 空；PES 层加扰 / TS 加扰 / CC 跳变 → 空；PMT 换版把 0x101 改成 0x1B → 撤回；包发到未映射 PID → 空" {
  let gop_first = pst_hex("000001B800000800") + tmg_es(320, 240)
  let a = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), tmg_pes(gop_first))))
  assert_eq(tmg_facts(a).1, 0)
  let hdr8 = psv_seq_bits(320, 240, intra=b"", non=b"")[0:8].to_owned()
  let b = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), tmg_pes(hdr8))))
  assert_eq(tmg_facts(b).1, 0)
  let ext5 = psv_seq_bits(320, 240, intra=b"", non=b"") +
    psv_seq_ext()[0:5].to_owned()
  let c = @moodiainfo.probe(tse_reader(tmg_file(tmg_pmt(), tmg_pes(ext5))))
  assert_eq(tmg_facts(c).1, 0)
  let good = tmg_es(720, 576, tail=200)
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tmg_pmt()),
  ]
  let scr = tse_pes(
    0xE0,
    payload=good,
    len=-1,
    pts=Some(90000L),
    pes_scramble=true,
  )
  assert_eq(
    tmg_facts(
      @moodiainfo.probe(
        tse_reader(tse_cat(head) + tse_cat(tse_split(0x101, scr, cc0=3))),
      ),
    ).1,
    0,
  )
  let pk = tse_split(0x101, tmg_pes(good), cc0=3)
  assert_true(pk.length() >= 2, msg="packets \{pk.length()}")
  // TS 加扰：MPEG-2 的决定在首个负载包后就会下（序列头 + 扩展 22 B 都在首包 170 B 负载里），所以加扰第 2 包拦不住——
  // 加扰 PUSI 首包（负载起始包）才会让整个 PES 作废（初版写 scramble_at=1 期望 0 是夹具错）
  assert_eq(
    tmg_facts(
      @moodiainfo.probe(
        tse_reader(
          tse_cat(head) +
          tse_cat(tse_split(0x101, tmg_pes(good), cc0=3, scramble_at=0)),
        ),
      ),
    ).1,
    0,
  )
  // 连续计数跳变：PUSI 包上的跳变按 ts_es1 口径是「从它重新开始」（不算打断），所以要把序列头切成两包——PES 在 14+6 = 20 处切一刀，
  // 第 2 包（续段，带序列头后半 + 扩展）cc 跳 2 → 断 → 空；对照：同切点 cc 连续 → 720
  let pes_cut = tmg_pes(tmg_es(720, 576, tail=0))
  let (pk2, sz2) = tz_split_at(pes_cut, [20], cc0=3, pid=0x101)
  tz_check_split(pes_cut, pk2, sz2)
  assert_eq(pk2.length(), 2)
  let j = pk2.copy()
  j[1] = Bytes::from_array([
      pk2[1][0],
      pk2[1][1],
      pk2[1][2],
      ((pk2[1][3].to_int() & 0xF0) | ((pk2[1][3].to_int() + 2) & 0x0F)).to_byte(),
    ]) +
    pk2[1][4:188].to_owned()
  assert_eq(
    tmg_facts(@moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(j)))).1,
    0,
  )
  assert_eq(
    tmg_facts(@moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pk2)))).1,
    720,
  )
  let file = tmg_file(tmg_pmt(), tmg_pes(good))
  let v1 = tse_psi(
    0x0100,
    1,
    tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x1B, 0x101, b"")]),
  )
  let rv = @moodiainfo.probe(tse_reader(file + v1))
  let fv = tmg_facts(rv)
  assert_eq((fv.0, fv.1, fv.2), ("h264", 0, 0))
  let wrong = tmg_file(tmg_pmt(), tmg_pes(good), pid=0x103)
  assert_eq(tmg_facts(@moodiainfo.probe(tse_reader(wrong))).1, 0)
}

///|
async test "ts_mpeg2video1 槽位 (a)：16 条旧类已证占满（8 AAC + 4 AC-3 + 2 AVC + 2 HEVC）→ MPEG-2 视频到 → 没槽留空、旧 16 条全在；(b)：MPEG-2 视频先到已证 + 15 条 AAC 已证 = 16 → AVC 到 → 先让 MPEG-2 视频出局（AAC 15 全在）；(c)：MPEG-2 视频先到 + 15 条 AAC → 第 16 条 MPEG 音频到 → 让 MPEG-2 视频出局（MPEG 音频有数）" {
  let good = tmg_pes(tmg_es(720, 576, tail=0))
  // (a)
  let streams : Array[(Int32, Int32, Bytes)] = [
    (0x1B, 0x101, b""),
    (0x1B, 0x103, b""),
    (0x24, 0x102, b""),
    (0x24, 0x104, b""),
  ]
  let segs : Array[(Int32, Bytes)] = [
    (0x101, tad_avc_pes()),
    (0x103, tad_avc_pes()),
    (0x102, th_pes(th_sps_plain64())),
    (0x104, th_pes(th_sps_plain64())),
  ]
  for i in 0..<8 {
    streams.push((0x0F, 0x110 + i, b""))
    segs.push((0x110 + i, tse_pes(0xC0, payload=tad_payload(frame_len=80))))
  }
  for i in 0..<4 {
    streams.push((0x81, 0x140 + i, tar_reg_ac3()))
    segs.push((0x140 + i, tad_ac3_pes()))
  }
  streams.push((0x02, 0x120, b""))
  let s2 = segs.copy()
  s2.push((0x120, good))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(r.tracks.length(), 17)
  assert_eq(ths_wh(r, 0x120), (0, 0))
  assert_eq(tad_sc(r, 0x120), "absent")
  let mut aac = 0
  for i in 0..<8 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      aac = aac + 1
    }
  }
  assert_eq(aac, 8)
  for i in 0..<4 {
    assert_eq(tad_sc(r, 0x140 + i), "48000/2")
  }
  assert_eq(ths_wh(r, 0x101), (64, 64))
  assert_eq(ths_wh(r, 0x104), (64, 64))
  // (b)
  let (st15, segs15) = ths_aac(15)
  let sb : Array[(Int32, Int32, Bytes)] = [
    (0x02, 0x120, b""),
    (0x1B, 0x101, b""),
  ]
  for s in st15 {
    sb.push(s)
  }
  let sgb : Array[(Int32, Bytes)] = [(0x120, good)]
  for s in segs15 {
    sgb.push(s)
  }
  sgb.push((0x101, tad_avc_pes()))
  let rb = @moodiainfo.probe(tse_reader(ths_build(sb, sgb)))
  assert_eq(ths_wh(rb, 0x101), (64, 64))
  assert_eq(ths_wh(rb, 0x120), (0, 0))
  let mut got = 0
  for i in 0..<15 {
    if tad_sc(rb, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 15)
  // (c)
  let sc : Array[(Int32, Int32, Bytes)] = [(0x02, 0x120, b"")]
  for s in st15 {
    sc.push(s)
  }
  sc.push((0x03, 0x121, b""))
  let sgc : Array[(Int32, Bytes)] = [(0x120, good)]
  for s in segs15 {
    sgc.push(s)
  }
  sgc.push((0x121, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))))
  let rc = @moodiainfo.probe(tse_reader(ths_build(sc, sgc)))
  assert_eq(ths_wh(rc, 0x120), (0, 0))
  assert_eq(tad_sc(rc, 0x121), "44100/2")
  let mut gotc = 0
  for i in 0..<15 {
    if tad_sc(rc, 0x110 + i) == "48000/2" {
      gotc = gotc + 1
    }
  }
  assert_eq(gotc, 15)
}
