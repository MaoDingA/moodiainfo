///|
// TS/M2TS 的 HEVC（stream_type 0x24）画面尺寸 / 位深 / 色度黑盒：只走公开 probe。
// 依据（本地原文 h222_201410.txt）：:3941「0x24 Rec. ITU-T H.265 | ISO/IEC 23008-2 video stream or an HEVC temporal video sub-bitstream」、
// :3942–3943「0x25 HEVC temporal video subset（Annex A profiles）」——0x25 不借用；:1096「2.1.95 HEVC video stream: … H.265 Annex B」；
// :2972–2973 PES stream_id `1110 xxxx`（0xE0–0xEF）含 H.265 视频。
// 口径：PMT 归属清楚且 stream_type 恰 0x24 → 同 PID 首个可信 PES（stream_id 0xE0–0xEF、头合规、连续计数 / 加扰 / discontinuity 过，与 AVC 同一套）
// → Annex-B 起始码切 NAL（复用 ts_es_start_code 与跨包续收）、边界清楚（后一起始码已到）且类型 33（SPS）的 NAL 交既有 hevc_parse_sps
// （它自核 forbidden 0 / 层 0 / temporal_id_plus1 = 1 / 防竞争字节 / 字段范围）→ 显示宽高（减 conformance window）、位深（luma）、色度格式。
// 伪起始 / 坏头 / 截断 / 错层 / 错时域标记的 SPS 跳过继续找（与 AVC 同）；同一缓冲里两条 SPS 事实冲突 → 整流放弃留空。
// 不按 profile 猜颜色 / HDR、不给帧率 / 隔行 / 时长；0x25 不碰；槽位：HEVC 让位（见 ts_hevc_slot_test.mbt）。
// 向量：plain64 / good10_422 / mono16 / crop10 / 坏头四件 / cut2 由既有白盒造数器 hevcw_sps 产出（本实现 验证记录/05d，2026-12-28），plain64 与 mkbt_hevc_sps1 同字节；
// 助手复用 ts_es_test.mbt（tse_*）、ts_ac3reg_test.mbt（tar_*）、mkv_timing_test.mbt（mkt_sps）、ts_test.mbt（tst_*）、ts_adts_test.mbt（tad_*）。

///|
fn th_hex(hex : String) -> Bytes {
  tst_hex(hex)
}

///|
/// 本单 SPS 向量（出处 验证记录/05d_vectors.txt：hevcw_sps 产出）
fn th_sps_plain64() -> Bytes {
  th_hex("420101014000000300b0000003000003001ea0208105eb924dac80")
}

///|
fn th_sps_10_422() -> Bytes {
  th_hex("420101014000000300b0000003000003001eb010204937ae4936b2")
}

///|
fn th_sps_mono16() -> Bytes {
  th_hex("420101014000000300b0000003000003001ec0c20c4244eb924dac80")
}

///|
fn th_sps_crop10() -> Bytes {
  th_hex("420101014000000300b0000003000003001ea003c0801107c4b7ae4936b2")
}

///|
/// 坏头 / 截断变体（hevcw_sps 参数：forbidden / layer 1 / tid+1 = 0 / tid+1 = 2 / type 32 / 截 6 字节〔截在宽高字段里；cut=2 只截解析器不读的尾字节，
/// 11c 实测 cut2 仍能解析——那是合法前缀，不是截断，05e 留档〕）
fn th_sps_bad(kind : Int32) -> Bytes {
  match kind {
    0 => th_hex("c20101014000000300b0000003000003001ea0208105eb924dac80")
    1 => th_hex("420901014000000300b0000003000003001ea0208105eb924dac80")
    2 => th_hex("420001014000000300b0000003000003001ea0208105eb924dac80")
    3 => th_hex("420201014000000300b0000003000003001ea0208105eb924dac80")
    4 => th_hex("400101014000000300b0000003000003001ea0208105eb924dac80")
    _ => th_hex("420101014000000300b0000003000003001ea02081")
  }
}

///|
/// 填充 NAL（AUD 形：类型 35、层 0、tid 1 + 几字节体）
fn th_nal_fill(n : Int32) -> Bytes {
  Bytes::from_array([0x46, 0x01, 0x50]) + Bytes::make(n - 3, 0x00)
}

///|
/// HEVC PES（stream_id 0xE0、无界 len 0、带 PTS）：4 字节起始码 VPS(32) 哑 + 起始码 + SPS + 3 字节起始码 + PPS 哑 + IDR 哑
fn th_pes(sps : Bytes, sc4~ : Bool = true, prefix_fill~ : Int32 = 0) -> Bytes {
  let mut p = b""
  if prefix_fill > 0 {
    p = p + b"\x00\x00\x00\x01" + th_nal_fill(prefix_fill)
  }
  p = p +
    b"\x00\x00\x00\x01" +
    Bytes::from_array([0x40, 0x01, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x00]) +
    (if sc4 { b"\x00\x00\x00\x01" } else { b"\x00\x00\x01" }) +
    sps +
    b"\x00\x00\x01" +
    Bytes::from_array([0x44, 0x01, 0xC0, 0x00, 0x00]) +
    b"\x00\x00\x00\x01" +
    Bytes::from_array([0x26, 0x01, 0xAF, 0x06, 0x00, 0x40, 0x00])
  tse_pes(0xE0, payload=p, len=0, pts=Some(90000L))
}

///|
/// PMT 节目 1（PCR 0x100）：AVC 0x101（可选）+ HEVC（stream_type st，默认 0x24）0x102
fn th_pmt(
  st~ : Int32 = 0x24,
  with_avc~ : Bool = true,
  version~ : Int32 = 0,
) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = []
  if with_avc {
    streams.push((0x1B, 0x101, b""))
  }
  streams.push((st, 0x102, b""))
  tar_pmt(program=1, version~, pcr_pid=0x100, streams~)
}

///|
/// 空包 → PAT → PMT → AVC PES（可选）→ HEVC PES（切成 188 包）
fn th_file(pmt : Bytes, hevc_pes : Bytes, with_avc~ : Bool = true) -> Bytes {
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  if with_avc {
    for p in tse_split(0x101, tad_avc_pes()) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x102, hevc_pes) {
    pkts.push(p)
  }
  tse_cat(pkts)
}

///|
async test "ts_hevc1 正例 TS 188：PMT 0x24（PID 0x102）+ AVC 0x101 → HEVC 轨 hevc / stream_type 0x24 / 64×64 / 8 位 / 4:2:0（SPS 可证）；逐行 / 帧率 / 时长空；AVC 结果不变" {
  let r = @moodiainfo.probe(
    tse_reader(th_file(th_pmt(), th_pes(th_sps_plain64()))),
  )
  assert_eq(r.tracks.length(), 2)
  let v = tse_video(r, 0x102)
  assert_eq((v.codec, v.codec_id), (Some("hevc"), Some("stream_type 0x24")))
  assert_eq((v.width, v.height), (64, 64))
  assert_eq(v.bit_depth, Some(8))
  assert_eq(v.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  assert_eq((v.interlaced, v.frame_rate, v.duration), (None, None, None))
  let a = tse_video(r, 0x101)
  assert_eq((a.width, a.height, a.bit_depth), (64, 64, Some(8)))
  let j = r.to_json_string(indent=0)
  assert_true(j.contains("\"codec\":\"hevc\""), msg=j)
  assert_true(j.contains("\"width\":64") || j.contains("\"width\": 64"), msg=j)
}

///|
async test "ts_hevc1 不同位深 / 色度 / 裁剪：10 位 4:2:2 128×72；16 位单色 96×48；编码 1920×1088 下裁 8（4:2:0 单位 2）→ 显示 1920×1072、10 位；3 字节起始码同样解" {
  let a = @moodiainfo.probe(
    tse_reader(th_file(th_pmt(with_avc=false), th_pes(th_sps_10_422()))),
  )
  let va = tse_video(a, 0x102)
  assert_eq((va.width, va.height, va.bit_depth), (128, 72, Some(10)))
  assert_eq(va.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv422))
  let b = @moodiainfo.probe(
    tse_reader(th_file(th_pmt(with_avc=false), th_pes(th_sps_mono16()))),
  )
  let vb = tse_video(b, 0x102)
  assert_eq((vb.width, vb.height, vb.bit_depth), (96, 48, Some(16)))
  assert_eq(vb.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Monochrome))
  let c = @moodiainfo.probe(
    tse_reader(th_file(th_pmt(with_avc=false), th_pes(th_sps_crop10()))),
  )
  let vc = tse_video(c, 0x102)
  assert_eq((vc.width, vc.height, vc.bit_depth), (1920, 1072, Some(10)))
  assert_eq(vc.chroma_subsampling, Some(@moodiainfo.ChromaFormat::Yuv420))
  let d = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(with_avc=false), th_pes(th_sps_plain64(), sc4=false)),
    ),
  )
  let vd = tse_video(d, 0x102)
  assert_eq((vd.width, vd.height, vd.bit_depth), (64, 64, Some(8)))
}

///|
async test "ts_hevc1 M2TS 192 与跨包：每包前 4 字节 TP_extra_header → 同解；SPS 前垫 150 字节 NAL 使 SPS 跨第 1 / 2 包边界 → 仍解（只读已收 PES）" {
  let m = tst_m2ts(th_file(th_pmt(with_avc=false), th_pes(th_sps_10_422())))
  let r = @moodiainfo.probe(tse_reader(m))
  let v = tse_video(r, 0x102)
  assert_eq((v.width, v.height, v.bit_depth), (128, 72, Some(10)))
  let cross = th_file(
    th_pmt(with_avc=false),
    th_pes(th_sps_crop10(), prefix_fill=150),
  )
  let r2 = @moodiainfo.probe(tse_reader(cross))
  let v2 = tse_video(r2, 0x102)
  assert_eq((v2.width, v2.height, v2.bit_depth), (1920, 1072, Some(10)))
}

///|
async test "ts_hevc1 反例·SPS 本身：forbidden 1 / 层 1 / 时域标记 0 / 时域标记 2 / 类型非 33 / 截断 → 跳过继续找 → 没有好 SPS 就留空（轨仍 hevc）；坏 SPS 在前、好 SPS 在后 → 取好的" {
  for k in 0..<6 {
    let r = @moodiainfo.probe(
      tse_reader(th_file(th_pmt(with_avc=false), th_pes(th_sps_bad(k)))),
    )
    let v = tse_video(r, 0x102)
    assert_eq((v.width, v.height, v.bit_depth), (0, 0, None), msg="k=\{k}")
    assert_eq(v.chroma_subsampling, None, msg="k=\{k}")
  }
  let both = b"\x00\x00\x00\x01" +
    th_sps_bad(0) +
    b"\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_nal_fill(6)
  let r2 = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(with_avc=false), tse_pes(0xE0, payload=both, len=0)),
    ),
  )
  let v2 = tse_video(r2, 0x102)
  assert_eq((v2.width, v2.height, v2.bit_depth), (64, 64, Some(8)))
}

///|
async test "ts_hevc1 反例·冲突与伪起始：同一缓冲里两条事实不同的 SPS（64×64 与 1920×1072，第二条后面跟一个 NAL 让边界清楚）→ 整流放弃留空；第二条 SPS 后面还没有起始码（边界不清楚）→ 只按第一条（与 AVC 同）；伪起始码（00 00 01 后不是 NAL 头形状）跳过；两条相同 SPS → 照解" {
  let tail = b"\x00\x00\x01" + th_nal_fill(6)
  let conflict = b"\x00\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_sps_crop10() +
    tail
  let r = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(with_avc=false), tse_pes(0xE0, payload=conflict, len=0)),
    ),
  )
  let v = tse_video(r, 0x102)
  assert_eq((v.width, v.height, v.bit_depth), (0, 0, None))
  let open_end = b"\x00\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_sps_crop10()
  let r1 = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(with_avc=false), tse_pes(0xE0, payload=open_end, len=0)),
    ),
  )
  let v1 = tse_video(r1, 0x102)
  assert_eq((v1.width, v1.height, v1.bit_depth), (64, 64, Some(8)))
  let fake = b"\x00\x00\x01\xFF\xFF\xFF\x00\x00\x01" + th_sps_plain64() + tail
  let r2 = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(with_avc=false), tse_pes(0xE0, payload=fake, len=0)),
    ),
  )
  let v2 = tse_video(r2, 0x102)
  assert_eq((v2.width, v2.height), (64, 64))
  let same = b"\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_sps_plain64() +
    tail
  let r3 = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(with_avc=false), tse_pes(0xE0, payload=same, len=0)),
    ),
  )
  let v3 = tse_video(r3, 0x102)
  assert_eq((v3.width, v3.height, v3.bit_depth), (64, 64, Some(8)))
}

///|
async test "ts_hevc1 反例·类型 / PES 头 / 传输层：0x25 不借用 → 不是视频轨（数据轨，无字段）；0x24 但 stream_id 0xC0 → 空；PES 层加扰 → 空；TS 加扰 → 空；连续计数跳变 → 空；PMT 换版后改成 0x1B → 撤回" {
  let latm_like = @moodiainfo.probe(
    tse_reader(
      th_file(th_pmt(st=0x25, with_avc=false), th_pes(th_sps_plain64())),
    ),
  )
  let mut n_video_102 = 0
  for t in latm_like.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0x102 {
          n_video_102 = n_video_102 + 1
        }
      _ => ()
    }
  }
  assert_eq(n_video_102, 0)
  assert_eq(latm_like.tracks.length(), 1)
  let sid_c0 = @moodiainfo.probe(
    tse_reader(
      th_file(
        th_pmt(with_avc=false),
        tse_pes(0xC0, payload=th_sps_plain64(), len=0),
      ),
    ),
  )
  let vc0 = tse_video(sid_c0, 0x102)
  assert_eq((vc0.width, vc0.height), (0, 0))
  let scr = @moodiainfo.probe(
    tse_reader(
      th_file(
        th_pmt(with_avc=false),
        tse_pes(
          0xE0,
          payload=b"\x00\x00\x01" + th_sps_plain64(),
          len=0,
          pes_scramble=true,
        ),
      ),
    ),
  )
  let vscr = tse_video(scr, 0x102)
  assert_eq((vscr.width, vscr.height), (0, 0))
  let pk = tse_split(
    0x102,
    th_pes(th_sps_crop10(), prefix_fill=150),
    scramble_at=1,
  )
  let base : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, th_pmt(with_avc=false)),
  ]
  let rscr = @moodiainfo.probe(tse_reader(tse_cat(base) + tse_cat(pk)))
  let vts = tse_video(rscr, 0x102)
  assert_eq((vts.width, vts.height), (0, 0))
  let pkj = tse_split(
    0x102,
    th_pes(th_sps_crop10(), prefix_fill=150),
    cc_jump_at=1,
  )
  let rj = @moodiainfo.probe(tse_reader(tse_cat(base) + tse_cat(pkj)))
  let vj = tse_video(rj, 0x102)
  assert_eq((vj.width, vj.height), (0, 0))
  // PMT 换版：0x102 改 0x1B → ts_es1 口径整节目撤回
  let f = th_file(th_pmt(with_avc=false), th_pes(th_sps_plain64()))
  let v1 = tse_psi(
    0x0100,
    1,
    tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x1B, 0x102, b"")]),
  )
  let rv = @moodiainfo.probe(tse_reader(f + v1))
  let vv = tse_video(rv, 0x102)
  assert_eq((vv.codec, vv.width, vv.height), (Some("h264"), 0, 0))
}

///|
/// 两条 SPS 的同一份 PES 负载（两条后面都有清晰 NAL 边界：[4B sc][填充 NAL fill 字节（0 = 不加）][3B sc][SPS A][3B sc][SPS B][3B sc][尾 NAL 6 B]）；
/// fill 控制 SPS B 相对首个 188 包负载边界（首包负载 = 184 − PES 头 14 = 170 B）的位置：0 = 整个 PES 单包；131 → B 头 4 字节跨包（起 166）；
/// 115 → B 体跨包（150–175）；108 → B 后的结束起始码跨包（168–170，第 3 字节在下一包）
fn th_two_payload(a : Bytes, b : Bytes, fill : Int32) -> Bytes {
  let pad = if fill > 0 { b"\x00\x00\x00\x01" + th_nal_fill(fill) } else { b"" }
  pad +
  b"\x00\x00\x00\x01" +
  a +
  b"\x00\x00\x01" +
  b +
  b"\x00\x00\x01" +
  th_nal_fill(6)
}

///|
/// 跑一个「两条 SPS」场景：bounded = 有界 PES（len −1）；否则无界（len 0）：next = 后面再来一个 PUSI（第二个 HEVC PES），否则到 EOF 为止
async fn th_two_run(
  payload : Bytes,
  bounded~ : Bool,
  next~ : Bool,
) -> @moodiainfo.Report {
  let pes = if bounded {
    tse_pes(0xE0, payload~, len=-1, pts=Some(90000L))
  } else {
    tse_pes(0xE0, payload~, len=0, pts=Some(90000L))
  }
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, th_pmt(with_avc=false)),
  ]
  for p in tse_split(0x102, pes) {
    pkts.push(p)
  }
  if next {
    for p in tse_split(0x102, th_pes(th_sps_plain64()), cc0=8) {
      pkts.push(p)
    }
  }
  @moodiainfo.probe(tse_reader(tse_cat(pkts)))
}

///|
async test "ts_hevc1 冲突跨包：同一份 PES 字节、四种合法分包（单包 / 第二 SPS 头跨包 / 体跨包 / 结束起始码跨包）× {有界 PES, 无界 + 下一 PUSI, 无界到 EOF}：两条 SPS 冲突 → 一律留空；两条同值 → 一律识别 64×64 / 8 位；结论不随包边界变" {
  let fills : Array[Int32] = [0, 131, 115, 108]
  for f in fills {
    let conflict = th_two_payload(th_sps_plain64(), th_sps_crop10(), f)
    let same = th_two_payload(th_sps_plain64(), th_sps_plain64(), f)
    // 有界 PES
    let rc = @moodiainfo.probe(
      tse_reader(
        th_file(
          th_pmt(with_avc=false),
          tse_pes(0xE0, payload=conflict, len=-1, pts=Some(90000L)),
        ),
      ),
    )
    assert_eq(tse_video(rc, 0x102).width, 0, msg="conflict bounded fill=\{f}")
    let rs = @moodiainfo.probe(
      tse_reader(
        th_file(
          th_pmt(with_avc=false),
          tse_pes(0xE0, payload=same, len=-1, pts=Some(90000L)),
        ),
      ),
    )
    let vs = tse_video(rs, 0x102)
    assert_eq(
      (vs.width, vs.height, vs.bit_depth),
      (64, 64, Some(8)),
      msg="same bounded fill=\{f}",
    )
    // 无界 + 下一 PUSI
    let rn = th_two_run(conflict, bounded=false, next=true)
    assert_eq(
      tse_video(rn, 0x102).width,
      0,
      msg="conflict unbounded+next fill=\{f}",
    )
    let sn = th_two_run(same, bounded=false, next=true)
    let vn = tse_video(sn, 0x102)
    assert_eq(
      (vn.width, vn.height, vn.bit_depth),
      (64, 64, Some(8)),
      msg="same unbounded+next fill=\{f}",
    )
    // 无界到 EOF
    let re = th_two_run(conflict, bounded=false, next=false)
    assert_eq(
      tse_video(re, 0x102).width,
      0,
      msg="conflict unbounded EOF fill=\{f}",
    )
    let se = th_two_run(same, bounded=false, next=false)
    let ve = tse_video(se, 0x102)
    assert_eq(
      (ve.width, ve.height, ve.bit_depth),
      (64, 64, Some(8)),
      msg="same unbounded EOF fill=\{f}",
    )
  }
}

///|
/// 单包形态下「第二个 SPS 后还没有边界」（缺下一边界，历史对照）：结论只按第一个 SPS——冲突未进入视野 → 取 A（与 AVC 同）；同值 → 识别。
/// 这个对照与上面的跨包反例分开：跨包例里两条 SPS 都有清晰边界
async test "ts_hevc1 缺下一边界（历史对照，单列）：第二条 SPS 后尚无起始码 → 只按第一条（64×64 / 8 位），有界 / 无界 + 下一 PUSI / 无界 EOF 三种结束都同" {
  let open = b"\x00\x00\x00\x01" +
    th_sps_plain64() +
    b"\x00\x00\x01" +
    th_sps_crop10()
  let rc = @moodiainfo.probe(
    tse_reader(
      th_file(
        th_pmt(with_avc=false),
        tse_pes(0xE0, payload=open, len=-1, pts=Some(90000L)),
      ),
    ),
  )
  let vc = tse_video(rc, 0x102)
  assert_eq((vc.width, vc.height, vc.bit_depth), (64, 64, Some(8)))
  let rn = th_two_run(open, bounded=false, next=true)
  let vn = tse_video(rn, 0x102)
  assert_eq((vn.width, vn.height, vn.bit_depth), (64, 64, Some(8)))
  let re = th_two_run(open, bounded=false, next=false)
  let ve = tse_video(re, 0x102)
  assert_eq((ve.width, ve.height, ve.bit_depth), (64, 64, Some(8)))
}
