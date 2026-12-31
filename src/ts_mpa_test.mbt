///|
// TS/M2TS 的 MPEG 音频（stream_type 0x03 ISO/IEC 11172-3 / 0x04 ISO/IEC 13818-3，h222 :3890–3891）采样率 / 声道数黑盒：只走公开 probe。
// 口径：PMT 归属明确、PES 合法（stream_id 0xC0–0xDF :2970–2971、有界）→ 负载起点处连续两个完整帧（既有 mp3_parse_header：11 位同步、版本 / 层非保留、
// 码率索引 1..14、采样率索引 0..2、emphasis 非保留、帧长 (4, 8192]）→ 版本须与类型对上（0x03 = MPEG-1 version 1、0x04 = MPEG-2 version 2；
// MPEG-2.5 / 版本矛盾不当真）、层 / 采样率 / 声道两帧一致 → 只报采样率与声道数；不给层 / 时长 / 码率 / 样本数；私有流 / 假同步 / 截断 / 加扰 / 跳包 /
// 映射撤回 留空。槽位：新类型只用剩余槽（从不挤人），旧四类（AVC / AC-3 / AAC / HEVC）满槽时可让它们出局，旧四类结果不退化。
// 向量：手算帧头（帧长按 mp3_parse_header 公式），全部合成内存。助手复用 ts_es_test.mbt（tse_*）、ts_adts_test.mbt（tad_*）、ts_hevc_test.mbt（th_pes）、
// ts_ac3reg_test.mbt（tar_*）、ts_test.mbt（tst_*）、ts_hevc2_test.mbt（tz_* 分包 / 重组核）、ts_hevc_slot_test.mbt（ths_*）。

///|
/// 一帧 MPEG 音频：4 字节头 + 零填到 len
fn tmp_frame(b1 : Int32, b2 : Int32, b3 : Int32, len : Int32) -> Bytes {
  Bytes::from_array([0xFF, b1.to_byte(), b2.to_byte(), b3.to_byte()]) +
  Bytes::make(len - 4, 0x00)
}

///|
/// MPEG-1 Layer III 44100 立体声 128k：FF FB 90 00，帧长 144×128000÷44100 = 417
fn tmp_m1_l3_44_stereo() -> Bytes {
  tmp_frame(0xFB, 0x90, 0x00, 417)
}

///|
/// MPEG-1 Layer II 48000 立体声 192k：FF FD A4 00，帧长 144×192000÷48000 = 576
fn tmp_m1_l2_48_stereo() -> Bytes {
  tmp_frame(0xFD, 0xA4, 0x00, 576)
}

///|
/// MPEG-1 Layer III 32000 单声道 64k：FF FB 58 C00，帧长 144×64000÷32000 = 288
fn tmp_m1_l3_32_mono() -> Bytes {
  tmp_frame(0xFB, 0x58, 0xC0, 288)
}

///|
/// MPEG-2 Layer III 22050 立体声 64k（version 2）：FF F3 80 00，帧长 72×64000÷22050 = 208
fn tmp_m2_l3_22_stereo() -> Bytes {
  tmp_frame(0xF3, 0x80, 0x00, 208)
}

///|
/// MPEG-2.5 帧头（version 25，层 III 11025 立体声 64k）：FF F7 80 00——TS 两个类型都不认
fn tmp_m25_header() -> Bytes {
  tmp_frame(0xF7, 0x80, 0x00, 104)
}

///|
/// n 帧拼成负载
fn tmp_payload(frame : Bytes, n : Int32) -> Bytes {
  let mut p = b""
  for _ in 0..<n {
    p = p + frame
  }
  p
}

///|
/// 有界音频 PES（stream_id 0xC0、带 PTS）
fn tmp_pes(payload : Bytes, sid~ : Int32 = 0xC0) -> Bytes {
  tse_pes(sid, payload~, len=-1, pts=Some(90000L))
}

///|
/// PMT 节目 1：MPEG 音频（st，默认 0x03）→ PID 0x110；可选 AVC 0x101 / HEVC 0x102
fn tmp_pmt(st~ : Int32 = 0x03, with_av~ : Bool = false) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = []
  if with_av {
    streams.push((0x1B, 0x101, b""))
    streams.push((0x24, 0x102, b""))
  }
  streams.push((st, 0x110, b""))
  tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
}

///|
/// 文件：空包 → PAT → PMT →（可选 AVC + HEVC PES）→ 音频 PES 的包（全按 184 切、cc 续）；m2ts = 每包前加 4 字节
fn tmp_file(
  pmt : Bytes,
  pes : Bytes,
  with_av~ : Bool = false,
  m2ts~ : Bool = false,
) -> Bytes {
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  let mut out = tse_cat(head)
  let mut cc = 3
  if with_av {
    let a = tse_split(0x101, tad_avc_pes(), cc0=cc)
    out = out + tse_cat(a)
    cc = (cc + a.length().to_int()) & 0x0F
    let h = tse_split(0x102, th_pes(th_sps_plain64()), cc0=cc)
    out = out + tse_cat(h)
    cc = (cc + h.length().to_int()) & 0x0F
  }
  let p = tse_split(0x110, pes, cc0=cc)
  out = out + tse_cat(p)
  if m2ts {
    tst_m2ts(out)
  } else {
    out
  }
}

///|
/// 轨 0x110 的 (codec, sample_rate 字串, channels 字串)；没轨 ("absent", "", "")
fn tmp_audio(
  r : @moodiainfo.Report,
  pid~ : Int32 = 0x110,
) -> (String, String, String) {
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) =>
        if a.id == pid {
          let sr = match a.sample_rate {
            Some(v) => v.to_string()
            None => "none"
          }
          let ch = match a.channels {
            Some(v) => v.to_string()
            None => "none"
          }
          let c = match a.codec {
            Some(v) => v
            None => "none"
          }
          return (c, sr, ch)
        }
      _ => ()
    }
  }
  ("absent", "", "")
}

///|
async test "ts_mpa1 正例 188：PMT 0x03 → PID 0x110，有界 PES 两帧 MPEG-1 Layer III 44100 立体声 → mpeg1audio / 44100 / 2；层 / 时长 / 码率 / 样本数不推" {
  let r = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
    ),
  )
  assert_eq(tmp_audio(r), ("mpeg1audio", "44100", "2"))
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => {
        assert_eq(a.id, 0x110)
        assert_eq(
          (a.duration, a.bitrate, a.samples, a.bit_depth),
          (None, None, None, None),
        )
      }
      _ => ()
    }
  }
  let j = r.to_json_string(indent=0)
  assert_true(
    j.contains("\"sample_rate\":44100") || j.contains("\"sample_rate\": 44100"),
    msg=j,
  )
  assert_true(
    j.contains("\"channels\":2") || j.contains("\"channels\": 2"),
    msg=j,
  )
}

///|
async test "ts_mpa1 不同层 / 采样率 / 声道 / 类型：Layer II 48000 立体声 → 48000/2；Layer III 32000 单声道 → 32000/1；0x04 + MPEG-2 Layer III 22050 立体声 → mpeg2audio / 22050 / 2" {
  let a = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m1_l2_48_stereo(), 2))),
    ),
  )
  assert_eq(tmp_audio(a), ("mpeg1audio", "48000", "2"))
  let b = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m1_l3_32_mono(), 2))),
    ),
  )
  assert_eq(tmp_audio(b), ("mpeg1audio", "32000", "1"))
  let c = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(st=0x04), tmp_pes(tmp_payload(tmp_m2_l3_22_stereo(), 4))),
    ),
  )
  assert_eq(tmp_audio(c), ("mpeg2audio", "22050", "2"))
}

///|
async test "ts_mpa1 M2TS 192 与跨包：两帧 417 B 负载 → PES 848 B 跨 5 个包（首帧头 / 帧体 / 次帧头都在包边界附近）→ 仍解；同一份 PES 按 AF 精确切在首帧尾（431）/ 次帧头中（433）/ 帧体中（500）→ 重组逐字同、CC 逐包 +1、结论同（复核意见 ①：切点包须发到 PMT 指的 PID 0x110，初版落到默认 0x102 未映射）" {
  let m = @moodiainfo.probe(
    tse_reader(
      tmp_file(
        tmp_pmt(),
        tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2)),
        m2ts=true,
      ),
    ),
  )
  assert_eq(tmp_audio(m), ("mpeg1audio", "44100", "2"))
  let pes = tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))
  assert_eq(pes.length(), 848)
  for cuts in [[431], [433], [500], []] {
    let (pkts, sizes) = tz_split_at(pes, cuts, cc0=3, pid=0x110)
    tz_check_split(pes, pkts, sizes)
    let head : Array[Bytes] = [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(0x0100, 0, tmp_pmt()),
    ]
    let r = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
    let name = match cuts.length() {
      0 => "full_184"
      _ => "cut_" + cuts[0].to_string()
    }
    assert_eq(tmp_audio(r), ("mpeg1audio", "44100", "2"), msg=name)
  }
}

///|
async test "ts_mpa1 切点扫掠：同一份两帧 PES（848 B）在 PES 偏移 14 … 847 每 1 字节处切一刀（AF 分包、PID 0x110，重组逐字同）→ 全部给 44100 / 2（结论不随切点变）" {
  let pes = tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))
  let mut bad = ""
  for c in 14..<pes.length() {
    let (pkts, sizes) = tz_split_at(pes, [c], cc0=3, pid=0x110)
    let back = tz_reassemble(pkts)
    if back.length() != pes.length() || !(back == pes) {
      bad = bad +
        "reasm(c=" +
        c.to_string() +
        ",n=" +
        back.length().to_string() +
        ") "
    }
    let mut sum = 0
    for s in sizes {
      sum = sum + s
    }
    if sum != pes.length() {
      bad = bad + "sizes(c=" + c.to_string() + ") "
    }
    let head : Array[Bytes] = [
      tst_null_packet(),
      tse_psi(0x0000, 0, tar_pat1()),
      tse_psi(0x0100, 0, tmp_pmt()),
    ]
    let r = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
    let got = tmp_audio(r)
    if got != ("mpeg1audio", "44100", "2") {
      bad = bad + c.to_string() + "=" + got.1 + "/" + got.2 + " "
    }
  }
  assert_eq(bad, "")
}

///|
async test "ts_mpa1 PID 对照：同一份切 500 的包发到未映射的 0x102 → 留空且包统计 unmapped 5；发到 PMT 指的 0x110 → 44100 / 2（初版夹具错在默认 PID）" {
  let pes = tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))
  let head : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tmp_pmt()),
  ]
  let (pk_wrong, _) = tz_split_at(pes, [500], cc0=3)
  let a = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pk_wrong)))
  assert_eq(tmp_audio(a), ("mpeg1audio", "none", "none"))
  let mut ta = ""
  for t in a.tags {
    ta = ta + t.value + ";"
  }
  assert_true(ta.contains("unmapped 5"), msg=ta)
  let (pkts, sizes) = tz_split_at(pes, [500], cc0=3, pid=0x110)
  tz_check_split(pes, pkts, sizes)
  let b = @moodiainfo.probe(tse_reader(tse_cat(head) + tse_cat(pkts)))
  assert_eq(tmp_audio(b), ("mpeg1audio", "44100", "2"))
}

///|
async test "ts_mpa1 反例·帧头本身：MPEG-2.5 头（0x03 / 0x04 都不认）；0x03 配 MPEG-2 头、0x04 配 MPEG-1 头（版本矛盾）；负载不是从帧头起（先 1 字节 0）；首帧头坏（码率索引 15）；次帧头坏（同步不在）→ 全部留空、轨仍在" {
  let m25 = @moodiainfo.probe(
    tse_reader(tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m25_header(), 2)))),
  )
  assert_eq(tmp_audio(m25).1, "none")
  let m25b = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(st=0x04), tmp_pes(tmp_payload(tmp_m25_header(), 2))),
    ),
  )
  assert_eq(tmp_audio(m25b).1, "none")
  let v2_on_03 = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m2_l3_22_stereo(), 4))),
    ),
  )
  assert_eq(tmp_audio(v2_on_03).1, "none")
  let v1_on_04 = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(st=0x04), tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
    ),
  )
  assert_eq(tmp_audio(v1_on_04).1, "none")
  let lead = b"\x00" + tmp_payload(tmp_m1_l3_44_stereo(), 2)
  let lead_r = @moodiainfo.probe(tse_reader(tmp_file(tmp_pmt(), tmp_pes(lead))))
  assert_eq(tmp_audio(lead_r).1, "none")
  let bad_br = tmp_payload(tmp_frame(0xFB, 0xF0, 0x00, 417), 2)
  let bad_br_r = @moodiainfo.probe(
    tse_reader(tmp_file(tmp_pmt(), tmp_pes(bad_br))),
  )
  assert_eq(tmp_audio(bad_br_r).1, "none")
  let f = tmp_m1_l3_44_stereo()
  let bad2 = f[0:417].to_owned() + tmp_frame(0x7F, 0x90, 0x00, 417)
  let bad2_r = @moodiainfo.probe(tse_reader(tmp_file(tmp_pmt(), tmp_pes(bad2))))
  assert_eq(tmp_audio(bad2_r).1, "none")
}

///|
async test "ts_mpa1 反例·单帧 / 截断 / 两帧不一致：只有一帧（PES 恰好一帧）→ 空；次帧只到一半（PES 声明一帧半）→ 空；两帧采样率不同 / 声道不同 → 空；私有流 0xBD / 0xFD 不借；无界 PES 不认" {
  let one = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(), tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 1))),
    ),
  )
  assert_eq(tmp_audio(one).1, "none")
  let f = tmp_m1_l3_44_stereo()
  let half = f + f[0:200].to_owned()
  let half_r = @moodiainfo.probe(tse_reader(tmp_file(tmp_pmt(), tmp_pes(half))))
  assert_eq(tmp_audio(half_r).1, "none")
  let sr_mix = f + tmp_frame(0xFB, 0x94, 0x00, 417) // 48000
  let sr_r = @moodiainfo.probe(tse_reader(tmp_file(tmp_pmt(), tmp_pes(sr_mix))))
  assert_eq(tmp_audio(sr_r).1, "none")
  let ch_mix = f + tmp_frame(0xFB, 0x90, 0xC0, 417) // 单声道
  let ch_r = @moodiainfo.probe(tse_reader(tmp_file(tmp_pmt(), tmp_pes(ch_mix))))
  assert_eq(tmp_audio(ch_r).1, "none")
  let bd = @moodiainfo.probe(
    tse_reader(tmp_file(tmp_pmt(), tmp_pes(tmp_payload(f, 2), sid=0xBD))),
  )
  assert_eq(tmp_audio(bd).1, "none")
  let unbounded = @moodiainfo.probe(
    tse_reader(
      tmp_file(tmp_pmt(), tse_pes(0xC0, payload=tmp_payload(f, 2), len=0)),
    ),
  )
  assert_eq(tmp_audio(unbounded).1, "none")
}

///|
async test "ts_mpa1 反例·传输层与映射：PES 层加扰 → 空；TS 加扰包 → 空；连续计数跳变 → 空；PMT 换版把 0x110 改成 0x0F → 撤回（轨改 aac、字段空）" {
  let f = tmp_m1_l3_44_stereo()
  let scr = @moodiainfo.probe(
    tse_reader(
      tmp_file(
        tmp_pmt(),
        tse_pes(0xC0, payload=tmp_payload(f, 2), len=-1, pes_scramble=true),
      ),
    ),
  )
  assert_eq(tmp_audio(scr).1, "none")
  let base : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, tmp_pmt()),
  ]
  let pk = tse_split(0x110, tmp_pes(tmp_payload(f, 2)), cc0=3, scramble_at=1)
  let scr2 = @moodiainfo.probe(tse_reader(tse_cat(base) + tse_cat(pk)))
  assert_eq(tmp_audio(scr2).1, "none")
  let pkj = tse_split(0x110, tmp_pes(tmp_payload(f, 2)), cc0=3, cc_jump_at=1)
  let j = @moodiainfo.probe(tse_reader(tse_cat(base) + tse_cat(pkj)))
  assert_eq(tmp_audio(j).1, "none")
  let file = tmp_file(tmp_pmt(), tmp_pes(tmp_payload(f, 2)))
  let v1 = tse_psi(
    0x0100,
    1,
    tar_pmt(program=1, version=1, pcr_pid=0x100, streams=[(0x0F, 0x110, b"")]),
  )
  let rv = @moodiainfo.probe(tse_reader(file + v1))
  let (c, sr, ch) = tmp_audio(rv)
  assert_eq((c, sr, ch), ("aac", "none", "none"))
}

///|
async test "ts_mpa1 混排：AVC + HEVC + MPEG 音频同在 → 三轨各有各的数，互不影响" {
  let r = @moodiainfo.probe(
    tse_reader(
      tmp_file(
        tmp_pmt(with_av=true),
        tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2)),
        with_av=true,
      ),
    ),
  )
  assert_eq(r.tracks.length(), 3)
  assert_eq(tmp_audio(r), ("mpeg1audio", "44100", "2"))
  let a = tse_video(r, 0x101)
  assert_eq((a.codec, a.width), (Some("h264"), 64))
  let h = tse_video(r, 0x102)
  assert_eq((h.codec, h.width, h.height), (Some("hevc"), 64, 64))
}

///|
async test "ts_mpa1 槽位 (a)：16 条旧类已证占满（8 AAC + 4 AC-3 + 2 AVC + 2 HEVC）→ MPEG 音频到 → 没槽留空；旧 16 条字段全在" {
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
  streams.push((0x03, 0x120, b""))
  let s2 = segs.copy()
  s2.push((0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(r.tracks.length(), 17)
  assert_eq(tmp_audio(r, pid=0x120), ("mpeg1audio", "none", "none"))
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
  assert_eq(ths_wh(r, 0x103), (64, 64))
  assert_eq(ths_wh(r, 0x102), (64, 64))
  assert_eq(ths_wh(r, 0x104), (64, 64))
}

///|
async test "ts_mpa1 槽位 (b)：MPEG 音频先到已证 + 15 条 AAC 已证 = 16 → AVC 到 → 先让 MPEG 音频出局（AAC 15 条全在、AVC 有数）" {
  let (st15, segs15) = ths_aac(15)
  let streams : Array[(Int32, Int32, Bytes)] = [
    (0x03, 0x120, b""),
    (0x1B, 0x101, b""),
  ]
  for s in st15 {
    streams.push(s)
  }
  let s2 : Array[(Int32, Bytes)] = [
    (0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
  ]
  for s in segs15 {
    s2.push(s)
  }
  s2.push((0x101, tad_avc_pes()))
  let r = @moodiainfo.probe(tse_reader(ths_build(streams, s2)))
  assert_eq(ths_wh(r, 0x101), (64, 64))
  assert_eq(tad_sc(r, 0x120), "none/none")
  let mut got = 0
  for i in 0..<15 {
    if tad_sc(r, 0x110 + i) == "48000/2" {
      got = got + 1
    }
  }
  assert_eq(got, 15)
}

///|
/// 槽位 (c)（复核意见 ③ 改夹具：19 流超 16 槽，不能为过错断言牺牲旧轨；按 S 原产品同样例〔读量 K〕核真实旧轨）：
/// MPEG 音频先到 + AVC + HEVC + AC-3 = 4 → AAC #1–#12 占满 16 → AAC #13 让 MPEG 出局 → AAC #14 让 HEVC 出局（ts_hevc2 既有口径：AAC 池满可让 HEVC）→
/// AAC 14 条 / AVC / AC-3 有数、HEVC 出局、MPEG 出局——与 S（MPEG 不收集：3 + 13 → 第 14 条 AAC 同样让 HEVC 出局）逐条相同
async test "ts_mpa1 槽位 (c)：MPEG 音频先到 + AVC + HEVC + AC-3 + 15 条 AAC → 第 13 条 AAC 让 MPEG 出局、第 14 条让 HEVC 出局，AAC 14 条 / AVC / AC-3 在（与 S 同）" {
  let streams2 : Array[(Int32, Int32, Bytes)] = [
    (0x03, 0x120, b""),
    (0x1B, 0x101, b""),
    (0x24, 0x102, b""),
    (0x81, 0x103, tar_reg_ac3()),
  ]
  let segs2 : Array[(Int32, Bytes)] = [
    (0x120, tmp_pes(tmp_payload(tmp_m1_l3_44_stereo(), 2))),
    (0x101, tad_avc_pes()),
    (0x102, th_pes(th_sps_plain64())),
    (0x103, tad_ac3_pes()),
  ]
  for i in 0..<15 {
    streams2.push((0x0F, 0x110 + i, b""))
    segs2.push((0x110 + i, tse_pes(0xC0, payload=tad_payload(frame_len=80))))
  }
  let r2 = @moodiainfo.probe(tse_reader(ths_build(streams2, segs2)))
  assert_eq(r2.tracks.length(), 19)
  assert_eq(tad_sc(r2, 0x120), "none/none")
  let mut got2 = 0
  for i in 0..<15 {
    if tad_sc(r2, 0x110 + i) == "48000/2" {
      got2 = got2 + 1
    }
  }
  assert_eq(got2, 14)
  assert_eq(ths_wh(r2, 0x101), (64, 64))
  assert_eq(ths_wh(r2, 0x102), (0, 0))
  assert_eq(tad_sc(r2, 0x103), "48000/2")
}

///|
/// MPEG-1 Layer III 32000 立体声 32k：FF FB 18 00，帧长 144×32000÷32000 = 144
fn tmp_m1_l3_32k_32k() -> Bytes {
  tmp_frame(0xFB, 0x18, 0x00, 144)
}

///|
/// MPEG-2 Layer III 16000 立体声 8k：FF F3 18 00，帧长 72×8000÷16000 = 36（MPEG-2 采样率表是 22050/24000/16000；初版按 8000 算错）
fn tmp_m2_l3_16k_8k() -> Bytes {
  tmp_frame(0xF3, 0x18, 0x00, 36)
}

///|
/// 槽位 (d)（复核意见 ③：初版 16 条 848 B 长 PES = 80 包超出 64 包探测窗，后面的 PID 两边都扫不到；改用更短的合法帧让全流可见，
/// 长 PES 例保留在读量对照 L 场景作前缀对照）：16 条 MPEG 音频先到占满 → 第 17 条 MPEG 音频留空、前 16 条都在（新类型从不挤人）；
/// HEVC 到 → 让最早一条 MPEG 音频出局（HEVC 结果不退化）
async test "ts_mpa1 槽位 (d)：16 条 MPEG 音频（短帧，全在探测窗内）先到占满 → 第 17 条留空、前 16 条都在；HEVC 到 → 让最早一条出局" {
  let streams : Array[(Int32, Int32, Bytes)] = []
  let segs : Array[(Int32, Bytes)] = []
  for i in 0..<16 {
    streams.push((if i % 2 == 0 { 0x03 } else { 0x04 }, 0x110 + i, b""))
    let f = if i % 2 == 0 { tmp_m1_l3_32k_32k() } else { tmp_m2_l3_16k_8k() }
    segs.push((0x110 + i, tmp_pes(tmp_payload(f, 2))))
  }
  streams.push((0x03, 0x120, b""))
  let s2 = segs.copy()
  s2.push((0x120, tmp_pes(tmp_payload(tmp_m1_l3_32k_32k(), 2))))
  let file = ths_build(streams, s2)
  assert_true(file.length() <= 64 * 188, msg="file \{file.length()} > window")
  let r = @moodiainfo.probe(tse_reader(file))
  assert_eq(r.tracks.length(), 17)
  for i in 0..<16 {
    let want = if i % 2 == 0 { "32000/2" } else { "16000/2" }
    assert_eq(tad_sc(r, 0x110 + i), want, msg="i=\{i}")
  }
  assert_eq(tad_sc(r, 0x120), "none/none")
  // HEVC 到 → 让 0x110 出局
  streams.push((0x24, 0x130, b""))
  let s3 = s2.copy()
  s3.push((0x130, th_pes(th_sps_plain64())))
  let r2 = @moodiainfo.probe(tse_reader(ths_build(streams, s3)))
  assert_eq(ths_wh(r2, 0x130), (64, 64))
  assert_eq(tad_sc(r2, 0x110), "none/none")
  for i in 1..<16 {
    let want = if i % 2 == 0 { "32000/2" } else { "16000/2" }
    assert_eq(tad_sc(r2, 0x110 + i), want, msg="i=\{i}")
  }
}
