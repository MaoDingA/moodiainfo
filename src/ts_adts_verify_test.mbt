///|
// ADTS AAC 接线的对照核验（交接补证）：槽位 ②③④ 的同一输入、同一个 Reader，在接线前版本与接线后版本各跑一次；
// 逐请求打印 at / want / got 与总量、每条轨的全部原有字段（含 0x130–0x137 / 0x140–0x146 / 0x120，不只 0x101 / 0x103）、标签、JSON；
// 两边对照：请求序列与非 AAC 轨 / 标签须逐字同，AAC 字段只在接线后版本有数。输入与 ts_adts_test.mbt 槽位 ②③④ 逐包相同（复制其包序，不改原测）。
// ③ 的前提纠正：错 stream_id 的 PES 起点只让 ts_es_packet 走到 `None => ()`，收集器仍是收集中（state 0），不是已放弃——
// 真正放弃要连续 3 个坏起点之后再来的 PUSI（pes_tries ≥ ts_es_pes_tries）；本文件另备「确实放弃」的输入（白盒与黑盒都用它）。
// 助手复用：ts_adts_test.mbt（tad_frame / tad_payload / tad_avc_pes / tad_ac3_pes / tad_sc）、ts_es_test.mbt（tse_*）、ts_ac3reg_test.mbt（tar_*）、
// mkv_timing_test.mbt（mkt_sps）、ts_test.mbt（tst_*）。

///|
/// 槽位 ② 输入（与 T 槽位 ② 测试逐包相同）：PMT 列 8 AVC 0x130–0x137 + 7 AC-3 0x140–0x146 + AAC 0x110 + AC-3 0x120；
/// 包序 = 空包 → PAT → PMT → 8 AVC PES → 7 AC-3 PES → AAC PES（两帧各 80 B）→ AC-3 0x120 PES
fn tad_slot2() -> Array[Bytes] {
  let streams : Array[(Int32, Int32, Bytes)] = []
  for i in 0..<8 {
    streams.push((0x1B, 0x130 + i, b""))
  }
  for i in 0..<7 {
    streams.push((0x81, 0x140 + i, tar_reg_ac3()))
  }
  streams.push((0x0F, 0x110, b""))
  streams.push((0x81, 0x120, tar_reg_ac3()))
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  for i in 0..<8 {
    for p in tse_split(0x130 + i, tad_avc_pes(), cc0=i & 0x0F) {
      pkts.push(p)
    }
  }
  for i in 0..<7 {
    for p in tse_split(0x140 + i, tad_ac3_pes(), cc0=i & 0x0F) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x110, tse_pes(0xC0, payload=tad_payload(frame_len=80))) {
    pkts.push(p)
  }
  for p in tse_split(0x120, tad_ac3_pes()) {
    pkts.push(p)
  }
  pkts
}

///|
/// 槽位 ③ 输入（与 T 槽位 ③ 测试逐包相同）：PMT 列 AVC 0x101 + 16 AAC；包序 = 空包 → PAT → PMT → 0x110 一个坏起点（sid 0xE0）→ 0x111–0x11F 好 PES → AVC PES
fn tad_slot3() -> Array[Bytes] {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  for p in tse_split(0x110, tse_pes(0xE0, payload=tad_payload(frame_len=80))) {
    pkts.push(p)
  }
  for i in 1..<16 {
    for
      p in tse_split(
        0x110 + i,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
        cc0=i & 0x0F,
      ) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x101, tad_avc_pes()) {
    pkts.push(p)
  }
  pkts
}

///|
/// 槽位 ④ 输入（与 T 槽位 ④ 测试逐包相同）：PMT 列 AVC 0x101 + 16 AAC；0x110 只到首包（两帧各 200 B 的 PES，首包 175 字节 < 200 → 收集中）→ 0x111–0x11F 好 PES → AVC PES；
/// 返回 (包序, 0x110 的续包两件)
fn tad_slot4() -> (Array[Bytes], Array[Bytes]) {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pkts : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  let half = tse_split(0x110, tse_pes(0xC0, payload=tad_payload(frame_len=200)))
  pkts.push(half[0])
  for i in 1..<16 {
    for
      p in tse_split(
        0x110 + i,
        tse_pes(0xC0, payload=tad_payload(frame_len=80)),
        cc0=i & 0x0F,
      ) {
      pkts.push(p)
    }
  }
  for p in tse_split(0x101, tad_avc_pes()) {
    pkts.push(p)
  }
  (pkts, [half[1], half[2]])
}

///|
/// Int32? / Int64? / Rational? 的文本（不走弃用 Show）
fn tv_opt(o : Int32?) -> String {
  match o {
    None => "none"
    Some(v) => v.to_string()
  }
}

///|
fn tv_opt64(o : Int64?) -> String {
  match o {
    None => "none"
    Some(v) => v.to_string()
  }
}

///|
fn tv_ratio(o : @moodiainfo.Rational?) -> String {
  match o {
    None => "none"
    Some(r) => r.num.to_string() + "/" + r.den.to_string()
  }
}

///|
/// String? 的文本
fn tv_str(o : String?) -> String {
  match o {
    None => "none"
    Some(s) => s
  }
}

///|
/// 色度采样枚举名
fn tv_chroma(o : @moodiainfo.ChromaFormat?) -> String {
  match o {
    None => "none"
    Some(@moodiainfo.ChromaFormat::Monochrome) => "monochrome"
    Some(@moodiainfo.ChromaFormat::Yuv420) => "420"
    Some(@moodiainfo.ChromaFormat::Yuv422) => "422"
    Some(@moodiainfo.ChromaFormat::Yuv444) => "444"
  }
}

///|
/// 一条轨的全部字段一行（视频：id codec codec_id w h 位深 色度 逐行 帧率 时长；音频：id codec codec_id sr ch 位深 时长 码率 采样数）
fn tv_track_line(t : @moodiainfo.Track) -> String {
  match t {
    @moodiainfo.Track::Video(v) =>
      "TRK v \{v.id} \{tv_str(v.codec)} \{tv_str(v.codec_id)} \{v.width} \{v.height} \{tv_opt(v.bit_depth)} \{tv_chroma(v.chroma_subsampling)} \{tv_str(v.interlaced.map(fn(b) { b.to_string() }))} \{tv_ratio(v.frame_rate)} \{tv_opt64(v.duration.map(fn(d) { d.units }))}"
    @moodiainfo.Track::Audio(a) =>
      "TRK a \{a.id} \{tv_str(a.codec)} \{tv_str(a.codec_id)} \{tv_opt(a.sample_rate)} \{tv_opt(a.channels)} \{tv_opt(a.bit_depth)} \{tv_opt64(a.duration.map(fn(d) { d.units }))} \{tv_opt64(a.bitrate)} \{tv_opt64(a.samples)}"
    _ => "TRK other"
  }
}

///|
/// 一个场景：SCN → 逐请求 → TOTAL → 每轨一行 → 标签 → JSON（整体一行）
fn tv_dump(name : String, r : @moodiainfo.Report, rd : TseReader) -> Unit {
  println("SCN \{name}")
  for e in rd.log {
    println("READS at=\{e.0} want=\{e.1} got=\{e.2}")
  }
  let mut n = 0L
  for e in rd.log {
    n = n + e.2.to_int64()
  }
  println("TOTAL calls=\{rd.log.length()} bytes=\{n}")
  println("TRACKS \{r.tracks.length()}")
  for t in r.tracks {
    println(tv_track_line(t))
  }
  println("TAGS \{r.tags.length()}")
  for tg in r.tags {
    println("TAG \{tg.key}=\{tg.value}")
  }
  println("JSON \{r.to_json_string(indent=0)}")
}

///|
/// 让位优先级对照对的输入：arrange A = true → 0x110 已证（最早）、0x111 确实放弃、其余已证；false = 镜像（0x110 确实放弃、其余已证）
fn tv_pair_input(arrange_a : Bool) -> Bytes {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  if arrange_a {
    for p in tse_split(0x110, tse_pes(0xC0, payload=tad_payload(frame_len=80))) {
      pk.push(p)
    }
    for p in tv_abandon_pes(0x111) {
      pk.push(p)
    }
    for i in 2..<16 {
      for
        p in tse_split(
          0x110 + i,
          tse_pes(0xC0, payload=tad_payload(frame_len=80)),
          cc0=i & 0x0F,
        ) {
        pk.push(p)
      }
    }
  } else {
    for p in tv_abandon_pes(0x110) {
      pk.push(p)
    }
    for i in 1..<16 {
      for
        p in tse_split(
          0x110 + i,
          tse_pes(0xC0, payload=tad_payload(frame_len=80)),
          cc0=i & 0x0F,
        ) {
        pk.push(p)
      }
    }
  }
  for p in tse_split(0x101, tad_avc_pes()) {
    pk.push(p)
  }
  tse_cat(pk)
}

///|
async test "ts_adts_verify 槽位 ②③④ 同一输入同一 Reader：S2（15 旧 + AAC + 第 16 旧）/ S3（0x110 一个坏起点后仍收集中）/ S4（0x110 半帧收集中）/ S4c（S4 追加 0x110 续包后）/ P_A / P_B（让位优先级对照对，只打印不断言）" {
  let rd2 = tse_reader(tse_cat(tad_slot2()))
  let r2 = @moodiainfo.probe(rd2)
  tv_dump("S2_15old_aac_lastold", r2, rd2)
  let rd3 = tse_reader(tse_cat(tad_slot3()))
  let r3 = @moodiainfo.probe(rd3)
  tv_dump("S3_one_bad_start", r3, rd3)
  let (p4, cont) = tad_slot4()
  let rd4 = tse_reader(tse_cat(p4))
  let r4 = @moodiainfo.probe(rd4)
  tv_dump("S4_half_frame_collecting", r4, rd4)
  let rd4c = tse_reader(tse_cat(p4) + tse_cat(cont))
  let r4c = @moodiainfo.probe(rd4c)
  tv_dump("S4c_after_continuation", r4c, rd4c)
  let rdA = tse_reader(tv_pair_input(true))
  let rA2 = @moodiainfo.probe(rdA)
  tv_dump("P_A_earliest_proven_second_abandoned", rA2, rdA)
  let rdB = tse_reader(tv_pair_input(false))
  let rB2 = @moodiainfo.probe(rdB)
  tv_dump("P_B_earliest_abandoned_second_proven", rB2, rdB)
}

///|
/// 「确实放弃」的 AAC 输入件：PID pid 上连续 3 个坏 PES 起点（sid 0xE0、各带完整两帧 80 B 负载）→ 再来一个好 PUSI（pes_tries 已 ≥ 3 → state 2）
fn tv_abandon_pes(pid : Int32) -> Array[Bytes] {
  let out : Array[Bytes] = []
  let bad = tse_pes(0xE0, payload=tad_payload(frame_len=80))
  let mut cc = 0
  for _ in 0..<3 {
    for p in tse_split(pid, bad, cc0=cc) {
      out.push(p)
    }
    cc = (cc + 1) & 0x0F
  }
  for
    p in tse_split(
      pid,
      tse_pes(0xC0, payload=tad_payload(frame_len=80)),
      cc0=cc,
    ) {
    out.push(p)
  }
  out
}

///|
/// 临界对照对（黑盒，公开 probe）：16 条 AAC 满 + AVC 到 → 让位的必须是「确实放弃」的那条，不是最早那条。
/// 安排 A：0x110 已证（最早）、0x111 确实放弃、其余已证 → AVC 到 → 0x110 留数 48000/2、0x111 留空（按「最早一条」挑的错误优先级会挤掉 0x110 → 本例有区分力）；
/// 安排 B（镜像，两种优先级都挤 0x110，无区分力，作对照）：0x110 确实放弃、其余已证 → 0x110 留空、0x111 留数。两种安排 AVC 都照出。
async test "ts_adts_verify 让位优先级对照对：A（最早已证、第二放弃）→ 挤放弃的；B（最早放弃、第二已证）→ 挤最早的；两种安排 AVC 都照出" {
  let rA = @moodiainfo.probe(tse_reader(tv_pair_input(true)))
  assert_eq((tse_video(rA, 0x101).width, tse_video(rA, 0x101).height), (64, 64))
  assert_eq(tad_sc(rA, 0x110), "48000/2")
  assert_eq(tad_sc(rA, 0x111), "none/none")
  assert_eq(tad_sc(rA, 0x112), "48000/2")
  let rB = @moodiainfo.probe(tse_reader(tv_pair_input(false)))
  assert_eq((tse_video(rB, 0x101).width, tse_video(rB, 0x101).height), (64, 64))
  assert_eq(tad_sc(rB, 0x110), "none/none")
  assert_eq(tad_sc(rB, 0x111), "48000/2")
}

///|
/// ③ 前提对照（黑盒）：0x110 一个坏起点后 AVC 到 → 0x110 作为「收集中」让位留空（与 T 槽位 ③ 结果同）；而 0x110 若只发坏起点、不发 AVC，它的轨照出且字段空
async test "ts_adts_verify ③ 前提：一个坏 stream_id 起点不是放弃——没有 AVC 时 0x110 轨照出字段空；有 AVC 时作为收集中让位" {
  let streams : Array[(Int32, Int32, Bytes)] = [(0x1B, 0x101, b"")]
  for i in 0..<16 {
    streams.push((0x0F, 0x110 + i, b""))
  }
  let pmt = tar_pmt(program=1, version=0, pcr_pid=0x100, streams~)
  let pk : Array[Bytes] = [
    tst_null_packet(),
    tse_psi(0x0000, 0, tar_pat1()),
    tse_psi(0x0100, 0, pmt),
  ]
  for p in tse_split(0x110, tse_pes(0xE0, payload=tad_payload(frame_len=80))) {
    pk.push(p)
  }
  let r = @moodiainfo.probe(tse_reader(tse_cat(pk)))
  assert_eq(r.tracks.length(), 17)
  assert_eq(tad_sc(r, 0x110), "none/none")
}
