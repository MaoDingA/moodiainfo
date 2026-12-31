///|
// ts_mpeg2video2（满槽纠错，后续任务；在途复核意见修正夹具）：M 的 ts_es_evict_for 把 MPEG 音频（4 / 5）排在 MPEG-2 视频（6）
// 之前——16 槽里 1 条 MPEG-2 视频与 1 条有证 MPEG 音频并存时，后来 AVC / AC-3 / AAC / HEVC 入场会错撤旧音频。本实现改为 6 优先出局
//（其余相对顺序不变）。
// 夹具（复核意见后按包直接拼、按 PID 连续 CC、不经 ths_build 二次封包）：14 条旧流（6 AAC + 4 AC-3 + 2 AVC + 2 HEVC）+ 1 条 MPEG 音频
//（0x03 = MPEG-1 32000/32k 两帧 144 B ×2 → 2 包；0x04 = MPEG-2 16000/8k 两帧 36 B ×2 → 1 包）+ 1 条 0x02 = 16 槽满，第 17 条旧类最后到。
// 0x121 三态的真实包：state 1 = 完整 PES（1 包）；state 0 = 同一 PES 按 AF 真切在 20 的首包（PES 头 14 + 负载 6 B，收集中、在 PES 中）；
// state 2 = 四份内容各异的坏 PES（GOP 头起、非序列头）、CC 0–3 连续 → 第四个 PUSI 触发尝试上限（初版三份同 CC 被 ts_es 当重复丢掉、
// 首包又被 ths_build 二次封包，都没真正命中——复核意见指出）。整文件按 188 计 ≤ 64 包（null + PAT + PMT + 各流）。
// 助手复用 ts_mpeg2video_test.mbt（tmg_es / tmg_pes / tmg_pmt）、ts_hevc_slot_test.mbt（ths_*）、ts_adts_test.mbt（tad_*）、ts_hevc_test.mbt（th_*）、
// ts_mpa_test.mbt（tmp_*）、ts_ac3reg_test.mbt（tar_*）、ts_hevc2_test.mbt（tz_*）、ts_test.mbt（tst_* / tse_* 在 ts_es_test.mbt）。

///|
/// 14 条旧流的 PMT 条目与 PES：6 AAC（0x110–0x115，各 1 包）/ 4 AC-3（0x140–0x143，各 2 包：128 B ×2 + 9）/ 2 AVC（0x101、0x103，各 1 包）/
/// 2 HEVC（0x102、0x104，各 1 包）
fn tm2_old14() -> (Array[(Int32, Int32, Bytes)], Array[(Int32, Bytes)]) {
  let st : Array[(Int32, Int32, Bytes)] = []
  let segs : Array[(Int32, Bytes)] = []
  for i in 0..<6 {
    st.push((0x0F, 0x110 + i, b""))
    segs.push((0x110 + i, tse_pes(0xC0, payload=tad_payload(frame_len=80))))
  }
  for i in 0..<4 {
    st.push((0x81, 0x140 + i, tar_reg_ac3()))
    segs.push((0x140 + i, tad_ac3_pes()))
  }
  st.push((0x1B, 0x101, b""))
  segs.push((0x101, tad_avc_pes()))
  st.push((0x1B, 0x103, b""))
  segs.push((0x103, tad_avc_pes()))
  st.push((0x24, 0x102, b""))
  segs.push((0x102, th_pes(th_sps_plain64())))
  st.push((0x24, 0x104, b""))
  segs.push((0x104, th_pes(th_sps_plain64())))
  (st, segs)
}

///|
/// 短 MPEG 音频：kind = 4 → 0x03 配 MPEG-1 32000/32k（帧 144 B ×2 → PES 302 B → 2 包）；kind = 5 → 0x04 配 MPEG-2 16000/8k（帧 36 B ×2 → 1 包）
fn tm2_mpa(kind : Int32, pid : Int32) -> ((Int32, Int32, Bytes), Bytes, String) {
  if kind == 4 {
    ((0x03, pid, b""), tmp_pes(tmp_payload(tmp_m1_l3_32k_32k(), 2)), "32000/2")
  } else {
    ((0x04, pid, b""), tmp_pes(tmp_payload(tmp_m2_l3_16k_8k(), 2)), "16000/2")
  }
}

///|
/// 0x121 的真实包（PID 0x121、CC 从 0 起）：state 1 = 完整 PES 切包；state 0 = 同一 PES 按 AF 真切在 20 的首包（不二次封包）；
/// state 2 = 四份内容各异的坏 PES（GOP 头起）、CC 0–3 连续 → 第四个 PUSI 触发 ts_es_pes_tries 上限
fn tm2_m2v_pkts(state : Int32) -> Array[Bytes] raise {
  let pid = 0x121
  let good = tmg_pes(tmg_es(720, 576, tail=0))
  if state == 0 {
    let (pk, _) = tz_split_at(good, [20], cc0=0, pid~)
    [pk[0]]
  } else if state == 2 {
    let out : Array[Bytes] = []
    let fills : Array[Int32] = [0x00, 0x11, 0x22, 0x33]
    for i, f in fills {
      let bad = tmg_pes(
        pst_hex("000001B800000800") + Bytes::make(8, f.to_byte()),
      )
      let ps = tse_split(pid, bad, cc0=i.to_int())
      assert_eq(ps.length(), 1)
      out.push(ps[0])
    }
    out
  } else {
    tse_split(pid, good, cc0=0)
  }
}

///|
/// 最后到的旧类：0 AVC / 1 AC-3 / 2 AAC / 3 HEVC（PID 0x130，CC 从 0 起）→ (PMT 条目, PES, 期望 codec, 期望字段)
fn tm2_late(kind : Int32) -> ((Int32, Int32, Bytes), Bytes, String, String) {
  match kind {
    0 => ((0x1B, 0x130, b""), tad_avc_pes(), "h264", "64x64")
    1 => ((0x81, 0x130, tar_reg_ac3()), tad_ac3_pes(), "ac3", "48000/2")
    2 =>
      (
        (0x0F, 0x130, b""),
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
        "aac",
        "48000/2",
      )
    _ => ((0x24, 0x130, b""), th_pes(th_sps_plain64()), "hevc", "64x64")
  }
}

///|
/// 14 条旧流每一条都实有字段：AAC 6 → 48000/2、AC-3 4 → 48000/2、AVC 2 → 64×64、HEVC 2 → 64×64；返回不符项清单（空 = 全对）
fn tm2_old14_facts(r : @moodiainfo.Report) -> String {
  let mut bad = ""
  for i in 0..<6 {
    let got = tad_sc(r, 0x110 + i)
    if got != "48000/2" {
      bad = bad + "aac\{i}=" + got + " "
    }
  }
  for i in 0..<4 {
    let got = tad_sc(r, 0x140 + i)
    if got != "48000/2" {
      bad = bad + "ac3\{i}=" + got + " "
    }
  }
  for pid in [0x101, 0x103] {
    let got = ths_wh(r, pid)
    if got != (64, 64) {
      bad = bad +
        "avc\{pid.to_string()}=" +
        got.0.to_string() +
        "x" +
        got.1.to_string() +
        " "
    }
  }
  for pid in [0x102, 0x104] {
    let got = ths_wh(r, pid)
    if got != (64, 64) {
      bad = bad +
        "hevc\{pid.to_string()}=" +
        got.0.to_string() +
        "x" +
        got.1.to_string() +
        " "
    }
  }
  bad
}

///|
/// 整文件：空包 → PAT → PMT（st 全部）→ `pkts` 原样按序拼接（每个 PID 的 CC 由调用方保证连续）；返回 188 口径的字节
fn tm2_file(st : Array[(Int32, Int32, Bytes)], pkts : Array[Bytes]) -> Bytes {
  let head : Array[Bytes] = [tst_null_packet(), tse_psi(0x0000, 0, tar_pat1())]
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams=st)
  tse_cat(head) + tst_section_packets(0x0100, 0, pmt) + tse_cat(pkts)
}

///|
/// 一场：14 旧 + MPEG 音频（kind 4/5）+ 0x02（state 0/1/2，`m2v_first` 时先于 MPEG 音频到），最后旧类 `late` 到；整文件须 ≤ 64 × 188
fn tm2_scene(
  mpa_kind : Int32,
  m2v_state : Int32,
  late_kind : Int32,
  m2v_first~ : Bool = false,
  m2ts~ : Bool = false,
) -> Bytes raise {
  let (st14, segs14) = tm2_old14()
  let (stm, pesm, _) = tm2_mpa(mpa_kind, 0x120)
  let m2v = tm2_m2v_pkts(m2v_state)
  let (stl, pesl, _, _) = tm2_late(late_kind)
  let streams : Array[(Int32, Int32, Bytes)] = []
  for s in st14 {
    streams.push(s)
  }
  streams.push(stm)
  streams.push((0x02, 0x121, b""))
  streams.push(stl)
  let pkts : Array[Bytes] = []
  for s in segs14 {
    for p in tse_split(s.0, s.1, cc0=0) {
      pkts.push(p)
    }
  }
  let mpa_pkts = tse_split(0x120, pesm, cc0=0)
  if m2v_first {
    for p in m2v {
      pkts.push(p)
    }
    for p in mpa_pkts {
      pkts.push(p)
    }
  } else {
    for p in mpa_pkts {
      pkts.push(p)
    }
    for p in m2v {
      pkts.push(p)
    }
  }
  for p in tse_split(0x130, pesl, cc0=0) {
    pkts.push(p)
  }
  let file = tm2_file(streams, pkts)
  assert_true(file.length() <= 64 * 188, msg="file \{file.length()} > window")
  if m2ts {
    tst_m2ts(file)
  } else {
    file
  }
}

///|
async test "ts_mpeg2video2 满槽纠错 · 主例：14 旧 + 0x03 MPEG 音频（有证）+ 0x02（有证）= 16 满 → AVC 最后到 → 让 0x02 出局、MPEG 音频 32000/2 仍在、14 旧全在、AVC 有数；AC-3 / AAC / HEVC 分别最后到同" {
  let late_kinds : Array[(Int32, String, String)] = [
    (0, "h264", "64x64"),
    (1, "ac3", "48000/2"),
    (2, "aac", "48000/2"),
    (3, "hevc", "64x64"),
  ]
  for lk in late_kinds {
    let (kind, codec, _) = lk
    let f = tm2_scene(4, 1, kind)
    let r = @moodiainfo.probe(tse_reader(f))
    assert_eq(tm2_old14_facts(r), "", msg=codec)
    assert_eq(tad_sc(r, 0x120), "32000/2", msg=codec + " MPEG 音频被错撤")
    assert_eq(ths_wh(r, 0x121), (0, 0), msg=codec + " 0x02 应出局")
    assert_eq(tad_sc(r, 0x121), "absent")
    if kind == 0 || kind == 3 {
      let v = tse_video(r, 0x130)
      let got_codec = match v.codec {
        Some(x) => x
        None => "none"
      }
      assert_eq((got_codec, v.width, v.height), (codec, 64, 64), msg=codec)
    } else {
      let a = tse_audio(r, 0x130)
      let got_codec = match a.codec {
        Some(x) => x
        None => "none"
      }
      assert_eq((got_codec, tad_sc(r, 0x130)), (codec, "48000/2"), msg=codec)
    }
  }
}

///|
async test "ts_mpeg2video2 满槽纠错 · 0x04 MPEG-2 音频与到达顺序：0x04 16000/8k（1 包）代替 0x03；0x02 先于 MPEG 音频到达；AVC 最后到 → 同样让 0x02 出局、MPEG-2 音频 16000/2 仍在" {
  let f1 = tm2_scene(5, 1, 0)
  let r1 = @moodiainfo.probe(tse_reader(f1))
  assert_eq(tm2_old14_facts(r1), "")
  assert_eq(tad_sc(r1, 0x120), "16000/2")
  assert_eq(ths_wh(r1, 0x121), (0, 0))
  assert_eq(ths_wh(r1, 0x130), (64, 64))
  let f2 = tm2_scene(4, 1, 0, m2v_first=true)
  let r2 = @moodiainfo.probe(tse_reader(f2))
  assert_eq(tm2_old14_facts(r2), "")
  assert_eq(tad_sc(r2, 0x120), "32000/2", msg="0x02 先到也不该保它")
  assert_eq(ths_wh(r2, 0x121), (0, 0))
  assert_eq(ths_wh(r2, 0x130), (64, 64))
}

///|
async test "ts_mpeg2video2 满槽纠错 · 0x02 的 state 0 / 1 / 2：收集中（真切在 20 的首包，6 B 负载）/ 有证 / 已放弃（四份各异坏 PES、CC 0–3，第四个 PUSI 触发上限）——AVC 最后到都让 0x02 出局、MPEG 音频仍在；M2TS 192 同（白盒 ts_mpeg2video_slot2_vec_wbtest.mbt 另证三态确实建槽并走到让位）" {
  for s in [0, 1, 2] {
    let f = tm2_scene(4, s, 0)
    let r = @moodiainfo.probe(tse_reader(f))
    assert_eq(tm2_old14_facts(r), "", msg="state \{s}")
    assert_eq(tad_sc(r, 0x120), "32000/2", msg="state \{s}")
    assert_eq(ths_wh(r, 0x121), (0, 0), msg="state \{s}")
    assert_eq(ths_wh(r, 0x130), (64, 64), msg="state \{s}")
  }
  let m = tm2_scene(4, 1, 0, m2ts=true)
  let rm = @moodiainfo.probe(tse_reader(m))
  assert_eq(tm2_old14_facts(rm), "")
  assert_eq(tad_sc(rm, 0x120), "32000/2")
  assert_eq(ths_wh(rm, 0x121), (0, 0))
  assert_eq(ths_wh(rm, 0x130), (64, 64))
}

///|
/// 对照场景（无 0x02）：14 旧 + MPEG 音频 + 1 AAC（0x118）= 16，AVC 最后到 → 按 V 既有次序让 MPEG 音频出局、AVC 有数（顺序不变）
fn tm2_control_file() -> Bytes {
  let (st14, segs14) = tm2_old14()
  let (stm, pesm, _) = tm2_mpa(4, 0x120)
  let (stl, pesl, _, _) = tm2_late(0)
  let streams : Array[(Int32, Int32, Bytes)] = []
  for s in st14 {
    streams.push(s)
  }
  streams.push(stm)
  streams.push((0x0F, 0x118, b""))
  streams.push(stl)
  let pkts : Array[Bytes] = []
  for s in segs14 {
    for p in tse_split(s.0, s.1, cc0=0) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x120, pesm, cc0=0) {
    pkts.push(p)
  }
  for
    p in tse_split(
      0x118,
      tse_pes(0xC0, payload=tad_payload(frame_len=80)),
      cc0=0,
    ) {
    pkts.push(p)
  }
  for p in tse_split(0x130, pesl, cc0=0) {
    pkts.push(p)
  }
  tm2_file(streams, pkts)
}

///|
async test "ts_mpeg2video2 满槽纠错 · 对照：原槽满无 0x02（14 旧 + MPEG 音频 + 1 AAC = 16）→ AVC 最后到 → 按 V 既有次序让 MPEG 音频出局、AVC 有数（顺序不变）" {
  let file = tm2_control_file()
  assert_true(file.length() <= 64 * 188)
  let r = @moodiainfo.probe(tse_reader(file))
  assert_eq(tm2_old14_facts(r), "")
  assert_eq(tad_sc(r, 0x118), "48000/2")
  assert_eq(
    tad_sc(r, 0x120),
    "none/none",
    msg="无 0x02 时按既有次序让 MPEG 音频出局（与 V 同）",
  )
  assert_eq(ths_wh(r, 0x130), (64, 64))
}

///|
async test "ts_mpeg2video2 补核 M 槽位 (a)：16 条旧类占满 + 0x02 到 → 没槽留空；补断言 M 原测未写的 0x103（AVC）与 0x102（HEVC）都有数" {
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
  segs.push((0x120, tmg_pes(tmg_es(720, 576, tail=0))))
  let pkts : Array[Bytes] = []
  for s in segs {
    for p in tse_split(s.0, s.1, cc0=0) {
      pkts.push(p)
    }
  }
  let file = tm2_file(streams, pkts)
  let r = @moodiainfo.probe(tse_reader(file))
  assert_eq(ths_wh(r, 0x101), (64, 64))
  assert_eq(ths_wh(r, 0x103), (64, 64), msg="M 原测未断言的 0x103")
  assert_eq(ths_wh(r, 0x102), (64, 64), msg="M 原测未断言的 0x102")
  assert_eq(ths_wh(r, 0x104), (64, 64))
  assert_eq(ths_wh(r, 0x120), (0, 0))
}
