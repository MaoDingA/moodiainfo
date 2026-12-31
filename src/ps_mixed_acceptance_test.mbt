///|
// MPG 混合封装验证第三轮·只补未实证项 — 黑盒（公开 probe，只测不改）。
// 判据：一、mv1 / mv3 只验正确行为（负载确证 MPEG-2 → 同号单轨 mpeg2video 320×240，不锁现状 h264/0）；相容声明 + 无序列头 PES 不猜尺寸；
//   mv4 输入 / mp3c 输入（相容声明 + 完整头）应保留 320×240（旧 mv4「一致声明 → 尺寸留空」与此矛盾，原件不改只记）。
//   二、单包已证 E0 基线；mv5 / mv6 输入晚到声明不得抹已证视频；前段已映射且有实证 + 版本 31→0 晚到只列 C00；三段交替（合法 ts，另无冲突对照）；C00 对照只记录。
//   三、mp5 六尾每件独立：锁全部请求三元组、次数（5/3/3/3/6/6）、总量（548/540/541/542/564/564）、音画 ID / 编码 / 宽高 / 采样率声道、诊断、版本；mp6 锁六三元组 + 恰六次 + 零轨 + 版本 0 + truncated。
// 视频一律锁「E0 同号轨数 / 编码 / 宽x高」成对（pmv_e0 只含宽，不用它单独判过）；每案先打印再断言、每条独立、保留首败、不按实得倒填。
// 复用同包 MPEG-1/2 形混合回归（pmv_psm / pmv_m2v_first / pmv_mixed / pmv_mixed_big / pmv_tail_base / pmv_facts / pmv_reqs）、漏证补测（pp_tracks）、
// ps_mpg_test（pmg_pack1 / pmg_pes1）、ps_test（pst_pack / pst_sys / pst_sys_entries_a / pst_psm_a / pst_hex / pst_tag）、ps_video_test（psv_pes_e0）、
// ts_adts_test（tad_payload）、ts_slot_epoch_test（TseShortReader）。

///|
/// 一行完整实得：轨数 / ID / 编码 / 宽高 / 来源 cid / 版本 psm / 注记
fn pa_line(r : @moodiainfo.Report) -> String {
  pp_tracks(r) + " | " + pmv_facts(r)
}

///|
/// E0 同号视频轨：「轨数/编码 宽x高」（编码缺则 none）
fn pa_v(r : @moodiainfo.Report) -> String {
  let mut n = 0
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Video(v) =>
        if v.id == 0xE0 {
          n = n + 1
          out = (match v.codec {
              Some(c) => c
              None => "none"
            }) +
            " " +
            v.width.to_string() +
            "x" +
            v.height.to_string()
        }
      _ => ()
    }
  }
  n.to_string() + "/" + out
}

///|
/// 音频轨：「轨数/id:编码 采样率/声道」（只取第一条）
fn pa_a(r : @moodiainfo.Report) -> String {
  let mut n = 0
  let mut out = ""
  for t in r.tracks {
    match t {
      @moodiainfo.Track::Audio(a) => {
        n = n + 1
        if n == 1 {
          out = a.id.to_string() +
            ":" +
            (match a.codec {
              Some(c) => c
              None => "none"
            }) +
            " " +
            (match a.sample_rate {
              Some(x) => x.to_string()
              None => "none"
            }) +
            "/" +
            (match a.channels {
              Some(x) => x.to_string()
              None => "none"
            })
        }
      }
      _ => ()
    }
  }
  n.to_string() + "/" + out
}

///|
/// 读记录：三元组串、次数、实收总量
fn pa_reads(rd : TseShortReader) -> String {
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  "reqs=" +
  pmv_reqs(rd) +
  " reads=" +
  rd.log.length().to_string() +
  " got_total=" +
  total.to_string()
}

///|
fn pa_got_total(rd : TseShortReader) -> Int64 {
  let mut total = 0L
  for e in rd.log {
    total = total + e.2.to_int64()
  }
  total
}

///|
fn pa_scan(r : @moodiainfo.Report) -> String {
  match pst_tag(r, "ps_scan") {
    Some(s) => s
    None => ""
  }
}

///|
fn pa_psm(r : @moodiainfo.Report) -> String {
  match pst_tag(r, "program_stream_map_version") {
    Some(s) => s
    None => "none"
  }
}

///|
async test "a1）mv1 输入只验正确行为：负载确证 MPEG-2（序列头 320×240）→ E0 同号单轨 mpeg2video 320x240（不锁现状 h264/0）" {
  let f = pmv_mixed()
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA a1 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="负载确证 MPEG-2 → E0 同号单轨 mpeg2video 320x240；实得 " +
      pa_line(r),
  )
}

///|
async test "a2）mv3 输入只验正确行为：MPEG-2 形包头下负载是 MPEG-2 序列头 → E0 同号单轨 mpeg2video 320x240（不锁现状 h264/0）" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    psv_pes_e0(pmv_m2v_first(), pts_dts=true) +
    psv_pes_e0(pst_hex("0000010000FF1234")) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA a2 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="负载确证 MPEG-2 → E0 同号单轨 mpeg2video 320x240；实得 " +
      pa_line(r),
  )
}

///|
async test "a3）只有相容声明（0x02→E0）+ 无序列头的 E0 PES → 不猜尺寸（0x0）" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    psv_pes_e0(pst_hex("0000010000FF1234"), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA a3 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 0x0",
    msg="无序列头不得猜尺寸；实得 " + pa_line(r),
  )
}

///|
async test "a4）mv4 输入正确行为：早到相容声明（pst_psm_a 0x02→E0）+ MPEG-1 形后段完整头 E0 PES → 应保留 320x240（旧 mv4 断言 0x0 与此矛盾，原件不改）" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pst_psm_a() +
    pmv_m1_tail() +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA a4 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="相容声明 + 完整头 → 保留实证 320x240；实得 " +
      pa_line(r),
  )
}

///|
async test "a5）mp3c 输入正确行为：前段已证 MPEG-2 → 迟到相容声明（0x02→E0）+ 其后同号完整头 E0 PES → 应保留 320x240" {
  let f = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(pmv_m2v_first(), pts_dts=true) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA a5 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="迟到相容声明不得把已证轨抹成仅声明；实得 " +
      pa_line(r),
  )
}

///|
async test "b1）同一单包已证 E0 基线：M1 形 pack + 一条完整头 E0 PES → E0 同号单轨 mpeg2video 320x240" {
  let f = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA b1 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="单包基线；实得 " + pa_line(r),
  )
}

///|
async test "b2）mv5 输入：前段已证 320x240 → 后段 MPEG-2 形 pack + 晚到 PSM 只列 C00（不映 E0、无 E0 PES）→ 已证视频不得被抹" {
  let f = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x03, 0xC0)]) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA b2 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="无关的晚到声明不得抹已证轨；实得 " + pa_line(r),
  )
}

///|
async test "b3）mv6 输入：前段已证 320x240 → 后段 MPEG-2 形 pack + 晚到冲突声明 0x1B→E0、后无 E0 PES → 已证视频不得被抹" {
  let f = pmg_pack1() +
    pmg_pes1("E0", pmv_m2v_first(), ts=3) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x1B, 0xE0)]) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA b3 " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="晚到冲突声明、后无 E0 PES → 已证轨不得被抹；实得 " +
      pa_line(r),
  )
}

///|
async test "b4）前段已映射且有实证（PSM v31 0x02→E0 + 完整头 PES）→ 版本 31→0 的晚到 PSM 只列 C00 → 锁版本切到 0、已证视频保留 320x240" {
  let f = pst_pack("000103", 0) +
    pst_sys(pst_sys_entries_a()) +
    pmv_psm(version=31, entries=[(0x02, 0xE0)]) +
    psv_pes_e0(pmv_m2v_first(), pts_dts=true) +
    pst_pack("000103", 0) +
    pmv_psm(version=0, entries=[(0x03, 0xC0)]) +
    pst_hex("000001B9")
  let r = @moodiainfo.probe(pst_reader(f))
  println("ET PA b4 " + pa_line(r))
  assert_eq(
    pa_psm(r),
    "0",
    msg="版本 31→0：终态 PSM 版本 0；实得 " + pa_line(r),
  )
  assert_true(
    pa_scan(r).contains("psm_switches 1"),
    msg="版本切换计数 1；实得 " + pa_line(r),
  )
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="版本回绕的晚到 PSM 只列 C0 → 已证视频保留；实得 " +
      pa_line(r),
  )
}

///|
/// 三段交替件（合法 ts=3）：M1 已证 → M2 + PSM（st→E0）→ M1 再实证（完整头 PES）
fn pa_b5_file(st : Int32) -> Bytes {
  pmg_pack1() +
  pmg_pes1("E0", pmv_m2v_first(), ts=3) +
  pst_pack("000103", 0) +
  pst_sys(pst_sys_entries_a()) +
  pmv_psm(version=0, entries=[(st, 0xE0)]) +
  pmg_pack1() +
  pmg_pes1("E0", pmv_m2v_first(), ts=3) +
  pst_hex("000001B9")
}

///|
async test "b5）三段交替·冲突声明 0x1B→E0（合法 ts=3）：M1 已证 → M2 冲突声明 → M1 再实证 → 终态应按实证 320x240" {
  let r = @moodiainfo.probe(pst_reader(pa_b5_file(0x1B)))
  println("ET PA b5 conflict " + pa_line(r))
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="冲突声明后最后一段有实证 → 按实证 320x240；实得 " +
      pa_line(r),
  )
}

///|
async test "b5-ctl）三段交替·无冲突对照 0x02→E0（合法 ts=3）：须无 bad_pes，且已证 + 相容声明 + 再实证 → 320x240" {
  let r = @moodiainfo.probe(pst_reader(pa_b5_file(0x02)))
  println("ET PA b5 control " + pa_line(r))
  assert_true(
    !pa_scan(r).contains("bad_pes"),
    msg="无冲突对照不得有 bad_pes；实得 " + pa_line(r),
  )
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="无冲突对照：已证 + 相容声明 + 再实证 → 320x240；实得 " +
      pa_line(r),
  )
}

///|
async test "b6）C00 对照（只记录实际轨与来源，不拿容器当音频验证）：① 声明 0x03（MPEG-1 音频）+ ADTS 载荷——声明与载荷冲突，观察；② 相容 0x0F→C00 + ADTS 载荷；③ 同结构无载荷（只声明 0x0F）" {
  let head = pst_pack("000103", 0) + pst_sys(pst_sys_entries_a())
  let f1 = head +
    pmv_psm(version=0, entries=[(0x03, 0xC0)]) +
    pmg_pack1() +
    pmg_pes1("C0", tad_payload(), ts=2) +
    pst_hex("000001B9")
  let f2 = head +
    pmv_psm(version=0, entries=[(0x0F, 0xC0)]) +
    pmg_pack1() +
    pmg_pes1("C0", tad_payload(), ts=2) +
    pst_hex("000001B9")
  let f3 = head +
    pmv_psm(version=0, entries=[(0x0F, 0xC0)]) +
    pst_hex("000001B9")
  let r1 = @moodiainfo.probe(pst_reader(f1))
  let r2 = @moodiainfo.probe(pst_reader(f2))
  let r3 = @moodiainfo.probe(pst_reader(f3))
  println("ET PA b6 03+adts " + pa_line(r1))
  println("ET PA b6 0F+adts " + pa_line(r2))
  println("ET PA b6 0F-declared-only " + pa_line(r3))
  assert_eq(
    pa_v(r1),
    "0/",
    msg="① 不得出视频轨；实得 " + pa_line(r1),
  )
  assert_eq(
    pa_v(r2),
    "0/",
    msg="② 不得出视频轨；实得 " + pa_line(r2),
  )
  assert_eq(
    pa_v(r3),
    "0/",
    msg="③ 不得出视频轨；实得 " + pa_line(r3),
  )
  assert_eq(
    r3.tracks.length(),
    0,
    msg="③ 只声明无载荷 → 无轨；实得 " + pa_line(r3),
  )
}

///|
/// mp5 尾部件：eof / +12 / +13 / +14 / +12+B9 / B9 后拖尾
fn pa_tail_cases() -> Array[(String, Bytes)] {
  let base = pmv_tail_base()
  let hdr = pmg_pack1()
  [
    ("eof", base),
    ("tail12", base + hdr),
    ("tail13", base + hdr + b"\x00"),
    ("tail14", base + hdr + b"\x00\x00"),
    ("tail16", base + hdr + pst_hex("000001B9")),
    ("after-b9", base + pst_hex("000001B9") + hdr),
  ]
}

///|
fn pa_reader(f : Bytes) -> TseShortReader {
  { data: f, cap: 1000000, calls: 0, log: [], }
}

///|
/// 锁一条读记录的全部三元组
fn pa_lock(
  rd : TseShortReader,
  want : Array[(Int64, Int32, Int32)],
  name : String,
) -> Unit raise {
  assert_eq(
    rd.log.length(),
    want.length(),
    msg=name + " 读次数；实得 " + pa_reads(rd),
  )
  for i in 0..<want.length() {
    assert_eq(
      rd.log[i],
      want[i],
      msg=name + " 第 " + i.to_string() + " 读；实得 " + pa_reads(rd),
    )
  }
}

///|
async test "c1-1）mp5 eof（基线本身，完整 PES 恰到 EOF）：5 读 = 0:16:16 0:512:512 79:4:4 83:8:8 851:8:8、总量 548；视频 E0 mpeg2video 320x240 + 音频 BD ac3 48000/2；truncated、无 PSM" {
  let cs = pa_tail_cases()
  let rd = pa_reader(cs[0].1)
  let r = @moodiainfo.probe(rd)
  println("ET PA c1-1 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(
    rd,
    [(0L, 16, 16), (0L, 512, 512), (79L, 4, 4), (83L, 8, 8), (851L, 8, 8)],
    "eof",
  )
  assert_eq(
    pa_got_total(rd),
    548L,
    msg="eof 实收总量；实得 " + pa_reads(rd),
  )
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="eof 视频；实得 " + pa_line(r),
  )
  assert_eq(
    pa_a(r),
    "1/189:ac3 48000/2",
    msg="eof 音频；实得 " + pa_line(r),
  )
  assert_true(
    pa_scan(r).contains("truncated"),
    msg="eof 诊断；实得 " + pa_line(r),
  )
  assert_eq(pa_psm(r), "none", msg="eof 无 PSM；实得 " + pa_line(r))
}

///|
async test "c1-2）mp5 +12（残尾 MPEG-1 形 pack 头）：3 读 = 0:16:16 0:512:512 1619:12:12、总量 540；零轨；truncated、无 PSM" {
  let cs = pa_tail_cases()
  let rd = pa_reader(cs[1].1)
  let r = @moodiainfo.probe(rd)
  println("ET PA c1-2 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(rd, [(0L, 16, 16), (0L, 512, 512), (1619L, 12, 12)], "tail12")
  assert_eq(
    pa_got_total(rd),
    540L,
    msg="tail12 实收总量；实得 " + pa_reads(rd),
  )
  assert_eq(r.tracks.length(), 0, msg="tail12 零轨；实得 " + pa_line(r))
  assert_true(
    pa_scan(r).contains("truncated"),
    msg="tail12 诊断；实得 " + pa_line(r),
  )
  assert_eq(pa_psm(r), "none", msg="tail12 无 PSM；实得 " + pa_line(r))
}

///|
async test "c1-3）mp5 +13：3 读 = 0:16:16 0:512:512 1619:13:13、总量 541；零轨；truncated、无 PSM" {
  let cs = pa_tail_cases()
  let rd = pa_reader(cs[2].1)
  let r = @moodiainfo.probe(rd)
  println("ET PA c1-3 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(rd, [(0L, 16, 16), (0L, 512, 512), (1619L, 13, 13)], "tail13")
  assert_eq(
    pa_got_total(rd),
    541L,
    msg="tail13 实收总量；实得 " + pa_reads(rd),
  )
  assert_eq(r.tracks.length(), 0, msg="tail13 零轨；实得 " + pa_line(r))
  assert_true(
    pa_scan(r).contains("truncated"),
    msg="tail13 诊断；实得 " + pa_line(r),
  )
  assert_eq(pa_psm(r), "none", msg="tail13 无 PSM；实得 " + pa_line(r))
}

///|
async test "c1-4）mp5 +14：3 读 = 0:16:16 0:512:512 1619:14:14、总量 542；零轨；truncated、无 PSM" {
  let cs = pa_tail_cases()
  let rd = pa_reader(cs[3].1)
  let r = @moodiainfo.probe(rd)
  println("ET PA c1-4 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(rd, [(0L, 16, 16), (0L, 512, 512), (1619L, 14, 14)], "tail14")
  assert_eq(
    pa_got_total(rd),
    542L,
    msg="tail14 实收总量；实得 " + pa_reads(rd),
  )
  assert_eq(r.tracks.length(), 0, msg="tail14 零轨；实得 " + pa_line(r))
  assert_true(
    pa_scan(r).contains("truncated"),
    msg="tail14 诊断；实得 " + pa_line(r),
  )
  assert_eq(pa_psm(r), "none", msg="tail14 无 PSM；实得 " + pa_line(r))
}

///|
async test "c1-5）mp5 +12+B9：6 读 = 0:16:16 0:512:512 1619:16:16 79:4:4 83:8:8 851:8:8、总量 564；视频 + 音频保留；无 truncated、无 PSM" {
  let cs = pa_tail_cases()
  let rd = pa_reader(cs[4].1)
  let r = @moodiainfo.probe(rd)
  println("ET PA c1-5 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(
    rd,
    [
      (0L, 16, 16),
      (0L, 512, 512),
      (1619L, 16, 16),
      (79L, 4, 4),
      (83L, 8, 8),
      (851L, 8, 8),
    ],
    "tail16",
  )
  assert_eq(
    pa_got_total(rd),
    564L,
    msg="tail16 实收总量；实得 " + pa_reads(rd),
  )
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="tail16 视频；实得 " + pa_line(r),
  )
  assert_eq(
    pa_a(r),
    "1/189:ac3 48000/2",
    msg="tail16 音频；实得 " + pa_line(r),
  )
  assert_true(
    !pa_scan(r).contains("truncated"),
    msg="tail16 有 B9 不 truncated；实得 " + pa_line(r),
  )
  assert_eq(pa_psm(r), "none", msg="tail16 无 PSM；实得 " + pa_line(r))
}

///|
async test "c1-6）mp5 B9 后拖尾：6 读 = 0:16:16 0:512:512 1619:16:16 79:4:4 83:8:8 851:8:8、总量 564；视频 + 音频保留；无 PSM" {
  let cs = pa_tail_cases()
  let rd = pa_reader(cs[5].1)
  let r = @moodiainfo.probe(rd)
  println("ET PA c1-6 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(
    rd,
    [
      (0L, 16, 16),
      (0L, 512, 512),
      (1619L, 16, 16),
      (79L, 4, 4),
      (83L, 8, 8),
      (851L, 8, 8),
    ],
    "after-b9",
  )
  assert_eq(
    pa_got_total(rd),
    564L,
    msg="after-b9 实收总量；实得 " + pa_reads(rd),
  )
  assert_eq(
    pa_v(r),
    "1/mpeg2video 320x240",
    msg="after-b9 视频；实得 " + pa_line(r),
  )
  assert_eq(
    pa_a(r),
    "1/189:ac3 48000/2",
    msg="after-b9 音频；实得 " + pa_line(r),
  )
  assert_eq(pa_psm(r), "none", msg="after-b9 无 PSM；实得 " + pa_line(r))
}

///|
async test "c2）mp6：原 2127 件短读 20 → 恰六次、六个三元组锁死；零轨、PSM 版本 0、truncated" {
  let f = pmv_mixed_big()
  assert_eq(f.length(), 2127)
  let rd : TseShortReader = { data: f, cap: 20, calls: 0, log: [], }
  let r = @moodiainfo.probe(rd)
  println("ET PA c2 " + pa_reads(rd) + " | " + pa_line(r))
  pa_lock(
    rd,
    [
      (0L, 16, 16),
      (0L, 512, 20),
      (14L, 2113, 20),
      (32L, 2095, 20),
      (52L, 2075, 20),
      (64L, 2063, 20),
    ],
    "c2",
  )
  assert_eq(r.tracks.length(), 0, msg="零轨；实得 " + pa_line(r))
  assert_eq(pa_psm(r), "0", msg="PSM 版本 0 已齐；实得 " + pa_line(r))
  assert_true(
    pa_scan(r).contains("truncated"),
    msg="视频包预读不足 truncated；实得 " + pa_line(r),
  )
}
